--[[--
Pixel theme plugin: connects the Pixel modules (frontend/pixel/) to the
reader and adds a "Pixel theme" menu at the top of Settings.

In the reader it:
* adds the title/chapter header and the PG / chapter-squares / MIN footer;
* makes long-pressing a word open the Claude "Explain" box (instead of the
  dictionary; the box has a DICT button for the dictionary);
* adds "Explain" to the menu you get after selecting several words;
* opens the Pixel OPTIONS menu when you tap the bottom of the page.

The library and sleep screen are themed by the core hooks, not here.
]]

local ConfirmBox = require("ui/widget/confirmbox")
local DataStorage = require("datastorage")
local InfoMessage = require("ui/widget/infomessage")
local InputDialog = require("ui/widget/inputdialog")
local LuaSettings = require("luasettings")
local NetworkMgr = require("ui/network/manager")
local Theme = require("pixel/theme")
local Trapper = require("ui/trapper")
local Watch = require("pixel/watch")
local UIManager = require("ui/uimanager")
local WidgetContainer = require("ui/widget/container/widgetcontainer")
local logger = require("logger")
local util = require("util")
local _ = require("gettext")
local T = require("ffi/util").template
local Screen = require("device").screen

local Pixel = WidgetContainer:extend{
    name = "pixel",
    is_doc_only = false,
}

---------------------------------------------------------------------------
-- Saved explanations: the same word in the same book is free and instant
-- the second time (and works offline).
---------------------------------------------------------------------------

local Cache = {}
local CACHE_MAX = 500

function Cache.open()
    if not Cache.store then
        Cache.store = LuaSettings:open(DataStorage:getSettingsDir() .. "/pixel_explanations.lua")
    end
    return Cache.store
end

local function cacheKey(req)
    -- "v2": bump when the prompt changes, so old answers aren't reused
    return table.concat({ "v2", req.title or "", (req.word or ""):lower(), (req.related_to or ""):lower() }, "\31")
end

function Cache.get(req)
    local e = Cache.open():readSetting(cacheKey(req))
    return e and e.result
end

function Cache.put(req, result)
    local store = Cache.open()
    store:saveSetting(cacheKey(req), { t = os.time(), result = result })
    local n, oldest_k, oldest_t = 0, nil, math.huge
    for k, v in pairs(store.data) do
        n = n + 1
        if type(v) == "table" and (v.t or 0) < oldest_t then oldest_k, oldest_t = k, v.t or 0 end
    end
    if n > CACHE_MAX and oldest_k then store:delSetting(oldest_k) end
    store:flush()
end

function Cache.clear()
    local store = Cache.open()
    store.data = {}
    store:flush()
end

---------------------------------------------------------------------------

function Pixel:init()
    self.ui.menu:registerToMainMenu(self)
    require("pixel/drive").autoStart()
    if Theme.active and self.ui.document then
        self:initReader()
    end
end

