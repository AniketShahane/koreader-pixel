--[[--
What the dashboard shows: weather, and (once connected) messages and calendar.

Battery rules:
* A fetch happens after you press power, and only if Wi-Fi comes up by itself. The
  line on the locked screen asks once more when you lock the Kindle, and wakes it on a
  timer only if you chose that (see pixel/glance.lua).
* The forecast is fetched at most once an hour. It covers three days, so the
  dashboard still knows the weather right now when it's offline.
* Fetching runs in a background process, so the screen never waits for it.

Weather comes from Open-Meteo (free, no key; it gets the town's coordinates).

The feed is optional: a private script in your own Google account (pixel/relay/)
that returns this JSON
    { "at": 1700000000, "phone_at": 1700000000, "waiting": 14,
      "needs":  [ { "id": "x", "at": 1700000000, "box": "..." } ],
      "events": [ { "title": "Dentist", "start": 1700000000, "end": 1700003600, "all_day": false } ],
      "read":   { "title": "...", "url": "https://...", "source": "Aeon" },
      "list":   { "v": "version", "items": [["title", "https://...", "source"], ...] } }
A box holds { "who", "app", "text" }, sealed on the phone; only this Kindle can
open it (see pixel/secure.lua). Messages marked done here are sent back with the
next request, as &done=id,id.

koreader/dashboard_feed.txt has the script's address on the first line and the
key to the boxes on the second. Pairing with the phone app writes it.
]]

local DataStorage = require("datastorage")
local LuaSettings = require("luasettings")
local logger = require("logger")
local Reads = require("pixel/reads")
local Secure = require("pixel/secure")
local util = require("util")
local Watch = require("pixel/watch")

local Brief = {
    WEATHER_GAP = 60 * 60,  -- seconds between forecasts
    FEED_GAP = 30,          -- presses closer together than this reuse the feed
    MAX_NEEDS = 10,         -- what the phone sends at most
    KEEP = 24 * 3600,       -- a message is forgotten after a day, here too
    PHONE_QUIET = 26 * 3600, -- the phone reports at least once a day; longer means it stopped
    FIRST = 1, AGAIN = 2,  -- seconds after waking for the first try, and between tries:
    TRY_FOR = 60,          -- Wi-Fi takes a while to come back, and says it's there too early
}

local store
local function cache()
    if not store then store = LuaSettings:open(DataStorage:getSettingsDir() .. "/pixel_brief.lua") end
    return store
end

-- LuaSettings keeps the version before as a backup, which would keep deleted messages too.
local function save()
    cache():flush()
    os.remove(DataStorage:getSettingsDir() .. "/pixel_brief.lua.old")
end
Brief.cache = cache

local function num(v) return type(v) == "number" and v or nil end
local function str(v) return type(v) == "string" and v or "" end
local function list(v) return type(v) == "table" and v or {} end

---------------------------------------------------------------------------
-- Settings
---------------------------------------------------------------------------

function Brief.enabled() return G_reader_settings:nilOrTrue("pixel_dashboard") end

--- { name=, lat=, lon=, country= } or nil
function Brief.getPlace() return G_reader_settings:readSetting("pixel_dash_place") end

function Brief.setPlace(place)
    G_reader_settings:saveSetting("pixel_dash_place", place)
    cache():delSetting("weather")
    save()
end

local FAHRENHEIT = { US = true, BS = true, BZ = true, KY = true, PW = true, LR = true, FM = true, MH = true }
function Brief.fahrenheit()
    local s = G_reader_settings:readSetting("pixel_dash_fahrenheit")
    if s ~= nil then return s end
    local p = Brief.getPlace()
    return p ~= nil and FAHRENHEIT[p.country] or false
end

function Brief.feedFile() return DataStorage:getDataDir() .. "/dashboard_feed.txt" end

--- Where to ask the phone for the feed, for the code on its screen: the code has
-- the end of the phone's address, and the start is the same as ours. nil if it's no code.
function Brief.pairUrl(code, own_ip)
    local c = Secure.readCode(code)
    local net = (own_ip or Brief.ownIp() or ""):match("^(%d+%.%d+)%.%d+%.%d+$")
    if not c or not net then return nil end
    return string.format("http://%s.%s:%d/pair", net, c.host, Secure.PORT), c.secret
end

--- Our address on the Wi-Fi. (Choosing a UDP peer sends nothing.)
function Brief.ownIp()
    local udp = require("socket").udp()
    if not udp then return nil end
    udp:setpeername("8.8.8.8", 53)
    local ip = udp:getsockname()
    udp:close()
    return ip
end

--- The phone's answer, "salt.box" -> saves the feed. Returns true if the code opened it.
function Brief.acceptPair(answer, secret)
    local salt, box = (type(answer) == "string" and answer or ""):match("^(%x+)%.([%w%+/=]+)%s*$")
    if not salt or #salt < 32 or #box > 4096 then return false end
    local key = Secure.stretch(secret, salt)
    local text = key and Secure.open(key, box, "quiet-pair-1|" .. salt)
    local ok, d = pcall(require("rapidjson").decode, text or "")
    return ok and type(d) == "table" and Brief.setFeed(d.url, d.key)
end

--- Save the feed. Only a web app of Google Apps Script is accepted.
function Brief.setFeed(url, key)
    if not (str(url):match("^https://script%.google%.com/macros/s/[%w%-_]+/exec%?key=%w+$")
        and str(key):match("^%x+$") and #key == 64) then return false end
    local f = io.open(Brief.feedFile(), "w")
    if not f then return false end
    f:write(url, "\n", key, "\n")
    f:close()
    Brief.feed_got = nil
    for _, k in ipairs{ "feed", "hidden", "done", "seen" } do cache():delSetting(k) end
    save()
    return true
end

--- Forget the phone: the address, the key, and everything it sent.
function Brief.forgetFeed()
    os.remove(Brief.feedFile())
    for _, k in ipairs{ "feed", "hidden", "done", "seen" } do cache():delSetting(k) end
    save()
end

--- The key to the boxes, 32 bytes, or nil.
function Brief.feedKey()
    local f = io.open(Brief.feedFile(), "r")
    if not f then return nil end
    f:read("*l")
    local hex = util.trim(f:read("*l") or "")
    f:close()
    if #hex ~= 64 or not hex:match("^%x+$") then return nil end
    return (hex:gsub("%x%x", function(b) return string.char(tonumber(b, 16)) end))
end

function Brief.feedUrl()
    local f = io.open(Brief.feedFile(), "r")
    if not f then return nil end
    local l = util.trim(f:read("*l") or "")
    f:close()
    return l:match("^https://%S+$")
end

---------------------------------------------------------------------------
-- Weather
---------------------------------------------------------------------------

function Brief.weatherUrl(place)
    return string.format("https://api.open-meteo.com/v1/forecast?latitude=%.2f&longitude=%.2f"
        .. "&hourly=temperature_2m,weather_code,is_day&daily=sunrise,sunset"
        .. "&forecast_days=3&timeformat=unixtime&timezone=auto", place.lat, place.lon)
end

--- The forecast reply -> { at=, hours={ {t=,c=,code=,day=} }, days={ {rise=,set=} } } or nil
function Brief.parseWeather(json, now)
    local ok, d = pcall(require("rapidjson").decode, json)
    if not ok or type(d) ~= "table" or type(d.hourly) ~= "table" then return nil end
    local h, hours = d.hourly, {}
    local temps, codes, isday = list(h.temperature_2m), list(h.weather_code), list(h.is_day)
    for i, t in ipairs(list(h.time)) do
        if num(t) and num(temps[i]) and num(codes[i]) then
            table.insert(hours, { t = t, c = temps[i], code = codes[i], day = isday[i] == 1 })
        end
    end
    if #hours == 0 then return nil end
    local days, dd = {}, list(d.daily)
    for i, rise in ipairs(list(dd.sunrise)) do
        local set = list(dd.sunset)[i]
        if num(rise) and num(set) and set > rise then table.insert(days, { rise = rise, set = set }) end
    end
    return { at = now, hours = hours, days = days }
end

local KINDS = {
    [0] = "clear", [1] = "clear", [2] = "partly", [3] = "cloudy", [45] = "fog", [48] = "fog",
    [71] = "snow", [73] = "snow", [75] = "snow", [77] = "snow", [85] = "snow", [86] = "snow",
}
function Brief.kind(code)
    if KINDS[code] then return KINDS[code] end
    if code >= 95 then return "storm" end
    if code >= 51 then return "rain" end
    return "cloudy"
end

--- Moon phase 0..1 (0 = new, 0.5 = full), from a known new moon.
local MONTH = 29.530588 * 86400
function Brief.moon(now)
    return ((now - 947182440) % MONTH) / MONTH -- 2000-01-06 18:14 UTC
end

-- When full moon number k happens. The month's length varies by up to half a day
-- either way, so this adds the main corrections (Meeus, Astronomical Algorithms, ch. 49).
local function fullMoon(k)
    k = k + 0.5
    local function s(deg) return math.sin(math.rad(deg % 360)) end
    local sun, moon, lat = 2.5534 + 29.1053567 * k, 201.5643 + 385.81693528 * k, 160.7108 + 390.67050284 * k
    local jd = 2451550.09766 + 29.530588861 * k
        - 0.40614 * s(moon) + 0.17302 * s(sun) + 0.01614 * s(2 * moon) + 0.01043 * s(2 * lat)
        + 0.00734 * s(moon - sun) - 0.00515 * s(moon + sun) + 0.00209 * s(2 * sun)
    return (jd - 2440587.5) * 86400
end

--- Seconds until the next full moon.
function Brief.untilFullMoon(now)
    local k = math.floor((now - 947182440) / MONTH) - 1
    while fullMoon(k) < now do k = k + 1 end
    return fullMoon(k) - now
end

--- The next `n` hours from the saved forecast, starting with the current one.
function Brief.hours(now, n)
    local w = cache():readSetting("weather")
    local out = {}
    for _, h in ipairs(w and w.hours or {}) do
        if h.t > now - 3600 and #out < n then table.insert(out, h) end
    end
    if out[1] and out[1].t > now then return {} end -- nothing for right now
    return out
end

local WET = { rain = true, storm = true, snow = true }

--- Right now: { kind=, night=, c=, day=0..1, change={kind=, t=, stops=bool} } or nil
function Brief.weatherNow(now)
    local hours = Brief.hours(now, 13)
    if #hours == 0 then return nil end
    local cur = hours[1]
    local kind = Brief.kind(cur.code)
    local r = { kind = kind, c = cur.c, night = not cur.day }
    for _, d in ipairs(cache():readSetting("weather").days or {}) do
        if now >= d.rise and now <= d.set then
            r.night = false
            r.day = (now - d.rise) / (d.set - d.rise)
            break
        elseif math.abs(now - (d.rise + d.set) / 2) < 43200 then
            r.night = true
        end
    end
    for i = 2, #hours do
        local k = Brief.kind(hours[i].code)
        if WET[kind] and not WET[k] then
            r.change = { kind = kind, t = hours[i].t, stops = true }
            break
        elseif not WET[kind] and WET[k] then
            r.change = { kind = k, t = hours[i].t }
            break
        end
    end
    return r
end

--- Today's (or, after sunset, tomorrow's) sunrise and sunset.
function Brief.sun(now)
    local w = cache():readSetting("weather")
    for _, d in ipairs(w and w.days or {}) do
        if d.set > now then return d end
    end
end

function Brief.geocodeUrl(name)
    local q = name:gsub("[^%w%-_%.~]", function(c) return string.format("%%%02X", c:byte()) end)
    return "https://geocoding-api.open-meteo.com/v1/search?count=6&language=en&format=json&name=" .. q
end

function Brief.parsePlaces(json)
    local ok, d = pcall(require("rapidjson").decode, json)
    local out = {}
    for _, r in ipairs(ok and type(d) == "table" and list(d.results) or {}) do
        if num(r.latitude) and num(r.longitude) then
            local label = { str(r.name) }
            if str(r.admin1) ~= "" and r.admin1 ~= r.name then table.insert(label, r.admin1) end
            if str(r.country) ~= "" then table.insert(label, r.country) end
            table.insert(out, { name = str(r.name), label = table.concat(label, ", "),
                lat = r.latitude, lon = r.longitude, country = str(r.country_code) })
        end
    end
    return out
end

---------------------------------------------------------------------------
-- Messages and calendar
---------------------------------------------------------------------------

--- The feed reply -> a clean table, or nil if it isn't one of ours.
function Brief.parseFeed(json, now)
    local ok, d = pcall(require("rapidjson").decode, json)
    if not ok or type(d) ~= "table" or type(d.needs) ~= "table" then return nil end
    local feed = { at = num(d.at) or now, phone_at = num(d.phone_at), waiting = math.max(0, num(d.waiting) or 0),
        needs = {}, events = {}, locked = 0 }
    local key, broken = Brief.feedKey(), 0
    for _, m in ipairs(d.needs) do
        if type(m) == "table" and str(m.id):match("^[%w_%-]+$") and num(m.at) then
            local text = Secure.open(key, m.box, string.format("quiet-1|%s|%d", m.id, m.at))
            local ok2, t = pcall(require("rapidjson").decode, text or "")
            if ok2 and type(t) == "table" and str(t.who) ~= "" then
                table.insert(feed.needs, { id = m.id, who = t.who, app = str(t.app), text = str(t.text), icon = str(t.icon), at = m.at })
            else
                feed.locked = feed.locked + 1
            end
        else broken = broken + 1 end
    end
    for _, e in ipairs(list(d.events)) do
        if type(e) == "table" and str(e.title) ~= "" and num(e.start) then
            table.insert(feed.events, { title = e.title, start = e.start, stop = num(e["end"]) or e.start, all_day = e.all_day == true })
        else broken = broken + 1 end
    end
    feed.broken = broken > 0 and broken or nil
    table.sort(feed.events, function(a, b) return a.start < b.start end)
    local a = d.read
    if type(a) == "table" and str(a.title) ~= "" and Reads.goodUrl(a.url) then
        feed.read = { title = a.title, url = a.url, source = str(a.source) }
    end
    return feed, d.list
end

function Brief.hasFeed() return Brief.feedUrl() ~= nil and cache():readSetting("feed") ~= nil end

--- What needs you: { list = up to MAX_NEEDS messages, total = all of them, waiting = n, at = }
function Brief.needs(now)
    local feed = cache():readSetting("feed")
    local hidden = cache():readSetting("hidden") or {}
    local out = {}
    for _, m in ipairs(feed and feed.needs or {}) do
        local until_t = hidden[m.id]
        if now - m.at < Brief.KEEP and (not until_t or until_t <= now) then table.insert(out, m) end
    end
    local total = #out
    while #out > Brief.MAX_NEEDS do table.remove(out) end
    return { list = out, total = total, waiting = feed and feed.waiting or 0,
        at = feed and feed.at or 0, phone_at = feed and feed.phone_at,
        locked = feed and feed.locked or 0 }
end

--- Today's article: from your reading list (then it has a count and a total), else the
-- relay's. { title =, url =, source =, path = its book, if there is one } or nil
function Brief.read(now)
    local feed = cache():readSetting("feed")
    if not feed then return nil end
    local a = Reads.today(now) or feed.read
    if a and not a.state then
        local _, path = Reads.look(a)
        a = { title = a.title, url = a.url, source = a.source, path = path }
    end
    return a
end

--- Events that haven't finished, soonest first.
function Brief.events(now, n)
    local feed, out = cache():readSetting("feed"), {}
    for _, e in ipairs(feed and feed.events or {}) do
        if (e.stop > now or e.start > now) and #out < n then table.insert(out, e) end
    end
    return out
end

--- How many events are left today, and all-day ones.
function Brief.eventsToday(now)
    local d = os.date("*t", now)
    local midnight = os.time{ year = d.year, month = d.month, day = d.day + 1, hour = 0 }
    local n = 0
    for _, e in ipairs(Brief.events(now, 99)) do
        if e.start < midnight then n = n + 1 end
    end
    return n
end

-- A new message from the same person can come under the same id.
local function seenMark(m) return m.id .. "@" .. m.at end

--- Everything there is now has been on the dashboard.
function Brief.markSeen()
    local feed = cache():readSetting("feed")
    if not feed then return end
    local seen = {}
    for _, m in ipairs(feed.needs) do seen[seenMark(m)] = true end
    if util.tableEquals(seen, cache():readSetting("seen") or {}) then return end
    cache():saveSetting("seen", seen)
    save()
end

--- How many messages came in since you last looked at the dashboard.
function Brief.unseen(now)
    if not Brief.enabled() then return 0 end -- nowhere to look at them
    local feed, hidden = cache():readSetting("feed"), cache():readSetting("hidden") or {}
    local seen, n = cache():readSetting("seen") or {}, 0
    for _, m in ipairs(feed and feed.needs or {}) do
        if now - m.at < Brief.KEEP and not (hidden[m.id] and hidden[m.id] > now) and not seen[seenMark(m)] then n = n + 1 end
    end
    return n
end

--- Hide a message: for good (done), or until a time (remind me).
function Brief.hide(id, until_t)
    local now, hidden = os.time(), cache():readSetting("hidden") or {}
    for k, t in pairs(hidden) do -- forget old ones
        if t < now - 86400 then hidden[k] = nil end
    end
    hidden[id] = until_t or now + 30 * 86400
    cache():saveSetting("hidden", hidden)
    if not until_t and id:match("^[%w_%-]+$") then -- tell the relay too, next time
        local done = cache():readSetting("done") or {}
        table.insert(done, id)
        while #done > 20 do table.remove(done, 1) end
        cache():saveSetting("done", done)
    end
    save()
end

-- The feed's address, plus what was marked done since the last answer.
local function feedRequest(url)
    local done = cache():readSetting("done") or {}
    Brief.done_sent = { unpack(done) }
    local more = {}
    if #done > 0 then table.insert(more, "done=" .. table.concat(done, ",")) end
    if Reads.version() then table.insert(more, "list=" .. Reads.version()) end
    if #more == 0 then return url end
    return url .. (url:find("?", 1, true) and "&" or "?") .. table.concat(more, "&")
end

local function forgetDone()
    local sent, left = {}, {}
    for _, id in ipairs(Brief.done_sent or {}) do sent[id] = true end
    for _, id in ipairs(cache():readSetting("done") or {}) do
        if not sent[id] then table.insert(left, id) end
    end
    cache():saveSetting("done", left)
    Brief.done_sent = nil
end

--- "Remind me" is the next full hour that's at least 45 minutes away.
function Brief.remindTime(now)
    local t = now + 45 * 60
    local d = os.date("*t", t)
    return t - d.min * 60 - d.sec + ((d.min > 0 or d.sec > 0) and 3600 or 0)
end

---------------------------------------------------------------------------
-- Fetching
---------------------------------------------------------------------------

function Brief.online()
    local NetworkMgr = require("ui/network/manager")
    local ok, on = pcall(function() return NetworkMgr:isWifiOn() and NetworkMgr:isConnected() end)
    return ok and on and true or false
end

--- Run work() in a background process. done(result) gets the table it returned, or {}.
-- Returns the process, so it can be stopped early.
function Brief.run(work, timeout, done)
    local ffiutil = require("ffi/util")
    local UIManager = require("ui/uimanager")
    local json = require("rapidjson")
    local pid, fd = ffiutil.runInSubProcess(function(_, child_fd)
        local ok, out = pcall(work)
        ffiutil.writeToFD(child_fd, json.encode(ok and out or { error = tostring(out) }), true)
    end, true)
    if not pid then done({}); return end
    local raw, started = "", os.time()
    local function poll()
        if fd and ffiutil.getNonBlockingReadSize(fd) ~= 0 then
            raw = raw .. (ffiutil.readAllFromFD(fd) or "")
            fd = nil
        end
        if not ffiutil.isSubProcessDone(pid) then
            if os.time() - started > timeout then ffiutil.terminateSubProcess(pid) end
            return UIManager:scheduleIn(0.5, poll)
        end
        if fd then raw = raw .. (ffiutil.readAllFromFD(fd) or ""); fd = nil end
        local ok, res = pcall(json.decode, raw)
        done(ok and type(res) == "table" and res or {})
    end
    UIManager:scheduleIn(0.5, poll)
    return pid
end

--- Fetch several addresses in a background process.
-- urls: { name = url }. done(results): results[name] = body, or nil if it failed.
function Brief.background(urls, done)
    Brief.run(function()
        local Drive = require("pixel/drive")
        local out = {}
        for name, url in pairs(urls) do
            local ok, code, body = pcall(name == "feed" and Secure.get or name == "pair" and Secure.getPair or Drive.fetch, url)
            -- (a crash could quote the address, which holds the key)
            if ok and code == 200 then out[name] = body
            else out[name .. "_error"] = ok and tostring(code or body) or "failed" end
        end
        return out
    end, 90, done)
end

--- Save an article as a book in the library. done(true or false).
function Brief.saveRead(article, done)
    local path = require("pixel/drive").linkPath(article.title)
    Brief.run(function()
        local ok, more, notes = require("pixel/drive").saveArticle(article.url, path)
        -- (a link to a PDF gets another name)
        return { ok = ok == true, path = ok and more or path, error = not ok and tostring(more) or nil, notes = ok and notes or nil }
    end, 180, function(res)
        Watch.count(res.ok and "article_saved" or "article_failed")
        if res.ok then
            Watch.article(require("pixel/driveledger").canon(res.path), res.notes)
            Reads.saved(article.url, res.path)
            require("pixel/defaultcover").rememberLink(res.path, article.url) -- its own process did, but not this one
        else logger.warn("Pixel/Brief: article not saved:", res.error) end
        done(res.ok == true)
    end)
end

--- Addresses that are due, or nil when everything is fresh.
function Brief.due(now)
    local urls, place, feed = {}, Brief.getPlace(), Brief.feedUrl()
    local w = cache():readSetting("weather")
    -- (a time in the future means the clock changed: fetch again)
    if place and not (w and now >= w.at and now - w.at < Brief.WEATHER_GAP) then
        urls.weather = Brief.weatherUrl(place)
    end
    local got = Brief.feed_got
    if feed and not (got and now >= got and now - got < Brief.FEED_GAP) then urls.feed = feedRequest(feed) end
    return next(urls) and urls or nil
end

--- Save what came back. Returns true if anything changed.
function Brief.accept(res, now)
    local changed = false
    local w = res.weather and Brief.parseWeather(res.weather, now)
    if w then cache():saveSetting("weather", w); changed = true end
    local f, reading_list
    if res.feed then f, reading_list = Brief.parseFeed(res.feed, now) end
    if f then
        Reads.accept(reading_list)
        cache():saveSetting("feed", f)
        forgetDone()
        Brief.feed_got = now
        changed = true
        Brief.noteFresh()
    elseif res.feed then logger.warn("Pixel/Brief: the feed's answer isn't one of ours; check its key") end
    if changed then save() end
    for k, v in pairs(res) do
        if k:match("_error$") then logger.warn("Pixel/Brief:", k, v) end
    end
    return changed
end

-- For the daily report: after waking, how long until Wi-Fi was there and until there was new data?
local woken -- { at =, wifi =, fresh = } while the Kindle is awake
function Brief.noteFresh()
    if woken and not woken.fresh then
        woken.fresh = true
        Watch.took("fresh", Watch.since(woken.at))
    end
end

local function noteWaking()
    woken = { at = Watch.now() }
    local now, feed = os.time(), cache():readSetting("feed")
    if Brief.getPlace() and not Brief.weatherNow(now) then Watch.count("no_weather") end
    -- (fetched moments ago: it won't be fetched again)
    local got = Brief.feed_got
    if got and now >= got and now - got < Brief.FEED_GAP then woken.fresh = true end
    if not feed then return end
    if feed.at and now >= feed.at then Watch.took("feed_age", now - feed.at) end
    if feed.phone_at and now - feed.phone_at > Brief.PHONE_QUIET then Watch.count("phone_quiet") end
    Watch.count("feed_sealed", feed.locked or 0)
    Watch.count("feed_broken", feed.broken or 0)
    local no_logo = 0
    for _, m in ipairs(feed.needs) do
        if str(m.icon) ~= "" and not require("pixel/glyphs").logo(m.icon) then no_logo = no_logo + 1 end
    end
    Watch.count("feed_no_logo", no_logo)
end

local function noteLocking()
    if woken and not woken.fresh and Brief.feedUrl() and Watch.since(woken.at) >= 20 then
        Watch.count("stale")
        if not woken.wifi then Watch.count("stale_no_wifi") end
    end
    woken = nil
end

local on_change
local attempt
local try_until = 0
local function again()
    if os.time() < try_until then require("ui/uimanager"):scheduleIn(Brief.AGAIN, attempt) end
end

-- What is on the page: without the times that move at every fetch.
local function shown()
    local f = cache():readSetting("feed") or {}
    local now = os.time()
    -- (old data says so on the page; so does a silent phone)
    local old, quiet = now - (f.at or 0) > 15 * 60, now - (f.phone_at or now) > Brief.PHONE_QUIET
    return { f.needs, f.events, f.read, f.waiting, f.locked, cache():readSetting("weather"), old, quiet }
end

function attempt()
    if Brief.busy or not Brief.online() then return again() end
    if woken and not woken.wifi then
        woken.wifi = true
        Watch.took("wifi_back", Watch.since(woken.at))
    end
    local urls = Brief.due(os.time())
    if not urls then return end
    Brief.busy = true
    Brief.background(urls, function(res)
        Brief.busy = false
        if os.time() < try_until then res.feed_error, res.weather_error = nil, nil end -- it will be tried again
        local before = shown()
        if Brief.accept(res, os.time()) and on_change and not util.tableEquals(before, shown()) then on_change() end
        if Brief.due(os.time()) then again() end
    end)
end

--- Only the feed, for the locked screen. connect() may first bring Wi-Fi up, in the background
-- process; it returns how, what it did, and a function to undo it. done({ how =, steps = }, ok)
function Brief.fetchFeed(connect, done)
    local feed = Brief.feedUrl()
    if Brief.busy or not feed then return done({}, false) end
    Brief.busy = true
    local url = feedRequest(feed)
    Brief.run(function()
        local out, undo = {}, nil
        if connect then out.how, out.steps, undo = connect() end
        if not connect or out.how == "itself" or out.how == "helped" then
            local ok, code, body = pcall(Secure.get, url)
            if ok and code == 200 then out.feed = body
            else out.feed_error = ok and tostring(code or body) or "failed" end
        end
        if undo then undo() end
        return out
    end, 60, function(res)
        Brief.busy = false
        done(res, Brief.accept({ feed = res.feed, feed_error = res.feed_error }, os.time()))
    end)
end

--- After waking: try until Wi-Fi is back. `changed` is called when there's something new to show.
function Brief.refresh(changed)
    local UIManager = require("ui/uimanager")
    on_change = changed
    pcall(noteWaking)
    Brief.forgetOld()
    UIManager:unschedule(attempt)
    try_until = os.time() + Brief.TRY_FOR
    UIManager:scheduleIn(Brief.FIRST, attempt)
end

--- The dashboard is still open a minute later: anything new? Only while Wi-Fi is on anyway.
function Brief.stillOpen()
    if on_change and os.time() >= try_until and not Brief.busy then attempt() end
end

--- Wi-Fi came later than the last try.
function Brief.onNetworkConnected()
    if on_change then require("ui/uimanager"):scheduleIn(1, attempt) end
end

--- Going to sleep: nothing may be left running.
function Brief.stop()
    on_change, try_until = nil, 0
    pcall(noteLocking)
    require("ui/uimanager"):unschedule(attempt)
    Brief.forgetOld()
end

--- Messages older than a day don't stay on disk either.
function Brief.forgetOld()
    local feed, now = cache():readSetting("feed"), os.time()
    if not feed then return end
    local left = {}
    for _, m in ipairs(feed.needs) do
        if now - m.at < Brief.KEEP then table.insert(left, m) end
    end
    if #left < #feed.needs then
        feed.needs = left
        cache():saveSetting("feed", feed)
        save()
    end
end

return Brief
