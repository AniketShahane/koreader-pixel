--[[--
Can a phone on the same Wi-Fi wake this Kindle while it sleeps, and what does sleeping with
Wi-Fi on cost? Amazon's kernel drops Wi-Fi at every sleep unless it's told to wake on it
("wowlan"), and nothing on the Kindle tells it. This test does, for as long as it runs:

The first run (26 December 2026) showed that this isn't enough: Wi-Fi was gone after all 12
sleeps, though it came back by itself each time. MediaTek's driver has a switch of its own,
and drops the network at every sleep while that is off. So now:

1. Short sleeps of 20 s, by us and not by powerd, each with more of the driver's switches on,
   until Wi-Fi is still there afterwards.
2. 15 minutes of 5-minute sleeps in which a page on port 8128 answers phones on the same
   network: does opening it wake the Kindle?
3. Sleeps of 15 minutes for the rest of 6 hours. What they use, next to the first run's 8 mAh
   an hour with 5-minute sleeps, tells what one check costs and what sleeping costs.
4. One sleep by powerd itself, 3 minutes: if Wi-Fi survives that too, our own isn't needed.

It only sleeps after an alarm was set and read back, and stops at the first sign of trouble.
Nothing it changes survives a restart. The answers go where Measure's go.
]]

local Device = require("device")
local Measure = require("pixel/measure")
local UIManager = require("ui/uimanager")
local time = require("ui/time")

local WakeTest = {
    FIRST = 20, SLEEP = 300, LONG = 900, TOTAL = 6 * 3600, THEIRS = 180, -- seconds
    PORT = 8128, OPEN = 900,
    UP = 3,          -- seconds awake after each sleep
    PATIENCE = 25,   -- seconds for Wi-Fi to come back
    REFUSALS = 10,
    LOW = 20,
    LINES = 14,      -- sleeps written down one by one
    -- What to tell the driver, one try after the other. It forgets all of it at a restart.
    TRIES = {
        { "SET_WOW_ENABLE 1" },
        { "SET_CFG Wow 1", "SET_CFG WowEnable 1", "SET_CFG AdvPws 1", "SET_WOW_ENABLE 1" },
    },
    STATE = "/sys/power/state", RTC = "/sys/class/rtc/",
}

local run
local function say(...) table.insert(run.lines, string.format(...)) end

local function output(cmd)
    local p = io.popen(cmd .. " 2>/dev/null", "r")
    if not p then return "" end
    local s = p:read("*a") or ""
    p:close()
    return s
end

local function save()
    local f = io.open(Measure.file(), "w")
    if not f then return end
    f:write(table.concat(run.lines, "\n"), "\n")
    f:close()
end

--- This Kindle's own address, or nil when it isn't on a home network.
function WakeTest.address()
    local ip = output("ifconfig wlan0"):match("inet%D-(%d+%.%d+%.%d+%.%d+)")
    if ip and (ip:find("^192%.168%.") or ip:find("^10%.") or ip:find("^172%.1[6-9]%.")
        or ip:find("^172%.2%d%.") or ip:find("^172%.3[01]%.")) then return ip end
end

--- Start at the next locking.
function WakeTest.ask() WakeTest.asked = true end

function WakeTest.running() return run ~= nil end
--- While we sleep and wake by ourselves, powerd must not. (Glance tells it to wait.)
function WakeTest.holding() return run ~= nil and run.phase == "ours" end

local function wifiUp() return output("wpa_cli -i wlan0 status"):find("wpa_state=COMPLETED", 1, true) ~= nil end

---------------------------------------------------------------------------
-- The page a phone can open, only from the same network and only for a while
---------------------------------------------------------------------------

local function rules(flag, net)
    os.execute(string.format("iptables %s INPUT -i wlan0 -p tcp -s %s --dport %d -j ACCEPT 2>/dev/null; "
        .. "iptables %s OUTPUT -o wlan0 -p tcp -d %s --sport %d -j ACCEPT 2>/dev/null",
        flag, net, WakeTest.PORT, flag, net, WakeTest.PORT))
end

local function openPage(ip)
    local server = require("socket").bind(ip, WakeTest.PORT, 4)
    if not server then return say("couldn't open the page") end
    server:settimeout(0)
    run.server, run.net = server, ip:match("^(%d+%.%d+%.%d+%.)") .. "0/24"
    rules("-I", run.net)
end

local function closePage()
    if not run.server then return end
    run.server:close()
    run.server = nil
    rules("-D", run.net)
end

