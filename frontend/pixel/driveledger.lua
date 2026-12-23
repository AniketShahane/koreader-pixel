--[[--
What Drive sync knows about each book: a small ledger on the Kindle.

Sync used to ask only "is there a file with this name in the home folder?".
So a deleted book came back at the next sync, and a renamed or moved one was
downloaded a second time. The ledger follows each Drive file by its Drive ID,
which stays the same when the file is renamed in Drive:

    settings/pixel_drive_books.lua
    books[drive id] = {
        state = "here"     downloaded, or found on the Kindle; `path` says where
              | "deleted"  you deleted it in KOReader: don't download it again
        path, name, size, md5, url (saved links), deleted_at
    }
    pending = deletes of files the ledger had no ID for (say, a book deleted
              before the first sync with a ledger). The next sync matches them to
              Drive files by name, then forgets them.

Rules:
* Only a delete made in KOReader counts as "deleted". A book that is missing
  for any other reason is looked for elsewhere in the library, and downloaded
  again if it isn't there.
* A file that exists always wins over a "deleted" mark.
* A new upload has a new ID, so putting a deleted book in Drive again works.
* Several Drive files can share one path (copies of the same book). Deleting
  the book marks them all, so a copy can't bring it back.

Only the main process writes the ledger. Sync runs in a helper process, which
reads it and hands its changes back (see Ledger.apply).
]]

local DataStorage = require("datastorage")
local LuaSettings = require("luasettings")
local ffiUtil = require("ffi/util")
local lfs = require("libs/libkoreader-lfs")
local util = require("util")

local Ledger = {}

-- Folders on a Kindle that hold programs and system files, not books.
Ledger.NOT_BOOKS = {
    koreader = true, extensions = true, system = true, fonts = true, dictionaries = true,
    audible = true, voice = true, kmc = true, libkh = true, jobman = true,
    ["lost+found"] = true,
}

function Ledger.file() return DataStorage:getSettingsDir() .. "/pixel_drive_books.lua" end

local function open()
    local s = LuaSettings:open(Ledger.file())
    s.data.books = s.data.books or {}
    s.data.pending = s.data.pending or {}
    s.data.seq = s.data.seq or 0
    return s
end

local store
local function main()
    if not store then store = open() end
    return store
end

--- A fresh copy from disk, for the sync process.
function Ledger.snapshot() return open().data end

local function isFile(path) return path ~= nil and lfs.attributes(path, "mode") == "file" end
local function baseName(path) return path:match("([^/]+)/*$") end

--- One spelling per file, also for files that are already gone.
-- Kindles have two names for the same storage, /mnt/us and /mnt/base-us, and
-- realpath has been seen to give one on some days and the other on others.
local function canon(path)
    path = path:gsub("(.)/+$", "%1")
    local dir, base = path:match("^(.*)/([^/]+)$")
    if not dir then return path end
    path = (ffiUtil.realpath(dir ~= "" and dir or "/") or dir):gsub("/$", "") .. "/" .. base
    if path:sub(1, 13) == "/mnt/base-us/" and lfs.attributes("/mnt/us", "mode") == "directory" then
        path = "/mnt/us/" .. path:sub(14)
    end
    return path
end
Ledger.canon = canon

--- Are these two paths the same file?
function Ledger.samePath(a, b)
    return a == b or (a and b and baseName(a) == baseName(b) and canon(a) == canon(b)) or false
end

