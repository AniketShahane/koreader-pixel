--[[--
The dashboard's picture: a low halftone panorama that follows the real sky.

A wide strip of mountains and pines, drawn as ink dots whose size is the darkness
of the picture there (same idea as the sleep screen). The land is flat on the
left, where the clock stands in the sky, and rises to the right. The sun moves
across the sky between sunrise and sunset, the moon shows its real phase, and
clouds, rain, snow, fog and lightning come from the forecast. By day the sky is
bare paper; at night the whole strip turns to ink.

It's computed on the Kindle from a few numbers, so there's nothing to download.
`Scene.render` keeps the last picture and only redraws when the sky changed.
]]

local Blitbuffer = require("ffi/blitbuffer")
local ffi = require("ffi")

local abs, floor, max, min, sqrt = math.abs, math.floor, math.max, math.min, math.sqrt
local cos, sin, pi = math.cos, math.sin, math.pi

local Scene = {}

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

local function smooth(a, b, v)
    v = clamp((v - a) / (b - a))
    return v * v * (3 - 2 * v)
end

-- How dark the sky is at the top, by day. It fades out toward the clock.
local SKY = { clear = 0.16, partly = 0.16, cloudy = 0.3, fog = 0.24, rain = 0.42, storm = 0.66, snow = 0.3 }

