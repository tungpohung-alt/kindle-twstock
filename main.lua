local WidgetContainer = require("ui/widget/container/widgetcontainer")
local FrameContainer = require("ui/widget/container/framecontainer")
local CenterContainer = require("ui/widget/container/centercontainer")
local InputContainer = require("ui/widget/container/inputcontainer")
local VerticalGroup = require("ui/widget/verticalgroup")
local HorizontalGroup = require("ui/widget/horizontalgroup")
local HorizontalSpan = require("ui/widget/horizontalspan")
local VerticalSpan = require("ui/widget/verticalspan")
local TextWidget = require("ui/widget/textwidget")
local InfoMessage = require("ui/widget/infomessage")
local GestureRange = require("ui/gesturerange")
local Geom = require("ui/geometry")
local Font = require("ui/font")
local Blitbuffer = require("ffi/blitbuffer")
local Screen = require("device").screen
local UIManager = require("ui/uimanager")
local https = require("ssl.https")
local ltn12 = require("ltn12")
local json = require("json")

local RAW_SYMBOLS_URL = "https://raw.githubusercontent.com/tungpohung-alt/kindle-twstock/main/symbols.json"
local RAW_SCRIPT_URL  = "https://raw.githubusercontent.com/tungpohung-alt/kindle-twstock/main/main.lua"
local LOCAL_PLUGIN_PATH = "/mnt/us/koreader/plugins/twstock.koplugin/main.lua"

local OPEN_HOUR, OPEN_MIN   = 9, 0
local CLOSE_HOUR, CLOSE_MIN = 13, 30
local WEEKDAYS_ONLY         = true

local TwStock = WidgetContainer:extend{
    name = "twstock",
    is_doc_only = false,
}

local DEFAULT_SYMBOLS = {
    { code = "^TWII",   name = "加權指數" },
    { code = "2330.TW", name = "台積電" },
}

function TwStock:httpGet(url)
    local resp = {}
    local sep = url:find("?") and "&" or "?"
    local _, code = https.request{
        url = url .. sep .. "t=" .. os.time(),
        headers = { ["User-Agent"] = "Mozilla/5.0" },
        sink = ltn12.sink.table(resp),
    }
    if code == 200 then
        return table.concat(resp)
    end
    return nil
end

function TwStock:init()
    self.ui.menu:registerToMainMenu(self)
    if not _G._twstock_scheduler_started then
        _G._twstock_scheduler_started = true
        UIManager:scheduleIn(3, function()
            self:startDailyScheduler()
        end)
    end
end

function TwStock:isMarketHours()
    local now = os.date("*t")
    if WEEKDAYS_ONLY and (now.wday == 1 or now.wday == 7) then
        return false
    end
    local cur_mins   = now.hour * 60 + now.min
    local open_mins  = OPEN_HOUR * 60 + OPEN_MIN
    local close_mins = CLOSE_HOUR * 60 + CLOSE_MIN
    return cur_mins >= open_mins and cur_mins < close_mins
end

function TwStock:startDailyScheduler()
    local function tick()
        if not self.manual_override then
            local target_mode = self:isMarketHours() and "stock" or "calendar"
            if self.current_mode ~= target_mode then
                if target_mode == "stock" then
                    self:showDashboard()
                else
                    self:showCalendar()
                end
            elseif target_mode == "calendar" then
                local today_str = os.date("%Y-%m-%d")
                if self.cal_rendered_date ~= today_str then
                    self:showCalendar()
                end
            end
        end
        UIManager:scheduleIn(60, tick)
    end
    tick()
end

function TwStock:addToMainMenu(menu_items)
    menu_items.twstock = {
        text = "台股即時看盤",
        sub_item_table = {
            {
                text = "啟動看盤",
                callback = function()
                    self.manual_override = true
                    self:showDashboard()
                end,
            },
            {
                text = "顯示月曆",
                callback = function()
                    self.manual_override = true
                    self:showCalendar()
                end,
            },
