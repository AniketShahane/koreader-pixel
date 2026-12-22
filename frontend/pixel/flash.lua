--[[--
Screen flashes: when the e-ink does a black "flashing" refresh.

E-ink keeps faint traces of earlier pictures (ghosting), and the fast refresh the
halftone dots use leaves specks. A flashing refresh (the whole area goes black,
then the new picture) wipes all of that, but it's jarring. Stock KOReader flashes
every 6th page, and the halftone transitions flashed after every animation.

Settings > Pixel theme > Screen flashes picks one of these styles:

* classic  Like before: flash after every dot animation, and every 6th page.
* never    (A) Never flash. After the dots, the page is redrawn with the
           ghost-free REAGL waveform (Paperwhite 12 and other REAGL Kindles).
* smart    (B) Like "never", but a ghost budget counts speck-prone drawing.
           When it's high, one flash is saved for a moment the screen changes
           anyway (opening a book, a new chapter, waking up). Very high: the
           next big refresh flashes.
* moments  (C) Flash only when opening a book, at a new chapter, and on wake.
* white    (D) The dots fade to blank white paper, then the page draws cleanly.
* soft     (E) The dots use the slower DU waveform, which leaves almost no
           specks, then a REAGL redraw.
* wiper    (F, default) After the dots, a black bar sweeps left to right. The
           strip behind the bar gets the flashing clean-up, so the page ends
           perfectly clean without the whole screen going black at once.

Only refreshes that would flash are changed. A refresh you ask for (the full
refresh gesture, rotating the screen) still flashes.
]]

local Blitbuffer = require("ffi/blitbuffer")
local Device = require("device")
local logger = require("logger")
local time = require("ui/time")
local Screen = Device.screen
local min, max, floor = math.min, math.max, math.floor

local Flash = {
    installed = false,
    DEFAULT = "wiper",
    STYLES = { "wiper", "smart", "never", "moments", "white", "soft", "classic" },
    score = 0,              -- ghost budget (1 = one full-screen dot animation)
    NATURAL_SCORE = 4,      -- smart: flash at the next natural moment from here
    FORCE_SCORE = 12,       -- smart: flash at the next big refresh from here
    flash_next = nil,       -- time a natural flash was asked for
    FLASH_NEXT_S = 10,
}

function Flash.mode()
    local m = G_reader_settings and G_reader_settings:readSetting("pixel_flash_mode")
    for _, s in ipairs(Flash.STYLES) do
        if s == m then return m end
    end
    return Flash.DEFAULT
end

--- How the dot animation draws and cleans up: "flash" | "reagl" | "white" | "soft" | "wiper".
function Flash.dotStyle()
    local m = Flash.mode()
    if m == "classic" then return "flash" end
    if m == "white" or m == "soft" or m == "wiper" then return m end
    return "reagl"
end

---------------------------------------------------------------------------
-- Natural moments: the screen changes completely anyway.
---------------------------------------------------------------------------

function Flash.natural(why)
    local m = Flash.mode()
    if m == "moments" or (m == "smart" and Flash.score >= Flash.NATURAL_SCORE) then
        logger.dbg("Pixel flash: natural moment", why, "score", Flash.score)
        Flash.flash_next = time.now()
    end
end

---------------------------------------------------------------------------
-- The wiper bar (F)
---------------------------------------------------------------------------

--- Sweep a black bar left to right over the area. `new` is the final picture of
--- the area (8-bit copy). Each strip behind the bar gets a flashing refresh, so
--- the flash only ever shows inside the moving bar.
function Flash.wipe(x, y, w, h, new)
    local ffiUtil = require("ffi/util")
    local steps = 10
    local sw = max(8, floor(w / steps + 0.5))
    local prev
    local sx = x
    while sx < x + w do
        local cw = min(sw, x + w - sx)
        Screen.bb:paintRect(sx, y, cw, h, Blitbuffer.COLOR_BLACK)
        Screen:refreshA2(sx, y, cw, h)
        if prev then
            Screen.bb:blitFrom(new, prev.x, y, prev.x - x, 0, prev.w, h)
            Screen:refreshFlashUI(prev.x, y, prev.w, h)
        end
        prev = { x = sx, w = cw }
        sx = sx + cw
        ffiUtil.usleep(40000)
    end
    if prev then
        Screen.bb:blitFrom(new, prev.x, y, prev.x - x, 0, prev.w, h)
        Screen:refreshFlashUI(prev.x, y, prev.w, h)
    end
