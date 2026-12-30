--[[--
One line on the locked screen: how much is new, how much needs you, how many events are
left today and when the next one starts, the Kindle's battery, and when the messages were
checked. Numbers only, since anyone can see it.

    [2 NEW]  (bell) 3  (calendar) 2, NEXT 11:00      (battery) 81%  CHECKED 9:42

* When you lock the Kindle it asks the relay once: Wi-Fi stays up for about a minute.
* Asleep it can't be reached: its Wi-Fi is off. So in the daytime it wakes itself 5 minutes
  after locking and then every half hour (or what you chose), asks, redraws only this line
  without a flash, and sleeps on. The page doesn't open. For this it sleeps on our word and
  not on powerd's (see Nap), because only then Wi-Fi comes back.
* On the charger a Kindle stays awake. There it asks every minute and stays on Wi-Fi, and
  the line says LIVE instead of a time.

When Wi-Fi isn't back after a nap, the Kindle is probably away from home. It never tries to
join then; it only looks again at the next check, so it's up to date within one interval of
coming home.

Without naps (another Kindle, or the kernel refused) powerd sleeps as always. Then the Kindle's
own Wi-Fi service may refuse to connect, so this waits for it first, and then asks the layer
below (wpa_supplicant) once. It is careful, because failed tries can make the Kindle forget a
Wi-Fi password: after one failure it leaves Wi-Fi alone until you lock the Kindle again,
and after three failures in a row it tries only once a day.

koreader/pixel_glance.log keeps what happened and the battery level, never a message.
]]

local Brief = require("pixel/brief")
local DataStorage = require("datastorage")
local Device = require("device")
local Measure = require("pixel/measure")
local Nap = require("pixel/nap")
local UIManager = require("ui/uimanager")
local WakeTest = require("pixel/waketest")
local logger = require("logger")

local Glance = {
    CHOICES = { 0, 30, 60, 180 }, -- minutes between checks; 0 = only when locking
    USUAL = 30,                   -- until you choose
    FIRST = 300, LIVE = 60,       -- seconds: the first check after locking, and on the charger
    FROM = 7, TO = 23,            -- hours in which the Kindle may wake itself
    LOW = 20,                     -- below this battery level it doesn't
    MAX_FAILS = 3,
    OWN = 5, JOIN = 15,           -- seconds to wait for Wi-Fi by itself, and with help
    BACK = 25,                    -- after a nap: seconds for Wi-Fi to come back
    SOON = 8,                     -- after a nap without Wi-Fi: seconds before we help it back
    SETTLE = 4,                   -- seconds awake before a nap: the screen is still being drawn
    REFUSALS = 10, EARLY = 10,    -- so many in a row, and this Kindle doesn't nap well
    LOG_LINES = 300,
}

function Glance.enabled() return G_reader_settings:nilOrTrue("pixel_glance") and Brief.hasFeed() end

--- Minutes between checks while locked, 0 for none.
function Glance.every() return G_reader_settings:readSetting("pixel_glance_every") or Glance.USUAL end

function Glance.setEvery(minutes)
    G_reader_settings:saveSetting("pixel_glance_every", minutes)
    G_reader_settings:delSetting("pixel_glance_fails")
    G_reader_settings:delSetting("pixel_glance_failed_at")
end

--- Only a Kindle whose own lock screen is off can wake itself for us.
function Glance.canWakeItself() return Device.wakeup_mgr ~= nil and Device.powerd.getPowerdState ~= nil end

--- The timed check gave up by itself. A day later it tries once more: perhaps the Kindle was
-- only away from home.
function Glance.gaveUp()
    return (G_reader_settings:readSetting("pixel_glance_fails") or 0) >= Glance.MAX_FAILS
        and os.time() - (G_reader_settings:readSetting("pixel_glance_failed_at") or 0) < 24 * 3600
end

---------------------------------------------------------------------------
-- The words
---------------------------------------------------------------------------

