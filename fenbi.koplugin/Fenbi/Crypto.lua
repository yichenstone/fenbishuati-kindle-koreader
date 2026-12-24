-- Fenbi/Crypto.lua
-- 纯 Lua 的 RSA（PKCS#1 v1.5）加密实现，仅用于粉笔登录接口的 info / password 字段。
-- 算法与粉笔网页端一致：把字符串按 PKCS#1 v1.5 填充后做 m^65537 mod n，输出十六进制串。

local M = {}

-- 粉笔登录接口使用的 1024 位公钥模数（十六进制，256 字符）
local MODULUS_HEX =
    "d2a2f4f5aebc33ac6a0c0856facfc7bee65cd57400f9a3c92b188c1d7f1ad513" ..
    "63a73228d465d91093b7ad3c9bd9d893955e086d840194509903504f27d9930d" ..
    "14a3e332b409238f5ec15cea58e28ebe053a22eeb44a7d31a5e89eb4fd705970" ..
    "64b33755d567cd049528da184f0e720f306cf375f2d6e6b32efad733794ae225"

local EXPONENT = 65537
local KEY_BYTES = 128
local BASE = 65536

-- 以下大整数均使用小端 limbs（每个 limb 0..65535），下标从 1 开始

local function normalize(a)
    local n = #a
    while n > 0 and a[n] == 0 do
        a[n] = nil
        n = n - 1
    end
    return a
end

