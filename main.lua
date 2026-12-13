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
            {
                text = "恢復自動排程 (09:00看盤 / 13:30月曆)",
                callback = function()
                    self.manual_override = false
                    self.current_mode = nil
                    if self:isMarketHours() then
                        self:showDashboard()
                    else
                        self:showCalendar()
                    end
                end,
            },
            {
                text = "從 GitHub 更新程式",
                callback = function()
                    self:selfUpdate()
                end,
            },
        },
    }
end

function TwStock:selfUpdate()
    local new_code = self:httpGet(RAW_SCRIPT_URL)
    if new_code and new_code:find("TwStock") and loadstring(new_code) then
        local f = io.open(LOCAL_PLUGIN_PATH, "w")
        if f then
            f:write(new_code)
            f:close()
            UIManager:show(InfoMessage:new{
                text = "更新完成！請重新啟動 KOReader 套用新版功能。",
            })
            return
        end
    end
    UIManager:show(InfoMessage:new{
        text = "更新失敗（檔案不完整或網路異常），已保留原程式。",
    })
end

function TwStock:fetchSymbols()
    local body = self:httpGet(RAW_SYMBOLS_URL)
    if body then
        local ok, list = pcall(json.decode, body)
        if ok and type(list) == "table" and #list > 0 then
            return list
        end
    end
    return DEFAULT_SYMBOLS
end

function TwStock:fetchQuote(symbol)
    local url = "https://query1.finance.yahoo.com/v8/finance/chart/" .. symbol .. "?interval=1m&range=1d"
    local body = self:httpGet(url)
    if body and body ~= "" then
        local ok, data = pcall(json.decode, body)
        if ok and data and data.chart and data.chart.result then
            local meta = data.chart.result[1].meta
            local price = meta.regularMarketPrice
            local prev = meta.chartPreviousClose
            local diff = price - prev
            local pct = (diff / prev) * 100
            local arrow = diff >= 0 and "▲" or "▼"
            return {
                arrow = arrow,
                price = string.format("%.2f", price),
                change = string.format("%+.2f (%+.2f%%)", diff, pct),
            }
        end
    end
    return { arrow = "-", price = "讀取失敗", change = "--" }
end

function TwStock:buildCard(item, quote, card_w)
    local title_face = Font:getFace("cfont", 22)
    local price_face = Font:getFace("cfont", 32)
    local change_face = Font:getFace("cfont", 22)

    local header_text = string.format("%s %s %s", quote.arrow, item.code:gsub("%.TW", ""), item.name)
    local header_widget = TextWidget:new{
        text = header_text,
        face = title_face,
    }

    local price_widget = TextWidget:new{
        text = quote.price,
        face = price_face,
    }
    local change_widget = TextWidget:new{
        text = quote.change,
        face = change_face,
    }

    local inner_w = card_w - Screen:scaleBySize(32)
    local gap = math.max(10, inner_w - price_widget:getSize().w - change_widget:getSize().w)

    local value_row = HorizontalGroup:new{
        align = "bottom",
        price_widget,
        HorizontalSpan:new{ width = gap },
        change_widget,
    }

    local card_content = VerticalGroup:new{
        align = "left",
        header_widget,
        VerticalSpan:new{ width = Screen:scaleBySize(6) },
        value_row,
    }

    return FrameContainer:new{
        width = card_w,
        padding = Screen:scaleBySize(14),
        margin = 0,
        bordersize = Screen:scaleBySize(2),
        radius = Screen:scaleBySize(10),
        color = Blitbuffer.COLOR_BLACK,
        background = Blitbuffer.COLOR_WHITE,
        card_content,
    }
end

function TwStock:closeCurrentView(is_manual)
    if is_manual then
        self.manual_override = true
    end
    if self.refresh_task then
        UIManager:unschedule(self.refresh_task)
        self.refresh_task = nil
    end
    if self.screen_widget then
        UIManager:close(self.screen_widget)
        self.screen_widget = nil
    end
    self.current_mode = nil
end

function TwStock:wrapFullScreen(content_widget)
    local screen_w = Screen:getWidth()
    local screen_h = Screen:getHeight()

    local view = InputContainer:new{
        dimen = Geom:new{ w = screen_w, h = screen_h },
    }
    view[1] = FrameContainer:new{
        width = screen_w,
        height = screen_h,
        bordersize = 0,
        padding = 0,
        background = Blitbuffer.COLOR_WHITE,
        CenterContainer:new{
            dimen = { w = screen_w, h = screen_h },
            content_widget,
        },
    }
    view.ges_events = {
        TapClose = {
            GestureRange:new{
                ges = "tap",
                range = Geom:new{ x = 0, y = 0, w = screen_w, h = screen_h },
            },
        },
    }
    view.onTapClose = function()
        self:closeCurrentView(true)
        return true
    end
    return view
end

