--[[--
A report for Claude, so nobody has to photograph this screen: what the Kindle's own logs say,
once a day, sent to the relay in your own Google account, which keeps it in your Drive (folder
"Kindle logs"). Claude reads it there.

* It goes out a little after you press power, when Wi-Fi is up anyway. It never turns Wi-Fi on,
  never wakes the Kindle, and stops when you lock it.
* Once a day, and sooner when a measurement has finished since.
* It leaves out what is private (see Logs.scrub): keys, addresses of pages, book names,
  network names. The logs never held messages.
]]

local Brief = require("pixel/brief")
local DataStorage = require("datastorage")
local Device = require("device")
local Measure = require("pixel/measure")
local UIManager = require("ui/uimanager")
local logger = require("logger")
local util = require("util")

local Logs = {
    EVERY = 20 * 3600,         -- seconds between reports
    GAP = 600,                 -- and between two because of a measurement
    TRY = { 15, 60, 240 },     -- seconds after waking; the dashboard goes first
    WAIT = { 3600, 6 * 3600, 24 * 3600 }, -- after 1, 2, 3 or more failures in a row
    CRASH = 24000, PROBLEMS = 60, -- characters of the newest crash.log, and kinds of problems
    MAX = 140000,              -- the relay takes 150000
}

function Logs.enabled() return G_reader_settings:nilOrTrue("pixel_logs") and Brief.feedUrl() ~= nil end

local function read(path, last)
    local f = io.open(path, "rb")
    if not f then return "" end
    if last then
        local size = f:seek("end")
        f:seek("set", math.max(0, size - last))
        if size > last then f:read("*l") end -- (half a line)
    end
    local s = f:read("*a") or ""
    f:close()
    return s
end

local function output(cmd)
    local p = io.popen(cmd .. " 2>/dev/null", "r")
    if not p then return "" end
    local s = util.trim(p:read("*a") or "")
    p:close()
    return s
end

---------------------------------------------------------------------------
-- What stays out
---------------------------------------------------------------------------

local BOOK_EXT = {}
for ext in ("epub pdf mobi azw azw3 kfx prc pdb fb2 djvu cbz cbr txt md rtf doc docx odt html htm sdr zip"):gmatch("%S+") do
    BOOK_EXT[ext] = true
end

-- The same book always gets the same name, so a problem with one can still be followed.
local function alias(name)
    return "<book " .. require("ffi/sha2").md5(name):sub(1, 6) .. ">"
end

-- A path outside KOReader's own folder: only its file type stays.
local function hidePath(root, rest)
    if rest:match("^koreader") or rest:match("^extensions") then return nil end
    local from = 1
    while true do
        local s, e, ext = rest:find("%.(%w+)", from)
        if not s then break end
        if BOOK_EXT[ext:lower()] then
            return root .. alias(rest:sub(1, s - 1)) .. rest:sub(s, e), rest:sub(e + 1)
        end
        from = e + 1
    end
    return root .. "<path>", ""
end

local function hidePaths(line)
    local out, pos = {}, 1
    while true do
        local s, e = line:find("/mnt/[%w%-]*us/", pos)
        if not s then break end
        table.insert(out, line:sub(pos, s - 1))
        local shown, rest = hidePath(line:sub(s, e), line:sub(e + 1))
        if shown then
            table.insert(out, shown)
            line, pos = rest, 1
        else
            table.insert(out, line:sub(s, e))
            pos = e + 1
        end
    end
    table.insert(out, line:sub(pos))
    return table.concat(out)
end

