describe("Pixel watch", function()
    local Watch, time, now
    setup(function()
        require("commonrequire")
        time = require("ui/time")
        Watch = require("pixel/watch")
    end)
    before_each(function()
        os.remove(Watch.file())
        Watch.reset()
        now = os.time()
    end)

    it("should count what is on the list and drop everything else", function()
        Watch.count("wakes")
        Watch.count("wakes", 2)
        Watch.count("Moby Dick")
        Watch.took("Moby Dick", 3)
        Watch.took("tap", "Moby Dick")
        local r = Watch.report()
        assert.is_truthy(r:find("woken: 3", 1, true))
        assert.is_nil(r:find("Moby", 1, true))
        assert.is_nil(Watch.broken)
    end)

    it("should say how long things took and how many were slow", function()
        for _, s in ipairs{ 0.5, 0.5, 5 } do Watch.took("tap", s) end
        assert.is_truthy(Watch.report():find("tap or key until the screen was ready: 3x, usually 2.0 s, worst 5.0 s, 1 over 2.0 s", 1, true))
    end)

    it("should keep counts on disk, for eight days", function()
        Watch.count("wakes")
        Watch.save()
        Watch.reset()
        assert.is_truthy(Watch.report():find("woken: 1", 1, true))
        local days = {}
        for d = 1, 12 do days[string.format("2020-01-%02d", d)] = { n = {}, t = {}, p = {}, slow = {} } end
        local s = require("luasettings"):open(Watch.file())
        s.data.days = days
        s:flush()
        Watch.reset()
        Watch.count("wakes")
        assert.is_nil(Watch.report():find("2020-01-05", 1, true))
        assert.is_truthy(Watch.report():find("2020-01-06", 1, true))
    end)

    it("should know a stop that wasn't a normal one", function()
        Watch.started()
        Watch.closed()
        Watch.reset()
        Watch.started()
        assert.is_nil(Watch.report():find("without closing", 1, true))
        Watch.reset()
        Watch.started()
        assert.is_truthy(Watch.report():find("without closing: a crash, or killed: 1", 1, true))
    end)

    it("should remember since when a Drive file is missing, and never name it", function()
        local res = { added = {}, skipped = 3, deleted = 1, listed = 6, folders = 0, nameless = 0,
            missing = { SECRETID1 = "timeout", SECRETID2 = "not a link" } }
        Watch.synced(res, 4)
        local code = Watch.code("SECRETID1")
        require("luasettings"):open(Watch.file())
        res.missing.SECRETID2 = nil
        local real = os.time
        os.time = function(t) return t and real(t) or now + 7200 end -- luacheck: ignore
        Watch.synced(res, 4)
        os.time = real -- luacheck: ignore
        local r = Watch.reportDrive(now + 7200, function(why) return why end)
        assert.is_truthy(r:find(code .. " for 2.0 h: timeout", 1, true))
        assert.is_truthy(r:find("not here: 1", 1, true))
        assert.is_truthy(r:find("6 files in the folder, 3 here, 1 deleted", 1, true))
        assert.is_nil(r:find("SECRETID", 1, true))
    end)

    it("should notice titles that are wrong", function()
        assert.is_equal("title is only the author", Watch.badTitle("by Jane Doe", true))
        assert.is_equal("no title", Watch.badTitle(" "))
        assert.is_equal("title is an address", Watch.badTitle("https://example.com/a"))
        assert.is_equal("title has codes in it", Watch.badTitle("Cats &amp; Dogs"))
        assert.is_equal("title has broken letters", Watch.badTitle("It\195\162\226\130\172\226\132\162s here"))
        assert.is_equal("looks like an error page", Watch.badTitle("Just a moment...", true))
        assert.is_equal("title is a file name", Watch.badTitle("report_final_v2_new"))
        for _, t in ipairs{ "Dune", "By the Sea", "1984", "Error", "Catch-22", "L'\195\137tranger", "R&D", "The Unknown Soldier" } do
            assert.is_nil(Watch.badTitle(t))
        end
    end)

    it("should count a warning by its place, not its text", function()
        Watch.place("warning at")
        local r = Watch.report()
        assert.is_truthy(r:find("warning at", 1, true))
    end)

    it("should notice when waking brought nothing new", function()
        local Brief = require("pixel/brief")
        local f = assert(io.open(Brief.feedFile(), "w"))
        f:write("https://script.google.com/macros/s/AKfy/exec?key=a1\n", ("ab"):rep(32), "\n")
        f:close()
        local since, long = Watch.since, 40
        Watch.since = function() return long end
        Brief.refresh(function() end)
        Brief.stop()
        long = 5 -- a short look is nobody's failure
        Brief.refresh(function() end)
        Brief.stop()
        Brief.refresh(function() end)
        long = 40
        Brief.noteFresh()
        Brief.stop()
        Watch.since = since
        os.remove(Brief.feedFile())
        local r = Watch.report()
        assert.is_truthy(r:find("no new data came: 1", 1, true))
        assert.is_truthy(r:find("because Wi-Fi wasn't there: 1", 1, true))
        assert.is_truthy(r:find("new data on the dashboard after waking: 1x", 1, true))
    end)
end)
