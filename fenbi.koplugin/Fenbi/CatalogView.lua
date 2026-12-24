-- Fenbi/CatalogView.lua
-- 专项目录页：展示粉笔考点树，选择专项后按自定义设置开始刷题 / 背题。

local UIManager = require("ui/uimanager")
local Menu = require("ui/widget/menu")
local Device = require("device")

local State = require("Fenbi/State")
local Api = require("Fenbi/Api")
local Ui = require("Fenbi/Ui")
local LoginDialog = require("Fenbi/LoginDialog")
local SettingsDialog = require("Fenbi/SettingsDialog")
local ExamDialog = require("Fenbi/ExamDialog")
local PracticeView = require("Fenbi/PracticeView")

local M = {}

local function truncate(text, max_len)
    if type(text) ~= "string" then return "" end
    if #text <= max_len then return text end
    return text:sub(1, max_len) .. "…"
end

local function count_text(node)
    local c = tonumber(node.count or node.questionCount or node.answerCount)
    if c and c > 0 then
        return string.format("（%d题）", c)
    end
    return ""
end

local function flatten(nodes, depth, expanded, out)
    for _, node in ipairs(nodes or {}) do
        if type(node) == "table" and node.name then
            local children = node.children
            local has_children = type(children) == "table" and #children > 0
            local key = tostring(node.id or node.name)
            local indent = string.rep("　", depth)
            local arrow = has_children and (expanded[key] and "[-] " or "[+] ") or ""
            out[#out + 1] = {
                node = node,
                depth = depth,
                has_children = has_children,
                key = key,
                text = indent .. arrow .. tostring(node.name) .. count_text(node),
            }
            if has_children and expanded[key] then
                flatten(children, depth + 1, expanded, out)
            end
        end
    end
end

local function normalize_tree(nodes)
    if type(nodes) ~= "table" then return nodes end
    for _, node in ipairs(nodes) do
        if type(node) == "table" then
            local children = node.children or node.childrenLabels or node.childList or node.subKeypoints
            if type(children) == "table" and #children > 0 then
                node.children = normalize_tree(children)
            else
                node.children = nil
            end
        end
    end
    return nodes
end

