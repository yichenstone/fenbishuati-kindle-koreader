-- Fenbi/PracticeView.lua
-- 刷题 / 背题界面：展示题干、选项、答案与解析，支持翻题与本地判分。

local Blitbuffer = require("ffi/blitbuffer")
local Font = require("ui/font")
local Geom = require("ui/geometry")
local Size = require("ui/size")
local UIManager = require("ui/uimanager")
local InputContainer = require("ui/widget/container/inputcontainer")
local GestureRange = require("ui/gesturerange")
local FrameContainer = require("ui/widget/container/framecontainer")
local VerticalGroup = require("ui/widget/verticalgroup")
local HorizontalGroup = require("ui/widget/horizontalgroup")
local ScrollTextWidget = require("ui/widget/scrolltextwidget")
local TitleBar = require("ui/widget/titlebar")
local ButtonTable = require("ui/widget/buttontable")
local Device = require("device")
local Screen = Device.screen
local logger = require("logger")

local State = require("Fenbi/State")
local Api = require("Fenbi/Api")
local Parser = require("Fenbi/Parser")
local Ui = require("Fenbi/Ui")

local M = {}

local unpack = table.unpack or unpack

-- 兼容旧版 KOReader：没有 ui/bidi 时直接返回原方向
local ok_bd, BD = pcall(require, "ui/bidi")
if not ok_bd then BD = nil end
local function flip_direction(dir)
    if BD and BD.flipDirectionIfMirroredUILayout then
        return BD.flipDirectionIfMirroredUILayout(dir)
    end
    return dir
end

local PracticeView = InputContainer:extend{
    padding = Size.padding.fullscreen,
    session = nil,
    covers_fullscreen = true,
}

