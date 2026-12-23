--[[--
The dashboard's picture: a halftone landscape that follows the real sky.

Mountains, pines and a lake, drawn as ink dots whose size is the darkness of
the picture there (same idea as the sleep screen). The sun moves across the
sky between sunrise and sunset, the moon shows its real phase, and clouds,
rain, snow, fog and lightning come from the forecast.

It's computed on the Kindle from a few numbers, so there's nothing to download.
`Scene.render` keeps the last picture and only redraws when the sky changed.
]]

local Blitbuffer = require("ffi/blitbuffer")
local ffi = require("ffi")

local abs, floor, max, min, sqrt = math.abs, math.floor, math.max, math.min, math.sqrt
local cos, sin, pi = math.cos, math.sin, math.pi

local Scene = {
    RATIO = 882 / 1236, -- height / width
}

local function clamp(v) return v < 0 and 0 or (v > 1 and 1 or v) end

-- Our own random numbers, so the landscape is the same on every device and wake.
local function random(seed)
    local s = seed
    return function(a, b) -- integer in [a, b), or a float in [0, 1)
        s = (s * 16807) % 2147483647
        local r = s / 2147483647
        if a then return a + floor(r * (b - a)) end
        return r
    end
end

-- A mountain ridge: a few octaves of straight-line noise. Returns f(0..1).
local function ridgeline(seed)
    local rnd = random(seed)
    local octaves = {}
    for o = 0, 4 do
        local k, p = 3 * 2 ^ o, {}
        for i = 0, k + 1 do p[i] = rnd() * 2 - 1 end
        octaves[o + 1] = { k = k, p = p, a = 0.5 ^ o }
    end
    return function(t)
        local y = 0
        for _, o in ipairs(octaves) do
            local x = t * o.k
            local i = floor(x)
            y = y + o.a * (o.p[i] + (o.p[i + 1] - o.p[i]) * (x - i))
        end
        return y
    end
end

-- How dark the sky is at the horizon, and how fast it gets there.
local SKY = {
    clear = { 0.04, 0.75 }, cloudy = { 0.16, 0.8 }, fog = { 0.12, 0.7 },
    rain = { 0.35, 0.9 }, storm = { 0.55, 1.1 }, snow = { 0.22, 0.8 },
}

