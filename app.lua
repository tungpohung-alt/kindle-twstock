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
local Device = require("device")
local Screen = Device.screen
local UIManager = require("ui/uimanager")
local https = require("ssl.https")
local ltn12 = require("ltn12")
local json = require("json")

pcall(function() https.TIMEOUT = 6 end)

local App = {}

local OPEN_HOUR, OPEN_MIN   = 9, 0
local CLOSE_HOUR, CLOSE_MIN = 13, 30
local WEEKDAYS_ONLY         = true
local IDLE_RETURN_SECONDS   = 120   -- 盤中看年/月曆閒置幾秒自動回看盤

local FL_AUTO_OFF_ENABLED   = true  -- 背光無觸碰自動關閉
local FL_AUTO_OFF_SECONDS   = 30    -- 觸碰後亮燈秒數（時間到自動熄滅）
local FL_TOUCH_LEVEL        = 10    -- 觸碰喚醒時的保底亮度 (Kindle Voyage: 1~24)
local KEEP_AWAKE_FOREVER    = true  -- 看板顯示期間永遠不休眠

-- 高雄市三民區大昌二路28號座標與快取設定
local WEATHER_LAT           = 22.6468
local WEATHER_LON           = 120.3323
local WEATHER_LABEL         = "大昌"
local WEATHER_CACHE_SECONDS = 1800  -- 每 30 分鐘更新一次天氣

local TARGET_STOCKS = {
    { code = "^TWII",   name = "加權指數" },
    { code = "0050.TW", name = "元大台灣50" },
}

local WDAY_ZH = { "日", "一", "二", "三", "四", "五", "六" }

function App:httpGet(url, no_cache_buster)
    local resp = {}
    local target_url = url
    if not no_cache_buster then
        local sep = url:find("?") and "&" or "?"
        target_url = url .. sep .. "t=" .. os.time()
    end
    local _, code = https.request{
        url = target_url,
        headers = { ["User-Agent"] = "Mozilla/5.0" },
        sink = ltn12.sink.table(resp),
    }
    if code == 200 then
        return table.concat(resp)
    end
    return nil
end

function App:formatTime12(now)
    local h = now.hour
    local ampm = (h >= 12) and "PM" or "AM"
    local h12 = h % 12
    if h12 == 0 then h12 = 12 end
    return string.format("%02d:%02d %s", h12, now.min, ampm)
end

function App:weatherCodeToText(code)
    if code == 0 then return "晴" end
    if code == 1 or code == 2 then return "多雲" end
    if code == 3 then return "陰" end
    if code == 45 or code == 48 then return "霧" end
    if code == 51 or code == 53 or code == 55 or code == 56 or code == 57 then return "毛雨" end
    if code == 61 or code == 63 or code == 65 or code == 66 or code == 67 then return "雨" end
    if code == 71 or code == 73 or code == 75 or code == 77 or code == 85 or code == 86 then return "雪" end
    if code == 80 or code == 81 or code == 82 then return "陣雨" end
    if code == 95 or code == 96 or code == 99 then return "雷雨" end
    return "多雲"
end

function App:getWeatherText(ctx, force_fetch)
    local now_ts = os.time()
    if not force_fetch and ctx.weather_cache and (now_ts - ctx.weather_cache.fetched_at) < WEATHER_CACHE_SECONDS then
        return ctx.weather_cache.text
    end

    local url = string.format(
        "https://api.open-meteo.com/v1/forecast?latitude=%.4f&longitude=%.4f&current=temperature_2m,weather_code&daily=precipitation_probability_max&timezone=Asia%%2FTaipei&forecast_days=1",
        WEATHER_LAT,
        WEATHER_LON
    )
    local body = self:httpGet(url, true)
    if body and body ~= "" then
        local ok, data = pcall(json.decode, body)
        if ok and data and data.current and type(data.current.temperature_2m) == "number" then
            local temp = math.floor(data.current.temperature_2m + 0.5)
            local desc = self:weatherCodeToText(data.current.weather_code)
            local rain = nil
            if data.daily and data.daily.precipitation_probability_max then
                rain = data.daily.precipitation_probability_max[1]
            end
            local txt
            if type(rain) == "number" then
                txt = string.format("%s %d°C %s %d%%", WEATHER_LABEL, temp, desc, math.floor(rain + 0.5))
            else
                txt = string.format("%s %d°C %s", WEATHER_LABEL, temp, desc)
            end
            ctx.weather_cache = { text = txt, fetched_at = now_ts }
            return txt
        end
    end

    -- 抓取失敗時保留舊快取（或顯示預設），並設為 60 秒後自動重試
    local fallback = (ctx.weather_cache and ctx.weather_cache.text) or (WEATHER_LABEL .. " --°C")
    ctx.weather_cache = { text = fallback, fetched_at = now_ts - WEATHER_CACHE_SECONDS + 60 }
    return fallback
