--[[--
One test, about 25 minutes on a locked Kindle off its charger, to find out what live updates
would cost here. It only reads. Three questions:

1. Could a message wake this Kindle while it sleeps? The chip has a line for that (Amazon's
   kernel source: R12_CONN2AP_WAKEUP_B, bit 5 of wake_src). Is it on, and does the Wi-Fi
   driver offer it?
2. What does it draw locked and awake, with Wi-Fi up, for 5 minutes?
3. What does one check cost, over 5 checks 4 minutes apart?

The answers go to koreader/pixel_measure.txt: no network name, address or serial number.
]]

local DataStorage = require("datastorage")
local Device = require("device")
local UIManager = require("ui/uimanager")

local Measure = {
    AWAKE = 300, STEP = 15,  -- seconds awake, and between readings
    CHECKS = 5, GAP = 240,   -- more often than every 3 minutes a Kindle hardly sleeps
    BATTERY = "/sys/class/power_supply/bd71827_bat/",
}

function Measure.file() return DataStorage:getDataDir() .. "/pixel_measure.txt" end

--- The result before this one: a new test starts a new file, and the old one may not be sent yet.
function Measure.before() return Measure.file() .. ".before" end
function Measure.keep()
    -- (a false start is only a few lines, and not worth an old result)
    if #Measure.results() > 300 then os.rename(Measure.file(), Measure.before()) end
end

--- Start at the next locking.
function Measure.ask() Measure.asked = true end

function Measure.results()
    local f = io.open(Measure.file(), "r")
    if not f then return "" end
    local s = f:read("*a")
    f:close()
    return s
end

local function number(name)
    local f = io.open(Measure.BATTERY .. name, "r")
    if not f then return nil end
    local n = f:read("*n")
    f:close()
    return n
end

--- The current in mA (more than 0 is out of the battery) and what's left in mAh, or nil.
function Measure.battery()
    local ua = number("current_now") -- (first: reading it refreshes the other two)
    local avg, left = number("current_avg"), number("charge_now")
    ua = avg or ua
    return ua and -ua / 1000, left and left / 1000
end

-- Read-only. Names of networks and addresses are never asked for.
local FACTS = [[
exec 2>/dev/null
echo "kernel $(uname -r), sleep: $(cat /sys/power/state)"
w=$(sed -n 's/^wake_src = //p' /sys/power/spm/suspend_ctrl | head -n 1)
echo "wake_src ${w:-unknown}"
echo "driver: $(iw phy | sed -n '/WoWLAN support/,/^\t[^ \t]/p' | grep '\*' | tr -d '\t' | tr '\n' ' ')"
ko=$(ls /lib/modules/*/extra/wlan_drv_gen4m.ko | head -n 1)
echo "wow in driver: $(grep -c -a -i wow "${ko:-/dev/null}")"
echo "wake names: $(cat /sys/class/wakeup/*/name | grep -i -E 'wlan|wifi|conn|wmt' | sort -u | tr '\n' ' ')"
echo "power save: $(iw dev wlan0 get power_save | sed 's/.*: //'), $(iw dev wlan0 link | grep -i -E 'dtim|beacon' | tr -d '\t' | tr '\n' ' ')"
]]

local STATE = "lipc-get-prop com.lab126.powerd state 2>/dev/null; wpa_cli -i wlan0 status 2>/dev/null | sed -n 's/^wpa_state=//p'"

local function output(cmd)
    local p = io.popen(cmd, "r")
    if not p then return "" end
    local s = p:read("*a") or ""
    p:close()
    return s
end

local run -- the test that's going on

local function say(...) table.insert(run.lines, string.format(...)) end

local function save()
    local f = io.open(Measure.file(), "w")
    if not f then return end
    f:write(table.concat(run.lines, "\n"), "\n")
    f:close()
end

--- Is it holding the Kindle awake right now? (Glance asks powerd to wait then.)
function Measure.holding() return run ~= nil and run.phase == "awake" end

--- Seconds between checks during the third part.
function Measure.gap() return run and run.phase == "checks" and Measure.GAP or nil end

local function finish(why)
    UIManager:unschedule(Measure.sample)
    say("%s", why)
    save()
    run = nil
end

local function startChecks()
    local seconds, _, left = os.time() - run.at, Measure.battery()
    local sum, max = 0, 0
    for _i, ma in ipairs(run.readings) do sum, max = sum + ma, math.max(max, ma) end
    local n = #run.readings
    if n > 0 then
        say("AWAKE %d s, %d readings: %.1f mA on average, %.1f most", seconds, n, sum / n, max)
    end
    if left and run.left then say("counter: %.0f mAh used", run.left - left) end
    say("Wi-Fi up in %d of %d readings, longest gap %d s", run.up, run.asked, run.longest)
    save()
    run.phase, run.at, run.left, run.checks = "checks", os.time(), left, 0
    require("pixel/glance").arm()
end

function Measure.sample()
    if not Measure.holding() then return end
    local now = os.time()
    run.longest = math.max(run.longest, now - run.last)
    run.last = now
    local ma = Measure.battery()
    if ma then table.insert(run.readings, ma) end
    run.asked = run.asked + 1
    if output(STATE):find("COMPLETED", 1, true) then run.up = run.up + 1 end
    if now - run.at >= Measure.AWAKE then return startChecks() end
    UIManager:scheduleIn(Measure.STEP, Measure.sample)
end

--- The Kindle was locked. True when the test starts.
function Measure.onLock(plugged)
    if not Measure.asked then return false end
    Measure.asked = nil
    Measure.keep()
    local now, ma, left = os.time(), Measure.battery()
    run = { lines = {}, readings = {}, phase = "awake", at = now, last = now, left = left, asked = 0, up = 0, longest = 0 }
    say("PIXEL TEST %s", os.date("%Y-%m-%d %H:%M", now))
    if plugged then finish("It was on the charger. Unplug it and start again."); return false end
    if not ma then finish("This Kindle doesn't tell its battery current."); return false end
    for line in output(FACTS):gmatch("[^\n]+") do say("%s", line) end
    say("battery %.0f mAh left", left or 0)
    save()
    UIManager:scheduleIn(Measure.STEP, Measure.sample)
    return true
end

--- A timed check ended. True while there are more to come.
function Measure.checked(how, seconds)
    if not (run and run.phase == "checks") then return false end
    run.checks = run.checks + 1
    local _, left = Measure.battery()
    say("check %d: %s, %d s, %.0f mAh left", run.checks, how, seconds, left or 0)
    save()
    if run.checks < Measure.CHECKS then return true end
    if left and run.left then
        say("CHECKS: %.0f mAh in %d min", run.left - left, math.floor((os.time() - run.at) / 60 + .5))
    end
    finish("DONE")
    return false
end

--- Unlocked or plugged in: what there is so far stays.
function Measure.stop(why)
    if run then finish("STOPPED: " .. why) end
end

return Measure
