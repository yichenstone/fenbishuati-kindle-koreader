-- Fenbi/State.lua
-- 本地状态持久化：登录 Cookie、用户信息、自定义刷题配置、目录缓存、练习进度。

local DataStorage = require("datastorage")
local Json = require("Fenbi/Json")
local logger = require("logger")

local M = {}

M.dir = nil
M.data = nil
M._dirty = false

local DEFAULT_CONFIG = {
    mode = 3,                 -- 3=做题模式，151=背题模式
    count = 15,               -- 每组题量
    yearScope = 0,            -- 0=不限，3/5/10=近 N 年
    correctRatioLow = 0,      -- 难度：正确率下限（0~1）
    correctRatioHigh = 1,     -- 难度：正确率上限（0~1）
    regionMode = "none",      -- none=不限地区，exclude=屏蔽地区
    excludeDistrictIds = {},
    quantityMode = "global",
    fontSize = 16,            -- 刷题页正文字体大小（KOReader 字号，会按屏幕 DPI 缩放）
    deadLineAvoid = false,    -- 屏幕坏线避让（默认关闭）：在坏线处留空白中缝，正文与面板分列两侧
    deadLineCenter = 0.605,   -- 坏线中心位置（占屏幕宽度的比例，0~1）
    deadLineWidth = 0.11,     -- 空白中缝宽度（占屏幕宽度的比例，0~1），中缝 = center±width/2
}

local DEFAULT_DATA = {
    cookies = "",
    user = nil,
    prefix = "xingce",
    config = nil,
    module = nil,      -- 课程模块配置（questionLimits / keypoint.type 等）
    exam = nil,        -- 当前考试类别（examCategoryId）
    districts = nil,   -- 地区列表缓存
    session = nil,     -- 上次练习进度
}

local function deep_copy(v)
    if type(v) ~= "table" then return v end
    local t = {}
    for k, val in pairs(v) do
        t[k] = deep_copy(val)
    end
    return t
end

local function default_config()
    return deep_copy(DEFAULT_CONFIG)
end

local function ensure_dir()
    if M.dir then return M.dir end
    local base = DataStorage:getDataDir()
    local dir = base .. "/fenbi"
    local lfs_ok, lfs = pcall(require, "libs/libkoreader-lfs")
    if lfs_ok and lfs then
        if lfs.attributes(dir, "mode") ~= "directory" then
            pcall(lfs.mkdir, dir)
        end
    else
        pcall(os.execute, 'mkdir -p "' .. dir .. '"')
    end
    M.dir = dir
    return dir
end

function M.file_path(name)
    return ensure_dir() .. "/" .. name
end

local function read_file(path)
    local f = io.open(path, "rb")
    if not f then return nil end
    local content = f:read("*a")
    f:close()
    return content
end

local function write_file(path, content)
    local f = io.open(path, "wb")
    if not f then return false end
    f:write(content)
    f:close()
    return true
end

function M.load()
    if M.data then return M.data end
    local data = nil
    local raw = read_file(M.file_path("state.json"))
    if raw and raw ~= "" then
        local ok, decoded = pcall(Json.decode, raw)
        if ok and type(decoded) == "table" then
            data = decoded
        end
    end
    if type(data) ~= "table" then data = {} end
    for k, v in pairs(DEFAULT_DATA) do
        if data[k] == nil then
            if type(v) == "table" then
                data[k] = deep_copy(v)
            else
                data[k] = v
            end
        end
    end
    if type(data.config) ~= "table" then
        data.config = default_config()
    else
        local cfg = default_config()
        for k, v in pairs(data.config) do
            if cfg[k] ~= nil or k == "excludeDistrictIds" then cfg[k] = v end
        end
        -- 兼容旧版以半宽保存的避让带：deadLineHalf -> deadLineWidth
        if data.config.deadLineWidth == nil and tonumber(data.config.deadLineHalf) then
            cfg.deadLineWidth = tonumber(data.config.deadLineHalf) * 2
        end
        if type(cfg.excludeDistrictIds) ~= "table" then cfg.excludeDistrictIds = {} end
        data.config = cfg
    end
    if type(data.prefix) ~= "string" or data.prefix == "" then data.prefix = "xingce" end
    if type(data.cookies) ~= "string" then data.cookies = "" end
    M.data = data
    return M.data
end

function M.save()
    local data = M.load()
    local ok = write_file(M.file_path("state.json"), Json.encode(data))
    M._dirty = not ok
    return ok
end

function M.get(key, default)
    local data = M.load()
    if data[key] == nil then return default end
    return data[key]
end

function M.set(key, value)
    local data = M.load()
    data[key] = value
    M.save()
    return value
end

function M.config()
    return M.load().config
end

function M.update_config(patch)
    local data = M.load()
    for k, v in pairs(patch) do
        data.config[k] = v
    end
    M.save()
    return data.config
end

function M.reset_config()
    local data = M.load()
    data.config = default_config()
    M.save()
    return data.config
end

function M.set_cookies(cookie_str)
    local data = M.load()
    data.cookies = cookie_str or ""
    M.save()
end

local function trim(s)
    if type(s) ~= "string" then return "" end
    return (s:gsub("^%s+", ""):gsub("%s+$", ""))
end

-- 也可以直接把 Cookie 粘贴到 koreader/fenbi/cookie.txt（整行或带 "Cookie:" 前缀均可）
function M.cookie_file()
    return ensure_dir() .. "/cookie.txt"
end

local function read_cookie_file()
    local raw = read_file(M.cookie_file())
    if type(raw) ~= "string" then return "" end
    raw = raw:gsub("\r", "")
    raw = raw:gsub("^%s*[Cc][Oo][Oo][Kk][Ii][Ee]%s*:%s*", "")
    raw = raw:gsub("[\r\n]+", " ")
    return trim(raw)
end

function M.get_cookies()
    local data = M.load()
    local c = data.cookies
    if type(c) ~= "string" then c = "" end
    if trim(c) ~= "" then return c end
    return read_cookie_file()
end

function M.is_logged_in()
    return type(M.get_cookies()) == "string" and M.get_cookies() ~= ""
end

function M.clear_login()
    local data = M.load()
    data.cookies = ""
    data.user = nil
    M.save()
    -- 同时清空 cookie.txt，避免退出后又被文件里的 Cookie 自动登录
    local f = io.open(M.cookie_file(), "rb")
    if f then
        f:close()
        write_file(M.cookie_file(), "")
    end
end

function M.set_user(user)
    local data = M.load()
    data.user = user
    M.save()
end

function M.get_user()
    return M.load().user
end

function M.debug_log(fmt, ...)
    local line
    if select("#", ...) > 0 then
        local ok, msg = pcall(string.format, fmt, ...)
        line = ok and msg or tostring(fmt)
    else
        line = tostring(fmt)
    end
    logger.info("[Fenbi] " .. line)
    local path = M.file_path("debug.log")
    local f = io.open(path, "ab")
    if f then
        f:write(os.date("%Y-%m-%d %H:%M:%S ") .. line .. "\n")
        f:close()
    end
end

return M
