-- twstock.koplugin | v1.10-slim (Kindle Voyage / KOReader)
local FrameContainer  = require("ui/widget/container/framecontainer")
local CenterContainer = require("ui/widget/container/centercontainer")
local InputContainer  = require("ui/widget/container/inputcontainer")
local VerticalGroup   = require("ui/widget/verticalgroup")
local HorizontalGroup = require("ui/widget/horizontalgroup")
local HorizontalSpan  = require("ui/widget/horizontalspan")
local VerticalSpan    = require("ui/widget/verticalspan")
local TextWidget      = require("ui/widget/textwidget")
local Widget          = require("ui/widget/widget")
local ButtonDialog    = require("ui/widget/buttondialog")
local InputDialog     = require("ui/widget/inputdialog")
local InfoMessage     = require("ui/widget/infomessage")
local GestureRange    = require("ui/gesturerange")
local Geom            = require("ui/geometry")
local Font            = require("ui/font")
local Blitbuffer      = require("ffi/blitbuffer")
local Device          = require("device")
local Screen          = Device.screen
local UIManager       = require("ui/uimanager")
local https           = require("ssl.https")
local ltn12           = require("ltn12")
local json            = require("json")

local ok_net, NetworkMgr = pcall(require, "ui/network/manager")
if not ok_net then NetworkMgr = nil end
local ok_sock, socket = pcall(require, "socket")

pcall(function() https.TIMEOUT = 4 end)

local App = {}
local APP_VERSION = "v1.10-slim"

-- 供 index.html 同步解析的核心排程與股票常數（維持變數格式）
local OPEN_HOUR, OPEN_MIN   = 9, 0
local CLOSE_HOUR, CLOSE_MIN = 13, 30
local WEEKDAYS_ONLY         = true
local IDLE_RETURN_SECONDS   = 120

local FIXED_TWII = { code = "^TWII", name = "加權指數" }
local TARGET_STOCKS = {
    { code = "^TWII",   name = "加權指數" },
    { code = "0050.TW", name = "元大台灣50" },
}

local WEATHER_LAT        = 22.6468
local WEATHER_LON        = 120.3323
local KEEP_AWAKE_FOREVER = true
local PLUGIN_DIR         = "/mnt/us/koreader/plugins/twstock.koplugin/"
local PREFS_PATH         = PLUGIN_DIR .. "user_prefs.json"
local TOUCH_LOG          = PLUGIN_DIR .. "touch.log"

local DEFAULT_PREFS = {
    style_mode          = "high_contrast", -- "high_contrast" | "pure_black" | "classic"
    cal_font_size       = 19,              -- 17 ~ 22
    three_focus_size    = 23,              -- 三月視圖焦點月字級
    three_other_size    = 20,              -- 三月視圖其他兩月字級
    cal_bold            = true,            -- true | false
    wknd_fg_hex         = 0x00,            -- 週末字色 (0x00 純黑 ~ 0x55 灰)
    wknd_bg_hex         = 0xDD,            -- 週末底色 (0xFF 無 ~ 0x99 深；16 階灰用 0x11 倍數)
    stock_layout        = "dual",          -- "dual" | "quad"
    custom_slots        = { "0050.TW", "2330.TW", "AAPL" },
    stock_refresh_min   = 5,               -- 1, 3, 5, 10, 15 分
    weather_refresh_min = 30,              -- 15, 30, 60, 120 分
    fl_auto_off_sec     = 30,              -- 0(手動), 15, 30, 60 秒
    fl_touch_level      = 10,              -- 4, 8, 10, 14, 18
    font_face           = "cfont",
    text_scale          = 100,             -- 90 ~ 120 (%)
    show_wd_header      = true,            -- 三月視圖星期列
    year_wd_header      = false,           -- 年曆視圖星期列
    wd_style            = "zh",            -- "zh" | "en"
    touch_log           = false,           -- 預設關閉減少 Flash 寫入（僅錯誤必寫，需除錯再於系統頁開啟）
    page_keys           = true,            -- Voyage 實體翻頁鍵切年/切月
    nav_return_sec      = 60,              -- 切到別的年/月後閒置自動回今天
}

-- 精簡版內建離線台灣國定假日（2026 & 2027；連網會自動同步 ruyut/TaiwanCalendar 並快取）
local BUILTIN_TW_HOLIDAYS = {
    [2026] = {
        holidays = {
            ["2026-01-01"] = "元旦",   ["2026-02-15"] = "小年夜", ["2026-02-16"] = "除夕",
            ["2026-02-17"] = "春節",   ["2026-02-18"] = "春節",   ["2026-02-19"] = "春節",
            ["2026-02-20"] = "補假",   ["2026-02-27"] = "228補假",["2026-02-28"] = "228",
            ["2026-04-03"] = "補假",   ["2026-04-04"] = "兒童節", ["2026-04-05"] = "清明節",
            ["2026-04-06"] = "補假",   ["2026-05-01"] = "勞動節", ["2026-06-19"] = "端午節",
            ["2026-09-25"] = "中秋節", ["2026-09-28"] = "教師節", ["2026-10-09"] = "國慶補假",
            ["2026-10-10"] = "國慶日", ["2026-10-25"] = "光復節", ["2026-10-26"] = "光復補假",
            ["2026-12-25"] = "行憲紀念",
        },
        workdays = {},
    },
    [2027] = {
        holidays = {
            ["2027-01-01"] = "元旦",   ["2027-02-04"] = "小年夜", ["2027-02-05"] = "除夕",
            ["2027-02-06"] = "春節",   ["2027-02-07"] = "春節",   ["2027-02-08"] = "春節",
            ["2027-02-09"] = "補假",   ["2027-02-10"] = "補假",   ["2027-02-28"] = "228",
            ["2027-03-01"] = "228補假",["2027-04-02"] = "補假",   ["2027-04-04"] = "兒童節",
            ["2027-04-05"] = "清明節", ["2027-04-30"] = "勞動補假",["2027-05-01"] = "勞動節",
            ["2027-06-09"] = "端午節", ["2027-09-15"] = "中秋節", ["2027-09-28"] = "教師節",
            ["2027-10-10"] = "國慶日", ["2027-10-11"] = "國慶補假",["2027-10-25"] = "光復節",
            ["2027-12-24"] = "行憲補假",["2027-12-25"] = "行憲紀念",
        },
        workdays = {},
    },
}

local COLOR_FILL_UP  = Blitbuffer.COLOR_GRAY_D or Blitbuffer.COLOR_LIGHT_GRAY or Blitbuffer.COLOR_GRAY
local COLOR_FILL_DN  = Blitbuffer.COLOR_GRAY_9 or Blitbuffer.COLOR_GRAY
local COLOR_BASELINE = Blitbuffer.COLOR_GRAY_5 or Blitbuffer.COLOR_DARK_GRAY or Blitbuffer.COLOR_BLACK

local WDAY_ZH = { "日", "一", "二", "三", "四", "五", "六" }
local WDAY_EN = { "S", "M", "T", "W", "T", "F", "S" }

local OPTS = {
    style_mode          = { "high_contrast", "pure_black", "classic" },
    cal_font_size       = { 17, 18, 19, 20, 21, 22 },
    three_focus_size    = { 20, 22, 23, 24, 26 },
    three_other_size    = { 18, 19, 20, 22, 24 },
    wknd_fg_hex         = { 0x00, 0x33, 0x55 },
    wknd_bg_hex         = { 0xFF, 0xDD, 0xCC, 0xBB, 0xAA, 0x99 },
    stock_refresh_min   = { 1, 3, 5, 10, 15 },
    weather_refresh_min = { 15, 30, 60, 120 },
    fl_auto_off_sec     = { 0, 15, 30, 60 },
    fl_touch_level      = { 4, 8, 10, 14, 18 },
    text_scale          = { 90, 100, 110, 120 },
    nav_return_sec      = { 30, 60, 120, 300 },
    wd_style            = { "zh", "en" },
    stock_layout        = { "dual", "quad" },
}

local LABELS = {
    style   = { high_contrast = "粗黑+底色", pure_black = "純黑框", classic = "灰字" },
    wd      = { zh = "日一二", en = "SMTWTFS" },
    font    = { cfont = "預設", ffont = "襯線", tfont = "粗標題", infofont = "資訊" },
    wknd_bg = { [0xFF] = "無", [0xDD] = "淺", [0xCC] = "中淺", [0xBB] = "中", [0xAA] = "中深", [0x99] = "深" },
    wknd_fg = { [0x00] = "純黑", [0x33] = "深灰", [0x55] = "灰" },
}

local HOLIDAY_KEYWORDS = {
    { "開國", "元旦" }, { "元旦", "元旦" }, { "小年夜", "小年夜" }, { "除夕", "除夕" },
    { "春節", "春節" }, { "和平", "228" },  { "228", "228" },      { "兒童", "兒童" },
    { "清明", "清明" }, { "掃墓", "清明" }, { "勞動", "勞動" },    { "端午", "端午" },
    { "中秋", "中秋" }, { "教師", "教師" }, { "孔子", "教師" },    { "國慶", "國慶" },
    { "光復", "光復" }, { "行憲", "行憲" }, { "補假", "補假" },    { "調整放假", "補假" },
}