end

function App:buildTopBar(ctx, grid_w, header_h, btn_w, left_label, right_label)
    local now = os.date("*t")
    local time_str = self:formatTime12(now)
    local wday_str = WDAY_ZH[now.wday] or ""
    local weather_str = self:getWeatherText(ctx, false)
    local mid_w = grid_w - btn_w * 2
    local bar_inner_h = header_h - Screen:scaleBySize(4)

    local btn_left = FrameContainer:new{
        width = btn_w,
        height = bar_inner_h,
        padding = 0,
        bordersize = Screen:scaleBySize(2),
        color = Blitbuffer.COLOR_BLACK,
        background = Blitbuffer.COLOR_WHITE,
        CenterContainer:new{
            dimen = { w = btn_w, h = bar_inner_h },
            TextWidget:new{
                text = left_label,
                face = Font:getFace("cfont", 19),
            },
        },
    }

    local center_text = string.format("%02d/%02d(%s) %s | %s", now.month, now.day, wday_str, time_str, weather_str)
    local top_title = FrameContainer:new{
        width = mid_w,
        height = bar_inner_h,
        padding = 0,
        bordersize = 0,
        background = Blitbuffer.COLOR_WHITE,
        CenterContainer:new{
            dimen = { w = mid_w, h = bar_inner_h },
            TextWidget:new{
                text = center_text,
                face = Font:getFace("cfont", 18),
                max_width = mid_w - Screen:scaleBySize(8),
            },
        },
    }

    local btn_right = FrameContainer:new{
        width = btn_w,
        height = bar_inner_h,
        padding = 0,
        bordersize = Screen:scaleBySize(2),
        color = Blitbuffer.COLOR_BLACK,
        background = Blitbuffer.COLOR_WHITE,
        CenterContainer:new{
            dimen = { w = btn_w, h = bar_inner_h },
            TextWidget:new{
                text = right_label,
                face = Font:getFace("cfont", 19),
            },
        },
    }

    return HorizontalGroup:new{
        align = "center",
        btn_left,
        top_title,
        btn_right,
    }
end

function App:shiftMonth(year, month, delta)
    local m = month + delta
    local y = year
    while m < 1 do
        m = m + 12
        y = y - 1
    end
    while m > 12 do
        m = m - 12
        y = y + 1
    end
    return y, m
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

function App:setKeepAwake(ctx, enable)
    if not KEEP_AWAKE_FOREVER then return end
    if ctx.keep_awake_state == enable then return end
    ctx.keep_awake_state = enable
    if enable then
        os.execute("lipc-set-prop -i com.lab126.powerd preventScreenSaver 1 >/dev/null 2>&1")
        if G_reader_settings and not ctx.koreader_sleep_disabled then
            ctx.koreader_sleep_disabled = true
            G_reader_settings:saveSetting("auto_suspend_timeout_seconds", -1)
            G_reader_settings:saveSetting("auto_standby_timeout_seconds", -1)
            G_reader_settings:flush()
        end
    else
        os.execute("lipc-set-prop -i com.lab126.powerd preventScreenSaver 0 >/dev/null 2>&1")
    end
end

function App:clearFrontlightTimer(ctx)
    if ctx.fl_off_task then
        UIManager:unschedule(ctx.fl_off_task)
        ctx.fl_off_task = nil
    end
end

function App:turnOffFrontlightNow()
    if not FL_AUTO_OFF_ENABLED then return end
    pcall(function()
        if Device:hasFrontlight() then
            local powerd = Device:getPowerDevice()
            if powerd then
                powerd:turnOffFrontlight()
            end
        end
    end)
