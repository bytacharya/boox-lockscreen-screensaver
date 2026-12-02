local Device = require("device")
local UIManager = require("ui/uimanager")
local logger = require("logger")

local TARGET_COVER_PATH = "/storage/emulated/0/Pictures/cover.png"

-- 1. Enable screensaver capability so KOReader's Sleep screen menu is visible
Device.supportsScreensaver = function() return true end
Device.getDefaultCoverPath = function() return TARGET_COVER_PATH end

local ok_gen, Generic = pcall(require, "device/generic/device")
if ok_gen and Generic then
    Generic.supportsScreensaver = function() return true end
    Generic.getDefaultCoverPath = function() return TARGET_COVER_PATH end
end

local ok_and, AndroidDevice = pcall(require, "device/android/device")
if ok_and and AndroidDevice then
    AndroidDevice.supportsScreensaver = function() return true end
    AndroidDevice.getDefaultCoverPath = function() return TARGET_COVER_PATH end
end

-- Ensure default cover_image settings exist (and migrate cover.jpg -> cover.png)
if G_reader_settings:hasNot("cover_image_path") or G_reader_settings:readSetting("cover_image_path") == "/storage/emulated/0/Pictures/cover.jpg" then
    G_reader_settings:saveSetting("cover_image_path", TARGET_COVER_PATH)
end
if G_reader_settings:hasNot("cover_image_enabled") then
    G_reader_settings:makeTrue("cover_image_enabled")
end
if G_reader_settings:hasNot("cover_image_background") then
    G_reader_settings:saveSetting("cover_image_background", "black")
end
if G_reader_settings:hasNot("cover_image_stretch_limit") then
    G_reader_settings:saveSetting("cover_image_stretch_limit", 8)
end

