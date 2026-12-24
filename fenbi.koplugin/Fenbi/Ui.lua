-- Fenbi/Ui.lua
-- 通用界面辅助：加载提示、消息框、确认框、联网检查。

local UIManager = require("ui/uimanager")
local InfoMessage = require("ui/widget/infomessage")
local ConfirmBox = require("ui/widget/confirmbox")
local logger = require("logger")

local M = {}

function M.loading(text)
    local widget = InfoMessage:new{
        text = text or "加载中…",
        icon = "notice-info",
    }
    UIManager:show(widget)
    UIManager:forceRePaint()
    return widget
end

function M.close(widget)
    if widget then pcall(UIManager.close, UIManager, widget) end
end

function M.info(text, timeout)
    local w = InfoMessage:new{
        text = text,
        icon = "notice-info",
        timeout = timeout,
    }
    UIManager:show(w)
    return w
end

function M.error(text, timeout)
    local w = InfoMessage:new{
        text = text,
        icon = "notice-warning",
        timeout = timeout,
    }
    UIManager:show(w)
    return w
end

function M.confirm(text, ok_cb, cancel_cb, ok_text, cancel_text)
    local dialog
    dialog = ConfirmBox:new{
        text = text,
        ok_text = ok_text or "确定",
        cancel_text = cancel_text or "取消",
        ok_callback = function()
            UIManager:close(dialog)
            if ok_cb then ok_cb() end
        end,
        cancel_callback = function()
            UIManager:close(dialog)
            if cancel_cb then cancel_cb() end
        end,
    }
    UIManager:show(dialog)
    return dialog
end

-- 同步执行耗时操作并显示加载提示，返回 fn 的返回值
function M.run_loading(text, fn)
    local w = M.loading(text)
    local results = { pcall(fn) }
    M.close(w)
    if not results[1] then
        logger.warn("[Fenbi] task error:", results[2])
        return nil, tostring(results[2])
    end
    return results[2], results[3]
end

-- 确保联网后再执行
function M.online(fn)
    local ok, NetworkMgr = pcall(require, "ui/network/manager")
    if ok and NetworkMgr and NetworkMgr.isConnected then
        if NetworkMgr:isConnected() then
            fn()
        else
            NetworkMgr:runWhenConnected(fn)
        end
        return
    end
    fn()
end

return M
