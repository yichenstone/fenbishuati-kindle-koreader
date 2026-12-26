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
local HorizontalSpan = require("ui/widget/horizontalspan")
local VerticalSpan = require("ui/widget/verticalspan")
local ScrollTextWidget = require("ui/widget/scrolltextwidget")
local ImageWidget = require("ui/widget/imagewidget")
local CenterContainer = require("ui/widget/container/centercontainer")
local TitleBar = require("ui/widget/titlebar")
local ButtonTable = require("ui/widget/buttontable")
local Device = require("device")
local Screen = Device.screen
local logger = require("logger")
local ok_ffiutil, FFIUtil = pcall(require, "ffi/util")
if not ok_ffiutil then FFIUtil = nil end

local State = require("Fenbi/State")
local Api = require("Fenbi/Api")
local Parser = require("Fenbi/Parser")
local Ui = require("Fenbi/Ui")
local Http = require("Fenbi/Http")
local Images = require("Fenbi/Images")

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

local function scaled_by_size(n)
    if Screen and Screen.scaleBySize then
        return math.floor(Screen:scaleBySize(n))
    end
    return n
end

-- 可点击的图片缩略项：点一下放大查看该图片
local ImageTap = InputContainer:extend{ align = "center" }

function ImageTap:init()
    self.ges_events = {
        Tap = {
            GestureRange:new{
                ges = "tap",
                range = function() return self.dimen end,
            },
        },
    }
end

function ImageTap:onTap()
    if self.callback then self.callback() end
    return true
end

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
    -- 粉笔题型：2 = 多选题（兼容字符串 "2"）
    if tonumber(q.qtype) == 2 then return true end
    if type(q.answer) == "string" and #sorted_choice(q.answer) > 1 then return true end
    return false
end

-- 题型文案：粉笔题型 1 单选 / 2 多选 / 3 不定项 / 5 判断
local QTYPE_LABELS = {
    [1] = "单选题",
    [2] = "多选题",
    [3] = "不定项选择题",
    [5] = "判断题",
}
local function type_label(q)
    local t = tonumber(q.qtype)
    if t == 5 then return "判断题" end
    if t and QTYPE_LABELS[t] then return QTYPE_LABELS[t] end
    if is_multi(q) then return "多选题" end
    return "单选题"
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

-- 单题用时上限（秒）：超过即按上限计，避免设备休眠 / 挂起的时间被算进做题用时
local MAX_QUESTION_TIME = 600

local function clamp_question_time(t)
    t = math.floor(tonumber(t) or 1)
    if t < 1 then t = 1 end
    if t > MAX_QUESTION_TIME then t = MAX_QUESTION_TIME end
    return t
end

-- 单题作答同步载荷（key 用题目 globalId，choice 为 0 基下标，time 为本题用时秒数）
local function answer_item(q, ans)
    local key = q.globalId or q.key
    if key == nil or tostring(key) == "" then return nil end
    return {
        key = key,
        time = clamp_question_time(q.time),
        answer = { choice = letters_to_choice(ans), type = 201 },
    }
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

