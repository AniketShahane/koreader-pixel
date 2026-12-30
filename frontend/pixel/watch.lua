--[[--
What went wrong, or worse than it should, without an error to show for it: an article that never
arrived, a page that took five seconds, a dashboard with old messages. Pixel's parts count such
things here, and the daily report (pixel/logs.lua) sends the counts.

* Numbers only. What can be counted is the list in NAMES; anything else is dropped, so a title or
  a message can't slip in. A warning or a message box is counted by its place in the code, never
  by its text. A Drive file is known by a short code made from its Drive ID, which means nothing
  without the folder itself.
* No timers and no Wi-Fi. It's written to disk when you lock the Kindle, at most every half hour
  in between, and when KOReader closes.
* It must never be the thing that breaks: every hook runs in a pcall.
]]

local ffi = require("ffi")
local C = ffi.C
local DataStorage = require("datastorage")
local LuaSettings = require("luasettings")
local time = require("ui/time")
require("ffi/posix_h")

local Watch = {
    DAYS = 8,            -- how long counts are kept
    SAVE_EVERY = 1800,   -- seconds between two writes, except when locking or closing
    PLACES = 80,         -- different places in the code per day
    MISSING = 60,        -- books that didn't arrive, in a report
    LOOK = 30,           -- seconds the report may spend looking through the library
}

-- What can be counted, in the order of the report. For times: `slow` is the limit in seconds.
local NAMES = {
    -- Starting and closing
    { "starts", "KOReader started" },
    { "ended_badly", "and had stopped without closing: a crash, or killed" },
    { "ended_restart", "and the Kindle itself had restarted meanwhile" },
    -- Using it
    { "tap", "tap or key until the screen was ready", slow = 2 },
    { "stuck", "background work that held the screen up", slow = 1 },
    { "open_book", "opening a book", slow = 8 },
    { "footer_failed", "reading footer couldn't be made" },
    { "dictionary", "dictionary lookups" },
    { "dictionary_nothing", "of those without a result" },
    { "explain", "Claude explanations asked for" },
    { "explain_saved", "of those answered from the Kindle's own store" },
    { "explain_failed", "of those failed" },
    { "explain_time", "waiting for Claude", slow = 15 },
    -- Locking and waking
    { "locks", "locked" },
    { "sleep_screens", "sleep screens drawn" },
    { "sleep_no_cover", "of those without a cover" },
    { "sleep_time", "drawing the sleep screen", slow = 4 },
    { "wakes", "woken" },
    { "dash", "dashboards shown" },
    { "dash_failed", "dashboards that failed to draw" },
    { "dash_time", "drawing the dashboard after waking", slow = 3 },
    { "wifi_back", "Wi-Fi back after waking", slow = 30 },
    { "fresh", "new data on the dashboard after waking", slow = 30 },
    { "stale", "woken for 20 s or more, and no new data came" },
    { "stale_no_wifi", "of those because Wi-Fi wasn't there" },
    { "feed_age", "age of the messages at the moment of waking", slow = 2700 },
    -- What is on the dashboard
    { "no_weather", "woken without a forecast to show" },
    { "phone_quiet", "woken while the phone had been silent for over a day" },
    { "feed_sealed", "messages this Kindle couldn't open" },
    { "feed_broken", "messages or events left out: not complete" },
    { "feed_no_logo", "messages with a logo that can't be drawn" },
    { "article_saved", "articles saved from the dashboard" },
    { "article_failed", "articles that couldn't be saved" },
    -- Drive
    { "syncs", "book syncs finished" },
    { "syncs_failed", "book syncs that failed" },
    { "sync_time", "a book sync", slow = 120 },
    { "books_added", "books that arrived" },
    { "book_copies", "arrived twice, second copy dropped" },
    -- Power
    { "awake_min", "minutes awake, off the charger" },
    { "awake_mah", "mAh used in those" },
    { "locked_min", "minutes locked, off the charger" },
    { "locked_mah", "mAh used in those" },
}
local KNOWN = {}
for _, n in ipairs(NAMES) do KNOWN[n[1]] = n end

-- The screens a slow moment may be blamed on; all others are "another screen".
local SCREENS = { ReaderUI = true, filemanager = true, PixelDashboard = true, PixelReads = true }

---------------------------------------------------------------------------
-- Keeping
---------------------------------------------------------------------------

local store
local dirty, saved_at = false, 0
local pid -- of KOReader itself: a background process has a copy of all this, and may not save it

function Watch.file() return DataStorage:getSettingsDir() .. "/pixel_watch.lua" end

