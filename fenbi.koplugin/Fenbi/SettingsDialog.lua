-- Fenbi/SettingsDialog.lua
-- 自定义刷题设置：出题模式、年份、难度（正确率区间）、地区、题量。

local UIManager = require("ui/uimanager")
local Menu = require("ui/widget/menu")
local ButtonDialog = require("ui/widget/buttondialog")
local InputDialog = require("ui/widget/inputdialog")
local Device = require("device")

local State = require("Fenbi/State")
local Api = require("Fenbi/Api")
local Ui = require("Fenbi/Ui")

local M = {}

local MODES = {
    { value = 3, label = "做题模式" },
    { value = 151, label = "背题模式" },
}

local YEARS = {
    { value = 0, label = "不限" },
    { value = 3, label = "近3年" },
    { value = 5, label = "近5年" },
    { value = 10, label = "近10年" },
}

local DEFAULT_LIMITS = { 5, 10, 15, 20 }

local FONT_SIZES = {
    { size = 14, label = "小" },
    { size = 16, label = "标准" },
    { size = 18, label = "大" },
    { size = 20, label = "特大" },
    { size = 24, label = "超大" },
}

local DIFFICULTY_PRESETS = {
    { low = 0, high = 1, label = "不限（0% ~ 100%）" },
    { low = 0.7, high = 1, label = "简单（正确率 70% ~ 100%）" },
    { low = 0.4, high = 0.7, label = "中等（正确率 40% ~ 70%）" },
    { low = 0, high = 0.4, label = "较难（正确率 0% ~ 40%）" },
}

local function mode_label(value)
    for _, m in ipairs(MODES) do
        if m.value == value then return m.label end
    end
    return "做题模式"
end

local function year_label(value)
    for _, y in ipairs(YEARS) do
        if y.value == value then return y.label end
    end
    return "不限"
end

local function percent(v)
    local n = math.floor((tonumber(v) or 0) * 100 + 0.5)
    return tostring(n) .. "%"
end

local function difficulty_label(cfg)
    local low = tonumber(cfg.correctRatioLow) or 0
    local high = tonumber(cfg.correctRatioHigh) or 1
    if low <= 0 and high >= 1 then return "不限" end
    for _, p in ipairs(DIFFICULTY_PRESETS) do
        if math.abs(p.low - low) < 0.001 and math.abs(p.high - high) < 0.001 then
            return p.label
        end
    end
    return percent(low) .. " ~ " .. percent(high)
end

local function font_size_value(cfg)
    return tonumber(cfg.fontSize) or 16
end

local function font_size_label(cfg)
    local n = font_size_value(cfg)
    for _, f in ipairs(FONT_SIZES) do
        if f.size == n then return f.label .. "（" .. tostring(n) .. "）" end
    end
    return tostring(n)
end

local function region_label(cfg)
    if cfg.regionMode ~= "exclude" then return "不限地区" end
    local n = type(cfg.excludeDistrictIds) == "table" and #cfg.excludeDistrictIds or 0
    if n == 0 then return "屏蔽地区（未选择）" end
    return string.format("屏蔽 %d 个地区", n)
end

function M.summary(cfg)
    cfg = cfg or State.config()
    return string.format("%s · %d题 · %s · 难度%s · %s",
        mode_label(cfg.mode), tonumber(cfg.count) or 15, year_label(cfg.yearScope),
        difficulty_label(cfg), region_label(cfg))
end

