--[[--
Screen flashes: keep the halftone dots, lose the black e-ink flash.

A "flashing" refresh drives the whole area black, then to the new picture. It
wipes ghosting and the specks the fast a2 refresh leaves, but it's jarring.
KOReader asks for one in many places: every 6th page, opening and closing a
book, popups (flashui), the sleep screen, waking up, rotating, the Pixel
dashboard, and (before this) after every halftone animation.

Instead of chasing each caller, this works at the bottom of the stack: the
screen's own flashing refresh functions (refreshFullImp, refreshFlashUIImp,
refreshFlashPartialImp) are swapped for their non-flashing twins. On the
Paperwhite 12 and other REAGL Kindles, the "partial" refresh is REAGL (GLR16):
a ghost-free waveform that drives every pixel without going black. It's what
the stock Kindle reader uses for page turns. So the halftone dots play with a2
as before, and then REAGL redraws the clean page.

Settings > Pixel theme > Screen flashes:
* none     (default) Never flash. The full refresh gesture still flashes.
* sleep    Like none, but one flash while the Kindle goes to sleep, when the
           sleep screen is drawn (clears any ghosting while you aren't looking).
* soft     Like none, and the dots use the slower DU waveform, which leaves
           almost no specks for REAGL to clean.
* classic  The old behaviour: KOReader's flashes, and one after each animation.
]]

local Device = require("device")
local logger = require("logger")
local time = require("ui/time")
local Screen = Device.screen

local Flash = {
    installed = false,
    DEFAULT = "none",
    STYLES = { "none", "sleep", "soft", "classic" },
    user_full_until = nil,
}

function Flash.mode()
    local m = G_reader_settings and G_reader_settings:readSetting("pixel_flash_mode")
    for _, s in ipairs(Flash.STYLES) do
        if s == m then return m end
    end
    -- Unknown, unset, or an option from the first version (wiper bar, white wipe...)
    return Flash.DEFAULT
end

--- How the dots are drawn: "a2" (fast) or "du" (soft).
function Flash.dotWaveform()
    return Flash.mode() == "soft" and "du" or "a2"
end

--- May a flashing refresh go through right now?
function Flash.allowed()
    local m = Flash.mode()
    if m == "classic" then return true end
    if Flash.user_full_until and time.now() < Flash.user_full_until then return true end
    if m == "sleep" and Device.screen_saver_mode then return true end
    return false
end

--- Called on every repaint, after any dots played (see transition.lua).
function Flash.finish(stack, played)
    if not played then return end
    if Flash.mode() == "classic" then
        -- The dots leave specks; a flashing refresh of the same area wipes them.
        for _, r in ipairs(stack) do
            if r.mode ~= "full" and not r.mode:find("flash") then r.mode = "flashui" end
        end
    else
        -- REAGL redraws the area cleanly without a flash.
        for _, r in ipairs(stack) do r.mode = "partial" end
    end
end

function Flash.install()
    if Flash.installed then return end
    Flash.installed = true

    -- The core: the screen's flashing refreshes, wherever they're asked for.
    local swaps = {
        refreshFullImp = "refreshPartialImp",
        refreshFlashPartialImp = "refreshPartialImp",
        refreshFlashUIImp = "refreshUIImp",
    }
    for name, calm in pairs(swaps) do
        local orig, orig_calm = Screen[name], Screen[calm]
        if type(orig) == "function" and type(orig_calm) == "function" then
            Screen[name] = function(self, ...)
                if Flash.allowed() then return orig(self, ...) end
                return orig_calm(self, ...)
            end
        else
            logger.warn("Pixel flash: screen has no", name, "or", calm)
        end
    end

    -- The full refresh gesture (and menu item) still flashes: that's asked for.
    local DeviceListener = require("device/devicelistener")
    local orig_fr = DeviceListener.onFullRefresh
    function DeviceListener:onFullRefresh(...)
        Flash.user_full_until = time.now() + time.s(2)
        return orig_fr(self, ...)
    end
end

return Flash
