--[[--
The dashboard: what you see when you press power, before the book.

    9:42                | (a strip of the sky as
    WED 23 DEC, 41° CLEAR |  it is now, in dots)
    [2 NEED YOU]
    MAYA  MESSAGES                     12 MIN
    Can you call me before 11? It's about
    the flat.
    ------------------------------------------
    11:00  DENTIST                  IN 1 H 18
    ------------------------------------------
    READING LIST, 3 OF 16 READ [SAVE AS BOOK]
    ▶ CONTINUE MOBY DICK              LIBRARY

Messages lead. The weather is one line and a strip of sky; tap the strip for the
next 12 hours. It's painted from saved data right away; fresh data replaces it
when Wi-Fi is up (see pixel/brief.lua). All sizes are in design px on a 618 px
wide screen.
]]

local BookList = require("ui/widget/booklist")
local Blitbuffer = require("ffi/blitbuffer")
local Brief = require("pixel/brief")
local Device = require("device")
local Font = require("ui/font")
local Geom = require("ui/geometry")
local GestureRange = require("ui/gesturerange")
local InputContainer = require("ui/widget/container/inputcontainer")
local Paint = require("pixel/paint")
local Reads = require("pixel/reads")
local Scene = require("pixel/scene")
local TextBoxWidget = require("ui/widget/textboxwidget")
local TextWidget = require("ui/widget/textwidget")
local Theme = require("pixel/theme")
local UIManager = require("ui/uimanager")
local logger = require("logger")
local Screen = Device.screen

local floor, max, min = math.floor, math.max, math.min
local DESIGN_W = 618
local GREY = Theme.muted
local HEAD = 120       -- height of the strip at the top
local HEAD_TEXT = 262  -- width of its black part, with the clock

local Dashboard = InputContainer:extend{
    name = "PixelDashboard",
    ui = nil,               -- ReaderUI or FileManager
    covers_fullscreen = true,
    now_func = os.time,     -- replaced in tests
}

---------------------------------------------------------------------------
-- Words
---------------------------------------------------------------------------

local DAYS = { "SUNDAY", "MONDAY", "TUESDAY", "WEDNESDAY", "THURSDAY", "FRIDAY", "SATURDAY" }
local MONTHS = { "JANUARY", "FEBRUARY", "MARCH", "APRIL", "MAY", "JUNE", "JULY", "AUGUST",
    "SEPTEMBER", "OCTOBER", "NOVEMBER", "DECEMBER" }
local SKY_WORDS = { clear = "CLEAR", partly = "SOME CLOUD", cloudy = "CLOUDY", fog = "FOG",
    rain = "RAIN", storm = "STORM", snow = "SNOW" }

local function twelveHour()
    local s = G_reader_settings:readSetting("twelve_hour_clock")
    if s ~= nil then return s end
    return Brief.fahrenheit()
end

--- "9:42", or with short = true "2" / "14:00" for whole hours.
function Dashboard.clock(t, short)
    local d = os.date("*t", t)
    if twelveHour() then
        local h = (d.hour + 11) % 12 + 1
        if short and d.min == 0 then return h .. (d.hour < 12 and " AM" or " PM") end
        return string.format("%d:%02d", h, d.min)
    end
    return string.format("%02d:%02d", d.hour, d.min)
end

function Dashboard.degrees(c)
    local v = Brief.fahrenheit() and c * 9 / 5 + 32 or c
    return floor(v + 0.5) .. "°"
end

function Dashboard.ago(s)
    s = max(0, s)
    if s < 60 then return "NOW" end
    if s < 3600 then return floor(s / 60) .. " MIN" end
    if s < 86400 then return floor(s / 3600) .. " H" end
    return floor(s / 86400) .. " D"
end

local function sameDay(a, b) return os.date("%Y%j", a) == os.date("%Y%j", b) end

function Dashboard.eventTimes(e, now)
    if e.all_day then return "ALL DAY", sameDay(e.start, now) and "" or os.date("%a", e.start):upper() end
    local left = Dashboard.clock(e.start)
    local s = e.start - now
    local right
    if s <= 0 then right = "NOW"
    elseif not sameDay(e.start, now) then
        right = sameDay(e.start, now + 86400) and "TOMORROW" or DAYS[os.date("*t", e.start).wday]
    elseif s < 3600 then right = "IN " .. math.ceil(s / 60) .. " MIN"
    else right = string.format("IN %d H %02d", floor(s / 3600), floor(s % 3600 / 60)) end
    return left, right