--- { new = "2 NEW" or nil, needs = 3, events = 1, next = "11:00" or nil, at = "CHECKED 9:42" }, and
-- instead of the numbers note = "ALL QUIET" when there's nothing to count.
function Glance.words(now)
    local needs, Dashboard = Brief.needs(now), require("pixel/dashboard")
    local new, w = Brief.unseen(now), { needs = needs.total, events = Brief.eventsToday(now) }
    -- A time, not "in 1 h": it stays true while the Kindle sleeps
    for _, e in ipairs(Brief.events(now, 99)) do
        if not e.all_day and e.start > now then
            if os.date("%Y%j", e.start) == os.date("%Y%j", now) then w.next = Dashboard.clock(e.start) end
            break
        end
    end
    if needs.phone_at and now - needs.phone_at > Brief.PHONE_QUIET then w.note = "NO NEWS FROM YOUR PHONE"
    elseif w.needs == 0 and w.events == 0 then w.note = "ALL QUIET" end
    local at = needs.at
    local clock = Dashboard.clock(at)
    if os.date("%Y%j", at) ~= os.date("%Y%j", now) then clock = os.date("%a", at):upper() end
    w.new = new > 0 and new .. " NEW" or nil
    w.at = Glance.isLive(now) and "LIVE" or "CHECKED " .. clock
    return w
end

--- The Kindle's battery in percent, or nil.
function Glance.battery()
    local ok, level = pcall(function() return Device.powerd:getCapacityHW() end)
    level = ok and tonumber(level) or nil
    return level and level >= 0 and level <= 100 and level or nil
end
local battery = Glance.battery

--- Is it on a charger, full or not? Then it stays awake while locked.
function Glance.plugged()
    local ok, on = pcall(function() return Device.powerd:isChargingHW() or Device.powerd:isChargedHW() end)
    return ok and on or false
end

---------------------------------------------------------------------------
-- The log
---------------------------------------------------------------------------

function Glance.logFile() return DataStorage:getDataDir() .. "/pixel_glance.log" end

function Glance.kernelFile() return DataStorage:getDataDir() .. "/pixel_nap_kernel.log" end

