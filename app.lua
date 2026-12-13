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
local InputDialog = require("ui/widget/inputdialog")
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

-- 第一格固定台股大盤不變，其餘 3 格可在 Kindle 設定面板自訂（預設 2 格雙分割，可切為 4 格四分割）
local FIXED_TWII = { code = "^TWII", name = "加權指數" }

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

local DEFAULT_PREFS = {
    style_mode          = "high_contrast", -- "high_contrast" | "pure_black" | "classic"
    cal_font_size       = 19,              -- 17 ~ 23
    three_focus_size    = 23,              -- 三月視圖焦點月字級
    three_other_size    = 20,              -- 三月視圖其他兩月字級
    cal_bold            = true,            -- true | false
    wknd_fg_hex         = 0x00,            -- 週末字色深淺 (0x00 純黑 ~ 0xAA 灰)
    wknd_bg_hex         = 0xDD,            -- 週末格底色 (0xFF 無 ~ 0x99 深；Voyage 只有 16 階灰，用 0x11 的倍數)
    stock_layout        = "dual",          -- "dual" (雙分割) | "quad" (四分割)
    custom_slots        = { "0050.TW", "2330.TW", "AAPL" }, -- 第 2~4 格（台股大盤第 1 格固定不動）
    stock_refresh_min   = 5,               -- 1, 3, 5, 10, 15 分鐘
    weather_refresh_min = 30,              -- 15, 30, 60, 120 分鐘
    fl_auto_off_sec     = 30,              -- 0(不自動關), 15, 30, 60 秒
    fl_touch_level      = 10,              -- 4, 8, 10, 14, 18
    font_face           = "cfont",         -- cfont / ffont / tfont / infofont / koreader/fonts 內的檔名
    text_scale          = 100,             -- 全域文字大小 % (90 ~ 120)
    show_wd_header      = true,            -- 三月視圖星期列
    year_wd_header      = false,           -- 年曆(12 個月)視圖星期列
    wd_style            = "zh",            -- "zh" 日一二三… | "en" SMTWTFS
    touch_log           = true,            -- 觸控除錯記錄 (touch.log，確認沒問題可關)
    page_keys           = true,            -- 實體翻頁鍵：年曆切年、三月視圖切月
    nav_return_sec      = 60,              -- 切到別的年/月後，多久沒動自動回到今天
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

local COLOR_FILL_UP  = Blitbuffer.COLOR_GRAY_D or Blitbuffer.COLOR_LIGHT_GRAY or Blitbuffer.COLOR_GRAY
local COLOR_FILL_DN  = Blitbuffer.COLOR_GRAY_9 or Blitbuffer.COLOR_GRAY
local COLOR_BASELINE = Blitbuffer.COLOR_GRAY_5 or Blitbuffer.COLOR_DARK_GRAY or Blitbuffer.COLOR_BLACK

local WDAY_ZH = { "日", "一", "二", "三", "四", "五", "六" }

local STYLE_OPTIONS = { "high_contrast", "pure_black", "classic" }
local STYLE_LABELS = {
    high_contrast = "極限粗黑+自訂底",
    pure_black    = "純黑框線(零灰字)",
    classic       = "原始灰字",
}
local FONT_SIZE_OPTIONS    = { 17, 18, 19, 20, 21, 22 }
local THREE_FOCUS_OPTIONS  = { 20, 22, 23, 24, 26 }
local THREE_OTHER_OPTIONS  = { 18, 19, 20, 22, 24 }
local WKND_FG_OPTIONS      = { 0x00, 0x33, 0x55 }
local WKND_BG_OPTIONS      = { 0xFF, 0xDD, 0xCC, 0xBB, 0xAA, 0x99 }
local STOCK_MIN_OPTIONS    = { 1, 3, 5, 10, 15 }
local WEATHER_MIN_OPTIONS  = { 15, 30, 60, 120 }
local FL_SEC_OPTIONS       = { 0, 15, 30, 60 }
local FL_LEVEL_OPTIONS     = { 4, 8, 10, 14, 18 }

local SCALE_OPTIONS     = { 90, 100, 110, 120 }
local NAV_RETURN_OPTIONS = { 30, 60, 120, 300 }

-- Voyage 的 PagePress 鍵：下鍵(Fwd)=往後，上鍵(Back)=往前，左右兩側都收
local function pageKeyEvents()
    return {
        PageNext = { { "RPgFwd" }, { "LPgFwd" } },
        PagePrev = { { "RPgBack" }, { "LPgBack" } },
    }
end
local WD_STYLE_OPTIONS  = { "zh", "en" }
local WD_STYLE_LABELS   = { zh = "日一二", en = "SMTWTFS" }
local WDAY_EN           = { "S", "M", "T", "W", "T", "F", "S" }
local FONT_LABELS       = { cfont = "預設", ffont = "襯線", tfont = "粗標題", infofont = "資訊" }
local STYLE_SHORT       = { high_contrast = "粗黑+底色", pure_black = "純黑框", classic = "灰字" }
local WKND_BG_NAMES     = { [0xFF] = "無", [0xDD] = "淺", [0xCC] = "中淺", [0xBB] = "中", [0xAA] = "中深", [0x99] = "深" }
local WKND_FG_NAMES     = { [0x00] = "純黑", [0x33] = "深灰", [0x55] = "灰" }

-- 全域字體 / 字級：所有 getFace(size) 都會套用 prefs.font_face 與 prefs.text_scale
local FACE_NAME, SIZE_SCALE = "cfont", 1.0
local function getFace(size)
    local sz = math.max(8, math.floor((size or 19) * SIZE_SCALE + 0.5))
    if FACE_NAME ~= "cfont" then
        local ok, face = pcall(Font.getFace, Font, FACE_NAME, sz)
        if ok and face then return face end
    end
    return Font:getFace("cfont", sz)
end

local FONT_OPTIONS_CACHE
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

local ok_socket, socket = pcall(require, "socket")
local function nowTs()
    if ok_socket and socket and socket.gettime then return socket.gettime() end
    return os.time()
end

-- 觸控除錯記錄：每次手勢、被擋原因、面板顯示/關閉都會寫進 touch.log (上限約 40KB)
local TOUCH_LOG = PLUGIN_DIR .. "touch.log"
local function touchLog(ctx, ...)
    local first = ...
    if first ~= "ERROR" and ctx and ctx.prefs and ctx.prefs.touch_log == false then return end
    local parts = {}
    for _, v in ipairs({ ... }) do parts[#parts + 1] = tostring(v) end
    pcall(function()
        local f = io.open(TOUCH_LOG, "a")
        if not f then return end
        local size = f:seek("end") or 0
        if size > 40000 then
            f:close()
            f = io.open(TOUCH_LOG, "w")
            if not f then return end
        end
        f:write(string.format("%s.%03d %s\n", os.date("%H:%M:%S"), math.floor((nowTs() % 1) * 1000), table.concat(parts, " ")))
        f:close()
    end)
end

local function gray8(val)
    local v = math.max(0, math.min(255, math.floor(val or 0)))
    if Blitbuffer.Color8 then
        local ok8, c8 = pcall(Blitbuffer.Color8, v)
        if ok8 and c8 then return c8 end
    end
    if Blitbuffer.gray8 then
        local ok, c = pcall(Blitbuffer.gray8, v)
        if ok and c then return c end
    end
    if Blitbuffer.COLOR_GRAY_E and v >= 0xE5 then return Blitbuffer.COLOR_GRAY_E end
    if Blitbuffer.COLOR_GRAY_D and v >= 0xD0 then return Blitbuffer.COLOR_GRAY_D end
    if Blitbuffer.COLOR_GRAY_9 and v >= 0x90 then return Blitbuffer.COLOR_GRAY_9 end
    if Blitbuffer.COLOR_GRAY_5 and v >= 0x50 then return Blitbuffer.COLOR_GRAY_5 end
    if v <= 0x20 then return Blitbuffer.COLOR_BLACK end
    return Blitbuffer.COLOR_WHITE
end

local function formatHexByte(val)
    return string.format("0x%02X", math.max(0, math.min(255, math.floor(val or 0))))
end

local function normalizeSymbol(raw)
    if type(raw) ~= "string" then return nil end
    local s = raw:gsub("^%s+", ""):gsub("%s+$", ""):upper()
    if s == "" then return nil end
    if s == "^TWII" or s == "TWII" or s == "TAIEX" or s == "大盤" then
        return "^TWII", "加權指數"
    end
    if s:match("^%d%d%d%d[A-Z]?$") then
        return s .. ".TW", s
    end
    return s, s:gsub("%.TW$", "")
end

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
    local chars = {}
    for ch in desc:gmatch("[%z\1-\127\194-\244][\128-\191]*") do
        table.insert(chars, ch)
        if #chars >= 3 then break end
    end
    return table.concat(chars)
end

-- 統一從手勢事件物件取出螢幕座標 (支援單層或巢狀 pos/start_pos)
local function extractTouchPos(arg, ges)
    local candidates = { ges, arg }
    for _, ev in ipairs(candidates) do
        if type(ev) == "table" then
            if type(ev.pos) == "table" and ev.pos.x and ev.pos.y then
                return ev.pos.x, ev.pos.y
            end
            if type(ev.start_pos) == "table" and ev.start_pos.x and ev.start_pos.y then
                return ev.start_pos.x, ev.start_pos.y
            end
            if ev.x and ev.y then
                return ev.x, ev.y
            end
        end
    end
    return nil, nil
end

function App:applyTextPrefs(prefs)
    FACE_NAME  = prefs.font_face or "cfont"
    SIZE_SCALE = (tonumber(prefs.text_scale) or 100) / 100
end

function App:loadPrefs(ctx)
    if ctx.prefs then return ctx.prefs end
    local prefs = {}
    for k, v in pairs(DEFAULT_PREFS) do
        if type(v) == "table" then
            prefs[k] = { v[1], v[2], v[3] }
        else
            prefs[k] = v
        end
    end
    local f = io.open(PREFS_PATH, "r")
    if f then
        local content = f:read("*a")
        f:close()
        if content and content ~= "" then
            local ok, decoded = pcall(json.decode, content)
            if ok and type(decoded) == "table" then
                for k, default_v in pairs(DEFAULT_PREFS) do
                    if type(default_v) == "table" and type(decoded[k]) == "table" then
                        prefs[k] = {
                            decoded[k][1] or default_v[1],
                            decoded[k][2] or default_v[2],
                            decoded[k][3] or default_v[3],
                        }
                    elseif type(decoded[k]) == type(default_v) then
                        prefs[k] = decoded[k]
                    end
                end
            end
        end
    end
    if prefs.wknd_bg_hex == 0xEE then prefs.wknd_bg_hex = DEFAULT_PREFS.wknd_bg_hex end -- 舊預設幾乎等於白色
    self:applyTextPrefs(prefs)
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

function App:getActiveStocks(ctx)
    local prefs = self:loadPrefs(ctx)
    local slots = prefs.custom_slots or DEFAULT_PREFS.custom_slots
    local list = {
        { code = FIXED_TWII.code, name = FIXED_TWII.name, locked = true },
    }
    local count = (prefs.stock_layout == "quad") and 3 or 1
    for i = 1, count do
        local sym, disp = normalizeSymbol(slots[i] or DEFAULT_PREFS.custom_slots[i])
        if sym then
            table.insert(list, { code = sym, name = disp, locked = false })
        end
    end
    return list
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
                face = getFace(19),
                bold = true,
            },
        },
    }

    local center_text = string.format("%02d/%02d(%s) %s | %s", now.month, now.day, wday_str, time_str, weather_str)
    if ctx.current_mode == "year_cal" and ctx.year_view and ctx.year_view ~= now.year then
        center_text = string.format("【%d 年】 ", ctx.year_view) .. center_text
    end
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
                face = getFace(19),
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
                face = getFace(19),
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
    if ctx.settings_idle then
        UIManager:unschedule(ctx.settings_idle)
        ctx.settings_idle = nil
    end
    if ctx.settings_dialog then
        local d = ctx.settings_dialog
        ctx.settings_dialog = nil
        ctx.settings_closed_at = nowTs()
        UIManager:close(d)
    end