local function limits()
    local module = State.get("module")
    local raw = type(module) == "table" and module.questionLimits
    local list = {}
    if type(raw) == "table" then
        for _, v in ipairs(raw) do
            local n = tonumber(v)
            -- 粉笔接口限制 limit <= 20，超过会被判为参数不合法
            if n and n > 0 and n <= 20 then list[#list + 1] = math.floor(n) end
        end
    end
    if #list == 0 then
        for _, v in ipairs(DEFAULT_LIMITS) do list[#list + 1] = v end
    end
    table.sort(list)
    return list
end

local function normalize_districts(data)
    local list = {}
    if type(data) ~= "table" then return list end
    if type(data.data) == "table" then data = data.data end
    for _, d in ipairs(data) do
        if type(d) == "table" then
            local id = d.examCategoryId or d.id or d.districtId
            local name = d.name or d.title or d.districtName
            if id ~= nil and name then
                list[#list + 1] = { id = tostring(id), name = tostring(name) }
            end
        end
    end
    return list
end

local function fetch_districts(prefix)
    local exam = State.get("exam")
    if type(exam) ~= "table" or not exam.examCategoryId then
        local e, err = Ui.run_loading("正在获取当前考试类别…", function()
            return Api.get_current_exam()
        end)
        if type(e) == "table" then
            exam = { examCategoryId = e.examCategoryId or e.id, name = e.name or e.path and e.path[#e.path] }
            State.set("exam", exam)
        else
            return nil, err or "无法获取当前考试类别"
        end
    end
    if type(exam) ~= "table" or not exam.examCategoryId then
        return nil, "当前账号未选择考试类别"
    end
    local cached = State.get("districts")
    if type(cached) == "table" and #cached > 0 and State.get("districts_exam_id") == tostring(exam.examCategoryId) then
        return cached
    end
    local data, err = Ui.run_loading("正在加载地区列表…", function()
        return Api.get_districts(prefix, exam.examCategoryId)
    end)
    if not data then return nil, err or "加载地区列表失败" end
    local list = normalize_districts(data)
    if #list == 0 then return nil, "没有可选的地区" end
    State.set("districts", list)
    State.set("districts_exam_id", tostring(exam.examCategoryId))
    return list
end

local function is_excluded(cfg, id)
    for _, v in ipairs(cfg.excludeDistrictIds or {}) do
        if tostring(v) == tostring(id) then return true end
    end
    return false
end

local function open_district_picker(on_change)
    local prefix = State.get("prefix", "xingce")
    local list, err = fetch_districts(prefix)
    if not list then
        return Ui.error(tostring(err or "加载地区失败"), 3)
    end

    local menu
    local function build_items()
        local cfg = State.config()
        local items = {}
        for _, d in ipairs(list) do
            local selected = is_excluded(cfg, d.id)
            items[#items + 1] = {
                text = (selected and "✓ " or "○ ") .. d.name,
                callback = function()
                    local c = State.config()
                    local ids = {}
                    local found = false
                    for _, v in ipairs(c.excludeDistrictIds or {}) do
                        if tostring(v) == tostring(d.id) then
                            found = true
                        else
                            ids[#ids + 1] = v
                        end
                    end
                    if not found then ids[#ids + 1] = d.id end
                    State.update_config({ regionMode = "exclude", excludeDistrictIds = ids })
                    if on_change then on_change() end
                    menu:switchItemTable(nil, build_items(), -1)
                end,
            }
        end
        items[#items + 1] = {
            text = "清空已选地区",
            callback = function()
                State.update_config({ excludeDistrictIds = {} })
                if on_change then on_change() end
                menu:switchItemTable(nil, build_items(), -1)
            end,
        }
        return items
    end

    menu = Menu:new{
        title = "选择要屏蔽的地区（点按切换）",
        item_table = build_items(),
        is_borderless = true,
        covers_fullscreen = true,
        close_callback = function()
            UIManager:close(menu)
            if on_change then on_change() end
        end,
    }
    UIManager:show(menu)
end

local function open_choice_dialog(title, options, current, on_pick)
    local dialog
    local buttons = {}
    for _, opt in ipairs(options) do
        local prefix = (opt.value == current) and "✓ " or ""
        buttons[#buttons + 1] = { {
            text = prefix .. opt.label,
            callback = function()
                UIManager:close(dialog)
                on_pick(opt.value)
            end,
        } }
    end
    buttons[#buttons + 1] = { {
        text = "取消",
        callback = function() UIManager:close(dialog) end,
    } }
    dialog = ButtonDialog:new{
        title = title,
        title_align = "center",
        buttons = buttons,
    }
    UIManager:show(dialog)
end

function M.open(on_change)
    local menu
    local function refresh(keep_index)
        local cfg = State.config()
        local items = {}

        items[#items + 1] = {
            text = "出题模式：" .. mode_label(cfg.mode),
            mandatory = "做题模式：选择答案后判分；背题模式：直接显示答案与解析",
            callback = function()
                local next_value = (cfg.mode == 151) and 3 or 151
                State.update_config({ mode = next_value })
                if on_change then on_change() end
                refresh(-1)
            end,
        }

        items[#items + 1] = {
            text = "出题年份：" .. year_label(cfg.yearScope),
            mandatory = "仅推送所选年份范围内的题目",
            callback = function()
                local options = {}
                for _, y in ipairs(YEARS) do
                    options[#options + 1] = { value = y.value, label = y.label }
                end
                open_choice_dialog("设置出题年份", options, cfg.yearScope, function(value)
                    State.update_config({ yearScope = value })
                    if on_change then on_change() end
                    refresh(-1)
                end)
            end,
        }

        items[#items + 1] = {
            text = "出题难度：" .. difficulty_label(cfg),
            mandatory = "只推送所选正确率范围内的试题",
            callback = function()
                local options = {}
                local current = "__none__"
                for _, p in ipairs(DIFFICULTY_PRESETS) do
                    options[#options + 1] = { value = p.label, label = p.label }
                    if math.abs(p.low - (cfg.correctRatioLow or 0)) < 0.001
                            and math.abs(p.high - (cfg.correctRatioHigh or 1)) < 0.001 then
                        current = p.label
                    end
                end
                options[#options + 1] = { value = "__custom__", label = "自定义正确率区间…" }
                open_choice_dialog("设置出题难度", options, current, function(value)
                    if value == "__custom__" then
                        local dlg
                        dlg = InputDialog:new{
                            title = "自定义正确率区间",
                            description = "格式：下限-上限（百分比），例如 40-70",
                            input = string.format("%d-%d",
                                math.floor((cfg.correctRatioLow or 0) * 100 + 0.5),
                                math.floor((cfg.correctRatioHigh or 1) * 100 + 0.5)),
                            input_type = "string",
                            buttons = { {
                                { text = "取消", callback = function() UIManager:close(dlg) end },
                                { text = "确定", is_enter_default = true, callback = function()
                                    local text = dlg:getInputText() or ""
                                    local low, high = text:match("(%d+)%s*%-%s*(%d+)")
                                    low, high = tonumber(low), tonumber(high)
                                    if not low or not high or low < 0 or high > 100 or low >= high then
                                        return Ui.error("请输入 0~100 之间的区间，例如 40-70")
                                    end
                                    UIManager:close(dlg)
                                    State.update_config({ correctRatioLow = low / 100, correctRatioHigh = high / 100 })
                                    if on_change then on_change() end
                                    refresh(-1)
                                end },
                            } },
                        }
                        UIManager:show(dlg)
                        dlg:onShowKeyboard()
                        return
                    end
                    for _, p in ipairs(DIFFICULTY_PRESETS) do
                        if p.label == value then
                            State.update_config({ correctRatioLow = p.low, correctRatioHigh = p.high })
                            break
                        end
                    end
                    if on_change then on_change() end
                    refresh(-1)
                end)
            end,
        }

        items[#items + 1] = {
            text = "地区筛选：" .. region_label(cfg),
            mandatory = "不限地区：所有地区题目都出现；屏蔽地区：已选地区的题目不再出现",
            callback = function()
                local dialog
                local buttons = {
                    { {
                        text = (cfg.regionMode ~= "exclude" and "✓ " or "") .. "不限地区",
                        callback = function()
                            UIManager:close(dialog)
                            State.update_config({ regionMode = "none" })
                            if on_change then on_change() end
                            refresh(-1)
                        end,
                    } },
                    { {
                        text = (cfg.regionMode == "exclude" and "✓ " or "") .. "屏蔽地区（选择地区）",
                        callback = function()
                            UIManager:close(dialog)
                            open_district_picker(function() refresh(-1) end)
                        end,
                    } },
                    { {
                        text = "取消",
                        callback = function() UIManager:close(dialog) end,
                    } },
                }
                dialog = ButtonDialog:new{
                    title = "地区筛选",
                    title_align = "center",
                    buttons = buttons,
                }
                UIManager:show(dialog)
            end,
        }

        local count_options = {}
        for _, n in ipairs(limits()) do
            count_options[#count_options + 1] = { value = n, label = tostring(n) .. " 题" }
        end
        items[#items + 1] = {
            text = "每组题量：" .. tostring(tonumber(cfg.count) or 15) .. " 题",
            mandatory = "每次开始专项练习时生成的题目数量",
            callback = function()
                open_choice_dialog("设置每组题量", count_options, tonumber(cfg.count) or 15, function(value)
                    State.update_config({ count = tonumber(value) or 15 })
                    if on_change then on_change() end
                    refresh(-1)
                end)
            end,
        }

        local font_options = {}
        for _, f in ipairs(FONT_SIZES) do
            font_options[#font_options + 1] = { value = f.size, label = f.label .. "（" .. f.size .. "）" }
        end
        items[#items + 1] = {
            text = "正文字体大小：" .. font_size_label(cfg),
            mandatory = "题干与解析字号，A-/A+ 可调",
            callback = function()
                open_choice_dialog("设置正文字体大小", font_options, font_size_value(cfg), function(value)
                    State.update_config({ fontSize = tonumber(value) or 16 })
                    if on_change then on_change() end
                    refresh(-1)
                end)
            end,
        }

        items[#items + 1] = {
            text = "屏幕坏线避让：" .. (cfg.deadLineAvoid == true and "已开启" or "已关闭"),
            mandatory = "坏线处留空白，正文左、面板右",
            callback = function()
                State.update_config({ deadLineAvoid = (cfg.deadLineAvoid ~= true) })
                if on_change then on_change() end
                refresh(-1)
            end,
        }

        items[#items + 1] = {
            text = "坏线位置：" .. percent(cfg.deadLineCenter or 0.605),
            mandatory = "坏线中心位置（屏宽 %）",
            callback = function()
                local dlg
                dlg = InputDialog:new{
                    title = "设置坏线位置",
                    description = "输入坏线中心位置（占屏幕宽度的百分比，不含机身边框），例如 61",
                    input = tostring(math.floor((tonumber(cfg.deadLineCenter) or 0.605) * 100 + 0.5)),
                    input_type = "string",
                    buttons = { {
                        { text = "取消", callback = function() UIManager:close(dlg) end },
                        { text = "确定", is_enter_default = true, callback = function()
                            local n = tonumber(dlg:getInputText())
                            if not n or n < 20 or n > 80 then
                                return Ui.error("请输入 20~80 之间的百分比")
                            end
                            UIManager:close(dlg)
                            State.update_config({ deadLineCenter = n / 100 })
                            if on_change then on_change() end
                            refresh(-1)
                        end },
                    } },
                }
                UIManager:show(dlg)
                dlg:onShowKeyboard()
            end,
        }

        items[#items + 1] = {
            text = "中缝宽度：" .. percent(cfg.deadLineWidth or 0.11),
            mandatory = "中缝宽度（屏宽 %）",
            callback = function()
                local dlg
                dlg = InputDialog:new{
                    title = "设置中缝宽度",
                    description = "输入空白中缝占屏幕宽度的百分比（2~40），例如 11",
                    input = tostring(math.floor((tonumber(cfg.deadLineWidth) or 0.11) * 100 + 0.5)),
                    input_type = "string",
                    buttons = { {
                        { text = "取消", callback = function() UIManager:close(dlg) end },
                        { text = "确定", is_enter_default = true, callback = function()
                            local n = tonumber(dlg:getInputText())
                            if not n or n < 2 or n > 40 then
                                return Ui.error("请输入 2~40 之间的百分比")
                            end
                            UIManager:close(dlg)
                            State.update_config({ deadLineWidth = n / 100 })
                            if on_change then on_change() end
                            refresh(-1)
                        end },
                    } },
                }
                UIManager:show(dlg)
                dlg:onShowKeyboard()
            end,
        }

        items[#items + 1] = {
            text = "恢复默认设置",
            callback = function()
                State.reset_config()
                if on_change then on_change() end
                refresh(-1)
            end,
        }

        if menu then
            menu:switchItemTable(nil, items, keep_index)
        end
        return items
    end

    local items = refresh()
    menu = Menu:new{
        title = "自定义刷题设置",
        item_table = items,
        is_borderless = true,
        covers_fullscreen = true,
        width = Device.screen:getWidth(),
        height = Device.screen:getHeight(),
        close_callback = function()
            UIManager:close(menu)
            if on_change then on_change() end
        end,
    }
    UIManager:show(menu)
    return menu
end

return M
