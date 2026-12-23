describe("History with the Kindle's two names for one folder", function()
    local DataStorage, ReadHistory, lfs, util
    local history_file, orig_attributes

    local function load(entries)
        util.writeToFile(require("dump")(entries), history_file, true, true)
        package.unload("readhistory")
        ReadHistory = require("readhistory")
    end
    local function names()
        local t = {}
        for _, v in ipairs(ReadHistory.hist) do table.insert(t, v.text .. "@" .. v.time) end
        return t
    end

    setup(function()
        require("commonrequire")
        DataStorage = require("datastorage")
        lfs = require("libs/libkoreader-lfs")
        util = require("util")
        history_file = DataStorage:getDataDir() .. "/history.lua"
    end)

    before_each(function()
        orig_attributes = orig_attributes or lfs.attributes
        lfs.attributes = function(path, what) -- as on a Kindle
            if path == "/mnt/us" then return what and "directory" or { mode = "directory" } end
            return orig_attributes(path, what)
        end
    end)

    teardown(function()
        lfs.attributes = orig_attributes
        os.remove(history_file)
        os.remove(history_file .. ".old")
        package.unload("readhistory")
    end)

    it("lists a book once, with its latest time", function()
        load({
            { time = 40, file = "/mnt/base-us/Dune.epub" },
            { time = 30, file = "/mnt/us/Emma.epub" },
            { time = 20, file = "/mnt/us/Dune.epub" },
            { time = 10, file = "/mnt/us/documents/Dune.epub" },
        })
        assert.are.same({ "Dune.epub@40", "Emma.epub@30", "Dune.epub@10" }, names())
    end)

    it("finds a book by either name", function()
        load({ { time = 30, file = "/mnt/us/Emma.epub" }, { time = 20, file = "/mnt/us/Dune.epub" } })
        assert.are.same(2, ReadHistory:getIndexByFile("/mnt/base-us/Dune.epub"))
        assert.is_nil(ReadHistory:getIndexByFile("/mnt/base-us/documents/Dune.epub"))
    end)
end)
