--[[--
The dashboard: what you see when you press power, before the book.

    9:42            (mountains under the sky as it is now, in dots)
    WED 23 DEC                          (sun) 41°  (rain) 2 PM
    +------------------------------------------------+
    | (bell) 2 NEED YOU                  14 CAN WAIT |
    | [logo] MAYA                             12 MIN |
    |        Can you call me before 11?              |
    +------------------------------------------------+
    +-----------------------++-----------------------+
    | (calendar) TODAY      || (page) READING LIST   |
    | DENTIST               || SPECIES HAVE BLURRY   |
    | 11:00  IN 1 H 18      || BOUNDARIES   [SAVE]   |
    +-----------------------++-----------------------+
    ▓[cover]  MOBY DICK
    ▓         ●●●●●●·········· 38%             (shelf)

Every subject has its own box. Text always has the same small size: more room means
more lines of a message, and what's left goes to the book. If not all messages fit, a
tap on the bell's line shows them all.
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
local Glyphs = require("pixel/glyphs")
local InputContainer = require("ui/widget/container/inputcontainer")
local Paint = require("pixel/paint")
local Reads = require("pixel/reads")
local RenderImage = require("ui/renderimage")
local Scene = require("pixel/scene")
local TextBoxWidget = require("ui/widget/textboxwidget")
local TextWidget = require("ui/widget/textwidget")
local Theme = require("pixel/theme")
local UIManager = require("ui/uimanager")
local Watch = require("pixel/watch")
local logger = require("logger")
local Screen = Device.screen

local floor, max, min = math.floor, math.max, math.min
local DESIGN_W = 618
local GREY = Theme.muted
local PALE = Blitbuffer.Color8(0xBB) -- second-rank text on black
local SIDE = 18      -- margin left and right
local ART = 86       -- height of the panorama
local HEAD = 118     -- the panorama and the line of words under it
local RULE = 26      -- a line of words
local GAP = 10       -- between the areas
local PAD = 13       -- inside an area
local BOOK_MIN, BOOK_MAX = 92, 400 -- height of the book at the bottom
local ICON = 22      -- an icon, 11 cells of 2

-- Messages always have the same small size, however few there are.
local TILE = 38                   -- the app's logo
local WHO, WHO_LH = 28, 25        -- who wrote
local TEXT, TEXT_LH = 18, 24      -- what they wrote
local BETWEEN = 15                -- between two messages
local LINES = 8                   -- of one message; a tap shows all of it
local EVENT, EVENT_LH = 25, 23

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

--- What's about to change, and its icon: "2 PM", "rain". Or nil.
function Dashboard.changeWords(w, now)
    if w.change then
        local at = Dashboard.clock(w.change.t, true)
        if w.change.stops then return "UNTIL " .. at, w.kind end
        return at, w.change.kind
    end
    local moon = w.night and (w.kind == "clear" or w.kind == "partly") and Dashboard.fullMoonWords(now)
    if moon then return moon, "dot" end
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
        Brief.stillOpen()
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

-- An icon in a line box of lh design px, like put(). Returns the width painted.
function Dashboard:icon(bb, name, x, y, lh, opts)
    opts = opts or {}
    local cell = self:P(opts.cell or ICON / 11)
    local cw, ch = Glyphs.size(name)
    if opts.align == "right" then x = x - cw * cell elseif opts.align == "center" then x = x - floor(cw * cell / 2) end
    Glyphs.paint(bb, name, x, y + floor((self:P(lh) - ch * cell) / 2), cell, opts.color or Theme.ink)
    return cw * cell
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
        if not self.failed then Watch.count("dash_failed") end
        self.failed = true
    end
    if self.woken then
        Watch.took("dash_time", Watch.since(self.woken))
        self.woken = nil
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
    self:put(bb, Dashboard.clock(now), "vt", 88, x + P(SIDE - 3), y + P(4), 70, { color = sky.night and Theme.paper or Theme.ink })

    local d, wy, right = os.date("*t", now), y + P(ART + 4), x + self.width - P(SIDE)
    self:put(bb, string.format("%s %d %s", DAYS[d.wday], d.day, MONTHS[d.month]), "vt", 25, x + P(SIDE), wy, 26)
    if not Brief.getPlace() then
        self:put(bb, "SET MY TOWN", "vt", 25, right, wy, 26, { align = "right" })
    elseif weather then
        -- From right to left: what's about to change, then what it is now
        local words, icon = Dashboard.changeWords(weather, now)
        if words then
            right = right - self:put(bb, words, "vt", 25, right, wy, 26, { align = "right" }) - P(7)
            right = right - self:icon(bb, icon, right, wy, RULE, { align = "right" }) - P(20)
        end
        right = right - self:put(bb, Dashboard.degrees(weather.c), "vt", 25, right, wy, 26, { align = "right" }) - P(7)
        self:icon(bb, weather.night and (weather.kind == "clear" or weather.kind == "partly") and "moon" or weather.kind, right, wy, RULE, { align = "right" })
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

-- One of the page's areas: a box with an icon and a few words on top. Returns the y below those.
function Dashboard:area(bb, x, y, w, h, icon, left, right)
    local P = function(n) return self:P(n) end
    local lx, rx, ty = x + P(PAD), x + w - P(PAD), y + P(PAD - 4)
    local line, notch = P(2), P(4)
    Paint.notchedBorder(bb, x, y, w, h, line, Theme.ink, notch)
    for _, cx in ipairs{ x + line, x + w - notch } do -- close the corners
        for _, cy in ipairs{ y + line, y + h - notch } do bb:paintRect(cx, cy, notch - line, notch - line, Theme.ink) end
    end
    lx = lx + self:icon(bb, icon, lx, ty, RULE) + P(9)
    local lw = left and left ~= "" and self:put(bb, left, "vt", 25, lx, ty, RULE) or 0
    if right and right ~= "" then
        self:put(bb, right, "vt", 22, rx, ty, RULE, { align = "right", color = GREY, max_width = rx - lx - lw - P(12) })
    end
    return y + P(PAD + RULE + 5)
end
local AREA = 2 * PAD + RULE + 5 -- the height an area adds to what's in it

-- What's on the calendar: the title, and under it when. Returns its height; bb = nil only measures.
function Dashboard:paintEvents(bb, x, yy, w, now, events)
    local P = function(v) return self:P(v) end
    for i, e in ipairs(events) do
        local at, when = Dashboard.eventTimes(e, now)
        self:put(bb, Theme.upper(e.title), "vt", EVENT, x, yy, EVENT_LH, { max_width = w })
        local aw = self:put(bb, at, "vt", 22, x, yy + P(EVENT_LH - 1), 21, { color = GREY })
        if when ~= "" then
            self:put(bb, when, "vt", 22, x + aw + P(14), yy + P(EVENT_LH - 1), 21, { color = GREY })
        end
        yy = yy + P(EVENT_LH + 20 + 7)
    end
end
function Dashboard:eventsHeight(n) return n > 0 and self:P(EVENT_LH + 20) * n + self:P(7) * (n - 1) or 0 end

-- One article a day, with a button that turns it into a book. Tapping the rest shows your
-- whole reading list. h: the room there is.
function Dashboard:paintRead(bb, x, yy, w, h, read)
    local P = function(v) return self:P(v) end
    local label = self.saving and "SAVING…" or read.path and "READ" or self.save_failed and "TRY AGAIN" or "SAVE"
    local bh = P(36)
    local lines = max(1, floor((h - bh - P(9)) / P(EVENT_LH)))
    self:wrap(bb, Theme.upper(read.title), "vt", EVENT, EVENT_LH, lines, x, yy, w)
    local t = self:text(label, "vt", 24)
    local iw = P(ICON)
    local bw, by = iw + t:getSize().w + P(12 + 9 + 12), yy + h - bh
    Paint.notchedFill(bb, x, by, bw, bh, Theme.ink, P(4))
    self:icon(bb, read.path and "open" or "save", x + P(12), by, 36, { color = Theme.paper })
    t:free()
    self:put(bb, label, "vt", 24, x + P(12 + 9) + iw, by, 36, { color = Theme.paper })
    if read.total then
        self:target(x - P(PAD), yy - P(RULE + PAD), w + 2 * P(PAD), h + P(RULE + 2 * PAD), function()
            Reads.show(function(article) self:onRead(article) end, function() UIManager:setDirty(self, "ui") end)
        end)
    end
    self:target(x - P(PAD), by - P(8), bw + P(PAD + 14), bh + P(8 + PAD), function() self:onRead(read) end)
end
function Dashboard:readHeight(read, w, lines)
    return self:wrap(nil, Theme.upper(read.title), "vt", EVENT, EVENT_LH, lines, 0, 0, w) + self:P(9 + 36)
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

-- Several messages in a row, or a subject and its email, stay apart
local function oneLine(m, hide)
    return hide and "Tap to read" or (m.text:gsub("%s*\n%s*", " · "):gsub("%s+", " "))
end

--- How many lines a message takes in full.
function Dashboard:needLines(m, w, hide)
    local text = oneLine(m, hide)
    if text == "" then return 0 end
    local one = self:wrap(nil, "A\nA", "mono", TEXT, TEXT_LH, 2, 0, 0, w) - self:wrap(nil, "A", "mono", TEXT, TEXT_LH, 1, 0, 0, w)
    return floor(self:wrap(nil, text, "mono", TEXT, TEXT_LH, 99, 0, 0, w) / one + 0.5), one
end

-- One message: the app's logo, who, how long ago, and what.
function Dashboard:paintNeed(bb, x, yy, w, h, m, now, lines, hide)
    local P = function(n) return self:P(n) end
    local tx = x + P(TILE + 12)
    local tw = x + w - tx
    local logo = Glyphs.logo(m.icon)
    Paint.notchedFill(bb, x, yy, P(TILE), P(TILE), Theme.ink, P(4))
    if logo then
        local size = P(24)
        local at = floor((P(TILE) - size) / 2)
        Glyphs.paintLogo(bb, logo, x + at, yy + at, size, Theme.paper)
    else
        self:icon(bb, Glyphs.kind(m.app), x + floor(P(TILE) / 2), yy, TILE, { color = Theme.paper, align = "center" })
    end
    local aw = self:put(bb, Dashboard.ago(now - m.at), "vt", 22, x + w, yy, WHO_LH, { align = "right", color = GREY })
    self:put(bb, Theme.upper(m.who), "vt", WHO, tx, yy - P(2), WHO_LH, { max_width = tw - aw - P(12) })
    if lines > 0 then
        self:wrap(bb, oneLine(m, hide), "mono", TEXT, TEXT_LH, lines, tx, yy + P(WHO_LH), tw, hide and GREY or nil)
    end
    self:target(x - P(PAD), yy - P(BETWEEN / 2), w + 2 * P(PAD), h + P(BETWEEN), function() self:open(m) end)
end

function Dashboard:paintFeed(bb, x, y, now)
    local P = function(n) return self:P(n) end
    local left, inner = x + P(SIDE), self.width - 2 * P(SIDE)
    local top, bottom = y + P(HEAD + 4), y + self.height
    local needs, read = Brief.needs(now), Brief.read(now)
    local hide = G_reader_settings:isTrue("pixel_dash_hide_text")
    local n, have = #needs.list, #Brief.events(now, 8)
    -- Old data says so, instead of pretending to be current
    local note = now - needs.at > 15 * 60 and ("AS OF " .. (sameDay(needs.at, now) and "" or os.date("%a ", needs.at):upper())
        .. Dashboard.clock(needs.at)) or nil
    local quiet = needs.phone_at and needs.phone_at > 0 and now - needs.phone_at > Brief.PHONE_QUIET
    if needs.locked > 0 then note = "CAN'T OPEN " .. needs.locked .. ". CONNECT YOUR PHONE AGAIN"
    elseif quiet then note = "NO WORD FROM PHONE SINCE " .. os.date("%a", needs.phone_at):upper()
    elseif not note and needs.phone_at ~= 0 and needs.waiting > 0 then note = needs.waiting .. " CAN WAIT" end

    -- Messages: all of them if they fit, each with as many lines as there's room for
    local tw = inner - 2 * P(PAD)
    local full, lines, one, count = {}, {}, P(TEXT_LH), n
    for i, m in ipairs(needs.list) do
        local h
        full[i], h = self:needLines(m, tw - P(TILE + 12), hide)
        one = h or one
        lines[i] = min(full[i], LINES)
    end
    local function needHeight(i) return max(P(TILE), P(WHO_LH) + lines[i] * one) end
    local function messages()
        if n == 0 then return P(AREA - RULE - 5 + 24) end -- one calm line
        local h = P(AREA) + P(BETWEEN) * (count - 1)
        for i = 1, count do h = h + needHeight(i) end
        return h
    end

    -- Under them, side by side: the calendar and the article
    local list = Brief.events(now, n == 0 and 5 or 3)
    local cw = read and #list > 0 and floor((inner - P(GAP)) / 2) or inner
    local function pair(rows, title)
        if not read and #list == 0 then return 0 end
        return P(AREA) + max(self:eventsHeight(min(rows, #list)), read and self:readHeight(read, cw - 2 * P(PAD), title) or 0)
    end

    local alone = self.all and n > 0
    local gap = P(GAP)
    local room = bottom - top - P(BOOK_MIN) - gap
    local rows, title = #list, 4
    local function used() return messages() + (alone and 0 or gap + pair(rows, title)) end
    -- Too much? First the longest texts give up lines, then the calendar a row, then
    -- the older messages keep a single line, and only then some wait behind "MORE"
    local function shorten(to)
        for at = LINES - 1, to, -1 do
            for i = n, 1, -1 do
                if used() <= room then return end
                lines[i] = min(lines[i], at)
            end
        end
    end
    shorten(3)
    if used() > room then rows, title = min(rows, 2), 2 end
    shorten(1)
    while used() > room and count > 1 do count = count - 1 end
    -- What that leaves goes back to the newest
    for i = 1, count do
        while lines[i] < min(full[i], LINES) do
            lines[i] = lines[i] + 1
            if used() > room then lines[i] = lines[i] - 1; break end
        end
    end

    -- What's left goes to the book
    local book = min(P(self.book and BOOK_MAX or BOOK_MIN), P(BOOK_MIN) + max(0, room - used()))
    self:paintBook(bb, x, y, book)
    local spare = max(0, bottom - top - gap - book - used())

    local h = messages()
    if n == 0 then
        local words = needs.phone_at == 0 and "NO MESSAGES YET" or "NOTHING NEEDS YOU"
        self:area(bb, left, top, inner, h, "bell", words, note)
    else
        local head = needs.total == 1 and "1 NEEDS YOU" or needs.total .. " NEED YOU"
        local yy = self:area(bb, left, top, inner, h, "bell", head, count < needs.total and "+" .. needs.total - count .. " MORE" or alone and "SHOW LESS" or note)
        for i = 1, count do
            if i > 1 then
                local dot = max(1, P(1))
                for cx = left + P(PAD + TILE + 12) + dot, left + inner - P(PAD) - dot, P(6) do
                    bb:paintCircle(cx, yy - floor(P(BETWEEN) / 2) - P(1), dot, GREY)
                end
            end
            self:paintNeed(bb, left + P(PAD), yy, tw, needHeight(i), needs.list[i], now, lines[i], hide)
            yy = yy + needHeight(i) + P(BETWEEN)
        end
        if alone or count < n then
            self:target(left, top, inner, P(PAD + RULE), function()
                self.all = not self.all
                UIManager:setDirty(self, "ui")
            end)
        end
    end
    if alone then return end
    local yy, ph = top + h + gap, pair(rows, title) + spare
    if #list > 0 then
        local first = list[1]
        local soon = first.start <= now or sameDay(first.start, now)
        local ey = self:area(bb, left, yy, cw, ph, "calendar", soon and "TODAY" or "NEXT")
        local shown = {}
        for i = 1, min(rows, #list) do shown[i] = list[i] end
        self:paintEvents(bb, left + P(PAD), ey, cw - 2 * P(PAD), now, shown)
    end
    if read then
        local rx = left + inner - cw
        local ry = self:area(bb, rx, yy, cw, ph, "article", read.total and "READING LIST" or "GOOD READ",
            read.total and read.count .. "/" .. read.total or nil)
        self:paintRead(bb, rx + P(PAD), ry, cw - 2 * P(PAD), ph - P(AREA), read)
    end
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
    local lw = self:icon(bb, "shelf", right, book and foot - P(33) or by, book and 33 or 70, { align = "right", color = Theme.paper, cell = 3 })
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
    local yy, tile = y + P(HEAD + 12), 52
    Paint.notchedFill(bb, left, yy, P(tile), P(tile), Theme.ink, P(5))
    local logo, size = Glyphs.logo(m.icon), P(36)
    if logo then
        Glyphs.paintLogo(bb, logo, left + floor((P(tile) - size) / 2), yy + floor((P(tile) - size) / 2), size, Theme.paper)
    else
        self:icon(bb, Glyphs.kind(m.app), left + floor(P(tile) / 2), yy, tile, { color = Theme.paper, align = "center", cell = 3 })
    end
    local tx = left + P(tile + 14)
    self:put(bb, Theme.upper(m.who), "vt", 36, tx, yy - P(1), 32, { max_width = left + inner - tx })
    self:put(bb, Theme.upper(m.app) .. ", " .. (Dashboard.ago(now - m.at):gsub("^(%d.*)$", "%1 AGO")), "vt", 23, tx, yy + P(30), 24, { color = GREY, max_width = left + inner - tx })
    yy = yy + P(tile + 18)
    local bar = y + self.height - P(BOOK_MIN)
    self:paintBook(bb, x, y, P(BOOK_MIN))
    local bw, bh, by = floor((inner - P(14)) / 2), P(64), bar - P(64 + 22)
    -- As large as it can be read whole
    local room = by - P(48) - yy
    for i, z in ipairs{ { 22, 32 }, { 20, 29 }, { 18, 26 }, { 17, 24 } } do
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
    local woken = Watch.now()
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
        Watch.count("dash_failed")
        if rotation then Screen:setRotationMode(rotation) end
        return
    end
    Dashboard.instance = dash
    dash.woken = woken
    Watch.count("dash")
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
