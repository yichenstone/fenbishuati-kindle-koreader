-- Fenbi/Json.lua
-- 优先使用 KOReader 自带的 rapidjson / dkjson，缺失时退回内置的最小实现（仅支持插件自身状态文件）。

local ok_rjson, rjson = pcall(require, "rapidjson")
if not (ok_rjson and rjson) then rjson = nil end

local lua_json
local function get_lua_json()
    if lua_json == nil then
        local ok, mod = pcall(require, "json")
        lua_json = ok and mod or false
    end
    return lua_json or nil
end

local function strip_null(v, null_sentinel)
    if null_sentinel == nil then return v end
    if v == null_sentinel then return nil end
    if type(v) == "table" then
        for k, child in pairs(v) do
            if child == null_sentinel then
                v[k] = nil
            elseif type(child) == "table" then
                strip_null(child, null_sentinel)
            end
        end
    end
    return v
end

local M = {}

function M.decode(str)
    if type(str) ~= "string" or str == "" then return nil, "empty input" end
    if rjson then
        local ok, val, err = pcall(rjson.decode, str)
        if ok and val ~= nil then
            return strip_null(val, rjson.null)
        end
        if ok then return nil, err end
        return nil, tostring(val)
    end
    local lj = get_lua_json()
    if lj then
        local ok, val, err = pcall(lj.decode, str)
        if not ok then return nil, tostring(val) end
        if val == nil then return nil, err end
        return strip_null(val, lj.util and lj.util.null)
    end
    return nil, "no json library"
end

local function escape_string(s)
    local out = s:gsub('[%c"\\]', function(c)
        if c == '"' then return '\\"'
        elseif c == '\\' then return '\\\\'
        elseif c == '\n' then return '\\n'
        elseif c == '\r' then return '\\r'
        elseif c == '\t' then return '\\t'
        else return string.format("\\u%04x", c:byte()) end
    end)
    return '"' .. out .. '"'
end

local function encode_fallback(v, seen)
    local t = type(v)
    if t == "nil" then return "null"
    elseif t == "boolean" then return v and "true" or "false"
    elseif t == "number" then
        if v ~= v or v == math.huge or v == -math.huge then return "null" end
        if math.floor(v) == v then return string.format("%d", v) end
        return string.format("%.14g", v)
    elseif t == "string" then return escape_string(v)
    elseif t == "table" then
        seen = seen or {}
        if seen[v] then return "null" end
        seen[v] = true
        local is_array = true
        local n = 0
        for k in pairs(v) do
            n = n + 1
            if type(k) ~= "number" then is_array = false end
        end
        local parts = {}
        if is_array and n == #v then
            for i = 1, #v do
                parts[i] = encode_fallback(v[i], seen)
            end
            seen[v] = nil
            return "[" .. table.concat(parts, ",") .. "]"
        else
            local keys = {}
            for k in pairs(v) do keys[#keys + 1] = tostring(k) end
            table.sort(keys)
            for _, k in ipairs(keys) do
                local val = v[k]
                if val == nil then val = v[tonumber(k)] end
                parts[#parts + 1] = escape_string(k) .. ":" .. encode_fallback(val, seen)
            end
            seen[v] = nil
            return "{" .. table.concat(parts, ",") .. "}"
        end
    end
    return "null"
end

function M.encode(value)
    if rjson then
        local ok, res = pcall(rjson.encode, value)
        if ok and type(res) == "string" then return res end
    end
    local lj = get_lua_json()
    if lj then
        local ok, res = pcall(lj.encode, value)
        if ok and type(res) == "string" then return res end
    end
    return encode_fallback(value)
end

return M