local function sorted_choice(s)
    s = tostring(s or ""):upper():gsub("[^A-Z]", "")
    local t = {}
    for c in s:gmatch(".") do t[#t + 1] = c end
    table.sort(t)
    return table.concat(t)
end

local function is_correct(q, ans)
    if type(q.answer) ~= "string" or q.answer == "" then return nil end
    if type(ans) ~= "string" or ans == "" then return nil end
    return sorted_choice(ans) == sorted_choice(q.answer)
end

local function is_multi(q)
    if q.qtype == 2 then return true end
    if type(q.answer) == "string" and #sorted_choice(q.answer) > 1 then return true end
    return false
end

local function toggle_choice(cur, key, multi)
    cur = cur or ""
    if not multi then
        return cur == key and "" or key
    end
    local set = {}
    for c in cur:gmatch(".") do set[c] = true end
    if set[key] then set[key] = nil else set[key] = true end
    local out = {}
    for c in pairs(set) do out[#out + 1] = c end
    table.sort(out)
    return table.concat(out)
end

local function letters_to_choice(letters)
    letters = sorted_choice(letters)
    if letters == "" then return "" end
    local out = {}
    for c in letters:gmatch(".") do
        out[#out + 1] = tostring(string.byte(c) - 65)
    end
    return table.concat(out, ",")
end

local function option_is_correct(q, key)
    if type(q.answer) ~= "string" then return false end
    return sorted_choice(q.answer):find(key, 1, true) ~= nil
end

-- 答案展示：判断题附带“正确/错误”文字，便于直观确认
local function answer_display(q, letters)
    if type(letters) ~= "string" or letters == "" then return "（暂无）" end
    if tonumber(q.qtype) == 5 then
        local parts = {}
        for c in letters:gmatch(".") do
            local label = c == "A" and "正确" or (c == "B" and "错误" or c)
            parts[#parts + 1] = c .. "（" .. label .. "）"
        end
        return table.concat(parts, " ")
    end
    return letters
end

-- 正文字号（KOReader 字号，Font:getFace 内部会按屏幕 DPI 缩放）
local FONT_MIN, FONT_MAX, FONT_STEP = 12, 32, 2
local FONT_DEFAULT = 16

local function clamp_font_size(n)
    n = math.floor(tonumber(n) or FONT_DEFAULT)
    if n < FONT_MIN then n = FONT_MIN end
    if n > FONT_MAX then n = FONT_MAX end
    return n
end

function M.font_size()
    local cfg = State.config()
    return clamp_font_size(cfg and cfg.fontSize)
end

function PracticeView:init()
    self.screen_size = Screen:getSize()
    self.dimen = Geom:new{ w = self.screen_size.w, h = self.screen_size.h }
    self[1] = FrameContainer:new{
        dimen = Geom:new{
            w = self.screen_size.w,
            h = self.screen_size.h,
        },
        background = Blitbuffer.COLOR_WHITE,
        bordersize = 0,
        padding = 0,
    }
    self[1][1] = self:buildContent()
    if Device:hasKeys() then
        if Device.input and Device.input.group and Device.input.group.Back then
            self.key_events.Close = { { Device.input.group.Back } }
        end
    end
    -- 触摸手势：左右滑翻题，上下滑翻页滚动（正文区域由 ScrollTextWidget 自行处理上下滑）
    local is_touch = Device.isTouchDevice and Device:isTouchDevice()
    if is_touch then
        self.ges_events = self.ges_events or {}
        self.ges_events.Swipe = {
            GestureRange:new{
                ges = "swipe",
                range = function() return self.dimen end,
            },
        }
    end
end

-- 左右滑：west=下一题，east=上一题；上下滑（非正文区域）：翻页滚动
function PracticeView:onSwipe(arg, ges_ev)
    local direction = flip_direction(ges_ev and ges_ev.direction)
    if direction == "west" then
        self:go(1)
        return true
    elseif direction == "east" then
        self:go(-1)
        return true
    elseif direction == "north" then
        if self.scroll_text and self.scroll_text.scrollDown then
            self.scroll_text:scrollDown()
        end
        return true
    elseif direction == "south" then
        if self.scroll_text and self.scroll_text.scrollUp then
            self.scroll_text:scrollUp()
        end
        return true
    end
end

function PracticeView:current()
    local s = self.session
    local idx = math.max(1, math.min(s.index or 1, #s.questions))
    s.index = idx
    return s.questions[idx]
end

function PracticeView:isRevealed(q)
    local s = self.session
    if s.mode == 151 then return true end
    return s.checked and s.checked[tostring(q.index)] == true
end

function PracticeView:selectedSet(q)
    local set = {}
    local ans = self.session.answers and self.session.answers[tostring(q.index)] or ""
    for c in tostring(ans):gmatch(".") do set[c] = true end
    return set
end

-- 判断题兜底：旧会话 / 旧缓存里可能没有选项，进入页面时补上 A 正确 / B 错误
local JUDGE_OPTIONS = {
    { key = "A", text = "正确", images = {} },
    { key = "B", text = "错误", images = {} },
}
local function ensure_options(q)
    if type(q) ~= "table" then return {} end
    if type(q.options) ~= "table" or #q.options == 0 then
        if tonumber(q.qtype) == 5 then
            local opts = {}
            for i, o in ipairs(JUDGE_OPTIONS) do
                opts[i] = { key = o.key, text = o.text, images = {} }
            end
            q.options = opts
        end
    end
    return q.options or {}
end

function PracticeView:getTitle()
    local s = self.session
    local name = s.title or "专项练习"
    -- 粗略截断过长的标题
    if #name > 36 then name = name:sub(1, 36) .. "…" end
    return string.format("%s · %d/%d", name, s.index or 1, #s.questions)
end

function PracticeView:getFontFace()
    return Font:getFace("smallffont", M.font_size())
end

function PracticeView:adjustFontSize(delta)
    local size = clamp_font_size(M.font_size() + delta)
    if size == M.font_size() then return end
    State.update_config({ fontSize = size })
    self:rebuild()
    Ui.info("正文字号：" .. tostring(size), 1)
end

function PracticeView:getText()
    local s = self.session
    local q = self:current()
    local lines = {}
    local answered, correct, wrong = 0, 0, 0
    for _, qq in ipairs(s.questions) do
        local a = s.answers and s.answers[tostring(qq.index)]
        if a and a ~= "" then
            answered = answered + 1
            local ok = is_correct(qq, a)
            if ok == true then correct = correct + 1 elseif ok == false then wrong = wrong + 1 end
        end
    end
    local mode_text = s.mode == 151 and "背题模式" or "做题模式"
    lines[#lines + 1] = string.format("【%s】第 %d / %d 题　已答 %d　对 %d　错 %d",
        mode_text, s.index, #s.questions, answered, correct, wrong)
    lines[#lines + 1] = ""

    if q.material and q.material ~= "" then
        lines[#lines + 1] = "【材料】"
        lines[#lines + 1] = q.material
        lines[#lines + 1] = ""
    end
    if q.stem and q.stem ~= "" then
        lines[#lines + 1] = q.stem
    end
    local q_opts = ensure_options(q)
    if #q_opts > 0 then
        lines[#lines + 1] = ""
        local sel = self:selectedSet(q)
        for _, opt in ipairs(q_opts) do
            local mark = sel[opt.key] and "【已选】" or ""
            lines[#lines + 1] = opt.key .. ". " .. (opt.text or "") .. mark
        end
    end

    if self:isRevealed(q) then
        lines[#lines + 1] = ""
        local ans = s.answers and s.answers[tostring(q.index)]
        if s.mode == 151 then
            lines[#lines + 1] = "【正确答案】" .. answer_display(q, q.answer)
        else
            local ok = is_correct(q, ans)
            local tail = ""
            if ok == true then tail = "　√ 回答正确" elseif ok == false then tail = "　× 回答错误" end
            lines[#lines + 1] = "【你的答案】" .. ((ans and ans ~= "") and answer_display(q, ans) or "未作答") .. tail
            lines[#lines + 1] = "【正确答案】" .. answer_display(q, q.answer)
        end
        if q.analysis and q.analysis ~= "" then
            lines[#lines + 1] = ""
            lines[#lines + 1] = "【解析】"
            lines[#lines + 1] = q.analysis
        end
    end

    if q.images and #q.images > 0 then
        lines[#lines + 1] = ""
        lines[#lines + 1] = string.format("（本题含 %d 张图片，可点“查看图片”）", #q.images)
    end
    return table.concat(lines, "\n")
end

-- 右侧控制面板：选项按钮（ABCD）、上一题 / 下一题、确认答案、图片、字号调整
-- 面板固定宽度，按钮按两列排布，整体贴在内容区右上角
function PracticeView:buildPanel(panel_w)
    local s = self.session
    local q = self:current()
    local revealed = self:isRevealed(q)
    local rows = {}
    local function push_row(...)
        local row = {}
        for _, b in ipairs({ ... }) do
            if b then row[#row + 1] = b end
        end
        if #row > 0 then rows[#rows + 1] = row end
    end
    local btn_font = 16

    -- 选项按钮：两列一组（A B / C D ...）
    local opts = ensure_options(q)
    if #opts > 0 then
        local sel = self:selectedSet(q)
        local row = {}
        for _, opt in ipairs(opts) do
            local label = opt.key
            if revealed then
                if option_is_correct(q, opt.key) then
                    label = label .. " √"
                elseif sel[opt.key] then
                    label = label .. " ×"
                end
            elseif sel[opt.key] then
                label = label .. " √"
            end
            row[#row + 1] = {
                text = label,
                font_size = btn_font,
                callback = function()
                    if self:isRevealed(self:current()) then return end
                    self:toggleOption(opt.key)
                end,
            }
            if #row == 2 then
                push_row(unpack(row))
                row = {}
            end
        end
        if #row > 0 then push_row(unpack(row)) end
    end

    -- 上一题 / 下一题
    push_row({
        text = "上一题",
        font_size = btn_font,
        enabled = (s.index or 1) > 1,
        callback = function() self:go(-1) end,
    }, {
        text = "下一题",
        font_size = btn_font,
        enabled = (s.index or 1) < #s.questions,
        callback = function() self:go(1) end,
    })

    -- 确认答案 / 重做本题（背题模式无需确认）
    if s.mode ~= 151 then
        if not revealed then
            push_row({
                text = "确认答案",
                font_size = btn_font,
                callback = function() self:checkCurrent() end,
            })
        else
            push_row({
                text = "重做本题",
                font_size = btn_font,
                callback = function() self:redoCurrent() end,
            })
        end
    end

    if q.images and #q.images > 0 then
        push_row({
            text = "查看图片",
            font_size = btn_font,
            callback = function() self:showImage(q.images[1]) end,
        })
    end

    -- 字号调整
    push_row({
        text = "A-",
        font_size = btn_font,
        callback = function() self:adjustFontSize(-FONT_STEP) end,
    }, {
        text = "A+",
        font_size = btn_font,
        callback = function() self:adjustFontSize(FONT_STEP) end,
    })

    -- 做完最后一题后，在字号按钮下方显示「继续练习 / 返回目录」
    if (s.index or 1) >= #s.questions and revealed then
        push_row({
            text = "继续练习",
            font_size = btn_font,
            callback = function() self:continuePractice() end,
        }, {
            text = "返回目录",
            font_size = btn_font,
            callback = function() self:backToCatalog() end,
        })
    end

    return ButtonTable:new{
        width = panel_w,
        buttons = rows,
        show_parent = self,
    }
end

function PracticeView:panelWidth(width)
    local function scaled(n)
        if Screen.scaleBySize then return Screen:scaleBySize(n) end
        return n
    end
    local w = math.floor(width * 0.28)
    local min_w, max_w = scaled(120), scaled(220)
    if w < min_w then w = min_w end
    if w > max_w then w = max_w end
    -- 保证正文区至少还有一定宽度
    local min_body = scaled(160)
    if w > width - min_body then
        w = math.max(scaled(80), width - min_body)
    end
    return w
end

function PracticeView:buildContent()
    local width, height = self.screen_size.w, self.screen_size.h
    local title_bar = TitleBar:new{
        width = width,
        title = self:getTitle(),
        title_shrink_font_to_fit = true,
        close_callback = function() self:onClose() end,
        show_parent = self,
    }
    local sep_h = Size.line.thin
    local content_h = math.max(80, height - title_bar:getSize().h - sep_h)
    local panel_w = self:panelWidth(width)
    local body_w = math.max(80, width - panel_w)

    if self.scroll_text and self.scroll_text.free then
        pcall(self.scroll_text.free, self.scroll_text)
    end
    self.scroll_text = ScrollTextWidget:new{
        text = self:getText(),
        face = self:getFontFace(),
        width = math.max(80, body_w - self.padding * 2),
        height = math.max(60, content_h - self.padding * 2),
        dialog = self,
        justified = false,
    }
    local body = FrameContainer:new{
        dimen = Geom:new{ w = body_w, h = content_h },
        background = Blitbuffer.COLOR_WHITE,
        bordersize = 0,
        padding = self.padding,
        self.scroll_text,
    }
    local panel = FrameContainer:new{
        dimen = Geom:new{ w = panel_w, h = content_h },
        background = Blitbuffer.COLOR_WHITE,
        bordersize = 0,
        padding = Size.padding.default,
        VerticalGroup:new{
            align = "left",
            self:buildPanel(math.max(80, panel_w - Size.padding.default * 2)),
        },
    }
    return VerticalGroup:new{
        align = "left",
        title_bar,
        HorizontalGroup:new{
            align = "top",
            body,
            panel,
        },
    }
end

function PracticeView:rebuild()
    self[1][1] = self:buildContent()
    UIManager:setDirty(self, function()
        return "ui", self[1].dimen
    end)
end

function PracticeView:persist()
    local s = self.session
    State.set("session", s)
end

function PracticeView:go(delta)
    local s = self.session
    local target = math.max(1, math.min(#s.questions, (s.index or 1) + delta))
    if target == s.index then return end
    s.index = target
    self:persist()
    self:rebuild()
end

function PracticeView:toggleOption(key)
    local s = self.session
    local q = self:current()
    local idx = tostring(q.index)
    s.answers = s.answers or {}
    s.answers[idx] = toggle_choice(s.answers[idx], key, is_multi(q))
    self:rebuild()
end

function PracticeView:ensureSolutions()
    local s = self.session
    if s.solutions_loaded then return true end
    local prefix, key = s.prefix, s.key
    local sol, err = Ui.run_loading("正在获取答案与解析…", function()
        local r, e = Api.get_solution(prefix, key)
        return r, e
    end)
    if not sol and s.exercise then
        -- 网页端需先交卷才能看解析：尽力同步作答并交卷后重试
        Ui.run_loading("正在提交答卷…", function()
            local payload = {}
            for _, q in ipairs(s.questions) do
                local ans = s.answers and s.answers[tostring(q.index)]
                if ans and ans ~= "" then
                    payload[#payload + 1] = {
                        key = q.globalId or q.key,
                        time = 1,
                        answer = { choice = letters_to_choice(ans), type = 201 },
                    }
                end
            end
            if #payload > 0 then
                Api.sync_answer(s.exercise, prefix, payload)
            end
            return Api.submit_exercise(s.exercise, prefix)
        end)
        sol, err = Ui.run_loading("正在获取答案与解析…", function()
            local r, e = Api.get_solution(prefix, key)
            return r, e
        end)
    end
    if not sol then
        return nil, err or "获取解析失败"
    end
    local static_url = Api.resolve_static_url(sol, prefix, "solution")
    if not static_url then
        return nil, "解析数据地址缺失"
    end
    local static, ferr = Ui.run_loading("正在加载解析数据…", function()
        return Api.fetch_static(static_url, prefix, "Solution")
    end)
    if not static then
        return nil, ferr or "解析数据为空"
    end
    local normalized, nerr = Parser.normalize(static, true)
    if not normalized then
        return nil, nerr or "解析题目失败"
    end
    local by_index, by_gid = {}, {}
    for _, nq in ipairs(normalized.questions) do
        by_index[nq.index] = nq
        if nq.globalId ~= nil then by_gid[tostring(nq.globalId)] = nq end
    end
    for i, q in ipairs(s.questions) do
        local nq = (q.globalId ~= nil and by_gid[tostring(q.globalId)]) or by_index[i]
        if nq then
            if nq.answer then q.answer = nq.answer end
            if nq.analysis and nq.analysis ~= "" then q.analysis = nq.analysis end
            if (not q.stem or q.stem == "") and nq.stem then q.stem = nq.stem end
            if (not q.options or #q.options == 0) and nq.options and #nq.options > 0 then
                q.options = nq.options
            end
            if (not q.material or q.material == "") and nq.material then q.material = nq.material end
            nq.raw = nil
        end
    end
    s.solutions_loaded = true
    self:persist()
    return true
end

function PracticeView:checkCurrent()
    local s = self.session
    local q = self:current()
    local idx = tostring(q.index)
    local ans = s.answers and s.answers[idx]
    if not ans or ans == "" then
        return Ui.info("请先选择答案", 2)
    end
    if not s.solutions_loaded and q.answer == nil then
        local ok, err = self:ensureSolutions()
        if not ok then
            return Ui.error("获取答案与解析失败：" .. tostring(err), 4)
        end
    end
    s.checked = s.checked or {}
    s.checked[idx] = true
    self:persist()
    self:rebuild()
end

function PracticeView:redoCurrent()
    local s = self.session
    local q = self:current()
    local idx = tostring(q.index)
    if s.answers then s.answers[idx] = nil end
    if s.checked then s.checked[idx] = nil end
    self:persist()
    self:rebuild()
end

function PracticeView:continuePractice()
    local s = self.session
    local prefix = s.prefix or State.get("prefix", "xingce")
    local keypoint = { id = s.keypointId, name = s.title }
    if keypoint.id == nil then
        return Ui.error("缺少专项信息，无法继续练习", 4)
    end
    -- 按当前设置对同一专项重新组题（M.start 会保存新会话并打开新的刷题页）
    local view, err = M.start(prefix, keypoint, State.config())
    if not view then
        return Ui.error("继续练习失败：" .. tostring(err or "未知错误"), 5)
    end
    if view ~= self then
        UIManager:close(self)
    end
    return view
end

-- 保存进度并返回专项目录
function PracticeView:backToCatalog()
    self:persist()
    UIManager:close(self)
    local ok, CatalogView = pcall(require, "Fenbi/CatalogView")
    if ok and CatalogView and CatalogView.open then
        CatalogView.open()
    else
        Ui.error("打开专项目录失败")
    end
    return true
end

function PracticeView:showImage(url)
    url = require("Fenbi/Http").normalize_url(url)
    if not url then return Ui.error("图片地址无效") end
    local file = State.file_path("qimg.img")
    local ok, err = Ui.run_loading("正在下载图片…", function()
        local resp, e = require("Fenbi/Http").request({
            url = url,
            headers = {
                ["User-Agent"] = "Mozilla/5.0 (Windows NT 10.0; Win64; x64) AppleWebKit/537.36",
                ["Referer"] = "https://www.fenbi.com/",
            },
            block_timeout = 20,
            total_timeout = 60,
        })
        if not resp then return nil, e end
        if resp.code ~= 200 then return nil, "HTTP " .. tostring(resp.code) end
        local f = io.open(file, "wb")
        if not f then return nil, "无法写入文件" end
        f:write(resp.body)
        f:close()
        return true
    end)
    if not ok then
        return Ui.error("图片下载失败：" .. tostring(err) .. "\n" .. url, 5)
    end
    local okv, ImageViewer = pcall(require, "ui/widget/imageviewer")
    if okv and ImageViewer then
        local ok2, viewer = pcall(ImageViewer.new, ImageViewer, { file = file })
        if ok2 and viewer then
            UIManager:show(viewer)
            return
        end
    end
    Ui.info("图片已保存到：\n" .. file, 5)
end

function PracticeView:onScrollUp()
    if self.scroll_text and self.scroll_text.scrollUp then
        self.scroll_text:scrollUp()
        return true
    end
end

function PracticeView:onScrollDown()
    if self.scroll_text and self.scroll_text.scrollDown then
        self.scroll_text:scrollDown()
        return true
    end
end

function PracticeView:onClose()
    self:persist()
    UIManager:close(self)
    return true
end

function PracticeView:onCloseWidget()
    if self.scroll_text and self.scroll_text.free then
        pcall(self.scroll_text.free, self.scroll_text)
        self.scroll_text = nil
    end
    UIManager:setDirty(nil, function()
        return "ui", self[1].dimen
    end)
end

--------------------------------------------------------------------------------
-- 模块入口
--------------------------------------------------------------------------------

function M.open(session)
    if type(session) == "table" and type(session.questions) == "table" then
        for _, q in ipairs(session.questions) do
            ensure_options(q)
        end
    end
    local view = PracticeView:new{ session = session }
    -- 进入刷题页时做一次全屏完全刷新（full），清掉上一层菜单/页面留下的残影
    UIManager:show(view, "full")
    return view
end

-- 根据考点与自定义配置生成一组题并打开练习界面
function M.start(prefix, keypoint, cfg)
    cfg = cfg or State.config()
    State.debug_log("start practice: prefix=%s keypointId=%s name=%s", tostring(prefix), tostring(keypoint and keypoint.id), tostring(keypoint and keypoint.name))
    local mode = (cfg.mode == 151) and 151 or 3
    local limit = math.floor(tonumber(cfg.count) or 15)
    if limit < 1 then limit = 15 end
    if limit > 20 then limit = 20 end
    local params = {
        type = (mode == 151) and 151 or 3,
        keypointId = keypoint.id,
        limit = limit,
        exerciseTimeMode = 2,
        yearScope = tonumber(cfg.yearScope) or 0,
        correctRatioLow = tonumber(cfg.correctRatioLow) or 0,
        correctRatioHigh = tonumber(cfg.correctRatioHigh) or 1,
    }
    if cfg.regionMode == "exclude" and type(cfg.excludeDistrictIds) == "table" and #cfg.excludeDistrictIds > 0 then
        params.excludeDistrictIds = table.concat(cfg.excludeDistrictIds, ",")
    end

    local created, err = Ui.run_loading("正在生成题目…", function()
        return Api.create_exercise(prefix, params)
    end)
    if not created then
        State.debug_log("create_exercise failed: %s", tostring(err))
        return nil, "组题失败：" .. tostring(err or "未知错误")
    end
    local key = type(created) == "table" and (created.key or (created.sheet and created.sheet.key)) or nil
    if not key then
        State.debug_log("create_exercise missing key: %s", tostring(created and created.code))
        return nil, "组题失败：未返回练习标识"
    end
    local question_count = type(created) == "table" and created.sheet and tonumber(created.sheet.questionCount) or nil
    if question_count and question_count > 0 and question_count < limit then
        Ui.info(string.format("当前考点下符合要求的题目只有 %d 道（少于设定题量 %d）", question_count, limit), 3)
    end

    local exercise, err2 = Ui.run_loading("正在获取练习信息…", function()
        return Api.get_exercise(prefix, key)
    end)
    if not exercise then
        State.debug_log("get_exercise failed: %s", tostring(err2))
        return nil, "获取练习失败：" .. tostring(err2 or "未知错误")
    end

    local display_type = (mode == 151) and "Memorize" or "Exercise"
    local static_url = Api.resolve_static_url(exercise, prefix, mode == 151 and "solution" or "exercise")
    if not static_url then
        return nil, "练习题目地址缺失"
    end
    local static, err3 = Ui.run_loading("正在加载题目…", function()
        return Api.fetch_static(static_url, prefix, display_type)
    end)
    if not static then
        State.debug_log("fetch_static failed: %s", tostring(err3))
        return nil, "加载题目失败：" .. tostring(err3 or "题目数据为空")
    end

    local normalized, err4 = Parser.normalize(static, mode == 151)
    if not normalized then
        State.debug_log("normalize failed: %s", tostring(err4))
        return nil, "解析题目失败：" .. tostring(err4 or "格式异常")
    end

    local session = {
        title = keypoint.name or "专项练习",
        keypointId = keypoint.id,
        prefix = prefix,
        key = key,
        mode = mode,
        index = 1,
        answers = {},
        checked = {},
        solutions_loaded = (mode == 151),
        questions = normalized.questions,
        exercise = {
            key = key,
            updateUserAnswerUrl = exercise.updateUserAnswerUrl,
            submitUrl = exercise.submitUrl,
            name = exercise.name,
        },
        started_at = os.time(),
    }
    for _, q in ipairs(session.questions) do q.raw = nil end
    if #session.questions == 0 then
        State.debug_log("start practice failed: empty questions")
        return nil, "题目数据为空（未解析到题目）"
    end

    State.set("session", session)
    logger.info("[Fenbi] practice session created:", key, "questions:", #session.questions)
    local ok, view = pcall(M.open, session)
    if not ok or not view then
        State.debug_log("open practice view failed: %s", tostring(view))
        return nil, "打开刷题页面失败：" .. tostring(view)
    end
    State.debug_log("practice opened: key=%s questions=%d", tostring(key), #session.questions)
    return view
end

return M
