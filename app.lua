local FrameContainer = require("ui/widget/container/framecontainer")
local CenterContainer = require("ui/widget/container/centercontainer")
local InputContainer = require("ui/widget/container/inputcontainer")
local VerticalGroup = require("ui/widget/verticalgroup")
local HorizontalGroup = require("ui/widget/horizontalgroup")
local HorizontalSpan = require("ui/widget/horizontalspan")
local VerticalSpan = require("ui/widget/verticalspan")
local TextWidget = require("ui/widget/textwidget")
local Widget = require("ui/widget/widget")
local ButtonDialog = require("ui/widget/buttondialog")
local InfoMessage = require("ui/widget/infomessage")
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

local ok_net, NetworkMgr = pcall(require, "ui/network/manager")
if not ok_net then NetworkMgr = nil end

pcall(function() https.TIMEOUT = 4 end)

local App = {}

-- 供 index.html 同步解析的核心排程常數（請維持變數名稱格式）
local OPEN_HOUR, OPEN_MIN   = 9, 0
local CLOSE_HOUR, CLOSE_MIN = 13, 30
local WEEKDAYS_ONLY         = true
local IDLE_RETURN_SECONDS   = 120

local TARGET_STOCKS = {
    { code = "^TWII",   name = "加權指數" },
    { code = "0050.TW", name = "元大台灣50" },
}

-- 公司所在位置經緯度（目前為高雄，可視需要微調）
local WEATHER_LAT        = 22.6468
local WEATHER_LON        = 120.3323
local KEEP_AWAKE_FOREVER = true
local PLUGIN_DIR         = "/mnt/us/koreader/plugins/twstock.koplugin/"
local PREFS_PATH         = PLUGIN_DIR .. "user_prefs.json"

-- 預設實機設定（點頂部中央「日期時間｜天氣」或長按頂部開啟調整，永久保存不受熱更新覆蓋）
local DEFAULT_PREFS = {
    style_mode          = "high_contrast", -- "high_contrast" | "pure_black" | "classic"
    cal_font_size       = 19,              -- 17 ~ 21
    cal_bold            = true,            -- true | false
    stock_refresh_min   = 5,               -- 1, 3, 5, 10, 15 分鐘
    weather_refresh_min = 30,              -- 15, 30, 60, 120 分鐘
    fl_auto_off_sec     = 30,              -- 0(不自動關), 15, 30, 60 秒
    fl_touch_level      = 10,              -- 4, 8, 10, 14, 18
}

-- 內建離線備援：2026 & 2027 台灣國定假日（連網時會自動抓取官方同步 JSON 並快取）
local BUILTIN_TW_HOLIDAYS = {
    [2026] = {
        holidays = {
            ["2026-01-01"] = "元旦",
            ["2026-02-15"] = "小年夜",
            ["2026-02-16"] = "除夕",
            ["2026-02-17"] = "春節",
            ["2026-02-18"] = "春節",
            ["2026-02-19"] = "春節",
            ["2026-02-20"] = "補假",
            ["2026-02-27"] = "228補假",
            ["2026-02-28"] = "228",
            ["2026-04-03"] = "補假",
            ["2026-04-04"] = "兒童節",
            ["2026-04-05"] = "清明節",
            ["2026-04-06"] = "補假",
            ["2026-05-01"] = "勞動節",
            ["2026-06-19"] = "端午節",
            ["2026-09-25"] = "中秋節",
            ["2026-09-28"] = "教師節",
            ["2026-10-09"] = "國慶補假",
            ["2026-10-10"] = "國慶日",
            ["2026-10-25"] = "光復節",
            ["2026-10-26"] = "光復補假",
            ["2026-12-25"] = "行憲紀念",
        },
        workdays = {},
    },
    [2027] = {
        holidays = {
            ["2027-01-01"] = "元旦",
            ["2027-02-04"] = "小年夜",
            ["2027-02-05"] = "除夕",
            ["2027-02-06"] = "春節",
            ["2027-02-07"] = "春節",
            ["2027-02-08"] = "春節",
            ["2027-02-09"] = "補假",
            ["2027-02-10"] = "補假",
            ["2027-02-28"] = "228",
            ["2027-03-01"] = "228補假",
            ["2027-04-02"] = "補假",
            ["2027-04-04"] = "兒童節",
            ["2027-04-05"] = "清明節",
            ["2027-04-30"] = "勞動補假",
            ["2027-05-01"] = "勞動節",
            ["2027-06-09"] = "端午節",
            ["2027-09-15"] = "中秋節",
            ["2027-09-28"] = "教師節",
            ["2027-10-10"] = "國慶日",
            ["2027-10-11"] = "國慶補假",
            ["2027-10-25"] = "光復節",
            ["2027-12-24"] = "行憲補假",
            ["2027-12-25"] = "行憲紀念",
        },
        workdays = {},
    },
}

local COLOR_BG_WKND  = Blitbuffer.COLOR_GRAY_E or Blitbuffer.COLOR_LIGHT_GRAY or Blitbuffer.COLOR_WHITE
local COLOR_FILL_UP  = Blitbuffer.COLOR_GRAY_D or Blitbuffer.COLOR_LIGHT_GRAY or Blitbuffer.COLOR_GRAY
local COLOR_FILL_DN  = Blitbuffer.COLOR_GRAY_9 or Blitbuffer.COLOR_GRAY
local COLOR_BASELINE = Blitbuffer.COLOR_GRAY_5 or Blitbuffer.COLOR_DARK_GRAY or Blitbuffer.COLOR_BLACK