-- 预取当前题图片（仅下载尚未缓存的；同步执行带加载提示）
local function prefetch_images(session)
    if type(session) ~= "table" or type(session.questions) ~= "table" then return end
    local q = session.questions[session.index or 1]
    if not (q and type(q.images) == "table" and #q.images > 0) then return end
    local missing, seen = {}, {}
    for _, url in ipairs(q.images) do
        if not Images.cached_path(url) then
            local nu = Http.normalize_url(url)
            if nu and not seen[nu] then
                seen[nu] = true
                missing[#missing + 1] = nu
            end
        end
    end
    if #missing == 0 then return end
    Ui.run_loading("正在加载题目图片…", function()
        for _, url in ipairs(missing) do
            Images.fetch(url, { block_timeout = 10, total_timeout = 20 })
        end
        return true
    end)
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

function PracticeView:getText(images_shown_count)
    local s = self.session
    local q = self:current()
    local lines = {}
    local answered, correct, wrong = 0, 0, 0
    for _, qq in ipairs(s.questions) do
        local idx = tostring(qq.index)
        local a = s.answers and s.answers[idx]
        -- 做题模式只统计「已确认答案」的题：仅选中选项但未点击确认不计入
        local confirmed = s.mode == 151 or (s.checked and s.checked[idx] == true)
        if a and a ~= "" and confirmed then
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
    lines[#lines + 1] = "【" .. type_label(q) .. "】"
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

    if q.images and #q.images > 0 and (tonumber(images_shown_count) or 0) < #q.images then
        lines[#lines + 1] = ""
        lines[#lines + 1] = string.format(
            "（本题含 %d 张图片，已加载 %d 张，其余加载失败，可点“查看图片”重试）",
            #q.images, tonumber(images_shown_count) or 0)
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

-- 屏幕坏线避让：把整行切成 [正文 | 空白中缝 | 控制面板] 三段，
-- 让坏线正好落在空白中缝里，正文与按钮分列两侧互不遮挡。
-- 关闭避让时退回原来的 [正文 | 控制面板] 两栏布局。
function PracticeView:deadLineLayout(width)
    local cfg = State.config()
    if not (cfg and cfg.deadLineAvoid) then
        local panel_w = self:panelWidth(width)
        return math.max(80, width - panel_w), 0, panel_w
    end
    local function scaled(n)
        if Screen.scaleBySize then return Screen:scaleBySize(n) end
        return n
    end
    local center = tonumber(cfg.deadLineCenter) or 0.605
    local gutter_ratio = tonumber(cfg.deadLineWidth) or 0.11
    if center < 0.2 then center = 0.2 end
    if center > 0.8 then center = 0.8 end
    if gutter_ratio < 0.02 then gutter_ratio = 0.02 end
    if gutter_ratio > 0.4 then gutter_ratio = 0.4 end
    local half = gutter_ratio / 2
    local min_body = scaled(160)
    local min_panel = scaled(120)
    local gutter_l = math.floor(width * (center - half))
    local gutter_r = math.ceil(width * (center + half))
    -- 极端窄屏下保证正文与面板都有可用宽度
    if gutter_l < min_body then gutter_l = math.min(min_body, math.floor(width * 0.6)) end
    if gutter_r > width - min_panel then gutter_r = math.max(width - min_panel, math.ceil(width * 0.4)) end
    if gutter_r < gutter_l then gutter_l, gutter_r = gutter_r, gutter_l end
    local body_w = math.max(80, gutter_l)
    local panel_w = math.max(80, width - gutter_r)
    local gutter_w = math.max(0, width - body_w - panel_w)
    return body_w, gutter_w, panel_w
end

function PracticeView:currentImageEntries()
    local q = self:current()
    local entries = {}
    if q and type(q.images) == "table" then
        for _, url in ipairs(q.images) do
            local path = Images.cached_path(url)
            if path then
                entries[#entries + 1] = { url = url, path = path }
            end
        end
    end
    return entries
end

-- 在当前题正文上方直接排布缩略图（点任意一张可放大查看）。
-- 返回：装好的图片区 widget（无图/无可用缓存时为 nil）和它占用的高度。
function PracticeView:buildImageArea(entries, avail_w, avail_h)
    if type(entries) ~= "table" or #entries == 0 then return nil, 0 end
    if avail_w < 80 or avail_h < 80 then return nil, 0 end
    local gap = math.max(2, scaled_by_size(6))
    local max_h = math.floor(avail_h * 0.42)
    local n = #entries
    local cols, cell_w, cell_h
    if n == 1 then
        cols = 1
        cell_w = avail_w
        cell_h = math.max(24, math.min(math.floor(avail_w * 0.75), max_h))
    else
        local min_cell = math.max(48, scaled_by_size(72))
        cols = math.floor((avail_w + gap) / (min_cell + gap))
        if cols < 1 then cols = 1 end
        if cols > n then cols = n end
        if cols > 4 then cols = 4 end
        cell_w = math.floor((avail_w - gap * (cols - 1)) / cols)
        local rows_n = math.ceil(n / cols)
        cell_h = math.min(cell_w, scaled_by_size(120))
        local total_tmp = rows_n * cell_h + gap * (rows_n - 1)
        if total_tmp > max_h and rows_n > 0 then
            local avail = max_h - gap * (rows_n - 1)
            cell_h = math.max(24, math.floor(avail / rows_n))
            cell_w = math.min(cell_w, math.max(cell_h, math.floor(cell_h * 1.6)))
        end
    end
    local rows = math.ceil(n / cols)
    local total_h = rows * cell_h + gap * (rows - 1)
    local max_total = math.max(48, math.floor(avail_h * 0.5))
    if total_h > max_total then
        local avail = max_total - gap * (rows - 1)
        cell_h = math.max(20, math.floor(avail / rows))
        total_h = rows * cell_h + gap * (rows - 1)
    end
    if cell_h < 20 or cell_w < 20 then return nil, 0 end

    local content = VerticalGroup:new{ align = "center" }
    for r = 1, rows do
        local row_tbl = { align = "center" }
        local added = 0
        for c = 1, cols do
            local idx = (r - 1) * cols + c
            if idx <= n then
                if added > 0 then
                    row_tbl[#row_tbl + 1] = HorizontalSpan:new{ width = gap }
                end
                local entry = entries[idx]
                local tap = ImageTap:new{
                    callback = function()
                        self:showImage(entry.url)
                    end,
                }
                tap[1] = ImageWidget:new{
                    file = entry.path,
                    width = cell_w,
                    height = cell_h,
                    scale_factor = 0,
                    alpha = true,
                    file_do_cache = false,
                }
                row_tbl[#row_tbl + 1] = tap
                added = added + 1
            end
        end
        content[#content + 1] = CenterContainer:new{
            dimen = Geom:new{ w = avail_w, h = cell_h },
            HorizontalGroup:new(row_tbl),
        }
        if r < rows then
            content[#content + 1] = VerticalSpan:new{ width = gap }
        end
    end
    return content, total_h
end

function PracticeView:buildContent()
    local width, height = self.screen_size.w, self.screen_size.h
    local body_w, gutter_w, panel_w = self:deadLineLayout(width)
    -- 标题栏保持全宽（关闭按钮固定在右上角），标题左对齐以避开坏线
    local title_bar = TitleBar:new{
        width = width,
        align = "left",
        title = self:getTitle(),
        title_shrink_font_to_fit = true,
        close_callback = function() self:onClose() end,
        show_parent = self,
    }
    local sep_h = Size.line.thin
    local content_h = math.max(80, height - title_bar:getSize().h - sep_h)

    local pad = self.padding
    local avail_w = math.max(80, body_w - pad * 2)
    local avail_h = math.max(60, content_h - pad * 2)
    local entries = self:currentImageEntries()
    local image_area, image_area_h = self:buildImageArea(entries, avail_w, avail_h)
    local img_gap = image_area and math.max(2, scaled_by_size(6)) or 0
    local text_h = math.max(60, avail_h - (image_area_h or 0) - img_gap)

    if self.image_area and self.image_area.free then
        pcall(self.image_area.free, self.image_area)
    end
    self.image_area = image_area
    if self.scroll_text and self.scroll_text.free then
        pcall(self.scroll_text.free, self.scroll_text)
    end
    self.scroll_text = ScrollTextWidget:new{
        text = self:getText(#entries),
        face = self:getFontFace(),
        width = avail_w,
        height = text_h,
        dialog = self,
        justified = false,
    }
    local body_inner = VerticalGroup:new{ align = "left" }
    if image_area then
        body_inner[#body_inner + 1] = image_area
        body_inner[#body_inner + 1] = VerticalSpan:new{ width = img_gap }
    end
    body_inner[#body_inner + 1] = self.scroll_text
    local body = FrameContainer:new{
        dimen = Geom:new{ w = body_w, h = content_h },
        background = Blitbuffer.COLOR_WHITE,
        bordersize = 0,
        padding = pad,
        body_inner,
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
    -- 空白中缝：标准 spacer，坏线落在此列，不渲染任何文字或控件
    local gutter = HorizontalSpan:new{ width = gutter_w }
    return VerticalGroup:new{
        align = "left",
        title_bar,
        HorizontalGroup:new{
            align = "top",
            body,
            gutter,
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

-- 本组题是否已刷完：
--   做题模式 = 最后一题已确认答案（界面同步显示「继续练习 / 返回目录」）；
--   背题模式 = 已翻到最后一题。
-- 刷完后离开本组时清理题目图片；重复查看 / 新增练习时再按需重新下载。
local function session_finished(s)
    if type(s) ~= "table" or type(s.questions) ~= "table" or #s.questions == 0 then
        return false
    end
    if s.mode == 151 then
        return (s.index or 1) >= #s.questions
    end
    local checked = s.checked
    if type(checked) ~= "table" then return false end
    local last = s.questions[#s.questions]
    return last ~= nil and checked[tostring(last.index)] == true
end

-- 一旦刷完就记住（之后回翻 / 重做仍算本组已完成，离开时照常清理）
function PracticeView:markFinishedIfDone()
    local s = self.session
    if type(s) ~= "table" then return false end
    if s.finished then return true end
    if session_finished(s) then
        s.finished = true
        return true
    end
    return false
end

-- 清理本组题目图片缓存；若当前已有新的一组题，保留新组也会用到的图片
function PracticeView:cleanupImages()
    local s = self.session
    if type(s) ~= "table" then return 0 end
    local keep = nil
    local current = State.get("session")
    if type(current) == "table" and current ~= s then
        keep = Images.session_urls(current)
    end
    local removed = Images.cleanup_session(s, keep)
    removed = removed + Images.cleanup_cache(keep)
    if removed > 0 then
        State.debug_log("practice images cleaned: %d file(s), key=%s", removed, tostring(s.key))
    end
    return removed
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
    -- 切到新题：重新开始计时（做题用时按题统计）
    s.question_started_at = os.time()
    self:markFinishedIfDone()
    prefetch_images(s)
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

-- 收集作答载荷：only_q 为 nil 时收集全部已作答题目，否则只收集该题
function PracticeView:answerPayload(only_q)
    local s = self.session
    local payload = {}
    for _, q in ipairs(s.questions or {}) do
        if only_q == nil or q == only_q then
            local ans = s.answers and s.answers[tostring(q.index)]
            if ans and ans ~= "" then
                local item = answer_item(q, ans)
                if item then payload[#payload + 1] = item end
            end
        end
    end
    return payload
end

-- 异步同步队列：确认答案后立即返回界面，由后台子进程按顺序把作答提交到服务端。
-- 依赖 KOReader 的 fork（ffi/util.runInSubProcess）；当前环境不支持 fork 时退回同步执行。
local sync_queue = {}
local sync_pid = nil
local sync_timer_scheduled = false
local sync_can_fork = FFIUtil ~= nil and FFIUtil.runInSubProcess ~= nil
    and FFIUtil.isSubProcessDone ~= nil

local function sync_schedule(delay)
    if sync_timer_scheduled then return end
    sync_timer_scheduled = true
    UIManager:scheduleIn(delay or 0.1, function()
        sync_timer_scheduled = false
        -- 回收已结束的子进程
        if sync_pid and FFIUtil.isSubProcessDone(sync_pid) then
            sync_pid = nil
        end
        if not sync_pid then
            local job = table.remove(sync_queue, 1)
            if job then
                local pid = FFIUtil.runInSubProcess(function()
                    Api.sync_answer(job.exercise, job.prefix, job.payload)
                end)
                if pid then
                    sync_pid = pid
                else
                    -- fork 失败：退回同步提交，不影响本次作答
                    Api.sync_answer(job.exercise, job.prefix, job.payload)
                end
            end
        end
        if sync_pid or #sync_queue > 0 then
            sync_schedule(sync_pid and 0.3 or 0.1)
        end
    end)
end

-- 增量同步作答到粉笔服务端（尽力而为，失败只记日志，不打断本地刷题）
-- only_q 只同步指定题；blocking=true 时同步执行（用于交卷前必须落地作答的场景）
function PracticeView:syncAnswers(only_q, blocking)
    local s = self.session
    if s.mode == 151 or not s.exercise then return end
    local payload = self:answerPayload(only_q)
    if #payload == 0 then return end
    local prefix = s.prefix or State.get("prefix", "xingce")
    if blocking or not sync_can_fork then
        Api.sync_answer(s.exercise, prefix, payload)
        return
    end
    sync_queue[#sync_queue + 1] = {
        exercise = s.exercise,
        prefix = prefix,
        payload = payload,
    }
    sync_schedule(0)
end

function PracticeView:allChecked(ignore_idx)
    local s = self.session
    if type(s.questions) ~= "table" or #s.questions == 0 then return false end
    if type(s.checked) ~= "table" then return false end
    for _, q in ipairs(s.questions) do
        local idx = tostring(q.index)
        if idx ~= ignore_idx and not s.checked[idx] then return false end
    end
    return true
end

-- 整组题全部确认后再交卷：保证粉笔端记录包含全部作答（而不是只到第一题）
function PracticeView:submitIfComplete()
    local s = self.session
    if s.mode == 151 or s.submitted or not s.exercise then return end
    if not self:allChecked() then return end
    local prefix = s.prefix or State.get("prefix", "xingce")
    local ok, err = Ui.run_loading("正在交卷…", function()
        -- 丢弃本练习尚未发出的异步同步任务，改为一次性同步提交全部作答后再交卷
        for i = #sync_queue, 1, -1 do
            if sync_queue[i].exercise == s.exercise then
                table.remove(sync_queue, i)
            end
        end
        self:syncAnswers(nil, true)
        return Api.submit_exercise(s.exercise, prefix)
    end)
    if ok then
        s.submitted = true
        State.debug_log("exercise submitted: key=%s", tostring(s.key))
    else
        State.debug_log("submit exercise failed: %s", tostring(err))
    end
    self:persist()
end

-- 兼容旧会话（旧版做题模式创建的是网页「做题」练习，静态数据里没有答案与解析）：
-- 需要先交卷再取整份解析，因此只在整组题全部确认后才走这条兜底路径。
function PracticeView:ensureSolutions()
    local s = self.session
    local missing = false
    for _, q in ipairs(s.questions) do
        if q.answer == nil then missing = true; break end
    end
    if not missing then
        s.solutions_loaded = true
        return true
    end

    local prefix, key = s.prefix, s.key
    -- 兜底：网页端需先交卷才能看解析。仅在整组题全部确认后才交卷，
    -- 防止刚答第一题就提前交卷，导致后面题目都显示未作答。
    local cur = self:current()
    if not self:allChecked(cur and tostring(cur.index) or nil) then
        return nil, "获取答案与解析失败，请稍后重试"
    end
    local submitted, serr = Ui.run_loading("正在提交答卷…", function()
        self:syncAnswers(nil, true)
        return Api.submit_exercise(s.exercise, prefix)
    end)
    if not submitted then
        State.debug_log("fallback submit failed: %s", tostring(serr))
    else
        s.submitted = true
    end
    local sol, err = Ui.run_loading("正在获取答案与解析…", function()
        local r, e = Api.get_solution(prefix, key)
        return r, e
    end)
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
    -- 本题用时（秒）：从显示本题到确认答案；切题 / 重做时重置
    local now = os.time()
    local started = tonumber(s.question_started_at)
    local elapsed = started and (now - started) or 1
    q.time = clamp_question_time(elapsed)
    if q.answer == nil then
        -- 旧会话兜底：整组做完后交卷并取解析（新会话的背题静态数据自带答案与解析）
        local ok, err = Ui.run_loading("正在获取答案与解析…", function()
            self:syncAnswers(q, true)
            return self:ensureSolutions()
        end)
        if not ok then
            -- 未确认成功：保留计时起点，下次点击继续累计
            s.question_started_at = started
            return Ui.error("获取答案与解析失败：" .. tostring(err), 4)
        end
    else
        -- 每次确认都把本题作答增量同步到粉笔（网页背题模式的行为），静默进行不弹提示
        self:syncAnswers(q)
    end
    s.question_started_at = nil
    s.checked = s.checked or {}
    s.checked[idx] = true
    self:markFinishedIfDone()
    self:persist()
    self:rebuild()
    self:submitIfComplete()
end

function PracticeView:redoCurrent()
    local s = self.session
    local q = self:current()
    local idx = tostring(q.index)
    if s.answers then s.answers[idx] = nil end
    if s.checked then s.checked[idx] = nil end
    -- 重做重新计时、清掉上次记录的本题用时
    q.time = nil
    s.question_started_at = os.time()
    -- 重做最后一题后本组回到「未刷完」状态
    local last = s.questions and s.questions[#s.questions]
    if s.mode ~= 151 and last and q.index == last.index then
        s.finished = nil
    end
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
    -- 若上一组已全部做完但交卷失败，这里补一次
    self:submitIfComplete()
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
    self:submitIfComplete()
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
    url = Http.normalize_url(url)
    if not url then return Ui.error("图片地址无效") end
    local path = Images.cached_path(url)
    local downloaded = false
    if not path then
        local ok, err = Ui.run_loading("正在下载图片…", function()
            local p, e = Images.fetch(url)
            if not p then return nil, e end
            return p
        end)
        if not ok then
            return Ui.error("图片下载失败：" .. tostring(err or "未知错误") .. "\n" .. url, 5)
        end
        path = ok
        downloaded = true
    end
    local okv, ImageViewer = pcall(require, "ui/widget/imageviewer")
    if okv and ImageViewer then
        local ok2, viewer = pcall(ImageViewer.new, ImageViewer, { file = path })
        if ok2 and viewer then
            if downloaded then
                -- 图片刚下载成功：刷新正文，让缩略图直接显示出来
                self:rebuild()
            end
            UIManager:show(viewer)
            return
        end
    end
    Ui.info("图片已保存到：\n" .. path, 5)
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
    self:submitIfComplete()
    self:persist()
    UIManager:close(self)
    return true
end

-- 休眠期间暂停计时：唤醒后把计时起点顺延，避免把休眠时间算进本题用时
function PracticeView:onSuspend()
    local s = self.session
    if type(s) ~= "table" or s.mode == 151 or s.submitted then return end
    if s.question_started_at and not s.suspended_at then
        s.suspended_at = os.time()
    end
end

function PracticeView:onResume()
    local s = self.session
    if type(s) ~= "table" then return end
    local paused = tonumber(s.suspended_at)
    s.suspended_at = nil
    if paused and s.question_started_at then
        local gap = os.time() - paused
        if gap > 0 then
            s.question_started_at = s.question_started_at + gap
        end
    end
end

function PracticeView:onCloseWidget()
    if self.image_area and self.image_area.free then
        pcall(self.image_area.free, self.image_area)
        self.image_area = nil
    end
    if self.scroll_text and self.scroll_text.free then
        pcall(self.scroll_text.free, self.scroll_text)
        self.scroll_text = nil
    end
    -- 本组题已刷完：离开界面时清理该组下载的图片缓存，避免长期占用本地空间
    if self.session and (self.session.finished or self:markFinishedIfDone()) then
        pcall(self.cleanupImages, self)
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
        -- 兼容旧会话：进入时补一次「是否已刷完」判断，离开时可正常触发清理
        if session.finished == nil and session_finished(session) then
            session.finished = true
        end
        -- 进入页面开始为当前题计时（做题模式用于同步每题用时）；
        -- 每次进入都重置起点，避免上次关闭 / 休眠期间的间隔被算进本题
        if session.mode ~= 151 and not session.submitted then
            session.question_started_at = os.time()
            session.suspended_at = nil
        end
    end
    -- 先把当前题图片缓存下来，页面构建时即可直接显示缩略图
    prefetch_images(session)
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
    -- 无论插件里选的是做题模式还是背题模式，底层都用网页「背题模式」（type=151）组题：
    -- 只有这个模式的静态数据自带每道题的正确答案与解析，且练习本身带交卷地址。
    local params = {
        type = Api.MODE_REMEMBER,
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

    local display_type = "Memorize"
    local static_url = Api.resolve_static_url(exercise, prefix, "solution")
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

    local normalized, err4 = Parser.normalize(static, true)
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
        solutions_loaded = true,
        questions = normalized.questions,
        exercise = {
            key = key,
            updateUserAnswerUrl = exercise.updateUserAnswerUrl,
            submitUrl = exercise.submitUrl,
            name = exercise.name,
        },
        started_at = os.time(),
        question_started_at = os.time(),
    }
    for _, q in ipairs(session.questions) do q.raw = nil end
    if #session.questions == 0 then
        State.debug_log("start practice failed: empty questions")
        return nil, "题目数据为空（未解析到题目）"
    end

    -- 新一组题即将开始：旧练习的图片缓存（与新组不共用的）一并清理
    local prev_session = State.get("session")
    local new_urls = Images.session_urls(session)
    State.set("session", session)
    if type(prev_session) == "table" and prev_session ~= session then
        pcall(Images.cleanup_session, prev_session, new_urls)
        pcall(Images.cleanup_cache, new_urls)
    end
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