end

-- 面板收起後(完成 / 點外面 / 閒置)才一次重繪底圖，並清一次殘影
function App:onSettingsClosed(ctx)
    ctx.settings_dialog = nil
    ctx.settings_closed_at = nowTs()
    ctx.settings_opening_at = nil
    if ctx.settings_idle then
        UIManager:unschedule(ctx.settings_idle)
        ctx.settings_idle = nil
    end
    touchLog(ctx, "settings", "CLOSED dirty=" .. tostring(ctx.prefs_dirty))
    if ctx.prefs_dirty then
        local fetch = (ctx.prefs_need_fetch == true)
        ctx.prefs_dirty = false
        ctx.prefs_need_fetch = false
        self:savePrefs(ctx)
        if fetch then ctx.quote_cache = {} end
        self:redrawCurrentView(ctx, "full", fetch)
    end
end

function App:finishSettings(ctx)
    self:closeSettingsDialog(ctx)
    self:onSettingsClosed(ctx)
end

-- 所有觸控進入點先過這關：回傳 true 代表這次手勢要吞掉
--  1. 面板開啟中 / 正在開啟 / 剛關閉：不讓同一次觸控的 pan_release、hold_release 等穿透到底下的畫面
--  2. 0.45 秒內重複事件(tap + pan_release 同時到)只處理第一個
function App:swallowTouch(ctx, tag, arg, ges)
    local t = nowTs()
    local x, y = extractTouchPos(arg, ges)
    local gname = (type(ges) == "table" and ges.ges) or "?"
    local reason
    if ctx.settings_dialog then
        if ctx.settings_opened_at and (t - ctx.settings_opened_at) > 60 then
            ctx.settings_dialog = nil -- 安全閥：面板意外殘留超過 60 秒就放行
        else
            reason = "dialog-open"
        end
    end
    if not reason and ctx.settings_opening_at and (t - ctx.settings_opening_at) < 1.5 then
        reason = "opening"
    end
    if not reason and ctx.settings_editing then reason = "editing-slot" end
    if not reason and (t - (ctx.settings_closed_at or 0)) < 0.8 then reason = "just-closed" end
    if not reason and (t - (ctx.last_touch_ts or 0)) < 0.45 then reason = "debounce" end
    if not reason then
        ctx.last_touch_ts = t
        if ctx.current_mode == "year_cal" or ctx.current_mode == "month_cal" then self:armNavReset(ctx) end
    end
    touchLog(ctx, tag, gname, tostring(x) .. "," .. tostring(y), reason or "PASS")
    return reason ~= nil