local function load_catalog(prefix)
    local module = State.get("module")
    local filter = "keypoint"
    if type(module) == "table" and type(module.keypoint) == "table" and module.keypoint.type then
        filter = module.keypoint.type
    end

    local mc = Ui.run_loading("正在读取课程配置…", function()
        return Api.get_module_config(prefix)
    end)
    if type(mc) == "table" then
        State.set("module", {
            keypoint = mc.keypoint,
            questionLimits = mc.questionLimits,
            supportDistrict = mc.supportDistrict,
            exerciseMode = mc.exerciseMode,
        })
        if type(mc.keypoint) == "table" and mc.keypoint.type then
            filter = mc.keypoint.type
        end
    end

    local tree, err = Ui.run_loading("正在加载专项目录…", function()
        return Api.get_catalog(prefix, filter)
    end)
    if tree then
        State.debug_log("catalog loaded: filter=%s roots=%d", tostring(filter), #tree)
        return normalize_tree(tree)
    end
    State.debug_log("catalog load failed: filter=%s err=%s", tostring(filter), tostring(err))

    -- 兼容：依次尝试其他过滤类型
    for _, f in ipairs({ "keypoint", "single", "giant" }) do
        if f ~= filter then
            tree, err = Ui.run_loading("正在加载专项目录…", function()
                return Api.get_catalog(prefix, f)
            end)
            if tree then return normalize_tree(tree) end
        end
    end

    -- 最后回退到标签树
    local labels = Ui.run_loading("正在加载专项目录…", function()
        return Api.get_sub_labels(prefix)
    end)
    if type(labels) == "table" and #labels > 0 then
        return normalize_tree(labels)
    end
    return nil, err or "加载专项目录失败"
end

-- 首次使用时与服务端当前考试同步（确定课程 prefix，如 xingce / sydw / shenlun）
local function ensure_exam()
    local exam = State.get("exam")
    if type(exam) == "table" and exam.examCategoryId ~= nil then
        return exam
    end
    local current = Ui.run_loading("正在读取当前考试…", function()
        return Api.get_current_exam()
    end)
    if type(current) == "table" and current.examCategoryId ~= nil then
        State.set("exam", current)
        local prefix = type(current.currentCourse) == "table" and current.currentCourse.prefix
            or (type(current.courses) == "table" and type(current.courses[1]) == "table" and current.courses[1].prefix)
        if type(prefix) == "string" and prefix ~= "" then
            State.set("prefix", prefix)
        end
        State.debug_log("exam synced: id=%s name=%s prefix=%s",
            tostring(current.examCategoryId), tostring(current.name), tostring(State.get("prefix")))
        return current
    end
    return nil
end

local function start_node(prefix, node)
    if type(node) ~= "table" or node.id == nil then
        State.debug_log("start_node: node missing id, name=%s", tostring(node and node.name))
        return Ui.error("该专项缺少练习 ID，无法开始")
    end
    local cfg = State.config()
    local msg = string.format("专项：%s\n%s\n\n是否开始练习？", tostring(node.name or ""), SettingsDialog.summary(cfg))
    Ui.confirm(msg, function()
        State.debug_log("confirm start: node=%s id=%s", tostring(node.name), tostring(node.id))
        local ok, view, err = pcall(PracticeView.start, prefix, node, cfg)
        if not ok then
            State.debug_log("start_node exception: %s", tostring(view))
            return Ui.error("开始练习出错：" .. tostring(view))
        end
        if not view then
            State.debug_log("start_node failed: %s", tostring(err))
            return Ui.error("开始练习失败：" .. tostring(err or "未知错误"))
        end
    end, nil, "开始", "取消")
end

function M.open()
    if not State.is_logged_in() then
        return LoginDialog.open(function(ok)
            if ok then M.open() end
        end)
    end

    Ui.online(function()
        M._show()
    end)
end

function M._show()
    ensure_exam()
    local prefix = State.get("prefix", "xingce")
    local tree, load_err = load_catalog(prefix)

    local menu
    local expanded = {}
    -- 默认展开第一层
    if type(tree) == "table" then
        for _, node in ipairs(tree) do
            if type(node) == "table" and type(node.children) == "table" and #node.children > 0 then
                expanded[tostring(node.id or node.name)] = true
            end
        end
    end

    local function build_items(keep)
        local cfg = State.config()
        local items = {}

        local session = State.get("session")
        if type(session) == "table" and type(session.questions) == "table" and #session.questions > 0 then
            items[#items + 1] = {
                text = string.format("继续上次练习：%s（第 %d/%d 题）",
                    tostring(session.title or "专项练习"), session.index or 1, #session.questions),
                callback = function()
                    UIManager:close(menu)
                    PracticeView.open(session)
                end,
            }
        end

        items[#items + 1] = {
            text = "自定义刷题设置",
            mandatory = SettingsDialog.summary(cfg),
            callback = function()
                SettingsDialog.open(function()
                    local summary = SettingsDialog.summary(State.config())
                    menu.subtitle = summary
                    if menu.title_bar and menu.title_bar.setSubTitle then
                        menu.title_bar:setSubTitle(summary)
                    end
                    menu:switchItemTable(nil, build_items(), keep)
                end)
            end,
        }

        local exam = State.get("exam")
        local exam_text = "切换考试"
        if type(exam) == "table" then
            local label = ExamDialog.exam_label(exam)
            local cname = type(exam.currentCourse) == "table" and exam.currentCourse.name or nil
            if label ~= "" then
                exam_text = "切换考试：" .. label .. (cname and (" · " .. tostring(cname)) or "")
            end
        end
        items[#items + 1] = {
            text = exam_text,
            mandatory = "与粉笔网页端同步的当前考试 / 科目",
            callback = function()
                UIManager:close(menu)
                ExamDialog.open(function()
                    M._show()
                end)
            end,
        }

        local user = State.get_user()
        local user_text = "账号"
        if State.is_logged_in() then
            local name = user and (user.name or user.phone or user.userId)
            user_text = "账号：已登录" .. (name and ("：" .. tostring(name)) or "")
        else
            user_text = "账号：未登录（点按登录）"
        end
        items[#items + 1] = {
            text = user_text,
            callback = function()
                LoginDialog.open(function()
                    if State.is_logged_in() then
                        menu:switchItemTable(nil, build_items(), keep)
                    end
                end)
            end,
        }

        items[#items + 1] = {
            text = "刷新专项目录",
            callback = function()
                UIManager:close(menu)
                M._show()
            end,
        }

        if type(tree) ~= "table" or #tree == 0 then
            items[#items + 1] = {
                text = "目录加载失败，点按重试",
                mandatory = tostring(load_err or "请检查网络后重试"),
                callback = function()
                    UIManager:close(menu)
                    M._show()
                end,
            }
            return items
        end

        local flat = {}
        flatten(tree, 0, expanded, flat)
        for _, entry in ipairs(flat) do
            local node = entry.node
            local has_children = entry.has_children
            items[#items + 1] = {
                text = entry.text,
                node = node,
                has_children = has_children,
                -- 点按任意节点：直接开始练习（含分类节点）
                callback = function()
                    start_node(prefix, node)
                end,
            }
        end
        return items
    end

    if type(tree) ~= "table" or #tree == 0 then
        State.debug_log("catalog empty, err=%s", tostring(load_err))
    end
    menu = Menu:new{
        title = "粉笔刷题 · 行测专项",
        subtitle = SettingsDialog.summary(State.config()),
        item_table = build_items(),
        is_borderless = true,
        covers_fullscreen = true,
        width = Device.screen:getWidth(),
        height = Device.screen:getHeight(),
        onMenuHold = function(_, item)
            -- 长按分类节点：展开 / 折叠子专项（保持菜单打开）
            if type(item) == "table" and item.node and item.has_children then
                local key = tostring(item.node.id or item.node.name)
                expanded[key] = not expanded[key]
                menu:switchItemTable(nil, build_items(), -1)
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
