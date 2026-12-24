-- Fenbi/ExamDialog.lua
-- 切换考试 / 科目：读取当前考试与已选考试，支持浏览全部考试类别（懒加载树）。

local UIManager = require("ui/uimanager")
local Menu = require("ui/widget/menu")
local Device = require("device")

local State = require("Fenbi/State")
local Api = require("Fenbi/Api")
local Ui = require("Fenbi/Ui")

local M = {}

local function trim(s)
    if type(s) ~= "string" then return "" end
    return (s:gsub("^%s+", ""):gsub("%s+$", ""))
end

-- 考试显示名：优先拼接 path（如「公务员 · 笔试 · 国考 · 行政执法类」），否则用 name
function M.exam_label(exam)
    if type(exam) ~= "table" then return "" end
    if type(exam.path) == "table" and #exam.path > 0 then
        local parts = {}
        for _, p in ipairs(exam.path) do
            if type(p) == "string" and p ~= "" then parts[#parts + 1] = p end
        end
        if #parts > 0 then return table.concat(parts, " · ") end
    end
    return tostring(exam.name or "")
end

local function course_prefix_of(exam)
    if type(exam) ~= "table" then return nil end
    local cc = exam.currentCourse
    if type(cc) == "table" and type(cc.prefix) == "string" and cc.prefix ~= "" then
        return cc.prefix
    end
    local courses = exam.courses
    if type(courses) == "table" and type(courses[1]) == "table" and courses[1].prefix then
        return courses[1].prefix
    end
    return nil
end

local function course_name_of(exam)
    if type(exam) ~= "table" then return nil end
    local cc = exam.currentCourse
    if type(cc) == "table" and cc.name then return cc.name end
    return nil
end

-- 保存切换结果到本地状态并清掉与考试相关的缓存
local function apply_current(current, on_changed)
    if type(current) ~= "table" or current.examCategoryId == nil then return nil end
    local prefix = course_prefix_of(current) or State.get("prefix", "xingce")
    State.set("exam", current)
    State.set("prefix", prefix)
    State.set("module", nil)
    State.set("districts", nil)
    State.set("districts_exam_id", nil)
    State.debug_log("exam switched: id=%s name=%s prefix=%s",
        tostring(current.examCategoryId), tostring(current.name), tostring(prefix))
    if on_changed then on_changed(current) end
    return current
end

-- 执行切换并提示结果；成功后回调 on_changed(current)
function M.switch(exam_id, course_prefix, is_selected, on_changed)
    local current, err = Ui.run_loading("正在切换考试…", function()
        return Api.switch_exam(exam_id, course_prefix, is_selected)
    end)
    if type(current) ~= "table" then
        State.debug_log("switch exam failed: id=%s prefix=%s err=%s",
            tostring(exam_id), tostring(course_prefix), tostring(err))
        return Ui.error("切换失败：" .. tostring(err or "未知错误"))
    end
    apply_current(current, on_changed)
    local label = M.exam_label(current)
    local cname = course_name_of(current)
    if cname then label = label .. " · " .. cname end
    Ui.info("已切换考试：" .. label, 3)
    return current
end

function M.open(on_changed)
    Ui.online(function()
        M._show(on_changed)
    end)
end

function M._show(on_changed)
    local current = Ui.run_loading("正在读取考试信息…", function()
        return Api.get_current_exam()
    end)
    if type(current) == "table" and current.examCategoryId ~= nil then
        State.set("exam", current)
    else
        current = State.get("exam")
    end
    local selected = Ui.run_loading("正在读取已选考试…", function()
        return Api.get_selected_exams()
    end)
    if type(selected) ~= "table" then selected = {} end

    local menu
    local function build_items()
        local items = {}
        local cur_id = type(current) == "table" and current.examCategoryId or nil

        items[#items + 1] = {
            text = "当前考试：" .. (M.exam_label(current) ~= "" and M.exam_label(current) or "未知"),
            mandatory = course_name_of(current)
                and ("当前科目：" .. tostring(course_name_of(current)))
                or "点按下方列表切换",
        }

        -- 当前考试下的科目切换
        local courses = type(current) == "table" and current.courses or nil
        if type(courses) == "table" and #courses > 1 then
            for _, c in ipairs(courses) do
                local is_cur = type(current.currentCourse) == "table"
                    and current.currentCourse.prefix == c.prefix
                items[#items + 1] = {
                    text = (is_cur and "√ " or "　") .. "科目：" .. tostring(c.name or c.prefix),
                    callback = function()
                        UIManager:close(menu)
                        M.switch(cur_id, c.prefix, true, on_changed)
                    end,
                }
            end
        end

        items[#items + 1] = {
            text = "已选考试",
            mandatory = #selected > 0 and "点按切换" or "暂无，可从“浏览全部考试”添加",
        }
        for _, ex in ipairs(selected) do
            if type(ex) == "table" and ex.examCategoryId ~= nil then
                local is_cur = cur_id ~= nil and tostring(ex.examCategoryId) == tostring(cur_id)
                local label = M.exam_label(ex)
                if label == "" then label = tostring(ex.name or ex.examCategoryId) end
                items[#items + 1] = {
                    text = (is_cur and "√ " or "　") .. label,
                    mandatory = course_name_of(ex),
                    callback = function()
                        UIManager:close(menu)
                        M.switch(ex.examCategoryId, course_prefix_of(ex), true, on_changed)
                    end,
                }
            end
        end

        items[#items + 1] = {
            text = "浏览全部考试",
            mandatory = "按类别逐级选择",
            callback = function()
                UIManager:close(menu)
                M.open_tree(on_changed)
            end,
        }
        items[#items + 1] = {
            text = "刷新考试列表",
            callback = function()
                UIManager:close(menu)
                M._show(on_changed)
            end,
        }
        items[#items + 1] = {
            text = "关闭",
            callback = function() UIManager:close(menu) end,
        }
        return items
    end

    menu = Menu:new{
        title = "切换考试",
        subtitle = "与粉笔网页端同步当前考试 / 科目",
        item_table = build_items(),
        is_borderless = true,
        covers_fullscreen = true,
        width = Device.screen:getWidth(),
        height = Device.screen:getHeight(),
        close_callback = function()
            UIManager:close(menu)
        end,
    }
    UIManager:show(menu)
    return menu
end

-- 全部考试类别树（懒加载：点击未加载的节点时请求其子节点）
function M.open_tree(on_changed)
    local roots = Ui.run_loading("正在加载考试类别…", function()
        return Api.get_exam_children(0)
    end)
    if type(roots) ~= "table" or #roots == 0 then
        return Ui.error("加载考试类别失败，请检查网络后重试")
    end

    local expanded = {}
    local loaded = {}   -- key -> true 表示已请求过子节点
    local path_names = {}  -- key -> 从根到当前节点的名称路径
    local menu

    local function node_key(node)
        return tostring(node.examCategoryId or node.name)
    end

    local function children_of(node)
        if type(node.children) == "table" then return node.children end
        return nil
    end

    local function flatten(nodes, depth, parent_path, out)
        for _, node in ipairs(nodes or {}) do
            if type(node) == "table" and node.name then
                local key = node_key(node)
                local kids = children_of(node)
                local is_known_empty = loaded[key] and kids ~= nil and #kids == 0
                local has_arrow = not is_known_empty
                local indent = string.rep("　", depth)
                local arrow = has_arrow and (expanded[key] and "[-] " or "[+] ") or ""
                local path = {}
                for _, p in ipairs(parent_path or {}) do path[#path + 1] = p end
                path[#path + 1] = tostring(node.name)
                path_names[key] = table.concat(path, " · ")
                out[#out + 1] = {
                    node = node,
                    key = key,
                    depth = depth,
                    path = path,
                    has_arrow = has_arrow,
                    text = indent .. arrow .. tostring(node.name),
                }
                if kids and expanded[key] then
                    flatten(kids, depth + 1, path, out)
                end
            end
        end
    end

    local function choose_leaf(node, path)
        local label = table.concat(path or { tostring(node.name or "") }, " · ")
        Ui.confirm("切换到考试：\n" .. label .. "\n\n切换后将按新考试的科目重新加载专项目录。", function()
            if menu then UIManager:close(menu) end
            M.switch(node.examCategoryId, nil, false, on_changed)
        end, nil, "切换", "取消")
    end

    local build_items  -- 先声明，供 on_node_tap 调用

    local function on_node_tap(entry)
        -- 点按：只有不带 [+] / [-] 的叶子节点才进入选中确认；
        -- 带箭头的分类节点点按不做任何事（交由长按展开 / 折叠）
        if entry.has_arrow then
            return
        end
        choose_leaf(entry.node, entry.path)
    end

    local function on_node_hold(entry)
        -- 长按：带箭头的分类节点展开 / 折叠（未加载过则先请求子节点）
        if not entry.has_arrow then
            return
        end
        local node = entry.node
        local key = entry.key
        local kids = children_of(node)

        if kids ~= nil then
            if #kids > 0 then
                expanded[key] = not expanded[key]
                menu:switchItemTable(nil, build_items(), -1)
            end
            return
        end

        local children, err = Ui.run_loading("正在加载子类别…", function()
            return Api.get_exam_children(node.examCategoryId)
        end)
        if type(children) ~= "table" then
            return Ui.error("加载考试类别失败：" .. tostring(err or "未知错误"))
        end
        node.children = children
        loaded[key] = true
        if #children > 0 then
            expanded[key] = true
        end
        -- 子节点为空时刷新后箭头消失，变为可点按选中的叶子节点
        menu:switchItemTable(nil, build_items(), -1)
    end

    build_items = function()
        local items = {}
        local flat = {}
        flatten(roots, 0, {}, flat)
        for _, entry in ipairs(flat) do
            items[#items + 1] = {
                text = entry.text,
                node = entry.node,
                entry = entry,
                has_children = true,
                -- 点按叶子会弹确认框，点按分类节点无动作；都保持菜单打开
                keep_menu_open = true,
                callback = function() on_node_tap(entry) end,
            }
        end
        items[#items + 1] = {
            text = "返回考试列表",
            callback = function()
                UIManager:close(menu)
                M._show(on_changed)
            end,
        }
        items[#items + 1] = {
            text = "关闭",
            callback = function() UIManager:close(menu) end,
        }
        return items
    end

    menu = Menu:new{
        title = "全部考试类别",
        subtitle = "点按叶子类别选中，长按分类展开 / 折叠",
        item_table = build_items(),
        is_borderless = true,
        covers_fullscreen = true,
        width = Device.screen:getWidth(),
        height = Device.screen:getHeight(),
        onMenuHold = function(_, item)
            if type(item) == "table" and item.entry then
                on_node_hold(item.entry)
            end
            return true
        end,
        close_callback = function()
            UIManager:close(menu)
        end,
    }
    UIManager:show(menu)
    return menu
end

return M
