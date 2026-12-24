-- Fenbi/LoginDialog.lua
-- 粉笔账号登录：短信验证码（主）/ 账号密码 / 粘贴 Cookie。

local UIManager = require("ui/uimanager")
local ButtonDialog = require("ui/widget/buttondialog")
local InputDialog = require("ui/widget/inputdialog")

local State = require("Fenbi/State")
local Api = require("Fenbi/Api")
local Ui = require("Fenbi/Ui")

local M = {}

M.on_done = nil

local function notify_done(ok)
    local cb = M.on_done
    M.on_done = nil
    if type(cb) == "function" then cb(ok) end
end

local function finish_login()
    local user, err = Ui.run_loading("正在获取账号信息…", function()
        return Api.get_user()
    end)
    local msg
    if type(user) == "table" then
        State.set_user(user)
        local name = user.name or user.phone or user.userId
        msg = "登录成功" .. (name and ("：" .. tostring(name)) or "")
    else
        msg = "登录成功" .. (err and ("（获取昵称失败：" .. tostring(err) .. "）") or "")
    end
    Ui.info(msg, 3)
    notify_done(true)
end

function M.start_sms_flow(default_phone)
    local phone_dialog
    phone_dialog = InputDialog:new{
        title = "短信验证码登录",
        description = "请输入粉笔账号绑定的手机号",
        input = default_phone or "",
        input_type = "number",
        buttons = { {
            {
                text = "取消",
                callback = function() UIManager:close(phone_dialog) end,
            },
            {
                text = "获取验证码",
                is_enter_default = true,
                callback = function()
                    local phone = phone_dialog:getInputText():gsub("%s+", "")
                    if not phone:match("^1%d%d%d%d%d%d%d%d%d%d$") then
                        return Ui.error("请输入 11 位手机号")
                    end
                    UIManager:close(phone_dialog)
                    local ok, err = Ui.run_loading("正在发送验证码…", function()
                        local r, e = Api.send_login_code(phone)
                        return r, e
                    end)
                    if not ok then
                        return Ui.error("发送验证码失败：" .. tostring(err or "未知错误"), 4)
                    end
                    M.start_code_flow(phone)
                end,
            },
        } },
    }
    UIManager:show(phone_dialog)
    phone_dialog:onShowKeyboard()
end

function M.start_code_flow(phone)
    local code_dialog
    code_dialog = InputDialog:new{
        title = "输入短信验证码",
        description = "验证码已发送至 " .. phone .. "\n请输入 6 位验证码",
        input_type = "number",
        buttons = { {
            {
                text = "取消",
                callback = function() UIManager:close(code_dialog) end,
            },
            {
                text = "登录",
                is_enter_default = true,
                callback = function()
                    local code = code_dialog:getInputText():gsub("%s+", "")
                    if not code:match("^%d+$") then
                        return Ui.error("请输入数字验证码")
                    end
                    UIManager:close(code_dialog)
                    local res, err = Ui.run_loading("正在登录…", function()
                        local r, e = Api.login_with_code(phone, code)
                        return r, e
                    end)
                    if not res then
                        return Ui.error("登录失败：" .. tostring(err or "未知错误"), 4)
                    end
                    finish_login()
                end,
            },
        } },
    }
    UIManager:show(code_dialog)
    code_dialog:onShowKeyboard()
end

function M.start_password_flow(default_phone)
    local phone_dialog
    phone_dialog = InputDialog:new{
        title = "账号密码登录（1/2）",
        description = "请输入手机号或邮箱",
        input = default_phone or "",
        buttons = { {
            {
                text = "取消",
                callback = function() UIManager:close(phone_dialog) end,
            },
            {
                text = "下一步",
                is_enter_default = true,
                callback = function()
                    local account = phone_dialog:getInputText():gsub("%s+", "")
                    if account == "" then
                        return Ui.error("请输入手机号或邮箱")
                    end
                    UIManager:close(phone_dialog)
                    M.start_password_input(account)
                end,
            },
        } },
    }
    UIManager:show(phone_dialog)
    phone_dialog:onShowKeyboard()
end

