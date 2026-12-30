--[[--
Sleep that Wi-Fi comes back from.

When the Kindle's own power service (powerd) puts it to sleep, Wi-Fi can't join again until you
press power. When we do it ourselves, with "wake on Wi-Fi" (wowlan) on, Wi-Fi is back by itself
within about 18 seconds: 12 times out of 12 on the real Kindle (26 December 2026).

Here are the steps for that, used by Glance (checks while locked) and WakeTest. A sleep only
starts after an alarm was set and read back. Nothing changed here survives a restart.
]]

local ffi = require("ffi")
local time = require("ui/time")

require("ffi/posix_h")
pcall(ffi.cdef, [[
struct pixel_wifi_cmd { char *buf; int used; int total; };
struct pixel_wifi_req { char name[16]; void *data; char rest[16]; };
]])

local Nap = { STATE = "/sys/power/state", RTC = "/sys/class/rtc/" }

local function output(cmd)
    local p = io.popen(cmd .. " 2>/dev/null", "r")
    if not p then return "" end
    local s = p:read("*a") or ""
    p:close()
    return s
end

function Nap.wifiUp() return output("wpa_cli -i wlan0 status"):find("wpa_state=COMPLETED", 1, true) ~= nil end

local function writeTo(path, s)
    local f = io.open(path, "w")
    if not f then return false end
    f:setvbuf("no") -- a buffer would try a refused write a second time
    local ok = f:write(s)
    f:close()
    return ok and true or false
end

--- Can this Kindle sleep on our word, and wake by an alarm?
function Nap.possible()
    local f = io.open(Nap.STATE, "r")
    local states = f and f:read("*a") or ""
    if f then f:close() end
    if not states:find("mem", 1, true) then return false end
    for _i, name in ipairs{ "rtc0", "rtc1" } do
        f = io.open(Nap.RTC .. name .. "/wakealarm", "r")
        if f then
            f:close()
            return true
        end
    end
    return false
end

-- An alarm that was read back, or no sleep at all.
local function alarm(seconds)
    for _i, name in ipairs{ "rtc0", "rtc1" } do
        local path = Nap.RTC .. name .. "/wakealarm"
        writeTo(path, "0")
        if writeTo(path, "+" .. seconds) then
            local f = io.open(path, "r")
            local set = f and f:read("*n")
            if f then f:close() end
            if set then return path end
        end
    end
end

--- Sleep now. Returns seconds asleep, or nil and why not.
function Nap.sleep(seconds)
    local path = alarm(seconds)
    if not path then return nil, "no alarm" end
    local boot, mono = time.boottime_or_realtime_coarse(), time.monotonic()
    local ok = writeTo(Nap.STATE, "mem")
    local slept = time.to_s((time.boottime_or_realtime_coarse() - boot) - (time.monotonic() - mono))
    writeTo(path, "0")
    if not ok then return nil, "refused" end
    return slept
end

--- Without this, Amazon's kernel makes Wi-Fi leave the network for good at every sleep.
-- Returns whether it's on now, and what the kernel says.
function Nap.wakeOnWifi(on)
    Nap.phy = Nap.phy or output("iw phy"):match("Wiphy (%w+)") or "phy0"
    os.execute("iw phy " .. Nap.phy .. " wowlan " .. (on and "enable any" or "disable") .. " >/dev/null 2>&1")
    if not on then return false end
    local set = output("iw phy " .. Nap.phy .. " wowlan show"):gsub("%s+", " ")
    return set:find("any") ~= nil, set
end

--- Tell the Wi-Fi driver something. Returns its answer ("" for none), or nil when it can't be told.
function Nap.driver(cmd)
    local C = ffi.C
    local fd = C.socket(2, 2, 0) -- AF_INET, SOCK_DGRAM
    if fd < 0 then return nil end
    local buf = ffi.new("char[1024]")
    ffi.copy(buf, cmd)
    local c = ffi.new("struct pixel_wifi_cmd", { buf, #cmd + 1, 1024 })
    local req = ffi.new("struct pixel_wifi_req")
    ffi.copy(req.name, "wlan0")
    req.data = c
    local ok = C.ioctl(fd, 0x89F1, req) >= 0 -- SIOCDEVPRIVATE + 1
    C.close(fd)
    if ok then
        local said = ffi.string(buf, 1023):match("^%Z*")
        return said ~= cmd and (said:gsub("%s+", " ")) or ""
    end
    -- the other way in, where it exists; this one never answers
    return writeTo("/proc/net/wlan/driver", cmd) and "" or nil
end

--- What the kernel said about Wi-Fi during the last sleep, without names of networks.
function Nap.kernel()
    local names, lines = {}, {}
    for name in output("wpa_cli -i wlan0 list_networks"):gmatch("\n%d+\t([^\t\n]+)") do table.insert(names, name) end
    local now = output("wpa_cli -i wlan0 status"):match("\nssid=([^\n]+)")
    if now then table.insert(names, now) end
    table.sort(names, function(a, b) return #a > #b end)
    for line in output("dmesg | tail -n 1500"):gmatch("[^\n]+") do
        if line:find("suspend entry", 1, true) then lines = {} end
        local low = line:lower()
        if low:find("wlan") or low:find("wow") or low:find("suspend") or low:find("resume") or low:find("wake")
            or low:find("deauth") or low:find("disconn") or low:find("cfg80211") then
            for _i, name in ipairs(names) do
                local from, to = line:find(name, 1, true)
                while from do
                    line = line:sub(1, from - 1) .. "*" .. line:sub(to + 1)
                    from, to = line:find(name, from + 1, true)
                end
            end
            line = line:gsub('"[^"]*"', "*"):gsub("'[^']*'", "*"):gsub("%x%x:%x%x:[%x%*:]+", "<mac>")
            table.insert(lines, line)
        end
    end
    -- (it's told in order: the start has the reason)
    return table.concat(lines, "\n", 1, math.min(#lines, 70))
end

return Nap
