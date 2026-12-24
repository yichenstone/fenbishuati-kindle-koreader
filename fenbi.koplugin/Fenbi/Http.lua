-- Fenbi/Http.lua
-- 基于 LuaSocket / LuaSec 的极简同步 HTTP 客户端（KOReader 内置环境即可运行）。
--
-- 注意：LuaSec 的 ssl.https.request 只接受与 socket.http 相同的参数表，
-- 但会直接拒绝 redirect / proxy / create 字段（返回 "redirect not supported" 等），
-- 所以重定向统一由本模块自行处理，绝不向 https.request 传 redirect。

local socket = require("socket")
local ltn12 = require("ltn12")
local http = require("socket.http")

local ok_ssl, https = pcall(require, "ssl.https")
if not ok_ssl then https = nil end

local ok_su, socketutil = pcall(require, "socketutil")
local ok_url, socket_url = pcall(require, "socket.url")

local M = {}

local REDIRECT_CODES = { [301] = true, [302] = true, [303] = true, [307] = true, [308] = true }
local MAX_REDIRECTS = 5

local function set_timeout(block_timeout, total_timeout)
    if ok_su and socketutil and socketutil.set_timeout then
        pcall(socketutil.set_timeout, socketutil, block_timeout, total_timeout)
    end
end

local function reset_timeout()
    if ok_su and socketutil and socketutil.reset_timeout then
        pcall(socketutil.reset_timeout, socketutil)
    end
end

function M.normalize_url(url)
    if type(url) ~= "string" or url == "" then return nil end
    if url:sub(1, 2) == "//" then
        return "https:" .. url
    end
    return url
end

local function is_https(url)
    return url:lower():sub(1, 8) == "https://"
end

-- 把 Location 解析为绝对地址（支持 //host/path、/path、相对路径）
local function resolve_location(base, location)
    if type(location) ~= "string" or location == "" then return nil end
    location = location:gsub("^%s+", ""):gsub("%s+$", "")
    if location == "" then return nil end
    if location:sub(1, 2) == "//" then
        local scheme = base:match("^(%a[%w%+%-%.]*)://") or "https"
        return scheme .. ":" .. location
    end
    if socket_url and socket_url.absolute then
        local ok, abs = pcall(socket_url.absolute, base, location)
        if ok and type(abs) == "string" and abs ~= "" then return abs end
    end
    if location:sub(1, 1) == "/" then
        local origin = base:match("^(%a[%w%+%-%.]*://[^/]+)")
        if origin then return origin .. location end
    end
    return nil
end

-- 单次请求，不跟随重定向
local function perform(url, method, body, headers)
    local sink = {}
    local request = {
        url = url,
        method = method,
        headers = headers,
        sink = ltn12.sink.table(sink),
        source = body and ltn12.source.string(body) or nil,
    }

    local transport = http
    if is_https(url) then
        if not https then return nil, "当前环境不支持 HTTPS（ssl.https 不可用）" end
        transport = https
        -- 不要传 redirect / proxy / create，LuaSec 会直接拒绝
    else
        -- 重定向由本模块统一处理
        request.redirect = false
    end

    local ok, res1, res2, res3, res4 = pcall(transport.request, request)
    if not ok then
        return nil, "请求异常: " .. tostring(res1)
    end

    if res1 == 1 or res1 == true then
        return {
            code = tonumber(res2) or 0,
            headers = res3 or {},
            body = table.concat(sink),
            status = res4,
            url = url,
        }
    end

    local err = tostring(res2 or "网络不可用")
    return nil, err, { code = tonumber(res3) or 0, body = table.concat(sink), url = url }
end

-- 返回 response = { code, headers, body, status, url } 或 nil, err
function M.request(opts)
    opts = opts or {}
    local url = M.normalize_url(opts.url)
    if not url then return nil, "无效地址" end
    local method = (opts.method or "GET"):upper()
    local body = opts.body
    local follow = opts.redirect ~= false
    local max_redirects = tonumber(opts.max_redirects) or MAX_REDIRECTS

    local headers = {}
    for k, v in pairs(opts.headers or {}) do
        headers[k] = v
    end
    if body ~= nil then
        headers["Content-Length"] = tostring(#body)
    end

    local block_timeout = opts.block_timeout or 15
    local total_timeout = opts.total_timeout or 45

    local current_url = url
    local current_method = method
    local current_body = body
    local hop = 0

    while true do
        set_timeout(block_timeout, total_timeout)
        local res, err, partial = perform(current_url, current_method, current_body, headers)
        reset_timeout()

        if not res then
            return nil, err, partial
        end

        local location = res.headers["location"] or res.headers["Location"]
        local redirect = follow
            and REDIRECT_CODES[res.code]
            and type(location) == "string" and location ~= ""
            and hop < max_redirects

        if redirect then
            local next_url = resolve_location(current_url, location)
            if next_url then
                hop = hop + 1
                -- 303，或 301/302 且非 GET/HEAD：转为 GET 并丢弃请求体
                if res.code == 303 or ((res.code == 301 or res.code == 302)
                    and current_method ~= "GET" and current_method ~= "HEAD") then
                    current_method = "GET"
                    current_body = nil
                    headers["Content-Length"] = nil
                    headers["Content-Type"] = nil
                end
                current_url = next_url
                res = nil
            end
        end

        if res then
            res.url = current_url
            return res
        end
    end
end

return M
