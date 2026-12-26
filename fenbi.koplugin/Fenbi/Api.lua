-- Fenbi/Api.lua
-- 粉笔题库网页端接口封装（登录、专项目录、自定义组题、取题与解析）。

local State = require("Fenbi/State")
local Http = require("Fenbi/Http")
local Json = require("Fenbi/Json")
local Crypto = require("Fenbi/Crypto")

local M = {}

local UA = "Mozilla/5.0 (Windows NT 10.0; Win64; x64) AppleWebKit/537.36 (KHTML, like Gecko) Chrome/126.0.0.0 Safari/537.36"
local LOGIN_BASE = "https://login.fenbi.com/api"
local TIKU_HOST = "https://tiku.fenbi.com"
local TIKU_BASE = TIKU_HOST .. "/api"
local WEB_REFERER = "https://www.fenbi.com/spa/tiku/guide/catalog"
local APP_QUERY = "app=web&kav=131&av=142&hav=128&version=1.0.0"
-- 网页端新版本（2026 起）登录接口公共参数与登录请求版本号
local LOGIN_VERSION = "3.0.0.0"

-- 题型 / 模式常量（与网页端一致）
M.MODE_DO = 3
M.MODE_REMEMBER = 151
M.TYPE_KEYPOINT = 3
M.TYPE_DIY = 151

local function urlencode(s)
    return (tostring(s):gsub("[^%w%-_%.~]", function(c)
        return string.format("%%%02X", c:byte())
    end))
end

