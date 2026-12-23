--[[--
This module helps with retrieving version information.
]]

local VERSION_LOG_FILE = "version.log"

local Version = {}

--- Returns current KOReader git-rev.
-- @treturn string full KOReader git-rev such as `v2015.11-982-g704d4238`
function Version:getCurrentRevision()
    if not self.rev then
        local rev_file = io.open("git-rev", "r")
        if rev_file then
            self.rev = rev_file:read("*line")
            rev_file:close()
        end
        -- sanity check in case `git describe` failed
        if self.rev == "fatal: No names found, cannot describe anything." then
            self.rev = nil
        end
    end
    return self.rev
end

--- Returns normalized version of KOReader git-rev input string.
-- @string rev full KOReader git-rev such as `v2015.11-982-g704d4238`
-- @treturn int version in the form of a 12 digit number such as `201511000982`
-- @treturn string short git commit version hash such as `704d4238`
function Version:getNormalizedVersion(rev)
    if not rev then return end
    local year, month, point, revision = rev:match("v(%d%d%d%d)%.(%d%d)%.?(%d?%d?)-?(%d*)")

    year = tonumber(year)
    month = tonumber(month)
    point = tonumber(point)
    revision = tonumber(revision)

    local commit = rev:match("-%d*-g(%x*)[%d_%-]*")
    -- NOTE: * 10000 to handle at most 9999 commits since last tag ;).
    return ((year or 0) * 100 + (month or 0)) * 1000000 + (point or 0) * 10000 + (revision or 0), commit
end

function Version:getCurrentPlatform()
    local rev = self:getCurrentRevision()
    return rev and rev:match("_([a-z][^_]*)")
end

--- Extracts the Pixel build number from a build stamp or package name.
-- @string str for example `202612230731-g9ddd430` or `koreader-pixel-kindlehf-202612230731-g9ddd430.tar.xz`
-- @treturn int build number: the commit's UTC time as `YYYYmmddHHMM`, or nil
function Version:parsePixelBuild(str)
    local build = str and str:match("%f[%d](%d%d%d%d%d%d%d%d%d%d%d%d)%-g%x+")
    return tonumber(build)
end

--- Returns the Pixel build number of this install.
-- @treturn int build number, or nil for an install without a build stamp
function Version:getPixelBuild()
    if not self.pixel_build then
        local build_file = io.open("pixel-build", "r")
        if build_file then
            self.pixel_build = self:parsePixelBuild(build_file:read("*line"))
            build_file:close()
        end
    end
    return self.pixel_build
end

--- Formats a Pixel build number for display.
-- @int build build number such as `202612230731`
-- @treturn string for example `2026-12-23 07:31 UTC`, or `unknown`
function Version:formatPixelBuild(build)
    if not build or build == 0 then return "unknown" end
    return (("%012d"):format(build):gsub("^(%d%d%d%d)(%d%d)(%d%d)(%d%d)(%d%d)$", "%1-%2-%3 %4:%5 UTC"))
end

--- Returns current version of KOReader.
-- @treturn int version in the form of a 12 digit number such as `201511000982`
-- @treturn string short git commit version hash such as `704d4238`
-- @see getNormalizedVersion
function Version:getNormalizedCurrentVersion()
    if not self.version or not self.commit then
        self.version, self.commit = self:getNormalizedVersion(self:getCurrentRevision())
    end
    return self.version, self.commit
end

--- Returns current version of KOReader, in short form.
-- @treturn string version, without the git details (i.e., at most YYYY.MM.P-R)
function Version:getShortVersion()
    if not self.short then
        local rev = self:getCurrentRevision()
        if (not rev or rev == "") then return "unknown" end
        local year, month, point, revision = rev:match("v(%d%d%d%d)%.(%d%d)%.?(%d?%d?)-?(%d*)")
        self.short = year .. "." .. month
        if point and point ~= "" then
            self.short = self.short .. "." .. point
        end
        if revision and revision ~= "" then
            self.short = self.short .. "-" .. revision
        end
    end
    return self.short
end

--- Get last line in `VERSION_LOG_FILE`.
-- @treturn last line in `VERSION_LOG_FILE` or an empty string
function Version:getLastLogLine()
    local log_file = io.open(VERSION_LOG_FILE, "r")
    local last_log_line
    if log_file then
        for line in log_file:lines() do
            last_log_line = line
        end
        log_file:close()
    end

    return last_log_line or ""
end

--- Append text to a `VERSION_LOG_FILE`.
-- @string text text to be appended
function Version:appendToLogFile(text)
    local log_file = io.open(VERSION_LOG_FILE, "a")
    if not log_file then
        return
    end
    log_file:write(text, "\n")
    log_file:close()
    return true
end

--- Updates `VERSION_LOG_FILE` and keep the file small
-- @string model device model (may contain spaces)
function Version:updateVersionLog(current_model)
    local last_line = Version:getLastLogLine()

    local dummy, dummy, last_version, last_model = last_line:match("(.-), (.-), (.-), (.-)$")
    self.last_version = last_version or "last version not found"
    self.last_model = last_model or "last model not found"

    if self.rev ~= last_version or current_model ~= last_model then
        -- Appends KOReader git-rev, model and current date to the `VERSION_LOG_FILE`
        -- in the format 'YYYY-mm-dd, HH:MM:SS, git-rev, model'
        self:appendToLogFile(os.date("%Y-%m-%d, %X, ") .. self.rev .. ", " .. current_model)
    end
end

return Version