-- 2. Offscreen Screensaver renderer -> TARGET_COVER_PATH
local function exportScreensaverToLockscreen(coverimage_plugin)
    if coverimage_plugin and not coverimage_plugin:coverEnabled() then
        return
    end

    local Blitbuffer = require("ffi/blitbuffer")
    local BookInfo = require("apps/filemanager/filemanagerbookinfo")
    local BookStatusWidget = require("ui/widget/bookstatuswidget")
    local CustomPositionContainer = require("ui/widget/container/custompositioncontainer")
    local FrameContainer = require("ui/widget/container/framecontainer")
    local ImageWidget = require("ui/widget/imagewidget")
    local InfoMessage = require("ui/widget/infomessage")
    local OverlapGroup = require("ui/widget/overlapgroup")
    local ReaderUI = require("apps/reader/readerui")
    local RenderImage = require("ui/renderimage")
    local Screensaver = require("ui/screensaver")
    local TextBoxWidget = require("ui/widget/textboxwidget")
    local Font = require("ui/font")
    local util = require("util")
    local Screen = Device.screen

    -- Extract covers cleanly with default rendering (ignoring Clear background / contrast)
    local orig_getCoverImage = BookInfo.getCoverImage
    BookInfo.getCoverImage = function(bi_self, document, file, force_orig)
        local target_file = file or (document and document.file)
        if target_file then
            return orig_getCoverImage(bi_self, nil, target_file, force_orig)
        end
        return orig_getCoverImage(bi_self, document, file, force_orig)
    end

    -- Ensure Screensaver:setup() sees the currently open document as "lastfile"
    local active_doc_file = ReaderUI.instance and ReaderUI.instance.document and ReaderUI.instance.document.file
    local orig_readSetting = G_reader_settings.readSetting
    if active_doc_file then
        G_reader_settings.readSetting = function(self, key, default)
            if key == "lastfile" then
                return active_doc_file
            end
            return orig_readSetting(self, key, default)
        end
    end

    local ok_setup, setup_err = pcall(Screensaver.setup, Screensaver)
    if active_doc_file then
        G_reader_settings.readSetting = orig_readSetting
    end
    if not ok_setup then
        BookInfo.getCoverImage = orig_getCoverImage
        logger.warn("BooxLockscreen Screensaver:setup error:", setup_err)
        Screensaver:cleanup()
        return
    end
    if not Screensaver.ui then
        BookInfo.getCoverImage = orig_getCoverImage
        Screensaver:cleanup()
        return
    end

    -- In FileManager (no open document), if user chose bookstatus and lastfile exists,
    -- render BookStatusWidget using lastfile; otherwise don't clobber cover.png with koreader.png
    local temp_doc_to_close = nil
    local requested_type = G_reader_settings:readSetting("screensaver_type")
    if not active_doc_file and (requested_type == "bookstatus" or requested_type == "readingprogress") then
        if Screensaver.screensaver_type == "random_image" and Screensaver.image_file == "resources/koreader.png" then
            local lastfile = G_reader_settings:readSetting("lastfile")
            if requested_type == "bookstatus" and lastfile then
                local DocumentRegistry = require("document/documentregistry")
                local BookList = require("ui/widget/booklist")
                local lfs = require("libs/libkoreader-lfs")
                if lfs.attributes(lastfile, "mode") == "file" and BookList.hasBookBeenOpened(lastfile) then
                    local temp_doc = DocumentRegistry:openDocument(lastfile)
                    if temp_doc then
                        if temp_doc.loadDocument then
                            temp_doc:loadDocument(false)
                        end
                        temp_doc_to_close = temp_doc
                        local doc_settings = BookList.getDocSettings(lastfile)
                        local props = doc_settings:readSetting("doc_props") or temp_doc:getProps() or {}
                        if not props.display_title or props.display_title == "" then
                            local _, fname = util.splitFilePathName(lastfile)
                            props.display_title = (props.title and props.title ~= "") and props.title or fname
                        end
                        local total_pages = temp_doc:getPageCount() or 1
                        local last_page = doc_settings:readSetting("last_page")
                            or math.max(1, math.floor((doc_settings:readSetting("percent_finished") or 0) * total_pages))
                        Screensaver.screensaver_type = "bookstatus"
                        Screensaver.ui = {
                            document = temp_doc,
                            doc_settings = doc_settings,
                            doc_props = props,
                            getCurrentPage = function() return last_page end,
                            bookinfo = Screensaver.ui.bookinfo,
                            statistics = Screensaver.ui.statistics,
                        }
                    end
                end
            end
            if not temp_doc_to_close then
                BookInfo.getCoverImage = orig_getCoverImage
                Screensaver:cleanup()
                return
            end
        end
    end

    if Screensaver.screensaver_type == "disable" and not Screensaver.show_message then
        BookInfo.getCoverImage = orig_getCoverImage
        Screensaver:cleanup()
        if coverimage_plugin then
            coverimage_plugin:cleanUpImage()
        end
        return
    end

    local screen_w, screen_h = Screen:getWidth(), Screen:getHeight()
    local rotation_mode = Screen:getRotationMode()
    if Screensaver:modeExpectsPortrait() and bit.band(rotation_mode, 1) == 1 then
        screen_w, screen_h = screen_h, screen_w
    end

    local widget = nil
    local ss_type = Screensaver.screensaver_type
    if ss_type == "cover" or ss_type == "random_image" then
        local widget_settings = {
            width = screen_w,
            height = screen_h,
            scale_factor = G_reader_settings:isFalse("screensaver_stretch_images") and 0 or nil,
            stretch_limit_percentage = G_reader_settings:readSetting("screensaver_stretch_limit_percentage"),
        }
        if Screensaver.image then
            widget_settings.image = Screensaver.image
            widget_settings.image_disposable = true
        elseif Screensaver.image_file then
            if G_reader_settings:isTrue("screensaver_rotate_auto_for_best_fit") then
                if util.getFileNameSuffix(Screensaver.image_file) == "svg" then
                    widget_settings.image = RenderImage:renderSVGImageFile(Screensaver.image_file, nil, nil, 1)
                else
                    widget_settings.image = RenderImage:renderImageFile(Screensaver.image_file, false, nil, nil)
                end
                if not widget_settings.image then
                    widget_settings.image = RenderImage:renderCheckerboard(screen_w, screen_h, Screen.bb:getType())
                end
                widget_settings.image_disposable = true
            else
                widget_settings.file = Screensaver.image_file
                widget_settings.file_do_cache = false
            end
            widget_settings.alpha = true
        end
        if G_reader_settings:isTrue("screensaver_rotate_auto_for_best_fit") and widget_settings.image then
            local angle = rotation_mode == 3 and 180 or 0
            if (widget_settings.image:getWidth() < widget_settings.image:getHeight()) ~= (widget_settings.width < widget_settings.height) then
                angle = angle + (G_reader_settings:isTrue("imageviewer_rotation_landscape_invert") and -90 or 90)
            end
            widget_settings.rotation_angle = angle
        end
        widget = ImageWidget:new(widget_settings)
    elseif ss_type == "bookstatus" then
        if not Screensaver.ui.doc_props and Screensaver.ui.document then
            Screensaver.ui.doc_props = Screensaver.ui.document:getProps() or {}
        end
        if Screensaver.ui.doc_props and (not Screensaver.ui.doc_props.display_title or Screensaver.ui.doc_props.display_title == "") then
            local _, fname = util.splitFilePathName(Screensaver.ui.document.file or "")
            Screensaver.ui.doc_props.display_title = (Screensaver.ui.doc_props.title and Screensaver.ui.doc_props.title ~= "")
                and Screensaver.ui.doc_props.title or fname
        end
        local ok_bs, bs_widget = pcall(BookStatusWidget.new, BookStatusWidget, {
            ui = Screensaver.ui,
            readonly = true,
        })
        if ok_bs then
            widget = bs_widget
        else
            logger.warn("BooxLockscreen BookStatusWidget error:", bs_widget)
        end
    elseif ss_type == "readingprogress" and Screensaver.ui.statistics then
        widget = Screensaver.ui.statistics:onShowReaderProgress(true)
    end

    local background = nil
    if Screensaver.screensaver_background == "black" then
        background = Blitbuffer.COLOR_BLACK
    elseif Screensaver.screensaver_background == "white" then
        background = Blitbuffer.COLOR_WHITE
    end

    if Screensaver.show_message then
        local screensaver_message = G_reader_settings:readSetting("screensaver_message")
            or Screensaver.default_screensaver_message
        if Screensaver.ui.bookinfo then
            screensaver_message = Screensaver.ui.bookinfo:expandString(screensaver_message)
                or Screensaver.default_screensaver_message
        end

        local message_container = G_reader_settings:readSetting("screensaver_message_container", "box")
        local vertical_percentage = G_reader_settings:readSetting("screensaver_message_vertical_position", 50)
        local alpha_value = G_reader_settings:readSetting("screensaver_message_alpha", 100)

        local content_widget
        if message_container == "banner" then
            content_widget = TextBoxWidget:new{
                text = screensaver_message,
                face = Font:getFace("infofont"),
                width = screen_w,
                alignment = "center",
            }
        else
            content_widget = InfoMessage:new{
                text = screensaver_message,
                readonly = true,
                dismissable = false,
                force_one_line = true,
            }
            content_widget = content_widget.movable
        end

        local message_widget = CustomPositionContainer:new{
            widget = content_widget,
            vertical_position = 1 - (vertical_percentage / 100),
            alpha = alpha_value / 100,
        }

        if widget then
            widget = OverlapGroup:new{
                dimen = { w = screen_w, h = screen_h },
                widget,
                message_widget,
            }
        else
            widget = message_widget
        end
    end

    if not widget then
        if temp_doc_to_close then temp_doc_to_close:close() end
        BookInfo.getCoverImage = orig_getCoverImage
        Screensaver:cleanup()
        return
    end

    local container = FrameContainer:new{
        radius = 0,
        bordersize = 0,
        padding = 0,
        margin = 0,
        background = background or Blitbuffer.COLOR_WHITE,
        width = screen_w,
        height = screen_h,
        widget,
    }

    local out_path = (coverimage_plugin and coverimage_plugin.cover_image_path and coverimage_plugin.cover_image_path ~= "")
        and coverimage_plugin.cover_image_path or TARGET_COVER_PATH
    if out_path == "/storage/emulated/0/Pictures/cover.jpg" then
        out_path = TARGET_COVER_PATH
    end
    local quality = (coverimage_plugin and coverimage_plugin.cover_image_quality) or 75
    local grayscale = (coverimage_plugin and coverimage_plugin.cover_image_grayscale) or false
    local format = (coverimage_plugin and coverimage_plugin.cover_image_format) or "png"
    if format == "auto" then
        format = out_path:match("%.([^.]+)$") or "png"
    end

    local bb = Blitbuffer.new(screen_w, screen_h, Screen.bb:getType())
    bb:fill(background or Blitbuffer.COLOR_WHITE)
    container:paintTo(bb, 0, 0)

    local tmp_path = out_path .. ".tmp." .. format
    local ok_write = bb:writeToFile(tmp_path, format, quality, grayscale)
    if ok_write then
        os.remove(out_path)
        os.rename(tmp_path, out_path)
        logger.info("BooxLockscreen: exported screensaver (" .. tostring(ss_type) .. ") to " .. out_path)
    else
        os.remove(tmp_path)
        logger.warn("BooxLockscreen: failed writing screensaver to " .. out_path)
    end

    bb:free()
    container:free()
    if temp_doc_to_close then temp_doc_to_close:close() end
    BookInfo.getCoverImage = orig_getCoverImage
    Screensaver:cleanup()