local WDAY_ZH = { "日", "一", "二", "三", "四", "五", "六" }

local STYLE_OPTIONS = { "high_contrast", "pure_black", "classic" }
local STYLE_LABELS = {
    high_contrast = "極限粗黑+淺灰底",
    pure_black    = "純黑框線(零灰字)",
    classic       = "原始灰字",
}
local FONT_SIZE_OPTIONS   = { 17, 18, 19, 20, 21 }
local STOCK_MIN_OPTIONS   = { 1, 3, 5, 10, 15 }
local WEATHER_MIN_OPTIONS = { 15, 30, 60, 120 }
local FL_SEC_OPTIONS      = { 0, 15, 30, 60 }
local FL_LEVEL_OPTIONS    = { 4, 8, 10, 14, 18 }

local function cycleOption(list, current)
    for i, v in ipairs(list) do
        if v == current then
            return list[(i % #list) + 1]
        end
    end
    return list[1]
end

local function shortenHolidayName(desc)
    if not desc or desc == "" then return "假" end
    if desc:find("開國") or desc:find("元旦") then return "元旦" end
    if desc:find("小年夜") then return "小年夜" end
    if desc:find("除夕") then return "除夕" end
    if desc:find("春節") then return "春節" end
    if desc:find("和平") or desc:find("228") then return "228" end
    if desc:find("兒童") then return "兒童" end
    if desc:find("清明") or desc:find("掃墓") then return "清明" end
    if desc:find("勞動") then return "勞動" end
    if desc:find("端午") then return "端午" end
    if desc:find("中秋") then return "中秋" end
    if desc:find("教師") or desc:find("孔子") then return "教師" end
    if desc:find("國慶") then return "國慶" end
    if desc:find("光復") then return "光復" end
    if desc:find("行憲") then return "行憲" end
    if desc:find("補假") or desc:find("調整放假") then return "補假" end
    -- UTF-8 安全擷取前 3 個字
    local chars = {}
    for ch in desc:gmatch("[%z\1-\127\194-\244][\128-\191]*") do
        table.insert(chars, ch)
        if #chars >= 3 then break end
    end
    return table.concat(chars)
end

function App:loadPrefs(ctx)
    if ctx.prefs then return ctx.prefs end
    local prefs = {}
    for k, v in pairs(DEFAULT_PREFS) do
        prefs[k] = v
    end
    local f = io.open(PREFS_PATH, "r")
    if f then
        local content = f:read("*a")
        f:close()
        if content and content ~= "" then
            local ok, decoded = pcall(json.decode, content)
            if ok and type(decoded) == "table" then
                for k, default_v in pairs(DEFAULT_PREFS) do
                    if type(decoded[k]) == type(default_v) then
                        prefs[k] = decoded[k]
                    end
                end
            end
        end
    end
    ctx.prefs = prefs
    return prefs
end

function App:savePrefs(ctx)
    if not ctx.prefs then return end
    local ok, encoded = pcall(json.encode, ctx.prefs)
    if ok and encoded then
        local f = io.open(PREFS_PATH, "w")
        if f then
            f:write(encoded)
            f:close()
        end
    end
end

function App:hasWifi()
    if not NetworkMgr then return true end
    local ok, connected = pcall(function()
        if NetworkMgr.isConnected then
            return NetworkMgr:isConnected()
        elseif NetworkMgr.isWifiOn then
            return NetworkMgr:isWifiOn()
        end
        return true
    end)
    if ok then return connected == true end
    return true
end

function App:httpGet(url, no_cache_buster)
    if not self:hasWifi() then return nil end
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

-- 載入指定年份的台灣國定假日（優先本機快取 -> 連網同步 ruyut/TaiwanCalendar -> 離線內建備援）
function App:getYearHolidayTable(ctx, year, force_fetch)
    ctx.holidays_by_year = ctx.holidays_by_year or {}
    if not force_fetch and ctx.holidays_by_year[year] then
        return ctx.holidays_by_year[year]
    end

    local cache_path = PLUGIN_DIR .. string.format("holidays_%d.json", year)
    if not force_fetch then
        local f = io.open(cache_path, "r")
        if f then
            local content = f:read("*a")
            f:close()
            if content and content ~= "" then
                local ok, decoded = pcall(json.decode, content)
                if ok and type(decoded) == "table" and type(decoded.holidays) == "table" then
                    decoded.workdays = decoded.workdays or {}
                    ctx.holidays_by_year[year] = decoded
                    return decoded
                end
            end
        end
    end

    -- 嘗試連網抓取該年官方台灣行事曆 JSON
    ctx.holiday_fetch_tried = ctx.holiday_fetch_tried or {}
    local now_ts = os.time()
    local last_try = ctx.holiday_fetch_tried[year] or 0
    if self:hasWifi() and (force_fetch or (now_ts - last_try) > 21600) then
        ctx.holiday_fetch_tried[year] = now_ts
        local url = string.format("https://cdn.jsdelivr.net/gh/ruyut/TaiwanCalendar/data/%d.json", year)
        local body = self:httpGet(url, true)
        if body and body ~= "" then
            local ok, list = pcall(json.decode, body)
            if ok and type(list) == "table" and #list > 300 then
                local tbl = { holidays = {}, workdays = {} }
                for _, item in ipairs(list) do
                    local ds = item.date
                    if type(ds) == "string" and #ds == 8 then
                        local key = string.format("%s-%s-%s", ds:sub(1, 4), ds:sub(5, 6), ds:sub(7, 8))
                        local is_wknd = (item.week == "六" or item.week == "日")
                        local desc = (type(item.description) == "string") and item.description or ""
                        if item.isHoliday then
                            if (not is_wknd) or desc ~= "" then
                                tbl.holidays[key] = shortenHolidayName(desc)
                            end
                        elseif is_wknd then
                            tbl.workdays[key] = true
                        end
                    end
                end
                local enc_ok, encoded = pcall(json.encode, tbl)
                if enc_ok and encoded then
                    local wf = io.open(cache_path, "w")
                    if wf then
                        wf:write(encoded)
                        wf:close()
                    end
                end
                ctx.holidays_by_year[year] = tbl
                return tbl
            end
        end
    end

    -- 離線或尚無遠端資料時使用內建 2026/2027 台灣假日表
    local fallback = BUILTIN_TW_HOLIDAYS[year] or { holidays = {}, workdays = {} }
    ctx.holidays_by_year[year] = fallback
    return fallback
end

function App:getDayHolidayInfo(ctx, year, month, day, is_weekend)
    local tbl = self:getYearHolidayTable(ctx, year, false)
    local key = string.format("%04d-%02d-%02d", year, month, day)
    local h_name = tbl.holidays and tbl.holidays[key] or nil
    local is_makeup = tbl.workdays and tbl.workdays[key] == true or false
    local is_rest = false
    if h_name then
        is_rest = true
    elseif is_weekend and not is_makeup then
        is_rest = true
    end
    return is_rest, h_name, is_makeup
end

function App:buildMonthHolidaySummary(ctx, year, month, dim)
    local tbl = self:getYearHolidayTable(ctx, year, false)
    if not tbl or not tbl.holidays then return "" end
    local items = {}
    local seen_label = nil
    for d = 1, dim do
        local key = string.format("%04d-%02d-%02d", year, month, d)
        local name = tbl.holidays[key]
        if name then
            local short = shortenHolidayName(name)
            if short ~= seen_label then
                table.insert(items, string.format("%d%s", d, short))
                seen_label = short
            end
        end
    end
    if #items == 0 then return "" end
    return "  [" .. table.concat(items, " ") .. "]"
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
    if not self:hasWifi() then
        return "離線"
    end
    local prefs = self:loadPrefs(ctx)
    local cache_sec = (prefs.weather_refresh_min or 30) * 60
    local now_ts = os.time()

    if not force_fetch and ctx.weather_cache and (now_ts - ctx.weather_cache.fetched_at) < cache_sec then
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
                txt = string.format("%d°C %s %d%%", temp, desc, math.floor(rain + 0.5))
            else
                txt = string.format("%d°C %s", temp, desc)
            end
            ctx.weather_cache = { text = txt, fetched_at = now_ts }
            ctx.net_failed = false
            return txt
        end
    end

    local fallback = (ctx.weather_cache and ctx.weather_cache.text) or "離線"
    ctx.weather_cache = { text = fallback, fetched_at = now_ts - cache_sec + 180 }
    return fallback
end

function App:buildTopBar(ctx, grid_w, header_h, btn_w, left_label, right_label)
    local prefs = self:loadPrefs(ctx)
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
                bold = true,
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
                face = Font:getFace("cfont", 19),
                bold = prefs.cal_bold,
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
                bold = true,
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

-- 開盤時段判斷：週末與台灣平日國定假日皆視為休市（維持顯示年曆）
function App:isMarketHours(ctx)
    local now = os.date("*t")
    if WEEKDAYS_ONLY and (now.wday == 1 or now.wday == 7) then
        return false
    end
    if ctx then
        local _, h_name = self:getDayHolidayInfo(ctx, now.year, now.month, now.day, false)
        if h_name then
            return false
        end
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

-- 強制硬體同步熄滅背光（避免 KOReader 快取不同步導致關不掉）
function App:turnOffFrontlightNow(ctx)
    local prefs = self:loadPrefs(ctx)
    if (prefs.fl_auto_off_sec or 0) <= 0 then return end
    pcall(function()
        if Device:hasFrontlight() then
            local powerd = Device:getPowerDevice()
            if powerd then
                if powerd.setIntensity then
                    powerd:setIntensity(0)
                end
                if powerd.turnOffFrontlight then
                    powerd:turnOffFrontlight()
                end
                if powerd.frontlightIntensityHW and powerd:frontlightIntensityHW() > 0 then
                    os.execute("lipc-set-prop -i com.lab126.powerd flIntensity 0 >/dev/null 2>&1")
                end
            end
        end
    end)
end

-- 觸碰喚醒背光並重計自動熄滅倒數
function App:wakeFrontlight(ctx)
    local prefs = self:loadPrefs(ctx)
    local sec = prefs.fl_auto_off_sec or 0
    local lvl = prefs.fl_touch_level or 10
    if sec <= 0 then return end

    self:clearFrontlightTimer(ctx)
    local app = self
    pcall(function()
        if Device:hasFrontlight() then
            local powerd = Device:getPowerDevice()
            if powerd then
                if powerd.turnOnFrontlight then
                    powerd:turnOnFrontlight()
                end
                if powerd.setIntensity then
                    powerd:setIntensity(lvl)
                end
            end
        end
    end)
    ctx.fl_off_task = function()
        ctx.fl_off_task = nil
        app:turnOffFrontlightNow(ctx)
    end
    UIManager:scheduleIn(sec, ctx.fl_off_task)
end

function App:restoreFrontlightOnExit(ctx)
    local prefs = self:loadPrefs(ctx)
    local lvl = prefs.fl_touch_level or 10
    pcall(function()
        if Device:hasFrontlight() then
            local powerd = Device:getPowerDevice()
            if powerd and powerd.setIntensity then
                if powerd.turnOnFrontlight then powerd:turnOnFrontlight() end
                powerd:setIntensity(lvl)
            end
        end
    end)
end

function App:ensureFrontlightOffIfIdle(ctx)
    local prefs = self:loadPrefs(ctx)
    if (prefs.fl_auto_off_sec or 0) > 0 and not ctx.fl_off_task then
        self:turnOffFrontlightNow(ctx)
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
    if not app:hasWifi() or ctx.net_failed then return end
    if app:isMarketHours(ctx) and (ctx.current_mode == "year_cal" or ctx.current_mode == "month_cal") then
        ctx.idle_task = function()
            ctx.idle_task = nil
            if app:hasWifi() and not ctx.net_failed and app:isMarketHours(ctx)
                and (ctx.current_mode == "year_cal" or ctx.current_mode == "month_cal") then
                ctx.manual_override = false
                app:showDashboard(ctx, false, "full", true, false)
            end
        end
        UIManager:scheduleIn(IDLE_RETURN_SECONDS, ctx.idle_task)
    end
end

function App:closeSettingsDialog(ctx)
    if ctx.settings_dialog then
        UIManager:close(ctx.settings_dialog)
        ctx.settings_dialog = nil
    end
end

function App:redrawCurrentView(ctx, refresh_type, force_fetch_stock)
    local mode = ctx.current_mode
    if mode == "stock" then
        self:showDashboard(ctx, nil, refresh_type or "full", force_fetch_stock == true, false)
    elseif mode == "month_cal" and ctx.focus_year and ctx.focus_month then
        self:showThreeMonthCalendar(ctx, ctx.focus_year, ctx.focus_month, refresh_type or "full", false)
    else
        self:showYearCalendar(ctx, refresh_type or "full", false)
    end
end

-- 隱藏式實機設定面板（點擊或長按頂部中央「日期時間｜天氣」開啟）
function App:showSettingsDialog(ctx)
    local app = self
    app:wakeFrontlight(ctx)
    app:closeSettingsDialog(ctx)

    local ok, err = pcall(function()
        local prefs = app:loadPrefs(ctx)
        local style_txt = STYLE_LABELS[prefs.style_mode] or STYLE_LABELS.high_contrast
        local bold_txt = prefs.cal_bold and "粗體(清晰)" or "標準"
        local fl_txt = (prefs.fl_auto_off_sec > 0) and (prefs.fl_auto_off_sec .. "秒自動關") or "關閉(手動)"

        local function updateAndReopen(mutator)
            mutator()
            app:savePrefs(ctx)
            app:closeSettingsDialog(ctx)
            app:redrawCurrentView(ctx, "ui", false)
            app:showSettingsDialog(ctx)
        end

        local dialog = ButtonDialog:new{
            title = "看板隱藏設定 (自動保存)",
            title_align = "center",
            tap_close_callback = function()
                ctx.settings_dialog = nil
            end,
            buttons = {
                {
                    {
                        text = "日期對比風格：" .. style_txt,
                        callback = function()
                            updateAndReopen(function()
                                prefs.style_mode = cycleOption(STYLE_OPTIONS, prefs.style_mode)
                            end)
                        end,
                    },
                },
                {
                    {
                        text = "年曆字級：" .. tostring(prefs.cal_font_size),
                        callback = function()
                            updateAndReopen(function()
                                prefs.cal_font_size = cycleOption(FONT_SIZE_OPTIONS, prefs.cal_font_size)
                            end)
                        end,
                    },
                    {
                        text = "字體粗細：" .. bold_txt,
                        callback = function()
                            updateAndReopen(function()
                                prefs.cal_bold = not prefs.cal_bold
                            end)
                        end,
                    },
                },
                {
                    {
                        text = "股市更新：" .. tostring(prefs.stock_refresh_min) .. "分",
                        callback = function()
                            updateAndReopen(function()
                                prefs.stock_refresh_min = cycleOption(STOCK_MIN_OPTIONS, prefs.stock_refresh_min)
                            end)
                        end,
                    },
                    {
                        text = "天氣更新：" .. tostring(prefs.weather_refresh_min) .. "分",
                        callback = function()
                            updateAndReopen(function()
                                prefs.weather_refresh_min = cycleOption(WEATHER_MIN_OPTIONS, prefs.weather_refresh_min)
                            end)
                        end,
                    },
                },
                {
                    {
                        text = "背光熄滅：" .. fl_txt,
                        callback = function()
                            updateAndReopen(function()
                                prefs.fl_auto_off_sec = cycleOption(FL_SEC_OPTIONS, prefs.fl_auto_off_sec)
                                if prefs.fl_auto_off_sec == 0 then
                                    app:clearFrontlightTimer(ctx)
                                end
                            end)
                        end,
                    },
                    {
                        text = "觸碰亮度：" .. tostring(prefs.fl_touch_level),
                        callback = function()
                            updateAndReopen(function()
                                prefs.fl_touch_level = cycleOption(FL_LEVEL_OPTIONS, prefs.fl_touch_level)
                                pcall(function()
                                    if Device:hasFrontlight() then
                                        local powerd = Device:getPowerDevice()
                                        if powerd and powerd.setIntensity then
                                            powerd:setIntensity(prefs.fl_touch_level)
                                        end
                                    end
                                end)
                            end)
                        end,
                    },
                },
                {
                    {
                        text = "刷新天氣與假日",
                        callback = function()
                            app:closeSettingsDialog(ctx)
                            local cur_y = os.date("*t").year
                            app:getWeatherText(ctx, true)
                            app:getYearHolidayTable(ctx, cur_y, true)
                            app:getYearHolidayTable(ctx, cur_y + 1, true)
                            app:redrawCurrentView(ctx, "full", false)
                        end,
                    },
                    {
                        text = "恢復預設值",
                        callback = function()
                            updateAndReopen(function()
                                for k, v in pairs(DEFAULT_PREFS) do
                                    prefs[k] = v
                                end
                            end)
                        end,
                    },
                },
                {
                    {
                        text = "完成並套用",
                        callback = function()
                            app:closeSettingsDialog(ctx)
                            app:redrawCurrentView(ctx, "full", false)
                        end,
                    },
                },
            },
        }

        ctx.settings_dialog = dialog
        UIManager:show(dialog)
    end)

    if not ok then
        ctx.settings_dialog = nil
        UIManager:show(InfoMessage:new{
            text = "開啟設定失敗: " .. tostring(err),
            timeout = 4,
        })
    end
end

-- 回傳 quote, is_live_ok
function App:fetchQuoteWithChart(ctx, symbol, force_fetch)
    ctx.quote_cache = ctx.quote_cache or {}
    if not force_fetch and ctx.quote_cache[symbol] then
        return ctx.quote_cache[symbol], true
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
            if type(price) == "number" and type(prev) == "number" and prev > 0 then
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

                local high_v, low_v = points[1], points[1]
                for _, v in ipairs(points) do
                    if v > high_v then high_v = v end
                    if v < low_v then low_v = v end
                end

                local q = {
                    arrow = arrow,
                    is_up = diff >= 0,
                    price = string.format("%.2f", price),
                    change = string.format("%+.2f (%+.2f%%)", diff, pct),
                    prev = prev,
                    high = high_v,
                    low = low_v,
                    points = points,
                }
                ctx.quote_cache[symbol] = q
                ctx.quote_updated_str = self:formatTime12(os.date("*t"))
                return q, true
            end
        end
    end

    return nil, false
end

-- 高對比雙向基準線走勢圖：平盤基準虛線 + 上方(漲區)平滑淺灰填色 + 下方(跌區)直紋影線
function App:buildChartWidget(points, prev_close, chart_w, chart_h)
    local min_v, max_v = prev_close, prev_close
    for _, v in ipairs(points) do
        if v < min_v then min_v = v end
        if v > max_v then max_v = v end
    end
    local span = max_v - min_v
    if span < 0.0001 then span = math.max(1, math.abs(prev_close) * 0.01) end
    min_v = min_v - span * 0.12
    max_v = max_v + span * 0.12
    span = max_v - min_v

    local ChartWidget = Widget:extend{
        width = chart_w,
        height = chart_h,
    }
    function ChartWidget:getSize()
        return Geom:new{ w = self.width, h = self.height }
    end
    function ChartWidget:paintTo(bb, x, y)
        local pad_x = Screen:scaleBySize(8)
        local pad_y = Screen:scaleBySize(10)
        local w = math.max(10, self.width - pad_x * 2)
        local h = math.max(10, self.height - pad_y * 2)
        local ox, oy = x + pad_x, y + pad_y

        local function clampY(py)
            if py < oy then return oy end
            if py > oy + h then return oy + h end
            return py
        end

        local function valToY(val)
            return clampY(math.floor(oy + h - ((val - min_v) / span) * h))
        end

        local prev_y = valToY(prev_close)
        local n = #points

        if n >= 2 then
            local step_x = w / math.max(1, n - 1)
            for i = 1, n - 1 do
                local x1 = math.floor(ox + (i - 1) * step_x)
                local y1 = valToY(points[i])
                local x2 = math.floor(ox + i * step_x)
                local y2 = valToY(points[i + 1])
                local dx_seg = math.max(1, x2 - x1)

                for px = x1, x2 do
                    local t = (x2 == x1) and 0 or ((px - x1) / dx_seg)
                    local py = clampY(math.floor(y1 + (y2 - y1) * t))
                    if py < prev_y then
                        local fill_h = prev_y - py
                        if fill_h > 0 then
                            bb:paintRect(px, py, 1, fill_h, COLOR_FILL_UP)
                        end
                    elseif py > prev_y then
                        if ((px - ox) % 6) < 2 then
                            local fill_h = py - prev_y
                            if fill_h > 0 then
                                bb:paintRect(px, prev_y + 1, 1, fill_h, COLOR_FILL_DN)
                            end
                        end
                    end
                end
            end
        end

        local dash = Screen:scaleBySize(8)
        local gap = Screen:scaleBySize(5)
        local line_h = Screen:scaleBySize(2)
        local dx = ox
        while dx < ox + w do
            local seg = math.min(dash, ox + w - dx)
            bb:paintRect(dx, prev_y, seg, line_h, COLOR_BASELINE)
            dx = dx + dash + gap
        end
        local tick_w = Screen:scaleBySize(6)
        local tick_h = Screen:scaleBySize(4)
        bb:paintRect(ox - tick_w, prev_y - 1, tick_w, tick_h, Blitbuffer.COLOR_BLACK)
        bb:paintRect(ox + w, prev_y - 1, tick_w, tick_h, Blitbuffer.COLOR_BLACK)

        if n >= 2 then
            local step_x = w / math.max(1, n - 1)
            local thick = Screen:scaleBySize(4)
            local last_x, last_y = ox, prev_y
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
                last_x, last_y = x2, y2
            end
            local dot = Screen:scaleBySize(8)
            local half = math.floor(dot / 2)
            bb:paintRect(last_x - half, last_y - half, dot, dot, Blitbuffer.COLOR_BLACK)
        end
    end
    return ChartWidget:new{}
end

function App:buildStockCard(item, quote, card_w, card_h)
    local title_face  = Font:getFace("cfont", 23)
    local meta_face   = Font:getFace("cfont", 15)
    local price_face  = Font:getFace("cfont", 42)
    local change_face = Font:getFace("cfont", 22)

    local inner_w = card_w - Screen:scaleBySize(28)

    local name_widget = TextWidget:new{
        text = string.format("%s  %s", item.name, item.code:gsub("%.TW", "")),
        face = title_face,
        bold = true,
    }
    local meta_widget = TextWidget:new{
        text = string.format("昨收 %.1f  高 %.1f  低 %.1f", quote.prev, quote.high or quote.prev, quote.low or quote.prev),
        face = meta_face,
        bold = true,
    }
    local h_gap = math.max(8, inner_w - name_widget:getSize().w - meta_widget:getSize().w)
    local header_row = HorizontalGroup:new{
        align = "bottom",
        name_widget,
        HorizontalSpan:new{ width = h_gap },
        meta_widget,
    }

    local price_widget = TextWidget:new{
        text = quote.price,
        face = price_face,
        bold = true,
    }
    local change_badge = FrameContainer:new{
        padding = Screen:scaleBySize(6),
        bordersize = Screen:scaleBySize(2),
        color = Blitbuffer.COLOR_BLACK,
        background = quote.is_up and Blitbuffer.COLOR_BLACK or Blitbuffer.COLOR_WHITE,
        TextWidget:new{
            text = string.format("%s %s", quote.arrow, quote.change),
            face = change_face,
            bold = true,
            fgcolor = quote.is_up and Blitbuffer.COLOR_WHITE or Blitbuffer.COLOR_BLACK,
        },
    }

    local gap = math.max(10, inner_w - price_widget:getSize().w - change_badge:getSize().w)
    local top_row = HorizontalGroup:new{
        align = "center",
        price_widget,
        HorizontalSpan:new{ width = gap },
        change_badge,
    }

    local chart_h = math.max(Screen:scaleBySize(110), card_h - Screen:scaleBySize(130))
    local chart_widget = self:buildChartWidget(quote.points, quote.prev, inner_w, chart_h)

    local content = VerticalGroup:new{
        align = "left",
        header_row,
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
    self:closeSettingsDialog(ctx)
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
        self:restoreFrontlightOnExit(ctx)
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
    local prefs = app:loadPrefs(ctx)
    local do_fetch = (force_fetch ~= false)

    if not app:hasWifi() then
        ctx.net_failed = true
        ctx.net_retry_after = os.time() + 180
        if ctx.current_mode ~= "year_cal" and ctx.current_mode ~= "month_cal" then
            app:showYearCalendar(ctx, "full", false)
        end
        if is_manual then
            UIManager:show(InfoMessage:new{ text = "目前無網路，維持年曆顯示。", timeout = 2 })
        end
        return false
    end

    local quotes = {}
    local any_live_ok = false
    for i, item in ipairs(TARGET_STOCKS) do
        local q, ok = app:fetchQuoteWithChart(ctx, item.code, do_fetch)
        if not q and ctx.quote_cache and ctx.quote_cache[item.code] and not do_fetch then
            q = ctx.quote_cache[item.code]
            ok = true
        end
        if ok and q then
            any_live_ok = true
            quotes[i] = q
        end
    end

    if not any_live_ok then
        ctx.net_failed = true
        ctx.net_retry_after = os.time() + 180
        if ctx.current_mode ~= "year_cal" and ctx.current_mode ~= "month_cal" then
            app:showYearCalendar(ctx, "full", false)
        end
        if is_manual then
            UIManager:show(InfoMessage:new{ text = "無法連線報價伺服器，維持年曆顯示。", timeout = 2 })
        end
        return false
    end

    ctx.net_failed = false

    app:closeView(ctx, false, is_clock_tick)
    app:setKeepAwake(ctx, true)
    ctx.current_mode = "stock"
    ctx.rendered_min_key = os.date("%Y-%m-%d %H:%M")
    if is_manual ~= nil then
        ctx.manual_override = is_manual and true or false
    end

    local screen_w = Screen:getWidth()
    local screen_h = Screen:getHeight()
    local pad_x = Screen:scaleBySize(10)
    local pad_y = Screen:scaleBySize(8)
    local header_h = Screen:scaleBySize(50)
    local btn_w = Screen:scaleBySize(86)
    local grid_w = screen_w - pad_x * 2
    local card_w = grid_w
    local card_h = math.floor((screen_h - pad_y * 2 - header_h - Screen:scaleBySize(56)) / 2)

    local main_group = VerticalGroup:new{ align = "center" }
    table.insert(main_group, app:buildTopBar(ctx, grid_w, header_h, btn_w, "年曆", "退出"))
    table.insert(main_group, VerticalSpan:new{ width = Screen:scaleBySize(8) })

    for i, item in ipairs(TARGET_STOCKS) do
        local quote = quotes[i] or {
            arrow = "-", is_up = true, price = "--", change = "--",
            prev = 100, high = 100, low = 100, points = { 100, 100 },
        }
        table.insert(main_group, app:buildStockCard(item, quote, card_w, card_h))
        table.insert(main_group, VerticalSpan:new{ width = Screen:scaleBySize(8) })
    end

    local updated_t = ctx.quote_updated_str or app:formatTime12(os.date("*t"))
    local footer = TextWidget:new{
        text = string.format("更新 %s | 虛線=昨收平盤 (上淺灰漲 / 下影線跌) | 輕點畫面切年曆", updated_t),
        face = Font:getFace("cfont", 15),
        bold = true,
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
            HoldTopSettings = {
                GestureRange:new{
                    ges = "hold",
                    range = Geom:new{ x = 0, y = 0, w = screen_w, h = pad_y + header_h + Screen:scaleBySize(30) },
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
    view.onHoldTopSettings = function()
        app:showSettingsDialog(ctx)
        return true
    end
    view.onTapToCalendar = function(_, arg, ges)
        app:wakeFrontlight(ctx)
        local ev = ges or arg
        local pos = ev and (ev.pos or ev.start_pos)
        if pos and pos.x and pos.y then
            if pos.y <= (pad_y + header_h + Screen:scaleBySize(22)) then
                local left_lim = pad_x + btn_w + Screen:scaleBySize(8)
                local right_lim = screen_w - pad_x - btn_w - Screen:scaleBySize(8)
                if pos.x >= right_lim then
                    app:closeView(ctx, true, false)
                    return true
                elseif pos.x > left_lim and pos.x < right_lim then
                    app:showSettingsDialog(ctx)
                    return true
                end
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
        local refresh_sec = math.max(60, (prefs.stock_refresh_min or 5) * 60)
        ctx.refresh_task = function()
            if ctx.current_mode == "stock" and ctx.screen_widget then
                app:showDashboard(ctx, ctx.manual_override, "full", true, false)
            end
        end
        UIManager:scheduleIn(refresh_sec, ctx.refresh_task)
    end
    return true
end

-- 共用日期格建構器（整合台灣國定假日、補班日與高對比風格）
function App:buildDayCell(prefs, w, h, text_str, font_size, valid, is_today, is_rest_day, is_national_holiday)
    local style = prefs.style_mode or "high_contrast"
    local bg = Blitbuffer.COLOR_WHITE
    local fg = Blitbuffer.COLOR_BLACK
    local border = 0
    local b_color = Blitbuffer.COLOR_BLACK

    if is_today then
        bg = Blitbuffer.COLOR_BLACK
        fg = Blitbuffer.COLOR_WHITE
    elseif valid and is_rest_day then
        if style == "high_contrast" then
            bg = COLOR_BG_WKND
            fg = Blitbuffer.COLOR_BLACK
            if is_national_holiday then
                border = 1
                b_color = Blitbuffer.COLOR_BLACK
            end
        elseif style == "pure_black" then
            bg = Blitbuffer.COLOR_WHITE
            fg = Blitbuffer.COLOR_BLACK
            border = is_national_holiday and 2 or 1
            b_color = is_national_holiday and Blitbuffer.COLOR_BLACK or COLOR_BASELINE
        else
            bg = Blitbuffer.COLOR_WHITE
            fg = Blitbuffer.COLOR_GRAY
            if is_national_holiday then
                border = 1
                b_color = Blitbuffer.COLOR_GRAY
            end
        end
    end

    local inner_w = math.max(4, w - border * 2)
    local inner_h = math.max(4, h - border * 2)

    return FrameContainer:new{
        width = w,
        height = h,
        padding = 0,
        bordersize = border,
        color = b_color,
        background = bg,
        CenterContainer:new{
            dimen = { w = inner_w, h = inner_h },
            TextWidget:new{
                text = valid and text_str or "",
                face = Font:getFace("cfont", font_size),
                bold = prefs.cal_bold,
                fgcolor = fg,
            },
        },
    }
end

function App:showYearCalendar(ctx, refresh_type, is_clock_tick)
    local app = self
    local prefs = app:loadPrefs(ctx)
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
    local header_h = Screen:scaleBySize(50)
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
    local date_font = prefs.cal_font_size or 19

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
                    bold = true,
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
                local is_rest, h_name = false, nil
                if valid then
                    is_rest, h_name = app:getDayHolidayInfo(ctx, year, m, d_num, is_wknd)
                end

                local cell = app:buildDayCell(
                    prefs, day_cell_w, day_cell_h, tostring(d_num), date_font, valid, is_today, is_rest, (h_name ~= nil)
                )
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
            HoldTopSettings = {
                GestureRange:new{
                    ges = "hold",
                    range = Geom:new{ x = 0, y = 0, w = screen_w, h = pad_y + header_h + Screen:scaleBySize(30) },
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

    view.onHoldTopSettings = function()
        app:showSettingsDialog(ctx)
        return true
    end
    view.onTapYear = function(_, arg, ges)
        app:wakeFrontlight(ctx)
        local ev = ges or arg
        local pos = ev and (ev.pos or ev.start_pos)
        if pos and pos.x and pos.y then
            if pos.y <= (pad_y + header_h + Screen:scaleBySize(22)) then
                local left_lim = pad_x + btn_w + Screen:scaleBySize(8)
                local right_lim = screen_w - pad_x - btn_w - Screen:scaleBySize(8)
                if pos.x <= left_lim then
                    app:showDashboard(ctx, true, "full", true, false)
                    return true
                elseif pos.x >= right_lim then
                    app:closeView(ctx, true, false)
                    return true
                else
                    app:showSettingsDialog(ctx)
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

-- 上中下三個月垂直堆疊視圖（標題列自動顯示當月台灣國定假日摘要，支援跨年）
function App:showThreeMonthCalendar(ctx, focus_year, focus_month, refresh_type, is_clock_tick)
    local app = self
    local prefs = app:loadPrefs(ctx)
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
    local header_h = Screen:scaleBySize(50)
    local btn_w = Screen:scaleBySize(86)
    local grid_w = screen_w - pad_x * 2

    local block_gap = Screen:scaleBySize(8)
    local avail_h = screen_h - pad_y * 2 - header_h - Screen:scaleBySize(10)
    local block_h = math.floor((avail_h - block_gap * 2) / 3)

    local main_group = VerticalGroup:new{ align = "left" }
    table.insert(main_group, app:buildTopBar(ctx, grid_w, header_h, btn_w, "看盤", "回年曆"))
    table.insert(main_group, VerticalSpan:new{ width = Screen:scaleBySize(6) })

    local base_sz = prefs.cal_font_size or 19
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
        local h_summary = app:buildMonthHolidaySummary(ctx, y, m, dim)

        local m_title = FrameContainer:new{
            width = cell_w * 7,
            height = m_title_h,
            padding = 0,
            bordersize = 0,
            background = is_focus and Blitbuffer.COLOR_BLACK or Blitbuffer.COLOR_WHITE,
            CenterContainer:new{
                dimen = { w = cell_w * 7, h = m_title_h },
                TextWidget:new{
                    text = string.format("%d 年 %02d 月%s", y, m, h_summary),
                    face = Font:getFace("cfont", 19),
                    bold = true,
                    max_width = cell_w * 7 - Screen:scaleBySize(10),
                    fgcolor = is_focus and Blitbuffer.COLOR_WHITE or Blitbuffer.COLOR_BLACK,
                },
            },
        }
        table.insert(m_box, m_title)

        local wk_row = HorizontalGroup:new{ align = "center" }
        for i, wn in ipairs(WDAY_ZH) do
            local is_wknd = (i == 1 or i == 7)
            local wk_fg = (prefs.style_mode == "classic" and is_wknd) and Blitbuffer.COLOR_GRAY or Blitbuffer.COLOR_BLACK
            local wk_bg = (prefs.style_mode == "high_contrast" and is_wknd) and COLOR_BG_WKND or Blitbuffer.COLOR_WHITE
            table.insert(wk_row, FrameContainer:new{
                width = cell_w,
                height = wk_h,
                padding = 0,
                bordersize = 0,
                background = wk_bg,
                CenterContainer:new{
                    dimen = { w = cell_w, h = wk_h },
                    TextWidget:new{
                        text = wn,
                        face = Font:getFace("cfont", 16),
                        bold = true,
                        fgcolor = wk_fg,
                    },
                },
            })
        end
        table.insert(m_box, wk_row)

        local d_font = is_focus and (base_sz + 4) or (base_sz + 1)
        local d_row = HorizontalGroup:new{ align = "center" }
        for slot = 1, 42 do
            local d_num = slot - (first_wday - 1)
            local valid = (d_num >= 1 and d_num <= dim)
            local is_today = (is_cur_ym and valid and d_num == now.day)
            local is_wknd = ((slot % 7 == 1) or (slot % 7 == 0))
            local is_rest, h_name = false, nil
            if valid then
                is_rest, h_name = app:getDayHolidayInfo(ctx, y, m, d_num, is_wknd)
            end

            local cell = app:buildDayCell(
                prefs, cell_w, cell_h, tostring(d_num), d_font, valid, is_today, is_rest, (h_name ~= nil)
            )
            table.insert(d_row, cell)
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
            HoldTopSettings = {
                GestureRange:new{
                    ges = "hold",
                    range = Geom:new{ x = 0, y = 0, w = screen_w, h = pad_y + header_h + Screen:scaleBySize(30) },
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

    view.onHoldTopSettings = function()
        app:showSettingsDialog(ctx)
        return true
    end
    view.onTapThreeMonth = function(_, arg, ges)
        app:wakeFrontlight(ctx)
        local ev = ges or arg
        local pos = ev and (ev.pos or ev.start_pos)
        if pos and pos.x and pos.y then
            if pos.y <= (pad_y + header_h + Screen:scaleBySize(22)) then
                local left_lim = pad_x + btn_w + Screen:scaleBySize(8)
                local right_lim = screen_w - pad_x - btn_w - Screen:scaleBySize(8)
                if pos.x <= left_lim then
                    app:showDashboard(ctx, true, "full", true, false)
                    return true
                elseif pos.x > left_lim and pos.x < right_lim then
                    app:showSettingsDialog(ctx)
                    return true
                end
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
    if ctx.settings_dialog then return end

    local in_market = self:isMarketHours(ctx)
    local online = self:hasWifi()
    local today_str = os.date("%Y-%m-%d")
    local cur_min_key = os.date("%Y-%m-%d %H:%M")

    if not online then
        ctx.net_failed = true
        if ctx.current_mode ~= "year_cal" and ctx.current_mode ~= "month_cal" then
            self:showYearCalendar(ctx, "full", false)
            return
        end
    end

    if ctx.last_in_market == true and in_market == false then
        ctx.last_in_market = false
        ctx.manual_override = false
        self:showYearCalendar(ctx, "full", false)
        return
    end
    ctx.last_in_market = in_market

    if in_market and online then
        if not ctx.manual_override and ctx.current_mode ~= "stock" then
            if not ctx.net_failed or os.time() >= (ctx.net_retry_after or 0) then
                local ok = self:showDashboard(ctx, false, "full", true, false)
                if ok then return end
            end
        end
    else
        if not ctx.manual_override and ctx.current_mode ~= "year_cal" and ctx.current_mode ~= "month_cal" then
            self:showYearCalendar(ctx, "full", false)
            return
        end
    end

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