function TwStock:showDashboard()
    self:closeCurrentView(false)
    self.current_mode = "stock"

    local screen_w = Screen:getWidth()
    local card_w = screen_w - Screen:scaleBySize(40)
    local symbols = self:fetchSymbols()

    local main_group = VerticalGroup:new{
        align = "center",
    }

    local top_bar = TextWidget:new{
        text = string.format("%s   台股即時看盤", os.date("%H:%M")),
        face = Font:getFace("cfont", 22),
    }
    table.insert(main_group, top_bar)
    table.insert(main_group, VerticalSpan:new{ width = Screen:scaleBySize(12) })

    for _, item in ipairs(symbols) do
        local quote = self:fetchQuote(item.code)
        table.insert(main_group, self:buildCard(item, quote, card_w))
        table.insert(main_group, VerticalSpan:new{ width = Screen:scaleBySize(10) })
    end

    local footer = TextWidget:new{
        text = string.format("更新: %s | 13:30自動轉月曆 (輕點退出)", os.date("%H:%M:%S")),
        face = Font:getFace("cfont", 16),
    }
    table.insert(main_group, VerticalSpan:new{ width = Screen:scaleBySize(6) })
    table.insert(main_group, footer)

    self.screen_widget = self:wrapFullScreen(main_group)
    UIManager:show(self.screen_widget, "full")

    self.refresh_task = function()
        if self.current_mode == "stock" and self.screen_widget then
            self:showDashboard()
        end
    end
    UIManager:scheduleIn(300, self.refresh_task)
end

function TwStock:showCalendar()
    self:closeCurrentView(false)
    self.current_mode = "calendar"
    self.cal_rendered_date = os.date("%Y-%m-%d")

    local now = os.date("*t")
    local year, month, today = now.year, now.month, now.day
    local first_wday = os.date("*t", os.time{ year = year, month = month, day = 1 }).wday
    local days_in_month = os.date("*t", os.time{ year = year, month = month + 1, day = 0 }).day

    local screen_w = Screen:getWidth()
    local grid_w = screen_w - Screen:scaleBySize(48)
    local cell_w = math.floor(grid_w / 7)
    local cell_h = Screen:scaleBySize(58)

    local main_group = VerticalGroup:new{
        align = "center",
    }

    local title = TextWidget:new{
        text = string.format("%d 年 %02d 月", year, month),
        face = Font:getFace("cfont", 34),
    }
    local sub_title = TextWidget:new{
        text = string.format("今日：%d/%02d/%02d", year, month, today),
        face = Font:getFace("cfont", 20),
    }
    table.insert(main_group, title)
    table.insert(main_group, VerticalSpan:new{ width = Screen:scaleBySize(6) })
    table.insert(main_group, sub_title)
    table.insert(main_group, VerticalSpan:new{ width = Screen:scaleBySize(18) })

    local week_names = { "日", "一", "二", "三", "四", "五", "六" }
    local header_row = HorizontalGroup:new{ align = "center" }
    for _, wname in ipairs(week_names) do
        local cell = FrameContainer:new{
            width = cell_w,
            height = Screen:scaleBySize(40),
            bordersize = 0,
            padding = 0,
            background = Blitbuffer.COLOR_WHITE,
            CenterContainer:new{
                dimen = { w = cell_w, h = Screen:scaleBySize(40) },
                TextWidget:new{
                    text = wname,
                    face = Font:getFace("cfont", 22),
                },
            },
        }
        table.insert(header_row, cell)
    end
    table.insert(main_group, header_row)
    table.insert(main_group, VerticalSpan:new{ width = Screen:scaleBySize(6) })

    local total_slots = math.ceil((first_wday - 1 + days_in_month) / 7) * 7
    local row = HorizontalGroup:new{ align = "center" }

    for slot = 1, total_slots do
        local day_num = slot - (first_wday - 1)
        local label = ""
        local is_today = false
        if day_num >= 1 and day_num <= days_in_month then
            label = tostring(day_num)
            is_today = (day_num == today)
        end

        local cell = FrameContainer:new{
            width = cell_w,
            height = cell_h,
            bordersize = is_today and Screen:scaleBySize(3) or Screen:scaleBySize(1),
            padding = 0,
            color = is_today and Blitbuffer.COLOR_BLACK or Blitbuffer.COLOR_GRAY_9,
            background = Blitbuffer.COLOR_WHITE,
            CenterContainer:new{
                dimen = { w = cell_w, h = cell_h },
                TextWidget:new{
                    text = label,
                    face = Font:getFace("cfont", is_today and 26 or 22),
                },
            },
        }
        table.insert(row, cell)

        if slot % 7 == 0 then
            table.insert(main_group, row)
            row = HorizontalGroup:new{ align = "center" }
        end
    end

    table.insert(main_group, VerticalSpan:new{ width = Screen:scaleBySize(18) })
    local footer = TextWidget:new{
        text = "週一至週五 09:00 自動切換看盤 (輕點退出)",
        face = Font:getFace("cfont", 16),
    }
    table.insert(main_group, footer)

    self.screen_widget = self:wrapFullScreen(main_group)
    UIManager:show(self.screen_widget, "full")
end

return TwStock