local function log(...)
    local _, left = Measure.battery()
    local line = string.format("%s  %s%%%s  %s", os.date("%Y-%m-%d %H:%M:%S"), battery() or "?",
        left and string.format(" %.0f mAh", left) or "", table.concat({ ... }, " "))
    logger.info("Pixel glance:", line)
    local lines, f = {}, io.open(Glance.logFile(), "r")
    if f then
        for l in f:lines() do table.insert(lines, l) end
        f:close()
    end
    table.insert(lines, line)
    f = io.open(Glance.logFile(), "w")
    if not f then return end
    f:write(table.concat(lines, "\n", math.max(1, #lines - Glance.LOG_LINES + 1)), "\n")
    f:close()
end

--- The last n lines, for the menu.
function Glance.lastLines(n)
    local lines, f = {}, io.open(Glance.logFile(), "r")
    if not f then return "" end
    for l in f:lines() do table.insert(lines, l) end
    f:close()
    return table.concat(lines, "\n", math.max(1, #lines - n + 1))
end

---------------------------------------------------------------------------
-- Wi-Fi while locked. These run in a background process, so they may wait.
---------------------------------------------------------------------------

-- What to do with the address the router gives. The Kindle's own list of name servers stays.
local DHCP = [[
#!/bin/sh
case "$1" in
bound|renew)
    ifconfig "$interface" "$ip" netmask "${subnet:-255.255.255.0}"
    for r in $router; do route add default gw "$r" dev "$interface"; break; done
    list="$(readlink -f /etc/resolv.conf)"
    if [ -n "$dns" ] && [ -n "$list" ] && ! grep -q nameserver "$list"; then
        for d in $dns; do echo "nameserver $d"; done > "$list"
    fi ;;
esac
exit 0
]]

local function output(cmd)
    local p = io.popen(cmd .. " 2>/dev/null", "r")
    if not p then return "" end
    local s = p:read("*a") or ""
    p:close()
    return s
end

local function joined()
    return output("wpa_cli -i wlan0 status"):find("wpa_state=COMPLETED", 1, true) ~= nil
        or output("lipc-get-prop com.lab126.wifid cmState"):find("CONNECTED", 1, true) == 1
end
local function hasAddress()
    local s = output("ifconfig wlan0")
    return s:find("inet addr:%d") ~= nil or s:find("inet %d") ~= nil
end
local function locked()
    local s = output("lipc-get-prop com.lab126.powerd state")
    return s:find("screenSaver") ~= nil or s:find("[sS]uspend") ~= nil
end

local function waitFor(what, seconds)
    local ffiutil = require("ffi/util")
    for i = 0, seconds do
        if what() then return i end
        if i < seconds then ffiutil.sleep(1) end
    end
end

local function leave()
    if not locked() then return end -- the Kindle's own service has taken over
    os.execute("route del default dev wlan0 2>/dev/null; ifconfig wlan0 0.0.0.0 2>/dev/null; wpa_cli -i wlan0 disconnect >/dev/null 2>&1")
end

--- Get online while locked. Returns how ("itself", "helped") or nil, the steps, and how to undo it.
function Glance.connect()
    local steps, gave_up = {}, Glance.gaveUp() and not Measure.gap()
    local function online() return joined() and hasAddress() end
    local off = Glance.napping == "off"
    local s = waitFor(online, off and Glance.SOON or Glance.napping and Glance.BACK or Glance.OWN)
    if s then return "itself", "Wi-Fi by itself after " .. s .. " s" end
    if output("lipc-get-prop com.lab126.cmd wirelessEnable"):match("%d+") == "0" then return "off", "Wi-Fi is off" end
    table.insert(steps, "not by itself")
    if Glance.napping then
        if not off and not joined() then return nil, steps[1] end
        gave_up = false
    end
    if gave_up then return nil, steps[1] end
    -- On the charger it stays connected: joining again every minute would be worse
    local undo = not Glance.staying and not Glance.napping and leave or nil
    if not joined() then
        os.execute("wpa_cli -i wlan0 reconnect >/dev/null 2>&1")
        s = waitFor(joined, Glance.JOIN)
        table.insert(steps, s and ("joined after " .. s .. " s") or "couldn't join")
        if not s then return nil, table.concat(steps, ", "), undo end
    end
    if not hasAddress() then
        local script = os.tmpname()
        local f = io.open(script, "w")
        if f then f:write(DHCP); f:close() end
        os.execute("chmod 700 " .. script .. " && busybox udhcpc -i wlan0 -q -n -t 4 -T 3 -s " .. script .. " >/dev/null 2>&1")
        os.remove(script)
        table.insert(steps, hasAddress() and "got an address" or "no address")
        if not hasAddress() then return nil, table.concat(steps, ", "), undo end
    end
    return "helped", table.concat(steps, ", "), undo
end

---------------------------------------------------------------------------
-- Locking, waking
---------------------------------------------------------------------------

local asleep = false     -- between locking and waking by hand
local stopped = false    -- no Wi-Fi: no more checks until it's locked again
local slow = false       -- on the charger without Wi-Fi: not every minute
local by_hand = false    -- we joined Wi-Fi ourselves and stayed
local live_at            -- the last good check on the charger
local nap                -- while we do the sleeping: { left =, refused =, early =, kept =, switch = }
local timedCheck         -- (one function, so its alarm can be found again)

-- Redraw the line, and nothing else. After a long sleep the Kindle may have put a
-- banner over the bottom of the screen, so then that whole part is refreshed.
local function redraw(all)
    local widget = require("ui/screensaver").screensaver_widget
    local line = Glance.region
    if not (asleep and widget and line) then return end
    if all then
        local Geom, Screen = require("ui/geometry"), Device.screen
        local h = math.ceil(Screen:getHeight() / 8)
        line = Geom:new{ x = 0, y = Screen:getHeight() - h, w = Screen:getWidth(), h = h }
    end
    UIManager:setDirty(widget, "ui", line)
end

--- Is what's on the screen at most a minute or two old, and will it stay so?
function Glance.isLive(now)
    return asleep and not stopped and live_at ~= nil and now - live_at < 3 * Glance.LIVE
        and Glance.plugged() and Glance.nextCheck(now) == Glance.LIVE
end

local function leaveWifi()
    if by_hand then leave() end
    by_hand = false
end

local function numbers(w) return table.concat({ w.new or "", w.note or "", w.needs, w.events }, "|") end

local doze, dozed

local function cancelAlarm()
    UIManager:unschedule(timedCheck)
    UIManager:unschedule(doze)
    UIManager:unschedule(dozed)
    local mgr = Device.wakeup_mgr
    if not mgr then return end
    mgr:removeTasks(nil, timedCheck)
    if not mgr._task_queue[1] then mgr:unsetWakeupAlarm() end
end

--- Seconds until the next check, or nil. Mornings start at FROM.
function Glance.nextCheck(now, first)
    if Measure.gap() then return Measure.gap() end
    local every = Glance.every() * 60
    if every <= 0 then return nil end
    -- A Kindle that has slept for an hour goes into a deeper sleep that takes longer to
    -- leave: hourly means a little earlier than that
    if every == 3600 then every = 3420 end
    if Glance.plugged() then every = Glance.LIVE
    elseif first then every = Glance.FIRST end
    local t = os.date("*t", now + every)
    if t.hour >= Glance.FROM and t.hour < Glance.TO then return every end
    local day = t.hour >= Glance.TO and t.day + 1 or t.day
    return os.time{ year = t.year, month = t.month, day = day, hour = Glance.FROM, min = 0, sec = 0 } - now
end

-- Two ways to nap, turn by turn. The log shows what each costs and whether Wi-Fi stays.
-- "off": Wi-Fi is off during the nap and we connect again after it. With Wi-Fi on, a sleeping
--    Kindle used about 3 mAh an hour, without it under 1 (December 2026).
-- "on": it wakes on Wi-Fi, with all of the driver's switches for that. SET_WOW_ENABLE alone didn't
--    keep Wi-Fi connected. If this does, the phone can wake the Kindle.
local SWITCHES = { "Wow", "WowEnable", "AdvPws" }

local function switchesOn()
    nap.was = {}
    local seen = {}
    for _i, key in ipairs(SWITCHES) do
        nap.was[key] = (Nap.driver("GET_CFG " .. key) or ""):match("(%d+)%s*$")
        local said = Nap.driver("SET_CFG " .. key .. " 1")
        table.insert(seen, key .. " " .. (nap.was[key] or "?") .. (said and "" or " refused"))
    end
    table.insert(seen, "SET_WOW_ENABLE " .. (Nap.driver("SET_WOW_ENABLE 1") and "taken" or "refused"))
    nap.said = table.concat(seen, ", ")
end

local function switchesBack()
    if not nap.was then return end
    for _i, key in ipairs(SWITCHES) do
        -- (Wow is on by default, the others off)
        Nap.driver("SET_CFG " .. key .. " " .. (nap.was[key] or key == "Wow" and "1" or "0"))
    end
    Nap.driver("SET_WOW_ENABLE " .. (nap.was.WowEnable or "0"))
    nap.was = nil
end

local function endNap(why)
    if not nap then return end
    switchesBack()
    Nap.wakeOnWifi(false)
    if nap.count > 0 then
        log(string.format("naps end: %d, Wi-Fi kept in %d, Wi-Fi %s%s", nap.count, nap.kept, nap.way, why and ", " .. why or ""))
    end
    nap, Glance.napping = nil, nil
end

-- What the kernel said during the first nap of this locking, one per way
local function keepKernel()
    local others = {}
    local f = io.open(Glance.kernelFile(), "r")
    local mark = "-- Wi-Fi "
    if f then
        local mine
        for l in f:lines() do
            if l:sub(1, #mark) == mark then mine = l:find(mark .. nap.way .. ",", 1, true) == 1 end
            if not mine then table.insert(others, l) end
        end
        f:close()
    end
    f = io.open(Glance.kernelFile(), "w")
    if not f then return end
    table.insert(others, mark .. nap.way .. ", " .. os.date("%Y-%m-%d %H:%M:%S") .. (nap.said and ", " .. nap.said or ""))
    table.insert(others, Nap.kernel())
    f:write(table.concat(others, "\n"), "\n")
    f:close()
end

-- True when the sleeping is ours from here on.
local function startNap()
    if nap then return true end
    if Glance.no_nap or Measure.gap() or not Nap.possible() then return false end
    local on = Nap.wakeOnWifi(true)
    if not on then
        Nap.wakeOnWifi(false)
        return false
    end
    local off = not G_reader_settings:isTrue("pixel_nap_off")
    nap = { count = 0, kept = 0, refused = 0, early = 0, lost = 0, way = off and "off" or "on" }
    if off then Nap.wakeOnWifi(false) else switchesOn() end
    Glance.napping = nap.way
    return true
end

-- This Kindle doesn't nap well now: the rest of this locking is powerd's.
local function noNap(why)
    endNap(why)
    Glance.no_nap = true
    Glance.arm()
end

function doze()
    if not (asleep and nap) then return end
    if Glance.plugged() then return Glance.arm() end
    if Brief.busy then return UIManager:scheduleIn(Glance.SETTLE, doze) end
    local slept, why = Nap.sleep(math.max(1, math.floor(nap.till - os.time())))
    if not slept then
        nap.refused = nap.refused + 1
        if why == "no alarm" or nap.refused >= Glance.REFUSALS then return noNap(why) end
        return UIManager:scheduleIn(Glance.SETTLE, doze)
    end
    nap.refused = 0
    nap.up = Nap.wifiUp()
    -- (the power button also ends a nap: let that arrive first)
    UIManager:scheduleIn(2, dozed)
end

function dozed()
    if not (asleep and nap) then return end
    if nap.till - os.time() > 5 then
        nap.early = nap.early + 1
        if nap.early >= Glance.EARLY then return noNap("woken too often") end
        return UIManager:scheduleIn(Glance.SETTLE, doze)
    end
    nap.early = 0
    nap.count = nap.count + 1
    nap.held = nap.up and Nap.wifiUp()
    if nap.held then nap.kept = nap.kept + 1 end
    if nap.count == 1 then pcall(keepKernel) end
    -- (a locking without a nap tries the same way again)
    if nap.count == 2 then G_reader_settings:saveSetting("pixel_nap_off", nap.way == "off") end
    timedCheck()
end

local function arm(first)
    cancelAlarm()
    if Measure.holding() or WakeTest.running() then return end
    if not (asleep and Glance.enabled() and Glance.canWakeItself()) or stopped then return end
    local plugged = Glance.plugged()
    local level = battery()
    if level and level < Glance.LOW and not plugged then
        endNap()
        return log("battery low, no more checks")
    end
    if plugged then endNap("plugged in")
    elseif Glance.nextCheck(os.time(), first) and startNap() then
        nap.till = os.time() + Glance.nextCheck(os.time(), first)
        return UIManager:scheduleIn(first and 20 or Glance.SETTLE, doze) -- (first: the check at locking)
    end
    if Glance.gaveUp() and not plugged and not Measure.gap() then return end
    local s = Glance.nextCheck(os.time(), first)
    if not s then return end
    if slow then s = math.max(s, Glance.USUAL * 60) end
    if plugged then UIManager:scheduleIn(s, timedCheck) end -- awake; the alarm is for when it isn't
    Device.wakeup_mgr:addTask(s, timedCheck)
end

Glance.arm = arm

function timedCheck()
    if not asleep or not Glance.enabled() then return end
    if Brief.busy then return UIManager:scheduleIn(5, arm) end -- (not now: the alarm that rang is still in the list)
    local before = Glance.words(os.time())
    Glance.working = os.time()
    Glance.staying = Glance.plugged()
    local napping = nap ~= nil
    local started = os.time()
    Brief.fetchFeed(Glance.connect, function(res, ok)
        Glance.working = nil
        local connected = ok or res.how ~= nil -- ("off": turned off by hand, nothing is wrong)
        if napping then -- (nothing was joined by us, so nothing failed)
            if connected then G_reader_settings:saveSetting("pixel_glance_fails", 0) end
            -- Not again and again: a Kindle can forget the password of a network it can't join
            if nap and nap.way == "off" then
                nap.lost = connected and 0 or nap.lost + 1
                if nap.lost >= 2 and Nap.wakeOnWifi(true) then
                    log("Wi-Fi didn't come back twice, so it stays on during naps")
                    nap.way, Glance.napping = "still on", "still on"
                end
            end
        elseif not connected and not Glance.gaveUp() then
            G_reader_settings:saveSetting("pixel_glance_fails", (G_reader_settings:readSetting("pixel_glance_fails") or 0) + 1)
            G_reader_settings:saveSetting("pixel_glance_failed_at", os.time())
        elseif connected and not (Glance.staying and res.how == "itself") then
            -- (staying connected on the charger says nothing about joining after a sleep)
            G_reader_settings:saveSetting("pixel_glance_fails", 0)
        end
        by_hand = by_hand or Glance.staying and res.how == "helped"
        if by_hand and not Glance.plugged() then leaveWifi() end -- unplugged in the meantime
        -- Away from home, or Wi-Fi is down: naps and the charger go on, the rest stops here
        stopped = not connected and not napping and not Glance.staying
        slow = not connected and Glance.staying
        if napping and res.how == "off" then
            endNap("Wi-Fi is off")
            stopped = true
        end
        local first_live = Glance.staying and not live_at
        live_at = ok and Glance.staying and os.time() or nil
        local w = Glance.words(os.time())
        local changed = numbers(w) ~= numbers(before)
        if changed or not ok or first_live or not Glance.staying then
            log(Glance.staying and "on the charger:" or napping and (nap and nap.held and "nap, Wi-Fi kept:" or "nap:") or "timed:", res.steps or "no answer", ok and ", fetched" or ", nothing fetched", changed and ", changed" or "")
        end
        if not asleep then return end
        if Measure.gap() then
            Measure.checked(res.steps or "no answer", os.time() - started)
            if stopped then Measure.stop("no Wi-Fi while locked") end
        end
        if changed or w.at ~= Glance.shown or not Glance.staying then redraw(not Glance.staying) end
        if not stopped then arm() end
    end)
end

--- The sleep screen is up.
function Glance.onLock()
    if asleep then return end
    asleep, stopped, slow, by_hand, live_at, Glance.no_nap = true, false, false, false, nil, nil
    Glance.install()
    if not Glance.enabled() then return end
    log("locked")
    if not WakeTest.onLock(Glance.plugged()) then Measure.onLock(Glance.plugged()) end
    arm(true)
    UIManager:scheduleIn(1.5, Glance.lockCheck)
end

function Glance.lockCheck()
    if not asleep or Brief.busy or not Brief.online() then return end
    Brief.fetchFeed(nil, function(_, ok)
        log(ok and "at locking: fetched" or "at locking: nothing fetched")
        if ok then redraw() end
    end)
end

--- The cable went in or out while locked: the battery level on the screen is old, and from
-- now on it checks every minute, or no longer does.
function Glance.onCable(plugged)
    UIManager:unschedule(redraw)
    UIManager:scheduleIn(1, redraw)
    if not asleep then return end
    slow = false
    if plugged then
        stopped = false
        Measure.stop("plugged in")
        WakeTest.stop("plugged in")
    else
        live_at = nil
        leaveWifi()
    end
    arm()
end

--- You pressed power.
function Glance.onUnlock()
    if asleep and Glance.enabled() then log("opened") end
    if asleep then
        Measure.stop("opened")
        WakeTest.stop("opened")
    end
    endNap()
    asleep, by_hand, live_at = false, false, nil
    Glance.region = nil
    UIManager:unschedule(Glance.lockCheck)
    UIManager:unschedule(redraw)
    cancelAlarm()
end

--- powerd is about to sleep. It asks again every few seconds: hold it while a check runs.
function Glance.install()
    local powerd = Device.powerd
    if Glance.installed or not Glance.canWakeItself() then return end
    Glance.installed = true
    local orig = powerd.readyToSuspend
    function powerd:readyToSuspend(...)
        if (Measure.holding() or WakeTest.holding() or nap or Glance.working and os.time() - Glance.working < 90) and self.lipc_handle then
            self.lipc_handle:set_int_property("com.lab126.powerd", "deferSuspend", (WakeTest.holding() or nap) and 120 or 10)
        end
        return orig(self, ...)
    end
end

return Glance