end

function Dashboard.fullMoonWords(now)
    local s = Brief.untilFullMoon(now)
    if s > 29 * 86400 or sameDay(now + s, now) then return "FULL MOON TONIGHT" end
    if s < 6 * 86400 then return "FULL MOON " .. DAYS[os.date("*t", now + s).wday] end
end

--- "41° CLEAR", and what's about to change ("RAIN AT 2 PM") or nil
function Dashboard.weatherWords(w, now)
    local s = Dashboard.degrees(w.c) .. " " .. SKY_WORDS[w.kind]
    if w.change then
        local at = Dashboard.clock(w.change.t, true)
        return s, w.change.stops and (SKY_WORDS[w.kind] .. " UNTIL " .. at) or (SKY_WORDS[w.change.kind] .. " AT " .. at)
    end
    return s, w.night and (w.kind == "clear" or w.kind == "partly") and Dashboard.fullMoonWords(now) or nil
end

---------------------------------------------------------------------------
-- Widget
---------------------------------------------------------------------------

function Dashboard:init()
    self.width, self.height = Screen:getWidth(), Screen:getHeight()
    self.dimen = Geom:new{ x = 0, y = 0, w = self.width, h = self.height }
    self.f = self.width / DESIGN_W
    self.targets = {}
    if Device:isTouchDevice() then
        self.ges_events.TapDash = { GestureRange:new{ ges = "tap", range = self.dimen } }
        self.ges_events.SwipeDash = { GestureRange:new{ ges = "swipe", range = self.dimen } }
    end
    if Device:hasKeys() then
        self.key_events.Close = { { Device.input.group.Back } }
        self.key_events.GoOn = { { Device.input.group.PgFwd } }
    end
    self.tick = function()
        UIManager:setDirty(self, "ui")
        self:scheduleTick()
    end
    self:gatherBook()
end

function Dashboard:gatherBook()
    local ui = self.ui
    if ui and ui.document then
        local props = ui.doc_props or {}
        self.book = { title = props.display_title or props.title, open = true }
        self.book.file = ui.document.file
    else
        local file = G_reader_settings:readSetting("lastfile")
        if not file or require("libs/libkoreader-lfs").attributes(file, "mode") ~= "file" then return end
        local ok, props = pcall(function() return ui.bookinfo:getDocProps(file) end)
        self.book = { file = file, title = ok and props and (props.display_title or props.title) }
        local ok2, info = pcall(BookList.getBookInfo, file)
        self.book.percent = ok2 and info and info.percent_finished
    end
    local t = self.book.title
    if not t or t == "" then t = (self.book.file:match("([^/]+)$") or ""):gsub("%.%w+$", "") end
    self.book.title = Theme.upper(require("pixel/library").shortTitle(t))
end

-- The clock moves once a minute while the dashboard is open.
function Dashboard:scheduleTick()
    UIManager:unschedule(self.tick)
    UIManager:scheduleIn(60 - os.time() % 60 + 0.2, self.tick)
end

function Dashboard:onShow()
    UIManager:setDirty(self, "full")
    self:scheduleTick()
    return true
end

function Dashboard:onSuspend()
    UIManager:unschedule(self.tick)
end

function Dashboard:onCloseWidget()
    UIManager:unschedule(self.tick)
    if Dashboard.instance == self then Dashboard.instance = nil end
    if self.rotation then Screen:setRotationMode(self.rotation) end
    UIManager:setDirty(nil, "full")
end

function Dashboard:P(n) return max(1, floor(n * self.f + 0.5)) end

function Dashboard:text(str, font, size, color, max_width)
    local face = Font:getFace(Theme.fonts[font], self:P(size) / (Screen:scaleBySize(1000) / 1000))
    return TextWidget:new{ text = str, face = face, fgcolor = color or Theme.ink,
        max_width = max_width and max(1, floor(max_width)) }
end