local WEATHER_TEXT = {
    [0] = "晴", [1] = "多雲", [2] = "多雲", [3] = "陰", [45] = "霧", [48] = "霧",
    [51] = "毛雨", [53] = "毛雨", [55] = "毛雨", [56] = "毛雨", [57] = "毛雨",
    [61] = "雨", [63] = "雨", [65] = "雨", [66] = "雨", [67] = "雨",
    [71] = "雪", [73] = "雪", [75] = "雪", [77] = "雪", [85] = "雪", [86] = "雪",
    [80] = "陣雨", [81] = "陣雨", [82] = "陣雨",
    [95] = "雷雨", [96] = "雷雨", [99] = "雷雨",
}

local PAGE_KEYS = {
    PageNext = { { "RPgFwd" }, { "LPgFwd" } },
    PagePrev = { { "RPgBack" }, { "LPgBack" } },
}

-- 工具函式（含灰階快取與字體快取，避免在 504 格年曆內重複 pcall）
local FACE_NAME, SIZE_SCALE = "cfont", 1.0
local GRAY8_CACHE = {}
local FONT_OPTIONS_CACHE

local function nowTs()
    return (ok_sock and socket and socket.gettime) and socket.gettime() or os.time()
end

local function getFace(size)
    local sz = math.max(8, math.floor((size or 19) * SIZE_SCALE + 0.5))
    if FACE_NAME ~= "cfont" then
        local ok, face = pcall(Font.getFace, Font, FACE_NAME, sz)
        if ok and face then return face end
    end
    return Font:getFace("cfont", sz)
end

local function getFontOptions()
    if FONT_OPTIONS_CACHE then return FONT_OPTIONS_CACHE end
    local list = { "cfont", "ffont", "tfont", "infofont" }
    pcall(function()
        local p = io.popen("ls /mnt/us/koreader/fonts 2>/dev/null")
        if p then
            for line in p:lines() do
                local low = line:lower()
                if low:match("%.ttf$") or low:match("%.otf$") or low:match("%.ttc$") then
                    table.insert(list, line)
                    if #list >= 12 then break end
                end
            end
            p:close()
        end
    end)
    FONT_OPTIONS_CACHE = list
    return list
end

local function gray8(val)
    local v = math.max(0, math.min(255, math.floor(val or 0)))
    local cached = GRAY8_CACHE[v]
    if cached ~= nil then return cached end
    local c
    if Blitbuffer.Color8 then
        local ok, res = pcall(Blitbuffer.Color8, v)
        if ok and res then c = res end
    end
    if not c and Blitbuffer.gray8 then
        local ok, res = pcall(Blitbuffer.gray8, v)
        if ok and res then c = res end
    end
    if not c then
        if Blitbuffer.COLOR_GRAY_E and v >= 0xE5 then c = Blitbuffer.COLOR_GRAY_E
        elseif Blitbuffer.COLOR_GRAY_D and v >= 0xD0 then c = Blitbuffer.COLOR_GRAY_D
        elseif Blitbuffer.COLOR_GRAY_9 and v >= 0x90 then c = Blitbuffer.COLOR_GRAY_9
        elseif Blitbuffer.COLOR_GRAY_5 and v >= 0x50 then c = Blitbuffer.COLOR_GRAY_5
        elseif v <= 0x20 then c = Blitbuffer.COLOR_BLACK
        else c = Blitbuffer.COLOR_WHITE end
    end
    GRAY8_CACHE[v] = c
    return c
end

local function formatHexByte(val)
    return string.format("0x%02X", math.max(0, math.min(255, math.floor(val or 0))))
end

