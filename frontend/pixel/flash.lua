--[[--
Screen flashes: keep the halftone dots, keep the screen clean, no black page.

What the Kindle showed (video, Dec 23): no black flashes, but faint dotted
copies of earlier pages' text stay between the lines. That residue is made by
the dot animation itself: its frames were drawn with the fast 1-bit a2
waveform, which leaves pixels a little off their true grey. Nothing non-
flashing (REAGL) can pull them back, and a "clean only what changed" GC16
partial (the previous version) skips them, because to the driver those pixels
didn't change: they're meant to be white and are white in memory.

So the fix is at the source: the dot frames are now drawn with GL16, the
proper 16-level non-flashing waveform (in night mode, the night REAGL one), which puts every
pixel it touches at its real grey. No a2 means no a2 residue, so there's
nothing that needs a flash. Each frame takes a little longer than a2.

Every other flashing refresh KOReader asks for (every 6th page, popups,
opening books, sleep screen) is sent as the non-flashing twin: REAGL on the
Paperwhite 12.

Settings > Pixel theme > Screen flashes (pixel_flash_style):
* smooth   (default) GL16 dots, no flashes.
* classic  KOReader's normal black flashes, a2 dots.
The full refresh gesture always does a real full flash (use it once to wipe
residue left by older builds).
]]

local Device = require("device")
local logger = require("logger")
local time = require("ui/time")
local Screen = Device.screen

local ffi = require("ffi")

local Flash = {
    installed = false,
    DEFAULT = "smooth",
    STYLES = { "smooth", "classic" },
    user_full_until = nil,
    wake_until = nil,       -- the one real flash allowed just after waking
    WAKE_FLASH_S = 3,
}

--- Wake flash: one real full flash when the sleep screen goes away, like stock
--- KOReader. The sleep cover sits still for hours, and only GC16 clears that mark.
function Flash.wakeFlash()
    return not G_reader_settings or G_reader_settings:nilOrTrue("pixel_wake_flash")
end

function Flash.mode()
    local m = G_reader_settings and G_reader_settings:readSetting("pixel_flash_style")
    for _, s in ipairs(Flash.STYLES) do
        if s == m then return m end
    end
    return Flash.DEFAULT
end

-- The GL16 waveform id for this screen, or nil if we can't tell (then a2 is used).
local function gl16()
    local ok, v = pcall(function()
        if Device:isMTK() then return ffi.C.MTK_WAVEFORM_MODE_GL16 end
        if Device:isKindle() then return ffi.C.WAVEFORM_MODE_GL16 end
    end)
    if ok then return v end
end

--- Draw one halftone frame that is already in the screen buffer.
function Flash.dotFrame(x, y, w, h)
    if Flash.mode() ~= "classic" and Screen.mech_refresh then
        -- Night mode: the driver doesn't load GL16 then; the normal partial refresh
        -- picks the right night waveform (GLKW16) and update mode by itself.
        if Screen.night_mode then return Screen:refreshPartial(x, y, w, h) end
        local wf = gl16()
        if wf then
            local rx, ry, rw, rh = Screen:calculateRealCoordinates(x, y, w, h)
            return Screen:mech_refresh(false, wf, rx, ry, rw, rh)
        end
    end
    return Screen:refreshA2(x, y, w, h)
end

-- A real full flash is let through for classic, and for the refresh gesture.
local function realFlashAllowed()
    if Flash.mode() == "classic" then return true end
    return Flash.user_full_until ~= nil and time.now() < Flash.user_full_until
end

local function wakeFlashAllowed()
    return Flash.wakeFlash() and Flash.wake_until ~= nil and time.now() < Flash.wake_until
end

--- Called on every repaint, after any dots played (see transition.lua).
function Flash.finish(stack, played)
    if not played then return end
    if Flash.mode() == "classic" then
        for _, r in ipairs(stack) do
            if r.mode ~= "full" and not r.mode:find("flash") then r.mode = "flashui" end
        end
        return
    end
    -- The dots ended on the real page (drawn with GL16), so the repaint's own
    -- refresh would only redo it. Keep it only when KOReader asked for its periodic
    -- clean-up (every 6th page and the like): then one REAGL pass, no flash.
    local clean = false
    for _, r in ipairs(stack) do
        if r.mode == "full" or r.mode:find("flash") then clean = true end
    end
    if clean then
        for _, r in ipairs(stack) do r.mode = "partial" end
    else
        for i = #stack, 1, -1 do stack[i] = nil end
    end
end

function Flash.install()
    if Flash.installed then return end
    Flash.installed = true

    local calm = {
        refreshFullImp = Screen.refreshPartialImp,
        refreshFlashPartialImp = Screen.refreshPartialImp,
        refreshFlashUIImp = Screen.refreshUIImp,
    }
    for name, calm_fn in pairs(calm) do
        local orig = Screen[name]
        if type(orig) == "function" and type(calm_fn) == "function" then
            Screen[name] = function(self, ...)
                if realFlashAllowed() then return orig(self, ...) end
                if name == "refreshFullImp" and wakeFlashAllowed() then
                    Flash.wake_until = nil -- once per wake
                    return orig(self, ...)
                end
                return calm_fn(self, ...)
            end
        else
            logger.warn("Pixel flash: screen has no", name)
        end
    end
    logger.info("Pixel flash: installed, style", Flash.mode(), "GL16 id", tostring((gl16())))

    local Screensaver = require("ui/screensaver")
    local orig_ss_close = Screensaver.close
    function Screensaver:close(...)
        Flash.wake_until = time.now() + time.s(Flash.WAKE_FLASH_S)
        return orig_ss_close(self, ...)
    end

    local DeviceListener = require("device/devicelistener")
    local orig_fr = DeviceListener.onFullRefresh
    function DeviceListener:onFullRefresh(...)
        Flash.user_full_until = time.now() + time.s(2)
        return orig_fr(self, ...)
    end
end

return Flash