function Pixel:initReader()
    local ui = self.ui
    local ReaderChrome = require("pixel/reader")
    ui.view:registerViewModule("pixel_header", ReaderChrome.Header:new{ ui = ui })
    ReaderChrome.installFooter(ui.view.footer)
    ui.view.highlight.temp_drawer = "invert" -- selected word: white on black, like the mock-up

    local hl = ui.highlight
    if hl then
        local orig_lookup = hl.lookupDictWord
        self.orig_lookup = orig_lookup
        hl.lookupDictWord = function(this)
            local text = this.selected_text and this.selected_text.text
            -- Single words go to the dictionary unless the user turned this on
            if G_reader_settings:isTrue("pixel_explain_on_hold") and text and text ~= "" then
                return self:explainSelection(this)
            end
            return orig_lookup(this)
        end
        -- First button in the menu shown after selecting several words
        hl:addToHighlightDialog("00_pixel_explain", function(this)
            return {
                text = _("Explain with Claude"),
                callback = function() self:explainSelection(this, true) end,
            }
        end)
    end

    -- "ASK CLAUDE" in the dictionary popup, for when the dictionary misses
    -- the sense the book means (e.g. "hypos" in Moby-Dick isn't photography)
    if ui.dictionary and ui.dictionary.addToDictButtons then
        ui.dictionary:addToDictButtons({
            id = "pixel_ask_claude",
            menu_text = _("Ask Claude (Pixel theme)"),
            text = _("Ask Claude"),
            insert_first = true,
            show_func = function() return ui.document ~= nil end,
            callback = function(popup)
                local h = ui.highlight
                if h and h.selected_text and h.selected_text.text and h.selected_text.text ~= "" then
                    popup:onClose(true) -- keep the selection; Explain clears it when done
                    self:explainSelection(h)
                else
                    -- typed lookup, no selection in the book: explain the word alone
                    local word = popup.lookupword or popup.word
                    popup:onClose()
                    if word and word ~= "" then
                        local props = ui.doc_props or {}
                        self:runExplain({ word = word, title = props.display_title or props.title, author = props.authors },
                            false, nil, nil, nil)
                    end
                end
            end,
        })
    end

    if ui.dictionary and ui.dictionary.showDict then
        local orig_show = ui.dictionary.showDict
        ui.dictionary.showDict = function(this, word, results, ...)
            Watch.count("dictionary")
            if type(results) ~= "table" or not results[1] or results[1].no_result then Watch.count("dictionary_nothing") end
            return orig_show(this, word, results, ...)
        end
    end

    local config = ui.config
    if config and ui.rolling then -- reflowable books (EPUB, FB2, TXT…); PDFs keep the stock panel
        -- Stock KOReader opens the bottom panel together with the top menu.
        -- Pixel OPTIONS only opens from the bottom (tap, swipe up, or the footer),
        -- so the top tap shows just the top menu.
        local orig_show = config.onShowConfigMenu
        local from_bottom = false
        local function fromBottom(orig)
            return function(this, ...)
                from_bottom = true
                local ok, r = pcall(orig, this, ...)
                from_bottom = false
                if not ok then error(r) end
                return r
            end
        end
        config.onTapShowConfigMenu = fromBottom(config.onTapShowConfigMenu)
        config.onSwipeShowConfigMenu = fromBottom(config.onSwipeShowConfigMenu)
        config.pixelShowOptions = fromBottom(function(this) return this:onShowConfigMenu() end)
        config.onShowConfigMenu = function(this)
            if G_reader_settings:nilOrTrue("pixel_options_menu") then
                if not from_bottom then return true end -- came with the top menu: skip
                return self:showOptions(function() orig_show(this) end)
            end
            return orig_show(this)
        end
    end
end

function Pixel:showOptions(open_stock_panel)
    local Options = require("pixel/options")
    require("pixel/reader").paused = true
    self.options_menu = Options:new{ ui = self.ui, on_more = open_stock_panel }
    UIManager:show(self.options_menu)
    UIManager:setDirty(self.ui.dialog, "ui")
    return true
end

---------------------------------------------------------------------------
-- Explain
---------------------------------------------------------------------------

function Pixel:explainSelection(hl, from_menu)
    local sel = hl.selected_text
    if not sel or not sel.text then return end
    local word = util.cleanupSelectedText(sel.text)
    local before, after = hl:getSelectedWordContext(40)

    -- Keep the box away from the word: if it's low on the page, use the top.
    local anchor_top = false
    local ok, box = pcall(function()
        return sel.sboxes and sel.sboxes[1] and hl.hold_pos
            and hl.view:pageToScreenTransform(hl.hold_pos.page, sel.sboxes[1])
    end)
    if not ok then box = nil end
    if box and box.y + box.h / 2 > Screen:getHeight() * 0.5 then
        anchor_top = true
    end

    if from_menu then
        hl:onClose(true) -- close the selection menu, keep the selection visible
    end

    -- The book engine marks selections in grey itself; swap that for the
    -- mock-up's white-on-black word.
    if self.ui.rolling and sel.sboxes and hl.hold_pos then
        pcall(function()
            self.ui.document:clearSelection()
            self.ui.view.highlight.temp = { [hl.hold_pos.page] = sel.sboxes }
            UIManager:setDirty(self.ui.dialog, "ui")
        end)
    end

    local props = self.ui.doc_props or {}
    local req = {
        word = word,
        before = before,
        after = after,
        title = props.display_title or props.title,
        author = props.authors,
    }
    self:runExplain(req, anchor_top, box, function(keep_selection)
        if not keep_selection then hl:clear() end
    end, function()
        if self.orig_lookup then self.orig_lookup(hl) end
    end)
end

function Pixel:runExplain(req, anchor_top, word_box, on_close, on_dictionary)
    local ExplainDialog = require("pixel/explain")
    local dialog
    dialog = ExplainDialog:new{
        word = req.word,
        anchor_top = anchor_top,
        word_box = word_box,
        on_close = function(keep)
            dialog.closed = true
            if on_close then on_close(keep) end
        end,
        on_dictionary = on_dictionary,
        on_related = function(word)
            self:fetch(dialog, {
                word = word, before = req.before, after = req.after,
                title = req.title, author = req.author, related_to = req.word,
            })
        end,
    }
    self.explain_box = dialog
    UIManager:show(dialog)
    self:fetch(dialog, req)
end

-- Don't leave our pop-ups behind when the book closes.
-- Books first opened while IBM Plex Mono was the default move to Space Mono
-- once (a font the reader picked themselves is left alone).
-- Google Drive automatic sync (see frontend/pixel/drive.lua). Both the
-- library and the reader have a Pixel instance; the Drive module keeps one
-- shared state, and its own gap check stops double syncs.
function Pixel:onResume()
    Watch.onUnlock()
    require("pixel/glance").onUnlock()
    require("pixel/drive").onResume()
end

function Pixel:onCharging()
    Watch.onCable()
    require("pixel/glance").onCable(true)
end
function Pixel:onNotCharging()
    Watch.onCable()
    require("pixel/glance").onCable(false)
end

function Pixel:onSuspend()
    require("pixel/drive").onSuspend()
    require("pixel/brief").stop()
    require("pixel/glance").onLock()
    require("pixel/logs").onLock()
    Watch.onLock() -- last: it saves what the others counted
end

-- The sleep screen is going away: the dashboard comes first, then the book.
function Pixel:onOutOfScreenSaver()
    Watch.onUnlock()
    require("pixel/glance").onUnlock()
    require("pixel/dashboard").onWake(self.ui)
    require("pixel/logs").onUnlock()
end

function Pixel:onNetworkConnected()
    require("pixel/drive").onNetworkConnected()
    require("pixel/brief").onNetworkConnected()
end

-- A book is about to open; the time ends in onReaderReady, in the reader's own instance.
function Pixel:onShowingReader() Watch.opening = Watch.now() end

function Pixel:onReaderReady()
    if Watch.opening then Watch.took("open_book", Watch.since(Watch.opening)) end
    Watch.opening = nil
    local ui = self.ui
    if not (Theme.active and ui and ui.rolling and ui.font and ui.doc_settings) then return end
    if ui.doc_settings:isTrue("pixel_font_space_done") then return end
    ui.doc_settings:makeTrue("pixel_font_space_done")
    if ui.font.font_face ~= "IBM Plex Mono" then return end
    local Event = require("ui/event")
    local Options = require("pixel/options")
    local sp = Options.SPACINGS[ui.doc_settings:readSetting("pixel_spacing") or 2] or Options.SPACINGS[2]
    ui:handleEvent(Event:new("SetFont", "Space Mono"))
    ui:handleEvent(Event:new("SetLineSpace", math.floor(sp[2] / 1.48 * 100 / 5 + 0.5) * 5))
end

-- Remember where you are (chapter, minutes left) so the library's
-- NOW READING card can show it without opening the book.
function Pixel:onSaveSettings()
    local ui = self.ui
    if not (Theme.active and ui and ui.document and ui.doc_settings) then return end
    local Chrome = require("pixel/reader")
    local ok, page, _total, _ch_pages, _ch_at, minutes = pcall(Chrome.footerData, ui)
    if not ok or not page then return end
    local ok2, chapter = pcall(Chrome.chapterLabel, ui, page)
    ui.doc_settings:saveSetting("pixel_where", { chapter = ok2 and chapter or "", minutes = minutes })
end

function Pixel:onCloseDocument()
    self:onSaveSettings() -- the final save on closing runs after the document is gone
    if self.explain_box and not self.explain_box.closed then
        self.explain_box:onClose()
    end
    self.explain_box = nil
    if self.options_menu then
        if UIManager:isWidgetShown(self.options_menu) then UIManager:close(self.options_menu) end
        require("pixel/reader").paused = false
        self.options_menu = nil
    end
end

function Pixel:fetch(dialog, req)
    local Claude = require("pixel/claude")
    if dialog.state ~= "loading" or dialog.word ~= req.word then
        dialog:setLoading(req.word)
    end
    local cached = Cache.get(req)
    Watch.count("explain")
    if cached then
        Watch.count("explain_saved")
        dialog:setResult(cached)
        return
    end
    if not Claude.getKey() then
        dialog:setError("nokey")
        return
    end
    if not NetworkMgr:isOnline() and NetworkMgr:isConnected() then
        dialog:setError("Wi-Fi is on but there's no internet right now.")
        return
    end
    if not NetworkMgr:isOnline() then
        -- Ask to turn Wi-Fi on; if that doesn't happen, don't sit on THINKING.
        UIManager:scheduleIn(45, function()
            if not dialog.closed and dialog.state == "loading" and not dialog.dismiss_callback then
                dialog:setError("No connection. Turn on Wi-Fi and try again.")
            end
        end)
    end
    NetworkMgr:runWhenOnline(function()
        if dialog.closed then return end
        Trapper:wrap(function()
            local began = Watch.now()
            local result, err = Claude.explain(req, dialog)
            dialog.dismiss_callback = nil
            if err == "cancelled" or dialog.closed then return end
            Watch.took("explain_time", Watch.since(began))
            if not result then Watch.count("explain_failed") end
            if result then
                Cache.put(req, result)
                dialog:setResult(result)
            else
                logger.warn("Pixel: explain failed:", err)
                dialog:setError(err)
            end
        end)
    end)
end

---------------------------------------------------------------------------
-- Menu
---------------------------------------------------------------------------

function Pixel:keyStatusText()
    local Claude = require("pixel/claude")
    local key, source = Claude.getKey()
    if not key then return _("Claude API key: not set") end
    local tail = key:sub(-4)
    local where = ({ env = _("from ANTHROPIC_API_KEY"), settings = _("saved"), file = _("from claude_api_key.txt") })[source]
    return _("Claude API key: …") .. tail .. " (" .. where .. ")"
end

function Pixel:editKey(touchmenu_instance)
    local dialog
    dialog = InputDialog:new{
        title = _("Claude API key"),
        input = G_reader_settings:readSetting("pixel_claude_api_key") or "",
        input_hint = "sk-ant-…",
        text_type = "password",
        description = _("Get a key at console.anthropic.com. Typing it is fiddly on a Kindle: you can instead copy a text file named claude_api_key.txt, containing just the key, into the koreader folder over USB."),
        buttons = {{
            { text = _("Cancel"), id = "close", callback = function() UIManager:close(dialog) end },
            { text = _("Remove"), callback = function()
                G_reader_settings:delSetting("pixel_claude_api_key")
                UIManager:close(dialog)
                if touchmenu_instance then touchmenu_instance:updateItems() end
            end },
            { text = _("Save"), is_enter_default = true, callback = function()
                local key = util.trim(dialog:getInputText() or "")
                if key ~= "" then G_reader_settings:saveSetting("pixel_claude_api_key", key) end
                UIManager:close(dialog)
                if touchmenu_instance then touchmenu_instance:updateItems() end
            end },
        }},
    }
    UIManager:show(dialog)
    dialog:onShowKeyboard()
end

function Pixel:editDriveFolder(touchmenu_instance)
    local dialog
    dialog = InputDialog:new{
        title = _("Google Drive folder link"),
        description = _("Share the folder as \"Anyone with the link\", then paste its link (or ID). You can also put it in koreader/gdrive_folder.txt."),
        input = G_reader_settings:readSetting("pixel_gdrive_folder") or "",
        buttons = {{
            { text = _("Cancel"), id = "close", callback = function() UIManager:close(dialog) end },
            { text = _("Save"), is_enter_default = true, callback = function()
                local v = util.trim(dialog:getInputText() or "")
                if v == "" then
                    G_reader_settings:delSetting("pixel_gdrive_folder")
                elseif require("pixel/drive").parseFolderId(v) then
                    G_reader_settings:saveSetting("pixel_gdrive_folder", v)
                else
                    UIManager:show(InfoMessage:new{ text = _("That doesn't look like a Drive folder link.") })
                    return
                end
                UIManager:close(dialog)
                if touchmenu_instance then touchmenu_instance:updateItems() end
            end },
        }},
    }
    UIManager:show(dialog)
    dialog:onShowKeyboard()
end

-- Books deleted here that are still in Drive: tap one to download it again.
function Pixel:showDeletedBooks(touchmenu_instance)
    local Menu = require("ui/widget/menu")
    local Ledger = require("pixel/driveledger")
    local menu
    local items = {}
    for _i, book in ipairs(Ledger.deletedBooks()) do
        table.insert(items, {
            text = book.name,
            mandatory = os.date("%Y-%m-%d", book.deleted_at),
            callback = function()
                UIManager:show(ConfirmBox:new{
                    text = T(_("Bring this book back from Google Drive?\n\n%1"), book.name),
                    ok_text = _("Bring back"),
                    ok_callback = function()
                        UIManager:close(menu)
                        Ledger.restore(book.path)
                        if touchmenu_instance then touchmenu_instance:updateItems() end
                        require("pixel/drive").syncInteractive(self.ui.file_chooser and self.ui or nil)
                    end,
                })
            end,
        })
    end
    menu = Menu:new{
        title = _("Deleted books"),
        item_table = items,
        is_borderless = true,
        is_popout = false,
        covers_fullscreen = true,
        width = Screen:getWidth(),
        height = Screen:getHeight(),
    }
    UIManager:show(menu)
end

function Pixel:addToMainMenu(menu_items)
    local Claude = require("pixel/claude")
    local function toggle(key, after)
        return function(touchmenu_instance)
            G_reader_settings:flipNilOrTrue(key)
            if after then after(touchmenu_instance) end
        end
    end
    local function on(key) return function() return G_reader_settings:nilOrTrue(key) end end

    local function glanceWords(minutes)
        if minutes == 0 then return _("only when locking") end
        if minutes < 60 then return T(_("every %1 minutes"), minutes) end
        return minutes == 60 and _("every hour") or T(_("every %1 hours"), minutes / 60)
    end

    local model_items = {}
    for _i, m in ipairs(Claude.MODELS) do
        table.insert(model_items, {
            text = m.label,
            radio = true,
            checked_func = function() return Claude.getModel() == m.id end,
            callback = function() G_reader_settings:saveSetting("pixel_claude_model", m.id) end,
        })
    end

    local flash_styles = {
        { id = "smooth", short = _("never"), text = _("Never flash (default)"),
          help = _("The halftone dots are drawn with the Kindle's smooth grey mode, which leaves no traces, and nothing in KOReader flashes. If you see old traces from earlier builds, do the full refresh gesture once.") },
        { id = "classic", short = _("classic"), text = _("Classic black flashes"),
          help = _("KOReader's normal flashes, with the faster black-and-white dots."),
        },
    }
    local flash_items = {}
    for _i, st in ipairs(flash_styles) do
        table.insert(flash_items, {
            text = st.text,
            help_text = st.help,
            radio = true,
            checked_func = function() return require("pixel/flash").mode() == st.id end,
            callback = function() G_reader_settings:saveSetting("pixel_flash_style", st.id) end,
        })
    end
    flash_items[#flash_items].separator = true
    table.insert(flash_items, {
        text = _("One flash when waking up"),
        help_text = _("On (default): one full flash right after you wake the Kindle, to wipe the sleep screen. The sleep cover sits still for hours, and only a real flash clears the faint outline it leaves. Page turns and menus never flash."),
        checked_func = function() return G_reader_settings:nilOrTrue("pixel_wake_flash") end,
        callback = function() G_reader_settings:flipNilOrTrue("pixel_wake_flash") end,
    })

    menu_items.pixel_theme = {
        text = _("Pixel theme"),
        sub_item_table = {
            {
                text = _("Use the Pixel theme"),
                checked_func = function() return Theme.isEnabled() end,
                callback = function()
                    G_reader_settings:flipNilOrTrue("pixel_theme")
                    UIManager:askForRestart(_("Restart KOReader to switch the theme."))
                end,
                separator = true,
            },
            {
                text = _("Explain with Claude"),
                sub_item_table = {
                    {
                        text_func = function() return self:keyStatusText() end,
                        keep_menu_open = true,
                        callback = function(touchmenu_instance) self:editKey(touchmenu_instance) end,
                    },
                    {
                        text_func = function()
                            for _i, m in ipairs(Claude.MODELS) do
                                if m.id == Claude.getModel() then return _("Model: ") .. m.label end
                            end
                            return _("Model")
                        end,
                        sub_item_table = model_items,
                    },
                    {
                        text = _("Use Claude for single words too"),
                        help_text = _("Off (default): long-pressing one word opens the dictionary, and Claude explains phrases (select several words, then Explain with Claude). On: long-pressing one word asks Claude too."),
                        checked_func = function() return G_reader_settings:isTrue("pixel_explain_on_hold") end,
                        callback = function() G_reader_settings:flipNilOrFalse("pixel_explain_on_hold") end,
                    },
                    {
                        text = _("Forget saved explanations"),
                        keep_menu_open = true,
                        callback = function()
                            Cache.clear()
                            UIManager:show(InfoMessage:new{ text = _("Saved explanations cleared."), timeout = 2 })
                        end,
                    },
                },
            },
            {
                text = _("Google Drive sync"),
                sub_item_table = {
                    {
                        text = _("Sync automatically"),
                        help_text = _("On (default): new files in the folder appear on their own. The Kindle checks the folder when Wi-Fi connects, shortly after it wakes up, and every 15 minutes while it's awake. It never turns Wi-Fi on and does nothing while asleep, so the battery cost is small; with Wi-Fi off it does nothing at all."),
                        checked_func = function() return G_reader_settings:nilOrTrue("pixel_drive_autosync") end,
                        callback = function()
                            G_reader_settings:flipNilOrTrue("pixel_drive_autosync")
                            if G_reader_settings:nilOrTrue("pixel_drive_autosync") then
                                require("pixel/drive").autoSync("turned on")
                            end
                        end,
                    },
                    {
                        text = _("Sync now"),
                        callback = function() require("pixel/drive").syncInteractive(self.ui.file_chooser and self.ui or nil) end,
                    },
                    {
                        text_func = function()
                            return T(_("Deleted books: %1"), #require("pixel/driveledger").deletedBooks())
                        end,
                        help_text = _("Books you deleted here. They're still in Google Drive, but sync leaves them out. Tap one to bring it back."),
                        enabled_func = function() return #require("pixel/driveledger").deletedBooks() > 0 end,
                        keep_menu_open = true,
                        callback = function(touchmenu_instance) self:showDeletedBooks(touchmenu_instance) end,
                    },
                    {
                        text_func = function()
                            local id = require("pixel/drive").getFolderId()
                            return id and T(_("Folder: %1…"), id:sub(1, 10)) or _("Folder link: not set")
                        end,
                        keep_menu_open = true,
                        callback = function(touchmenu_instance) self:editDriveFolder(touchmenu_instance) end,
                    },
                },
            },
            {
                text = _("Show folders in library"),
                help_text = _("Off (default): the library shows every book, including books inside folders. On: folders are shown and you browse into them."),
                checked_func = function() return G_reader_settings:isTrue("pixel_show_folders") end,
                callback = function()
                    G_reader_settings:flipNilOrFalse("pixel_show_folders")
                    local FM = require("apps/filemanager/filemanager")
                    if FM.instance and FM.instance.file_chooser then FM.instance.file_chooser:refreshPath() end
                end,
            },
            {
                text = _("Now reading on top of library"),
                help_text = _("On (default): the book you're reading gets a big card at the top of the library, with the other books 4 across below it."),
                checked_func = function() return G_reader_settings:nilOrTrue("pixel_now_reading") end,
                callback = function()
                    G_reader_settings:flipNilOrTrue("pixel_now_reading")
                    local FM = require("apps/filemanager/filemanager")
                    if FM.instance and FM.instance.file_chooser then FM.instance.file_chooser:refreshPath() end
                end,
            },
            {
                text = _("Header with title and chapter"),
                checked_func = on("pixel_reader_header"),
                callback = toggle("pixel_reader_header", function()
                    if self.ui.document then UIManager:setDirty(self.ui.dialog, "full") end
                end),
            },
            {
                text = _("Pixel OPTIONS menu at the bottom"),
                help_text = _("Tapping the bottom of the page opens the Pixel OPTIONS menu. It has an ALL SETTINGS button for the full panel."),
                checked_func = on("pixel_options_menu"),
                callback = toggle("pixel_options_menu"),
            },
            {
                text = _("Halftone transitions"),
                sub_item_table = {
                    {
                        text = _("Popups, menus and screens"),
                        help_text = _("Things break into ink dots when they close and build up from dots when they open."),
                        checked_func = on("pixel_transitions"),
                        callback = toggle("pixel_transitions"),
                    },
                    {
                        text = _("Page turns"),
                        help_text = _("The page dots away and the next one dots in. Adds a moment to every page turn."),
                        checked_func = on("pixel_transitions_pages"),
                        callback = toggle("pixel_transitions_pages"),
                    },
                },
            },
            {
                text_func = function()
                    local Flash = require("pixel/flash")
                    for _i, st in ipairs(flash_styles) do
                        if st.id == Flash.mode() then return T(_("Screen flashes: %1"), st.short) end
                    end
                    return _("Screen flashes")
                end,
                help_text = _("E-ink keeps faint traces of earlier pages, and the halftone dots leave specks. A black flash wipes them. Pick how this build cleans the screen."),
                sub_item_table = flash_items,
            },
            {
                text = _("Dashboard"),
                sub_item_table = {
                    {
                        text = _("Show when the Kindle wakes"),
                        help_text = _("Pressing power opens the dashboard: the time, the weather and what needs you, with a button back to your book. It goes online after you press power, and only if Wi-Fi is already on."),
                        checked_func = on("pixel_dashboard"),
                        callback = toggle("pixel_dashboard"),
                    },
                    {
                        text_func = function()
                            local p = require("pixel/brief").getPlace()
                            return p and T(_("Town: %1"), p.name) or _("Town: not set")
                        end,
                        keep_menu_open = true,
                        callback = function(touchmenu_instance)
                            require("pixel/dashboard").askPlace(function()
                                if touchmenu_instance then touchmenu_instance:updateItems() end
                            end)
                        end,
                    },
                    {
                        text = _("Temperature in Fahrenheit"),
                        checked_func = function() return require("pixel/brief").fahrenheit() end,
                        callback = function()
                            G_reader_settings:saveSetting("pixel_dash_fahrenheit", not require("pixel/brief").fahrenheit())
                        end,
                    },
                    {
                        text_func = function()
                            return require("pixel/brief").feedUrl() and _("Phone: connected") or _("Connect your phone")
                        end,
                        keep_menu_open = true,
                        callback = function(touchmenu_instance)
                            local Brief = require("pixel/brief")
                            local function done()
                                if touchmenu_instance then touchmenu_instance:updateItems() end
                            end
                            if not Brief.feedUrl() then return require("pixel/dashboard").connectPhone(done) end
                            UIManager:show(require("ui/widget/confirmbox"):new{
                                text = _("Disconnect your phone? Its messages and your calendar are removed from this Kindle."),
                                ok_text = _("Disconnect"),
                                ok_callback = function()
                                    Brief.forgetFeed()
                                    done()
                                end,
                            })
                        end,
                    },
                    {
                        text = _("Counts on the locked screen"),
                        help_text = _("One line under the book cover: how many messages are new, how many need you, how many events are left today and when the next one starts. Only numbers, because anyone can see that screen. Wi-Fi is asked once, right after you lock the Kindle."),
                        checked_func = on("pixel_glance"),
                        callback = toggle("pixel_glance"),
                    },
                    {
                        text_func = function()
                            local Glance = require("pixel/glance")
                            local m = Glance.every()
                            if m > 0 and Glance.gaveUp() and not require("pixel/nap").possible() then return _("Check while locked: once a day, no Wi-Fi") end
                            return T(_("Check while locked: %1"), glanceWords(m))
                        end,
                        help_text = _("Between 7 AM and 11 PM the locked Kindle wakes for a moment, looks for new messages and updates the line: once 5 minutes after locking, then as often as you choose. The page doesn't open. The more often, the more battery it costs. It pauses below 20%. On a charger it looks every minute instead, and the line says LIVE."),
                        enabled_func = function() return require("pixel/glance").canWakeItself() and on("pixel_glance")() end,
                        sub_item_table_func = function()
                            local Glance, items = require("pixel/glance"), {}
                            for _i, m in ipairs(Glance.CHOICES) do
                                table.insert(items, {
                                    text = glanceWords(m),
                                    radio = true,
                                    checked_func = function() return Glance.every() == m end,
                                    callback = function() Glance.setEvery(m) end,
                                })
                            end
                            items[#items].separator = true
                            table.insert(items, {
                                text = _("What happened lately"),
                                keep_menu_open = true,
                                callback = function()
                                    local lines = Glance.lastLines(40)
                                    UIManager:show(require("ui/widget/textviewer"):new{
                                        title = _("Checks while locked"),
                                        text = lines ~= "" and lines or _("Nothing yet."),
                                    })
                                end,
                            })
                            table.insert(items, {
                                text = _("Measure live updates"),
                                help_text = _("Finds out what live updates would cost on this Kindle. It only reads."),
                                callback = function()
                                    require("pixel/measure").ask()
                                    UIManager:show(require("ui/widget/infomessage"):new{
                                        text = _("Ready.\n\n1. Unplug the Kindle and keep Wi-Fi on.\n2. Lock it with the power button.\n3. Leave it alone for 30 minutes.\n\nThe result goes to Claude by itself, once you wake the Kindle and it is on Wi-Fi."),
                                    })
                                end,
                            })
                            table.insert(items, {
                                text = _("Test waking over Wi-Fi"),
                                help_text = _("Lets the locked Kindle sleep with Wi-Fi on for up to six hours, and shows whether your phone can wake it. If Wi-Fi doesn't come back afterwards, restart the Kindle."),
                                callback = function()
                                    local WakeTest = require("pixel/waketest")
                                    local ip = WakeTest.address()
                                    if ip then WakeTest.ask() end
                                    UIManager:show(require("ui/widget/infomessage"):new{
                                        text = ip and T(_("Ready.\n\n1. Unplug the Kindle and lock it.\n2. After 3 minutes, open this on your phone, on the same Wi-Fi:\n\nhttp://%1:%2\n\n3. Open it again a few times in the next 10 minutes. Does it answer?\n4. Leave the Kindle locked overnight.\n\nThe result goes to Claude by itself, once you wake the Kindle and it is on Wi-Fi."), ip, WakeTest.PORT)
                                            or _("Connect the Kindle to your home Wi-Fi first."),
                                    })
                                end,
                            })
                            table.insert(items, {
                                text = _("Measurement"),
                                keep_menu_open = true,
                                callback = function()
                                    local s = require("pixel/measure").results()
                                    UIManager:show(require("ui/widget/textviewer"):new{
                                        title = _("Measurement"),
                                        text = s ~= "" and s or _("Nothing yet."),
                                    })
                                end,
                            })
                            return items
                        end,
                    },
                    {
                        text_func = function()
                            local at = G_reader_settings:readSetting("pixel_logs_at")
                            return at and T(_("Send logs to Claude: last %1"), os.date("%a %H:%M", at)) or _("Send logs to Claude")
                        end,
                        help_text = _("Once a day, a little after you press power, this Kindle sends battery use, Wi-Fi behaviour, errors, and counts of what was slow, missing or looked wrong to a private folder in your Google Drive, where Claude can read them. Never messages, events, book names, addresses or keys."),
                        enabled_func = function() return require("pixel/brief").feedUrl() ~= nil end,
                        checked_func = on("pixel_logs"),
                        callback = toggle("pixel_logs"),
                    },
                    {
                        text = _("Send logs now"),
                        enabled_func = function() return require("pixel/brief").feedUrl() ~= nil end,
                        keep_menu_open = true,
                        callback = function(touchmenu_instance)
                            require("ui/network/manager"):runWhenOnline(function()
                                require("pixel/logs").send(function(ok)
                                    if touchmenu_instance then touchmenu_instance:updateItems() end
                                    UIManager:show(require("ui/widget/infomessage"):new{
                                        text = ok and _("Sent.") or _("Not sent. The reason is in the log; it tries again by itself."),
                                    })
                                end)
                            end)
                        end,
                    },
                    {
                        text = _("Hide message text until tapped"),
                        help_text = _("The Kindle has no lock, so anyone who presses power sees the dashboard. With this on, it shows who wrote, but not what."),
                        checked_func = function() return G_reader_settings:isTrue("pixel_dash_hide_text") end,
                        callback = function() G_reader_settings:flipNilOrFalse("pixel_dash_hide_text") end,
                    },
                },
            },
            {
                text = _("Pixel sleep screen"),
                checked_func = function() return G_reader_settings:readSetting("screensaver_type") == "pixel" end,
                callback = function()
                    if G_reader_settings:readSetting("screensaver_type") == "pixel" then
                        G_reader_settings:saveSetting("screensaver_type", "cover")
                    else
                        G_reader_settings:saveSetting("screensaver_type", "pixel")
                    end
                end,
            },
        },
    }
end

return Pixel
