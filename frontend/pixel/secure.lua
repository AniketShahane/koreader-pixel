--[[--
The locks on the dashboard's messages.

* Messages are encrypted on the phone with a key only the phone and this Kindle
  have (AES-256-GCM). The relay in between stores and forwards sealed text.
* Pairing: the phone sends that key over the home Wi-Fi, sealed with the code
  you type here. The code carries 64 random bits, stretched with PBKDF2, so
  someone who records the Wi-Fi can't work it out.
* Requests with a key in them only go to Google, over checked TLS.

If anything here doesn't add up, the answer is nil: never a guess.
]]

local ffi = require("ffi")

local Secure = {
    PORT = 47823,             -- the phone app listens here while it shows a code
    ROUNDS = 200000,          -- PBKDF2-HMAC-SHA256; the phone uses the same number
    HOSTS = { ["script.google.com"] = true, ["script.googleusercontent.com"] = true },
}

local lib
local function crypto()
    if lib then return lib end
    require("ffi/loadlib")
    require("ffi/crypto_h")
    pcall(ffi.cdef, [[
const EVP_CIPHER *EVP_aes_256_gcm(void);
]])
    pcall(ffi.cdef, [[
int EVP_CIPHER_CTX_ctrl(EVP_CIPHER_CTX *ctx, int type, int arg, void *ptr);
]])
    pcall(ffi.cdef, [[
typedef struct env_md_st PIXEL_EVP_MD;
const PIXEL_EVP_MD *EVP_sha256(void);
int PKCS5_PBKDF2_HMAC(const char *pass, int passlen, const unsigned char *salt, int saltlen, int iter,
    const PIXEL_EVP_MD *digest, int keylen, unsigned char *out);
]])
    lib = ffi.loadlib("crypto", "57")
    return lib
end

local TAG_LEN, SET_TAG = 16, 0x11 -- EVP_CTRL_GCM_SET_TAG

--- Open a sealed box: base64 of nonce (12 bytes), text, tag (16 bytes).
-- `about` must be exactly what it was sealed with. Returns the text, or nil.
function Secure.open(key, box, about)
    if type(box) ~= "string" or type(key) ~= "string" or #key ~= 32 then return nil end
    local ok, raw = pcall(require("ffi/sha2").base64_to_bin, box)
    if not ok or type(raw) ~= "string" or #raw < 12 + TAG_LEN then return nil end
    local C = crypto()
    local nonce, tag = raw:sub(1, 12), raw:sub(-TAG_LEN)
    local sealed = raw:sub(13, -TAG_LEN - 1)
    local ctx = C.EVP_CIPHER_CTX_new()
    if ctx == nil then return nil end
    local out, n = ffi.new("unsigned char[?]", #sealed + 16), ffi.new("int[1]")
    local tag_buf = ffi.new("unsigned char[16]", tag)
    -- GCM's nonce is 12 bytes unless told otherwise, which is what we use.
    local fine = C.EVP_DecryptInit_ex(ctx, C.EVP_aes_256_gcm(), nil, key, nonce) == 1
        and C.EVP_DecryptUpdate(ctx, nil, n, about, #about) == 1
        and C.EVP_DecryptUpdate(ctx, out, n, sealed, #sealed) == 1
    local len = n[0]
    fine = fine and C.EVP_CIPHER_CTX_ctrl(ctx, SET_TAG, TAG_LEN, tag_buf) == 1
        and C.EVP_DecryptFinal_ex(ctx, out + len, n) == 1 -- checks the tag
    C.EVP_CIPHER_CTX_free(ctx)
    return fine and ffi.string(out, len) or nil
end

--- The key a pairing code stands for.
function Secure.stretch(code, salt)
    local C = crypto()
    local out = ffi.new("unsigned char[32]")
    if C.PKCS5_PBKDF2_HMAC(code, #code, salt, #salt, Secure.ROUNDS, C.EVP_sha256(), 32, out) ~= 1 then return nil end
    return ffi.string(out, 32)
end

local ALPHABET = "0123456789ABCDEFGHJKMNPQRSTVWXYZ" -- no I, L, O or U to mix up

--- A typed code -> { host = "3.23" (end of the phone's address), secret = what to unlock with } or nil.
-- 16 characters of 5 bits: 16 bits of address, then 64 random bits.
function Secure.readCode(code)
    code = code:upper():gsub("[%s%-]", ""):gsub("O", "0"):gsub("[IL]", "1")
    if #code ~= 16 then return nil end
    local bits = {}
    for c in code:gmatch(".") do
        local v = ALPHABET:find(c, 1, true)
        if not v then return nil end
        v = v - 1
        for i = 4, 0, -1 do table.insert(bits, math.floor(v / 2 ^ i) % 2) end
    end
    local function number(from)
        local n = 0
        for i = from, from + 7 do n = n * 2 + bits[i] end
        return n
    end
    return { host = number(1) .. "." .. number(9), secret = code }
end

--- GET an https address at Google, following only redirects that stay there.
-- Refuses to go on without a list of trusted certificates. Returns code, body.
function Secure.get(url)
    local http, socket = require("socket.http"), require("socket")
    local socketutil = require("socketutil")
    local cafile = require("ssl").get_system_ca()
    if not cafile then return nil, "no trusted certificates" end
    for _ = 1, 4 do
        local host = url:match("^https://([%w%.%-]+)/")
        if not Secure.HOSTS[host or ""] then return nil, "unexpected address" end
        local body = {}
        socketutil:set_timeout(15, 60)
        local code, headers = socket.skip(1, http.request{
            url = url, method = "GET", redirect = false, verify = "peer", cafile = cafile,
            headers = { ["user-agent"] = "KOReader-Pixel" }, sink = socketutil.table_sink(body),
        })
        socketutil:reset_timeout()
        if headers == nil then return nil, "no connection" end -- (the reason could quote the address)
        if code < 300 or code >= 400 then return code, table.concat(body) end
        url = headers.location or ""
    end
    return nil, "too many redirects"
end

return Secure