local function cycleOption(list, current)
    for i, v in ipairs(list) do
        if v == current then return list[(i % #list) + 1] end
    end
    return list[1]
end

local function normalizeSymbol(raw)
    if type(raw) ~= "string" then return nil end
    local s = raw:gsub("^%s+", ""):gsub("%s+$", ""):upper()
    if s == "" then return nil end
    if s == "^TWII" or s == "TWII" or s == "TAIEX" or s == "大盤" then
        return "^TWII", "加權指數"
    end
    if s:match("^%d%d%d%d[A-Z]?$") then return s .. ".TW", s end
    return s, s:gsub("%.TW$", "")
end

local function shortenHolidayName(desc)
    if not desc or desc == "" then return "假" end
    for _, pair in ipairs(HOLIDAY_KEYWORDS) do
        if desc:find(pair[1]) then return pair[2] end
    end
    local chars = {}
    for ch in desc:gmatch("[%z\1-\127\194-\244][\128-\191]*") do
        chars[#chars + 1] = ch
        if #chars >= 3 then break end
    end
    return table.concat(chars)
end

local function extractTouchPos(arg, ges)
    for _, ev in ipairs({ ges, arg }) do
        if type(ev) == "table" then
            if type(ev.pos) == "table" and ev.pos.x and ev.pos.y then return ev.pos.x, ev.pos.y end
            if type(ev.start_pos) == "table" and ev.start_pos.x and ev.start_pos.y then return ev.start_pos.x, ev.start_pos.y end
            if ev.x and ev.y then return ev.x, ev.y end
        end
    end
    return nil, nil
end

local function touchLog(ctx, ...)
    local first = ...
    if first ~= "ERROR" and not (ctx and ctx.prefs and ctx.prefs.touch_log == true) then return end
    local parts = {}
    for _, v in ipairs({ ... }) do parts[#parts + 1] = tostring(v) end
    pcall(function()
        local f = io.open(TOUCH_LOG, "a")
        if not f then return end
        if (f:seek("end") or 0) > 40000 then
            f:close()
            f = io.open(TOUCH_LOG, "w")
            if not f then return end
        end
        f:write(string.format("%s.%03d %s\n", os.date("%H:%M:%S"), math.floor((nowTs() % 1) * 1000), table.concat(parts, " ")))
        f:close()
    end)
end

-- 設定存取與網路基礎
function App:applyTextPrefs(prefs)
    FACE_NAME  = prefs.font_face or "cfont"
    SIZE_SCALE = (tonumber(prefs.text_scale) or 100) / 100
end

function App:loadPrefs(ctx)
    if ctx.prefs then return ctx.prefs end
    local prefs = {}
    for k, v in pairs(DEFAULT_PREFS) do
        prefs[k] = (type(v) == "table") and { v[1], v[2], v[3] } or v
    end
    local f = io.open(PREFS_PATH, "r")
    if f then
        local content = f:read("*a")
        f:close()
        local ok, dec = pcall(json.decode, content or "")
        if ok and type(dec) == "table" then
            for k, dv in pairs(DEFAULT_PREFS) do
                if type(dv) == "table" and type(dec[k]) == "table" then
                    prefs[k] = { dec[k][1] or dv[1], dec[k][2] or dv[2], dec[k][3] or dv[3] }
                elseif type(dec[k]) == type(dv) then
                    prefs[k] = dec[k]
                end
            end
        end
    end
    if prefs.wknd_bg_hex == 0xEE then prefs.wknd_bg_hex = DEFAULT_PREFS.wknd_bg_hex end
    self:applyTextPrefs(prefs)
    ctx.prefs = prefs
    return prefs
end

function App:savePrefs(ctx)
    if not ctx.prefs then return end
    local ok, encoded = pcall(json.encode, ctx.prefs)
    if ok and encoded then
        local f = io.open(PREFS_PATH, "w")
        if f then f:write(encoded); f:close() end
    end
end

function App:getActiveStocks(ctx)
    local prefs = self:loadPrefs(ctx)
    local slots = prefs.custom_slots or DEFAULT_PREFS.custom_slots
    local list = { { code = FIXED_TWII.code, name = FIXED_TWII.name, locked = true } }
    local count = (prefs.stock_layout == "quad") and 3 or 1
    for i = 1, count do
        local sym, disp = normalizeSymbol(slots[i] or DEFAULT_PREFS.custom_slots[i])
        if sym then list[#list + 1] = { code = sym, name = disp, locked = false } end
    end
    return list
end

function App:hasWifi()
    if not NetworkMgr then return true end
    local ok, connected = pcall(function()
        if NetworkMgr.isConnected then return NetworkMgr:isConnected() end
        if NetworkMgr.isWifiOn then return NetworkMgr:isWifiOn() end
        return true
    end)
    return (not ok) or (connected == true)
end

function App:httpGet(url, no_cache_buster)
    if not self:hasWifi() then return nil end
    local resp = {}
    local target = no_cache_buster and url or (url .. (url:find("?") and "&" or "?") .. "t=" .. os.time())
    local _, code = https.request{
        url = target,
        headers = { ["User-Agent"] = "Mozilla/5.0" },
        sink = ltn12.sink.table(resp),
    }
    return (code == 200) and table.concat(resp) or nil
end

-- 行事曆假日與天氣資料
function App:getYearHolidayTable(ctx, year, force_fetch)
    ctx.holidays_by_year = ctx.holidays_by_year or {}
    if not force_fetch and ctx.holidays_by_year[year] then return ctx.holidays_by_year[year] end

    local cache_path = PLUGIN_DIR .. string.format("holidays_%d.json", year)
    if not force_fetch then
        local f = io.open(cache_path, "r")
        if f then
            local ok, dec = pcall(json.decode, f:read("*a") or "")
            f:close()
            if ok and type(dec) == "table" and type(dec.holidays) == "table" then
                dec.workdays = dec.workdays or {}
                ctx.holidays_by_year[year] = dec
                return dec
            end
        end
    end

    ctx.holiday_fetch_tried = ctx.holiday_fetch_tried or {}
    local now_ts = os.time()
    if self:hasWifi() and (force_fetch or (now_ts - (ctx.holiday_fetch_tried[year] or 0)) > 21600) then
        ctx.holiday_fetch_tried[year] = now_ts
        local body = self:httpGet(string.format("https://cdn.jsdelivr.net/gh/ruyut/TaiwanCalendar/data/%d.json", year), true)
        local ok, list = pcall(json.decode, body or "")
        if ok and type(list) == "table" and #list > 300 then
            local tbl = { holidays = {}, workdays = {} }
            for _, item in ipairs(list) do
                local ds = item.date
                if type(ds) == "string" and #ds == 8 then
                    local key = string.format("%s-%s-%s", ds:sub(1, 4), ds:sub(5, 6), ds:sub(7, 8))
                    local is_wknd = (item.week == "六" or item.week == "日")
                    local desc = (type(item.description) == "string") and item.description or ""
                    if item.isHoliday then
                        if (not is_wknd) or desc ~= "" then tbl.holidays[key] = shortenHolidayName(desc) end
                    elseif is_wknd then
                        tbl.workdays[key] = true
                    end
                end
            end
            local eok, enc = pcall(json.encode, tbl)
            if eok and enc then
                local wf = io.open(cache_path, "w")
                if wf then wf:write(enc); wf:close() end
            end
            ctx.holidays_by_year[year] = tbl
            return tbl
        end
    end

    local fallback = BUILTIN_TW_HOLIDAYS[year] or { holidays = {}, workdays = {} }
    ctx.holidays_by_year[year] = fallback
    return fallback
end

function App:getDayHolidayInfo(ctx, year, month, day, is_weekend)
    local tbl = self:getYearHolidayTable(ctx, year, false)
    local key = string.format("%04d-%02d-%02d", year, month, day)
    local h_name = tbl.holidays and tbl.holidays[key] or nil
    local is_makeup = (tbl.workdays and tbl.workdays[key] == true) or false
    return (h_name ~= nil) or (is_weekend and not is_makeup), h_name, is_makeup
end

function App:buildMonthHolidaySummary(ctx, year, month, dim)
    local tbl = self:getYearHolidayTable(ctx, year, false)
    if not tbl or not tbl.holidays then return "" end
    local items, seen = {}, nil
    for d = 1, dim do
        local name = tbl.holidays[string.format("%04d-%02d-%02d", year, month, d)]
        if name then
            local short = shortenHolidayName(name)
            if short ~= seen then
                items[#items + 1] = string.format("%d%s", d, short)
                seen = short
            end
        end
    end
    return (#items > 0) and ("  [" .. table.concat(items, " ") .. "]") or ""
end

function App:formatTime12(now)
    local h = now.hour
    local h12 = h % 12
    return string.format("%02d:%02d %s", (h12 == 0) and 12 or h12, now.min, (h >= 12) and "PM" or "AM")
end

function App:getWeatherText(ctx, force_fetch)
    if not self:hasWifi() then return "離線" end
    local cache_sec = (self:loadPrefs(ctx).weather_refresh_min or 30) * 60
    local now_ts = os.time()
    if not force_fetch and ctx.weather_cache and (now_ts - ctx.weather_cache.fetched_at) < cache_sec then
        return ctx.weather_cache.text
    end

    local url = string.format(
        "https://api.open-meteo.com/v1/forecast?latitude=%.4f&longitude=%.4f&current=temperature_2m,weather_code&daily=precipitation_probability_max&timezone=Asia%%2FTaipei&forecast_days=1",
        WEATHER_LAT, WEATHER_LON
    )
    local ok, data = pcall(json.decode, self:httpGet(url, true) or "")
    if ok and data and data.current and type(data.current.temperature_2m) == "number" then
        local temp = math.floor(data.current.temperature_2m + 0.5)
        local desc = WEATHER_TEXT[data.current.weather_code] or "多雲"
        local rain = data.daily and data.daily.precipitation_probability_max and data.daily.precipitation_probability_max[1]
        local txt = (type(rain) == "number")
            and string.format("%d°C %s %d%%", temp, desc, math.floor(rain + 0.5))
            or string.format("%d°C %s", temp, desc)
        ctx.weather_cache = { text = txt, fetched_at = now_ts }
        ctx.net_failed = false
        return txt
    end

    local fallback = (ctx.weather_cache and ctx.weather_cache.text) or "離線"
    ctx.weather_cache = { text = fallback, fetched_at = now_ts - cache_sec + 180 }
    return fallback
end

function App:shiftMonth(year, month, delta)
    local m, y = month + delta, year
    while m < 1 do m = m + 12; y = y - 1 end
    while m > 12 do m = m - 12; y = y + 1 end
    return y, m
end

function App:isMarketHours(ctx)
    local now = os.date("*t")
    if WEEKDAYS_ONLY and (now.wday == 1 or now.wday == 7) then return false end
    if ctx then
        local _, h_name = self:getDayHolidayInfo(ctx, now.year, now.month, now.day, false)
        if h_name then return false end
    end
    local cur = now.hour * 60 + now.min
    return cur >= (OPEN_HOUR * 60 + OPEN_MIN) and cur < (CLOSE_HOUR * 60 + CLOSE_MIN)
end

-- 電源、背光與閒置排程管理
function App:unscheduleKey(ctx, key)
    if ctx[key] then
        UIManager:unschedule(ctx[key])
        ctx[key] = nil
    end
end

function App:setKeepAwake(ctx, enable)
    if not KEEP_AWAKE_FOREVER or ctx.keep_awake_state == enable then return end
    ctx.keep_awake_state = enable
    os.execute(string.format("lipc-set-prop -i com.lab126.powerd preventScreenSaver %d >/dev/null 2>&1", enable and 1 or 0))
    if enable and G_reader_settings and not ctx.koreader_sleep_disabled then
        ctx.koreader_sleep_disabled = true
        G_reader_settings:saveSetting("auto_suspend_timeout_seconds", -1)
        G_reader_settings:saveSetting("auto_standby_timeout_seconds", -1)
        G_reader_settings:flush()
    end
end

function App:turnOffFrontlightNow(ctx)
    if (self:loadPrefs(ctx).fl_auto_off_sec or 0) <= 0 then return end
    pcall(function()
        local powerd = Device:hasFrontlight() and Device:getPowerDevice()
        if not powerd then return end
        if powerd.setIntensity then powerd:setIntensity(0) end
        if powerd.turnOffFrontlight then powerd:turnOffFrontlight() end
        if powerd.frontlightIntensityHW and powerd:frontlightIntensityHW() > 0 then
            os.execute("lipc-set-prop -i com.lab126.powerd flIntensity 0 >/dev/null 2>&1")
        end
    end)
end

function App:wakeFrontlight(ctx)
    local prefs = self:loadPrefs(ctx)
    local sec = prefs.fl_auto_off_sec or 0
    if sec <= 0 then return end
    self:unscheduleKey(ctx, "fl_off_task")
    pcall(function()
        local powerd = Device:hasFrontlight() and Device:getPowerDevice()
        if powerd then
            if powerd.turnOnFrontlight then powerd:turnOnFrontlight() end
            if powerd.setIntensity then powerd:setIntensity(prefs.fl_touch_level or 10) end
        end
    end)
    local app = self
    ctx.fl_off_task = function()
        ctx.fl_off_task = nil
        app:turnOffFrontlightNow(ctx)
    end
    UIManager:scheduleIn(sec, ctx.fl_off_task)
end

function App:restoreFrontlightOnExit(ctx)
    local lvl = self:loadPrefs(ctx).fl_touch_level or 10
    pcall(function()
        local powerd = Device:hasFrontlight() and Device:getPowerDevice()
        if powerd and powerd.setIntensity then
            if powerd.turnOnFrontlight then powerd:turnOnFrontlight() end
            powerd:setIntensity(lvl)
        end
    end)
end

function App:ensureFrontlightOffIfIdle(ctx)
    if (self:loadPrefs(ctx).fl_auto_off_sec or 0) > 0 and not ctx.fl_off_task then
        self:turnOffFrontlightNow(ctx)
    end
end

function App:resetIdleTimer(ctx)
    self:unscheduleKey(ctx, "idle_task")
    if not self:hasWifi() or ctx.net_failed then return end
    if self:isMarketHours(ctx) and (ctx.current_mode == "year_cal" or ctx.current_mode == "month_cal") then
        local app = self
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

function App:armNavReset(ctx)
    self:unscheduleKey(ctx, "nav_reset_task")
    local now = os.date("*t")
    local away = (ctx.current_mode == "year_cal" and ctx.year_view ~= nil and ctx.year_view ~= now.year)
        or (ctx.current_mode == "month_cal" and ctx.focus_year and (ctx.focus_year ~= now.year or ctx.focus_month ~= now.month))
    if not away then return end
    local app = self
    ctx.nav_reset_task = function()
        ctx.nav_reset_task = nil
        pcall(function()
            if ctx.settings_dialog or ctx.settings_editing then app:armNavReset(ctx); return end
            local n = os.date("*t")
            if ctx.current_mode == "year_cal" then
                ctx.year_view = nil
                app:showYearCalendar(ctx, "full", false)
            elseif ctx.current_mode == "month_cal" then
                app:showThreeMonthCalendar(ctx, n.year, n.month, "full", false)
            end
        end)
    end
    UIManager:scheduleIn(self:loadPrefs(ctx).nav_return_sec or 60, ctx.nav_reset_task)
end

-- 設定面板與觸控防誤觸
function App:closeSettingsDialog(ctx)
    self:unscheduleKey(ctx, "settings_idle")
    if ctx.settings_dialog then
        local d = ctx.settings_dialog
        ctx.settings_dialog = nil
        ctx.settings_closed_at = nowTs()
        UIManager:close(d)
    end
end

function App:onSettingsClosed(ctx)
    ctx.settings_dialog = nil
    ctx.settings_closed_at = nowTs()
    ctx.settings_opening_at = nil
    self:unscheduleKey(ctx, "settings_idle")
    touchLog(ctx, "settings", "CLOSED dirty=" .. tostring(ctx.prefs_dirty))
    if ctx.prefs_dirty then
        local fetch = (ctx.prefs_need_fetch == true)
        ctx.prefs_dirty, ctx.prefs_need_fetch = false, false
        self:savePrefs(ctx)
        if fetch then ctx.quote_cache = {} end
        self:redrawCurrentView(ctx, "full", fetch)
    end
end

function App:finishSettings(ctx)
    self:closeSettingsDialog(ctx)
    self:onSettingsClosed(ctx)
end

function App:swallowTouch(ctx, tag, arg, ges)
    local t = nowTs()
    local x, y = extractTouchPos(arg, ges)
    local reason
    if ctx.settings_dialog then
        if ctx.settings_opened_at and (t - ctx.settings_opened_at) > 60 then
            ctx.settings_dialog = nil
        else
            reason = "dialog-open"
        end
    end
    if not reason and ctx.settings_opening_at and (t - ctx.settings_opening_at) < 1.5 then reason = "opening" end
    if not reason and ctx.settings_editing then reason = "editing-slot" end
    if not reason and (t - (ctx.settings_closed_at or 0)) < 0.8 then reason = "just-closed" end
    if not reason and (t - (ctx.last_touch_ts or 0)) < 0.45 then reason = "debounce" end
    if not reason then
        ctx.last_touch_ts = t
        if ctx.current_mode == "year_cal" or ctx.current_mode == "month_cal" then self:armNavReset(ctx) end
    end
    touchLog(ctx, tag, (type(ges) == "table" and ges.ges) or "?", tostring(x) .. "," .. tostring(y), reason or "PASS")
    return reason ~= nil
end

function App:openSettingsDeferred(ctx)
    local t = nowTs()
    if ctx.settings_dialog or (ctx.settings_opening_at and (t - ctx.settings_opening_at) < 1.5) then return end
    ctx.settings_opening_at = t
    ctx.settings_page = 1
    local app = self
    UIManager:scheduleIn(0.3, function()
        local ok, err = pcall(app.showSettingsDialog, app, ctx)
        if not ok then
            ctx.settings_opening_at = nil
            touchLog(ctx, "ERROR", "openSettingsDeferred", err)
        end
    end)
end

function App:onPageKey(ctx, dir)
    if self:loadPrefs(ctx).page_keys == false or ctx.settings_dialog or ctx.settings_editing then return true end
    local t = nowTs()
    if (t - (ctx.last_key_ts or 0)) < 0.35 then return true end
    ctx.last_key_ts = t
    self:wakeFrontlight(ctx)
    if ctx.current_mode == "year_cal" then
        local now = os.date("*t")
        local y = math.max(2000, math.min(2100, (ctx.year_view or now.year) + dir))
        ctx.year_view = (y ~= now.year) and y or nil
        self:showYearCalendar(ctx, "partial", false)
    elseif ctx.current_mode == "month_cal" and ctx.focus_year then
        local y, m = self:shiftMonth(ctx.focus_year, ctx.focus_month, dir)
        if y >= 2000 and y <= 2100 then self:showThreeMonthCalendar(ctx, y, m, "partial", false) end
    end
    self:resetIdleTimer(ctx)
    return true
end

function App:redrawCurrentView(ctx, refresh_type, force_fetch_stock)
    if ctx.current_mode == "stock" then
        self:showDashboard(ctx, nil, refresh_type or "full", force_fetch_stock == true, false)
    elseif ctx.current_mode == "month_cal" and ctx.focus_year and ctx.focus_month then
        self:showThreeMonthCalendar(ctx, ctx.focus_year, ctx.focus_month, refresh_type or "full", false)
    else
        self:showYearCalendar(ctx, refresh_type or "full", false)
    end
end

function App:promptEditSlot(ctx, slot_idx)
    local app = self
    local prefs = app:loadPrefs(ctx)
    prefs.custom_slots = prefs.custom_slots or { "0050.TW", "2330.TW", "AAPL" }
    ctx.settings_editing = true
    local input_dlg
    input_dlg = InputDialog:new{
        title = string.format("自訂第 %d 格代號 (例: 2330、0056、TSM、AAPL)", slot_idx + 1),
        input = prefs.custom_slots[slot_idx] or "",
        buttons = {{
            { text = "取消", callback = function()
                UIManager:close(input_dlg); ctx.settings_editing = false; app:showSettingsDialog(ctx)
            end },
            { text = "確定", is_enter_default = true, callback = function()
                local sym = normalizeSymbol(input_dlg:getInputText())
                UIManager:close(input_dlg)
                if sym then prefs.custom_slots[slot_idx] = sym; app:savePrefs(ctx); ctx.quote_cache = {} end
                ctx.settings_editing, ctx.prefs_dirty, ctx.prefs_need_fetch = false, false, false
                app:closeSettingsDialog(ctx)
                app:redrawCurrentView(ctx, "full", true)
                app:showSettingsDialog(ctx)
            end },
        }},
    }
    UIManager:show(input_dlg)
    if input_dlg.onShowKeyboard then input_dlg:onShowKeyboard() end
end

function App:showSettingsDialog(ctx)
    local app = self
    app:wakeFrontlight(ctx)
    app:closeSettingsDialog(ctx)
    ctx.settings_opening_at = nowTs()

    local ok, err = pcall(function()
        local prefs = app:loadPrefs(ctx)
        prefs.custom_slots = prefs.custom_slots or { "0050.TW", "2330.TW", "AAPL" }
        local page = (ctx.settings_page and ctx.settings_page >= 1 and ctx.settings_page <= 3) and ctx.settings_page or 1

        local function reopen(mutator, need_fetch)
            mutator()
            ctx.prefs_dirty = true
            if need_fetch then ctx.prefs_need_fetch = true end
            app:applyTextPrefs(prefs)
            app:savePrefs(ctx)
            app:showSettingsDialog(ctx)
        end
        local function cyc(label, key, fmt, need_fetch, extra)
            local opts = OPTS[key]
            local v = prefs[key]
            return {
                text = label .. "：" .. (fmt and fmt(v) or tostring(v)),
                callback = function()
                    reopen(function()
                        prefs[key] = cycleOption(opts, prefs[key])
                        if extra then extra(prefs[key]) end
                    end, need_fetch)
                end,
            }
        end
        local function tog(label, key)
            return {
                text = label .. "：" .. (prefs[key] and "開" or "關"),
                callback = function() reopen(function() prefs[key] = not prefs[key] end) end,
            }
        end
        local function tab(n, label)
            return {
                text = (page == n) and ("● " .. label) or label,
                callback = function() ctx.settings_page = n; app:showSettingsDialog(ctx) end,
            }
        end
        local function slot_btn(i, label)
            return {
                text = label .. tostring(prefs.custom_slots[i]),
                callback = function() app:closeSettingsDialog(ctx); app:promptEditSlot(ctx, i) end,
            }
        end

        local pages = {
            -- 第 1 頁：外觀
            {
                { cyc("風格", "style_mode", function(v) return LABELS.style[v] or v end), tog("粗體", "cal_bold") },
                { { text = "字體：" .. (LABELS.font[prefs.font_face] or (tostring(prefs.font_face):gsub("%.%w+$", "")):sub(1, 12)),
                    callback = function() reopen(function() prefs.font_face = cycleOption(getFontOptions(), prefs.font_face) end) end },
                  cyc("文字大小", "text_scale", function(v) return v .. "%" end) },
                { cyc("年曆字級", "cal_font_size"), cyc("三月焦點字", "three_focus_size") },
                { cyc("三月其他字", "three_other_size"), cyc("星期樣式", "wd_style", function(v) return LABELS.wd[v] or v end) },
                { tog("三月星期列", "show_wd_header"), tog("年曆星期列", "year_wd_header") },
                { cyc("週末底色", "wknd_bg_hex", function(v) return LABELS.wknd_bg[v] or formatHexByte(v) end),
                  cyc("週末字色", "wknd_fg_hex", function(v) return LABELS.wknd_fg[v] or formatHexByte(v) end) },
            },
            -- 第 2 頁：股票
            {
                { cyc("版面", "stock_layout", function(v) return (v == "quad") and "四分割(4格)" or "雙分割(2格)" end, true),
                  cyc("報價更新", "stock_refresh_min", function(v) return v .. "分" end) },
                { { text = "第1格: ^TWII (鎖定)", enabled = false, callback = function() end }, slot_btn(1, "第2格: ") },
            },
            -- 第 3 頁：系統
            {
                { cyc("天氣更新", "weather_refresh_min", function(v) return v .. "分" end),
                  cyc("背光", "fl_auto_off_sec", function(v) return (v > 0) and (v .. "秒關") or "手動" end, false, function(v)
                      if v == 0 then app:unscheduleKey(ctx, "fl_off_task") end
                  end) },
                { cyc("亮燈", "fl_touch_level", nil, false, function(v)
                      pcall(function()
                          local powerd = Device:hasFrontlight() and Device:getPowerDevice()
                          if powerd and powerd.setIntensity then powerd:setIntensity(v) end
                      end)
                  end),
                  tog("觸控記錄", "touch_log") },
                { cyc("回今天", "nav_return_sec", function(v) return v .. "秒" end), tog("翻頁鍵", "page_keys") },
                { { text = "刷新天氣假日", callback = function()
                      ctx.prefs_dirty = false
                      app:closeSettingsDialog(ctx)
                      local cy = os.date("*t").year
                      app:getWeatherText(ctx, true)
                      app:getYearHolidayTable(ctx, cy, true)
                      app:getYearHolidayTable(ctx, cy + 1, true)
                      app:redrawCurrentView(ctx, "full", false)
                  end },
                  { text = "恢復預設", callback = function()
                      reopen(function()
                          for k, v in pairs(DEFAULT_PREFS) do
                              prefs[k] = (type(v) == "table") and { v[1], v[2], v[3] } or v
                          end
                      end, true)
                  end } },
            },
        }
        if prefs.stock_layout == "quad" then
            pages[2][#pages[2] + 1] = { slot_btn(2, "第3格: "), slot_btn(3, "第4格: ") }
        end

        local rows = { { tab(1, "外觀"), tab(2, "股票"), tab(3, "系統") } }
        for _, r in ipairs(pages[page]) do rows[#rows + 1] = r end
        rows[#rows + 1] = { { text = "完成並套用", callback = function() app:finishSettings(ctx) end } }

        local dialog = ButtonDialog:new{
            title = "設定 " .. APP_VERSION .. " (自動保存)",
            title_align = "center",
            tap_close_callback = function() app:onSettingsClosed(ctx) end,
            buttons = rows,
        }

        local shown_at
        local orig_tap_close = dialog.onTapClose
        if orig_tap_close then
            dialog.onTapClose = function(self_, a, g)
                if shown_at and (nowTs() - shown_at) < 0.9 then return true end
                return orig_tap_close(self_, a, g)
            end
        end

        ctx.settings_dialog = dialog
        UIManager:scheduleIn(0.05, function()
            if ctx.settings_dialog ~= dialog then return end
            shown_at = nowTs()
            ctx.settings_opened_at = shown_at
            ctx.settings_opening_at = nil
            local okshow, eshow = pcall(UIManager.show, UIManager, dialog)
            if not okshow then
                ctx.settings_dialog = nil
                touchLog(ctx, "ERROR", "show dialog", eshow)
                return
            end
            ctx.settings_idle = function()
                ctx.settings_idle = nil
                if ctx.settings_dialog == dialog then app:finishSettings(ctx) end
            end
            UIManager:scheduleIn(25, ctx.settings_idle)
        end)
    end)

    if not ok then
        ctx.settings_dialog, ctx.settings_opening_at = nil, nil
        touchLog(ctx, "ERROR", "showSettingsDialog", err)
        UIManager:show(InfoMessage:new{ text = "開啟設定失敗: " .. tostring(err), timeout = 4 })
    end
end

-- 共用 UI 元件：頂部狀態列、星期列、日期格、月份網格、全螢幕外殼
function App:buildTopBar(ctx, grid_w, header_h, btn_w, left_label, right_label)
    local prefs = self:loadPrefs(ctx)
    local now = os.date("*t")
    local bar_h = header_h - Screen:scaleBySize(4)
    local mid_w = grid_w - btn_w * 2

    local function navBtn(txt)
        return FrameContainer:new{
            width = btn_w, height = bar_h, padding = 0,
            bordersize = Screen:scaleBySize(2), color = Blitbuffer.COLOR_BLACK, background = Blitbuffer.COLOR_WHITE,
            CenterContainer:new{
                dimen = { w = btn_w, h = bar_h },
                TextWidget:new{ text = txt, face = getFace(19), bold = true },
            },
        }
    end

    local center_text = string.format("%02d/%02d(%s) %s | %s",
        now.month, now.day, WDAY_ZH[now.wday] or "", self:formatTime12(now), self:getWeatherText(ctx, false))
    if ctx.current_mode == "year_cal" and ctx.year_view and ctx.year_view ~= now.year then
        center_text = string.format("【%d 年】 ", ctx.year_view) .. center_text
    end

    return HorizontalGroup:new{
        align = "center",
        navBtn(left_label),
        FrameContainer:new{
            width = mid_w, height = bar_h, padding = 0, bordersize = 0, background = Blitbuffer.COLOR_WHITE,
            CenterContainer:new{
                dimen = { w = mid_w, h = bar_h },
                TextWidget:new{ text = center_text, face = getFace(19), bold = prefs.cal_bold, max_width = mid_w - Screen:scaleBySize(8) },
            },
        },
        navBtn(right_label),
    }
end

function App:buildWeekdayRow(prefs, cell_w, wk_h, font_sz, c_wknd_fg, c_wknd_bg)
    local labels = (prefs.wd_style == "en") and WDAY_EN or WDAY_ZH
    local row = HorizontalGroup:new{ align = "center" }
    for i, wn in ipairs(labels) do
        local is_wknd = (i == 1 or i == 7)
        local wk_fg = (prefs.style_mode == "classic" and is_wknd) and Blitbuffer.COLOR_GRAY
            or ((prefs.style_mode == "high_contrast" and is_wknd) and c_wknd_fg or Blitbuffer.COLOR_BLACK)
        local wk_bg = (prefs.style_mode == "high_contrast" and is_wknd) and c_wknd_bg or Blitbuffer.COLOR_WHITE
        row[#row + 1] = FrameContainer:new{
            width = cell_w, height = wk_h, padding = 0, bordersize = 0, background = wk_bg,
            CenterContainer:new{
                dimen = { w = cell_w, h = wk_h },
                TextWidget:new{ text = wn, face = getFace(font_sz), bold = true, fgcolor = wk_fg },
            },
        }
    end
    return row
end

function App:buildDayCell(prefs, w, h, text_str, font_size, valid, is_today, is_rest_day, is_national_holiday)
    local style = prefs.style_mode or "high_contrast"
    local bg, fg, border, b_color = Blitbuffer.COLOR_WHITE, Blitbuffer.COLOR_BLACK, 0, Blitbuffer.COLOR_BLACK
    if is_today then
        bg, fg = Blitbuffer.COLOR_BLACK, Blitbuffer.COLOR_WHITE
    elseif valid and is_rest_day then
        if style == "high_contrast" then
            bg = gray8(prefs.wknd_bg_hex or DEFAULT_PREFS.wknd_bg_hex)
            fg = gray8(prefs.wknd_fg_hex or DEFAULT_PREFS.wknd_fg_hex)
            if is_national_holiday then border = 1 end
        elseif style == "pure_black" then
            border = is_national_holiday and 2 or 1
            b_color = is_national_holiday and Blitbuffer.COLOR_BLACK or COLOR_BASELINE
        else
            fg = Blitbuffer.COLOR_GRAY
            if is_national_holiday then border, b_color = 1, Blitbuffer.COLOR_GRAY end
        end
    end
    return FrameContainer:new{
        width = w, height = h, padding = 0, bordersize = border, color = b_color, background = bg,
        CenterContainer:new{
            dimen = { w = math.max(4, w - border * 2), h = math.max(4, h - border * 2) },
            TextWidget:new{ text = valid and text_str or "", face = getFace(font_size), bold = prefs.cal_bold, fgcolor = fg },
        },
    }
end

function App:appendMonthDays(ctx, m_box, prefs, year, m, dim, first_wday, is_cur_ym, today_day, cell_w, cell_h, font_sz)
    local d_row = HorizontalGroup:new{ align = "center" }
    for slot = 1, 42 do
        local d_num = slot - (first_wday - 1)
        local valid = (d_num >= 1 and d_num <= dim)
        local is_today = (is_cur_ym and valid and d_num == today_day)
        local is_wknd = (slot % 7 == 1 or slot % 7 == 0)
        local is_rest, h_name = false, nil
        if valid then is_rest, h_name = self:getDayHolidayInfo(ctx, year, m, d_num, is_wknd) end
        d_row[#d_row + 1] = self:buildDayCell(prefs, cell_w, cell_h, tostring(d_num), font_sz, valid, is_today, is_rest, h_name ~= nil)
        if slot % 7 == 0 then
            m_box[#m_box + 1] = d_row
            d_row = HorizontalGroup:new{ align = "center" }
        end
    end
end

-- 統一全螢幕視窗裝載器（共用 modal = false、頂部中央設定觸發、防誤觸與錯誤保護）
function App:mountView(ctx, opts)
    local app = self
    local sw, sh = Screen:getWidth(), Screen:getHeight()
    local top_hit_bottom = opts.pad_y + opts.header_h + Screen:scaleBySize(44)
    local left_lim  = opts.pad_x + opts.btn_w + Screen:scaleBySize(12)
    local right_lim = sw - opts.pad_x - opts.btn_w - Screen:scaleBySize(12)

    local view = InputContainer:new{
        key_events = opts.with_page_keys and PAGE_KEYS or nil,
        dimen = Geom:new{ w = sw, h = sh },
        modal = false,
        covers_fullscreen = true,
        ges_events = {
            TapTopSettings = { GestureRange:new{ ges = "tap", range = Geom:new{ x = left_lim, y = 0, w = math.max(40, right_lim - left_lim), h = top_hit_bottom } } },
            HoldTopSettings = { GestureRange:new{ ges = "hold", range = Geom:new{ x = 0, y = 0, w = sw, h = top_hit_bottom + Screen:scaleBySize(16) } } },
            TapBody = { GestureRange:new{ ges = "tap", range = Geom:new{ x = 0, y = 0, w = sw, h = sh } } },
            PanBody = { GestureRange:new{ ges = "pan_release", range = Geom:new{ x = 0, y = 0, w = sw, h = sh } } },
        },
    }
    view[1] = FrameContainer:new{
        width = sw, height = sh, bordersize = 0,
        padding_left = opts.pad_x, padding_top = opts.pad_y, padding_right = opts.pad_x, padding_bottom = opts.pad_y,
        background = Blitbuffer.COLOR_WHITE,
        opts.content,
    }

    local function guard(tag, fn)
        return function(...)
            local ok, res = pcall(fn, ...)
            if ok then return res end
            touchLog(ctx, "ERROR", tag, res)
            return true
        end
    end

    view.onTapTopSettings = guard("TapTop", function(_, arg, ges)
        if app:swallowTouch(ctx, "TapTop", arg, ges) then return true end
        app:openSettingsDeferred(ctx)
        return true
    end)
    view.onHoldTopSettings = guard("HoldTop", function(_, arg, ges)
        if app:swallowTouch(ctx, "HoldTop", arg, ges) then return true end
        app:openSettingsDeferred(ctx)
        return true
    end)
    view.onTapBody = guard(opts.tag, function(_, arg, ges)
        if app:swallowTouch(ctx, opts.tag, arg, ges) then return true end
        app:wakeFrontlight(ctx)
        local px, py = extractTouchPos(arg, ges)
        if px and py and py <= top_hit_bottom then
            if px <= left_lim then
                if opts.on_left then opts.on_left(); return true end
            elseif px >= right_lim then
                if opts.on_right then opts.on_right(); return true end
            else
                app:openSettingsDeferred(ctx)
                return true
            end
        end
        if opts.on_body then opts.on_body(px, py) end
        return true
    end)
    view.onPanBody = view.onTapBody

    if opts.with_page_keys then
        view.onPageNext = guard("PageNext", function() return app:onPageKey(ctx, 1) end)
        view.onPagePrev = guard("PagePrev", function() return app:onPageKey(ctx, -1) end)
    end

    ctx.screen_widget = view
    UIManager:show(view, opts.refresh_type or "full")
    app:ensureFrontlightOffIfIdle(ctx)
    if not opts.is_clock_tick then
        if opts.arm_idle then app:resetIdleTimer(ctx) end
        if opts.arm_nav then app:armNavReset(ctx) end
    end
end

-- 股票抓取與雙向基準線走勢圖
function App:fetchQuoteWithChart(ctx, item, force_fetch)
    local symbol = item.code
    ctx.quote_cache = ctx.quote_cache or {}
    if not force_fetch and ctx.quote_cache[symbol] then return ctx.quote_cache[symbol], true end

    local body = self:httpGet("https://query1.finance.yahoo.com/v8/finance/chart/" .. symbol .. "?interval=5m&range=1d", false)
    local ok, data = pcall(json.decode, body or "")
    if ok and data and data.chart and data.chart.result then
        local res = data.chart.result[1]
        local meta = res.meta
        local price, prev = meta.regularMarketPrice, meta.chartPreviousClose
        if type(price) == "number" and type(prev) == "number" and prev > 0 then
            local diff = price - prev
            local pct = (diff / prev) * 100
            local points = {}
            local closes = res.indicators and res.indicators.quote and res.indicators.quote[1] and res.indicators.quote[1].close or {}
            for _, v in ipairs(closes) do
                if type(v) == "number" then points[#points + 1] = v end
            end
            if #points == 0 then points = { prev, price } end
            local high_v, low_v = points[1], points[1]
            for _, v in ipairs(points) do
                if v > high_v then high_v = v end
                if v < low_v then low_v = v end
            end
            local q = {
                name = item.name or symbol:gsub("%.TW$", ""),
                code = symbol,
                arrow = (diff >= 0) and "▲" or "▼",
                is_up = (diff >= 0),
                price = string.format("%.2f", price),
                change = string.format("%+.2f (%+.2f%%)", diff, pct),
                prev = prev, high = high_v, low = low_v, points = points,
            }
            ctx.quote_cache[symbol] = q
            ctx.quote_updated_str = self:formatTime12(os.date("*t"))
            return q, true
        end
    end
    return nil, false
end

function App:buildChartWidget(points, prev_close, chart_w, chart_h, compact)
    local min_v, max_v = prev_close, prev_close
    for _, v in ipairs(points) do
        if v < min_v then min_v = v end
        if v > max_v then max_v = v end
    end
    local span = max_v - min_v
    if span < 0.0001 then span = math.max(1, math.abs(prev_close) * 0.01) end
    min_v, max_v = min_v - span * 0.12, max_v + span * 0.12
    span = max_v - min_v

    local ChartWidget = Widget:extend{ width = chart_w, height = chart_h }
    function ChartWidget:getSize() return Geom:new{ w = self.width, h = self.height } end
    function ChartWidget:paintTo(bb, x, y)
        local pad_x = Screen:scaleBySize(compact and 4 or 8)
        local pad_y = Screen:scaleBySize(compact and 6 or 10)
        local w = math.max(10, self.width - pad_x * 2)
        local h = math.max(10, self.height - pad_y * 2)
        local ox, oy = x + pad_x, y + pad_y
        local oy_max = oy + h
        local inv_span = h / span

        local function valToY(val)
            local py = math.floor(oy_max - (val - min_v) * inv_span)
            return (py < oy) and oy or ((py > oy_max) and oy_max or py)
        end

        local prev_y = valToY(prev_close)
        local n = #points
        local step_x = (n >= 2) and (w / (n - 1)) or w

        if n >= 2 then
            for i = 1, n - 1 do
                local x1, y1 = math.floor(ox + (i - 1) * step_x), valToY(points[i])
                local x2, y2 = math.floor(ox + i * step_x), valToY(points[i + 1])
                local dx_seg = math.max(1, x2 - x1)
                for px = x1, x2 do
                    local py = math.floor(y1 + (y2 - y1) * ((x2 == x1) and 0 or ((px - x1) / dx_seg)))
                    if py < oy then py = oy elseif py > oy_max then py = oy_max end
                    if py < prev_y then
                        bb:paintRect(px, py, 1, prev_y - py, COLOR_FILL_UP)
                    elseif py > prev_y and ((px - ox) % 6) < 2 then
                        bb:paintRect(px, prev_y + 1, 1, py - prev_y, COLOR_FILL_DN)
                    end
                end
            end
        end

        local dash, gap, line_h = Screen:scaleBySize(compact and 6 or 8), Screen:scaleBySize(5), Screen:scaleBySize(2)
        local dx = ox
        while dx < ox + w do
            bb:paintRect(dx, prev_y, math.min(dash, ox + w - dx), line_h, COLOR_BASELINE)
            dx = dx + dash + gap
        end
        local tw, th = Screen:scaleBySize(compact and 4 or 6), Screen:scaleBySize(4)
        bb:paintRect(ox - tw, prev_y - 1, tw, th, Blitbuffer.COLOR_BLACK)
        bb:paintRect(ox + w, prev_y - 1, tw, th, Blitbuffer.COLOR_BLACK)

        if n >= 2 then
            local thick = Screen:scaleBySize(compact and 3 or 4)
            local last_x, last_y = ox, prev_y
            for i = 1, n - 1 do
                local x1, y1 = math.floor(ox + (i - 1) * step_x), valToY(points[i])
                local x2, y2 = math.floor(ox + i * step_x), valToY(points[i + 1])
                local steps = math.max(math.abs(x2 - x1), math.abs(y2 - y1), 1)
                for s = 0, steps do
                    local r = s / steps
                    bb:paintRect(math.floor(x1 + (x2 - x1) * r) - 1, math.floor(y1 + (y2 - y1) * r) - 1, thick, thick, Blitbuffer.COLOR_BLACK)
                end
                last_x, last_y = x2, y2
            end
            local dot = Screen:scaleBySize(compact and 6 or 8)
            local half = math.floor(dot / 2)
            bb:paintRect(last_x - half, last_y - half, dot, dot, Blitbuffer.COLOR_BLACK)
        end
    end
    return ChartWidget:new{}
end

function App:buildStockCard(item, quote, card_w, card_h, compact)
    local pad = Screen:scaleBySize(compact and 10 or 14)
    local inner_w = math.max(40, card_w - pad * 2)

    local name_w = TextWidget:new{
        text = item.locked and (item.name .. " [定]") or item.name,
        face = getFace(compact and 18 or 23), bold = true, max_width = math.floor(inner_w * 0.48),
    }
    local meta_w = TextWidget:new{
        text = string.format("昨%.1f 高%.1f 低%.1f", quote.prev, quote.high or quote.prev, quote.low or quote.prev),
        face = getFace(compact and 13 or 15), bold = true, max_width = math.floor(inner_w * 0.50),
    }
    local header_row = HorizontalGroup:new{
        align = "bottom", name_w, HorizontalSpan:new{ width = math.max(6, inner_w - name_w:getSize().w - meta_w:getSize().w) }, meta_w,
    }

    local price_w = TextWidget:new{
        text = quote.price, face = getFace(compact and 30 or 42), bold = true, max_width = math.floor(inner_w * 0.52),
    }
    local change_badge = FrameContainer:new{
        padding = Screen:scaleBySize(compact and 4 or 6), bordersize = Screen:scaleBySize(2),
        color = Blitbuffer.COLOR_BLACK, background = quote.is_up and Blitbuffer.COLOR_BLACK or Blitbuffer.COLOR_WHITE,
        TextWidget:new{
            text = string.format("%s %s", quote.arrow, quote.change),
            face = getFace(compact and 16 or 22), bold = true, max_width = math.floor(inner_w * 0.42),
            fgcolor = quote.is_up and Blitbuffer.COLOR_WHITE or Blitbuffer.COLOR_BLACK,
        },
    }
    local top_row = HorizontalGroup:new{
        align = "center", price_w, HorizontalSpan:new{ width = math.max(6, inner_w - price_w:getSize().w - change_badge:getSize().w) }, change_badge,
    }

    local used_h = header_row:getSize().h + top_row:getSize().h + Screen:scaleBySize(compact and 14 or 20)
    local chart_h = math.max(Screen:scaleBySize(compact and 65 or 105), card_h - pad * 2 - used_h)
    return FrameContainer:new{
        width = card_w, height = card_h, padding = pad,
        bordersize = Screen:scaleBySize(compact and 2 or 3), radius = Screen:scaleBySize(compact and 8 or 10),
        color = Blitbuffer.COLOR_BLACK, background = Blitbuffer.COLOR_WHITE,
        VerticalGroup:new{
            align = "left", header_row, VerticalSpan:new{ width = Screen:scaleBySize(compact and 3 or 4) },
            top_row, VerticalSpan:new{ width = Screen:scaleBySize(compact and 4 or 6) },
            self:buildChartWidget(quote.points, quote.prev, inner_w, chart_h, compact),
        },
    }
end

-- 三大主畫面與生命週期
function App:closeView(ctx, is_manual, keep_timers)
    self:closeSettingsDialog(ctx)
    if not keep_timers then
        self:unscheduleKey(ctx, "idle_task")
        self:unscheduleKey(ctx, "nav_reset_task")
        self:unscheduleKey(ctx, "refresh_task")
        self:unscheduleKey(ctx, "bg_quote_task")
    end
    if is_manual then
        ctx.manual_override = true
        self:unscheduleKey(ctx, "fl_off_task")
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
        ctx.net_failed, ctx.net_retry_after = true, os.time() + 180
        if ctx.current_mode ~= "year_cal" and ctx.current_mode ~= "month_cal" then app:showYearCalendar(ctx, "full", false) end
        if is_manual then UIManager:show(InfoMessage:new{ text = "目前無網路，維持年曆顯示。", timeout = 2 }) end
        return false
    end

    local active_stocks = app:getActiveStocks(ctx)
    local quotes, all_cached = {}, true
    for i, item in ipairs(active_stocks) do
        local c = ctx.quote_cache and ctx.quote_cache[item.code]
        if c then quotes[i] = c else all_cached = false end
    end

    -- 已有完整快取且非首次冷啟動時，先 0 毫秒秒開畫面，背景再抓取最新報價
    local bg_refresh = false
    if do_fetch and all_cached and is_manual then
        bg_refresh = true
    elseif do_fetch or not all_cached then
        local any_ok = false
        for i, item in ipairs(active_stocks) do
            local q, ok = app:fetchQuoteWithChart(ctx, item, do_fetch)
            if ok and q then any_ok = true; quotes[i] = q end
        end
        if not any_ok then
            ctx.net_failed, ctx.net_retry_after = true, os.time() + 180
            if ctx.current_mode ~= "year_cal" and ctx.current_mode ~= "month_cal" then app:showYearCalendar(ctx, "full", false) end
            if is_manual then UIManager:show(InfoMessage:new{ text = "無法連線報價伺服器，維持年曆顯示。", timeout = 2 }) end
            return false
        end
    end
    ctx.net_failed = false

    app:closeView(ctx, false, is_clock_tick)
    app:setKeepAwake(ctx, true)
    ctx.current_mode = "stock"
    ctx.rendered_min_key = os.date("%Y-%m-%d %H:%M")
    if is_manual ~= nil then ctx.manual_override = is_manual and true or false end

    local sw, sh = Screen:getWidth(), Screen:getHeight()
    local pad_x, pad_y = Screen:scaleBySize(10), Screen:scaleBySize(8)
    local header_h, btn_w = Screen:scaleBySize(48), Screen:scaleBySize(86)
    local grid_w = sw - pad_x * 2
    local gap_top = Screen:scaleBySize(6)

    local footer = TextWidget:new{
        text = string.format("更新 %s | 虛線=昨收平盤 | 點畫面切年曆", ctx.quote_updated_str or app:formatTime12(os.date("*t"))),
        face = getFace(15), bold = true, max_width = grid_w - Screen:scaleBySize(8),
    }
    local footer_h = footer:getSize().h + Screen:scaleBySize(10)
    local avail_h = sh - pad_y * 2 - header_h - gap_top - footer_h

    local main_group = VerticalGroup:new{ align = "center", app:buildTopBar(ctx, grid_w, header_h, btn_w, "年曆", "退出"), VerticalSpan:new{ width = gap_top } }
    local row_gap = Screen:scaleBySize(8)
    local fallback_q = { arrow = "-", is_up = true, price = "--", change = "--", prev = 100, high = 100, low = 100, points = { 100, 100 } }

    if prefs.stock_layout == "quad" and #active_stocks >= 4 then
        local col_gap = Screen:scaleBySize(8)
        local card_w = math.floor((grid_w - col_gap) / 2)
        local card_h = math.floor((avail_h - row_gap * 2) / 2)
        for r = 0, 1 do
            local row_grp = HorizontalGroup:new{ align = "center" }
            for c = 0, 1 do
                local idx = r * 2 + c + 1
                row_grp[#row_grp + 1] = app:buildStockCard(active_stocks[idx], quotes[idx] or fallback_q, card_w, card_h, true)
                if c == 0 then row_grp[#row_grp + 1] = HorizontalSpan:new{ width = col_gap } end
            end
            main_group[#main_group + 1] = row_grp
            main_group[#main_group + 1] = VerticalSpan:new{ width = row_gap }
        end
    else
        local count = math.max(1, #active_stocks)
        local card_h = math.floor((avail_h - row_gap * count) / count)
        for i, item in ipairs(active_stocks) do
            main_group[#main_group + 1] = app:buildStockCard(item, quotes[i] or fallback_q, grid_w, card_h, false)
            main_group[#main_group + 1] = VerticalSpan:new{ width = row_gap }
        end
    end
    main_group[#main_group + 1] = footer

    app:mountView(ctx, {
        tag = "BodyStock", content = main_group, pad_x = pad_x, pad_y = pad_y,
        header_h = header_h, btn_w = btn_w, refresh_type = refresh_type, is_clock_tick = is_clock_tick,
        on_left = function() ctx.manual_override = true; app:showYearCalendar(ctx, "full", false) end,
        on_right = function() app:closeView(ctx, true, false) end,
        on_body = function() ctx.manual_override = true; app:showYearCalendar(ctx, "full", false) end,
    })

    if bg_refresh then
        ctx.bg_quote_task = function()
            ctx.bg_quote_task = nil
            if ctx.current_mode == "stock" and ctx.screen_widget and not ctx.settings_dialog then
                app:showDashboard(ctx, nil, "ui", true, true)
            end
        end
        UIManager:scheduleIn(0.15, ctx.bg_quote_task)
    end

    if not is_clock_tick then
        ctx.refresh_task = function()
            if ctx.current_mode == "stock" and ctx.screen_widget then
                app:showDashboard(ctx, ctx.manual_override, "full", true, false)
            end
        end
        UIManager:scheduleIn(math.max(60, (prefs.stock_refresh_min or 5) * 60), ctx.refresh_task)
    end
    return true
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
    local year = ctx.year_view or now.year
    local sw, sh = Screen:getWidth(), Screen:getHeight()
    local pad_x, pad_y = Screen:scaleBySize(10), Screen:scaleBySize(8)
    local header_h, btn_w, gap_top = Screen:scaleBySize(50), Screen:scaleBySize(86), Screen:scaleBySize(6)
    local grid_w = sw - pad_x * 2
    local grid_h = sh - pad_y * 2 - header_h - gap_top
    local col_gap, row_gap = Screen:scaleBySize(12), Screen:scaleBySize(8)
    local block_w = math.floor((grid_w - col_gap * 2) / 3)
    local block_h = math.floor((grid_h - row_gap * 3) / 4)
    local title_h = Screen:scaleBySize(28)
    local day_w = math.floor(block_w / 7)
    local yr_wk_h = prefs.year_wd_header and Screen:scaleBySize(16) or 0
    local day_h = math.floor((block_h - title_h - yr_wk_h) / 6)

    local main_group = VerticalGroup:new{ align = "left", app:buildTopBar(ctx, grid_w, header_h, btn_w, "看盤", "退出"), VerticalSpan:new{ width = gap_top } }
    local month_rects = {}
    local c_fg, c_bg = gray8(prefs.wknd_fg_hex or DEFAULT_PREFS.wknd_fg_hex), gray8(prefs.wknd_bg_hex or DEFAULT_PREFS.wknd_bg_hex)

    for r = 0, 3 do
        local m_row = HorizontalGroup:new{ align = "top" }
        for c = 0, 2 do
            local m = r * 3 + c + 1
            local is_cur_m = (year == now.year and m == now.month)
            local first_wday = os.date("*t", os.time{ year = year, month = m, day = 1 }).wday
            local dim = os.date("*t", os.time{ year = (m == 12) and (year + 1) or year, month = (m == 12) and 1 or (m + 1), day = 0 }).day

            local m_box = VerticalGroup:new{
                align = "left",
                FrameContainer:new{
                    width = day_w * 7, height = title_h, padding = 0, bordersize = 0,
                    background = is_cur_m and Blitbuffer.COLOR_BLACK or Blitbuffer.COLOR_WHITE,
                    TextWidget:new{ text = string.format(" %d月", m), face = getFace(22), bold = true, fgcolor = is_cur_m and Blitbuffer.COLOR_WHITE or Blitbuffer.COLOR_BLACK },
                },
            }
            if prefs.year_wd_header then
                m_box[#m_box + 1] = app:buildWeekdayRow(prefs, day_w, yr_wk_h, 13, c_fg, c_bg)
            end
            app:appendMonthDays(ctx, m_box, prefs, year, m, dim, first_wday, is_cur_m, now.day, day_w, day_h, prefs.cal_font_size or 19)

            m_row[#m_row + 1] = m_box
            if c < 2 then m_row[#m_row + 1] = HorizontalSpan:new{ width = col_gap } end
            month_rects[#month_rects + 1] = {
                month = m, x = pad_x + c * (block_w + col_gap), y = pad_y + header_h + gap_top + r * (block_h + row_gap), w = block_w, h = block_h,
            }
        end
        main_group[#main_group + 1] = m_row
        if r < 3 then main_group[#main_group + 1] = VerticalSpan:new{ width = row_gap } end
    end

    app:mountView(ctx, {
        tag = "BodyYear", content = main_group, pad_x = pad_x, pad_y = pad_y,
        header_h = header_h, btn_w = btn_w, refresh_type = refresh_type, is_clock_tick = is_clock_tick,
        with_page_keys = true, arm_idle = true, arm_nav = true,
        on_left = function() app:showDashboard(ctx, true, "full", true, false) end,
        on_right = function() app:closeView(ctx, true, false) end,
        on_body = function(px, py)
            if px and py then
                for _, mr in ipairs(month_rects) do
                    if px >= mr.x and px <= (mr.x + mr.w) and py >= mr.y and py <= (mr.y + mr.h) then
                        app:showThreeMonthCalendar(ctx, year, mr.month, "full", false)
                        return
                    end
                end
            end
            app:resetIdleTimer(ctx)
        end,
    })
end

function App:showThreeMonthCalendar(ctx, focus_year, focus_month, refresh_type, is_clock_tick)
    local app = self
    local prefs = app:loadPrefs(ctx)
    app:closeView(ctx, false, is_clock_tick)
    app:setKeepAwake(ctx, true)
    ctx.current_mode = "month_cal"
    ctx.focus_year, ctx.focus_month = focus_year, focus_month
    ctx.year_view = (focus_year ~= os.date("*t").year) and focus_year or nil
    ctx.rendered_min_key = os.date("%Y-%m-%d %H:%M")

    local now = os.date("*t")
    local sw, sh = Screen:getWidth(), Screen:getHeight()
    local pad_x, pad_y = Screen:scaleBySize(10), Screen:scaleBySize(8)
    local header_h, btn_w, gap_top = Screen:scaleBySize(50), Screen:scaleBySize(86), Screen:scaleBySize(6)
    local grid_w = sw - pad_x * 2
    local block_gap = Screen:scaleBySize(8)
    local block_h = math.floor((sh - pad_y * 2 - header_h - gap_top - Screen:scaleBySize(4) - block_gap * 2) / 3)

    local main_group = VerticalGroup:new{ align = "left", app:buildTopBar(ctx, grid_w, header_h, btn_w, "看盤", "回年曆"), VerticalSpan:new{ width = gap_top } }
    local c_fg, c_bg = gray8(prefs.wknd_fg_hex or DEFAULT_PREFS.wknd_fg_hex), gray8(prefs.wknd_bg_hex or DEFAULT_PREFS.wknd_bg_hex)

    for idx, delta in ipairs({ -1, 0, 1 }) do
        local y, m = app:shiftMonth(focus_year, focus_month, delta)
        local is_focus = (delta == 0)
        local first_wday = os.date("*t", os.time{ year = y, month = m, day = 1 }).wday
        local dim = os.date("*t", os.time{ year = (m == 12) and (y + 1) or y, month = (m == 12) and 1 or (m + 1), day = 0 }).day

        local border = Screen:scaleBySize(is_focus and 3 or 1)
        local b_pad = Screen:scaleBySize(4)
        local m_title_h = Screen:scaleBySize(26)
        local wk_h = (prefs.show_wd_header ~= false) and Screen:scaleBySize(22) or 0
        local cell_w = math.floor((grid_w - border * 2 - b_pad * 2) / 7)
        local cell_h = math.floor((block_h - border * 2 - b_pad * 2 - m_title_h - wk_h) / 6)

        local m_box = VerticalGroup:new{
            align = "left",
            FrameContainer:new{
                width = cell_w * 7, height = m_title_h, padding = 0, bordersize = 0,
                background = is_focus and Blitbuffer.COLOR_BLACK or Blitbuffer.COLOR_WHITE,
                CenterContainer:new{
                    dimen = { w = cell_w * 7, h = m_title_h },
                    TextWidget:new{
                        text = string.format("%d 年 %02d 月%s", y, m, app:buildMonthHolidaySummary(ctx, y, m, dim)),
                        face = getFace(19), bold = true, max_width = cell_w * 7 - Screen:scaleBySize(10),
                        fgcolor = is_focus and Blitbuffer.COLOR_WHITE or Blitbuffer.COLOR_BLACK,
                    },
                },
            },
        }
        if prefs.show_wd_header ~= false then
            m_box[#m_box + 1] = app:buildWeekdayRow(prefs, cell_w, wk_h, 16, c_fg, c_bg)
        end
        app:appendMonthDays(ctx, m_box, prefs, y, m, dim, first_wday, (now.year == y and now.month == m), now.day,
            cell_w, cell_h, is_focus and (prefs.three_focus_size or 23) or (prefs.three_other_size or 20))

        main_group[#main_group + 1] = FrameContainer:new{
            width = grid_w, height = block_h, padding = b_pad, bordersize = border, radius = Screen:scaleBySize(6),
            color = Blitbuffer.COLOR_BLACK, background = Blitbuffer.COLOR_WHITE, m_box,
        }
        if idx < 3 then main_group[#main_group + 1] = VerticalSpan:new{ width = block_gap } end
    end

    app:mountView(ctx, {
        tag = "BodyThree", content = main_group, pad_x = pad_x, pad_y = pad_y,
        header_h = header_h, btn_w = btn_w, refresh_type = refresh_type, is_clock_tick = is_clock_tick,
        with_page_keys = true, arm_idle = true, arm_nav = true,
        on_left = function() app:showDashboard(ctx, true, "full", true, false) end,
        on_right = function() app:showYearCalendar(ctx, "full", false) end,
        on_body = function() app:showYearCalendar(ctx, "full", false) end,
    })
end

function App:onTick(ctx)
    if ctx.settings_dialog or ctx.settings_editing then return end
    if ctx.settings_opening_at and (nowTs() - ctx.settings_opening_at) < 2 then return end

    local in_market, online = self:isMarketHours(ctx), self:hasWifi()
    local today_str, cur_min = os.date("%Y-%m-%d"), os.date("%Y-%m-%d %H:%M")

    if not online then
        ctx.net_failed = true
        if ctx.current_mode ~= "year_cal" and ctx.current_mode ~= "month_cal" then
            self:showYearCalendar(ctx, "full", false); return
        end
    end

    if ctx.last_in_market == true and not in_market then
        ctx.last_in_market, ctx.manual_override = false, false
        self:showYearCalendar(ctx, "full", false); return
    end
    ctx.last_in_market = in_market

    if in_market and online then
        if not ctx.manual_override and ctx.current_mode ~= "stock" and (not ctx.net_failed or os.time() >= (ctx.net_retry_after or 0)) then
            if self:showDashboard(ctx, false, "full", true, false) then return end
        end
    elseif not ctx.manual_override and ctx.current_mode ~= "year_cal" and ctx.current_mode ~= "month_cal" then
        self:showYearCalendar(ctx, "full", false); return
    end

    if ctx.current_mode == "year_cal" then
        if ctx.cal_rendered_date ~= today_str then self:showYearCalendar(ctx, "full", false)
        elseif ctx.rendered_min_key ~= cur_min then self:showYearCalendar(ctx, "ui", true) end
    elseif ctx.current_mode == "month_cal" and ctx.focus_year and ctx.focus_month then
        if ctx.rendered_min_key ~= cur_min then self:showThreeMonthCalendar(ctx, ctx.focus_year, ctx.focus_month, "ui", true) end
    elseif ctx.current_mode == "stock" and ctx.rendered_min_key ~= cur_min then
        self:showDashboard(ctx, nil, "ui", false, true)
    end
end


return App
