-- Fenbi/Images.lua
-- 题目图片下载与本地缓存。
--
-- KOReader 的 ImageWidget 会先通过 DocumentRegistry:isImageFile(file) 按【扩展名】判断
-- 是否为图片；若扩展名不在 gif/jpeg/jpg/png/svg/tif/tiff/webp 之内，渲染时会直接
-- error("Image file type not supported.")，而这个错误发生在绘制阶段（不在 pcall 内），
-- 会直接把 KOReader 带崩。
--
-- 因此这里：
--   1. 按图片内容（魔数）识别真实格式，用正确的扩展名保存；
--   2. 文件名按 URL 哈希命名，避免固定文件名导致 ImageCache 命中旧图；
--   3. 下载后校验确实受 KOReader 支持，否则返回可读错误而不是交给渲染器崩。

local State = require("Fenbi/State")
local Http = require("Fenbi/Http")

local M = {}

-- 与 KOReader DocumentRegistry.image_ext 对齐（bmp 不在其列，不要收）
local SUPPORTED_EXTS = { "jpg", "png", "gif", "webp", "tif" }
M.SUPPORTED_EXTS = SUPPORTED_EXTS

-- 不同版本 KOReader 支持的图片扩展名略有差异（例如老版本可能不认 webp）；
-- 运行期向 DocumentRegistry 确认，避免存下当前版本渲染器不认的扩展名而崩溃。
local document_registry = nil
local function get_registry()
    if document_registry == nil then
        local ok, dr = pcall(require, "document/documentregistry")
        document_registry = (ok and dr) or false
    end
    return document_registry or nil
end

local function ext_supported(ext)
    local dr = get_registry()
    if dr and dr.isImageFile then
        return dr:isImageFile("x." .. ext) and true or false
    end
    return ext == "jpg" or ext == "png" or ext == "gif"
end

local function url_hash(url)
    local h = 5381
    for i = 1, #url do
        h = (h * 33 + string.byte(url, i)) % 4294967296
    end
    return string.format("%08x", h)
end

-- 按文件头判断图片格式，返回 KOReader 可识别的扩展名；不认识返回 nil
local function detect_ext(data)
    if type(data) ~= "string" or #data < 12 then return nil end
    if data:sub(1, 3) == string.char(0xFF, 0xD8, 0xFF) then
        return "jpg"
    end
    if data:sub(1, 8) == string.char(0x89, 0x50, 0x4E, 0x47, 0x0D, 0x0A, 0x1A, 0x0A) then
        return "png"
    end
    local head6 = data:sub(1, 6)
    if head6 == "GIF87a" or head6 == "GIF89a" then
        return "gif"
    end
    if data:sub(1, 4) == "RIFF" and data:sub(9, 12) == "WEBP" then
        return "webp"
    end
    local head4 = data:sub(1, 4)
    if head4 == "II*\0" or head4 == "MM\0*" then
        return "tif"
    end
    return nil
end

local function file_size(path)
    local f = io.open(path, "rb")
    if not f then return nil end
    local size = f:seek("end") or 0
    f:close()
    return size
end

local function file_head(path)
    local f = io.open(path, "rb")
    if not f then return nil end
    local head = f:read(32) or ""
    f:close()
    return head
end

local function base_name(url)
    return "qimg_" .. url_hash(url)
end

-- 返回已缓存且内容合法的图片路径，没有则返回 nil
function M.cached_path(url)
    url = Http.normalize_url(url)
    if not url then return nil end
    local base = base_name(url)
    for _, ext in ipairs(SUPPORTED_EXTS) do
        if ext_supported(ext) then
            local path = State.file_path(base .. "." .. ext)
            local head = file_head(path)
            if head and head ~= "" then
                local real_ext = detect_ext(head)
                if real_ext == ext then
                    return path
                end
            end
        end
    end
    return nil
end