end

function App:wakeFrontlight(ctx)
    if not FL_AUTO_OFF_ENABLED then return end
    self:clearFrontlightTimer(ctx)
    local app = self
    pcall(function()
        if Device:hasFrontlight() then
            local powerd = Device:getPowerDevice()
            if powerd then
                if powerd:isFrontlightOff() then
                    powerd:turnOnFrontlight()
                end
                if powerd:frontlightIntensity() <= 0 then
                    powerd:setIntensity(FL_TOUCH_LEVEL)
                end
            end
        end
    end)
    ctx.fl_off_task = function()
        ctx.fl_off_task = nil
        app:turnOffFrontlightNow()
    end
    UIManager:scheduleIn(FL_AUTO_OFF_SECONDS, ctx.fl_off_task)
end

function App:ensureFrontlightOffIfIdle(ctx)
    if FL_AUTO_OFF_ENABLED and not ctx.fl_off_task then
        self:turnOffFrontlightNow()
    end
end

function App:clearIdleTimer(ctx)
    if ctx.idle_task then
        UIManager:unschedule(ctx.idle_task)
        ctx.idle_task = nil
    end
end

function App:resetIdleTimer(ctx)
    self:clearIdleTimer(ctx)
    local app = self
    if app:isMarketHours() and (ctx.current_mode == "year_cal" or ctx.current_mode == "month_cal") then
        ctx.idle_task = function()
            ctx.idle_task = nil
            if app:isMarketHours() and (ctx.current_mode == "year_cal" or ctx.current_mode == "month_cal") then
                ctx.manual_override = false
                app:showDashboard(ctx, false, "full", true, false)
            end
        end
        UIManager:scheduleIn(IDLE_RETURN_SECONDS, ctx.idle_task)
    end
end

function App:fetchQuoteWithChart(ctx, symbol, force_fetch)
    ctx.quote_cache = ctx.quote_cache or {}
    if not force_fetch and ctx.quote_cache[symbol] then
        return ctx.quote_cache[symbol]
    end

    local url = "https://query1.finance.yahoo.com/v8/finance/chart/" .. symbol .. "?interval=5m&range=1d"
    local body = self:httpGet(url, false)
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

            local q = {
                arrow = arrow,
                is_up = diff >= 0,
                price = string.format("%.2f", price),
                change = string.format("%+.2f (%+.2f%%)", diff, pct),
                prev = prev,
                points = points,
            }
            ctx.quote_cache[symbol] = q
            ctx.quote_updated_str = self:formatTime12(os.date("*t"))
            return q
        end
    end

    if ctx.quote_cache[symbol] then
        return ctx.quote_cache[symbol]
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
    local title_face  = Font:getFace("cfont", 24)
    local price_face  = Font:getFace("cfont", 42)
    local change_face = Font:getFace("cfont", 22)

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

    local chart_h = math.max(Screen:scaleBySize(110), card_h - Screen:scaleBySize(128))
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

function App:closeView(ctx, is_manual, keep_timers)
    if not keep_timers then
        self:clearIdleTimer(ctx)
        if ctx.refresh_task then
            UIManager:unschedule(ctx.refresh_task)
            ctx.refresh_task = nil
        end
    end
    if is_manual then
        ctx.manual_override = true
        self:clearFrontlightTimer(ctx)
        self:setKeepAwake(ctx, false)
    end
    if ctx.screen_widget then
        UIManager:close(ctx.screen_widget)
        ctx.screen_widget = nil
    end
    ctx.current_mode = nil
end

