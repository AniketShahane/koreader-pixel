describe("Titles in the Pixel library", function()
    local DataStorage, DefaultCover, Library, lfs, saved_links

    local function read(path)
        local f = io.open(path, "rb")
        if not f then return nil end
        local text = f:read("*a")
        f:close()
        return text
    end

    setup(function()
        require("commonrequire")
        DataStorage = require("datastorage")
        lfs = require("libs/libkoreader-lfs")
        saved_links = DataStorage:getSettingsDir() .. "/pixel_saved_links.lua"
        assert.is_nil(lfs.attributes(saved_links, "mode")) -- the test makes its own
        DefaultCover = require("pixel/defaultcover")
        Library = require("pixel/library")
    end)

    teardown(function()
        os.remove(saved_links)
        os.remove(saved_links .. ".old")
        package.unload("pixel/defaultcover")
        package.unload("pixel/library")
    end)

    -- What a tile shows for a file whose metadata says `meta` (or nothing).
    local function shown(path, meta)
        local title = meta or Library.fileTitle(path)
        return Library.shortTitle(DefaultCover.displayTitle(path, title))
    end

    it("keeps the title of a Substack article, not its author", function()
        local path = "/nowhere/Why we stopped making Einsteins - by Erik Hoel.epub"
        for _, known in ipairs({ false, true }) do
            if known then DefaultCover.rememberLink(path, "https://example.com/p/einsteins") end
            local title, author = Library.fileTitle(path)
            assert.are.same("Why we stopped making Einsteins", title)
            assert.are.same("Erik Hoel", author)
            assert.are.same("Why we stopped making Einsteins", shown(path))
            assert.are.same("Why we stopped making Einsteins",
                shown(path, "Why we stopped making Einsteins - by Erik Hoel"))
        end
        assert.is_truthy(read(saved_links))
    end)

    it("copes with a publication after the author, and an author longer than the title", function()
        assert.are.same("The Intellectual Obesity Crisis",
            shown("/nowhere/The Intellectual Obesity Crisis - by Gurwinder - The Prism.epub"))
        local path = "/nowhere/Abyss - by A Person With A Long Name.epub"
        DefaultCover.rememberLink(path, "https://example.com/p/abyss")
        assert.are.same("Abyss", DefaultCover.describe(path, "Abyss - by A Person With A Long Name").title)
    end)

    it("keeps the title of a saved page that ends in its site's name", function()
        local path = "/nowhere/Learning By Writing - Cold Takes.epub"
        DefaultCover.rememberLink(path, "https://example.com/learning")
        assert.are.same("Learning By Writing", shown(path))
    end)

    it("still reads other files as Author - Title", function()
        local title, author = Library.fileTitle("/nowhere/Herman Melville - Moby-Dick.txt")
        assert.are.same("Moby-Dick", title)
        assert.are.same("Herman Melville", author)
        assert.are.same("By Night in Chile", (Library.fileTitle("/nowhere/Roberto Bolano - By Night in Chile.txt")))
        title, author = Library.fileTitle("/nowhere/Notes.txt")
        assert.are.same("Notes", title)
        assert.is_nil(author)
    end)
end)
