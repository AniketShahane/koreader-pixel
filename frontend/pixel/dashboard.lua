--[[--
The dashboard: what you see when you press power, before the book.

    9:42            (mountains under the sky as it is now, in dots)
    WED 23 DEC                41° CLEAR, RAIN AT 2 PM
    NEEDS YOU ................... 14 OTHERS CAN WAIT
    MAYA  MESSAGES                             12 MIN
    Can you call me before 11? It's about the flat.
    TODAY ...........................................
    11:00  DENTIST                          IN 1 H 18
    READING LIST ....................... 3 OF 16 READ
    Species Have Blurry Boundaries     [SAVE AS BOOK]
    ▓▓▓▓▓▓▓▓▓▓▓▓▓▓▓▓▓▓▓▓▓▓▓▓▓▓▓▓▓▓▓▓▓▓▓▓▓▓▓▓▓▓▓▓▓▓▓▓▓
    ▓[cover]  MOBY DICK
    ▓         ●●●●●●·········· 38%            LIBRARY

Messages lead, and set the size of everything: few messages are set large, many
are set small, and whatever height they leave goes to the book at the bottom.
Tap the sky for the next 12 hours. It's painted from saved data right away; fresh
data replaces it when Wi-Fi is up (see pixel/brief.lua). All sizes are in design
px on a 618 px wide screen.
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
local RenderImage = require("ui/renderimage")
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
local PALE = Blitbuffer.Color8(0xBB) -- second-rank text on black
local SIDE = 26      -- margin left and right
local ART = 104      -- height of the panorama
local HEAD = 136     -- the panorama and the line of words under it
local RULE = 26      -- a dotted rule with its words
local BOOK_MIN, BOOK_MAX = 98, 330 -- height of the book at the bottom

-- How large messages are set: the first of these that fits is used.
-- who, text: font sizes; wl, tl: their line heights; gap: space after a message
local SIZES = {
    { who = 56, wl = 54, text = 27, tl = 38, lines = 6, gap = 24, event = 32, el = 42 },
    { who = 46, wl = 44, text = 23, tl = 33, lines = 5, gap = 20, event = 30, el = 38 },
    { who = 38, wl = 38, text = 21, tl = 30, lines = 4, gap = 16, event = 28, el = 34 },
    { who = 34, wl = 34, text = 19, tl = 27, lines = 3, gap = 13, event = 26, el = 32 },
    { who = 30, wl = 30, text = 18, tl = 25, lines = 6, gap = 10, event = 26, el = 30 },
}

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

-- "CH 04, 12 MIN LEFT"
local function whereWords(where)
    if type(where) ~= "table" then return nil end
    local words = {}
    if where.chapter and where.chapter ~= "" then table.insert(words, where.chapter) end
    if tonumber(where.minutes) then table.insert(words, where.minutes .. " MIN LEFT") end
    return #words > 0 and table.concat(words, ", ") or nil
end

function Dashboard:gatherBook()
    local ui = self.ui
    if ui and ui.document then
        local props = ui.doc_props or {}
        self.book = { title = props.display_title or props.title, open = true }
        self.book.file = ui.document.file
        self.book.authors = props.authors
        local ok, page, total = pcall(function() return ui:getCurrentPage(), ui.document:getPageCount() end)
        if ok and page and total and total > 0 then self.book.percent = page / total end
        local Chrome = require("pixel/reader")
        local ok2, at, _, _, _, minutes = pcall(Chrome.footerData, ui)
        if ok2 and at then self.book.where = whereWords({ chapter = Chrome.chapterLabel(ui, at), minutes = minutes }) end
    else
        local file = G_reader_settings:readSetting("lastfile")
        if not file or require("libs/libkoreader-lfs").attributes(file, "mode") ~= "file" then return end
        local ok, props = pcall(function() return ui.bookinfo:getDocProps(file) end)
        props = ok and props or {}
        self.book = { file = file, title = props.display_title or props.title, authors = props.authors }
        local ok2, info = pcall(BookList.getBookInfo, file)
        self.book.percent = ok2 and info and info.percent_finished
        local ok3, where = pcall(function() return BookList.getDocSettings(file):readSetting("pixel_where") end)
        self.book.where = ok3 and whereWords(where) or nil
    end
    local t = self.book.title
    if not t or t == "" then t = (self.book.file:match("([^/]+)$") or ""):gsub("%.%w+$", "") end
    self.book.name = t
    self.book.title = Theme.upper(require("pixel/library").shortTitle(t))
    self.book.by = Theme.upper(((self.book.authors or ""):gsub("\n.*", "")))
end

--- The book's cover, at most h px high. The sleep screen kept a copy; without one, the
-- drawn cover from the library. Kept until the dashboard closes.
function Dashboard:cover(h)
    if self.art and self.art_h == h then return self.art end
    if self.art then self.art:free() end
    self.art, self.art_h = nil, h
    local ok, bb = pcall(function()
        local thumb = require("pixel/sleep").thumb
        if thumb and thumb.file == self.book.file then
            local tw, th = thumb.bb:getWidth(), thumb.bb:getHeight()
            local k = min(h / th, h * 0.8 / tw) -- a wide cover mustn't push the title away
            local art = RenderImage:scaleBlitBuffer(thumb.bb, max(1, floor(tw * k)), max(1, floor(th * k)), false)
            return art == thumb.bb and art:copy() or art
        end
        local DefaultCover = require("pixel/defaultcover")
        local w, dh = DefaultCover.fit(h, h)
        return DefaultCover.render(self.book.file, self.book.name, self.book.authors, w, dh)
    end)
    if ok then self.art = bb else logger.warn("Pixel dashboard cover:", bb) end
    return self.art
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
    if self.art then self.art:free(); self.art = nil end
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

-- A row of dots with words set into it. Returns the y below it.
function Dashboard:rule(bb, x, y, w, left, right)
    local P = function(n) return self:P(n) end
    local x0, x1 = x, x + w
    if left and left ~= "" then x0 = x + self:put(bb, left, "vt", 22, x, y, RULE) + P(10) end
    if right and right ~= "" then
        x1 = x1 - self:put(bb, right, "vt", 22, x + w, y, RULE, { align = "right", color = GREY, max_width = x1 - x0 - P(20) }) - P(10)
    end
    local step, r = P(6), max(1, P(1))
    for cx = x1 - r, x0 + r, -step do bb:paintCircle(cx, y + floor(P(RULE) / 2), r, Theme.ink) end
    return y + P(RULE)
end

-- Wrapped text. Returns its height; with bb = nil it's only measured.
function Dashboard:wrap(bb, str, font, size, lh, lines, x, y, w, fg, bg)
    local face = Font:getFace(Theme.fonts[font], self:P(size) / (Screen:scaleBySize(1000) / 1000))
    local em = (lh / size - 1.0) -- TextBoxWidget counts line height in font sizes, on top of one
    local args = { text = str, width = w, face = face, line_height = em, fgcolor = fg, bgcolor = bg }
    local box = TextBoxWidget:new(args)
    local one, h = box:getLineHeight(), box:getSize().h
    if h > one * lines then
        box:free()
        args.height, args.height_adjust, args.height_overflow_show_ellipsis = one * lines, true, true
        box = TextBoxWidget:new(args)
        h = box:getSize().h
    end
    if bb then box:paintTo(bb, x, y) end
    box:free()
    return h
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
    if self.opened then return self:paintMessage(bb, x, y, now) end
    if self.forecast then self:paintForecast(bb, x, y, now)
    elseif Brief.hasFeed() then self:paintFeed(bb, x, y, now)
    else self:paintNoFeed(bb, x, y, now) end
end

-- The top: the clock in the sky, and under it one line with the date and the weather.
function Dashboard:paintHead(bb, x, y, now)
    local P = function(n) return self:P(n) end
    local weather = Brief.weatherNow(now)
    -- Without a forecast: a calm sky that at least matches the hour
    local hour = os.date("*t", now).hour
    local sky = weather or { kind = "clear", night = hour < 7 or hour >= 19, day = (hour - 7) / 12 }
    local h = P(ART)
    bb:blitFrom(Scene.render(self.width, h, { kind = sky.kind, night = sky.night, day = sky.day, moon = Brief.moon(now) }),
        x, y, 0, 0, self.width, h)
    self:put(bb, Dashboard.clock(now), "vt", 100, x + P(SIDE - 3), y + P(6), 80, { color = sky.night and Theme.paper or Theme.ink })

    local d = os.date("*t", now)
    local w = self:put(bb, string.format("%s %d %s", DAYS[d.wday], d.day, MONTHS[d.month]), "vt", 24, x + P(SIDE), y + P(ART + 5), 26)
    local words, change
    if weather then words, change = Dashboard.weatherWords(weather, now) end
    local note = not Brief.getPlace() and "SET MY TOWN" or words and words .. (change and ", " .. change or "")
    if note then
        self:put(bb, note, "vt", 24, x + self.width - P(SIDE), y + P(ART + 5), 26,
            { align = "right", max_width = self.width - 2 * P(SIDE) - w - P(16) })
    end
    self:target(x, y, self.width, P(HEAD), function()
        if self.opened then return self:open(nil) end
        if not Brief.getPlace() then return Dashboard.askPlace() end
        self.forecast = not self.forecast
        UIManager:setDirty(self, "ui")
    end)
end

-- Before the phone is connected
function Dashboard:paintNoFeed(bb, x, y)
    local P = function(n) return self:P(n) end
    local left, yy = x + P(SIDE), y + P(HEAD + 10)
    self:rule(bb, left, yy, self.width - 2 * P(SIDE), "MESSAGES")
    self:put(bb, "CONNECT YOUR PHONE", "vt", 72, left - P(2), yy + P(32), 68)
    for i, l in ipairs{ "The messages that need you, and your", "calendar, will be listed here.", "",
        "Open Quiet on your phone, tap", "Connect Kindle, and type its code here." } do
        self:put(bb, l, "mono", 21, left, yy + P(114) + P(31) * (i - 1), 31)
    end
    local w, h, by = P(230), P(60), yy + P(290)
    Paint.notchedFill(bb, left, by, w, h, Theme.ink, P(5))
    self:put(bb, "TYPE THE CODE", "vt", 28, left + floor(w / 2), by, 60, { color = Theme.paper, align = "center" })
    self:target(left, by, w, h, function() Dashboard.connectPhone() end)
    self:paintBook(bb, x, y, min(P(BOOK_MAX), y + self.height - by - h - P(28)))
end

-- Tapping the sky: the next 12 hours as columns of dots.
function Dashboard:paintForecast(bb, x, y, now)
    local P = function(n) return self:P(n) end
    local left, inner = x + P(SIDE), self.width - 2 * P(SIDE)
    local hours = Brief.hours(now, 12)
    local yy = self:rule(bb, left, y + P(HEAD + 10), inner, #hours > 0 and "NEXT 12 HOURS" or "NO FORECAST YET", "TAP THE SKY TO GO BACK")
    if #hours == 0 then
        self:put(bb, "It arrives the next time Wi-Fi is on.", "mono", 21, left, yy + P(10), 31)
        yy = yy + P(60)
    else
        local lo, hi, any_wet = math.huge, -math.huge, false
        for _, h in ipairs(hours) do lo, hi = min(lo, h.c), max(hi, h.c) end
        local step, r = P(12), P(5.2)
        local base, col = yy + P(158), inner / 12
        for i, h in ipairs(hours) do
            local kind = Brief.kind(h.code)
            local wet = kind == "rain" or kind == "storm" or kind == "snow"
            any_wet = any_wet or wet
            local n = 2 + (hi > lo and floor((h.c - lo) / (hi - lo) * 8 + 0.5) or 3)
            local cx = left + floor((i - 0.5) * col)
            for q = 0, n - 1 do
                for v = -1, 1 do
                    bb:paintCircle(cx + v * step, base - q * step, r, Theme.ink, wet and r or P(1.4))
                end
            end
            if i % 2 == 1 then
                self:put(bb, Dashboard.degrees(h.c), "vt", 22, cx + P(3), base - n * step - P(20), 24, { align = "center" })
                self:put(bb, (Dashboard.clock(h.t, true):gsub(" [AP]M", "")), "vt", 22, cx, base + P(8), 24, { align = "center", color = GREY })
            end
        end
        yy = base + P(36)
        if any_wet then
            self:put(bb, "SOLID DOTS ARE RAIN OR SNOW", "vt", 22, left, yy, 24, { color = GREY })
            yy = yy + P(26)
        end
        yy = yy + P(8)
    end
    local sun, moon = Brief.sun(now), Dashboard.fullMoonWords(now)
    if sun then
        yy = self:rule(bb, left, yy, inner, "SUN", moon) + P(4)
        self:put(bb, "RISES " .. Dashboard.clock(sun.rise), "vt", 30, left, yy, 38)
        self:put(bb, "SETS " .. Dashboard.clock(sun.set), "vt", 30, left + inner, yy, 38, { align = "right" })
        yy = yy + P(38)
    end
    self:paintBook(bb, x, y, max(P(BOOK_MIN), min(P(BOOK_MAX), y + self.height - yy - P(18))))
end

-- What's on the calendar. The first one is what's next, so it's darker.
function Dashboard:paintEvents(bb, left, yy, inner, now, n, z)
    local P = function(v) return self:P(v) end
    local events = Brief.events(now, n)
    local tw = 0 -- the times share one column
    for _, e in ipairs(events) do
        local t = self:text((Dashboard.eventTimes(e, now)), "vt", z.event)
        tw = max(tw, t:getSize().w)
        t:free()
    end
    for _, e in ipairs(events) do
        local at, when = Dashboard.eventTimes(e, now)
        self:put(bb, at, "vt", z.event, left, yy, z.el)
        local rw = when ~= "" and self:put(bb, when, "vt", 22, left + inner, yy, z.el, { align = "right", color = GREY }) or 0
        self:put(bb, Theme.upper(e.title), "vt", z.event, left + tw + P(18), yy, z.el, { max_width = inner - tw - P(18) - rw - P(14) })
        yy = yy + P(z.el)
    end
    return yy
end

-- One article a day, with a button that turns it into a book. Tapping the rest shows your
-- whole reading list. Returns the y below it; with bb = nil it's only measured.
function Dashboard:paintRead(bb, left, yy, inner, read, z)
    local P = function(v) return self:P(v) end
    local top = yy
    local label = self.saving and "SAVING…" or read.path and "OPEN" or self.save_failed and "TRY AGAIN" or "SAVE AS BOOK"
    local t = self:text(label, "vt", 23)
    local w, h = t:getSize().w + 2 * P(12), P(42)
    local tw = inner - w - P(20)
    local lh = z.event + 1
    local th = self:wrap(nil, Theme.upper(read.title), "vt", z.event, lh, 2, 0, 0, tw)
    local row = max(h, th)
    yy = yy + P(RULE) + P(4)
    if bb then
        self:rule(bb, left, top, inner, read.total and "READING LIST" or "ONE GOOD READ",
            read.total and string.format("%d OF %d READ", read.count, read.total) or Theme.upper(read.source))
        self:wrap(bb, Theme.upper(read.title), "vt", z.event, lh, 2, left, yy + floor((row - th) / 2), tw)
        local bx, by = left + inner - w, yy + floor((row - h) / 2)
        Paint.notchedBorder(bb, bx, by, w, h, P(3), Theme.ink)
        t:paintTo(bb, bx + P(12), by + floor((h - t:getSize().h) / 2))
        self:target(bx - P(10), top, w + P(36), yy + row + P(10) - top, function() self:onRead(read) end)
        if read.total then
            self:target(left, top, tw, yy + row + P(10) - top, function()
                Reads.show(function(article) self:onRead(article) end, function() UIManager:setDirty(self, "ui") end)
            end)
        end
    end
    t:free()
    return yy + row + P(14)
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

-- One message. Returns the y below it; with bb = nil it's only measured.
function Dashboard:paintNeed(bb, left, yy, inner, m, now, z, hide)
    local P = function(n) return self:P(n) end
    local top = yy
    if bb then
        local aw = self:put(bb, Dashboard.ago(now - m.at), "vt", 22, left + inner, yy, z.wl, { align = "right", color = GREY })
        local ww = self:put(bb, Theme.upper(m.who), "vt", z.who, left, yy, z.wl, { max_width = inner * 0.66 })
        self:put(bb, Theme.upper(m.app), "vt", 22, left + ww + P(12), yy, z.wl + 3,
            { color = GREY, max_width = inner - ww - aw - P(34) })
    end
    yy = yy + P(z.wl + 2)
    local text = hide and "Tap to read" or m.text:gsub("%s+", " ")
    if text ~= "" then
        yy = yy + self:wrap(bb, text, "mono", z.text, z.tl, z.lines, left, yy, inner, hide and GREY or nil)
    end
    yy = yy + P(z.gap)
    if bb then self:target(left - P(SIDE), top - P(4), self.width, yy - top, function() self:open(m) end) end
    return yy
end

function Dashboard:paintFeed(bb, x, y, now)
    local P = function(n) return self:P(n) end
    local left, inner = x + P(SIDE), self.width - 2 * P(SIDE)
    local top, bottom = y + P(HEAD + 10), y + self.height
    local needs, read = Brief.needs(now), Brief.read(now)
    local hide = G_reader_settings:isTrue("pixel_dash_hide_text")
    local n, have = #needs.list, #Brief.events(now, 8)
    -- Old data says so, instead of pretending to be current
    local stale = now - needs.at > 15 * 60 and ("AS OF " .. (sameDay(needs.at, now) and "" or os.date("%a ", needs.at):upper())
        .. Dashboard.clock(needs.at)) or nil
    local quiet = needs.phone_at and needs.phone_at > 0 and now - needs.phone_at > Brief.PHONE_QUIET
    if needs.locked > 0 then stale = "CAN'T OPEN " .. needs.locked .. ". CONNECT YOUR PHONE AGAIN"
    elseif quiet then stale = "NO WORD FROM PHONE SINCE " .. os.date("%a", needs.phone_at):upper() end

    -- Nothing needs you: say so, large. (phone_at 0: calendar only, the phone isn't connected yet)
    local head = needs.phone_at == 0 and (have > 0 and "COMING UP" or "NOTHING PLANNED") or "NOTHING NEEDS YOU"
    local waits = needs.phone_at ~= 0 and needs.waiting > 0
        and (needs.waiting == 1 and "1 OTHER CAN WAIT" or needs.waiting .. " OTHERS CAN WAIT") or nil
    if n == 0 and waits then waits = needs.waiting == 1 and "1 CAN WAIT" or needs.waiting .. " CAN WAIT" end

    -- The largest size at which everything fits, with the book at its smallest
    local function height(z, events)
        local h = P(RULE + 6)
        if n == 0 then h = h + P(84) end
        for _, m in ipairs(needs.list) do h = self:paintNeed(nil, 0, h, inner, m, now, z, hide) end
        if events > 0 then h = h + P(RULE + 4 + z.el * events + 12) end
        if read then h = self:paintRead(nil, 0, h, inner, read, z) end
        return h
    end
    local room = bottom - top - P(BOOK_MIN)
    local events, z, used = min(3, have)
    for i = n == 0 and have > 0 and 2 or 1, #SIZES do
        z = SIZES[i]
        used = height(z, events)
        if used <= room then break end
    end
    if used > room then -- even the smallest: shorten the longest messages first
        z = setmetatable({}, { __index = z })
        while used > room and z.lines > 1 do
            z.lines = z.lines - 1
            used = height(z, events)
        end
    end
    while used > room and events > 1 do
        events = events - 1
        used = height(z, events)
    end
    while n == 0 and events < have and used + P(z.el) < room - P(BOOK_MAX - BOOK_MIN) do
        events = events + 1
        used = height(z, events)
    end
    -- What's left goes to the book, and the last bit of it to the space between the parts
    local book = min(P(self.book and BOOK_MAX or BOOK_MIN), P(BOOK_MIN) + max(0, room - used))
    local air = floor(max(0, bottom - top - used - book) / ((events > 0 and 1 or 0) + (read and 1 or 0) + 1))
    self:paintBook(bb, x, y, book)

    local yy = self:rule(bb, left, top, inner, n > 0 and (needs.total > n and needs.total .. " NEED YOU" or "NEEDS YOU")
        or needs.phone_at ~= 0 and "MESSAGES" or nil, stale or waits) + P(6)
    if n == 0 then
        self:put(bb, head, "vt", 74, left - P(2), yy, 68)
        yy = yy + P(84)
    end
    for _, m in ipairs(needs.list) do yy = self:paintNeed(bb, left, yy, inner, m, now, z, hide) end
    if events > 0 then
        yy = yy + air
        local first = Brief.events(now, 1)[1]
        yy = self:rule(bb, left, yy, inner, (first.start <= now or sameDay(first.start, now)) and "TODAY" or "NEXT") + P(4)
        yy = self:paintEvents(bb, left, yy, inner, now, events, z) + P(12)
    end
    if read then self:paintRead(bb, left, yy + air, inner, read, z) end
end

-- The book you're in, at the bottom: its cover, title and how far you are. At h = 98 it's
-- a bar; with more room the cover and the title grow.
function Dashboard:paintBook(bb, x, y, h)
    local P = function(n) return self:P(n) end
    if not self.book then h = P(70) end
    local by = y + self.height - h
    bb:paintRect(x, by, self.width, h, Theme.ink)
    local book, left, right = self.book, x + P(SIDE), x + self.width - P(SIDE)
    left = left + P(3) -- the cover's frame ends on the margin
    local pad, foot = P(16), y + self.height - P(16)
    local art = book and self:cover(h - 2 * pad - 2 * P(3))
    if art then
        local aw, ah = art:getWidth(), art:getHeight()
        local ay = by + floor((h - ah) / 2)
        bb:paintRect(left - P(3), ay - P(3), aw + 2 * P(3), ah + 2 * P(3), Theme.paper)
        bb:blitFrom(art, left, ay, 0, 0, aw, ah)
        left = left + aw + P(24)
    end
    local lw = self:put(bb, "LIBRARY", "vt", 28, right, book and foot - P(28) or by, book and 28 or 70, { align = "right", color = PALE })
    local big = h >= P(170)
    if not book then
        self:put(bb, "▶ READ", "vt", 40, left, by, 70, { color = Theme.paper })
    else
        -- How far you are: one dot for every twentieth
        if book.percent then
            local step, cy = min(P(10), floor((right - left - lw - P(76)) / 20)), foot - P(14)
            for i = 0, 19 do
                bb:paintCircle(left + P(4) + i * step, cy, i < floor(book.percent * 20 + 0.5) and floor(step * 0.4) or P(1.5), Theme.paper)
            end
            self:put(bb, floor(book.percent * 100 + 0.5) .. "%", "vt", 24, left + 20 * step + P(10), foot - P(28), 28, { color = Theme.paper })
        end
        if big then
            local yy, tw, floor_y = by + pad, right - left, foot - P(28 + 12)
            self:put(bb, "▶ CONTINUE", "vt", 24, left, yy, 26, { color = PALE })
            yy = yy + P(32)
            if book.where and h >= P(210) then
                floor_y = floor_y - P(24)
                self:put(bb, book.where, "vt", 24, left, floor_y, 26, { color = Theme.paper, max_width = tw })
            end
            if book.by ~= "" then floor_y = floor_y - P(38) end
            -- The largest title that keeps its words whole
            local size, th
            for _, v in ipairs{ 72, 60, 50, 42, 34 } do
                size = v
                local longest = 0
                for word in book.title:gmatch("%S+") do
                    local t = self:text(word, "vt", v)
                    longest = max(longest, t:getSize().w)
                    t:free()
                end
                th = self:wrap(nil, book.title, "vt", v, v, 9, 0, 0, tw)
                if longest <= tw and th <= floor_y - yy then break end
            end
            yy = yy + self:wrap(bb, book.title, "vt", size, size, max(1, floor((floor_y - yy) / P(size))), left, yy, tw, Theme.paper, Theme.ink)
            if book.by ~= "" then self:put(bb, book.by, "vt", 24, left, yy + P(6), 26, { color = PALE, max_width = tw }) end
        else
            self:put(bb, "▶ " .. book.title, "vt", 36, left, by + P(14), 36, { color = Theme.paper, max_width = right - left })
        end
    end
    self:target(x, by, self.width, h, function() self:goOn() end)
    self:target(right - lw - P(24), y + self.height - P(62), lw + P(50), P(62), function() self:goLibrary() end)
end

---------------------------------------------------------------------------
-- One message, opened
---------------------------------------------------------------------------

function Dashboard:paintMessage(bb, x, y, now)
    local P = function(n) return self:P(n) end
    local m = self.opened
    local left, inner = x + P(SIDE), self.width - 2 * P(SIDE)
    local yy = self:rule(bb, left, y + P(HEAD + 10), inner, Theme.upper(m.app), (Dashboard.ago(now - m.at):gsub("^(%d.*)$", "%1 AGO"))) + P(8)
    self:put(bb, Theme.upper(m.who), "vt", 72, left - P(2), yy, 68, { max_width = inner })
    yy = yy + P(80)
    local bar = y + self.height - P(BOOK_MIN)
    self:paintBook(bb, x, y, P(BOOK_MIN))
    local bw, bh, by = floor((inner - P(14)) / 2), P(64), bar - P(64 + 22)
    -- As large as it can be read whole
    local room = by - P(48) - yy
    for i, z in ipairs{ { 28, 42 }, { 24, 36 }, { 21, 31 }, { 18, 26 } } do
        if i == 4 or self:wrap(nil, m.text, "mono", z[1], z[2], 99, 0, 0, inner) <= room then
            self:wrap(bb, m.text, "mono", z[1], z[2], max(1, floor(room / P(z[2]))), left, yy, inner)
            break
        end
    end
    self:put(bb, "TO REPLY, USE YOUR PHONE", "vt", 24, left, by - P(38), 28, { color = GREY })
    Paint.notchedFill(bb, left, by, bw, bh, Theme.ink, P(5))
    self:put(bb, "DONE", "vt", 30, left + floor(bw / 2), by, 64, { color = Theme.paper, align = "center" })
    self:target(left, by, bw, bh, function() Brief.hide(m.id); self:open(nil) end)
    local x2, remind = left + bw + P(14), Brief.remindTime(now)
    Paint.notchedBorder(bb, x2, by, bw, bh, P(3), Theme.ink)
    self:put(bb, "REMIND ME AT " .. Dashboard.clock(remind, true), "vt", 26, x2 + floor(bw / 2), by, 64, { align = "center", max_width = bw - P(12) })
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
    Brief.markSeen()
    Brief.refresh(function()
        if not Dashboard.instance then return end
        UIManager:setDirty(Dashboard.instance, "ui")
        Brief.markSeen()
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