-- Paint text in a line box: centred on lh design px. align: "left" (x = left edge),
-- "right" (x = right edge) or "center". Returns the width painted.
function Dashboard:put(bb, str, font, size, x, y, lh, opts)
    opts = opts or {}
    local t = self:text(str, font, size, opts.color, opts.max_width)
    local s = t:getSize()
    if opts.align == "right" then x = x - s.w elseif opts.align == "center" then x = x - floor(s.w / 2) end
    t:paintTo(bb, x, y + floor((self:P(lh) - s.h) / 2))
    t:free()
    return s.w
end

function Dashboard:target(x, y, w, h, callback)
    table.insert(self.targets, { rect = Geom:new{ x = x, y = y, w = w, h = h }, callback = callback })
end

function Dashboard:tag(bb, str, x, y)
    local t = self:text(str, "vt", 23, Theme.paper)
    local s, h = t:getSize(), self:P(30)
    local w = s.w + 2 * self:P(13)
    Paint.notchedFill(bb, x, y, w, h, Theme.ink, self:P(5))
    t:paintTo(bb, x + self:P(13), y + floor((h - s.h) / 2))
    t:free()
    return w
end

function Dashboard:rule(bb, x, y, w)
    Paint.dashes(bb, x, y, w, self:P(3), self:P(8), self:P(5), Theme.ink)
end

function Dashboard:paintTo(bb, x, y)
    self.targets = {}
    bb:paintRect(x, y, self.width, self.height, Theme.paper)
    local ok, err = pcall(self.paintAll, self, bb, x, y)
    if not ok then
        logger.warn("Pixel dashboard:", err)
        self.targets = {} -- a tap anywhere still leads to the book
    end
end

function Dashboard:paintAll(bb, x, y)
    local now = self.now_func()
    self:paintHead(bb, x, y, now)
    if self.forecast then self:paintForecast(bb, x, y, now)
    elseif Brief.hasFeed() then self:paintFeed(bb, x, y, now)
    else self:paintNoFeed(bb, x, y, now) end
    self:paintBar(bb, x, y)
    if self.opened then self:paintMessage(bb, x, y, now) end
end

-- The strip at the top: clock, date and weather on black, and a strip of sky.
function Dashboard:paintHead(bb, x, y, now)
    local P = function(n) return self:P(n) end
    local weather = Brief.weatherNow(now)
    -- Without a forecast: a calm sky that at least matches the hour
    local hour = os.date("*t", now).hour
    local sky = weather or { kind = "clear", night = hour < 7 or hour >= 19, day = (hour - 7) / 12 }
    local pic, shore = Scene.render(self.width, { kind = sky.kind, night = sky.night, day = sky.day, moon = Brief.moon(now) })
    local h, tw = P(HEAD), P(HEAD_TEXT)
    bb:paintRect(x, y, self.width, h, Theme.ink)
    -- The part just above the shore: sun or moon, mountains and pines
    local art_w = self.width - tw
    bb:blitFrom(pic, x + tw, y, self.width - art_w, shore - h, art_w, h)

    local d = os.date("*t", now)
    local words, change
    if weather then words, change = Dashboard.weatherWords(weather, now) end
    self:put(bb, Dashboard.clock(now), "vt", 92, x + P(24), y + P(8), 72, { color = Theme.paper })
    self:put(bb, string.format("%s %d %s", DAYS[d.wday]:sub(1, 3), d.day, MONTHS[d.month]:sub(1, 3)) .. (words and ", " .. words or ""),
        "vt", 23, x + P(26), y + P(83), 26, { color = Theme.paper, max_width = tw - P(32) })
    local note = not Brief.getPlace() and "SET MY TOWN" or change
    if note then
        local t = self:text(note, "vt", 22, Theme.paper)
        local w = t:getSize().w + P(20)
        bb:paintRect(x + self.width - w, y + h - P(30), w, P(30), Theme.ink)
        t:paintTo(bb, x + self.width - w + P(10), y + h - P(30) + floor((P(30) - t:getSize().h) / 2))
        t:free()
    end
    self:target(x, y, self.width, h, function()
        if not Brief.getPlace() then return Dashboard.askPlace() end
        self.forecast = not self.forecast
        UIManager:setDirty(self, "ui")
    end)
end