local function data()
    if not store then
        store = LuaSettings:open(Watch.file())
        saved_at = os.time()
        pid = tonumber(C.getpid())
        for _, k in ipairs{ "days", "books" } do
            if type(store.data[k]) ~= "table" then store.data[k] = {} end
        end
    end
    return store.data
end

local function main() data() return tonumber(C.getpid()) == pid end

function Watch.save()
    if not dirty or not main() then return end
    dirty, saved_at = false, os.time()
    store:flush()
end

local function changed()
    dirty = true
    local now = os.time()
    if now - saved_at >= Watch.SAVE_EVERY or now < saved_at then Watch.save() end
end

local function today()
    local days, d = data().days, os.date("%Y-%m-%d")
    if not days[d] then
        days[d] = { n = {}, t = {}, p = {}, slow = {} }
        local list = {}
        for k in pairs(days) do table.insert(list, k) end
        table.sort(list)
        while #list > Watch.DAYS do days[table.remove(list, 1)] = nil end
    end
    return days[d]
end

local function guard(f)
    return function(...)
        local ok, a = pcall(f, ...)
        if ok then return a end
        Watch.broken = (Watch.broken or 0) + 1
    end
end

--- One more of these today.
Watch.count = guard(function(name, n)
    n = n or 1
    if not KNOWN[name] or n == 0 then return end
    local c = today().n
    c[name] = (c[name] or 0) + n
    changed()
end)

--- This took so many seconds.
Watch.took = guard(function(name, s)
    local known = KNOWN[name]
    if not known or not known.slow or type(s) ~= "number" or s < 0 then return end
    local t = today().t
    local e = t[name] or { n = 0, sum = 0, max = 0, slow = 0 }
    t[name] = e
    e.n, e.sum, e.max = e.n + 1, e.sum + s, math.max(e.max, s)
    if s > known.slow then e.slow = e.slow + 1 end
    changed()
end)

function Watch.now() return time.now() end
function Watch.since(t) return time.to_s(time.now() - t) end

---------------------------------------------------------------------------
-- Places in the code: warnings and message boxes
---------------------------------------------------------------------------

-- Files that only pass a warning on, or a message box
local PASS_WARNING = { "pixel/watch%.lua$", "/logger%.lua$", "/dbg%.lua$" }
local PASS_BOX = { "pixel/watch%.lua$", "ui/widget/", "ui/trapper%.lua$", "ui/uimanager%.lua$", "pixel/transition%.lua$" }

local function inCode(source)
    for _, dir in ipairs{ "frontend/", "plugins/", "ffi/", "common/", "reader%.lua$" } do
        local at = source:find(dir)
        if at then
            local file = source:sub(at)
            return file:match("^[%w_/%-%.]+%.lua$") and #file < 100 and file or nil
        end
    end
end

--- Which line of KOReader's code called this? "frontend/x.lua:12", or "elsewhere".
function Watch.caller(pass)
    for level = 2, 16 do
        local info = debug.getinfo(level, "Sl")
        if not info then break end
        if info.what ~= "C" and info.currentline > 0 then
            local file = inCode(info.source:sub(2))
            local passing = false
            for _, p in ipairs(pass or PASS_WARNING) do passing = passing or file ~= nil and file:find(p) ~= nil end
            if file and not passing then return file .. ":" .. info.currentline end
        end
    end
    return "elsewhere"
end

local placing -- (opening or saving our own file may warn too)
local function place(kind, pass)
    if placing then return end
    placing = true
    local p, key = today().p, kind .. " " .. Watch.caller(pass)
    if not p[key] then
        local n = 0
        for _ in pairs(p) do n = n + 1 end
        if n >= Watch.PLACES then key = kind .. " more places" end
    end
    p[key] = (p[key] or 0) + 1
    changed()
end
function Watch.place(kind, pass)
    guard(place)(kind, pass)
    placing = false
end

---------------------------------------------------------------------------
-- Books: what came from Drive, and what didn't
---------------------------------------------------------------------------

--- The short code of a Drive file: the first 8 characters of its ID's MD5.
function Watch.code(id) return require("ffi/sha2").md5(tostring(id)):sub(1, 8) end

