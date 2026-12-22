--[[--
Screen flashes: keep the halftone dots, keep the screen clean, no black page.

Why e-ink needs flashes at all: only the GC16 waveform drives a pixel all the
way through black and white to its new grey, which is what removes ghosting
(the faint trace of what was there before). Non-flashing waveforms (REAGL,
GL16, AUTO) only nudge pixels; and the fast a2 waveform the halftone dots use
leaves the most residue. Turning every flash into REAGL (the previous version)
let ghosting pile up on every screen.

What a "flash" really is: GC16 sent as a FULL update, which drives every pixel
of the area, so the whole area goes black. Sent as a PARTIAL update, the
driver only drives the pixels that changed since the last refresh (KOReader's
own notes on MTK call this "GC16_PARTIAL, i.e., a flash of every changed
pixel"). So the clean-up still happens, but only where something changed: the
dots that are resolving, the letters of the old and new page. White paper and
anything that stays put doesn't blink, so the page never goes black.

So this module works at the bottom of the stack: the screen's flashing
refresh functions (refreshFullImp, refreshFlashUIImp, refreshFlashPartialImp)
send GC16 as a partial update instead. Every caller (every 6th page, opening
books, menus, popups, the sleep screen, after the halftone dots) keeps its
clean-up, minus the black page.

Settings > Pixel theme > Screen flashes (pixel_flash_style):
* changed  (default) Clean only the pixels that changed (GC16 partial).
* never    No clean-up flashes at all (REAGL). Ghosting builds up.
* classic  KOReader's normal black flashes.
The full refresh gesture always does a real full flash.
]]

local Device = require("device")
local logger = require("logger")
local time = require("ui/time")
local Screen = Device.screen

local Flash = {
    installed = false,
    DEFAULT = "changed",
    STYLES = { "changed", "never", "classic" },
    user_full_until = nil,
}

function Flash.mode()
    local m = G_reader_settings and G_reader_settings:readSetting("pixel_flash_style")
    for _, s in ipairs(Flash.STYLES) do
        if s == m then return m end
    end
    return Flash.DEFAULT
end

-- A real full flash is let through for classic, and for the refresh gesture.
local function realFlashAllowed()
    if Flash.mode() == "classic" then return true end
    return Flash.user_full_until ~= nil and time.now() < Flash.user_full_until
end

--- Called on every repaint, after any dots played (see transition.lua).
--- After the dots the area must be cleaned: ask for a flash, which the screen
--- turns into "clean what changed" (or REAGL for never).
function Flash.finish(stack, played)
    if not played then return end
    for _, r in ipairs(stack) do
        if Flash.mode() == "classic" then
            if r.mode ~= "full" and not r.mode:find("flash") then r.mode = "flashui" end
        elseif Flash.mode() == "never" then
            r.mode = "partial"
        else
            r.mode = "full"
        end
    end
end

function Flash.install()
    if Flash.installed then return end
    Flash.installed = true

    -- GC16 sent as a partial update: only changed pixels are driven.
    local gc16 = Screen.waveform_full
    local function cleanChanged(self, x, y, w, h, dither)
        if gc16 and self.mech_refresh then
            return self:mech_refresh(false, gc16, x, y, w, h, dither)
        end
        return Screen.refreshPartialImp(self, x, y, w, h, dither)
    end
    local calm = { -- "never": the non-flashing twin
        refreshFullImp = Screen.refreshPartialImp,
        refreshFlashPartialImp = Screen.refreshPartialImp,
        refreshFlashUIImp = Screen.refreshUIImp,
    }
    for name, calm_fn in pairs(calm) do
        local orig = Screen[name]
        if type(orig) == "function" and type(calm_fn) == "function" then
            Screen[name] = function(self, ...)
                if realFlashAllowed() then return orig(self, ...) end
                if Flash.mode() == "never" then return calm_fn(self, ...) end
                return cleanChanged(self, ...)
            end
        else
            logger.warn("Pixel flash: screen has no", name)
        end
    end

    local DeviceListener = require("device/devicelistener")
    local orig_fr = DeviceListener.onFullRefresh
    function DeviceListener:onFullRefresh(...)
        Flash.user_full_until = time.now() + time.s(2)
        return orig_fr(self, ...)
    end
end

return Flash
