local FrameContainer = require("ui/widget/container/framecontainer")
local CenterContainer = require("ui/widget/container/centercontainer")
local InputContainer = require("ui/widget/container/inputcontainer")
local VerticalGroup = require("ui/widget/verticalgroup")
local HorizontalGroup = require("ui/widget/horizontalgroup")
local HorizontalSpan = require("ui/widget/horizontalspan")
local VerticalSpan = require("ui/widget/verticalspan")
local TextWidget = require("ui/widget/textwidget")
local Widget = require("ui/widget/widget")
local GestureRange = require("ui/gesturerange")
local Geom = require("ui/geometry")
local Font = require("ui/font")
local Blitbuffer = require("ffi/blitbuffer")
local Screen = require("device").screen
local UIManager = require("ui/uimanager")
local https = require("ssl.https")
local ltn12 = require("ltn12")
local json = require("json")

local App = {}

local OPEN_HOUR, OPEN_MIN   = 9, 0
local CLOSE_HOUR, CLOSE_MIN = 13, 30
local WEEKDAYS_ONLY         = true
local IDLE_RETURN_SECONDS   = 120

local TARGET_STOCKS = {
    { code = "^TWII",   name = "加權指數" },
    { code = "0050.TW", name = "元大台灣50" },
}

function App:httpGet(url)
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

function App:isMarketHours()
    local now = os.date("*t")
    if WEEKDAYS_ONLY and (now.wday == 1 or now.wday == 7) then
        return false
    end
    local cur_mins   = now.hour * 60 + now.min
    local open_mins  = OPEN_HOUR * 60 + OPEN_MIN
    local close_mins = CLOSE_HOUR * 60 + CLOSE_MIN
    return cur_mins >= open_mins and cur_mins < close_mins
end

function App:clearIdleTimer(ctx)
    if ctx.idle_task then
        UIManager:unschedule(ctx.idle_task)
        ctx.idle_task = nil
    end
end

function App:resetIdleTimer(ctx)
    self:clearIdleTimer(ctx)
    if self:isMarketHours() and (ctx.current_mode == "year_cal" or ctx.current_mode == "month_cal") then
        ctx.idle_task = function()
            ctx.idle_task = nil
            if self:isMarketHours() and (ctx.current_mode == "year_cal" or ctx.current_mode == "month_cal") then
                ctx.manual_override = false
                self:showDashboard(ctx)
            end
        end
        UIManager:scheduleIn(IDLE_RETURN_SECONDS, ctx.idle_task)
    end
end

function App:fetchQuoteWithChart(symbol)
    local url = "https://query1.finance.yahoo.com/v8/finance/chart/" .. symbol .. "?interval=5m&range=1d"
    local body = self:httpGet(url)
    if body and body ~= "" then
        local ok, data = pcall(json.decode, body)
        if ok and data and data.chart and data.chart.result then
            local res = data.chart.result[1]
            local meta = res.meta
            local price = meta.regularMarketPrice
            local prev = meta.chartPreviousClose
            local diff = price - prev
            local pct = (diff / prev) * 100
            local arrow = diff >= 0 and "▲" or "▼"

            local points = {}
            if res.indicators and res.indicators.quote and res.indicators.quote[1] then
                local closes = res.indicators.quote[1].close or {}
                for _, v in ipairs(closes) do
                    if type(v) == "number" then
                        table.insert(points, v)
                    end
                end
            end
            if #points == 0 then
                points = { prev, price }
            end

            return {
                arrow = arrow,
                is_up = diff >= 0,
                price = string.format("%.2f", price),
                change = string.format("%+.2f (%+.2f%%)", diff, pct),
                prev = prev,
                points = points,
            }
        end
    end
    return {
        arrow = "-",
        is_up = true,
        price = "讀取失敗",
        change = "--",
        prev = 100,
        points = { 100, 100 },
    }
end