--- What a sync found. res: see Drive.sync; nil: it failed.
Watch.synced = guard(function(res, seconds)
    if not res then return Watch.count("syncs_failed") end
    Watch.count("syncs")
    if seconds then Watch.took("sync_time", seconds) end
    Watch.count("books_added", #(res.added or {}))
    Watch.count("book_copies", res.copies or 0)
    local d, now = data(), os.time()
    local before, missing = d.drive and d.drive.missing or {}, {}
    for id, why in pairs(res.missing or {}) do
        local code = Watch.code(id)
        missing[code] = { why = why, since = before[code] and before[code].since or now }
    end
    d.drive = { at = now, listed = res.listed, here = res.skipped + #(res.added or {}), deleted = res.deleted,
        folders = res.folders, nameless = res.nameless, missing = missing }
    changed()
end)

--- How an article turned out that was just saved. notes = { words =, no_pictures = }
Watch.article = guard(function(path, notes)
    if type(notes) ~= "table" then return end
    data().books[path] = { words = tonumber(notes.words), no_pictures = tonumber(notes.no_pictures) }
    changed()
end)

Watch.SHORT = 120 -- words; an article with fewer is probably a paywall or an error page

local BAD_PAGE = { "^404", "not found", "access denied", "^403", "forbidden", "just a moment", "attention required",
    "are you a robot", "are you human", "captcha", "^sign in", "^log in", "^login", "^subscribe", "page unavailable",
    "enable javascript", "before you continue", "^error" }
--- What is wrong with a title as the library shows it? A fixed word, or nil.
-- web: it's a saved page. (A book may well be called "By the Sea" or "Error".)
function Watch.badTitle(title, web)
    title = require("util").trim(title or "")
    local lower = title:lower()
    if title == "" then return "no title" end
    if web and lower:find("^by ") then return "title is only the author" end
    if lower:find("https?:") or lower:find("^https?$") or lower:find("^www%.") then return "title is an address" end
    if title:find("&#?%w+;") or title:find("%%%x%x") then return "title has codes in it" end
    if title:find("\239\191\189") or title:find("\195\162\226\130\172") or title:find("\195\131[\194-\197]") then return "title has broken letters" end
    if lower:find("^untitled") or lower == "unknown" or lower:find("^document%d*$") then return "title is a placeholder" end
    for _, p in ipairs(web and BAD_PAGE or {}) do if lower:find(p) then return "looks like an error page" end end
    if lower:find("%.%l%l%l%l?$") and not title:find(" ") then return "title is a file name" end
    if not title:find(" ") and (select(2, title:gsub("[_%-]", "")) >= 3 or #title >= 24 and title:find("%d")) then return "title is a file name" end
end

--- Look at every book in the library the way it is shown there. Slow (it reads the cover list and
-- some books), so only the report does it, in its background process.
-- Returns { total=, kinds = { [what is wrong] = { codes } } }
function Watch.library()
    local Drive, Ledger = require("pixel/drive"), require("pixel/driveledger")
    local Library, DefaultCover = require("pixel/library"), require("pixel/defaultcover")
    local lfs = require("libs/libkoreader-lfs")
    local ids = {}
    for id, b in pairs(Ledger.snapshot().books) do
        if b.state == "here" and b.path then ids[b.path] = Watch.code(id) end
    end
    local info, have_list = {}, false
    local db = DataStorage:getSettingsDir() .. "/bookinfo_cache.sqlite3"
    if lfs.attributes(db, "mode") == "file" then
        local conn = require("lua-ljsqlite3/init").open(db, "ro")
        -- (KOReader may be writing to it: wait for that rather than fail)
        conn:set_busy_timeout(5000)
        local ok, rows, n = pcall(conn.exec, conn,
            "SELECT directory, filename, in_progress, unsupported, title, has_cover, ignore_meta FROM bookinfo;")
        conn:close()
        if ok then
            have_list = true
            for i = 1, n or 0 do
                info[Ledger.canon(rows[1][i] .. "/" .. rows[2][i])] = { tries = tonumber(rows[3][i]) or 0,
                    unsupported = rows[4][i], title = rows[5][i], has_cover = tonumber(rows[6][i]) == 1,
                    ignore_meta = rows[7][i] ~= nil and tonumber(rows[7][i]) ~= 0 }
            end
        end
    end
    local out = { total = 0, kinds = {}, unread = not have_list, skipped = 0 }
    local began = os.time()
    local function add(kind, path)
        out.kinds[kind] = out.kinds[kind] or {}
        table.insert(out.kinds[kind], ids[path] or "other")
    end
    for _, paths in pairs(Ledger.index(Drive.targetDir()).by_name) do
        for _, path in ipairs(paths) do
            local ext = (path:match("%.(%w+)$") or ""):lower()
            if Drive.isBook(path) and ext ~= "sh" and not path:match("/[jJ][aA][iI][lL][bB][rR][oO][kK][eE][nN]%.") then
                out.total = out.total + 1
                if os.time() - began > Watch.LOOK then
                    out.skipped = out.skipped + 1
                    goto continue
                end
                local b, size = info[path], lfs.attributes(path, "size") or 0
                if size == 0 then add("empty file", path)
                elseif not b then if have_list then add("not looked at yet", path) end
                elseif b.unsupported then add("can't be opened", path)
                elseif b.tries > 0 then add("not looked at yet", path) end
                local title, web = Library.tileTitle(path, b), DefaultCover.knownLink(path)
                local bad = Watch.badTitle(Library.shortTitle(title), web) or Watch.badTitle(title, web)
                if bad then add(bad, path) end
                local article = data().books[path]
                if article then
                    if article.words and article.words < Watch.SHORT then add("article with almost no text", path) end
                    if (article.no_pictures or 0) > 0 then add("article with missing pictures", path) end
                elseif ext == "epub" and size < 6000 and web then
                    add("article with almost no text", path)
                end
            end
            ::continue::
        end
    end
    return out
end

---------------------------------------------------------------------------
-- Power: what it uses awake and locked
---------------------------------------------------------------------------

local phase -- { name =, at =, left = }

local function endPhase(next_name)
    local now = os.time()
    local _, left = require("pixel/measure").battery()
    local plugged = require("pixel/glance").plugged()
    local p = phase
    -- (used on the charger, or a level that went up: says nothing)
    if p and p.left and left and left <= p.left and not plugged and not p.plugged and now >= p.at then
        Watch.count(p.name .. "_min", math.floor((now - p.at) / 60 + 0.5))
        Watch.count(p.name .. "_mah", math.floor(p.left - left + 0.5))
    end
    phase = { name = next_name, at = now, left = left, plugged = plugged }
end

Watch.onLock = guard(function()
    if phase and phase.name == "locked" then return end
    Watch.count("locks")
    endPhase("locked")
    Watch.save()
end)

Watch.onUnlock = guard(function()
    if phase and phase.name == "awake" then return end
    if phase then Watch.count("wakes") end
    endPhase("awake")
end)

--- The cable went in or out.
Watch.onCable = guard(function() if phase then endPhase(phase.name) end end)

---------------------------------------------------------------------------
-- The report
---------------------------------------------------------------------------

local function duration(s)
    if s >= 5400 then return string.format("%.1f h", s / 3600) end
    if s >= 120 then return string.format("%.0f min", s / 60) end
    return string.format("%.1f s", s)
end

--- Newest day first.
function Watch.report()
    local list, out = {}, {}
    for d in pairs(data().days) do if type(d) == "string" and d:match("^%d+%-%d+%-%d+$") then table.insert(list, d) end end
    table.sort(list, function(a, b) return a > b end)
    for _, d in ipairs(list) do
        local day = data().days[d]
        table.insert(out, d)
        for _, n in ipairs(NAMES) do
            local count, t = day.n[n[1]], day.t[n[1]]
            if t and t.n > 0 then
                table.insert(out, string.format("  %s: %dx, usually %s, worst %s, %d over %s", n[2], t.n,
                    duration(t.sum / t.n), duration(t.max), t.slow, duration(n.slow)))
            elseif count then table.insert(out, string.format("  %s: %d", n[2], count)) end
        end
        for _, group in ipairs{ day.slow, day.p } do
            local places = {}
            for k, v in pairs(group) do table.insert(places, { k, v }) end
            table.sort(places, function(a, b) if a[2] ~= b[2] then return a[2] > b[2] end return a[1] < b[1] end)
            for _, p in ipairs(places) do table.insert(out, string.format("  %s: %d", p[1], p[2])) end
        end
    end
    if Watch.broken then table.insert(out, "counting itself failed " .. Watch.broken .. " times") end
    return table.concat(out, "\n")
end

--- Which files in Drive didn't get here. reason(text) makes an error fit to be sent.
function Watch.reportDrive(now, reason)
    local d = data().drive
    if not d then return "no sync finished yet" end
    local out = { string.format("last sync %s ago: %d files in the folder, %d here, %d deleted by hand, %d folders in it (not synced), %d without a name",
        duration(math.max(0, now - d.at)), d.listed or 0, d.here or 0, d.deleted or 0, d.folders or 0, d.nameless or 0) }
    local list = {}
    for code, m in pairs(d.missing or {}) do table.insert(list, { code, m }) end
    table.sort(list, function(a, b) if a[2].since ~= b[2].since then return a[2].since > b[2].since end return a[1] < b[1] end)
    table.insert(out, "not here: " .. #list)
    for i = 1, math.min(#list, Watch.MISSING) do
        table.insert(out, string.format("  %s for %s: %s", list[i][1], duration(math.max(0, now - list[i][2].since)), reason(list[i][2].why)))
    end
    local here = {}
    for id, b in pairs(require("pixel/driveledger").snapshot().books) do
        if b.state == "here" then table.insert(here, Watch.code(id)) end
    end
    table.sort(here)
    table.insert(out, "here: " .. table.concat(here, " "))
    return table.concat(out, "\n")
end

function Watch.reportLibrary()
    local l = Watch.library()
    local out = { l.total .. " books" .. (l.unread and ", but the list of covers couldn't be read" or "")
        .. (l.skipped > 0 and (", " .. l.skipped .. " of them not looked at: it took too long") or "") }
    local kinds = {}
    for k in pairs(l.kinds) do table.insert(kinds, k) end
    table.sort(kinds)
    for _, k in ipairs(kinds) do
        local codes = l.kinds[k]
        table.sort(codes)
        table.insert(out, string.format("%s: %d (%s%s)", k, #codes, table.concat(codes, " ", 1, math.min(#codes, 30)), #codes > 30 and " ..." or ""))
    end
    return table.concat(out, "\n")
end

---------------------------------------------------------------------------
-- Hooks into KOReader
---------------------------------------------------------------------------

local function bootId()
    local f = io.open("/proc/sys/kernel/random/boot_id", "r")
    local id = f and f:read("*l")
    if f then f:close() end
    return id
end

Watch.started = guard(function()
    local d, boot = data(), bootId()
    Watch.count("starts")
    if d.running then Watch.count(d.boot == boot and "ended_badly" or "ended_restart") end
    d.running, d.boot = true, boot
    dirty = true
    Watch.save()
end)

Watch.closed = guard(function()
    if phase then endPhase(phase.name) end
    data().running = nil
    dirty = true
    Watch.save()
end)

local function hookWarnings()
    local logger = require("logger")
    for level, kind in pairs{ warn = "warning at", err = "error at" } do
        local orig = logger[level]
        logger[level] = function(...)
            Watch.place(kind)
            return orig(...)
        end
    end
end

local function hookMessages()
    for _, name in ipairs{ "ui/widget/infomessage", "ui/widget/notification" } do
        local Class = require(name)
        local orig = Class.init
        Class.init = function(...)
            Watch.place("message box from", PASS_BOX)
            return orig(...)
        end
    end
end

-- How long is the screen busy after a tap, and with background work?
local function hookScreen()
    local UIManager, Device = require("ui/uimanager"), require("device")
    local pressed, inside
    local slow = guard(function(kind)
        local top = UIManager:getTopmostVisibleWidget()
        local name = top and SCREENS[top.name] and top.name or "another screen"
        local s = today().slow
        s[kind .. " in " .. name] = (s[kind .. " in " .. name] or 0) + 1
    end)
    local orig_event = UIManager.handleInputEvent
    function UIManager:handleInputEvent(ev)
        if type(ev) == "table" and not inside then
            pressed, inside = time.now(), true
            -- (an error in here ends KOReader: nothing to put back)
            orig_event(self, ev)
            inside = false
        else
            return orig_event(self, ev)
        end
    end
    local orig_repaint = UIManager._repaint
    function UIManager:_repaint()
        orig_repaint(self)
        if pressed and not inside then
            local s = Watch.since(pressed)
            pressed = nil
            if not Device.screen_saver_mode then
                Watch.took("tap", s)
                if s > KNOWN.tap.slow then slow("slow tap") end
            end
        end
    end
    local orig_tasks = UIManager._checkTasks
    function UIManager:_checkTasks()
        local locked, from = Device.screen_saver_mode, time.now()
        local a, b = orig_tasks(self)
        local s = Watch.since(from)
        if s > KNOWN.stuck.slow and not locked and not Device.screen_saver_mode then
            Watch.took("stuck", s)
            slow("held up")
        end
        return a, b
    end
end

--- Called once when KOReader starts, after the theme.
function Watch.install()
    if Watch.installed then return end
    Watch.installed = true
    for _, hook in ipairs{ hookWarnings, hookMessages, hookScreen } do
        local ok = pcall(hook)
        if not ok then Watch.broken = (Watch.broken or 0) + 1 end
    end
    Watch.started()
    Watch.onUnlock()
    local Device = require("device")
    local orig = Device.exit
    Device.exit = function(...)
        Watch.closed()
        return orig(...)
    end
end

--- For tests: forget what's in memory.
function Watch.reset() store, dirty, phase, Watch.broken = nil, false, nil, nil end

return Watch
