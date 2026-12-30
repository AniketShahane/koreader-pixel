describe("Pixel Drive sync ledger", function()
    local DataStorage, Drive, FileManager, Ledger, lfs, util
    local root, home, drive, downloads

    local function write(path, content)
        local f = assert(io.open(path, "wb"))
        f:write(content)
        f:close()
    end
    local function exists(name) return lfs.attributes(home .. "/" .. name, "mode") == "file" end
    local function sync()
        downloads = {}
        local res = assert(Drive.sync())
        -- the result travels between processes as JSON
        local json = require("rapidjson")
        res = json.decode(json.encode(res))
        Drive.finishSync(res)
        return res
    end
    local function delete(name)
        assert.is_true(FileManager:deleteFile(home .. "/" .. name, lfs.attributes(home .. "/" .. name, "mode") == "file"))
    end
    -- KOReader was closed and opened again: nothing is remembered but the files.
    local function restart()
        package.unload("pixel/driveledger")
        package.unload("pixel/drive")
        package.unload("apps/filemanager/filemanager")
        Ledger = require("pixel/driveledger")
        Drive = require("pixel/drive")
        FileManager = require("apps/filemanager/filemanager")
        Drive.getFolderId = function() return "folder" end
        Drive.getKey = function() end
        Drive.targetDir = function() return home end
        Drive.list = function()
            local files = {}
            for _, f in ipairs(drive) do table.insert(files, { id = f.id, name = f.name, google = f.google }) end
            return files
        end
        Drive.download = function(f, path)
            for _, d in ipairs(drive) do
                if d.id == f.id then
                    table.insert(downloads, f.id)
                    if d.during then d.during() end
                    if d.broken then return nil, "download was cut short" end
                    write(path, d.content or d.id)
                    return true
                end
            end
        end
    end

    setup(function()
        require("commonrequire")
        DataStorage = require("datastorage")
        lfs = require("libs/libkoreader-lfs")
        util = require("util")
        root = DataStorage:getDataDir() .. "/pixel_drive_test"
    end)

    before_each(function()
        require("ffi/util").purgeDir(root)
        home = root .. "/home"
        util.makePath(home .. "/documents")
        home = require("ffi/util").realpath(home)
        restart()
        os.remove(Ledger.file())
        os.remove(Ledger.file() .. ".old")
        restart()
        drive = { { id = "id-a", name = "A.epub" }, { id = "id-b", name = "B.epub" } }
    end)

    teardown(function()
        os.remove(Ledger.file())
        os.remove(Ledger.file() .. ".old")
        require("ffi/util").purgeDir(root)
        package.unload("pixel/driveledger")
        package.unload("pixel/drive")
        package.unload("apps/filemanager/filemanager")
    end)

    it("downloads new books once", function()
        assert.are.same(2, #sync().added)
        assert.are.same(2, sync().skipped)
        assert.are.same({}, downloads)
    end)

    it("doesn't bring back a deleted book, also after a restart", function()
        sync()
        delete("A.epub")
        for _ = 1, 2 do
            local res = sync()
            assert.are.same(1, res.deleted)
            assert.are.same({}, downloads)
            assert.is_false(exists("A.epub"))
            assert.is_true(exists("B.epub"))
            restart()
        end
    end)

    it("keeps a book deleted that was renamed in Drive", function()
        sync()
        delete("A.epub")
        drive[1].name = "A better name.epub"
        sync()
        assert.are.same({}, downloads)
    end)

    it("downloads a book again that went missing any other way", function()
        sync()
        os.remove(home .. "/A.epub")
        sync()
        assert.are.same({ "id-a" }, downloads)
        assert.is_true(exists("A.epub"))
    end)

    it("tries a failed download again", function()
        drive[1].broken = true
        assert.is_truthy(sync().failed["A.epub"])
        drive[1].broken = nil
        sync()
        assert.are.same({ "id-a" }, downloads)
    end)

    it("doesn't mark a book as deleted when deleting it failed", function()
        sync()
        local undelete = Ledger.deleting(home .. "/A.epub")
        assert.are.same(1, #Ledger.deletedBooks())
        undelete()
        assert.are.same(0, #Ledger.deletedBooks())
    end)

    it("remembers books deleted before the first sync with a ledger", function()
        write(home .. "/A.epub", "old copy")
        delete("A.epub")
        sync()
        assert.are.same({ "id-b" }, downloads)
        restart()
        sync()
        assert.are.same({}, downloads)
    end)

    it("forgets deletes of books that aren't in Drive", function()
        write(home .. "/C.epub", "from USB")
        delete("C.epub")
        sync()
        table.insert(drive, { id = "id-c", name = "C.epub" })
        sync()
        assert.are.same({ "id-c" }, downloads)
    end)

    it("downloads a deleted book that was uploaded to Drive again", function()
        sync()
        delete("A.epub")
        sync()
        drive[1] = { id = "id-a2", name = "A.epub" }
        sync()
        assert.are.same({ "id-a2" }, downloads)
    end)

    it("doesn't let a copy in Drive bring a deleted book back", function()
        drive = { { id = "1", name = "A.epub", content = "same" }, { id = "2", name = "A.epub", content = "same" },
            { id = "3", name = "A (1).epub", content = "same" } }
        assert.are.same({ "A.epub" }, sync().added)
        assert.is_false(exists("A (1).epub"))
        delete("A.epub")
        assert.are.same(1, #Ledger.deletedBooks())
        assert.are.same(3, sync().deleted)
        assert.are.same({}, downloads)
    end)

    it("doesn't download renamed or moved books again", function()
        sync()
        assert.is_true(FileManager:moveFile(home .. "/A.epub", home .. "/Renamed.epub"))
        assert.is_true(FileManager:moveFile(home .. "/B.epub", home .. "/documents"))
        sync()
        assert.are.same({}, downloads)
        assert.is_true(FileManager:moveFile(home .. "/documents", home .. "/shelf"))
        sync()
        assert.are.same({}, downloads)
        delete("shelf/B.epub")
        delete("Renamed.epub")
        assert.are.same(2, sync().deleted)
        assert.are.same({}, downloads)
    end)

    it("finds books that were moved or renamed over USB", function()
        sync()
        assert(os.rename(home .. "/A.epub", home .. "/documents/A.epub"))
        assert(os.rename(home .. "/B.epub", home .. "/documents/Other name.epub"))
        sync()
        assert.are.same({}, downloads)
        delete("documents/Other name.epub")
        assert.are.same(1, sync().deleted)
    end)

    it("doesn't add a second copy of a book copied over USB", function()
        write(home .. "/documents/Book A.epub", "id-a")
        assert.are.same({ "B.epub" }, sync().added)
        assert.is_false(exists("A.epub"))
        assert.is_true(exists("documents/Book A.epub"))
        sync()
        assert.are.same({}, downloads)
    end)

    it("keeps different books with the same name in different folders", function()
        write(home .. "/documents/A.epub", "another book")
        sync()
        assert.is_true(exists("A.epub"))
    end)

    it("marks every book in a deleted folder", function()
        sync()
        assert.is_true(FileManager:moveFile(home .. "/A.epub", home .. "/documents"))
        Ledger.deleting(home .. "/documents")
        require("ffi/util").purgeDir(home .. "/documents")
        assert.are.same(1, sync().deleted)
        assert.are.same({}, downloads)
    end)

    it("notices deletes made while a sync is running", function()
        write(home .. "/B.epub", "already here")
        drive[1].during = function() delete("B.epub") end
        sync()
        assert.are.same({ "id-a" }, downloads)
        drive[1].during = nil
        sync()
        assert.are.same({}, downloads)
        assert.is_false(exists("B.epub"))
    end)

    it("notices when a book is deleted before the sync that brought it ends", function()
        drive[2].during = function() delete("A.epub") end
        sync()
        drive[2].during = nil
        sync()
        assert.are.same({}, downloads)
        assert.is_false(exists("A.epub"))
    end)

    it("brings a deleted book back when asked", function()
        sync()
        delete("A.epub")
        sync()
        Ledger.restore(Ledger.deletedBooks()[1].path)
        sync()
        assert.are.same({ "id-a" }, downloads)
        assert.are.same(0, #Ledger.deletedBooks())
    end)

    it("knows a book by any spelling of its path", function()
        sync()
        os.execute("ln -s home '" .. root .. "/link'")
        assert.is_true(Ledger.samePath(root .. "/link/A.epub", home .. "/A.epub"))
        assert.is_false(Ledger.samePath(root .. "/link/A.epub", home .. "/B.epub"))
        assert.is_true(FileManager:deleteFile(root .. "/link/A.epub", true))
        assert.are.same(1, sync().deleted)
        assert.are.same({}, downloads)
    end)

    it("does nothing when the book folder isn't there", function()
        sync()
        home = root .. "/nowhere"
        assert.is_nil(Drive.sync())
    end)

    describe("saved links", function()
        local orig_request
        local answers, asked

        before_each(function()
            local http = require("socket.http")
            orig_request = http.request
            asked = {}
            http.request = function(req)
                table.insert(asked, req.url)
                local a = answers[req.url]
                if not a then return nil, "network unreachable" end
                if a.body then req.sink(a.body) end
                return 1, a.code or 200, a.headers or {}
            end
        end)

        after_each(function() require("socket.http").request = orig_request end)

        it("are a link alone, or the file's title and a link", function()
            local url = "https://share.google/abc"
            local name = "How to think in writing - by Henrik Karlsson"
            assert.are.same(url, Drive.parseLink(url, name))
            assert.are.same(url, Drive.parseLink("\239\187\191" .. url .. "\n", name))
            assert.are.same(url, Drive.parseLink(name .. " " .. url, name))
            assert.are.same(url, Drive.parseLink(name .. "\n\n" .. url .. "\n", name))
            assert.are.same(url, Drive.parseLink("What's next? A guide: " .. url, "Whats next_ A guide"))
            assert.are.same(url, Drive.parseLink(name .. ", continued " .. url, name .. "..."))
        end)

        it("aren't notes that mention a link", function()
            local url = "https://example.com/a"
            assert.is_nil(Drive.parseLink("Remember to read this " .. url, "Shopping"))
            assert.is_nil(Drive.parseLink("Shopping list: milk, and see " .. url, "Shopping"))
            assert.is_nil(Drive.parseLink("Shopping " .. url .. " and milk", "Shopping"))
            assert.is_nil(Drive.parseLink("Shopping " .. url .. " " .. url, "Shopping"))
            assert.is_nil(Drive.parseLink("Remember this " .. url, ""))
            assert.is_nil(Drive.parseLink("Remember this " .. url))
            assert.is_nil(Drive.parseLink("Shopping", "Shopping"))
        end)

        it("follow Google's share links to the page", function()
            answers = {
                ["https://share.google/abc"] = { code = 302, headers = { location = "https://www.google.com/share.google?q=abc" } },
                ["https://www.google.com/share.google?q=abc"] = { code = 301, headers = { location = "https://example.com/p/x" } },
                ["https://share.google/page"] = { code = 200, body = "<html>" },
            }
            assert.are.same("https://example.com/p/x", Drive.resolveLink("https://share.google/abc"))
            assert.are.same(2, #asked)
            local url, err = Drive.resolveLink("https://share.google/page")
            assert.is_nil(url)
            assert.is_truthy(err)
            assert.is_nil((Drive.resolveLink("https://share.google/gone")))
            asked = {}
            assert.are.same("https://example.com/share.google/x", Drive.resolveLink("https://example.com/share.google/x"))
            assert.are.same("https://www.google.com/about", Drive.resolveLink("https://www.google.com/about"))
            assert.are.same({}, asked)
        end)

        it("arrive as articles, with the page's own address", function()
            local name = "How to think in writing - by Henrik Karlsson"
            local function onDrive(id, text)
                answers["https://drive.usercontent.google.com/download?id=" .. id .. "&export=download&confirm=t"] = { body = text }
            end
            answers = { ["https://share.google/abc"] = { code = 302, headers = { location = "https://example.com/p/x" } } }
            onDrive("id-l", name .. " https://share.google/abc")
            onDrive("id-n", "Milk, and see https://example.com/a")
            onDrive("id-g", "Gone https://share.google/gone")
            drive = { { id = "id-l", name = name }, { id = "id-n", name = "Shopping" }, { id = "id-g", name = "Gone" } }
            local saved = {}
            Drive.saveArticle = function(url, path)
                table.insert(saved, url)
                write(path, "article")
                return true
            end
            local res = sync()
            assert.are.same({ "https://example.com/p/x" }, saved)
            assert.are.same({ name .. ".epub" }, res.added)
            assert.are.same(1, res.others)
            assert.is_truthy(res.failed["Gone"])
            assert.is_true(exists(name .. ".epub"))
            assert.are.same({}, sync().added)
            assert.are.same(1, #saved)
        end)
    end)
end)