--- The picture as numbers: D[row][col] = darkness 0..1. Exposed for tests.
-- sky: { kind = "clear|partly|cloudy|fog|rain|storm|snow", night = bool,
--        day = 0..1 (how far through the daylight we are), moon = 0..1 (phase) }
function Scene.compute(cols, rows, sky)
    local D = {}
    local kind, night = sky.kind or "clear", sky.night
    local hor = floor(rows * 0.66)
    local u = cols / 137 -- sizes below were tuned on 137 columns
    local wet = kind == "rain" or kind == "storm"
    local open_sky = kind == "clear" or kind == "partly"
    local base = SKY[kind] or SKY.clear
    local sky_end, sky_pow = base[1], base[2]
    if night then sky_end, sky_pow = max(0.55, sky_end), 1.6 end
    local rnd = random(20261)

    for y = 0, rows - 1 do
        local row = {}
        local v = clamp(1.12 - (1.12 - sky_end) * clamp(y / hor) ^ sky_pow)
        for x = 0, cols - 1 do row[x] = v end
        D[y] = row
    end

    -- Sun or moon. They stay in the right-hand part: the clock is on the left.
    if open_sky and not night then
        local t = clamp(sky.day or 0.5)
        local cx = cols * (0.62 + 0.24 * t)
        local cy = hor * (0.62 - 0.26 * sin(pi * t))
        local R = 11 * u
        for y = 0, hor - 1 do
            local row = D[y]
            for x = 0, cols - 1 do
                local d = sqrt((x - cx) ^ 2 + (y - cy) ^ 2)
                if d < R then
                    row[x] = 0
                else
                    local v = row[x] * (1 - 0.75 * clamp(1 - (d - R) / (34 * u)))
                    for k = 1, 3 do
                        if abs(d - R - 7 * k * u) < 1 then v = clamp(v + 0.16) end
                    end
                    row[x] = v
                end
            end
        end
    elseif open_sky then
        local cx, cy, R = cols * 0.70, hor * 0.36, 12 * u
        local ph = sky.moon or 0.5
        local k = cos(2 * pi * ph)
        for y = 0, hor - 1 do
            local row = D[y]
            for x = 0, cols - 1 do
                local dx, dy = (x - cx) / R, (y - cy) / R
                local d = sqrt(dx * dx + dy * dy)
                if d < 1 then
                    local e = sqrt(max(0, 1 - dy * dy))
                    local lit
                    if ph < 0.5 then lit = dx > k * e else lit = dx < -k * e end
                    if lit then
                        local crater = (dx + 0.3) ^ 2 + (dy + 0.25) ^ 2 < 0.068
                            or (dx - 0.25) ^ 2 + (dy - 0.35) ^ 2 < 0.04
                            or (dx - 0.35) ^ 2 + (dy + 0.3) ^ 2 < 0.02
                        row[x] = crater and 0.22 or 0
                    else
                        row[x] = 0.85
                    end
                else
                    row[x] = row[x] * (1 - 0.35 * clamp(1 - (d - 1) * R / (14 * u)))
                end
            end
        end
        for _ = 1, 70 do
            local x, y = rnd(0, cols), rnd(0, floor(hor * 0.7))
            local far = sqrt((x - cx) ^ 2 + (y - cy) ^ 2) > R + 3
            if far and not (x < cols * 0.5 and y < hor * 0.52) then D[y][x] = 0 end
        end
    end

    -- Keep the sky dark behind the clock, or its white digits get lost near the sun
    for y = 0, floor(hor * 0.55) do
        local row = D[y]
        for x = 0, floor(cols * 0.60) do
            local v = 1.05 - max(0, (x / cols - 0.38) / 0.22) - max(0, (y / hor - 0.31) / 0.24)
            if v > row[x] then row[x] = min(1, v) end
        end
    end

    -- Clouds: a few overlapping puffs with a flat, darker underside
    local puffs = { { -1.5, 0.2, 0.7 }, { -0.7, -0.2, 1 }, { 0.3, -0.5, 1.15 }, { 1.2, 0, 0.85 }, { 1.9, 0.3, 0.5 } }
    local function cloud(fx, fy, s, under)
        local x0, y0 = cols * fx, hor * fy
        s = s * u
        for y = max(0, floor(y0 - 1.8 * s)), min(hor - 1, floor(y0 + 0.7 * s)) do
            local shade = clamp((y - (y0 - 0.9 * s)) / (1.7 * s)) * under
            if night then shade = 0.25 + shade * 0.75 end
            for x = max(0, floor(x0 - 2.4 * s)), min(cols - 1, floor(x0 + 2.6 * s)) do
                for _, p in ipairs(puffs) do
                    if (x - x0 - p[1] * s) ^ 2 + (y - y0 - p[2] * s) ^ 2 < (p[3] * s) ^ 2 then
                        D[y][x] = shade
                        break
                    end
                end
            end
        end
    end
    if kind == "partly" then
        cloud(0.86, 0.58, 7, 0.35); cloud(0.56, 0.72, 5, 0.3)
    elseif kind == "cloudy" or wet or kind == "snow" then
        local dark = ({ cloudy = 0.4, rain = 0.75, storm = 0.95, snow = 0.5 })[kind]
        cloud(0.62, 0.36, 11, dark); cloud(0.86, 0.46, 9, dark * 0.95); cloud(0.18, 0.62, 6.5, dark * 0.8)
    end
    if kind == "storm" then
        local x, y = cols * 0.66, floor(hor * 0.45)
        while y < hor * 0.86 do
            for dx = 0, 2 do D[y][min(cols - 1, floor(x) + dx)] = 0 end
            x = x + ((floor(y / 5) % 2 == 0) and -0.9 or 0.7)
            y = y + 1
        end
    end

    -- Three ridges, the far ones paler and with snow on top
    local ridges = {
        { amp = 0.17, base = 0.32, dark = 0.34, seed = 911, cap = true },
        { amp = 0.12, base = 0.17, dark = 0.62, seed = 4242, cap = true },
        { amp = 0.05, base = 0.05, dark = 0.95, seed = 77, cap = false },
    }
    for _, r in ipairs(ridges) do
        local f = ridgeline(r.seed)
        local top = {}
        for x = -1, cols do top[x] = hor - (r.base + r.amp * f(clamp(x / cols))) * hor end
        for x = 0, cols - 1 do
            local v = r.dark * ((top[x + 1] - top[x - 1]) > 0 and 1 or 0.62)
            if night then v = clamp(v + 0.22) end
            if kind == "snow" then v = v * 0.6 end
            local cap = r.cap and top[x] < hor * 0.8
                and (kind == "snow" and 9 or 4.2) * u * (1 + 0.4 * sin(x * 1.7)) or 0
            for y = max(0, math.ceil(top[x])), hor - 1 do
                D[y][x] = (y - top[x] < cap) and v * 0.15 or v
            end
        end
    end

    -- Pines along the shore, with a gap in the middle
    for _ = 1, 34 do
        local x0, tall = rnd(0, cols), floor(rnd(8, 22) * u)
        if x0 < cols * 0.36 or x0 > cols * 0.62 then
            for q = 0, tall - 1 do
                local half = ((q % 4) * 0.6 + q * 0.15)
                local row = D[hor - tall + q]
                local v = (kind == "snow" and q % 4 == 0) and 0.1 or 1
                for x = max(0, floor(x0 - half + 0.5)), min(cols - 1, floor(x0 + half + 0.5)) do row[x] = v end
            end
        end
    end

    if kind == "fog" then
        for y = floor(hor * 0.45), hor - 1 do
            local band = 0.5 + 0.5 * sin(y * 0.55)
            for x = 0, cols - 1 do D[y][x] = D[y][x] * (0.18 + 0.4 * band) end
        end
    end

    -- The lake: the scene upside down, squashed, with ripples
    for y = hor, rows - 1 do
        local src = D[max(0, hor - 1 - floor((y - hor) * 1.5))]
        local shift = floor(1.6 * sin(y * 1.3) + 0.5)
        local k = y % 3 == 0 and 0.35 or 0.8
        for x = 0, cols - 1 do D[y][x] = src[(x - shift) % cols] * k end
    end
    for x = 0, cols - 1 do D[hor][x] = 0 end

    if wet then
        for _ = 1, 150 do
            local x, y = rnd(6, cols), rnd(floor(hor * 0.62), hor - 6)
            for q = 0, 4 do D[y + q][x - floor(q / 2)] = 0 end
        end
        for _ = 1, 16 do -- rings where drops land
            local cx, cy, r = rnd(8, cols - 8), rnd(hor + 5, rows - 8), rnd(3, 7) / 2
            for y = max(hor + 1, cy - 4), min(rows - 1, cy + 4) do
                for x = max(0, cx - 9), min(cols - 1, cx + 9) do
                    if abs(sqrt(((x - cx) / 2.2) ^ 2 + (y - cy) ^ 2) - r) < 0.45 then D[y][x] = 0.8 end
                end
            end
        end
    elseif kind == "snow" then
        for _ = 1, 260 do
            local x, y = rnd(0, cols), rnd(floor(hor * 0.35), rows)
            D[y][x] = D[y][x] > 0.25 and 0 or 0.5
        end
    end

    -- Fade into the paper below
    for y = hor, rows - 1 do
        local fade = min(1, (rows - y) / (rows - hor) * 1.1) ^ 0.7
        for x = 0, cols - 1 do D[y][x] = D[y][x] * fade end
    end
    return D