function App:buildChartWidget(points, prev_close, chart_w, chart_h)
    local min_v, max_v = prev_close, prev_close
    for _, v in ipairs(points) do
        if v < min_v then min_v = v end
        if v > max_v then max_v = v end
    end
    local span = max_v - min_v
    if span < 0.0001 then span = 1 end
    min_v = min_v - span * 0.1
    max_v = max_v + span * 0.1
    span = max_v - min_v

    local ChartWidget = Widget:extend{
        width = chart_w,
        height = chart_h,
    }
    function ChartWidget:getSize()
        return Geom:new{ w = self.width, h = self.height }
    end
    function ChartWidget:paintTo(bb, x, y)
        local pad_x = Screen:scaleBySize(6)
        local pad_y = Screen:scaleBySize(8)
        local w = self.width - pad_x * 2
        local h = self.height - pad_y * 2
        local ox, oy = x + pad_x, y + pad_y

        local function valToY(val)
            return math.floor(oy + h - ((val - min_v) / span) * h)
        end

        local prev_y = valToY(prev_close)
        local dash = Screen:scaleBySize(8)
        local gap = Screen:scaleBySize(6)
        local dx = ox
        while dx < ox + w do
            local seg = math.min(dash, ox + w - dx)
            bb:paintRect(dx, prev_y, seg, Screen:scaleBySize(2), Blitbuffer.COLOR_GRAY)
            dx = dx + dash + gap
        end

        local n = #points
        if n >= 2 then
            local step_x = w / math.max(1, n - 1)
            local thick = Screen:scaleBySize(4)
            for i = 1, n - 1 do
                local x1 = math.floor(ox + (i - 1) * step_x)
                local y1 = valToY(points[i])
                local x2 = math.floor(ox + i * step_x)
                local y2 = valToY(points[i + 1])

                local steps = math.max(math.abs(x2 - x1), math.abs(y2 - y1), 1)
                for s = 0, steps do
                    local px = math.floor(x1 + (x2 - x1) * (s / steps))
                    local py = math.floor(y1 + (y2 - y1) * (s / steps))
                    bb:paintRect(px - 1, py - 1, thick, thick, Blitbuffer.COLOR_BLACK)
                end
            end
        end
    end
    return ChartWidget:new{}
end

function App:buildStockCard(item, quote, card_w, card_h)
    local title_face  = Font:getFace("cfont", 26)
    local price_face  = Font:getFace("cfont", 44)
    local change_face = Font:getFace("cfont", 24)

    local header_widget = TextWidget:new{
        text = string.format("%s  %s", item.name, item.code:gsub("%.TW", "")),
        face = title_face,
    }
    local price_widget = TextWidget:new{
        text = quote.price,
        face = price_face,
    }
    local change_badge = FrameContainer:new{
        padding = Screen:scaleBySize(6),
        bordersize = Screen:scaleBySize(2),
        color = Blitbuffer.COLOR_BLACK,
        background = quote.is_up and Blitbuffer.COLOR_BLACK or Blitbuffer.COLOR_WHITE,
        TextWidget:new{
            text = string.format("%s %s", quote.arrow, quote.change),
            face = change_face,
            fgcolor = quote.is_up and Blitbuffer.COLOR_WHITE or Blitbuffer.COLOR_BLACK,
        },
    }

    local inner_w = card_w - Screen:scaleBySize(28)
    local gap = math.max(10, inner_w - price_widget:getSize().w - change_badge:getSize().w)

    local top_row = HorizontalGroup:new{
        align = "center",
        price_widget,
        HorizontalSpan:new{ width = gap },
        change_badge,
    }

    local chart_h = math.max(Screen:scaleBySize(120), card_h - Screen:scaleBySize(130))
    local chart_widget = self:buildChartWidget(quote.points, quote.prev, inner_w, chart_h)

    local content = VerticalGroup:new{
        align = "left",
        header_widget,
        VerticalSpan:new{ width = Screen:scaleBySize(4) },
        top_row,
        VerticalSpan:new{ width = Screen:scaleBySize(6) },
        chart_widget,
    }

    return FrameContainer:new{
        width = card_w,
        height = card_h,
        padding = Screen:scaleBySize(14),
        bordersize = Screen:scaleBySize(3),
        radius = Screen:scaleBySize(10),
        color = Blitbuffer.COLOR_BLACK,
        background = Blitbuffer.COLOR_WHITE,
        content,
    }