local function form_encode(t)
    local parts = {}
    local keys = {}
    for k in pairs(t) do keys[#keys + 1] = k end
    table.sort(keys)
    for _, k in ipairs(keys) do
        local v = t[k]
        if v ~= nil then
            parts[#parts + 1] = urlencode(k) .. "=" .. urlencode(v)
        end
    end
    return table.concat(parts, "&")
end
M.form_encode = form_encode

local function parse_cookie_string(str)
    local jar = {}
    if type(str) ~= "string" then return jar end
    for k, v in str:gmatch("([^=;%s]+)=([^;]*)") do
        jar[k] = v:gsub("%s+$", "")
    end
    return jar
end

local function serialize_jar(jar)
    local keys = {}
    for k in pairs(jar) do keys[#keys + 1] = k end
    table.sort(keys)
    local parts = {}
    for _, k in ipairs(keys) do
        parts[#parts + 1] = k .. "=" .. jar[k]
    end
    return table.concat(parts, "; ")
end

local function absorb_cookies(headers)
    if type(headers) ~= "table" then return end
    local raw = headers["set-cookie"] or headers["Set-Cookie"]
    if type(raw) ~= "string" or raw == "" then return end
    local jar = parse_cookie_string(State.get_cookies())
    local changed = false
    for part in (raw .. ","):gmatch("(.-),%s*") do
        local name, value = part:match("^%s*([%w_%-%.]+)=([^;]*)")
        if name and name ~= "" and not name:match("^%d") and name ~= "Expires" and name ~= "Path" and name ~= "Domain" then
            value = value:gsub("%s+$", "")
            if value == "" or value:lower() == "deleted" then
                if jar[name] ~= nil then
                    jar[name] = nil
                    changed = true
                end
            else
                jar[name] = value
                changed = true
            end
        end
    end
    if changed then
        State.set_cookies(serialize_jar(jar))
    end
end

local function build_headers(extra)
    local h = {
        ["User-Agent"] = UA,
        ["Accept"] = "application/json, text/plain, */*",
        ["Origin"] = "https://www.fenbi.com",
        ["Referer"] = WEB_REFERER,
    }
    local cookies = State.get_cookies()
    if cookies and cookies ~= "" then
        h["Cookie"] = cookies
    end
    for k, v in pairs(extra or {}) do h[k] = v end
    return h
end

local function append_query(url, query)
    if not query or query == "" then return url end
    local sep = url:find("?", 1, true) and "&" or "?"
    return url .. sep .. query
end

-- 统一请求：返回解析后的 JSON（未解包）或 nil, err
function M.request(method, url, opts)
    opts = opts or {}
    local headers = build_headers(opts.headers)
    local body
    if opts.form then
        body = form_encode(opts.form)
        headers["Content-Type"] = "application/x-www-form-urlencoded;charset=utf-8"
    elseif opts.json ~= nil then
        body = Json.encode(opts.json)
        headers["Content-Type"] = "application/json;charset=utf-8"
    elseif opts.body then
        body = opts.body
    end

    local full = url
    if opts.query ~= false then
        full = append_query(url, opts.query or APP_QUERY)
    end

    local resp, err = Http.request({
        url = full,
        method = method,
        headers = headers,
        body = body,
        block_timeout = opts.block_timeout,
        total_timeout = opts.total_timeout,
    })
    if not resp then
        State.debug_log("HTTP %s %s -> %s", method, url, tostring(err))
        return nil, tostring(err)
    end
    absorb_cookies(resp.headers)

    if resp.code == 401 or resp.code == 403 then
        State.debug_log("HTTP %s %s -> %d", method, url, resp.code)
        return nil, resp.code == 401 and "登录已失效，请重新登录" or "没有权限（403）"
    end

    if opts.raw_text then
        return resp.body, nil, resp
    end

    local decoded, derr = Json.decode(resp.body)
    if decoded == nil then
        State.debug_log("HTTP %s %s -> %d, 非 JSON: %s", method, url, resp.code, tostring(resp.body):sub(1, 200))
        return nil, "服务器返回异常（HTTP " .. tostring(resp.code) .. "）" .. (derr and (" " .. tostring(derr)) or ""), resp
    end
    return decoded, nil, resp
end

-- 解析粉笔统一响应 {code, data, msg}
local function check(resp)
    if type(resp) ~= "table" then
        return nil, "响应格式异常", resp
    end
    if resp.code ~= nil then
        if resp.code == 1 then
            if resp.data ~= nil then return resp.data, nil, resp end
            return resp, nil, resp
        end
        local msg = resp.msg or resp.message
        if type(msg) ~= "string" or msg == "" then
            msg = "请求失败（错误码 " .. tostring(resp.code) .. "）"
        end
        return nil, msg, resp
    end
    return resp, nil, resp
end

-- 若响应被多包了一层 {data = {...}}，取出内层
local function unwrap_data(data)
    if type(data) == "table" and data.staticUrl == nil and type(data.data) == "table" then
        return data.data
    end
    return data
end

local function map_login_error(code, msg)
    local map = {
        [11] = "账号或密码错误",
        [12] = "密码错误次数过多，请十分钟后再试",
        [14] = "需要图形验证码",
        [15] = "图形验证码已失效",
        [16] = "用户名不存在",
        [22] = "密码太简单",
    }
    if map[code] then return map[code] end
    if type(msg) == "string" and msg ~= "" then return msg end
    return "登录失败（错误码 " .. tostring(code) .. "）"
end

--------------------------------------------------------------------------------
-- 登录相关
--------------------------------------------------------------------------------

-- 登录域公共查询参数（网页端新版本必须携带 version + deviceId + gav + apcId）
local function login_query(device_id)
    return "app=web&kav=131&av=142&hav=128&version=" .. LOGIN_VERSION
        .. "&deviceId=" .. urlencode(device_id or "") .. "&gav=2&apcId=0"
end

-- 设备指纹（仅用于 /users/device/sid/create，字段与网页端一致，值可为占位）
local function device_extras()
    return {
        canvas = "koreader",
        webgl = "koreader",
        screen = "600x800x24",
        language = "zh-CN",
        platform = "Linux",
        cores = "4",
        memory = "0",
        touchPoints = "1",
    }
end

-- 申请设备标识（后续登录请求需带在 URL 的 deviceId 参数中），结果缓存到本地
local function create_device_id()
    local payload = {
        pf = "web",
        startupId = os.time() * 1000,
        extras = device_extras(),
    }
    local resp, err = M.request("POST", LOGIN_BASE .. "/users/device/sid/create?" .. login_query(""), {
        json = payload,
        query = false,
    })
    if not resp then return nil, err end
    local data, uerr = check(resp)
    if type(data) == "table" and type(data.deviceId) == "string" and data.deviceId ~= "" then
        State.set("device_id", data.deviceId)
        return data.deviceId
    end
    if type(resp) == "table" and type(resp.deviceId) == "string" and resp.deviceId ~= "" then
        State.set("device_id", resp.deviceId)
        return resp.deviceId
    end
    return nil, uerr or "获取设备标识失败"
end

local function get_device_id(force)
    if not force then
        local id = State.get("device_id")
        if type(id) == "string" and id ~= "" then return id end
    end
    return create_device_id()
end

-- 登录域请求：自动带上新版公共参数；遇到 453（无效 DeviceSid）时重新申请 deviceId 再试一次；
-- 遇到 430（风控要求滑块验证）给出可读提示
local function login_request(method, path, opts)
    opts = opts or {}
    local function once(device_id)
        local o = {}
        for k, v in pairs(opts) do o[k] = v end
        o.query = login_query(device_id)
        return M.request(method, LOGIN_BASE .. path, o)
    end
    local device_id, derr = get_device_id(false)
    if not device_id then
        return nil, "初始化设备标识失败：" .. tostring(derr)
    end
    local resp, err, raw = once(device_id)
    if raw and raw.code == 453 then
        State.debug_log("login device id invalid (453), recreating")
        device_id, derr = get_device_id(true)
        if not device_id then
            return nil, "初始化设备标识失败：" .. tostring(derr)
        end
        resp, err, raw = once(device_id)
        if raw and raw.code == 453 then
            return nil, "设备标识校验失败（453），请稍后重试"
        end
    end
    if raw and raw.code == 430 then
        State.debug_log("login risk control 430: %s", tostring(type(resp) == "table" and resp.contextId))
        return nil, "触发安全验证（430）：粉笔当前要求完成滑块/图形验证，请稍后重试，或改用密码登录 / 粘贴 Cookie 登录"
    end
    if not resp then return nil, err end
    return resp, nil, raw
end

function M.send_login_code(phone)
    local ts = tostring(os.time()) .. "000"
    local info, cerr = Crypto.rsa_encrypt_b64(phone .. ":" .. ts)
    if not info then
        return nil, "生成验证信息失败：" .. tostring(cerr)
    end
    local resp, err = login_request("POST", "/users/phone/verification", {
        form = { phone = phone, type = "login", info = info },
    })
    if not resp then return nil, err end
    local data, uerr = check(resp)
    if not data then return nil, uerr end
    return true
end

function M.login_with_code(phone, code)
    local resp, err = login_request("POST", "/users/quicklogin", {
        form = { phone = phone, verification = code, persistent = 1, app = "web" },
    })
    if not resp then return nil, err end
    local data, uerr = check(resp)
    if not data then return nil, uerr end
    return data
end

function M.login_with_password(phone, password)
    local encrypted, cerr = Crypto.rsa_encrypt_b64(password)
    if not encrypted then
        return nil, "密码加密失败：" .. tostring(cerr)
    end
    local resp, err = login_request("POST", "/users/loginV2", {
        form = { phone = phone, password = encrypted },
    })
    if not resp then return nil, err end
    if type(resp) == "table" and resp.code ~= nil and resp.code ~= 1 then
        return nil, map_login_error(resp.code, resp.msg)
    end
    return check(resp)
end

function M.get_user()
    local data, err
    local resp = M.request("GET", LOGIN_BASE .. "/users/info")
    if resp then data, err = check(resp) end
    local function has_user(d)
        if type(d) ~= "table" then return false end
        if d.userId or d.user_id or d.id then return true end
        return type(d.data) == "table" and (d.data.userId or d.data.user_id or d.data.id) ~= nil
    end
    if not has_user(data) then
        local resp2, err2 = M.request("GET", LOGIN_BASE .. "/users/current")
        if resp2 then
            local d2 = check(resp2)
            if has_user(d2) then data, err = d2, nil end
        elseif not data then
            return nil, err2 or err
        end
    end
    if type(data) ~= "table" then return nil, err or "用户信息为空" end
    if data.data and type(data.data) == "table" and data.userId == nil and data.id == nil then data = data.data end
    local user = {
        userId = data.userId or data.user_id or data.id,
        phone = data.phone,
        name = data.nickname or data.name or data.userName or data.phone or data.email or data.identity,
    }
    return user
end

function M.logout()
    local resp = login_request("POST", "/users/logout", { body = "" })
    if not resp then
        resp = M.request("POST", LOGIN_BASE .. "/users/logout", { body = "" })
    end
    State.clear_login()
    return resp ~= nil
end

--------------------------------------------------------------------------------
-- 目录 / 配置
--------------------------------------------------------------------------------

function M.get_module_config(prefix)
    local resp, err = M.request("GET", TIKU_BASE .. "/" .. prefix .. "/course/module/config/v2")
    if not resp then return nil, err end
    return check(resp)
end

-- 专项练习考点树：返回 baseKeypointVOS 列表
function M.get_catalog(prefix, filter)
    local url = TIKU_BASE .. "/" .. prefix .. "/categories/home?filter=" .. urlencode(filter or "keypoint")
    local resp, err = M.request("GET", url)
    if not resp then return nil, err end
    local data, uerr = check(resp)
    if not data then return nil, uerr end
    if type(data) == "table" then
        if type(data.baseKeypointVOS) == "table" then return data.baseKeypointVOS end
        if type(data.data) == "table" and type(data.data.baseKeypointVOS) == "table" then
            return data.data.baseKeypointVOS
        end
    end
    return nil, "目录数据为空"
end

-- 备用：标签树
function M.get_sub_labels(prefix)
    local resp, err = M.request("GET", TIKU_BASE .. "/" .. prefix .. "/subLabels/v2")
    if not resp then return nil, err end
    local data, uerr = check(resp)
    if not data then return nil, uerr end
    if type(data) == "table" and type(data.data) == "table" then return data.data end
    return data
end

-- 当前考试（含 path / courses / currentCourse）
function M.get_current_exam()
    local url = TIKU_HOST .. "/activity/userexamcategory/getCurrent?noCacheTag=" .. tostring(os.time())
    local resp, err = M.request("GET", url)
    if not resp then return nil, err end
    local data, uerr = check(resp)
    if not data then return nil, uerr end
    if type(data) == "table" and type(data.data) == "table" and data.examCategoryId == nil then data = data.data end
    if type(data) ~= "table" or data.examCategoryId == nil then return nil, "考试信息为空" end
    return data
end

-- 考试类别树（懒加载）：parent_id=0 为根节点列表
function M.get_exam_children(parent_id)
    local url = TIKU_HOST .. "/activity/userexamcategory/listByParent?parentId="
        .. urlencode(parent_id or 0) .. "&noCacheTag=" .. tostring(os.time())
    local resp, err = M.request("GET", url)
    if not resp then return nil, err end
    local data, uerr = check(resp)
    if not data then return nil, uerr end
    if type(data) == "table" and type(data.data) == "table" and data[1] == nil then data = data.data end
    if type(data) ~= "table" then return {}, nil end
    return data
end

-- 用户已选（收藏）的考试列表
function M.get_selected_exams()
    local url = TIKU_HOST .. "/activity/userexamcategory/getUserSelectedList?noCacheTag=" .. tostring(os.time())
    local resp, err = M.request("GET", url)
    if not resp then return nil, err end
    local data, uerr = check(resp)
    if not data then return nil, uerr end
    if type(data) == "table" and type(data.data) == "table" and data[1] == nil then data = data.data end
    if type(data) ~= "table" then return {}, nil end
    return data
end

-- 切换考试 / 科目：
--   is_selected=true 且带 course_prefix：考试已在已选列表，直接调 change；
--   否则按网页端流程先加入已选列表（保留原有收藏）再设为当前考试。
function M.switch_exam(exam_id, course_prefix, is_selected)
    if exam_id == nil then return nil, "缺少考试 ID" end
    if is_selected and type(course_prefix) == "string" and course_prefix ~= "" then
        local url = TIKU_HOST .. "/activity/userexamcategory/change?examCategoryId=" .. urlencode(exam_id)
            .. "&coursePrefix=" .. urlencode(course_prefix)
        local resp, err = M.request("POST", url, { body = "" })
        if not resp then return nil, "切换考试失败：" .. tostring(err) end
        local data, uerr = check(resp)
        if not data then return nil, "切换考试失败：" .. tostring(uerr) end
    else
        local selected = M.get_selected_exams() or {}
        local items = {}
        local exists = false
        for _, it in ipairs(selected) do
            if type(it) == "table" and it.examCategoryId ~= nil then
                items[#items + 1] = { examCategoryId = it.examCategoryId }
                if tostring(it.examCategoryId) == tostring(exam_id) then exists = true end
            end
        end
        if not exists then items[#items + 1] = { examCategoryId = exam_id } end
        local resp, err = M.request("POST", TIKU_HOST .. "/activity/userexamcategory/updateFavoriteList", {
            json = { items = items, currentUserExamCategoryItemVO = { examCategoryId = exam_id } },
        })
        if not resp then return nil, "切换考试失败：" .. tostring(err) end
        local data, uerr = check(resp)
        if not data then return nil, "切换考试失败：" .. tostring(uerr) end
    end
    return M.get_current_exam()
end

function M.get_districts(prefix, examcatid)
    local url = TIKU_BASE .. "/" .. prefix .. "/examcategory/districts?examcatid=" .. urlencode(examcatid)
    local resp, err = M.request("GET", url)
    if not resp then return nil, err end
    local data, uerr = check(resp)
    if not data then return nil, uerr end
    if type(data) == "table" and type(data.data) == "table" then data = data.data end
    if type(data) ~= "table" then return nil, "地区列表为空" end
    return data
end

--------------------------------------------------------------------------------
-- 组题 / 取题 / 解析
--------------------------------------------------------------------------------

-- params: type, keypointId, limit, exerciseTimeMode, yearScope, correctRatioLow,
--         correctRatioHigh, excludeDistrictIds
function M.create_exercise(prefix, params)
    local resp, err = M.request("POST", TIKU_BASE .. "/" .. prefix .. "/exercises", {
        form = params,
    })
    if not resp then return nil, err end
    local data, uerr = check(resp)
    if not data then return nil, uerr end
    return unwrap_data(data)
end

function M.get_exercise(prefix, key)
    local url = TIKU_HOST .. "/combine/exercise/getExercise?format=html&key=" .. urlencode(key)
        .. "&routecs=" .. urlencode(prefix)
    local resp, err = M.request("GET", url)
    if not resp then return nil, err end
    local data, uerr = check(resp)
    if not data then return nil, uerr end
    return unwrap_data(data)
end

function M.get_solution(prefix, key)
    local url = TIKU_HOST .. "/combine/exercise/getSolution?format=html&key=" .. urlencode(key)
        .. "&routecs=" .. urlencode(prefix)
    local resp, err = M.request("GET", url)
    if not resp then return nil, err end
    local data, uerr = check(resp)
    if not data then return nil, uerr end
    return unwrap_data(data)
end

-- 拉取题目静态数据（staticUrl = { type, urls = {...} }）
function M.fetch_static(static_url, prefix, display_type)
    if type(static_url) ~= "table" then return nil, "没有题目地址" end
    local urls = static_url.urls
    if type(urls) ~= "table" or #urls == 0 then return nil, "没有题目地址" end
    local last_err = "加载题目失败"
    for _, raw_url in ipairs(urls) do
        local url = Http.normalize_url(raw_url)
        if url then
            if static_url.type == 1 then
                local sep = url:find("?", 1, true) and "&" or "?"
                url = url .. sep .. "routecs=" .. urlencode(prefix)
                    .. "&type=" .. urlencode(tostring(static_url.type))
            end
            local data, err = M.request("GET", url, { query = false })
            if data then return data end
            last_err = err or last_err
        end
    end
    return nil, last_err
end

-- 解析静态数据地址：优先使用接口返回的 staticUrl，缺失时用 switchVO.requestKey 拼接
function M.resolve_static_url(data, prefix, kind)
    if type(data) ~= "table" then return nil end
    if type(data.staticUrl) == "table" then return data.staticUrl end
    local rk = type(data.switchVO) == "table" and data.switchVO.requestKey or nil
    if type(rk) == "string" and rk ~= "" then
        return {
            type = 1,
            urls = {
                TIKU_HOST .. "/combine/static/" .. (kind or "exercise")
                    .. "?key=" .. urlencode(rk) .. "&routecs=" .. urlencode(prefix) .. "&type=1",
            },
        }
    end
    return nil
end

-- 尽力把作答同步到服务端（失败不影响本地刷题）
-- answers 为 [{key=globalId, time=秒, choice="0,2"}]（choice 为 0 基下标）
function M.sync_answer(exercise, prefix, answers)
    if type(exercise) ~= "table" or type(answers) ~= "table" or #answers == 0 then
        return nil, "没有可同步的作答"
    end
    local url = exercise.updateUserAnswerUrl
    if type(url) ~= "string" or url == "" then
        local key = exercise.key
        if type(key) ~= "string" or key == "" then return nil, "缺少练习标识" end
        url = TIKU_HOST .. "/combine/exercise/incrUpdate?key=" .. urlencode(key)
    end
    url = Http.normalize_url(url)
    if not url then return nil, "同步地址无效" end
    local sep = url:find("?", 1, true) and "&" or "?"
    url = url .. sep .. "routecs=" .. urlencode(prefix or State.get("prefix", "xingce"))
    local resp, err = M.request("POST", url, {
        json = answers,
        query = false,
        block_timeout = 10,
        total_timeout = 20,
    })
    if not resp then
        State.debug_log("sync_answer failed: %s", tostring(err))
        return nil, err
    end
    if type(resp) == "table" and resp.code ~= nil and resp.code ~= 1 then
        State.debug_log("sync_answer rejected: code=%s msg=%s", tostring(resp.code), tostring(resp.msg))
        return nil, resp.msg or ("错误码 " .. tostring(resp.code))
    end
    return true
end

function M.submit_exercise(exercise, prefix)
    if type(exercise) ~= "table" then return nil, "缺少练习信息" end
    local url = exercise.submitUrl
    if type(url) ~= "string" or url == "" then
        local key = exercise.key
        if type(key) ~= "string" or key == "" then return nil, "缺少交卷地址" end
        url = TIKU_HOST .. "/combine/exercise/submit?key=" .. urlencode(key)
    end
    url = Http.normalize_url(url)
    if not url then return nil, "交卷地址无效" end
    local sep = url:find("?", 1, true) and "&" or "?"
    url = url .. sep .. "routecs=" .. urlencode(prefix or State.get("prefix", "xingce"))
    local data, err = M.request("POST", url, { json = {}, query = false, raw_text = true })
    if data == nil and err then return nil, err end
    return true
end

return M