function App:showDashboard(ctx, is_manual, refresh_type, force_fetch, is_clock_tick)
    local app = self
    app:closeView(ctx, false, is_clock_tick)
    app:setKeepAwake(ctx, true)
    ctx.current_mode = "stock"
    ctx.rendered_min_key = os.date("%Y-%m-%d %H:%M")
    if is_manual ~= nil then
        ctx.manual_override = is_manual and true or false
    end

    local do_fetch = (force_fetch ~= false)
    local screen_w = Screen:getWidth()
    local screen_h = Screen:getHeight()
    local pad_x = Screen:scaleBySize(10)
    local pad_y = Screen:scaleBySize(8)
    local header_h = Screen:scaleBySize(46)
    local btn_w = Screen:scaleBySize(86)
    local grid_w = screen_w - pad_x * 2
    local card_w = grid_w
    local card_h = math.floor((screen_h - pad_y * 2 - header_h - Screen:scaleBySize(56)) / 2)

    local main_group = VerticalGroup:new{ align = "center" }
    table.insert(main_group, app:buildTopBar(ctx, grid_w, header_h, btn_w, "年曆", "退出"))
    table.insert(main_group, VerticalSpan:new{ width = Screen:scaleBySize(8) })

    for _, item in ipairs(TARGET_STOCKS) do
        local quote = app:fetchQuoteWithChart(ctx, item.code, do_fetch)
        table.insert(main_group, app:buildStockCard(item, quote, card_w, card_h))
        table.insert(main_group, VerticalSpan:new{ width = Screen:scaleBySize(8) })
    end

    local updated_t = ctx.quote_updated_str or app:formatTime12(os.date("*t"))
    local footer = TextWidget:new{
        text = string.format("報價更新 %s | 虛線為昨收平盤 | 輕點螢幕切至年曆", updated_t),
        face = Font:getFace("cfont", 15),
    }
    table.insert(main_group, footer)

    local view = InputContainer:new{
        dimen = Geom:new{ w = screen_w, h = screen_h },
        modal = true,
        covers_fullscreen = true,
        ges_events = {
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
        },
    }
    view[1] = FrameContainer:new{
        width = screen_w,
        height = screen_h,
        bordersize = 0,
        padding_left = pad_x,
        padding_top = pad_y,
        padding_right = pad_x,
        padding_bottom = pad_y,
        background = Blitbuffer.COLOR_WHITE,
        main_group,
    }
    view.onTapToCalendar = function(_, arg, ges)
        app:wakeFrontlight(ctx)
        local ev = ges or arg
        local pos = ev and ev.pos
        if pos and pos.x and pos.y then
            if pos.y <= (pad_y + header_h + Screen:scaleBySize(14))
                and pos.x >= (screen_w - pad_x - btn_w - Screen:scaleBySize(24)) then
                app:closeView(ctx, true, false)
                return true
            end
        end
        ctx.manual_override = true
        app:showYearCalendar(ctx, "full", false)
        return true
    end
    view.onPanToCalendar = view.onTapToCalendar

    ctx.screen_widget = view
    UIManager:show(ctx.screen_widget, refresh_type or "full")
    app:ensureFrontlightOffIfIdle(ctx)

    if not is_clock_tick then
        ctx.refresh_task = function()
            if ctx.current_mode == "stock" and ctx.screen_widget then
                app:showDashboard(ctx, ctx.manual_override, "full", true, false)
            end
        end
        UIManager:scheduleIn(300, ctx.refresh_task)
    end
end