end

function App:closeView(ctx, is_manual)
    self:clearIdleTimer(ctx)
    if is_manual then
        ctx.manual_override = true
    end
    if ctx.refresh_task then
        UIManager:unschedule(ctx.refresh_task)
        ctx.refresh_task = nil
    end
    if ctx.screen_widget then
        UIManager:close(ctx.screen_widget)
        ctx.screen_widget = nil
    end
    ctx.current_mode = nil
end

function App:showDashboard(ctx)
    self:closeView(ctx, false)
    ctx.current_mode = "stock"
    ctx.manual_override = false

    local screen_w = Screen:getWidth()
    local screen_h = Screen:getHeight()
    local card_w = screen_w - Screen:scaleBySize(24)
    local card_h = math.floor((screen_h - Screen:scaleBySize(90)) / 2)

    local main_group = VerticalGroup:new{ align = "center" }

    for _, item in ipairs(TARGET_STOCKS) do
        local quote = self:fetchQuoteWithChart(item.code)
        table.insert(main_group, self:buildStockCard(item, quote, card_w, card_h))
        table.insert(main_group, VerticalSpan:new{ width = Screen:scaleBySize(10) })
    end

    local footer = TextWidget:new{
        text = string.format("更新 %s | 虛線為昨收平盤 | 輕點螢幕切至年曆", os.date("%H:%M:%S")),
        face = Font:getFace("cfont", 16),
    }
    table.insert(main_group, footer)

    local view = InputContainer:new{
        dimen = Geom:new{ w = screen_w, h = screen_h },
        covers_fullscreen = true,
    }
    view[1] = FrameContainer:new{
        width = screen_w,
        height = screen_h,
        bordersize = 0,
        padding = 0,
        background = Blitbuffer.COLOR_WHITE,
        CenterContainer:new{
            dimen = { w = screen_w, h = screen_h },
            main_group,
        },
    }
    view.ges_events = {
        TapToCalendar = {
            GestureRange:new{
                ges = "tap",
                range = Geom:new{ x = 0, y = 0, w = screen_w, h = screen_h },
            },
        },
        PanToCalendar = {
            GestureRange:new{
                ges = "pan_release",
                range = Geom:new{ x = 0, y = 0, w = screen_w, h = screen_h },
            },
        },
    }
    view.onTapToCalendar = function()
        ctx.manual_override = true
        self:showYearCalendar(ctx)
        return true
    end
    view.onPanToCalendar = view.onTapToCalendar

    ctx.screen_widget = view
    UIManager:show(ctx.screen_widget, "full")

    ctx.refresh_task = function()
        if ctx.current_mode == "stock" and ctx.screen_widget then
            self:showDashboard(ctx)
        end
    end
    UIManager:scheduleIn(300, ctx.refresh_task)
end