function M.start_password_input(account)
    local pwd_dialog
    pwd_dialog = InputDialog:new{
        title = "账号密码登录（2/2）",
        description = "账号：" .. account .. "\n请输入密码",
        input_type = "password",
        buttons = { {
            {
                text = "取消",
                callback = function() UIManager:close(pwd_dialog) end,
            },
            {
                text = "登录",
                is_enter_default = true,
                callback = function()
                    local password = pwd_dialog:getInputText()
                    if not password or password == "" then
                        return Ui.error("请输入密码")
                    end
                    UIManager:close(pwd_dialog)
                    local res, err = Ui.run_loading("正在登录…", function()
                        local r, e = Api.login_with_password(account, password)
                        return r, e
                    end)
                    if not res then
                        return Ui.error("登录失败：" .. tostring(err or "未知错误"), 4)
                    end
                    finish_login()
                end,
            },
        } },
    }
    UIManager:show(pwd_dialog)
    pwd_dialog:onShowKeyboard()
end

function M.start_cookie_flow()
    local cookie_dialog
    cookie_dialog = InputDialog:new{
        title = "粘贴 Cookie 登录",
        description = "可在已登录粉笔网页的浏览器中复制 Cookie 粘贴到这里",
        input = State.get_cookies() or "",
        buttons = { {
            {
                text = "取消",
                callback = function() UIManager:close(cookie_dialog) end,
            },
            {
                text = "保存并验证",
                is_enter_default = true,
                callback = function()
                    local raw = cookie_dialog:getInputText() or ""
                    raw = raw:gsub("^%s+", ""):gsub("%s+$", "")
                    raw = raw:gsub("[\r\n]+", "")
                    raw = raw:gsub("^[Cc]ookie:%s*", "")
                    if raw == "" then
                        return Ui.error("Cookie 不能为空")
                    end
                    UIManager:close(cookie_dialog)
                    State.set_cookies(raw)
                    local user, err = Ui.run_loading("正在验证 Cookie…", function()
                        return Api.get_user()
                    end)
                    if type(user) ~= "table" then
                        State.clear_login()
                        return Ui.error("Cookie 无效或已过期：" .. tostring(err or "未知错误"), 4)
                    end
                    State.set_user(user)
                    Ui.info("登录成功：" .. tostring(user.name or user.phone or user.userId or ""), 3)
                    notify_done(true)
                end,
            },
        } },
    }
    UIManager:show(cookie_dialog)
    cookie_dialog:onShowKeyboard()
end

function M.open(on_done)
    M.on_done = on_done
    local dialog
    local logged = State.is_logged_in()
    local user = State.get_user()
    local status = "未登录"
    if logged then
        local name = user and (user.name or user.phone or user.userId)
        status = "已登录" .. (name and ("：" .. tostring(name)) or "")
    end

    local buttons = {}
    if logged then
        table.insert(buttons, { {
            text = "重新登录（短信验证码）",
            callback = function()
                UIManager:close(dialog)
                M.start_sms_flow(user and user.phone or nil)
            end,
        } })
        table.insert(buttons, { {
            text = "退出登录",
            callback = function()
                UIManager:close(dialog)
                Ui.confirm("确定退出当前粉笔账号？", function()
                    Ui.run_loading("正在退出…", function() return Api.logout() end)
                    Ui.info("已退出登录", 2)
                    notify_done(false)
                end)
            end,
        } })
    else
        table.insert(buttons, { {
            text = "短信验证码登录",
            callback = function()
                UIManager:close(dialog)
                M.start_sms_flow()
            end,
        } })
        table.insert(buttons, { {
            text = "账号密码登录",
            callback = function()
                UIManager:close(dialog)
                M.start_password_flow()
            end,
        } })
        table.insert(buttons, { {
            text = "粘贴 Cookie 登录",
            callback = function()
                UIManager:close(dialog)
                M.start_cookie_flow()
            end,
        } })
    end
    table.insert(buttons, { {
        text = "关闭",
        callback = function() UIManager:close(dialog) end,
    } })

    dialog = ButtonDialog:new{
        title = "粉笔账号 · " .. status,
        title_align = "center",
        buttons = buttons,
    }
    UIManager:show(dialog)
    return dialog
end

return M