end

--- White wipe (D): blank the area to white paper with the fast DU waveform.
function Flash.blank(x, y, w, h)
    Screen.bb:paintRect(x, y, w, h, Blitbuffer.COLOR_WHITE)
    Screen:refreshFast(x, y, w, h)
    Screen:refreshWaitForLast()
end

---------------------------------------------------------------------------
-- Choosing the final refresh (called on every repaint, after any dots played)
---------------------------------------------------------------------------

local function isFlashing(mode)
    return mode == "full" or mode:find("flash") ~= nil
end

local function promote(stack)
    for _, r in ipairs(stack) do r.mode = "full" end
    Flash.score = 0
    Flash.flash_next = nil
end

--- stack: UIManager's refresh queue. played: dots were shown, over `frac` of the
--- screen, drawn in `style`.
function Flash.finish(stack, played, frac, style)
    local m = Flash.mode()
    if m == "classic" then
        -- The dots leave specks; a flashing refresh of the same area wipes them.
        if played then
            for _, r in ipairs(stack) do
                if not isFlashing(r.mode) then r.mode = "flashui" end
            end
        end
        return
    end

    local sw, sh = Screen:getWidth(), Screen:getHeight()
    local area, flashing = 0, false
    for _, r in ipairs(stack) do
        area = area + r.region.w * r.region.h
        if isFlashing(r.mode) then flashing = true end
    end
    area = min(1, area / (sw * sh))
    local big = area >= 0.5

    if Flash.flash_next and time.to_s(time.now() - Flash.flash_next) > Flash.FLASH_NEXT_S then
        Flash.flash_next = nil
    end

    if flashing and big then
        -- A flash someone asked for (full refresh gesture, rotation): it cleans everything.
        Flash.score = 0
        Flash.flash_next = nil
        return
    end
    if big and (Flash.flash_next or (m == "smart" and Flash.score >= Flash.FORCE_SCORE)) then
        logger.dbg("Pixel flash: one cleaning flash, score", Flash.score)
        promote(stack)
        return
    end

    if played then
        for _, r in ipairs(stack) do
            -- wiper: the area is already clean, a plain refresh is enough.
            -- everything else: REAGL ("partial" on REAGL Kindles) redraws without a flash.
            r.mode = (style == "wiper") and "ui" or "partial"
        end
        local weight = (style == "soft" and 0.4) or (style == "white" and 0.3)
            or (style == "wiper" and 0) or 1
        Flash.score = Flash.score + (frac or area) * weight
    elseif big then
        Flash.score = Flash.score + 0.03 * area
    end
end

---------------------------------------------------------------------------
-- Hooks
---------------------------------------------------------------------------

function Flash.install()
    if Flash.installed then return end
    Flash.installed = true
    local UIManager = require("ui/uimanager")

    -- No flashing UI refreshes, and no "flash every 6th page", unless classic.
    local orig_refresh = UIManager._refresh
    function UIManager:_refresh(mode, region, dither)
        if mode and Flash.mode() ~= "classic" then
            if mode == "flashui" then mode = "ui"
            elseif mode == "flashpartial" then mode = "partial" end
            if mode == "partial" then self.refresh_counted = true end
        end
        return orig_refresh(self, mode, region, dither)
    end

    -- Natural moments
    local ReaderUI = require("apps/reader/readerui")
    local orig_open = ReaderUI.showReader
    function ReaderUI:showReader(...)
        Flash.natural("open book")
        return orig_open(self, ...)
    end
    local orig_close = UIManager.close
    function UIManager:close(widget, ...)
        if type(widget) == "table" and widget.name == "ScreenSaver" then Flash.natural("wake") end
        return orig_close(self, widget, ...)
    end
    local ReaderToc = require("apps/reader/modules/readertoc")
    local orig_pu = ReaderToc.onPageUpdate
    function ReaderToc:onPageUpdate(pageno, ...)
        local ok, start = pcall(self.isChapterStart, self, pageno)
        if ok and start then Flash.natural("chapter") end
        if orig_pu then return orig_pu(self, pageno, ...) end
    end
end

return Flash