local function under(path, dir) return path:sub(1, #dir + 1) == dir .. "/" end

---------------------------------------------------------------------------
-- Called when you delete, move or rename something in KOReader
---------------------------------------------------------------------------

--- Is this book (or a book in this folder) one that Drive sync knows?
function Ledger.isFromDrive(path)
    path = canon(path)
    for _, b in pairs(main().data.books) do
        if b.path and (b.path == path or under(b.path, path)) then return true end
    end
    return false
end

--- Call just before deleting a file or folder. Returns a function that takes
-- the marks back, for when the delete fails.
function Ledger.deleting(path)
    path = canon(path)
    local s = main()
    local now = os.time()
    local marked, added = {}, {}
    local gone = {} -- the book files about to disappear
    if isFile(path) then
        gone[path] = true
    else
        util.findFiles(path, function(f) gone[canon(f)] = true end, true)
    end
    for _, b in pairs(s.data.books) do
        if b.state == "here" and b.path and (b.path == path or under(b.path, path)) then
            b.state, b.deleted_at = "deleted", now
            marked[b] = true
            gone[b.path] = nil
        end
    end
    if require("pixel/drive").getFolderId() then
        for f in pairs(gone) do
            if not f:find("%.sdr/") then
                s.data.seq = s.data.seq + 1
                local p = { path = f, name = baseName(f), at = now, seq = s.data.seq }
                table.insert(s.data.pending, p)
                added[p] = true
            end
        end
    end
    if next(marked) or next(added) then s:flush() end
    return function()
        for b in pairs(marked) do
            -- a folder can be half deleted: only take back what's still there
            if isFile(b.path) then b.state, b.deleted_at = "here", nil end
        end
        for i = #s.data.pending, 1, -1 do
            local p = s.data.pending[i]
            if added[p] and isFile(p.path) then table.remove(s.data.pending, i) end
        end
        if next(marked) or next(added) then s:flush() end
    end
end

--- A file or folder was moved or renamed.
function Ledger.moved(from, to)
    from, to = canon(from), canon(to)
    local s = main()
    local changed
    for _, b in pairs(s.data.books) do
        if b.state == "here" and b.path then
            if b.path == from then
                b.path, changed = to, true
            elseif under(b.path, from) then
                b.path, changed = to .. b.path:sub(#from + 1), true
            end
        end
    end
    if changed then s:flush() end
end

---------------------------------------------------------------------------
-- Deleted books: list them, bring one back
---------------------------------------------------------------------------

--- { {name=, path=, deleted_at=}, ... }, latest first; copies of one book count once.
function Ledger.deletedBooks()
    local by_path, list = {}, {}
    for _, b in pairs(main().data.books) do
        if b.state == "deleted" and not by_path[b.path] then
            by_path[b.path] = true
            table.insert(list, { name = baseName(b.path), path = b.path, deleted_at = b.deleted_at or 0 })
        end
    end
    table.sort(list, function(a, b)
        if a.deleted_at ~= b.deleted_at then return a.deleted_at > b.deleted_at end
        return a.name < b.name
    end)
    return list
end

--- Forget that a book was deleted, so the next sync downloads it.
function Ledger.restore(path)
    local s = main()
    for id, b in pairs(s.data.books) do
        if b.state == "deleted" and b.path == path then s.data.books[id] = nil end
    end
    for i = #s.data.pending, 1, -1 do
        if s.data.pending[i].name == baseName(path) then table.remove(s.data.pending, i) end
    end
    s:flush()
end

---------------------------------------------------------------------------
-- For the sync itself
---------------------------------------------------------------------------

--- Was a file with this path or name deleted since the last sync?
function Ledger.pendingDelete(data, path)
    local name = baseName(path)
    for _, p in ipairs(data.pending) do
        if p.path == path or p.name == name then return p end
    end
end

--- Store what a sync found out. `seq`: the last delete the sync knew about.
function Ledger.apply(changes, seq)
    local s = main()
    local changed
    for _, c in ipairs(changes or {}) do
        local cur = s.data.books[c.id]
        local new = { state = c.state, path = c.path, name = c.name, size = c.size, md5 = c.md5,
            url = c.url, deleted_at = c.deleted_at }
        if c.state == "here" and not isFile(c.path) then
            -- Deleted while the sync was running?
            local p = Ledger.pendingDelete(s.data, c.path)
            if cur and cur.state == "deleted" then
                new = cur
            elseif p then
                new.state, new.deleted_at = "deleted", p.at
            end
        end
        s.data.books[c.id] = new
        changed = true
    end
    for i = #s.data.pending, 1, -1 do
        if s.data.pending[i].seq <= (seq or 0) then
            table.remove(s.data.pending, i)
            changed = true
        end
    end
    if changed then s:flush() end
end

-- Every book file in the library: by name and by size.
local Index = {}
Index.__index = Index

function Ledger.index(root)
    local self = setmetatable({ by_name = {}, by_size = {} }, Index)
    local data_dir = baseName(DataStorage:getDataDir())
    local function scan(dir)
        local ok, iter, obj = pcall(lfs.dir, dir)
        if not ok then return end
        for f in iter, obj do
            if f:sub(1, 1) ~= "." then
                local path = dir .. "/" .. f
                local attr = lfs.attributes(path) or {}
                if attr.mode == "directory" then
                    if not (Ledger.NOT_BOOKS[f:lower()] or f == data_dir or f:match("%.sdr$")) then scan(path) end
                elseif attr.mode == "file" and not f:match("%.part$") then
                    self:add(path, attr.size)
                end
            end
        end
    end
    scan((canon(root)))
    return self
end

function Index:add(path, size)
    local name = baseName(path)
    self.by_name[name] = self.by_name[name] or {}
    table.insert(self.by_name[name], path)
    self.by_size[size] = self.by_size[size] or {}
    table.insert(self.by_size[size], path)
end

--- A book with this name, anywhere in the library.
function Index:named(name)
    for _, path in ipairs(self.by_name[name] or {}) do
        if isFile(path) then return path end
    end
end

local function sameBytes(a, b)
    local fa, fb = io.open(a, "rb"), io.open(b, "rb")
    local same = fa ~= nil and fb ~= nil
    while same do
        local ca, cb = fa:read(65536), fb:read(65536)
        same = ca == cb
        if ca == nil then break end
    end
    if fa then fa:close() end
    if fb then fb:close() end
    return same
end

--- Another file with exactly the same content as `path`.
function Index:copyOf(path)
    for _, other in ipairs(self.by_size[lfs.attributes(path, "size")] or {}) do
        if other ~= path and isFile(other) and sameBytes(path, other) then return other end
    end
end

--- Where a book went that isn't at its `path` any more (moved over USB, say).
-- `taken`: paths that belong to other Drive files.
function Index:find(book, taken)
    for _, path in ipairs(book.md5 and self.by_size[book.size] or {}) do
        if isFile(path) and util.partialMD5(path) == book.md5 then return path end
    end
    for _, path in ipairs(self.by_name[baseName(book.path)] or {}) do
        if isFile(path) and not taken[path] then return path end
    end
end

return Ledger