-- Answer who's waiting. What they send is thrown away.
local function answer()
    while run.server do
        local client = run.server:accept()
        if not client then return end
        run.hits = run.hits + 1
        client:settimeout(1)
        client:receive("*l")
        local text = string.format("Your Kindle woke up. Visit %d.\n", run.hits)
        client:send("HTTP/1.0 200 OK\r\nContent-Type: text/plain\r\nCache-Control: no-store\r\nContent-Length: "
            .. #text .. "\r\nConnection: close\r\n\r\n" .. text)
        client:close()
    end
end

---------------------------------------------------------------------------
-- The Wi-Fi driver's own switches
---------------------------------------------------------------------------

local ffi = require("ffi")
require("ffi/posix_h")
pcall(ffi.cdef, [[
struct pixel_wifi_cmd { char *buf; int used; int total; };
struct pixel_wifi_req { char name[16]; void *data; char rest[16]; };
]])

--- Tell the driver something. Returns its answer ("" for none), or nil when it can't be told.
function WakeTest.driver(cmd)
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
        local said = ffi.string(buf, math.min(1023, #ffi.string(buf, 1023):match("^%Z*")))
        return said ~= cmd and said:gsub("%s+", " ") or ""
    end
    -- the other way in, where it exists; this one never answers
    local f = io.open("/proc/net/wlan/driver", "w")
    if not f then return nil end
    f:setvbuf("no")
    ok = f:write(cmd)
    f:close()
    return ok and "" or nil
end

-- The next set of switches. False when there is none, or the driver doesn't listen.
local function nextTry()
    local try = WakeTest.TRIES[run.try + 1]
    if not try then return false end
    run.try = run.try + 1
    for _i, cmd in ipairs(try) do
        if not WakeTest.driver(cmd) then
            say("the driver didn't take: %s", cmd)
            return false
        end
    end
    -- which packets may wake it: only those for our page
    WakeTest.driver("SET_WOW_TCP 0 " .. WakeTest.PORT)
    WakeTest.driver("SET_WOW_UDP 0 " .. WakeTest.PORT)
    return true
end

-- Back to how it was, or to the driver's defaults where it didn't say
local function switchesBack()
    if run.try == 0 then return end
    WakeTest.driver("SET_WOW_TCP 1")
    WakeTest.driver("SET_WOW_UDP 1")
    if run.try > 1 then
        for _i, key in ipairs{ "Wow", "WowEnable", "AdvPws" } do
            WakeTest.driver("SET_CFG " .. key .. " " .. (run.was[key] or "0"))
        end
    end
    WakeTest.driver("SET_WOW_ENABLE " .. (run.was.WowEnable or "0"))
end

---------------------------------------------------------------------------
-- Sleeping
---------------------------------------------------------------------------

local function writeTo(path, s)
    local f = io.open(path, "w")
    if not f then return false end
    f:setvbuf("no") -- a buffer would try a refused write a second time
    local ok = f:write(s)
    f:close()
    return ok and true or false
end

-- An alarm that was read back, or no sleep at all.
local function alarm(seconds)
    for _i, name in ipairs{ "rtc0", "rtc1" } do
        local path = WakeTest.RTC .. name .. "/wakealarm"
        writeTo(path, "0")
        if writeTo(path, "+" .. seconds) then
            local f = io.open(path, "r")
            local set = f and f:read("*n")
            if f then f:close() end
            if set then return path end
        end
    end
end

-- Returns seconds asleep, or nil when the kernel refused.
local function sleep(seconds)
    local path = alarm(seconds)
    if not path then return nil, "no alarm" end
    local boot, mono = time.boottime_or_realtime_coarse(), time.monotonic()
    local ok = writeTo(WakeTest.STATE, "mem")
    local slept = time.to_s((time.boottime_or_realtime_coarse() - boot) - (time.monotonic() - mono))
    writeTo(path, "0")
    if not ok then return nil, "refused" end
    return slept
end

local finish, night

local function battery()
    local _, left = Measure.battery()
    return left
end

local function summary()
    local minutes, left = (os.time() - run.at) / 60, battery()
    say("SLEPT %.0f of %.0f min in %d sleeps, Wi-Fi kept in %d", run.slept / 60, minutes, run.sleeps, run.kept)
    say("woken early %d times, page opened %d times", run.early, run.hits)
    if not left then return end
    say("used %.0f mAh, %.0f left", (run.left or left) - left, left)
    if run.long_left then
        say("15-min sleeps: %.0f mAh in %.0f min", run.long_left - left, (os.time() - run.long_at) / 60)
    end
end

-- 4. powerd's own sleep
local function theirs()
    closePage()
    summary()
    run.phase = "theirs"
    run.boot, run.mono = time.boottime_or_realtime_coarse(), time.monotonic()
    save()
    Device.wakeup_mgr:addTask(WakeTest.THEIRS, WakeTest.theirsDone)
end

function WakeTest.theirsDone()
    if not run then return end
    local slept = time.to_s((time.boottime_or_realtime_coarse() - run.boot) - (time.monotonic() - run.mono))
    finish(string.format("Kindle's own sleep: %.0f s, Wi-Fi %s after it. DONE", slept, wifiUp() and "UP" or "lost"))
end

-- Awake for a moment after a sleep: is Wi-Fi still there, and is somebody at the page?
function WakeTest.awake()
    if not WakeTest.holding() then return end
    local hits = run.hits
    answer()
    if not wifiUp() then
        run.lost = run.lost or os.time()
        if os.time() - run.lost >= WakeTest.PATIENCE then
            say("%s", run.line)
            summary()
            return finish("STOPPED: Wi-Fi lost after a sleep")
        end
        return UIManager:scheduleIn(1, WakeTest.awake)
    end
    if run.line then
        local kept = not run.lost
        if kept then run.kept = run.kept + 1 end
        if run.sleeps <= WakeTest.LINES then
            say("%s, Wi-Fi %s", run.line, kept and "KEPT" or string.format("back after %d s", os.time() - run.woke))
        end
        run.line, run.lost = nil, nil
        if run.trying then
            run.trying = not kept and nextTry()
            if not run.trying then say(kept and "KEPT with switches %d" or "Wi-Fi drops with every switch (%d)", run.try) end
        end
    end
    save()
    if run.hits > hits then return UIManager:scheduleIn(2, night) end -- let the answer leave first
    night()
end

function night()
    local now = os.time()
    if now - run.at >= WakeTest.TOTAL then return theirs() end
    local open = now - run.at < WakeTest.OPEN
    if not open then closePage() end
    local level = require("pixel/glance").battery()
    if level and level < WakeTest.LOW then
        summary()
        return finish("STOPPED: battery low")
    end
    if not open and not run.long_at then run.long_at, run.long_left = now, battery() end
    local seconds = run.trying and WakeTest.FIRST or open and WakeTest.SLEEP or WakeTest.LONG
    local slept, why = sleep(seconds)
    if not slept then
        run.refused = run.refused + 1
        if why == "no alarm" or run.refused >= WakeTest.REFUSALS then
            summary()
            return finish("STOPPED: " .. why)
        end
        return UIManager:scheduleIn(WakeTest.UP, night)
    end
    run.refused = 0
    run.sleeps, run.slept = run.sleeps + 1, run.slept + slept
    run.woke = os.time()
    if not wifiUp() then run.lost = run.woke end
    run.line = string.format("sleep %d: %.0f of %d s", run.sleeps, slept, seconds)
    if slept < seconds - 5 then
        run.early = run.early + 1
        run.line = run.line .. ", WOKEN " .. (WakeTest.driver("GET_WOW_REASON") or ""):gsub("^%s+", "")
    end
    UIManager:scheduleIn(WakeTest.UP, WakeTest.awake)
end

-- (it may be called from a timer that was meant for an earlier run)
local function start()
    if WakeTest.holding() then night() end
end

function finish(why)
    closePage()
    UIManager:unschedule(WakeTest.awake)
    UIManager:unschedule(night)
    UIManager:unschedule(start)
    Device.wakeup_mgr:removeTasks(nil, WakeTest.theirsDone)
    switchesBack()
    os.execute("iw phy " .. run.phy .. " wowlan disable >/dev/null 2>&1")
    say("%s", why)
    save()
    run = nil
    require("pixel/glance").arm()
end

--- The Kindle was locked. True when the test starts.
function WakeTest.onLock(plugged)
    if not WakeTest.asked then return false end
    WakeTest.asked = nil
    Measure.keep()
    run = { lines = {}, phase = "ours", at = os.time(), left = battery(), slept = 0, sleeps = 0, early = 0, hits = 0, refused = 0,
        kept = 0, try = 0, was = {} }
    run.phy = output("iw phy"):match("Wiphy (%w+)") or "phy0"
    say("WAKE TEST %s", os.date("%Y-%m-%d %H:%M"))
    local ip = WakeTest.address()
    if plugged then finish("It was on the charger. Unplug it and start again."); return false end
    if not ip or not wifiUp() then finish("Wi-Fi wasn't connected. Connect it and start again."); return false end
    os.execute("iw phy " .. run.phy .. " wowlan enable any >/dev/null 2>&1")
    local set = output("iw phy " .. run.phy .. " wowlan show"):gsub("%s+", " ")
    say("wowlan: %s", set)
    if not set:find("any") then finish("STOPPED: wake on Wi-Fi can't be turned on"); return false end
    say("battery %.0f mAh left", run.left or 0)
    local seen = {}
    for _i, key in ipairs{ "Wow", "WowEnable", "AdvPws" } do
        run.was[key] = (WakeTest.driver("GET_CFG " .. key) or ""):match("^%s*(%d+)%s*$")
        table.insert(seen, key .. " " .. (run.was[key] or "?"))
    end
    say("driver: %s", table.concat(seen, ", "))
    run.trying = nextTry()
    openPage(ip)
    save()
    UIManager:scheduleIn(20, start) -- the screen is drawn, the first check is done
    return true
end

--- Unlocked or plugged in: what there is so far stays.
function WakeTest.stop(why)
    if not run then return end
    answer()
    if run.phase == "ours" then summary() end
    finish("STOPPED: " .. why)
end

return WakeTest