-- Before the phone is connected
function Dashboard:paintNoFeed(bb, x, y)
    local P = function(n) return self:P(n) end
    local left = x + P(26)
    self:put(bb, "CONNECT YOUR PHONE", "vt", 58, left, y + P(170), 56)
    for i, l in ipairs{ "The messages that need you, and your", "calendar, will be listed here.", "",
        "Open Quiet on your phone, tap", "Connect Kindle, and type its code here." } do
        self:put(bb, l, "mono", 19, left, y + P(240) + P(29) * (i - 1), 29)
    end
    local w, h, by = P(230), P(60), y + P(410)
    Paint.notchedFill(bb, left, by, w, h, Theme.ink, P(5))
    self:put(bb, "TYPE THE CODE", "vt", 28, left + floor(w / 2), by, 60, { color = Theme.paper, align = "center" })
    self:target(left, by, w, h, function() Dashboard.connectPhone() end)
end

-- Tapping the sky: the next 12 hours as columns of dots.
function Dashboard:paintForecast(bb, x, y, now)
    local P = function(n) return self:P(n) end
    local left, inner = x + P(26), self.width - 2 * P(26)
    local top = y + P(HEAD + 40)
    local hours = Brief.hours(now, 12)
    self:tag(bb, #hours > 0 and "NEXT 12 HOURS" or "NO FORECAST YET", left, top)
    if #hours == 0 then
        self:put(bb, "It arrives the next time Wi-Fi is on.", "mono", 19, left, top + P(46), 29)
    else
        local lo, hi, any_wet = math.huge, -math.huge, false
        for _, h in ipairs(hours) do lo, hi = min(lo, h.c), max(hi, h.c) end
        local step, r = P(12), P(5.2)
        local base, col = top + P(190), inner / 12
        for i, h in ipairs(hours) do
            local kind = Brief.kind(h.code)
            local wet = kind == "rain" or kind == "storm" or kind == "snow"
            any_wet = any_wet or wet
            local n = 2 + (hi > lo and floor((h.c - lo) / (hi - lo) * 8 + 0.5) or 3)
            local cx = left + floor((i - 0.5) * col)
            for q = 0, n - 1 do
                for z = -1, 1 do
                    bb:paintCircle(cx + z * step, base - q * step, r, Theme.ink, wet and r or P(1.4))
                end
            end
            if i % 2 == 1 then
                self:put(bb, (Dashboard.clock(h.t, true):gsub(" [AP]M", "")), "vt", 22, cx, base + P(8), 24, { align = "center" })
            end
        end
        self:put(bb, string.format("HIGH %s, LOW %s%s", Dashboard.degrees(hi), Dashboard.degrees(lo),
            any_wet and ". SOLID DOTS ARE RAIN OR SNOW" or ""), "vt", 22, left, base + P(36), 24, { color = GREY })
    end
    self:rule(bb, left, top + P(266), inner)
    local rows, sun, moon = {}, Brief.sun(now), Dashboard.fullMoonWords(now)
    if sun then table.insert(rows, { "SUNRISE " .. Dashboard.clock(sun.rise), "SUNSET " .. Dashboard.clock(sun.set) }) end
    if moon then table.insert(rows, { moon, "" }) end
    for i, row in ipairs(rows) do
        self:put(bb, row[1], "vt", 26, left, top + P(276) + P(32) * (i - 1), 32)
        self:put(bb, row[2], "vt", 26, left + inner, top + P(276) + P(32) * (i - 1), 32, { align = "right" })
    end
    self:put(bb, "TAP THE SKY TO GO BACK", "vt", 22, left, y + self.height - P(110), 28, { color = GREY })
end

function Dashboard:paintEvents(bb, left, yy, inner, now, n)
    local P = function(v) return self:P(v) end
    for _, e in ipairs(Brief.events(now, n)) do
        local time_w, when = Dashboard.eventTimes(e, now)
        self:put(bb, time_w, "vt", 26, left, yy, 32)
        local rw = when ~= "" and self:put(bb, when, "vt", 22, left + inner, yy, 32, { align = "right", color = GREY }) or 0
        self:put(bb, Theme.upper(e.title), "vt", 26, left + P(98), yy, 32, { max_width = inner - P(98) - rw - P(14) })
        yy = yy + P(32)
    end
    return yy
end

-- One article a day, with a button that turns it into a book. Tapping the rest shows your
-- whole reading list. Needs 66 design px.
function Dashboard:paintRead(bb, left, yy, inner, read)
    local P = function(v) return self:P(v) end
    self:rule(bb, left, yy + P(8), inner)
    yy = yy + P(20)
    local label = self.saving and "SAVING…" or read.path and "OPEN" or self.save_failed and "TRY AGAIN" or "SAVE AS BOOK"
    local t = self:text(label, "vt", 23, Theme.paper)
    local w, h = t:getSize().w + 2 * P(13), P(44)
    local bx = left + inner - w
    Paint.notchedFill(bb, bx, yy + P(1), w, h, Theme.ink, P(5))
    t:paintTo(bb, bx + P(13), yy + P(1) + floor((h - t:getSize().h) / 2))
    t:free()
    local tw = inner - w - P(16)
    local head = read.total and string.format("READING LIST, %d OF %d READ", read.count, read.total)
        or "ONE GOOD READ" .. (read.source ~= "" and ", " .. Theme.upper(read.source) or "")
    self:put(bb, head, "vt", 22,
        left, yy, 24, { color = GREY, max_width = tw })
    self:put(bb, read.title, "mono", 16, left, yy + P(24), 22, { max_width = tw })
    self:target(bx - P(10), yy - P(8), w + P(36), h + P(18), function() self:onRead(read) end)
    if read.total then
        self:target(left, yy - P(8), tw, h + P(18), function()
            Reads.show(function(article) self:onRead(article) end, function() UIManager:setDirty(self, "ui") end)
        end)
    end
    return yy + P(46)
end

function Dashboard:onRead(read)
    if self.saving then return end
    if read.path then
        local ui = self.ui
        UIManager:close(self)
        return require("apps/filemanager/filemanagerutil").openFile(ui, read.path)
    end
    require("ui/network/manager"):runWhenOnline(function()
        self.saving, self.save_failed = true, nil
        UIManager:setDirty(self, "ui")
        Brief.saveRead(read, function(ok)
            self.saving, self.save_failed = nil, not ok
            if ok then require("pixel/drive").refreshLibrary() end
            if Dashboard.instance == self then UIManager:setDirty(self, "ui") end
        end)
    end)
end

function Dashboard:paintFeed(bb, x, y, now)
    local P = function(n) return self:P(n) end
    local left, inner = x + P(26), self.width - 2 * P(26)
    local bottom = y + self.height - P(70)
    local needs, read = Brief.needs(now), Brief.read(now)
    -- Old data says so, instead of pretending to be current
    local stale = now - needs.at > 15 * 60 and ("AS OF " .. (sameDay(needs.at, now) and "" or os.date("%a ", needs.at):upper())
        .. Dashboard.clock(needs.at)) or nil
    local quiet = needs.phone_at and needs.phone_at > 0 and now - needs.phone_at > Brief.PHONE_QUIET
    if needs.locked > 0 then stale = "CAN'T OPEN " .. needs.locked .. ". CONNECT YOUR PHONE AGAIN"
    elseif quiet then stale = "NO WORD FROM PHONE SINCE " .. os.date("%a", needs.phone_at):upper() end
    local n = #needs.list
    local read_h = read and 72 or 0
    local yy = y + P(HEAD + 20)

    if n == 0 then
        -- phone_at 0: calendar only, the phone isn't connected yet
        local head, line = "NOTHING NEEDS YOU", nil
        if needs.phone_at == 0 then head = #Brief.events(now, 1) > 0 and "COMING UP" or "NOTHING PLANNED"
        elseif not quiet then
            line = needs.waiting == 0 and "Your phone is quiet."
                or (needs.waiting == 1 and "1 notification can wait." or needs.waiting .. " notifications can wait.")
        end
        self:put(bb, stale or "", "vt", 22, left + inner, yy, 26, { align = "right", color = GREY })
        yy = yy + P(30)
        self:put(bb, head, "vt", 66, left, yy, 60)
        yy = yy + P(70)
        if line then
            self:put(bb, line, "mono", 19, left, yy, 29)
            yy = yy + P(29)
        end
        yy = yy + P(24)
        if #Brief.events(now, 1) > 0 then
            self:rule(bb, left, yy, inner)
            yy = self:paintEvents(bb, left, yy + P(14), inner, now, 8)
        end
        if read then self:paintRead(bb, left, bottom - P(72), inner, read) end
        return
    end

    self:tag(bb, needs.total == 1 and "1 NEEDS YOU" or needs.total .. " NEED YOU", left, yy)
    self:put(bb, stale or (needs.waiting > 0 and (needs.waiting == 1 and "1 OTHER CAN WAIT" or needs.waiting .. " OTHERS CAN WAIT")) or "",
        "vt", 22, left + inner, yy, 30, { align = "right", color = GREY })
    yy = yy + P(44)
    -- Messages share what's left once three events and the article have their place
    local hide = G_reader_settings:isTrue("pixel_dash_hide_text")
    local events = min(3, #Brief.events(now, 3))
    local room = (bottom - yy) / self.f - read_h - (events > 0 and 20 + 32 * events or 0) - 6
    local lines = max(1, min(5, floor((room / n - 50) / 27)))
    local face = Font:getFace(Theme.fonts.mono, P(19) / (Screen:scaleBySize(1000) / 1000))
    for _, m in ipairs(needs.list) do
        local top = yy
        local aw = self:put(bb, Dashboard.ago(now - m.at), "vt", 22, left + inner, yy, 34, { align = "right", color = GREY })
        local ww = self:put(bb, Theme.upper(m.who), "vt", 34, left, yy, 34, { max_width = inner * 0.6 })
        self:put(bb, Theme.upper(m.app), "vt", 22, left + ww + P(10), yy, 36,
            { color = GREY, max_width = inner - ww - aw - P(30) })
        yy = yy + P(35)
        if hide or m.text == "" then
            self:put(bb, hide and "Tap to read" or "", "mono", 19, left, yy, 27, { color = GREY })
            yy = yy + P(27)
        else
            local body = TextBoxWidget:new{
                text = m.text:gsub("%s+", " "), width = inner, height = P(27) * lines + P(4), height_adjust = true,
                height_overflow_show_ellipsis = true, face = face, line_height = 0.12,
            }
            body:paintTo(bb, left, yy)
            yy = yy + body:getSize().h
            body:free()
        end
        yy = yy + P(14)
        self:target(x, top - P(6), self.width, yy - top, function() self:open(m) end)
    end
    if events > 0 then
        self:rule(bb, left, yy, inner)
        yy = self:paintEvents(bb, left, yy + P(11), inner, now, max(1, min(6, floor((bottom - yy - P(14 + read_h)) / P(32)))))
    end
    if read then self:paintRead(bb, left, bottom - P(72), inner, read) end
end

function Dashboard:paintBar(bb, x, y)
    local P = function(n) return self:P(n) end
    local h = P(70)
    local by = y + self.height - h
    bb:paintRect(x, by, self.width, h, Theme.ink)
    local lw = self:put(bb, "LIBRARY", "vt", 28, x + self.width - P(26), by, 70, { align = "right", color = Blitbuffer.Color8(0xCC) })
    local split = self.width - lw - P(52)
    self:put(bb, self.book and ("▶ CONTINUE " .. self.book.title) or "▶ READ", "vt", 28, x + P(26), by, 70,
        { color = Theme.paper, max_width = split - P(30) })
    self:target(x, by, split, h, function() self:goOn() end)
    self:target(x + split, by, self.width - split, h, function() self:goLibrary() end)
end

---------------------------------------------------------------------------
-- One message, opened
---------------------------------------------------------------------------

function Dashboard:paintMessage(bb, x, y, now)
    local P = function(n) return self:P(n) end
    local m = self.opened
    self.targets = {}
    local px, py, pw, ph = x + P(26), y + P(HEAD + 58), self.width - P(52), P(552)
    Paint.notchedFill(bb, px, py, pw, ph, Theme.ink, P(5))
    Paint.notchedFill(bb, px + P(5), py + P(5), pw - P(10), ph - P(10), Theme.paper, P(5))
    local left, inner = px + P(29), pw - P(58)
    self:target(px, py, pw, ph, function() end)
    self:put(bb, Theme.upper(m.app), "vt", 24, left, py + P(26), 28, { color = GREY, max_width = inner * 0.6 })
    self:put(bb, Dashboard.ago(now - m.at):gsub("^(%d.*)$", "%1 AGO"), "vt", 24, left + inner, py + P(26), 28, { color = GREY, align = "right" })
    self:put(bb, Theme.upper(m.who), "vt", 52, left, py + P(58), 50, { max_width = inner })
    local body = TextBoxWidget:new{
        text = m.text, width = inner, height = P(294), height_adjust = true, height_overflow_show_ellipsis = true,
        face = Font:getFace(Theme.fonts.mono, P(21) / (Screen:scaleBySize(1000) / 1000)), line_height = 0.35,
    }
    body:paintTo(bb, left, py + P(120))
    body:free()
    self:put(bb, "TO REPLY, USE YOUR PHONE", "vt", 24, left, py + ph - P(128), 28, { color = GREY })
    local bw, bh, by = floor((inner - P(14)) / 2), P(60), py + ph - P(88)
    Paint.notchedFill(bb, left, by, bw, bh, Theme.ink, P(5))
    self:put(bb, "DONE", "vt", 28, left + floor(bw / 2), by, 60, { color = Theme.paper, align = "center" })
    self:target(left, by, bw, bh, function() Brief.hide(m.id); self:open(nil) end)
    local x2, remind = left + bw + P(14), Brief.remindTime(now)
    Paint.notchedBorder(bb, x2, by, bw, bh, P(3), Theme.ink, P(5))
    self:put(bb, "REMIND ME AT " .. Dashboard.clock(remind, true), "vt", 26, x2 + floor(bw / 2), by, 60, { align = "center", max_width = bw - P(12) })
    self:target(x2, by, bw, bh, function() Brief.hide(m.id, remind); self:open(nil) end)
end

function Dashboard:open(message)
    require("pixel/transition").mark(message and "in" or "out")
    self.opened = message
    UIManager:setDirty(self, "ui")
end

---------------------------------------------------------------------------
-- Leaving
---------------------------------------------------------------------------

function Dashboard:onTapDash(_, ges)
    -- last painted = on top
    for i = #self.targets, 1, -1 do
        if ges.pos:intersectWith(self.targets[i].rect) then
            self.targets[i].callback()
            return true
        end
    end
    if self.opened then self:open(nil)
    elseif #self.targets == 0 then self:goOn() end
    return true
end

function Dashboard:onSwipeDash()
    if self.forecast then self.forecast = nil; UIManager:setDirty(self, "ui")
    elseif self.opened then self:open(nil) else self:goOn() end
    return true
end

function Dashboard:onGoOn() self:goOn() return true end
function Dashboard:onClose()
    if self.opened then self:open(nil) else UIManager:close(self) end
    return true
end

function Dashboard:goOn()
    local book, ui = self.book, self.ui
    UIManager:close(self)
    if book and not book.open and ui then
        require("apps/filemanager/filemanagerutil").openFile(ui, book.file)
    end
end

function Dashboard:goLibrary()
    local ui = self.ui
    UIManager:close(self)
    if ui and ui.document then ui:onHome() end
end

---------------------------------------------------------------------------
-- Showing it on wake, and the town setting
---------------------------------------------------------------------------

--- Called when the sleep screen goes away.
function Dashboard.onWake(ui)
    if not (Theme.active and Brief.enabled()) then return end
    if ui.tearing_down then return end
    local old = Dashboard.instance
    if old then UIManager:close(old) end
    -- Made for portrait, like the sleep screen; the book's rotation comes back on closing
    local rotation
    if Screen:getWidth() > Screen:getHeight() then
        rotation = Screen:getRotationMode()
        Screen:setRotationMode(Screen.DEVICE_ROTATED_UPRIGHT)
    end
    local ok, dash = pcall(Dashboard.new, Dashboard, { ui = ui, rotation = rotation })
    if not ok then
        logger.warn("Pixel dashboard:", dash)
        if rotation then Screen:setRotationMode(rotation) end
        return
    end
    Dashboard.instance = dash
    UIManager:show(dash)
    Brief.refresh(function()
        if Dashboard.instance then UIManager:setDirty(Dashboard.instance, "ui") end
    end)
end

--- Type the code the phone app shows; the phone hands over the feed's address
-- on the same Wi-Fi. Nobody has to type a long link on an e-ink keyboard.
function Dashboard.connectPhone(done)
    local InfoMessage = require("ui/widget/infomessage")
    local InputDialog = require("ui/widget/inputdialog")
    local NetworkMgr = require("ui/network/manager")
    local _ = require("gettext")
    local dialog
    local function finish(ok, text)
        if ok then
            Brief.refresh(function()
                if Dashboard.instance then UIManager:setDirty(Dashboard.instance, "ui") end
            end)
            if done then done() end
        end
        UIManager:show(InfoMessage:new{ text = text })
    end
    dialog = InputDialog:new{
        title = _("Code from your phone"),
        description = _("On your phone, open Quiet and tap Connect Kindle. Both must be on the same Wi-Fi."),
        input = "", input_type = "string", input_hint = "ABCD 1234 EFGH 5678",
        buttons = {{
            { text = _("Cancel"), id = "close", callback = function() UIManager:close(dialog) end },
            { text = _("Connect"), is_enter_default = true, callback = function()
                local code = dialog:getInputText() or ""
                UIManager:close(dialog)
                NetworkMgr:runWhenOnline(function()
                    local url, secret = Brief.pairUrl(code)
                    if not url then return finish(false, _("That code doesn't look right. It has 16 letters and numbers.")) end
                    local wait = InfoMessage:new{ text = _("Looking for your phone…") }
                    UIManager:show(wait)
                    Brief.background({ pair = url }, function(res)
                        UIManager:close(wait)
                        if Brief.acceptPair(res.pair, secret) then
                            finish(true, _("Connected. Your messages arrive in a moment."))
                        elseif res.pair then
                            finish(false, _("That code doesn't match the one on your phone. Check it and try again."))
                        else
                            finish(false, _("Couldn't reach your phone. Keep the code on its screen, and check that both are on the same Wi-Fi."))
                        end
                    end)
                end)
            end },
        }},
    }
    UIManager:show(dialog)
    dialog:onShowKeyboard()
end

--- Ask for a town and look it up.
function Dashboard.askPlace(done)
    local ButtonDialog = require("ui/widget/buttondialog")
    local InfoMessage = require("ui/widget/infomessage")
    local InputDialog = require("ui/widget/inputdialog")
    local NetworkMgr = require("ui/network/manager")
    local _ = require("gettext")
    local dialog
    local function choose(places)
        local buttons, picker = {}, nil
        for _i, p in ipairs(places) do
            table.insert(buttons, {{ text = p.label, callback = function()
                UIManager:close(picker)
                Brief.setPlace({ name = p.name, lat = p.lat, lon = p.lon, country = p.country })
                Brief.refresh(function()
                    if Dashboard.instance then UIManager:setDirty(Dashboard.instance, "ui") end
                end)
                if Dashboard.instance then UIManager:setDirty(Dashboard.instance, "ui") end
                if done then done() end
            end }})
        end
        picker = ButtonDialog:new{ title = _("Which one?"), buttons = buttons }
        UIManager:show(picker)
    end
    dialog = InputDialog:new{
        title = _("Your town"),
        description = _("Used for the weather. Its location is sent to open-meteo.com, nothing else."),
        input = (Brief.getPlace() or {}).name or "",
        buttons = {{
            { text = _("Cancel"), id = "close", callback = function() UIManager:close(dialog) end },
            { text = _("Search"), is_enter_default = true, callback = function()
                local name = require("util").trim(dialog:getInputText() or "")
                if #name < 2 then return end
                UIManager:close(dialog)
                NetworkMgr:runWhenOnline(function()
                    local wait = InfoMessage:new{ text = _("Looking it up…") }
                    UIManager:show(wait)
                    Brief.background({ places = Brief.geocodeUrl(name) }, function(res)
                        UIManager:close(wait)
                        local places = res.places and Brief.parsePlaces(res.places) or {}
                        if #places > 0 then return choose(places) end
                        UIManager:show(InfoMessage:new{ text = res.places and _("No town found with that name.")
                            or _("Couldn't reach the weather service. Check Wi-Fi and try again.") })
                    end)
                end)
            end },
        }},
    }
    UIManager:show(dialog)
    dialog:onShowKeyboard()
end

return Dashboard
