--[[--
One line on the locked screen: how much is new, how much needs you, how many events are
left today and when the next one starts, the Kindle's battery, and when the messages were
checked. Numbers only, since anyone can see it.

    [2 NEW]  (bell) 3  (calendar) 2, NEXT 11:00      (battery) 81%  AT 9:42

* When you lock the Kindle it asks the relay once: Wi-Fi stays up for about a minute.
* If you choose so, it also wakes itself every hour or so in the daytime, asks, redraws
  only this line without a flash, and sleeps on. The page doesn't open. While charging a
  Kindle never really sleeps, so there these checks don't happen.

Wi-Fi is the hard part of the second one. While a Kindle is locked its own Wi-Fi
service may refuse to connect. So this waits for it first, and then asks the layer below
(wpa_supplicant) once. It is careful, because failed tries can make the Kindle forget a
Wi-Fi password: after one failure it leaves Wi-Fi alone until you lock the Kindle again,
and after three failures in a row the timed check turns itself off.

koreader/pixel_glance.log keeps what happened and the battery level, never a message.
]]

local Brief = require("pixel/brief")
local DataStorage = require("datastorage")
local Device = require("device")
local UIManager = require("ui/uimanager")
local logger = require("logger")

local Glance = {
    CHOICES = { 0, 30, 60, 180 }, -- minutes between checks; 0 = only when locking
    FROM = 7, TO = 23,            -- hours in which the Kindle may wake itself
    LOW = 20,                     -- below this battery level it doesn't
    MAX_FAILS = 3,
    OWN = 5, JOIN = 15,           -- seconds to wait for Wi-Fi by itself, and with help
    LOG_LINES = 300,
}

function Glance.enabled() return G_reader_settings:nilOrTrue("pixel_glance") and Brief.hasFeed() end

--- Minutes between checks while locked, 0 for none.
function Glance.every() return G_reader_settings:readSetting("pixel_glance_every") or 0 end

function Glance.setEvery(minutes)
    G_reader_settings:saveSetting("pixel_glance_every", minutes)
    G_reader_settings:delSetting("pixel_glance_fails")
end

--- Only a Kindle whose own lock screen is off can wake itself for us.
function Glance.canWakeItself() return Device.wakeup_mgr ~= nil and Device.powerd.getPowerdState ~= nil end

--- The timed check gave up by itself.
function Glance.gaveUp() return (G_reader_settings:readSetting("pixel_glance_fails") or 0) >= Glance.MAX_FAILS end

---------------------------------------------------------------------------
-- The words
---------------------------------------------------------------------------

--- { new = "2 NEW" or nil, needs = 3, events = 1, next = "11:00" or nil, at = "AT 9:42" }, and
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
    if os.date("%Y%j", at) ~= os.date("%Y%j", now) then clock = os.date("%a", at):upper() .. " " .. clock end
    w.new = new > 0 and new .. " NEW" or nil
    w.at = "AT " .. clock
    return w
end

--- The Kindle's battery in percent, or nil.
function Glance.battery()
    local ok, level = pcall(function() return Device.powerd:getCapacityHW() end)
    level = ok and tonumber(level) or nil
    return level and level >= 0 and level <= 100 and level or nil
end
local battery = Glance.battery

---------------------------------------------------------------------------
-- The log
---------------------------------------------------------------------------

function Glance.logFile() return DataStorage:getDataDir() .. "/pixel_glance.log" end

local function log(...)
    local line = string.format("%s  %s%%  %s", os.date("%Y-%m-%d %H:%M:%S"), battery() or "?", table.concat({ ... }, " "))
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

--- Get online while locked. Returns how ("itself", "helped") or nil, the steps, and how to undo it.
function Glance.connect()
    local steps = {}
    local function online() return joined() and hasAddress() end
    local s = waitFor(online, Glance.OWN)
    if s then return "itself", "Wi-Fi by itself after " .. s .. " s" end
    if output("lipc-get-prop com.lab126.cmd wirelessEnable"):match("%d+") == "0" then return "off", "Wi-Fi is off" end
    table.insert(steps, "not by itself")
    local function undo()
        if not locked() then return end -- the Kindle's own service has taken over
        os.execute("route del default dev wlan0 2>/dev/null; ifconfig wlan0 0.0.0.0 2>/dev/null; wpa_cli -i wlan0 disconnect >/dev/null 2>&1")
    end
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

local function numbers(w) return table.concat({ w.new or "", w.note or "", w.needs, w.events }, "|") end

local function cancelAlarm()
    local mgr = Device.wakeup_mgr
    if not mgr then return end
    mgr:removeTasks(nil, timedCheck)
    if not mgr._task_queue[1] then mgr:unsetWakeupAlarm() end
end

--- Seconds until the next check, or nil. Mornings start at FROM.
function Glance.nextCheck(now)
    local every = Glance.every() * 60
    if every <= 0 then return nil end
    -- A Kindle that has slept for an hour goes into a deeper sleep that takes longer to
    -- leave: hourly means a little earlier than that
    if every == 3600 then every = 3420 end
    local t = os.date("*t", now + every)
    if t.hour >= Glance.FROM and t.hour < Glance.TO then return every end
    local day = t.hour >= Glance.TO and t.day + 1 or t.day
    return os.time{ year = t.year, month = t.month, day = day, hour = Glance.FROM, min = 0, sec = 0 } - now
end

local function arm()
    cancelAlarm()
    if not (asleep and Glance.enabled() and Glance.canWakeItself()) or Glance.gaveUp() then return end
    local s = Glance.nextCheck(os.time())
    if not s then return end
    local level = battery()
    if level and level < Glance.LOW then return log("battery low, no more checks") end
    Device.wakeup_mgr:addTask(s, timedCheck)
end

function timedCheck()
    if not asleep or not Glance.enabled() then return end
    if Brief.busy then return arm() end
    local before = numbers(Glance.words(os.time()))
    Glance.working = os.time()
    Brief.fetchFeed(Glance.connect, function(res, ok)
        Glance.working = nil
        local connected = ok or res.how ~= nil -- ("off": turned off by hand, nothing is wrong)
        local fails = connected and 0 or (G_reader_settings:readSetting("pixel_glance_fails") or 0) + 1
        G_reader_settings:saveSetting("pixel_glance_fails", fails)
        local w = Glance.words(os.time())
        log("timed:", res.steps or "no answer", ok and ", fetched" or ", nothing fetched", numbers(w) ~= before and ", changed" or "")
        if not asleep then return end
        redraw(true)
        if connected then arm() end
    end)
end

--- The sleep screen is up.
function Glance.onLock()
    if asleep then return end
    asleep = true
    Glance.install()
    if not Glance.enabled() then return end
    log("locked")
    arm()
    UIManager:scheduleIn(1.5, Glance.lockCheck)
end

function Glance.lockCheck()
    if not asleep or Brief.busy or not Brief.online() then return end
    Brief.fetchFeed(nil, function(_, ok)
        log(ok and "at locking: fetched" or "at locking: nothing fetched")
        if ok then redraw() end
    end)
end

--- The cable went in or out while locked: the battery level on the screen is old.
function Glance.onCable()
    UIManager:unschedule(redraw)
    UIManager:scheduleIn(1, redraw)
end

--- You pressed power.
function Glance.onUnlock()
    if asleep and Glance.enabled() then log("opened") end
    asleep = false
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
        if Glance.working and os.time() - Glance.working < 90 and self.lipc_handle then
            self.lipc_handle:set_int_property("com.lab126.powerd", "deferSuspend", 10)
        end
        return orig(self, ...)
    end
end

return Glance