function App:showYearCalendar(ctx, refresh_type, is_clock_tick)
    local app = self
    app:closeView(ctx, false, is_clock_tick)
    app:setKeepAwake(ctx, true)
    ctx.current_mode = "year_cal"
    ctx.cal_rendered_date = os.date("%Y-%m-%d")
    ctx.rendered_min_key = os.date("%Y-%m-%d %H:%M")

    local now = os.date("*t")
    local year, cur_month, today = now.year, now.month, now.day

    local screen_w = Screen:getWidth()
    local screen_h = Screen:getHeight()
    local pad_x = Screen:scaleBySize(10)
    local pad_y = Screen:scaleBySize(8)
    local header_h = Screen:scaleBySize(46)
    local btn_w = Screen:scaleBySize(86)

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
    table.insert(main_group, app:buildTopBar(ctx, grid_w, header_h, btn_w, "看盤", "退出"))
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
            for slot = 1, 42 do
                local d_num = slot - (first_wday - 1)
                local valid = (d_num >= 1 and d_num <= dim)
                local is_today = (is_cur_m and valid and d_num == today)
                local is_wknd = ((slot % 7 == 1) or (slot % 7 == 0))

                local cell = FrameContainer:new{
                    width = day_cell_w,
                    height = day_cell_h,
                    padding = 0,
                    bordersize = 0,
                    background = is_today and Blitbuffer.COLOR_BLACK or Blitbuffer.COLOR_WHITE,
                    CenterContainer:new{
                        dimen = { w = day_cell_w, h = day_cell_h },
                        TextWidget:new{
                            text = valid and tostring(d_num) or "",
                            face = Font:getFace("cfont", 17),
                            fgcolor = is_today and Blitbuffer.COLOR_WHITE
                                or (is_wknd and Blitbuffer.COLOR_GRAY or Blitbuffer.COLOR_BLACK),
                        },
                    },
                }
                table.insert(d_row, cell)
                if slot % 7 == 0 then
                    table.insert(m_box, d_row)
                    d_row = HorizontalGroup:new{ align = "center" }
                end
            end

            table.insert(m_row, m_box)
            if c < 2 then
                table.insert(m_row, HorizontalSpan:new{ width = col_gap })
            end

            local rx = pad_x + c * (block_w + col_gap)
            local ry = pad_y + header_h + r * (block_h + row_gap)
            table.insert(month_rects, {
                month = m,
                x = rx,
                y = ry,
                w = block_w,
                h = block_h,
            })
        end
        table.insert(main_group, m_row)
        if r < 3 then
            table.insert(main_group, VerticalSpan:new{ width = row_gap })
        end
    end

    local view = InputContainer:new{
        dimen = Geom:new{ w = screen_w, h = screen_h },
        modal = true,
        covers_fullscreen = true,
        ges_events = {
            TapYear = {
                GestureRange:new{
                    ges = "tap",
                    range = Geom:new{ x = 0, y = 0, w = screen_w, h = screen_h },
                },
            },
            PanYear = {
                GestureRange:new{
                    ges = "pan_release",
                    range = Geom:new{ x = 0, y = 0, w = screen_w, h = screen_h },
                },
            },
        },
    }
    view[1] = FrameContainer:new{
        width = screen_w,
        height = screen_h,
        bordersize = 0,
        padding_left = pad_x,
        padding_top = pad_y,
        padding_right = pad_x,
        padding_bottom = pad_y,
        background = Blitbuffer.COLOR_WHITE,
        main_group,
    }

    view.onTapYear = function(_, arg, ges)
        app:wakeFrontlight(ctx)
        local ev = ges or arg
        local pos = ev and ev.pos
        if pos and pos.x and pos.y then
            if pos.y <= (pad_y + header_h + Screen:scaleBySize(14)) then
                if pos.x <= (pad_x + btn_w + Screen:scaleBySize(24)) then
                    app:showDashboard(ctx, true, "full", true, false)
                    return true
                elseif pos.x >= (screen_w - pad_x - btn_w - Screen:scaleBySize(24)) then
                    app:closeView(ctx, true, false)
                    return true
                end
            end
            for _, mr in ipairs(month_rects) do
                if pos.x >= mr.x and pos.x <= (mr.x + mr.w) and pos.y >= mr.y and pos.y <= (mr.y + mr.h) then
                    app:showThreeMonthCalendar(ctx, year, mr.month, "full", false)
                    return true
                end
            end
        end
        app:resetIdleTimer(ctx)
        return true
    end
    view.onPanYear = view.onTapYear

    ctx.screen_widget = view
    UIManager:show(ctx.screen_widget, refresh_type or "full")
    app:ensureFrontlightOffIfIdle(ctx)
    if not is_clock_tick then
        app:resetIdleTimer(ctx)
    end
end