end

local pending_export = false
local active_coverimage = nil

local function scheduleExport(delay)
    if pending_export then return end
    pending_export = true
    UIManager:scheduleIn(delay or 0.15, function()
        pending_export = false
        local ok_err, err = pcall(exportScreensaverToLockscreen, active_coverimage)
        if not ok_err then
            logger.warn("BooxLockscreen export error:", err)
        end
    end)
end

-- 3. Hook G_reader_settings and UIManager events
local function wrapSettingMethod(method_name)
    local orig = G_reader_settings[method_name]
    if type(orig) == "function" then
        G_reader_settings[method_name] = function(self, key, ...)
            local res = orig(self, key, ...)
            if type(key) == "string" and (key:sub(1, 12) == "screensaver_" or key:sub(1, 12) == "cover_image_" or key == "lastfile") then
                scheduleExport(0.15)
            end
            return res
        end
    end
end
wrapSettingMethod("saveSetting")
wrapSettingMethod("makeTrue")
wrapSettingMethod("makeFalse")
wrapSettingMethod("flipNilOrFalse")
wrapSettingMethod("delSetting")

local orig_broadcast = UIManager.broadcastEvent
UIManager.broadcastEvent = function(self, event, ...)
    if event and (event.name == "Suspend" or event.name == "DocSettingsItemsChanged") then
        pcall(exportScreensaverToLockscreen, active_coverimage)
    end
    return orig_broadcast(self, event, ...)
end

-- 4. Hook CoverImage plugin when loaded
local orig_dofile = dofile
dofile = function(path, ...)
    local res = orig_dofile(path, ...)
    if type(path) == "string" and path:find("coverimage.koplugin/main.lua", 1, true) and type(res) == "table" then
        logger.info("BooxLockscreen: patching CoverImage plugin")

        local orig_init = res.init
        res.init = function(self, ...)
            orig_init(self, ...)
            if self.cover_image_path == "/storage/emulated/0/Pictures/cover.jpg" then
                self.cover_image_path = TARGET_COVER_PATH
            end
            active_coverimage = self
        end

        res.createCoverImage = function(self, doc_settings)
            active_coverimage = self
            local ok_err, err = pcall(exportScreensaverToLockscreen, self)
            if not ok_err then
                logger.warn("BooxLockscreen createCoverImage error:", err)
            end
        end

        local orig_onCloseDocument = res.onCloseDocument
        res.onCloseDocument = function(self, ...)
            active_coverimage = self
            pcall(exportScreensaverToLockscreen, self)
            if orig_onCloseDocument then
                orig_onCloseDocument(self, ...)
            end
        end
    end
    return res
end

logger.info("UserPatch: 2-boox-lockscreen-screensaver loaded")
