local WidgetContainer = require("ui/widget/container/widgetcontainer")
local Dispatcher = require("dispatcher")
local _ = require("gettext")

local State = require("Fenbi/State")
local Ui = require("Fenbi/Ui")
local CatalogView = require("Fenbi/CatalogView")
local SettingsDialog = require("Fenbi/SettingsDialog")
local LoginDialog = require("Fenbi/LoginDialog")
local PracticeView = require("Fenbi/PracticeView")
local Images = require("Fenbi/Images")

local Fenbi = WidgetContainer:extend{
    name = "粉笔刷题",
}

local dispatcher_registered = false

function Fenbi:init()
    if self.ui then
        if self.ui.menu then
            self.ui.menu:registerToMainMenu(self)
        end
    end
    if not dispatcher_registered then
        dispatcher_registered = true
        self:onDispatcherRegisterActions()
    end
    -- 启动兜底：上一组已完成练习若因异常退出没来得及清理，启动时补清图片缓存
    local ok, removed = pcall(function()
        local session = State.get("session")
        if type(session) == "table" and session.finished == true then
            local n = Images.cleanup_session(session)
            n = n + Images.cleanup_cache(nil)
            return n
        end
        return 0
    end)
    if ok and removed and removed > 0 then
        State.debug_log("startup cleaned %d practice image file(s)", removed)
    end
end

function Fenbi:onDispatcherRegisterActions()
    Dispatcher:registerAction("show_fenbi_practice", {
        category = "none",
        event = "ShowFenbiPractice",
        title = _("粉笔：开始刷题"),
        general = true,
    })
    Dispatcher:registerAction("fenbi_continue_practice", {
        category = "none",
        event = "FenbiContinuePractice",
        title = _("粉笔：继续上次练习"),
        general = true,
    })
end

function Fenbi:ShowFenbiPractice()
    CatalogView.open()
    return true
end

function Fenbi:FenbiContinuePractice()
    self:openContinue()
    return true
end

function Fenbi:openContinue()
    local session = State.get("session")
    if type(session) == "table" and type(session.questions) == "table" and #session.questions > 0 then
        PracticeView.open(session)
    else
        Ui.info("没有上次练习记录", 2)
    end
end

function Fenbi:addToMainMenu(menu_items)
    if not menu_items then return end
    menu_items.fenbi_main = {
        text = "粉笔刷题",
        sorting_hint = "search",
        sub_item_table = {
            {
                text = "开始刷题（专项目录）",
                callback = function() CatalogView.open() end,
            },
            {
                text = "自定义刷题设置",
                callback = function() SettingsDialog.open() end,
            },
            {
                text = "继续上次练习",
                callback = function() self:openContinue() end,
            },
            {
                text = "账号登录 / 切换",
                callback = function() LoginDialog.open() end,
            },
            {
                text = "清除本地登录状态",
                callback = function()
                    Ui.confirm("确定清除本地保存的 Cookie 与用户信息？", function()
                        State.clear_login()
                        Ui.info("已清除登录状态", 2)
                    end)
                end,
            },
            {
                text = "关于",
                callback = function()
                    Ui.info(
                        "粉笔刷题插件 v1.0.0\n\n"
                        .. "功能：\n"
                        .. "1. 登录粉笔账号（短信验证码 / 密码 / Cookie）\n"
                        .. "2. 读取行测专项目录（考点树）\n"
                        .. "3. 自定义出题模式、年份、难度、地区、题量\n"
                        .. "4. 选择专项进行做题或背题，支持查看答案与解析\n"
                        .. "5. 刷题页支持手势：左右滑翻题、上下滑翻页\n"
                        .. "6. 可在 KOReader 手势管理器中绑定「粉笔：开始刷题 / 继续上次练习」\n\n"
                        .. "声明：本插件仅为个人学习工具，题目内容与账号数据均来自粉笔官方接口。"
                    )
                end,
            },
        },
    }
end

return Fenbi