-- 上中下三個月垂直堆疊視圖（例如點 7 月，顯示 6、7、8 月，支援自動跨年）
function App:showThreeMonthCalendar(ctx, focus_year, focus_month, refresh_type, is_clock_tick)
    local app = self
    app:closeView(ctx, false, is_clock_tick)
    app:setKeepAwake(ctx, true)
    ctx.current_mode = "month_cal"
    ctx.focus_year = focus_year
    ctx.focus_month = focus_month
    ctx.rendered_min_key = os.date("%Y-%m-%d %H:%M")

    local now = os.date("*t")
    local screen_w = Screen:getWidth()
    local screen_h = Screen:getHeight()
    local pad_x = Screen:scaleBySize(10)
    local pad_y = Screen:scaleBySize(8)
    local header_h = Screen:scaleBySize(46)
    local btn_w = Screen:scaleBySize(86)
    local grid_w = screen_w - pad_x * 2

    local block_gap = Screen:scaleBySize(8)
    local avail_h = screen_h - pad_y * 2 - header_h - Screen:scaleBySize(10)
    local block_h = math.floor((avail_h - block_gap * 2) / 3)

    local main_group = VerticalGroup:new{ align = "left" }
    table.insert(main_group, app:buildTopBar(ctx, grid_w, header_h, btn_w, "看盤", "回年曆"))
    table.insert(main_group, VerticalSpan:new{ width = Screen:scaleBySize(6) })

    local deltas = { -1, 0, 1 }
    for idx, delta in ipairs(deltas) do
        local y, m = app:shiftMonth(focus_year, focus_month, delta)
        local is_focus = (delta == 0)
        local is_cur_ym = (now.year == y and now.month == m)
        local first_wday = os.date("*t", os.time{ year = y, month = m, day = 1 }).wday
        local ny = (m == 12) and (y + 1) or y
        local nm = (m == 12) and 1 or (m + 1)
        local dim = os.date("*t", os.time{ year = ny, month = nm, day = 0 }).day

        local border = is_focus and Screen:scaleBySize(3) or Screen:scaleBySize(1)
        local b_pad = Screen:scaleBySize(4)
        local inner_w = grid_w - border * 2 - b_pad * 2
        local inner_h = block_h - border * 2 - b_pad * 2
        local m_title_h = Screen:scaleBySize(26)
        local wk_h = Screen:scaleBySize(22)
        local cell_w = math.floor(inner_w / 7)
        local cell_h = math.floor((inner_h - m_title_h - wk_h) / 6)

        local m_box = VerticalGroup:new{ align = "left" }

        local m_title = FrameContainer:new{
            width = cell_w * 7,
            height = m_title_h,
            padding = 0,
            bordersize = 0,
            background = is_focus and Blitbuffer.COLOR_BLACK or Blitbuffer.COLOR_WHITE,
            CenterContainer:new{
                dimen = { w = cell_w * 7, h = m_title_h },
                TextWidget:new{
                    text = string.format("%d 年 %02d 月", y, m),
                    face = Font:getFace("cfont", 20),
                    fgcolor = is_focus and Blitbuffer.COLOR_WHITE or Blitbuffer.COLOR_BLACK,
                },
            },
        }
        table.insert(m_box, m_title)

        local wk_row = HorizontalGroup:new{ align = "center" }
        for i, wn in ipairs(WDAY_ZH) do
            local is_wknd = (i == 1 or i == 7)
            table.insert(wk_row, FrameContainer:new{
                width = cell_w,
                height = wk_h,
                padding = 0,
                bordersize = 0,
                background = Blitbuffer.COLOR_WHITE,
                CenterContainer:new{
                    dimen = { w = cell_w, h = wk_h },
                    TextWidget:new{
                        text = wn,
                        face = Font:getFace("cfont", 16),
                        fgcolor = is_wknd and Blitbuffer.COLOR_GRAY or Blitbuffer.COLOR_BLACK,
                    },
                },
            })
        end
        table.insert(m_box, wk_row)

        local d_row = HorizontalGroup:new{ align = "center" }
        for slot = 1, 42 do
            local d_num = slot - (first_wday - 1)
            local valid = (d_num >= 1 and d_num <= dim)
            local is_today = (is_cur_ym and valid and d_num == now.day)
            local is_wknd = ((slot % 7 == 1) or (slot % 7 == 0))

            table.insert(d_row, FrameContainer:new{
                width = cell_w,
                height = cell_h,
                padding = 0,
                bordersize = 0,
                background = is_today and Blitbuffer.COLOR_BLACK or Blitbuffer.COLOR_WHITE,
                CenterContainer:new{
                    dimen = { w = cell_w, h = cell_h },
                    TextWidget:new{
                        text = valid and tostring(d_num) or "",
                        face = Font:getFace("cfont", is_focus and 23 or 20),
                        fgcolor = is_today and Blitbuffer.COLOR_WHITE
                            or (is_wknd and Blitbuffer.COLOR_GRAY or Blitbuffer.COLOR_BLACK),
                    },
                },
            })
            if slot % 7 == 0 then
                table.insert(m_box, d_row)
                d_row = HorizontalGroup:new{ align = "center" }
            end
        end

        local m_card = FrameContainer:new{
            width = grid_w,
            height = block_h,
            padding = b_pad,
            bordersize = border,
            radius = Screen:scaleBySize(6),
            color = Blitbuffer.COLOR_BLACK,
            background = Blitbuffer.COLOR_WHITE,
            m_box,
        }
        table.insert(main_group, m_card)
        if idx < 3 then
            table.insert(main_group, VerticalSpan:new{ width = block_gap })
        end
    end

    local view = InputContainer:new{
        dimen = Geom:new{ w = screen_w, h = screen_h },
        modal = true,
        covers_fullscreen = true,
        ges_events = {
            TapThreeMonth = {
                GestureRange:new{
                    ges = "tap",
                    range = Geom:new{ x = 0, y = 0, w = screen_w, h = screen_h },
                },
            },
            PanThreeMonth = {
                GestureRange:new{
                    ges = "pan_release",
                    range = Geom:new{ x = 0, y = 0, w = screen_w, h = screen_h },
                },
            },
        },
    }
    view[1] = FrameContainer:new{
        width = screen_w,
        height = screen_h,
        bordersize = 0,
        padding_left = pad_x,
        padding_top = pad_y,
        padding_right = pad_x,
        padding_bottom = pad_y,
        background = Blitbuffer.COLOR_WHITE,
        main_group,
    }

    view.onTapThreeMonth = function(_, arg, ges)
        app:wakeFrontlight(ctx)
        local ev = ges or arg
        local pos = ev and ev.pos
        if pos and pos.x and pos.y then
            if pos.y <= (pad_y + header_h + Screen:scaleBySize(14))
                and pos.x <= (pad_x + btn_w + Screen:scaleBySize(24)) then
                app:showDashboard(ctx, true, "full", true, false)
                return true
            end
        end
        app:showYearCalendar(ctx, "full", false)
        return true
    end
    view.onPanThreeMonth = view.onTapThreeMonth

    ctx.screen_widget = view
    UIManager:show(ctx.screen_widget, refresh_type or "full")
    app:ensureFrontlightOffIfIdle(ctx)
    if not is_clock_tick then
        app:resetIdleTimer(ctx)
    end
