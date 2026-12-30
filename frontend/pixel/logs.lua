--[[--
A report for Claude, so nobody has to photograph this screen: what the Kindle's own logs say,
once a day, sent to the relay in your own Google account, which keeps it in your Drive (folder
"Kindle logs"). Claude reads it there.

* It goes out a little after you press power, when Wi-Fi is up anyway. It never turns Wi-Fi on,
  never wakes the Kindle, and stops when you lock it.
* Once a day, and sooner when a measurement has finished since.
* It sends only what is on a list (see "What may go out"): numbers, places in our code, and
  reasons we know. What went wrong without an error is counted by pixel/watch.lua. Never messages, events, book names, page or network addresses, or keys.
]]

local Brief = require("pixel/brief")
local DataStorage = require("datastorage")
local Device = require("device")
local Measure = require("pixel/measure")
local UIManager = require("ui/uimanager")
local logger = require("logger")
local util = require("util")
local Watch = require("pixel/watch")

local Logs = {
    EVERY = 20 * 3600,         -- seconds between reports
    GAP = 600,                 -- and between two because of a measurement
    TRY = { 15, 60, 240 },     -- seconds after waking; the dashboard goes first
    WAIT = { 3600, 6 * 3600, 24 * 3600 }, -- after 1, 2, 3 or more failures in a row
    PROBLEMS = 60,             -- kinds of problems in a report
    MAX = 90000,               -- characters; the relay takes 100000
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
-- What may go out
--
-- crash.log can hold anything: book names, addresses, a line of a message. Picking the private
-- parts out would miss one some day, so it's the other way round: nothing from it is sent
-- unless it is on a list here. All other text becomes "<not shown>".
---------------------------------------------------------------------------

-- What our own warnings start with. What comes after it is looked at by safeTail.
local OURS = {
    "Pixel flash: screen has no", "Pixel flash failed:", "Pixel transition failed:", "Pixel transition hook failed:",
    "Pixel/Claude: 400 with fallbacks, retrying without:",
    "Pixel/Claude: request subprocess gave no answer, retrying in-process", "Pixel: explain failed:",
    "Pixel/Drive: saving link failed", "Pixel/Drive: can't follow the link", "Pixel/Drive: download failed", "Pixel/Drive: can't update the ledger",
    "Pixel/Drive: automatic sync failed", "Pixel sleep screen halftone:", "Pixel sleep screen:",
    "Pixel/Brief: article not saved:", "Pixel/Brief: the feed's answer isn't one of ours; check its key",
    "Pixel/Brief: feed_error", "Pixel/Brief: weather_error", "Pixel/Brief: pair_error", "Pixel/Brief: places_error",
    "Pixel: default cover failed", "Pixel dashboard cover:", "Pixel dashboard:", "Pixel/cover: drawing failed for",
    "Pixel/Logs: not sent:",
}
-- Reasons that say nothing about you
local REASONS = {
    "timeout", "timed out", "connection refused", "no connection", "no answer", "network unreachable",
    "network is unreachable", "host or service not provided", "temporary failure in name resolution", "too many redirects",
    "unexpected address", "no trusted certificates", "certificate verify failed", "wantread", "closed", "cut short",
    "bad result", "cancelled", "no space left", "folder not found or not shared", "folder not shared", "too long",
    "not a link", "can't open this kind", "too big", "sent a web page instead of the file", "isn't a web page or a book",
    "couldn't open the link", "couldn't build the epub", "can't load the epub builder", "can't write", "share link leads nowhere",
    "redirect without location", "no folder set", "the book folder isn't there", "bad reply from drive",
    -- Claude
    "key was not accepted", "isn't allowed to use that model", "model isn't available", "too many requests",
    "claude is busy", "declined to explain", "sent an empty answer", "answer couldn't be read", "claude had a problem",
}
local ANSWERS = { failed = true, key = true, needs = true, size = true, soon = true, drive = true, shared = true, old = true }
-- Lua's own messages. The names in them are names in our code.
local LUA = {
    "^attempt to [%l ]+ '[%w_]+' %([%l ]+%)", "^attempt to [%l ]+", "^bad argument #%d+ to '[%w_%?]+' %([%l ,]+%)",
    "^stack overflow", "^not enough memory", "^module '[%w_/%.%-]+' not found",
}

-- "frontend/x.lua:12" when the text has a place in KOReader's code.
local function place(text)
    for _i, dir in ipairs{ "frontend/", "plugins/", "ffi/", "reader%.lua" } do
        local found = text:match("(" .. dir .. "[%w_/%-%.]*:%d+)")
        if found and (found:find("%.lua:%d+$")) and not found:find("%.sdr/") then return found end
    end
end

local function luaError(text)
    local at = place(text)
    if not at then return nil end
    local e = select(2, text:find(at, 1, true))
    local message = text:sub(e + 1):gsub("^:%s*", "")
    for _i, pattern in ipairs(LUA) do
        local known = message:match(pattern)
        if known then return at .. ": " .. known end
    end
    return at .. ": <not shown>"
end

local function safeTail(text)
    text = util.trim(text)
    if text == "" then return "" end
    local found = luaError(text)
    if found then return found end
    if ANSWERS[text] then return text end
    local lower = text:lower()
    for _i, reason in ipairs(REASONS) do
        if lower:find(reason, 1, true) then return reason end
    end
    return text:match("^%d%d%d$") or lower:match("^d%a+ e?r?r?o?r? ?(%d%d%d)$") or "<not shown>"
end

--- One line of crash.log, as it may go out. nil when there's nothing to say about it.
function Logs.safeLine(text)
    if text:match("^%S*luajit: ") then return "CRASH " .. (luaError(text) or "<not shown>") end
    local level, rest = text:match("^(%u+)%s+(.*)")
    if level ~= "WARN" and level ~= "ERROR" then return nil end
    for _i, start in ipairs(OURS) do
        if rest:sub(1, #start) == start then
            -- (after " | " comes a name)
            local tail = rest:sub(#start + 1):gsub("^:", ""):gsub("%s| .*", "")
            return util.trim(level .. " " .. start .. " " .. safeTail(tail))
        end
    end
    return level .. " " .. (luaError(rest) or "from KOReader itself <not shown>")
end

--- Our own files hold no names. This is the net under that: anything shaped like an address or a key goes.
function Logs.mask(text)
    local out = {}
    for line in (text .. "\n"):gmatch("([^\n]*)\n") do
        line = line:sub(1, 200):gsub("[^ -~]", " ")
        line = line:gsub("%a+://%S*", "<address>"):gsub("/mnt/.*", "<path>"):gsub("%S+@%S+", "<email>")
        line = line:gsub("%x%x[:%-]%x%x[:%-]%x%x[:%-]%x%x[:%-]%x%x[:%-]%x%x", "<mac>")
        line = line:gsub("%d+%.%d+%.%d+%.%d+", "<ip>")
        line = line:gsub("[sS][sS][iI][dD].*", "<network>")
        line = line:gsub("[%w_%-]+", function(w)
            if #w >= 24 and w:find("%d") and w:find("%a") then return "<key>" end
        end)
        table.insert(out, line)
    end
    while out[#out] == "" do table.remove(out) end
    return table.concat(out, "\n")
end

---------------------------------------------------------------------------
-- The report
---------------------------------------------------------------------------

--- Every kind of warning, error and crash in a log, with how often and when last, newest first.
function Logs.problems(text)
    local seen, list, when = {}, {}, nil
    for line in text:gmatch("[^\n]+") do
        local stamp, what = line:match("^(%d+/%d+/%d+%-%d+:%d+:%d+) (.*)")
        when = stamp or when
        local shown = Logs.safeLine(what or line)
        if shown then
            local kind = shown:gsub("%d+", "#")
            local p = seen[kind]
            if not p then
                p = { count = 0 }
                seen[kind] = p
                table.insert(list, p)
            end
            p.count, p.when, p.line = p.count + 1, when, shown
            for i, q in ipairs(list) do if q == p then table.remove(list, i); break end end
            table.insert(list, p) -- the newest is last
        end
    end
    local out = {}
    for i = #list, math.max(1, #list - Logs.PROBLEMS + 1), -1 do
        local p = list[i]
        table.insert(out, string.format("%dx, last %s: %s", p.count, p.when or "?", p.line))
    end
    if #list > #out then table.insert(out, "and " .. #list - #out .. " older kinds") end
    return table.concat(out, "\n")
end

--- The way to the last few crashes: only places in the code.
function Logs.crashes(text)
    local list, cur, when = {}, nil, nil
    for line in text:gmatch("[^\n]+") do
        when = line:match("^(%d+/%d+/%d+%-%d+:%d+:%d+) ") or when
        if line:match("^%S*luajit: ") then
            cur = { "after " .. (when or "?") .. ": " .. Logs.safeLine(line) }
            table.insert(list, cur)
        elseif cur and line:match("^%s") then
            local at = place(line)
            if at and #cur < 14 then
                table.insert(cur, "  " .. at .. (line:match(" in function '[%w_:%.]+'$") or ""))
            end
        elseif cur and not line:match("^stack traceback") then cur = nil end
    end
    local out = {}
    for i = math.max(1, #list - 4), #list do table.insert(out, table.concat(list[i], "\n")) end
    return table.concat(out, "\n")
end

-- Numbers and switches only: a setting that is a text could hold a key.
local function settings()
    local out = {}
    for k, v in pairs(G_reader_settings.data or {}) do
        if type(k) == "string" and k:match("^pixel_[%l_]+$") and (type(v) == "number" or type(v) == "boolean") then
            table.insert(out, k .. "=" .. tostring(v))
        end
    end
    table.sort(out)
    return table.concat(out, ", ")
end

local function facts(now, level)
    local ma, left = Measure.battery()
    local feed = Brief.cache():readSetting("feed") or {}
    local function ago(t) return t and string.format("%.1f h ago", (now - t) / 3600) or "never" end
    return table.concat({
        "time: " .. os.date("%Y-%m-%d %H:%M:%S %z", now),
        "build: " .. util.trim(read("pixel-build")) .. ", KOReader " .. util.trim(read("git-rev")),
        "model: " .. tostring(Device.model) .. ", firmware: " .. output("head -n 1 /etc/prettyversion.txt"),
        "uptime: " .. output("cut -d. -f1 /proc/uptime") .. " s",
        string.format("battery: %s%%, %s mAh, %s mA now", tostring(level or "?"),
            left and string.format("%.0f", left) or "?", ma and string.format("%.0f", ma) or "?"),
        "storage: " .. output("df -h /mnt/us | tail -n 1 | awk '{print $3\" used, \"$4\" free\"}'"),
        "memory: " .. output("grep MemAvailable /proc/meminfo"):gsub("%s+", " "),
        "feed: " .. ago(feed.at) .. ", phone: " .. ago(feed.phone_at) .. string.format(", %d messages it can't open", feed.locked or 0),
        "settings: " .. settings(),
    }, "\n")
end

--- The whole report. Every part is made of things that may go out.
-- `level` is the battery in percent: the background process that calls this can't ask for it.
function Logs.report(now, level)
    local crash = read(DataStorage:getDataDir() .. "/crash.log", 500000)
    local parts = {}
    local function add(title, text) table.insert(parts, "## " .. title .. "\n" .. (text ~= "" and text or "nothing")) end
    -- (one part that fails may not cost the others)
    local function try(title, f, ...)
        local ok, text = pcall(f, ...)
        add(title, ok and text or luaError(tostring(text)) or "failed")
    end
    add("Kindle", facts(now, level))
    try("Drive folder", Watch.reportDrive, now, safeTail)
    try("Library", Watch.reportLibrary)
    try("Day by day", Watch.report)
    add("Problems", Logs.problems(crash))
    add("Last crashes", Logs.crashes(crash))
    add("Newest measurement", Logs.mask(read(Measure.file(), 20000)))
    add("Measurement before that", Logs.mask(read(Measure.before(), 20000)))
    add("Kernel during a nap", Logs.mask(read(require("pixel/glance").kernelFile(), 20000)))
    add("Checks while locked", Logs.mask(read(require("pixel/glance").logFile(), 40000)))
    return table.concat(parts, "\n\n"):sub(1, Logs.MAX)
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
    local now, measured, level = os.time(), measuredAt(), require("pixel/glance").battery()
    Logs.pid = Brief.run(function()
        local key = url:match("[?&]key=(%w+)")
        local ok, code, body = pcall(require("pixel/secure").post, (url:gsub("%?.*", "")),
            require("rapidjson").encode({ key = key, v = 2, log = Logs.report(now, level) }))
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
        elseif res.error ~= "soon" then -- (that one means the last report is minutes old)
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
