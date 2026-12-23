--[[--
Your reading list, and what you've done with it.

The articles come from your own Google Doc, through the relay (pixel/relay). What's
read and what isn't is kept only here, in settings/pixel_reads.lua, by address:

    UNREAD   not saved yet
    SAVED    a book in the library, not opened
    40%      being read
    READ     finished (or marked by hand)
    REMOVED  saved, then deleted without finishing it. It isn't offered again.
]]

local BookList = require("ui/widget/booklist")
local DataStorage = require("datastorage")
local LuaSettings = require("luasettings")
local lfs = require("libs/libkoreader-lfs")

local Reads = {
    FINISHED = 0.95, -- the last page is often only links
}

local store
local function data()
    if not store then store = LuaSettings:open(DataStorage:getSettingsDir() .. "/pixel_reads.lua") end
    return store
end

local function str(v) return type(v) == "string" and v or "" end

--- An address that may be downloaded: https, on the public internet.
function Reads.goodUrl(url)
    local host = str(url):match("^https://([%w%.%-]+)/%S+$")
    if not host or #url > 500 then return false end
    local top = host:lower():match("%.(%a[%w%-]+)$")
    return top ~= nil and top ~= "local" and top ~= "lan" and top ~= "internal" and top ~= "home" and top ~= "localhost"
end

function Reads.version() return data():readSetting("v") end
function Reads.list() return data():readSetting("list") or {} end

--- Take over a new version of the list. Marks stay, also for articles that left it.
function Reads.accept(d)
    if type(d) ~= "table" or not str(d.v):match("^%w+$") or type(d.items) ~= "table" then return end
    local out = {}
    for _, i in ipairs(d.items) do
        if type(i) == "table" and str(i[1]) ~= "" and Reads.goodUrl(i[2]) then
            table.insert(out, { title = i[1], url = i[2], source = str(i[3]) })
        end
    end
    data():saveSetting("list", out)
    data():saveSetting("v", d.v)
    data():flush()
end

local function marks() return data():readSetting("marks") or {} end

local function mark(url, change)
    local all = marks()
    all[url] = all[url] or {}
    change(all[url])
    if not next(all[url]) then all[url] = nil end
    data():saveSetting("marks", all)
    data():flush()
end

--- Mark by hand: read, or unread again.
function Reads.setRead(url, read)
    mark(url, function(m)
        m.read = read and os.time() or nil
        m.unread = not read and true or nil -- even if the book says it's finished
        if not read and m.path and not lfs.attributes(m.path, "mode") then m.path = nil end
    end)
end

--- It's a book now.
function Reads.saved(url, path)
    mark(url, function(m) m.path = path end)
end

-- saved: { address = path } for books that Drive sync made from a link
local function look(item, saved)
    local m = marks()[item.url] or {}
    local path = m.path or saved[item.url]
    local here = path and lfs.attributes(path, "mode") == "file"
    if not here then
        path = require("pixel/drive").linkPath(item.title)
        here = lfs.attributes(path, "mode") == "file"
    end
    if m.read then return "read", here and path end
    if not here then return m.path and "removed" or "unread" end
    if not m.path then Reads.saved(item.url, path) end
    local info = BookList.getBookInfo(path)
    local part = info.been_opened and tonumber(info.percent_finished) or 0
    if not m.unread and (info.status == "complete" or part >= Reads.FINISHED) then
        mark(item.url, function(n) n.read = os.time() end) -- remembered when the book is deleted
        return "read", path
    end
    return info.been_opened and "reading" or "saved", path, part
end

--- What became of an article: a state (see the top), its book, how far you are.
function Reads.look(item)
    return look(item, require("pixel/defaultcover").savedLinks())
end

--- The whole list: { { title, url, source, state, path, part }, ... }, and how many are read.
function Reads.all()
    local saved = require("pixel/defaultcover").savedLinks()
    local out, read = {}, 0
    for _, i in ipairs(Reads.list()) do
        local state, path, part = look(i, saved)
        table.insert(out, { title = i.title, url = i.url, source = i.source, state = state, path = path, part = part })
        if state == "read" then read = read + 1 end
    end
    return out, read
end

--- Today's article, or nil when there's nothing left. The same one all day, until it's
-- read. Then the first that was never offered, then the one offered longest ago.
function Reads.today(now)
    local all, read = Reads.all()
    local day, pick = os.date("%Y-%m-%d", now), data():readSetting("pick") or {}
    local best
    for _, i in ipairs(all) do
        if i.state ~= "read" and i.state ~= "removed" then
            i.offered = (marks()[i.url] or {}).offered or ""
            if pick.day == day and pick.url == i.url then best = i; break end
            -- Something new goes before what's already a book
            local rank = (i.state == "unread" and "0" or "1") .. i.offered
            if not best or rank < best.rank then i.rank = rank; best = i end
        end
    end
    if not best then return nil end
    if pick.day ~= day or pick.url ~= best.url then
        data():saveSetting("pick", { day = day, url = best.url })
        mark(best.url, function(m) m.offered = day end)
    end
    best.count, best.total = read, #all
    return best
end

local WORDS = { unread = "", saved = "SAVED", read = "READ", removed = "REMOVED" }

--- The list on screen. open(article) saves or opens one; changed() is called after a mark.
function Reads.show(open, changed)
    local ButtonDialog = require("ui/widget/buttondialog")
    local Menu = require("ui/widget/menu")
    local Screen = require("device").screen
    local UIManager = require("ui/uimanager")
    local menu
    local function rows()
        local all, read = Reads.all()
        local out = {}
        for _, i in ipairs(all) do
            table.insert(out, {
                text = i.title .. (i.source ~= "" and "  ·  " .. i.source or ""),
                mandatory = i.state == "reading" and string.format("%d%%", math.floor(i.part * 100)) or WORDS[i.state],
                dim = i.state == "read" or i.state == "removed",
                article = i,
            })
        end
        return string.format("Reading list: %d of %d read", read, #all), out
    end
    local title, items = rows()
    menu = Menu:new{
        name = "PixelReads", title = title, item_table = items,
        width = Screen:getWidth(), height = Screen:getHeight(),
        covers_fullscreen = true, is_borderless = true, is_popout = false,
        onMenuSelect = function(_, item)
            local i, dialog = item.article, nil
            local function button(text, work)
                return { { text = text, callback = function() UIManager:close(dialog); work() end } }
            end
            dialog = ButtonDialog:new{
                title = i.title, title_align = "center",
                buttons = {
                    button(i.path and "Open" or "Save as book", function() UIManager:close(menu); open(i) end),
                    button(i.state == "read" and "Mark as unread" or "Mark as read", function()
                        Reads.setRead(i.url, i.state ~= "read")
                        local t, new = rows()
                        menu:switchItemTable(t, new, -1) -- stays on this page
                        changed()
                    end),
                },
            }
            UIManager:show(dialog)
            return true
        end,
    }
    menu.close_callback = function() UIManager:close(menu) end
    UIManager:show(menu)
end

return Reads