end

-- 延遲 0.3 秒再開面板，避開觸控放開瞬間的殘餘事件
function App:openSettingsDeferred(ctx)
    if ctx.settings_dialog then return end
    local t = nowTs()
    if ctx.settings_opening_at and (t - ctx.settings_opening_at) < 1.5 then return end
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

-- 切到其他年/月之後，一段時間沒動就自動回到今天
function App:armNavReset(ctx)
    if ctx.nav_reset_task then
        UIManager:unschedule(ctx.nav_reset_task)
        ctx.nav_reset_task = nil
    end
    local prefs = self:loadPrefs(ctx)
    local now = os.date("*t")
    local away = false
    if ctx.current_mode == "year_cal" then
        away = (ctx.year_view ~= nil and ctx.year_view ~= now.year)
    elseif ctx.current_mode == "month_cal" and ctx.focus_year then
        away = (ctx.focus_year ~= now.year or ctx.focus_month ~= now.month)
    end
    if not away then return end
    local app = self
    ctx.nav_reset_task = function()
        ctx.nav_reset_task = nil
        local ok, err = pcall(function()
            if ctx.settings_dialog or ctx.settings_editing then
                app:armNavReset(ctx)
                return
            end
            local n = os.date("*t")
            if ctx.current_mode == "year_cal" then
                ctx.year_view = nil
                app:showYearCalendar(ctx, "full", false)
            elseif ctx.current_mode == "month_cal" then
                app:showThreeMonthCalendar(ctx, n.year, n.month, "full", false)
            end
        end)
        if not ok then touchLog(ctx, "ERROR", "navReset", err) end
    end
    UIManager:scheduleIn(prefs.nav_return_sec or 60, ctx.nav_reset_task)
end

-- 實體翻頁鍵：年曆 = 前/後一年，三月視圖 = 前/後一個月
function App:onPageKey(ctx, dir)
    local prefs = self:loadPrefs(ctx)
    if prefs.page_keys == false then return true end
    if ctx.settings_dialog or ctx.settings_editing then return true end
    local t = nowTs()
    if (t - (ctx.last_key_ts or 0)) < 0.35 then return true end
    ctx.last_key_ts = t
    touchLog(ctx, "pagekey", dir, ctx.current_mode)
    self:wakeFrontlight(ctx)
    if ctx.current_mode == "year_cal" then
        local now = os.date("*t")
        local y = math.max(2000, math.min(2100, (ctx.year_view or now.year) + dir))
        ctx.year_view = (y ~= now.year) and y or nil
        self:showYearCalendar(ctx, "partial", false)
    elseif ctx.current_mode == "month_cal" and ctx.focus_year then
        local y, m = self:shiftMonth(ctx.focus_year, ctx.focus_month, dir)
        if y >= 2000 and y <= 2100 then
            self:showThreeMonthCalendar(ctx, y, m, "partial", false)
        end
    end
    self:resetIdleTimer(ctx)
    return true
end