local function hideLine(line)
    -- After " | " comes a name (see pixel/drive.lua). Builds before this one had no such mark.
    line = line:gsub("(Pixel/%w+: [^|]*) | .*", "%1 | <name>")
    for _i, words in ipairs{ "not a link", "saving link failed", "download failed", "already here as" } do
        line = line:gsub("(Pixel/Drive: " .. words .. ") .*", "%1 <name>")
    end
    line = line:gsub("(https?://[%w%.%-]+)[^%s\"')>]*", "%1/…")
    line = hidePaths(line)
    line = line:gsub("%f[%w][%w%.%+_%-]+@[%w%-]+%.[%w%.%-]+", "<email>")
    line = line:gsub("%x%x:%x%x:%x%x:%x%x:%x%x:%x%x", "<mac>")
    line = line:gsub("%f[%d]%d+%.%d+%.%d+%.%d+%f[^%d%.]", "<ip>")
    line = line:gsub("([sS][sS][iI][dD][%w_]*[\"']?%s*[=:]%s*).*", "%1<name>")
    -- Keys and the like: long, with digits and letters mixed
    line = line:gsub("[%w_%-]+", function(w)
        -- (KOReader's own version is long too)
        if #w >= 24 and w:find("%d") and w:find("%a") and not w:find("%-g%x+_%d%d%d%d%-%d%d%-%d%d") then return "<key>" end
    end)
    return line
end

--- A log without keys, addresses of pages, book names, network names.
function Logs.scrub(text)
    local out = {}
    for line in (util.fixUtf8(text, "?") .. "\n"):gmatch("([^\n]*)\n") do
        table.insert(out, hideLine(line:gsub("%c", " "))) -- (%c: colours in crash.log)
    end
    if out[#out] == "" then table.remove(out) end
    return table.concat(out, "\n")
end

---------------------------------------------------------------------------
-- The report
---------------------------------------------------------------------------

--- Every kind of warning, error and crash in a log, with how often and when last, newest first.
function Logs.problems(text)
    local seen, list, n = {}, {}, 0
    for line in text:gmatch("[^\n]+") do
        local when, what = line:match("^(%d+/%d+/%d+%-%d+:%d+:%d+) (.*)")
        n = n + 1
        local plain = what or line
        if plain:match("^WARN") or plain:match("^ERROR") or plain:find("luajit: ", 1, true)
            or plain:find("stack traceback", 1, true) or plain:find("[%w_/]+%.lua:%d+: ") and not plain:match("^%u+ ") and not plain:match("^%s") then
            local kind = plain:gsub("%d+", "#")
            local p = seen[kind]
            if not p then
                p = { count = 0 }
                seen[kind] = p
                table.insert(list, p)
            end
            p.count, p.when, p.line, p.order = p.count + 1, when or p.when, plain, n
        end
    end
    table.sort(list, function(a, b) return a.order > b.order end)
    local out = {}
    for i = 1, math.min(#list, Logs.PROBLEMS) do
        local p = list[i]
        table.insert(out, string.format("%dx, last %s: %s", p.count, p.when or "?", util.fixUtf8(p.line:sub(1, 400), "")))
    end
    if #list > #out then table.insert(out, "and " .. #list - #out .. " older kinds") end
    return table.concat(out, "\n")
end

-- Numbers and switches only: a setting that is a text could hold a key.
local function settings()
    local out = {}
    for k, v in pairs(G_reader_settings.data or {}) do
        if type(k) == "string" and k:match("^pixel_") and (type(v) == "number" or type(v) == "boolean") then
            table.insert(out, k .. "=" .. tostring(v))
        end
    end
    table.sort(out)
    return table.concat(out, ", ")
end

local function facts(now)
    local ma, left = Measure.battery()
    local feed = Brief.cache():readSetting("feed") or {}
    local function ago(t) return t and string.format("%.1f h ago", (now - t) / 3600) or "never" end
    return table.concat({
        "time: " .. os.date("%Y-%m-%d %H:%M:%S %z", now),
        "build: " .. util.trim(read("pixel-build")) .. ", KOReader " .. util.trim(read("git-rev")),
        "model: " .. tostring(Device.model) .. ", firmware: " .. output("head -n 1 /etc/prettyversion.txt"),
        "uptime: " .. output("cut -d. -f1 /proc/uptime") .. " s",
        string.format("battery: %s%%, %s mAh, %s mA now", tostring(require("pixel/glance").battery()),
            left and string.format("%.0f", left) or "?", ma and string.format("%.0f", ma) or "?"),
        "storage: " .. output("df -h /mnt/us | tail -n 1 | awk '{print $3\" used, \"$4\" free\"}'"),
        "memory: " .. output("grep MemAvailable /proc/meminfo"):gsub("%s+", " "),
        "feed: " .. ago(feed.at) .. ", phone: " .. ago(feed.phone_at) .. string.format(", %d messages, %d of them locked, %d events",
            #(feed.needs or {}), feed.locked or 0, #(feed.events or {})),
        "book sync: " .. ago(require("pixel/drive").last_sync),
        "settings: " .. settings(),
    }, "\n")
end

--- The whole report, already scrubbed.
function Logs.report(now)
    local dir = DataStorage:getDataDir()
    local crash = read(dir .. "/crash.log", 500000)
    local parts = {}
    local function add(title, text) table.insert(parts, "## " .. title .. "\n" .. (text ~= "" and Logs.scrub(text) or "nothing")) end
    add("Kindle", facts(now))
    add("Problems in crash.log", Logs.problems(crash))
    add("Newest measurement", read(Measure.file(), 20000))
    add("Measurement before that", read(Measure.before(), 20000))
    add("Checks while locked", read(require("pixel/glance").logFile(), 40000))
    add("End of crash.log", crash:sub(-Logs.CRASH):gsub("^[^\n]*\n", "", 1))
    local text = table.concat(parts, "\n\n")
    return #text <= Logs.MAX and text or util.fixUtf8(text:sub(1, Logs.MAX), "") .. "\n(cut)"
end

---------------------------------------------------------------------------
-- Sending
---------------------------------------------------------------------------

local function measuredAt()
    return require("libs/libkoreader-lfs").attributes(Measure.file(), "modification")
end

--- Is it time?
function Logs.due(now)
    local last, tried = G_reader_settings:readSetting("pixel_logs_at"), G_reader_settings:readSetting("pixel_logs_tried")
    local fails = G_reader_settings:readSetting("pixel_logs_fails") or 0
    -- (a time in the future means the clock changed)
    if fails > 0 and tried and now >= tried and now - tried < Logs.WAIT[math.min(fails, #Logs.WAIT)] then return false end
    if not last or last > now or now - last >= Logs.EVERY then return true end
    return now - last >= Logs.GAP and measuredAt() ~= G_reader_settings:readSetting("pixel_logs_measured")
end

--- Send a report now. done(true or false) is optional.
function Logs.send(done)
    done = done or function() end
    local url = Brief.feedUrl()
    if Logs.pid or not url then return done(false) end
    local now, measured = os.time(), measuredAt()
    Logs.pid = Brief.run(function()
        local key = url:match("[?&]key=(%w+)")
        local ok, code, body = pcall(require("pixel/secure").post, (url:gsub("%?.*", "")),
            require("rapidjson").encode({ key = key, log = Logs.report(now) }))
        -- (a crash could quote the key)
        if not ok then return { error = "failed" } end
        local fine, said = pcall(require("rapidjson").decode, code == 200 and body or "")
        if fine and type(said) == "table" and said.saved == true then return { ok = true } end
        return { error = fine and type(said) == "table" and tostring(said.error) or tostring(code or body) }
    end, 90, function(res)
        Logs.pid = nil
        if Logs.dropped then -- locked in the meantime: that's no failure
            Logs.dropped = nil
            return done(false)
        end
        G_reader_settings:saveSetting("pixel_logs_tried", now)
        if res.ok then
            G_reader_settings:saveSetting("pixel_logs_at", now)
            G_reader_settings:saveSetting("pixel_logs_measured", measured)
            G_reader_settings:delSetting("pixel_logs_fails")
        else
            G_reader_settings:saveSetting("pixel_logs_fails", (G_reader_settings:readSetting("pixel_logs_fails") or 0) + 1)
            logger.warn("Pixel/Logs: not sent:", res.error or "no answer")
        end
        done(res.ok == true)
    end)
end

local function attempt()
    if Logs.enabled() and not Brief.busy and Brief.online() and Logs.due(os.time()) then Logs.send() end
end

--- You pressed power.
function Logs.onUnlock()
    UIManager:unschedule(attempt)
    for _i, s in ipairs(Logs.TRY) do UIManager:scheduleIn(s, attempt) end
end

--- Locked: nothing may run now, it would spoil what is measured then.
function Logs.onLock()
    UIManager:unschedule(attempt)
    if Logs.pid then
        Logs.dropped = true
        require("ffi/util").terminateSubProcess(Logs.pid)
    end
end

return Logs
