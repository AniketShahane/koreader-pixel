--[[--
Small pixel icons, so a picture can stand where a word would. Each is drawn from square
cells, like the letters. The logos of phone apps aren't in here: the phone sends those
along with each message (see Glyphs.logo).
]]

local Paint = require("pixel/paint")

local Glyphs = {}

local ICONS = {
    bell = [[
.....#.....
...#####...
..#######..
..#######..
..#######..
..#######..
..#######..
.#########.
###########
...........
....###....]],
    calendar = [[
..#.....#..
###########
###########
#.........#
#.##.##.#.#
#.........#
#.##.##.#.#
#.........#
#.##......#
#.........#
###########]],
    article = [[
#########..
#.......#..
#.#####.###
#.......#.#
#.##.##.#.#
#.##....#.#
#.##.##.#.#
#.......#.#
#.#####.#.#
#.......#.#
##########.]],
    shelf = [[
##.##......
##.##.##...
##.##.##...
##.##..##..
##.##..##..
##.##..##..
##.##...##.
##.##...##.
##.##....##
...........
###########]],
    save = [[
....###....
....###....
....###....
.#########.
..#######..
...#####...
....###....
#....#....#
#.........#
#.........#
###########]],
    open = [[
.####.####.
#....#....#
#....#....#
#....#....#
#....#....#
#....#....#
#....#....#
#....#....#
#####.#####
.....#.....]],
    chat = [[
.#########.
###########
###########
##.##.##.##
###########
###########
.#########.
..###......
..##.......
..#........]],
    mail = [[
###########
##.......##
#.#.....#.#
#..#...#..#
#...#.#...#
#....#....#
#.........#
#.........#
###########]],
    phone = [[
.##........
####.......
####.......
###........
.##........
.###.......
..###...##.
...#######.
....#######
.....######
.......##..]],
    task = [[
.#######...
#.......#..
#.........#
#........##
#.#.....##.
#.##...##..
#..##.##...
#...###.#..
#....#..#..
#.......#..
.#######...]],
    dot = [[
...#####...
.##.....##.
.#.......#.
#...##....#
#...##....#
#.......#.#
#..#......#
#......##.#
.#.....##..
.##.....##.
...#####...]],
    clear = [[
.....#.....
.#...#...#.
..#.....#..
....###....
...#####...
##.#####.##
...#####...
....###....
..#.....#..
.#...#...#.
.....#.....]],
    moon = [[
....###....
..###......
.###.......
.##........
###........
###........
###........
.###.....#.
.#########.
..#######..
....###....]],
    cloudy = [[
...........
....###....
...#####...
..#######..
.#########.
###########
###########
.#########.
...........]],
    partly = [[
..#..#.....
...........
#..###.....
..#####....
#.###.###..
....#####..
.##########
###########
###########
.#########.]],
    rain = [[
....###....
..#######..
.#########.
###########
.#########.
...........
..#..#..#..
.#..#..#...
...........
...#..#..#.
..#..#..#..]],
    snow = [[
....###....
..#######..
.#########.
###########
.#########.
...........
.#...#...#.
...........
...#...#...
...........
.#...#...#.]],
    storm = [[
....###....
..#######..
.#########.
###########
.#########.
.....##....
....##.....
...#####...
.....##....
....##.....
....#......]],
    fog = [[
...........
.########..
...........
###########
...........
..########.
...........
#########..
...........
.##########]],
}
for name, art in pairs(ICONS) do
    local rows = {}
    for row in art:gmatch("[^\n]+") do table.insert(rows, row) end
    ICONS[name] = rows
end

--- Width and height of an icon, in cells.
function Glyphs.size(name) return #ICONS[name][1], #ICONS[name] end

--- Draw an icon with its top left corner at x, y.
function Glyphs.paint(bb, name, x, y, cell, color) Paint.bitmap(bb, x, y, ICONS[name], cell, color) end

-- Until the phone has sent an app's own logo, or if it has none
local KINDS = {
    { "mail", "mail", "outlook" }, { "phone", "phone", "call", "dialer" }, { "task", "task", "remind", "to do", "todo" },
    { "calendar", "calendar" },
    { "chat", "message", "sms", "whatsapp", "signal", "telegram", "messenger", "chat", "slack", "discord", "instagram", "teams" },
}
function Glyphs.kind(app)
    app = app:lower()
    for _, k in ipairs(KINDS) do
        for i = 2, #k do
            if app:find(k[i], 1, true) then return k[1] end
        end
    end
    return "bell"
end

Glyphs.LOGO = 48 -- a logo is 48 x 48 dots, one bit each

--- The logo the phone sent (base64) as 288 bytes, or nil if it isn't one.
function Glyphs.logo(text)
    if type(text) ~= "string" or #text ~= Glyphs.LOGO * Glyphs.LOGO / 6 or text:find("[^%w+/]") then return nil end
    local ok, bytes = pcall(require("ffi/sha2").base64_to_bin, text)
    return ok and #bytes == Glyphs.LOGO * Glyphs.LOGO / 8 and bytes or nil
end

--- Draw a logo w px wide.
function Glyphs.paintLogo(bb, bytes, x, y, w, color)
    local n, floor = Glyphs.LOGO, math.floor
    for r = 0, n - 1 do
        local y0, y1 = floor(r * w / n), floor((r + 1) * w / n)
        local from
        for c = 0, n do
            local on = c < n and floor(bytes:byte(r * n / 8 + floor(c / 8) + 1) / 2 ^ (7 - c % 8)) % 2 == 1
            if on and not from then from = c
            elseif not on and from then
                local x0 = floor(from * w / n)
                Paint.rect(bb, x + x0, y + y0, floor(c * w / n) - x0, y1 - y0, color)
                from = nil
            end
        end
    end
end

return Glyphs