local function hex_to_limbs(hex)
    local limbs = {}
    local i = #hex
    while i >= 1 do
        local s = i - 3
        if s < 1 then s = 1 end
        limbs[#limbs + 1] = tonumber(hex:sub(s, i), 16)
        i = s - 1
    end
    return normalize(limbs)
end

local function cmp(a, b)
    local na, nb = #a, #b
    if na ~= nb then
        return na > nb and 1 or -1
    end
    for i = na, 1, -1 do
        if a[i] ~= b[i] then
            return a[i] > b[i] and 1 or -1
        end
    end
    return 0
end

local function sub_inplace(a, b)
    local borrow = 0
    for i = 1, #a do
        local v = a[i] - (b[i] or 0) - borrow
        if v < 0 then
            v = v + BASE
            borrow = 1
        else
            borrow = 0
        end
        a[i] = v
    end
    return normalize(a)
end

local function mul(a, b)
    if #a == 0 or #b == 0 then return {} end
    local res = {}
    for i = 1, #a + #b do res[i] = 0 end
    for i = 1, #a do
        -- 显式转成浮点，避免 Lua 5.3+ 的 32 位整数溢出（LuaJIT 下无影响）
        local ai = a[i] + 0.0
        if ai ~= 0 then
            local carry = 0
            for j = 1, #b do
                local idx = i + j - 1
                local v = res[idx] + ai * (b[j] + 0.0) + carry
                res[idx] = v % BASE
                carry = math.floor(v / BASE)
            end
            local idx = i + #b
            while carry > 0 do
                local v = res[idx] + carry
                res[idx] = v % BASE
                carry = math.floor(v / BASE)
                idx = idx + 1
            end
        end
    end
    return normalize(res)
end

-- a = a * 2（原地）
local function shl1(a)
    local carry = 0
    for i = 1, #a do
        local v = a[i] * 2 + carry
        if v >= BASE then
            a[i] = v - BASE
            carry = 1
        else
            a[i] = v
            carry = 0
        end
    end
    if carry > 0 then
        a[#a + 1] = carry
    end
end

local function add_small(a, v)
    if #a == 0 then
        if v ~= 0 then a[1] = v end
        return a
    end
    local i = 1
    while v > 0 do
        local cur = (a[i] or 0) + v
        a[i] = cur % BASE
        v = math.floor(cur / BASE)
        i = i + 1
    end
    return a
end

-- 逐位取模：把大端字节序列当作二进制数，对 m 取余
local function mod_bytes(bytes, m)
    local r = {}
    for bi = 1, #bytes do
        local byte = bytes[bi]
        for bit = 7, 0, -1 do
            shl1(r)
            if math.floor(byte / (2 ^ bit)) % 2 == 1 then
                add_small(r, 1)
            end
            if cmp(r, m) >= 0 then
                sub_inplace(r, m)
            end
        end
    end
    return normalize(r)
end

local function limbs_to_bytes(a)
    local bytes = {}
    for i = #a, 1, -1 do
        local v = a[i]
        local hi = math.floor(v / 256)
        local lo = v % 256
        if #bytes > 0 or hi ~= 0 then
            bytes[#bytes + 1] = hi
            bytes[#bytes + 1] = lo
        elseif lo ~= 0 then
            bytes[#bytes + 1] = lo
        end
    end
    if #bytes == 0 then bytes[1] = 0 end
    return bytes
end

local function modpow(base_limbs, exp, m)
    local result = { 1 }
    local b = base_limbs
    while exp > 0 do
        if exp % 2 == 1 then
            result = mod_bytes(limbs_to_bytes(mul(result, b)), m)
        end
        exp = math.floor(exp / 2)
        if exp > 0 then
            b = mod_bytes(limbs_to_bytes(mul(b, b)), m)
        end
    end
    return result
end

local function limbs_to_hex(a)
    if #a == 0 then return "00" end
    local parts = {}
    for i = #a, 1, -1 do
        if #parts == 0 then
            parts[#parts + 1] = string.format("%x", a[i])
        else
            parts[#parts + 1] = string.format("%04x", a[i])
        end
    end
    local hex = table.concat(parts)
    if #hex % 2 == 1 then hex = "0" .. hex end
    return hex
end

local seeded = false
local function ensure_seed()
    if seeded then return end
    seeded = true
    local seed = os.time()
    local addr = tostring({}):match("0x(%x+)")
    if addr then seed = seed + tonumber(addr, 16) end
    pcall(math.randomseed, seed)
end

local function random_nonzero_byte()
    if M._rand_byte then return M._rand_byte() end
    local b = 0
    while b == 0 do
        b = math.random(1, 255)
    end
    return b
end

-- 对明文字符串做 PKCS#1 v1.5 加密，返回小写十六进制串（256 字符）
function M.rsa_encrypt_hex(message)
    if type(message) ~= "string" then return nil, "invalid message" end
    ensure_seed()
    local ps_len = KEY_BYTES - 3 - #message
    if ps_len < 8 then
        return nil, "message too long"
    end
    local bytes = { 0x00, 0x02 }
    for _ = 1, ps_len do
        bytes[#bytes + 1] = random_nonzero_byte()
    end
    bytes[#bytes + 1] = 0x00
    for i = 1, #message do
        bytes[#bytes + 1] = message:byte(i)
    end

    -- 大端字节转小端 limbs
    local m = {}
    local i = #bytes
    while i >= 1 do
        local lo = bytes[i]
        local hi = 0
        if i - 1 >= 1 then hi = bytes[i - 1] end
        m[#m + 1] = lo + hi * 256
        i = i - 2
    end
    m = normalize(m)

    local n = hex_to_limbs(MODULUS_HEX)
    if cmp(m, n) >= 0 then
        return nil, "message out of range"
    end
    local c = modpow(m, EXPONENT, n)
    return limbs_to_hex(c)
end

local B64_CHARS = "ABCDEFGHIJKLMNOPQRSTUVWXYZabcdefghijklmnopqrstuvwxyz0123456789+/"

-- 十六进制字符串转 Base64（网页端新版加密结果是 Base64 编码的密文）
function M.hex_to_base64(hex)
    if type(hex) ~= "string" then return nil end
    if #hex % 2 == 1 then hex = "0" .. hex end
    local out = {}
    local i = 1
    while i <= #hex do
        local b1 = tonumber(hex:sub(i, i + 1), 16) or 0
        local b2 = tonumber(hex:sub(i + 2, i + 3), 16)
        local b3 = tonumber(hex:sub(i + 4, i + 5), 16)
        out[#out + 1] = B64_CHARS:sub(math.floor(b1 / 4) + 1, math.floor(b1 / 4) + 1)
        out[#out + 1] = B64_CHARS:sub((b1 % 4) * 16 + (b2 and math.floor(b2 / 16) or 0) + 1,
            (b1 % 4) * 16 + (b2 and math.floor(b2 / 16) or 0) + 1)
        if b2 then
            out[#out + 1] = B64_CHARS:sub((b2 % 16) * 4 + (b3 and math.floor(b3 / 64) or 0) + 1,
                (b2 % 16) * 4 + (b3 and math.floor(b3 / 64) or 0) + 1)
        else
            out[#out + 1] = "="
        end
        if b3 then
            out[#out + 1] = B64_CHARS:sub(b3 % 64 + 1, b3 % 64 + 1)
        else
            out[#out + 1] = "="
        end
        i = i + 6
    end
    return table.concat(out)
end

-- 对明文字符串做 PKCS#1 v1.5 加密，返回 Base64 串（网页端当前版本使用）
function M.rsa_encrypt_b64(message)
    local hex, err = M.rsa_encrypt_hex(message)
    if not hex then return nil, err end
    return M.hex_to_base64(hex)
end

-- 调试/测试用：十六进制大数模幂
function M._powmod_hex(base_hex, exp, mod_hex)
    local b = hex_to_limbs(base_hex)
    local m = hex_to_limbs(mod_hex)
    return limbs_to_hex(modpow(b, exp, m))
end

function M._mul_hex(a_hex, b_hex)
    return limbs_to_hex(mul(hex_to_limbs(a_hex), hex_to_limbs(b_hex)))
end

function M._mod_hex(a_hex, m_hex)
    return limbs_to_hex(mod_bytes(limbs_to_bytes(hex_to_limbs(a_hex)), hex_to_limbs(m_hex)))
end

M._modulus_hex = MODULUS_HEX

return M