-- 極限滿版無邊框 12 個月年曆（貼齊左上角座標系統，確保觸控 100% 精準）
function App:showYearCalendar(ctx)
    self:closeView(ctx, false)
    ctx.current_mode = "year_cal"
    ctx.cal_rendered_date = os.date("%Y-%m-%d")

    local now = os.date("*t")
    local year, cur_month, today = now.year, now.month, now.day
    local in_market = self:isMarketHours()

    local screen_w = Screen:getWidth()
    local screen_h = Screen:getHeight()
    local pad_x = Screen:scaleBySize(10)
    local pad_y = Screen:scaleBySize(8)
    local header_h = Screen:scaleBySize(48)

    local grid_w = screen_w - pad_x * 2
    local grid_h = screen_h - pad_y * 2 - header_h
    local col_gap = Screen:scaleBySize(12)
    local row_gap = Screen:scaleBySize(8)
    local block_w = math.floor((grid_w - col_gap * 2) / 3)
    local block_h = math.floor((grid_h - row_gap * 3) / 4)
    local title_h = Screen:scaleBySize(28)
    local day_cell_w = math.floor(block_w / 7)
    local day_cell_h = math.floor((block_h - title_h) / 6)

    local main_group = VerticalGroup:new{ align = "left" }

    -- 頂部可點擊工具列：[看盤] | 2026 今日 12/13 | [退出]
    local btn_w = Screen:scaleBySize(110)
    local mid_w = grid_w - btn_w * 2

    local btn_stock = FrameContainer:new{
        width = btn_w,
        height = header_h - Screen:scaleBySize(6),
        padding = 0,
        bordersize = Screen:scaleBySize(2),
        color = Blitbuffer.COLOR_BLACK,
        background = Blitbuffer.COLOR_WHITE,
        CenterContainer:new{
            dimen = { w = btn_w, h = header_h - Screen:scaleBySize(6) },
            TextWidget:new{ text = "看盤", face = Font:getFace("cfont", 22) },
        },
    }

    local hint = in_market and "閒置2分回看盤" or "點月份放大"
    local top_title = FrameContainer:new{
        width = mid_w,
        height = header_h - Screen:scaleBySize(6),
        padding = 0,
        bordersize = 0,
        background = Blitbuffer.COLOR_WHITE,
        CenterContainer:new{
            dimen = { w = mid_w, h = header_h - Screen:scaleBySize(6) },
            TextWidget:new{
                text = string.format("%d 今日 %02d/%02d (%s)", year, cur_month, today, hint),
                face = Font:getFace("cfont", 21),
            },
        },
    }

    local btn_exit = FrameContainer:new{
        width = btn_w,
        height = header_h - Screen:scaleBySize(6),
        padding = 0,
        bordersize = Screen:scaleBySize(2),
        color = Blitbuffer.COLOR_BLACK,
        background = Blitbuffer.COLOR_WHITE,
        CenterContainer:new{
            dimen = { w = btn_w, h = header_h - Screen:scaleBySize(6) },
            TextWidget:new{ text = "退出", face = Font:getFace("cfont", 22) },
        },
    }

    local top_bar = HorizontalGroup:new{
        align = "center",
        btn_stock,
        top_title,
        btn_exit,
    }
    table.insert(main_group, top_bar)
    table.insert(main_group, VerticalSpan:new{ width = Screen:scaleBySize(6) })

    local month_rects = {}

    for r = 0, 3 do
        local m_row = HorizontalGroup:new{ align = "top" }
        for c = 0, 2 do
            local m = r * 3 + c + 1
            local is_cur_m = (m == cur_month)
            local first_wday = os.date("*t", os.time{ year = year, month = m, day = 1 }).wday
            local ny = (m == 12) and (year + 1) or year
            local nm = (m == 12) and 1 or (m + 1)
            local dim = os.date("*t", os.time{ year = ny, month = nm, day = 0 }).day

            local m_box = VerticalGroup:new{ align = "left" }

            local m_title = FrameContainer:new{
                width = day_cell_w * 7,
                height = title_h,
                padding = 0,
                bordersize = 0,
                background = is_cur_m and Blitbuffer.COLOR_BLACK or Blitbuffer.COLOR_WHITE,
                TextWidget:new{
                    text = string.format(" %d月", m),
                    face = Font:getFace("cfont", 22),
                    fgcolor = is_cur_m and Blitbuffer.COLOR_WHITE or Blitbuffer.COLOR_BLACK,
                },
            }
            table.insert(m_box, m_title)

            local d_row = HorizontalGroup:new{ align = "center" }
            for