--- The picture as numbers: D[row][col] = darkness 0..1. Exposed for tests.
-- sky: { kind = "clear|partly|cloudy|fog|rain|storm|snow", night = bool,
--        day = 0..1 (how far through the daylight we are), moon = 0..1 (phase) }
function Scene.compute(cols, rows, sky)
    local D = {}
    local kind, night = sky.kind or "clear", sky.night
    local wet = kind == "rain" or kind == "storm"
    local open_sky = kind == "clear" or kind == "partly"
    local rnd = random(20261)
    local u = rows / 36 -- sizes below were tuned on 36 rows

    -- The sky: dots by day, solid ink at night, paler near the ground.
    -- `far` is 0 behind the clock and 1 where the picture is free.
    local far = {}
    for x = 0, cols - 1 do far[x] = smooth(0.40, 0.62, x / cols) end
    for y = 0, rows - 1 do
        local row, v = {}, y / rows
        for x = 0, cols - 1 do
            if night then row[x] = 1.05 - far[x] * 0.5 * smooth(0.45, 1, v)
            else row[x] = far[x] * (SKY[kind] or SKY.clear) * (1 - v) ^ 0.7 end
        end
        D[y] = row
    end

    if open_sky and not night then -- the sun, with a bare glow and two rings around it
        local t = clamp(sky.day or 0.5)
        local cx, cy, R = cols * (0.60 + 0.30 * t), rows * (0.56 - 0.26 * sin(pi * t)), 6.2 * u
        for y = 0, rows - 1 do
            local row = D[y]
            for x = floor(cx - 26 * u), min(cols - 1, floor(cx + 26 * u)) do
                local d = sqrt((x - cx) ^ 2 + (y - cy) ^ 2)
                if d < R then row[x] = 1
                elseif d < R + 2.2 * u then row[x] = 0
                else
                    row[x] = row[x] * smooth(R, R + 20 * u, d)
                    for k = 1, 2 do
                        if abs(d - R - 5.5 * k * u) < 0.6 then row[x] = max(row[x], 0.34 / k) end
                    end
                end
            end
        end
    elseif open_sky then
        local cx, cy, R = cols * 0.74, rows * 0.36, 8.5 * u
        local ph = sky.moon or 0.5
        local k = cos(2 * pi * ph)
        for y = 0, rows - 1 do
            for x = floor(cx - R), min(cols - 1, floor(cx + R) + 1) do
                local dx, dy = (x - cx) / R, (y - cy) / R
                if dx * dx + dy * dy < 1 then
                    local e = sqrt(max(0, 1 - dy * dy))
                    local lit
                    if ph < 0.5 then lit = dx > k * e else lit = dx < -k * e end
                    local crater = (dx + 0.3) ^ 2 + (dy + 0.25) ^ 2 < 0.07
                        or (dx - 0.25) ^ 2 + (dy - 0.35) ^ 2 < 0.045
                        or (dx - 0.4) ^ 2 + (dy + 0.3) ^ 2 < 0.025
                    D[y][x] = lit and (crater and 0.3 or 0) or 0.72
                end
            end
        end
        for i = 1, 60 do
            local x, y = rnd(floor(cols * 0.40), cols - 1), rnd(1, floor(rows * 0.7))
            if (x - cx) ^ 2 + (y - cy) ^ 2 > (R + 3) ^ 2 then
                D[y][x] = 0
                if i % 5 == 0 then D[y][x - 1], D[y][x + 1], D[y - 1][x], D[y + 1][x] = 0.4, 0.4, 0.4, 0.4 end
            end
        end
    end

    -- Clouds: a few overlapping puffs with a flat, darker underside
    local puffs = { { -1.5, 0.2, 0.7 }, { -0.7, -0.2, 1 }, { 0.3, -0.5, 1.15 }, { 1.2, 0, 0.85 }, { 1.9, 0.3, 0.5 } }
    local function cloud(fx, fy, s, under)
        local x0, y0 = cols * fx, rows * fy
        s = s * u
        for y = max(0, floor(y0 - 1.8 * s)), min(rows - 1, floor(y0 + 0.6 * s)) do
            local shade = clamp((y - (y0 - 0.9 * s)) / (1.5 * s)) * under
            if night then shade = 0.2 + shade * 0.6 end
            for x = max(0, floor(x0 - 2.4 * s)), min(cols - 1, floor(x0 + 2.6 * s)) do
                local near = math.huge -- how far inside the cloud, for a thin dark edge by day
                for _, p in ipairs(puffs) do
                    near = min(near, sqrt((x - x0 - p[1] * s) ^ 2 + (y - y0 - p[2] * s) ^ 2) - p[3] * s)
                end
                if near < 0 then D[y][x] = (not night and near > -1) and max(0.5, shade) or shade end
            end
        end
    end
    if kind == "partly" then
        cloud(0.90, 0.46, 5, 0.3); cloud(0.58, 0.34, 3.6, 0.25)
    elseif kind == "cloudy" or wet or kind == "snow" then
        local dark = ({ cloudy = 0.4, rain = 0.7, storm = 0.9, snow = 0.4 })[kind]
        cloud(0.60, 0.40, 5, dark * 0.8); cloud(0.93, 0.36, 6, dark * 0.9); cloud(0.76, 0.38, 7.5, dark)
    end
    if kind == "storm" then
        local x = cols * 0.70 -- lightning: two strokes, the second one starts further right
        for y = floor(rows * 0.40), floor(rows * 0.80) do
            if y == floor(rows * 0.60) then x = x + 5 * u end
            x = x - 0.7
            for dx = -2, 3 do D[y][floor(x) + dx] = (dx < 0 or dx > 1) and 1 or 0 end
        end
    end
    if wet then
        for _ = 1, 90 do
            local x, y = rnd(floor(cols * 0.48), cols), rnd(floor(rows * 0.5), rows - 4)
            for q = 0, 3 do D[y + q][max(0, x - floor(q / 2))] = night and 0 or 0.75 end
        end
    end

    -- Three ridges, the far ones paler and with snow on top
    local ridges = {
        { amp = 0.36, base = 0.44, low = 0.10, dark = 0.30, seed = 911, cap = 4.5 },
        { amp = 0.24, base = 0.25, low = 0.07, dark = 0.6, seed = 4242, cap = 2.6 },
        { amp = 0.05, base = 0.08, low = 0.05, dark = 1, seed = 77 },
    }
    for _, r in ipairs(ridges) do
        local f = ridgeline(r.seed)
        local top = {}
        for x = -1, cols do
            local rise = smooth(0.36, 0.74, x / cols)
            top[x] = rows * (1 - r.low - rise * (r.base - r.low) - r.amp * f(clamp(x / cols)) * (0.12 + 0.88 * rise))
        end
        for x = 0, cols - 1 do
            local v = r.dark * ((top[x + 1] - top[x - 1]) > 0 and 1 or 0.55)
            if night then v = clamp(v + 0.3) end
            if kind == "snow" and r.cap then v = v * 0.5 end
            local cap = r.cap and top[x] < rows * 0.78 and r.cap * u * (kind == "snow" and 2 or 1) * (1 + 0.4 * sin(x * 1.7)) or 0
            for y = max(0, math.ceil(top[x])), rows - 1 do
                D[y][x] = (y - top[x] < 1 and not night) and max(v, 0.6) or (y - top[x] < cap) and 0 or v
            end
        end
    end

    -- Pines: a loose line on the left that thickens to the right
    for _ = 1, 38 do
        local t = rnd()
        local x0 = floor(cols * (1 - t ^ 1.6 * 1.02))
        local tall = floor(rnd(6, 12) * u * (0.55 + 0.9 * smooth(0.3, 0.9, x0 / cols)))
        for q = 0, tall + 1 do
            local half = q == 0 and 0 or (q % 4) * 0.42 + q * 0.13
            local y = rows - floor(2.5 * u) - tall + q
            if D[y] then
                local v = (kind == "snow" and q % 4 == 0) and 0.4 or 1
                for x = max(0, floor(x0 - half + 0.5)), min(cols - 1, floor(x0 + half + 0.5)) do D[y][x] = v end
            end
        end
    end

    if kind == "fog" then
        for y = floor(rows * 0.25), rows - 1 do
            local band = 0.5 + 0.5 * sin(y * 0.9)
            for x = 0, cols - 1 do D[y][x] = D[y][x] * (1 - far[x] * (0.85 - 0.5 * band)) end
        end
    elseif kind == "snow" then
        for _ = 1, 170 do
            local x, y = rnd(floor(cols * 0.42), cols), rnd(0, rows - 2)
            D[y][x] = D[y][x] > 0.25 and 0 or 0.55
        end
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
            if r >= 0.7 then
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

local cached, cached_key

--- The strip as a w x h 8-bit blitbuffer. The scene keeps the picture: don't free it.
function Scene.render(w, h, sky)
    -- Steps small enough to look right, big enough that most wakes reuse the picture
    local day = floor(clamp(sky.day or 0.5) * 24 + 0.5) / 24
    local moon = floor((sky.moon or 0.5) * 30 + 0.5) / 30
    local open_sky = sky.kind == "clear" or sky.kind == "partly"
    local key = table.concat({ w, h, sky.kind, tostring(sky.night and true or false),
        (open_sky and not sky.night) and day or "", (open_sky and sky.night) and moon or "" }, "|")
    if cached and cached_key == key then return cached end
    local cell = max(3, floor(h / 41 + 0.5))
    local cols, rows = math.ceil(w / cell), math.ceil(h / cell)
    local D = Scene.compute(cols, rows, { kind = sky.kind, night = sky.night, day = day, moon = moon })
    local bb = Blitbuffer.new(w, h, Blitbuffer.TYPE_BB8)
    bb:fill(Blitbuffer.COLOR_WHITE)
    drawDots(bb, D, cols, rows, cell)
    if cached then cached:free() end
    cached, cached_key = bb, key
    return bb
end

return Scene