-- 下载并按真实格式缓存图片；返回本地路径或 nil, err
function M.fetch(url, opts)
    url = Http.normalize_url(url)
    if not url then return nil, "图片地址无效" end
    local cached = M.cached_path(url)
    if cached then return cached end

    opts = opts or {}
    local resp, err = Http.request({
        url = url,
        headers = {
            ["User-Agent"] = "Mozilla/5.0 (Windows NT 10.0; Win64; x64) AppleWebKit/537.36",
            ["Referer"] = "https://www.fenbi.com/",
            ["Accept"] = "image/webp,image/apng,image/*,*/*;q=0.8",
        },
        block_timeout = opts.block_timeout or 20,
        total_timeout = opts.total_timeout or 60,
    })
    if not resp then
        return nil, tostring(err or "网络不可用")
    end
    if resp.code ~= 200 then
        return nil, "HTTP " .. tostring(resp.code)
    end
    local data = resp.body
    if type(data) ~= "string" or data == "" then
        return nil, "响应内容为空"
    end
    local ext = detect_ext(data)
    if not ext then
        local ctype = ""
        if type(resp.headers) == "table" then
            ctype = resp.headers["content-type"] or resp.headers["Content-Type"] or ""
        end
        return nil, "不是受支持的图片格式" .. (ctype ~= "" and ("（" .. tostring(ctype) .. "）") or "")
    end
    if not ext_supported(ext) then
        return nil, "当前 KOReader 不支持显示 " .. ext .. " 图片"
    end
    local path = State.file_path(base_name(url) .. "." .. ext)
    local f = io.open(path, "wb")
    if not f then return nil, "无法写入图片缓存" end
    f:write(data)
    f:close()
    if not file_size(path) or file_size(path) == 0 then
        return nil, "图片缓存写入失败"
    end
    return path
end

-- 收集某一组练习（session）所有题目涉及的图片 URL（去重、归一化）
function M.session_urls(session)
    local list, seen = {}, {}
    if type(session) ~= "table" or type(session.questions) ~= "table" then
        return list
    end
    for _, q in ipairs(session.questions) do
        if type(q) == "table" and type(q.images) == "table" then
            for _, url in ipairs(q.images) do
                local nu = Http.normalize_url(url)
                if nu and not seen[nu] then
                    seen[nu] = true
                    list[#list + 1] = nu
                end
            end
        end
    end
    return list
end

local function normalize_url_set(urls)
    local set = {}
    for _, url in ipairs(urls or {}) do
        local nu = Http.normalize_url(url)
        if nu then set[nu] = true end
    end
    return set
end

-- 删除单个 URL 对应的所有缓存文件（不同扩展名都清掉），返回删除的文件数
function M.remove_url(url)
    url = Http.normalize_url(url)
    if not url then return 0 end
    local base = base_name(url)
    local removed = 0
    for _, ext in ipairs(SUPPORTED_EXTS) do
        if os.remove(State.file_path(base .. "." .. ext)) then
            removed = removed + 1
        end
    end
    return removed
end

-- 清理一组 URL 的本地图片缓存；keep_urls 中的 URL 保留（新一组题可能共用）
function M.cleanup_urls(urls, keep_urls)
    local keep = normalize_url_set(keep_urls)
    local removed = 0
    for _, url in ipairs(urls or {}) do
        local nu = Http.normalize_url(url)
        if nu and not keep[nu] then
            removed = removed + M.remove_url(nu)
        end
    end
    return removed
end

-- 清理某组练习在本地缓存的全部题目图片
function M.cleanup_session(session, keep_urls)
    return M.cleanup_urls(M.session_urls(session), keep_urls)
end

local function get_lfs()
    local ok, lfs = pcall(require, "libs/libkoreader-lfs")
    if ok and lfs then return lfs end
    local ok2, lfs2 = pcall(require, "lfs")
    if ok2 and lfs2 then return lfs2 end
    return nil
end

-- 清扫缓存目录里残留的 qimg_* 图片：keep_urls 对应的保留，其余全部删除。
-- 返回删除的文件数；目录不可枚举（缺少 lfs）时静默返回 0。
function M.cleanup_cache(keep_urls)
    local keep_base = {}
    for url in pairs(normalize_url_set(keep_urls)) do
        keep_base[base_name(url)] = true
    end
    local lfs = get_lfs()
    if not lfs then return 0 end
    local dir = State.file_path(""):gsub("/+$", "")
    local ok, iter, dir_obj = pcall(lfs.dir, dir)
    if not ok then return 0 end
    local removed = 0
    for name in iter, dir_obj do
        if type(name) == "string" and name:sub(1, 5) == "qimg_" then
            local base = name:match("^(qimg_%x+)%.")
            if base and not keep_base[base] then
                if os.remove(dir .. "/" .. name) then
                    removed = removed + 1
                end
            end
        end
    end
    return removed
end

-- 批量获取，返回 { path1, path2, ... } 与第一个错误
function M.fetch_many(urls)
    local paths, first_err = {}, nil
    for _, url in ipairs(urls or {}) do
        local path, err = M.fetch(url)
        if path then
            paths[#paths + 1] = path
        elseif not first_err then
            first_err = err
        end
    end
    return paths, first_err
end

M.detect_ext = detect_ext

return M
