-- Fenbi/Parser.lua
-- 题目静态数据整理：HTML 转纯文本、选项 / 答案 / 解析归一化。

local M = {}

local ENTITIES = {
    nbsp = " ", ensp = " ", emsp = " ", thinsp = " ",
    lt = "<", gt = ">", amp = "&", quot = '"', apos = "'",
    ldquo = "“", rdquo = "”", lsquo = "‘", rsquo = "’",
    hellip = "…", mdash = "—", ndash = "–", middot = "·", bull = "•",
    times = "×", divide = "÷", plusmn = "±", deg = "°",
    le = "≤", ge = "≥", ne = "≠", asymp = "≈", infin = "∞",
    rarr = "→", larr = "←", uarr = "↑", darr = "↓",
    sup2 = "²", sup3 = "³", frac12 = "½", frac14 = "¼", frac34 = "¾",
    yen = "¥", copy = "©", reg = "®", trade = "™", sect = "§", para = "¶",
    alpha = "α", beta = "β", gamma = "γ", delta = "δ", pi = "π", sigma = "σ", omega = "ω",
    Alpha = "Α", Beta = "Β", Gamma = "Γ", Delta = "Δ", Pi = "Π", Sigma = "Σ", Omega = "Ω",
}

local function utf8_char(cp)
    if not cp or cp < 0 then return "" end
    if cp < 0x80 then
        return string.char(cp)
    elseif cp < 0x800 then
        return string.char(0xC0 + math.floor(cp / 0x40), 0x80 + cp % 0x40)
    elseif cp < 0x10000 then
        return string.char(0xE0 + math.floor(cp / 0x1000),
            0x80 + math.floor(cp / 0x40) % 0x40, 0x80 + cp % 0x40)
    else
        return string.char(0xF0 + math.floor(cp / 0x40000),
            0x80 + math.floor(cp / 0x1000) % 0x40,
            0x80 + math.floor(cp / 0x40) % 0x40, 0x80 + cp % 0x40)
    end
end

function M.decode_entities(s)
    if type(s) ~= "string" then return "" end
    s = s:gsub("&#x([0-9a-fA-F]+);", function(h)
        return utf8_char(tonumber(h, 16))
    end)
    s = s:gsub("&#(%d+);", function(d)
        return utf8_char(tonumber(d))
    end)
    s = s:gsub("&(%a+);", function(name)
        return ENTITIES[name] or ("&" .. name .. ";")
    end)
    return s
end