end

function App:onTick(ctx)
    local in_market = self:isMarketHours()
    local today_str = os.date("%Y-%m-%d")
    local cur_min_key = os.date("%Y-%m-%d %H:%M")

    if ctx.last_in_market == true and in_market == false then
        ctx.last_in_market = false
        ctx.manual_override = false
        self:showYearCalendar(ctx, "full", false)
        return
    end
    ctx.last_in_market = in_market

    if in_market then
        if not ctx.manual_override and ctx.current_mode ~= "stock" then
            self:showDashboard(ctx, false, "full", true, false)
            return
        end
    else
        if not ctx.manual_override and ctx.current_mode ~= "year_cal" and ctx.current_mode ~= "month_cal" then
            self:showYearCalendar(ctx, "full", false)
            return
        end
    end

    -- 每分鐘局部刷新頂部 AM/PM 時間與天氣（不閃黑、不干擾 120 秒閒置與 5 分鐘報價排程）
    if ctx.current_mode == "year_cal" then
        if ctx.cal_rendered_date ~= today_str then
            self:showYearCalendar(ctx, "full", false)
        elseif ctx.rendered_min_key ~= cur_min_key then
            self:showYearCalendar(ctx, "ui", true)
        end
    elseif ctx.current_mode == "month_cal" and ctx.focus_year and ctx.focus_month then
        if ctx.rendered_min_key ~= cur_min_key then
            self:showThreeMonthCalendar(ctx, ctx.focus_year, ctx.focus_month, "ui", true)
        end
    elseif ctx.current_mode == "stock" then
        if ctx.rendered_min_key ~= cur_min_key then
            self:showDashboard(ctx, nil, "ui", false, true)
        end
    end
end

return App