end

local u8p = ffi.typeof("uint8_t*")

-- One filled dot per cell, straight into the 8-bit buffer.
local function drawDots(bb, D, cols, rows, cell)
    local data, stride, w, h = ffi.cast(u8p, bb.data), bb.stride, bb.w, bb.h
    for j = 0, rows - 1 do
        local my = (j + 0.5) * cell
        for i = 0, cols - 1 do
            local d = D[j][i]
            local r = d > 0 and d ^ 0.8 * cell * 0.74 or 0
            if r >= 0.8 then
                local mx = (i + 0.5) * cell
                for y = max(0, floor(my - r)), min(h - 1, floor(my + r)) do
                    local dy = y + 0.5 - my
                    local span2 = r * r - dy * dy
                    if span2 > 0 then
                        local s = sqrt(span2)
                        local xs, xe = max(0, floor(mx - s + 0.5)), min(w, floor(mx + s + 0.5))
                        if xe > xs then ffi.fill(data + y * stride + xs, xe - xs, 0) end
                    end
                end
            end
        end
    end
end

local cached, cached_key, cached_shore

--- The picture at width w, as an 8-bit blitbuffer, and the y of the shore in it.
-- The scene keeps the picture: don't free it.
function Scene.render(w, sky)
    -- Steps small enough to look right, big enough that most wakes reuse the picture
    local day = floor(clamp(sky.day or 0.5) * 24 + 0.5) / 24
    local moon = floor((sky.moon or 0.5) * 30 + 0.5) / 30
    local open_sky = sky.kind == "clear" or sky.kind == "partly"
    local key = table.concat({ w, sky.kind, tostring(sky.night and true or false),
        (open_sky and not sky.night) and day or "", (open_sky and sky.night) and moon or "" }, "|")
    if cached and cached_key == key then return cached, cached_shore end
    local cell = max(4, floor(9 * w / 1236 + 0.5))
    local h = floor(w * Scene.RATIO + 0.5)
    local cols, rows = math.ceil(w / cell), floor(h / cell)
    local D = Scene.compute(cols, rows, { kind = sky.kind, night = sky.night, day = day, moon = moon })
    local bb = Blitbuffer.new(w, h, Blitbuffer.TYPE_BB8)
    bb:fill(Blitbuffer.COLOR_WHITE)
    drawDots(bb, D, cols, rows, cell)
    if cached then cached:free() end
    cached, cached_key, cached_shore = bb, key, floor(rows * 0.66) * cell
    return bb, cached_shore
end

return Scene