-- 任何手勢/按鍵處理出錯都只寫進 touch.log，不會讓 KOReader 當掉
function App:guardView(ctx, view)
    local orig_key = view.onKeyPress
    if view.key_events and orig_key then
        view.onKeyPress = function(self_, key)
            pcall(function()
                touchLog(ctx, "key", tostring(key and key.key), tostring(key and key.modifiers))
            end)
            return orig_key(self_, key)
        end
    end
    local names = {}
    for k, f in pairs(view) do
        if type(k) == "string" and k:sub(1, 2) == "on" and type(f) == "function" then
            names[#names + 1] = k
        end
    end
    for _, k in ipairs(names) do
        local f = view[k]
        view[k] = function(...)
            local ok, res = pcall(f, ...)
            if ok then return res end
            touchLog(ctx, "ERROR", k, res)
            return true
        end
    end
end

function App:buildWeekdayRow(prefs, cell_w, wk_h, font_sz, c_wknd_fg, c_wknd_bg)
    local labels = (prefs.wd_style == "en") and WDAY_EN or WDAY_ZH
    local row = HorizontalGroup:new{ align = "center" }
    for i, wn in ipairs(labels) do
        local is_wknd = (i == 1 or i == 7)
        local wk_fg = (prefs.style_mode == "classic" and is_wknd) and Blitbuffer.COLOR_GRAY
            or ((prefs.style_mode == "high_contrast" and is_wknd) and c_wknd_fg or Blitbuffer.COLOR_BLACK)
        local wk_bg = (prefs.style_mode == "high_contrast" and is_wknd) and c_wknd_bg or Blitbuffer.COLOR_WHITE
        table.insert(row, FrameContainer:new{
            width = cell_w,
            height = wk_h,
            padding = 0,
            bordersize = 0,
            background = wk_bg,
            CenterContainer:new{
                dimen = { w = cell_w, h = wk_h },
                TextWidget:new{
                    text = wn,
                    face = getFace(font_sz),
                    bold = true,
                    fgcolor = wk_fg,
                },
            },
        })
    end
    return row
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

function App:promptEditSlot(ctx, slot_idx)
    local app = self
    local prefs = app:loadPrefs(ctx)
    prefs.custom_slots = prefs.custom_slots or { "0050.TW", "2330.TW", "AAPL" }
    local cur_val = prefs.custom_slots[slot_idx] or ""
    ctx.settings_editing = true

    local input_dlg
    input_dlg = InputDialog:new{
        title = string.format("自訂第 %d 格代號 (例: 2330、0056、TSM、AAPL)", slot_idx + 1),
        input = cur_val,
        buttons = {
            {
                {
                    text = "取消",
                    callback = function()
                        UIManager:close(input_dlg)
                        ctx.settings_editing = false
                        app:showSettingsDialog(ctx)
                    end,
                },
                {
                    text = "確定",
                    is_enter_default = true,
                    callback = function()
                        local raw = input_dlg:getInputText()
                        UIManager:close(input_dlg)
                        local sym = normalizeSymbol(raw)
                        if sym then
                            prefs.custom_slots[slot_idx] = sym
                            app:savePrefs(ctx)
                            ctx.quote_cache = {}
                        end
                        ctx.settings_editing = false
                        ctx.prefs_dirty = false
                        ctx.prefs_need_fetch = false
                        app:closeSettingsDialog(ctx)
                        app:redrawCurrentView(ctx, "full", true)
                        app:showSettingsDialog(ctx)
                    end,
                },
            },
        },
    }
    UIManager:show(input_dlg)
    if input_dlg.onShowKeyboard then
        input_dlg:onShowKeyboard()
    end
end

-- 點一下頂部中央(或長按頂部)開啟設定面板。分三頁：外觀 / 股票 / 系統。
-- 每次按鈕只重開面板，不重繪底圖(電子紙不再一直閃)；按「完成」或點面板外面才一次 full refresh 套用。
-- 25 秒沒操作會自動收起，收起後畫面上看不到任何設定痕跡。
function App:showSettingsDialog(ctx)
    local app = self
    app:wakeFrontlight(ctx)
    app:closeSettingsDialog(ctx)
    ctx.settings_opening_at = nowTs()
    touchLog(ctx, "showSettingsDialog", "page=" .. tostring(ctx.settings_page or 1))

    local ok, err = pcall(function()
        local prefs = app:loadPrefs(ctx)
        prefs.custom_slots = prefs.custom_slots or { "0050.TW", "2330.TW", "AAPL" }
        local page = ctx.settings_page or 1
        if page < 1 or page > 3 then page = 1 end

        local function reopen(mutator, need_fetch)
            mutator()
            ctx.prefs_dirty = true
            if need_fetch then ctx.prefs_need_fetch = true end
            app:applyTextPrefs(prefs)
            app:savePrefs(ctx)
            app:showSettingsDialog(ctx)
        end
        local function cyc(label, key, opts, fmt, need_fetch)
            local v = prefs[key]
            return {
                text = label .. "：" .. (fmt and fmt(v) or tostring(v)),
                callback = function()
                    reopen(function() prefs[key] = cycleOption(opts, prefs[key]) end, need_fetch)
                end,
            }
        end
        local function tog(label, key)
            return {
                text = label .. "：" .. (prefs[key] and "開" or "關"),
                callback = function()
                    reopen(function() prefs[key] = not prefs[key] end)
                end,
            }
        end
        local function tab(n, label)
            return {
                text = (page == n) and ("● " .. label) or label,
                callback = function()
                    ctx.settings_page = n
                    app:showSettingsDialog(ctx)
                end,
            }
        end
        local function slot_btn(i, label)
            return {
                text = label .. tostring(prefs.custom_slots[i]),
                callback = function()
                    app:closeSettingsDialog(ctx)
                    app:promptEditSlot(ctx, i)
                end,
            }
        end

        local pages = {}

        -- 第 1 頁：外觀
        pages[1] = {
            { cyc("風格", "style_mode", STYLE_OPTIONS, function(v) return STYLE_SHORT[v] or v end),
              tog("粗體", "cal_bold") },
            { cyc("字體", "font_face", getFontOptions(), function(v)
                  return FONT_LABELS[v] or (tostring(v):gsub("%.%w+$", "")):sub(1, 12)
              end),
              cyc("文字大小", "text_scale", SCALE_OPTIONS, function(v) return v .. "%" end) },
            { cyc("年曆字級", "cal_font_size", FONT_SIZE_OPTIONS),
              cyc("三月焦點字", "three_focus_size", THREE_FOCUS_OPTIONS) },
            { cyc("三月其他字", "three_other_size", THREE_OTHER_OPTIONS),
              cyc("星期樣式", "wd_style", WD_STYLE_OPTIONS, function(v) return WD_STYLE_LABELS[v] or v end) },
            { tog("三月星期列", "show_wd_header"),
              tog("年曆星期列", "year_wd_header") },
            { cyc("週末底色", "wknd_bg_hex", WKND_BG_OPTIONS, function(v) return WKND_BG_NAMES[v] or formatHexByte(v) end),
              cyc("週末字色", "wknd_fg_hex", WKND_FG_OPTIONS, function(v) return WKND_FG_NAMES[v] or formatHexByte(v) end) },
        }

        -- 第 2 頁：股票
        pages[2] = {
            { cyc("版面", "stock_layout", { "dual", "quad" },
                  function(v) return (v == "quad") and "四分割(4格)" or "雙分割(2格)" end, true),
              cyc("報價更新", "stock_refresh_min", STOCK_MIN_OPTIONS, function(v) return v .. "分" end) },
            { { text = "第1格: ^TWII (鎖定)", enabled = false, callback = function() end },
              slot_btn(1, "第2格: ") },
        }
        if prefs.stock_layout == "quad" then
            table.insert(pages[2], { slot_btn(2, "第3格: "), slot_btn(3, "第4格: ") })
        end

        -- 第 3 頁：系統
        pages[3] = {
            { cyc("天氣更新", "weather_refresh_min", WEATHER_MIN_OPTIONS, function(v) return v .. "分" end),
              {
                  text = "背光：" .. ((prefs.fl_auto_off_sec > 0) and (prefs.fl_auto_off_sec .. "秒關") or "手動"),
                  callback = function()
                      reopen(function()
                          prefs.fl_auto_off_sec = cycleOption(FL_SEC_OPTIONS, prefs.fl_auto_off_sec)
                          if prefs.fl_auto_off_sec == 0 then app:clearFrontlightTimer(ctx) end
                      end)
                  end,
              } },
            { {
                  text = "亮燈：" .. tostring(prefs.fl_touch_level),
                  callback = function()
                      reopen(function()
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
              tog("觸控記錄", "touch_log") },
            { cyc("回今天", "nav_return_sec", NAV_RETURN_OPTIONS, function(v) return v .. "秒" end),
              tog("翻頁鍵", "page_keys") },
            { {
                  text = "刷新天氣假日",
                  callback = function()
                      ctx.prefs_dirty = false
                      app:closeSettingsDialog(ctx)
                      local cur_y = os.date("*t").year
                      app:getWeatherText(ctx, true)
                      app:getYearHolidayTable(ctx, cur_y, true)
                      app:getYearHolidayTable(ctx, cur_y + 1, true)
                      app:redrawCurrentView(ctx, "full", false)
                  end,
              },
              {
                  text = "恢復預設",
                  callback = function()
                      reopen(function()
                          for k, v in pairs(DEFAULT_PREFS) do
                              if type(v) == "table" then
                                  prefs[k] = { v[1], v[2], v[3] }
                              else
                                  prefs[k] = v
                              end
                          end
                      end, true)
                  end,
              } },
        }

        local rows = { { tab(1, "外觀"), tab(2, "股票"), tab(3, "系統") } }
        for _, r in ipairs(pages[page]) do table.insert(rows, r) end
        table.insert(rows, { { text = "完成並套用", callback = function() app:finishSettings(ctx) end } })

        local dialog
        dialog = ButtonDialog:new{
            title = "設定 (自動保存)",
            title_align = "center",
            tap_close_callback = function()
                app:onSettingsClosed(ctx)
            end,
            buttons = rows,
        }

        -- 面板剛出現 0.9 秒內，忽略「點外面關閉」，避免同一次觸控的殘餘 tap 把它關掉
        local shown_at
        local orig_tap_close = dialog.onTapClose
        if orig_tap_close then
            dialog.onTapClose = function(self_, a, g)
                if shown_at and (nowTs() - shown_at) < 0.9 then
                    touchLog(ctx, "dialog.onTapClose", "IGNORED (too early)")
                    return true
                end
                touchLog(ctx, "dialog.onTapClose", "closing")
                return orig_tap_close(self_, a, g)
            end
        end

        ctx.settings_dialog = dialog
        UIManager:scheduleIn(0.05, function()
            if ctx.settings_dialog == dialog then
                shown_at = nowTs()
                ctx.settings_opened_at = shown_at
                ctx.settings_opening_at = nil
                local okshow, eshow = pcall(UIManager.show, UIManager, dialog)
                if not okshow then
                    ctx.settings_dialog = nil
                    touchLog(ctx, "ERROR", "show dialog", eshow)
                    return
                end
                touchLog(ctx, "dialog", "SHOWN page=" .. page)
                ctx.settings_idle = function()
                    ctx.settings_idle = nil
                    if ctx.settings_dialog == dialog then
                        touchLog(ctx, "dialog", "idle auto-close")
                        app:finishSettings(ctx)
                    end
                end
                UIManager:scheduleIn(25, ctx.settings_idle)
            end
        end)
    end)

    if not ok then
        ctx.settings_dialog = nil
        ctx.settings_opening_at = nil
        touchLog(ctx, "showSettingsDialog", "ERROR " .. tostring(err))
        UIManager:show(InfoMessage:new{
            text = "開啟設定失敗: " .. tostring(err),
            timeout = 4,
        })
    end
end

function App:fetchQuoteWithChart(ctx, item, force_fetch)
    local symbol = item.code
    local disp_name = item.name or symbol:gsub("%.TW$", "")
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
                    name = disp_name,
                    code = symbol,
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

function App:buildChartWidget(points, prev_close, chart_w, chart_h, compact)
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
        local pad_x = Screen:scaleBySize(compact and 4 or 8)
        local pad_y = Screen:scaleBySize(compact and 6 or 10)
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

        local dash = Screen:scaleBySize(compact and 6 or 8)
        local gap = Screen:scaleBySize(5)
        local line_h = Screen:scaleBySize(2)
        local dx = ox
        while dx < ox + w do
            local seg = math.min(dash, ox + w - dx)
            bb:paintRect(dx, prev_y, seg, line_h, COLOR_BASELINE)
            dx = dx + dash + gap
        end
        local tick_w = Screen:scaleBySize(compact and 4 or 6)
        local tick_h = Screen:scaleBySize(4)
        bb:paintRect(ox - tick_w, prev_y - 1, tick_w, tick_h, Blitbuffer.COLOR_BLACK)
        bb:paintRect(ox + w, prev_y - 1, tick_w, tick_h, Blitbuffer.COLOR_BLACK)

        if n >= 2 then
            local step_x = w / math.max(1, n - 1)
            local thick = Screen:scaleBySize(compact and 3 or 4)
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
            local dot = Screen:scaleBySize(compact and 6 or 8)
            local half = math.floor(dot / 2)
            bb:paintRect(last_x - half, last_y - half, dot, dot, Blitbuffer.COLOR_BLACK)
        end
    end
    return ChartWidget:new{}
end

function App:buildStockCard(item, quote, card_w, card_h, compact)
    local title_face  = getFace(compact and 18 or 23)
    local meta_face   = getFace(compact and 13 or 15)
    local price_face  = getFace(compact and 30 or 42)
    local change_face = getFace(compact and 16 or 22)

    local pad = Screen:scaleBySize(compact and 10 or 14)
    local inner_w = math.max(40, card_w - pad * 2)

    local label_str = item.locked and (item.name .. " [定]") or item.name
    local name_widget = TextWidget:new{
        text = label_str,
        face = title_face,
        bold = true,
        max_width = math.floor(inner_w * 0.48),
    }
    local meta_widget = TextWidget:new{
        text = string.format("昨%.1f 高%.1f 低%.1f", quote.prev, quote.high or quote.prev, quote.low or quote.prev),
        face = meta_face,
        bold = true,
        max_width = math.floor(inner_w * 0.50),
    }
    local h_gap = math.max(6, inner_w - name_widget:getSize().w - meta_widget:getSize().w)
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
        max_width = math.floor(inner_w * 0.52),
    }
    local change_badge = FrameContainer:new{
        padding = Screen:scaleBySize(compact and 4 or 6),
        bordersize = Screen:scaleBySize(2),
        color = Blitbuffer.COLOR_BLACK,
        background = quote.is_up and Blitbuffer.COLOR_BLACK or Blitbuffer.COLOR_WHITE,
        TextWidget:new{
            text = string.format("%s %s", quote.arrow, quote.change),
            face = change_face,
            bold = true,
            max_width = math.floor(inner_w * 0.42),
            fgcolor = quote.is_up and Blitbuffer.COLOR_WHITE or Blitbuffer.COLOR_BLACK,
        },
    }

    local gap = math.max(6, inner_w - price_widget:getSize().w - change_badge:getSize().w)
    local top_row = HorizontalGroup:new{
        align = "center",
        price_widget,
        HorizontalSpan:new{ width = gap },
        change_badge,
    }

    local used_h = header_row:getSize().h + top_row:getSize().h + Screen:scaleBySize(compact and 14 or 20)
    local chart_h = math.max(Screen:scaleBySize(compact and 65 or 105), card_h - pad * 2 - used_h)
    local chart_widget = self:buildChartWidget(quote.points, quote.prev, inner_w, chart_h, compact)

    local content = VerticalGroup:new{
        align = "left",
        header_row,
        VerticalSpan:new{ width = Screen:scaleBySize(compact and 3 or 4) },
        top_row,
        VerticalSpan:new{ width = Screen:scaleBySize(compact and 4 or 6) },
        chart_widget,
    }

    return FrameContainer:new{
        width = card_w,
        height = card_h,
        padding = pad,
        bordersize = Screen:scaleBySize(compact and 2 or 3),
        radius = Screen:scaleBySize(compact and 8 or 10),
        color = Blitbuffer.COLOR_BLACK,
        background = Blitbuffer.COLOR_WHITE,
        content,
    }
end

function App:closeView(ctx, is_manual, keep_timers)
    self:closeSettingsDialog(ctx)
    if not keep_timers then
        self:clearIdleTimer(ctx)
        if ctx.nav_reset_task then
            UIManager:unschedule(ctx.nav_reset_task)
            ctx.nav_reset_task = nil
        end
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

    local active_stocks = app:getActiveStocks(ctx)
    local quotes = {}
    local any_live_ok = false
    for i, item in ipairs(active_stocks) do
        local q, ok = app:fetchQuoteWithChart(ctx, item, do_fetch)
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
    local header_h = Screen:scaleBySize(48)
    local btn_w = Screen:scaleBySize(86)
    local grid_w = screen_w - pad_x * 2

    local updated_t = ctx.quote_updated_str or app:formatTime12(os.date("*t"))
    local footer = TextWidget:new{
        text = string.format("更新 %s | 虛線=昨收平盤 | 點畫面切年曆", updated_t),
        face = getFace(15),
        bold = true,
        max_width = grid_w - Screen:scaleBySize(8),
    }
    local footer_h = footer:getSize().h + Screen:scaleBySize(10)

    local main_group = VerticalGroup:new{ align = "center" }
    table.insert(main_group, app:buildTopBar(ctx, grid_w, header_h, btn_w, "年曆", "退出"))
    table.insert(main_group, VerticalSpan:new{ width = Screen:scaleBySize(6) })

    local is_quad = (prefs.stock_layout == "quad") and (#active_stocks >= 4)
    local avail_body_h = screen_h - pad_y * 2 - header_h - Screen:scaleBySize(6) - footer_h

    if is_quad then
        local col_gap = Screen:scaleBySize(8)
        local row_gap = Screen:scaleBySize(8)
        local card_w = math.floor((grid_w - col_gap) / 2)
        local card_h = math.floor((avail_body_h - row_gap) / 2)
        for r = 0, 1 do
            local row_grp = HorizontalGroup:new{ align = "center" }
            for c = 0, 1 do
                local idx = r * 2 + c + 1
                local item = active_stocks[idx]
                local quote = quotes[idx] or {
                    name = item.name, arrow = "-", is_up = true, price = "--", change = "--",
                    prev = 100, high = 100, low = 100, points = { 100, 100 },
                }
                table.insert(row_grp, app:buildStockCard(item, quote, card_w, card_h, true))
                if c == 0 then
                    table.insert(row_grp, HorizontalSpan:new{ width = col_gap })
                end
            end
            table.insert(main_group, row_grp)
            table.insert(main_group, VerticalSpan:new{ width = row_gap })
        end
    else
        local count = math.max(1, #active_stocks)
        local row_gap = Screen:scaleBySize(8)
        local card_w = grid_w
        local card_h = math.floor((avail_body_h - row_gap * count) / count)
        for i, item in ipairs(active_stocks) do
            local quote = quotes[i] or {
                name = item.name, arrow = "-", is_up = true, price = "--", change = "--",
                prev = 100, high = 100, low = 100, points = { 100, 100 },
            }
            table.insert(main_group, app:buildStockCard(item, quote, card_w, card_h, false))
            table.insert(main_group, VerticalSpan:new{ width = row_gap })
        end
    end

    table.insert(main_group, footer)

    local top_hit_bottom = pad_y + header_h + Screen:scaleBySize(44)
    local left_lim = pad_x + btn_w + Screen:scaleBySize(12)
    local right_lim = screen_w - pad_x - btn_w - Screen:scaleBySize(12)

    local view = InputContainer:new{
        dimen = Geom:new{ w = screen_w, h = screen_h },
        modal = false,
        covers_fullscreen = true,
        ges_events = {
            TapTopSettings = {
                GestureRange:new{
                    ges = "tap",
                    range = Geom:new{ x = left_lim, y = 0, w = math.max(40, right_lim - left_lim), h = top_hit_bottom },
                },
            },
            HoldTopSettings = {
                GestureRange:new{
                    ges = "hold",
                    range = Geom:new{ x = 0, y = 0, w = screen_w, h = top_hit_bottom + Screen:scaleBySize(16) },
                },
            },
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
    view.onTapTopSettings = function(_, arg, ges)
        if app:swallowTouch(ctx, "TapTop", arg, ges) then return true end
        app:openSettingsDeferred(ctx)
        return true
    end
    view.onHoldTopSettings = function(_, arg, ges)
        if app:swallowTouch(ctx, "HoldTop", arg, ges) then return true end
        app:openSettingsDeferred(ctx)
        return true
    end
    view.onTapToCalendar = function(_, arg, ges)
        if app:swallowTouch(ctx, "BodyStock", arg, ges) then return true end
        app:wakeFrontlight(ctx)
        local px, py = extractTouchPos(arg, ges)
        if px and py and py <= top_hit_bottom then
            if px >= right_lim then
                app:closeView(ctx, true, false)
                return true
            elseif px > left_lim then
                app:openSettingsDeferred(ctx)
                return true
            end
        end
        ctx.manual_override = true
        app:showYearCalendar(ctx, "full", false)
        return true
    end
    view.onPanToCalendar = view.onTapToCalendar

    app:guardView(ctx, view)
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

function App:buildDayCell(prefs, w, h, text_str, font_size, valid, is_today, is_rest_day, is_national_holiday)
    local style = prefs.style_mode or "high_contrast"
    local bg = Blitbuffer.COLOR_WHITE
    local fg = Blitbuffer.COLOR_BLACK
    local border = 0
    local b_color = Blitbuffer.COLOR_BLACK
    local c_wknd_bg = gray8(prefs.wknd_bg_hex or 0xEE)
    local c_wknd_fg = gray8(prefs.wknd_fg_hex or 0x00)

    if is_today then
        bg = Blitbuffer.COLOR_BLACK
        fg = Blitbuffer.COLOR_WHITE
    elseif valid and is_rest_day then
        if style == "high_contrast" then
            bg = c_wknd_bg
            fg = c_wknd_fg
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
                face = getFace(font_size),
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
    local year, cur_month, today = ctx.year_view or now.year, now.month, now.day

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
    local year_wk_h = prefs.year_wd_header and Screen:scaleBySize(16) or 0
    local day_cell_h = math.floor((block_h - title_h - year_wk_h) / 6)

    local main_group = VerticalGroup:new{ align = "left" }
    table.insert(main_group, app:buildTopBar(ctx, grid_w, header_h, btn_w, "看盤", "退出"))
    table.insert(main_group, VerticalSpan:new{ width = Screen:scaleBySize(6) })

    local month_rects = {}
    local date_font = prefs.cal_font_size or 19

    for r = 0, 3 do
        local m_row = HorizontalGroup:new{ align = "top" }
        for c = 0, 2 do
            local m = r * 3 + c + 1
            local is_cur_m = (year == now.year and m == cur_month)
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
                    face = getFace(22),
                    bold = true,
                    fgcolor = is_cur_m and Blitbuffer.COLOR_WHITE or Blitbuffer.COLOR_BLACK,
                },
            }
            table.insert(m_box, m_title)

            if prefs.year_wd_header then
                table.insert(m_box, app:buildWeekdayRow(prefs, day_cell_w, year_wk_h, 13,
                    gray8(prefs.wknd_fg_hex or 0x00), gray8(prefs.wknd_bg_hex or 0xFF)))
            end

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

    local top_hit_bottom = pad_y + header_h + Screen:scaleBySize(44)
    local left_lim = pad_x + btn_w + Screen:scaleBySize(12)
    local right_lim = screen_w - pad_x - btn_w - Screen:scaleBySize(12)

    local view = InputContainer:new{
        key_events = pageKeyEvents(),
        dimen = Geom:new{ w = screen_w, h = screen_h },
        modal = false,
        covers_fullscreen = true,
        ges_events = {
            TapTopSettings = {
                GestureRange:new{
                    ges = "tap",
                    range = Geom:new{ x = left_lim, y = 0, w = math.max(40, right_lim - left_lim), h = top_hit_bottom },
                },
            },
            HoldTopSettings = {
                GestureRange:new{
                    ges = "hold",
                    range = Geom:new{ x = 0, y = 0, w = screen_w, h = top_hit_bottom + Screen:scaleBySize(16) },
                },
            },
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

    view.onTapTopSettings = function(_, arg, ges)
        if app:swallowTouch(ctx, "TapTop", arg, ges) then return true end
        app:openSettingsDeferred(ctx)
        return true
    end
    view.onHoldTopSettings = function(_, arg, ges)
        if app:swallowTouch(ctx, "HoldTop", arg, ges) then return true end
        app:openSettingsDeferred(ctx)
        return true
    end
    view.onTapYear = function(_, arg, ges)
        if app:swallowTouch(ctx, "BodyYear", arg, ges) then return true end
        app:wakeFrontlight(ctx)
        local px, py = extractTouchPos(arg, ges)
        if px and py then
            if py <= top_hit_bottom then
                if px <= left_lim then
                    app:showDashboard(ctx, true, "full", true, false)
                    return true
                elseif px >= right_lim then
                    app:closeView(ctx, true, false)
                    return true
                else
                    app:openSettingsDeferred(ctx)
                    return true
                end
            end
            for _, mr in ipairs(month_rects) do
                if px >= mr.x and px <= (mr.x + mr.w) and py >= mr.y and py <= (mr.y + mr.h) then
                    app:showThreeMonthCalendar(ctx, year, mr.month, "full", false)
                    return true
                end
            end
        end
        app:resetIdleTimer(ctx)
        return true
    end
    view.onPanYear = view.onTapYear
    view.onPageNext = function() return app:onPageKey(ctx, 1) end
    view.onPagePrev = function() return app:onPageKey(ctx, -1) end

    app:guardView(ctx, view)
    ctx.screen_widget = view
    UIManager:show(ctx.screen_widget, refresh_type or "full")
    app:ensureFrontlightOffIfIdle(ctx)
    if not is_clock_tick then
        app:resetIdleTimer(ctx)
        app:armNavReset(ctx)
    end
end

function App:showThreeMonthCalendar(ctx, focus_year, focus_month, refresh_type, is_clock_tick)
    local app = self
    local prefs = app:loadPrefs(ctx)
    app:closeView(ctx, false, is_clock_tick)
    app:setKeepAwake(ctx, true)
    ctx.current_mode = "month_cal"
    ctx.focus_year = focus_year
    ctx.focus_month = focus_month
    ctx.year_view = (focus_year ~= os.date("*t").year) and focus_year or nil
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

    local focus_sz = prefs.three_focus_size or 23
    local other_sz = prefs.three_other_size or 20
    local c_wknd_bg = gray8(prefs.wknd_bg_hex or 0xEE)
    local c_wknd_fg = gray8(prefs.wknd_fg_hex or 0x00)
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
        local wk_h = (prefs.show_wd_header ~= false) and Screen:scaleBySize(22) or 0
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
                    face = getFace(19),
                    bold = true,
                    max_width = cell_w * 7 - Screen:scaleBySize(10),
                    fgcolor = is_focus and Blitbuffer.COLOR_WHITE or Blitbuffer.COLOR_BLACK,
                },
            },
        }
        table.insert(m_box, m_title)

        if prefs.show_wd_header ~= false then
            table.insert(m_box, app:buildWeekdayRow(prefs, cell_w, wk_h, 16, c_wknd_fg, c_wknd_bg))
        end

        local d_font = is_focus and focus_sz or other_sz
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

    local top_hit_bottom = pad_y + header_h + Screen:scaleBySize(44)
    local left_lim = pad_x + btn_w + Screen:scaleBySize(12)
    local right_lim = screen_w - pad_x - btn_w - Screen:scaleBySize(12)

    local view = InputContainer:new{
        key_events = pageKeyEvents(),
        dimen = Geom:new{ w = screen_w, h = screen_h },
        modal = false,
        covers_fullscreen = true,
        ges_events = {
            TapTopSettings = {
                GestureRange:new{
                    ges = "tap",
                    range = Geom:new{ x = left_lim, y = 0, w = math.max(40, right_lim - left_lim), h = top_hit_bottom },
                },
            },
            HoldTopSettings = {
                GestureRange:new{
                    ges = "hold",
                    range = Geom:new{ x = 0, y = 0, w = screen_w, h = top_hit_bottom + Screen:scaleBySize(16) },
                },
            },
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

    view.onTapTopSettings = function(_, arg, ges)
        if app:swallowTouch(ctx, "TapTop", arg, ges) then return true end
        app:openSettingsDeferred(ctx)
        return true
    end
    view.onHoldTopSettings = function(_, arg, ges)
        if app:swallowTouch(ctx, "HoldTop", arg, ges) then return true end
        app:openSettingsDeferred(ctx)
        return true
    end
    view.onTapThreeMonth = function(_, arg, ges)
        if app:swallowTouch(ctx, "BodyThree", arg, ges) then return true end
        app:wakeFrontlight(ctx)
        local px, py = extractTouchPos(arg, ges)
        if px and py and py <= top_hit_bottom then
            if px <= left_lim then
                app:showDashboard(ctx, true, "full", true, false)
                return true
            elseif px > left_lim and px < right_lim then
                app:openSettingsDeferred(ctx)
                return true
            end
        end
        app:showYearCalendar(ctx, "full", false)
        return true
    end
    view.onPanThreeMonth = view.onTapThreeMonth
    view.onPageNext = function() return app:onPageKey(ctx, 1) end
    view.onPagePrev = function() return app:onPageKey(ctx, -1) end

    app:guardView(ctx, view)
    ctx.screen_widget = view
    UIManager:show(ctx.screen_widget, refresh_type or "full")
    app:ensureFrontlightOffIfIdle(ctx)
    if not is_clock_tick then
        app:resetIdleTimer(ctx)
        app:armNavReset(ctx)
    end
end

function App:onTick(ctx)
    if ctx.settings_dialog or ctx.settings_editing then return end
    if ctx.settings_opening_at and (nowTs() - ctx.settings_opening_at) < 2 then return end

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