-- HTML → 纯文本，同时收集图片地址
function M.html_to_text(html)
    if type(html) ~= "string" then return "", {} end
    local images = {}
    local s = html
    s = s:gsub("<%s*img[^>]-src%s*=%s*[\"']([^\"']+)[\"'][^>]*>", function(src)
        images[#images + 1] = M.decode_entities(src)
        return " [图] "
    end)
    s = s:gsub("<%s*img[^>]*>", " [图] ")
    s = s:gsub("<%s*br%s*/?%s*>", "\n")
    s = s:gsub("<%s*/%s*p%s*>", "\n")
    s = s:gsub("<%s*/%s*div%s*>", "\n")
    s = s:gsub("<%s*li[^>]*>", "\n• ")
    s = s:gsub("<%s*/%s*li%s*>", "\n")
    s = s:gsub("<%s*/%s*tr%s*>", "\n")
    s = s:gsub("<%s*/%s*td%s*>", " ")
    s = s:gsub("<%s*/%s*h%d%s*>", "\n")
    s = s:gsub("<[^>]+>", "")
    s = M.decode_entities(s)
    s = s:gsub("\r\n", "\n"):gsub("\r", "\n")
    s = s:gsub("[ \t]+", " ")
    s = s:gsub(" *\n *", "\n")
    s = s:gsub("\n\n+", "\n")
    s = s:gsub("^%s+", ""):gsub("%s+$", "")
    return s, images
end

local function first_string(t, keys)
    for _, k in ipairs(keys) do
        local v = t[k]
        if type(v) == "string" and v ~= "" then return v end
        if type(v) == "table" then
            local inner = v.content or v.html or v.text
            if type(inner) == "string" and inner ~= "" then return inner end
        end
    end
    return nil
end

local function option_key(opt, idx)
    local k = opt.key or opt.optionKey or opt.option_key or opt.label or opt.option or opt.code or opt.value
    if k == nil or k == "" then k = string.char(64 + idx) end
    return tostring(k):upper()
end

local function options_from_accessories(q)
    local acc = q.accessories
    if type(acc) ~= "table" then return nil end
    for _, a in ipairs(acc) do
        if type(a) == "table" and a.options ~= nil then
            local opts = a.options
            local list = {}
            if type(opts) == "table" then
                for i, o in ipairs(opts) do
                    local text
                    if type(o) == "string" then
                        text = o
                    elseif type(o) == "table" then
                        text = first_string(o, { "content", "contentHtml", "text", "value" }) or ""
                    end
                    local txt, imgs = M.html_to_text(text or "")
                    list[#list + 1] = { key = string.char(64 + i), text = txt, images = imgs }
                end
            elseif type(opts) == "string" then
                local i = 0
                for line in (opts .. "\n"):gmatch("(.-)\n") do
                    line = line:gsub("^%s+", ""):gsub("%s+$", "")
                    if line ~= "" then
                        i = i + 1
                        local txt, imgs = M.html_to_text(line)
                        list[#list + 1] = { key = string.char(64 + i), text = txt, images = imgs }
                    end
                end
            end
            if #list > 0 then return list end
        end
    end
    return nil
end

-- 判断题（type=5）接口不带选项，前端固定为 A 正确 / B 错误
local JUDGE_TYPE = 5
local function judge_options()
    return {
        { key = "A", text = "正确", images = {} },
        { key = "B", text = "错误", images = {} },
    }
end

local function is_judge_type(q)
    return tonumber(q.type) == JUDGE_TYPE
end

local function normalize_options(q)
    local list = {}
    local opts = q.options
    if type(opts) ~= "table" then opts = q.optionList or q.option_list or q.opts end
    if type(opts) ~= "table" then
        local acc = options_from_accessories(q)
        if acc and #acc > 0 then return acc end
        if is_judge_type(q) then return judge_options() end
        return list
    end
    if #opts > 0 then
        for i, opt in ipairs(opts) do
            if type(opt) == "table" then
                local text = first_string(opt, {
                    "content", "contentHtml", "content_html", "text", "optionContent", "name", "value",
                }) or ""
                local txt, imgs = M.html_to_text(text)
                list[#list + 1] = { key = option_key(opt, i), text = txt, images = imgs }
            elseif type(opt) == "string" then
                local txt, imgs = M.html_to_text(opt)
                list[#list + 1] = { key = string.char(64 + i), text = txt, images = imgs }
            end
        end
    else
        local keys = {}
        for k in pairs(opts) do keys[#keys + 1] = k end
        table.sort(keys)
        for i, k in ipairs(keys) do
            local v = opts[k]
            local text = ""
            if type(v) == "string" then
                text = v
            elseif type(v) == "table" then
                text = first_string(v, { "content", "contentHtml", "text", "value" }) or ""
            end
            local txt, imgs = M.html_to_text(text)
            list[#list + 1] = { key = tostring(k):upper(), text = txt, images = imgs }
        end
    end
    if #list == 0 then
        local acc = options_from_accessories(q)
        if acc and #acc > 0 then return acc end
        if is_judge_type(q) then return judge_options() end
        return list
    end
    return list
end

-- 粉笔 correctAnswer.choice 使用 0 基下标（"0"=A，"0,2"=AC），同时兼容直接是字母的情况
local function choice_to_letters(raw)
    if type(raw) == "table" then
        raw = raw.choice or raw.answer or raw.value or raw.text
    end
    if type(raw) ~= "string" then return nil end
    raw = raw:gsub("%s+", "")
    if raw == "" then return nil end
    local parts = {}
    for token in raw:gmatch("[^,;，；]+") do
        parts[#parts + 1] = token
    end
    if #parts == 0 then return nil end
    local letters = {}
    local all_index = true
    for _, tok in ipairs(parts) do
        if tok:match("^%d+$") then
            local idx = tonumber(tok)
            if not idx or idx < 0 or idx > 25 then
                all_index = false
                break
            end
            letters[#letters + 1] = string.char(65 + idx)
        else
            all_index = false
            break
        end
    end
    if all_index then
        table.sort(letters)
        return table.concat(letters)
    end
    local up = raw:upper():gsub("[^A-Z]", "")
    if up == "" then return nil end
    local t = {}
    for c in up:gmatch(".") do t[#t + 1] = c end
    table.sort(t)
    return table.concat(t)
end

local function normalize_answer(q)
    local ca = q.correctAnswer
    if ca == nil then ca = q.correct_answer end
    if ca == nil then ca = q.answer end
    if ca == nil then ca = q.correctChoice end
    return choice_to_letters(ca)
end

local function normalize_analysis(q)
    local parts = {}
    local sol = q.solution or q.analysis or q.solutionHtml or q.analysisHtml
        or q.explain or q.explanation or q.parse
    if type(sol) == "table" then
        sol = sol.content or sol.html or sol.text
    end
    if type(sol) == "string" and sol ~= "" then
        local txt = M.html_to_text(sol)
        if txt ~= "" then parts[#parts + 1] = txt end
    end
    local acc = q.solutionAccessories
    if type(acc) == "table" then
        for _, a in ipairs(acc) do
            if type(a) == "table" then
                local c = a.content or a.text
                if type(c) == "string" and c ~= "" then
                    local txt = M.html_to_text(c)
                    if txt ~= "" then
                        local label = a.label or a.name
                        if type(label) == "string" and label ~= "" then
                            parts[#parts + 1] = label .. "：" .. txt
                        else
                            parts[#parts + 1] = txt
                        end
                    end
                end
            end
        end
    end
    if #parts == 0 then
        local brief = q.briefSolution or q.brief_solution
        if type(brief) == "string" and brief ~= "" then
            local txt = M.html_to_text(brief)
            if txt ~= "" then parts[#parts + 1] = txt end
        end
    end
    return table.concat(parts, "\n")
end

local function build_material_map(static)
    local map = {}
    if type(static.materials) == "table" then
        for i, m in ipairs(static.materials) do
            if type(m) == "table" then
                local content = m.content or m.materialContent or m.contentHtml or m.text
                if type(content) == "string" then
                    local txt, imgs = M.html_to_text(content)
                    local entry = { text = txt, images = imgs }
                    if m.id ~= nil then map[tostring(m.id)] = entry end
                    if m.materialId ~= nil then map[tostring(m.materialId)] = entry end
                    if m.key ~= nil then map[tostring(m.key)] = entry end
                    map[i] = entry
                end
            end
        end
    end
    return map
end

local function add_images(target, seen, list)
    for _, u in ipairs(list or {}) do
        if type(u) == "string" and u ~= "" and not seen[u] then
            seen[u] = true
            target[#target + 1] = u
        end
    end
end

local function build_question(q, index, materials)
    local stem_html = first_string(q, {
        "content", "stem", "stemHtml", "contentHtml", "question", "questionContent", "title",
    }) or ""
    local stem, stem_imgs = M.html_to_text(stem_html)

    local material = ""
    local material_imgs = {}
    local mid = q.materialId or q.material_id or q.materialKey
    if mid ~= nil then
        local entry = materials[tostring(mid)]
        if type(entry) == "table" then
            material = entry.text or ""
            material_imgs = entry.images or {}
        end
    end
    if material == "" and type(q.material) == "table" then
        local mtxt, mimgs = M.html_to_text(q.material.content or q.material.text or "")
        material = mtxt or ""
        material_imgs = mimgs or {}
    end

    local options = normalize_options(q)
    local images, seen = {}, {}
    add_images(images, seen, material_imgs)
    add_images(images, seen, stem_imgs)
    for _, opt in ipairs(options) do
        add_images(images, seen, opt.images)
    end

    return {
        index = index,
        key = q.key or q.globalId or q.questionId or q.id,
        globalId = q.globalId or q.id,
        qtype = q.type,
        stem = stem,
        options = options,
        answer = normalize_answer(q),
        analysis = normalize_analysis(q),
        material = material,
        material_images = material_imgs,
        images = images,
        raw = q,
    }
end

-- static: 接口返回的静态题目 JSON；want_solution: 是否优先取 solutions
function M.normalize(static, want_solution)
    if type(static) ~= "table" then return nil, "题目数据为空" end
    local raw_list = static.questions
    if want_solution and type(static.solutions) == "table" and #static.solutions > 0 then
        raw_list = static.solutions
    elseif type(raw_list) ~= "table" and type(static.solutions) == "table" then
        raw_list = static.solutions
    end
    if type(raw_list) ~= "table" or #raw_list == 0 then
        return nil, "没有可用的题目"
    end

    local materials = build_material_map(static)
    local list = {}
    for i, q in ipairs(raw_list) do
        if type(q) == "table" then
            local item = build_question(q, #list + 1, materials)
            list[#list + 1] = item
            -- 材料题：把子题展开
            local subs = q.subQuestions_ or q.subQuestions or q.sub_questions
            if type(subs) == "table" then
                for _, sub in ipairs(subs) do
                    if type(sub) == "table" then
                        local child = build_question(sub, #list + 1, materials)
                        if child.material == "" then
                            if item.material ~= "" then
                                child.material = item.material
                                local seen = {}
                                for _, u in ipairs(child.images or {}) do seen[u] = true end
                                for _, u in ipairs(item.material_images or {}) do
                                    if not seen[u] then
                                        seen[u] = true
                                        child.images[#child.images + 1] = u
                                    end
                                end
                            else
                                child.material = item.stem
                            end
                        end
                        list[#list + 1] = child
                    end
                end
            end
        end
    end
    if #list == 0 then return nil, "没有可用的题目" end
    return {
        name = static.name or static.title,
        questions = list,
        count = #list,
    }
end

return M
