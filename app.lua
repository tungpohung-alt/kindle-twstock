-- twstock.koplugin | v1.11.5 (Kindle Voyage / KOReader 大時鐘＋多格看盤＋雲端設定版)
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
local ok_su, socketutil = pcall(require, "socketutil")
if not ok_su then socketutil = nil end

pcall(function() https.TIMEOUT = 4 end)

local App = {}
local APP_VERSION = "v1.11.5"

-- 原子寫檔：先寫 .tmp 再 rename 覆蓋；keep_bak=true 時保留上一版為 .bak
function App.atomicWrite(path, data, keep_bak)
    local tmp = path .. ".tmp"
    local f = io.open(tmp, "w")
    if not f then return false end
    local okw = f:write(data)
    f:close()
    if not okw then os.remove(tmp); return false end
    if keep_bak then
        local old = io.open(path, "r")
        if old then
            local prev = old:read("*a")
            old:close()
            if prev and prev ~= "" then
                local b = io.open(path .. ".bak", "w")
                if b then b:write(prev); b:close() end
            end
        end
    end
    -- FAT 類檔案系統 rename 覆寫若失敗，先移除舊檔再試一次
    if not os.rename(tmp, path) then
        os.remove(path)
        if not os.rename(tmp, path) then
            os.remove(tmp)
            return false
        end
    end
    return true
end

-- 供 index.html 同步解析的核心排程與常數（維持變數名稱格式）
local OPEN_HOUR, OPEN_MIN   = 9, 0
local CLOSE_HOUR, CLOSE_MIN = 13, 30
local WEEKDAYS_ONLY         = true
local IDLE_RETURN_SECONDS   = 120

local FIXED_TWII = { code = "^TWII", name = "加權指數" }
local DEFAULT_SLOTS = {
    "0050.TW", "2330.TW", "2317.TW", "2454.TW", "2881.TW", "2882.TW",
    "0056.TW", "00878.TW", "2308.TW", "TSM", "AAPL",
}

local WEATHER_LAT        = 22.6273
local WEATHER_LON        = 120.3125
local KEEP_AWAKE_FOREVER = true
local PLUGIN_DIR         = "/mnt/us/koreader/plugins/twstock.koplugin/"
local PREFS_PATH         = PLUGIN_DIR .. "user_prefs.json"
local CLOUD_SIG_PATH     = PLUGIN_DIR .. "cloud_config_applied.txt"
local TOUCH_LOG          = PLUGIN_DIR .. "touch.log"
local ERROR_LOG          = PLUGIN_DIR .. "last_error.txt"
local RAW_CONFIG_URL     = "https://raw.githubusercontent.com/tungpohung-alt/kindle-twstock/main/config.json"

local DEFAULT_PREFS = {
    -- 日曆版面與類小米大數字時鐘
    cal_layout              = "year_12",       -- "year_12" | "months_9" | "months_6" | "months_3"
    cal_range_mode          = "relative",      -- "relative" | "fixed"
    cal_start_offset        = -2,              -- -11 ~ +6
    cal_fixed_start_month   = 1,               -- 1 ~ 12
    clock_style             = "horizontal",    -- "horizontal"(左右橫排) | "stacked"(上下直排)
    clock_pos               = "top",           -- "top" | "middle" | "bottom"
    clock_height_pct        = 0,               -- 0(自動:9月26%/半年42%/3月60%) | 15 ~ 75
    clock_fill_pct          = 100,             -- 40 ~ 110 (100=撐滿)
    clock_y_offset          = -15,             -- -50(最上) ~ 0(中) ~ +50(最下)
    clock_colon_y           = 0,               -- -20 ~ +20 (冒號 : 上下微調，每格 1%)
    clock_tight             = true,            -- 緊湊字距讓數字更大
    clock_24h               = true,            -- true(24h) | false(12h)
    clock_date_pos          = "bl",            -- "tl"|"tr"|"tc"|"bl"|"br"|"bc"|"off"
    clock_wx_pos            = "br",            -- "tl"|"tr"|"tc"|"bl"|"br"|"bc"|"off"
    clock_sub_size          = 18,              -- 14 ~ 24
    clock_divider           = true,            -- 時鐘與日曆分隔線
    top_bar_overlay         = true,            -- 大時鐘在上時，頂部按鈕浮動省位
    top_show_battery        = true,            -- 右上角顯示電量 %
    settings_auto_close_sec = 0,               -- 0(不自動關) | 60 | 180 | 300
    -- 日曆視覺
    style_mode              = "high_contrast",
    cal_font_size           = 19,
    three_focus_size        = 23,
    three_other_size        = 20,
    cal_bold                = true,
    wknd_fg_hex             = 0x00,
    wknd_bg_hex             = 0xDD,
    font_face               = "cfont",
    text_scale              = 100,
    show_wd_header          = true,
    year_wd_header          = false,
    wd_style                = "zh",
    -- 頂部狀態列與天氣
    top_show_date           = true,
    top_show_wday           = true,
    top_show_time           = true,
    top_show_left           = true,
    top_show_exit           = false,
    top_font_size           = 19,
    top_align               = "true_center",
    top_show_loc            = false,
    wx_city                 = "高雄市",
    wx_dist                 = "苓雅區",
    wx_lat                  = 22.6273,
    wx_lon                  = 120.3125,
    wx_temp_mode            = "now",
    wx_show_sky             = true,
    wx_show_humidity        = false,
    wx_show_rain            = true,
    -- 看盤設定（支援 2/4/6/8/12 格與台灣券商純報價模式）
    stock_layout            = "dual",          -- "dual"|"quad"|"grid6"|"grid8"|"grid12"
    stock_show_chart        = "auto",          -- "auto"|"on"|"off"
    custom_slots            = {
        "0050.TW", "2330.TW", "2317.TW", "2454.TW", "2881.TW", "2882.TW",
        "0056.TW", "00878.TW", "2308.TW", "TSM", "AAPL",
    },
    stock_refresh_sec       = 15,
    stock_show_updated      = true,
    stock_show_hint         = true,
    chart_full_day          = true,
    chart_sym_y             = true,
    chart_show_yaxis        = true,
    chart_show_xaxis        = true,
    chart_show_grid         = true,
    chart_show_hl           = true,
    chart_hl_mode           = "smart",
    chart_show_vol          = true,
    -- 自訂排程與自動輪替
    sched_days              = "weekdays",
    sched_start             = "09:00",
    sched_end               = "13:30",
    sched_mode              = "stock",
    other_mode              = "year_cal",
    rotate_set              = "all",
    rotate_min              = 5,
    idle_return_sec         = 120,
    -- 系統、電子紙刷新與雲端設定同步
    weather_refresh_min     = 30,
    full_refresh_every      = 30,
    fl_auto_off_sec         = 30,
    fl_touch_level          = 10,
    touch_log               = false,
    page_keys               = true,
    nav_return_sec          = 60,
    cloud_config_auto       = true,
}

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

local STOCK_LAYOUT_GRID = {
    dual   = { cols = 1, rows = 2, total = 2 },
    quad   = { cols = 2, rows = 2, total = 4 },
    grid6  = { cols = 2, rows = 3, total = 6 },
    grid8  = { cols = 2, rows = 4, total = 8 },
    grid12 = { cols = 3, rows = 4, total = 12 },
}

local OPTS = {
    cal_layout              = { "year_12", "months_9", "months_6", "months_3" },
    cal_range_mode          = { "relative", "fixed" },
    clock_style             = { "horizontal", "stacked" },
    clock_pos               = { "top", "middle", "bottom" },
    clock_date_pos          = { "bl", "br", "tl", "tr", "tc", "bc", "off" },
    clock_wx_pos            = { "br", "bl", "tr", "tl", "bc", "tc", "off" },
    clock_sub_size          = { 14, 16, 18, 20, 22, 24 },
    settings_auto_close_sec = { 0, 60, 180, 300 },
    style_mode              = { "high_contrast", "pure_black", "classic" },
    cal_font_size           = { 17, 18, 19, 20, 21, 22 },
    top_font_size           = { 15, 17, 19, 21, 23, 25 },
    top_align               = { "true_center", "fill_center" },
    three_focus_size        = { 20, 22, 23, 24, 26 },
    three_other_size        = { 18, 19, 20, 22, 24 },
    wknd_fg_hex             = { 0x00, 0x33, 0x55 },
    wknd_bg_hex             = { 0xFF, 0xDD, 0xCC, 0xBB, 0xAA, 0x99 },
    wx_temp_mode            = { "now", "range", "both", "off" },
    stock_layout            = { "dual", "quad", "grid6", "grid8", "grid12" },
    stock_show_chart        = { "auto", "on", "off" },
    chart_hl_mode           = { "smart", "top", "bottom" },
    stock_refresh_sec       = { 10, 15, 20, 30, 60, 180, 300 },
    sched_days              = { "weekdays", "weekdays_all", "daily", "off" },
    sched_mode              = { "stock", "year_cal", "month_cal", "rotate" },
    other_mode              = { "year_cal", "month_cal", "stock", "rotate" },
    rotate_set              = { "all", "cal_only", "stock_year", "stock_month" },
    rotate_min              = { 1, 3, 5, 10, 15, 30, 60 },
    idle_return_sec         = { 0, 30, 60, 120, 300, 600 },
    weather_refresh_min     = { 15, 30, 60, 120 },
    full_refresh_every      = { 0, 30, 10, 5, 3, 1 },
    fl_auto_off_sec         = { 0, 15, 30, 60 },
    fl_touch_level          = { 4, 8, 10, 14, 18 },
    text_scale              = { 90, 100, 110, 120 },
    nav_return_sec          = { 30, 60, 120, 300 },
    wd_style                = { "zh", "en" },
}

local LABELS = {
    layout  = { year_12 = "整年12月", months_9 = "9月+時鐘", months_6 = "半年+時鐘", months_3 = "3月+大鐘" },
    clk_sty = { horizontal = "左右橫排", stacked = "上下直排" },
    clk_pos = { top = "上方", middle = "中間", bottom = "下方" },
    corner  = { tl = "左上", tr = "右上", tc = "上中", bl = "左下", br = "右下", bc = "下中", off = "關" },
    style   = { high_contrast = "粗黑+底色", pure_black = "純黑框", classic = "灰字" },
    wd      = { zh = "日一二", en = "SMTWTFS" },
    font    = { cfont = "預設", ffont = "襯線", tfont = "粗標題", infofont = "資訊" },
    wknd_bg = { [0xFF] = "無", [0xDD] = "淺", [0xCC] = "中淺", [0xBB] = "中", [0xAA] = "中深", [0x99] = "深" },
    wknd_fg = { [0x00] = "純黑", [0x33] = "深灰", [0x55] = "灰" },
    wx_temp = { now = "目前氣溫", range = "高低區間", both = "目前+區間", off = "關" },
    s_grid  = { dual = "2格", quad = "4格", grid6 = "6格", grid8 = "8格", grid12 = "12格" },
    s_chart = { auto = "自動(2/4開)", on = "全部開線圖", off = "純券商報價" },
    full_rf = { [1] = "每次全刷", [3] = "每3次", [5] = "每5次", [10] = "每10次", [30] = "每30次", [0] = "僅切頁全刷" },
    s_days  = { weekdays = "一~五(避假)", weekdays_all = "一~五(含假)", daily = "每天", off = "關閉時段" },
    s_mode  = { stock = "看盤", year_cal = "日曆", month_cal = "月曆", rotate = "自動輪替" },
    rot_set = { all = "看盤/年/月", cal_only = "年曆/月曆", stock_year = "看盤/年曆", stock_month = "看盤/月曆" },
    t_align = { true_center = "畫面正中", fill_center = "可用區置中" },
    hl_mode = { smart = "智慧避讓", top = "偏上方", bottom = "偏下方" },
    s_sec   = { [10] = "10秒", [15] = "15秒", [20] = "20秒", [30] = "30秒", [60] = "1分", [180] = "3分", [300] = "5分" },
}

local ROTATE_LISTS = {
    all         = { "stock", "year_cal", "month_cal" },
    cal_only    = { "year_cal", "month_cal" },
    stock_year  = { "stock", "year_cal" },
    stock_month = { "stock", "month_cal" },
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

local TW_LOCATIONS = {
    { city = "台北市", dists = {
        { "中正區", 25.0324, 121.5180 }, { "大同區", 25.0634, 121.5130 }, { "中山區", 25.0685, 121.5335 },
        { "松山區", 25.0599, 121.5575 }, { "大安區", 25.0267, 121.5435 }, { "萬華區", 25.0294, 121.4970 },
        { "信義區", 25.0306, 121.5718 }, { "士林區", 25.0928, 121.5246 }, { "北投區", 25.1319, 121.5015 },
        { "內湖區", 25.0830, 121.5900 }, { "南港區", 25.0546, 121.6070 }, { "文山區", 24.9896, 121.5702 },
    }},
    { city = "新北市", dists = {
        { "板橋區", 25.0119, 121.4638 }, { "三重區", 25.0615, 121.4881 }, { "中和區", 24.9994, 121.4988 },
        { "永和區", 25.0079, 121.5159 }, { "新莊區", 25.0359, 121.4328 }, { "新店區", 24.9675, 121.5416 },
        { "土城區", 24.9722, 121.4434 }, { "蘆洲區", 25.0849, 121.4644 }, { "汐止區", 25.0671, 121.6584 },
        { "樹林區", 24.9907, 121.4205 }, { "淡水區", 25.1695, 121.4408 }, { "林口區", 25.0775, 121.3916 },
    }},
    { city = "基隆市", dists = {
        { "仁愛區", 25.1283, 121.7419 }, { "中正區", 25.1469, 121.7662 }, { "信義區", 25.1301, 121.7652 },
        { "中山區", 25.1460, 121.7279 }, { "安樂區", 25.1340, 121.7160 }, { "七堵區", 25.0959, 121.7131 },
    }},
    { city = "桃園市", dists = {
        { "桃園區", 24.9936, 121.3010 }, { "中壢區", 24.9537, 121.2257 }, { "平鎮區", 24.9457, 121.2184 },
        { "八德區", 24.9288, 121.2846 }, { "楊梅區", 24.9078, 121.1458 }, { "蘆竹區", 25.0454, 121.2929 },
        { "龜山區", 24.9927, 121.3378 }, { "龍潭區", 24.8639, 121.2116 }, { "大溪區", 24.8807, 121.2869 },
    }},
    { city = "新竹市", dists = {
        { "東區", 24.8039, 120.9912 }, { "北區", 24.8153, 120.9554 }, { "香山區", 24.7695, 120.9277 },
    }},
    { city = "新竹縣", dists = {
        { "竹北市", 24.8397, 121.0040 }, { "竹東鎮", 24.7364, 121.0919 }, { "湖口鄉", 24.9036, 121.0436 },
        { "新豐鄉", 24.8994, 120.9850 }, { "關西鎮", 24.7927, 121.1774 }, { "新埔鎮", 24.8282, 121.0728 },
    }},
    { city = "苗栗縣", dists = {
        { "苗栗市", 24.5602, 120.8214 }, { "頭份市", 24.6879, 120.9125 }, { "竹南鎮", 24.6857, 120.8780 },
    }},
    { city = "台中市", dists = {
        { "中區", 24.1434, 120.6797 }, { "東區", 24.1367, 120.7034 }, { "南區", 24.1197, 120.6634 },
        { "西區", 24.1417, 120.6637 }, { "北區", 24.1604, 120.6806 }, { "北屯區", 24.1823, 120.7132 },
        { "西屯區", 24.1790, 120.6410 }, { "南屯區", 24.1383, 120.6401 }, { "太平區", 24.1264, 120.7185 },
        { "大里區", 24.0994, 120.6775 }, { "豐原區", 24.2520, 120.7229 }, { "沙鹿區", 24.2332, 120.5660 },
    }},
    { city = "彰化縣", dists = {
        { "彰化市", 24.0809, 120.5420 }, { "員林市", 23.9591, 120.5746 }, { "鹿港鎮", 24.0569, 120.4354 },
    }},
    { city = "南投縣", dists = {
        { "南投市", 23.9157, 120.6845 }, { "埔里鎮", 23.9663, 120.9694 }, { "草屯鎮", 23.9776, 120.6844 },
    }},
    { city = "雲林縣", dists = {
        { "斗六市", 23.7094, 120.5433 }, { "虎尾鎮", 23.7082, 120.4313 }, { "北港鎮", 23.5754, 120.3025 },
    }},
    { city = "嘉義市", dists = {
        { "東區", 23.4801, 120.4648 }, { "西區", 23.4801, 120.4339 },
    }},
    { city = "嘉義縣", dists = {
        { "太保市", 23.4590, 120.3328 }, { "朴子市", 23.4650, 120.2470 }, { "民雄鄉", 23.5515, 120.4285 },
    }},
    { city = "台南市", dists = {
        { "中西區", 22.9917, 120.1972 }, { "東區", 22.9804, 120.2241 }, { "南區", 22.9616, 120.1886 },
        { "北區", 23.0108, 120.2059 }, { "安平區", 22.9964, 120.1645 }, { "安南區", 23.0472, 120.1847 },
        { "永康區", 23.0260, 120.2570 }, { "善化區", 23.1322, 120.2966 }, { "新營區", 23.3102, 120.3167 },
    }},
    { city = "高雄市", dists = {
        { "苓雅區", 22.6273, 120.3125 }, { "前鎮區", 22.5880, 120.3177 }, { "三民區", 22.6468, 120.3121 },
        { "左營區", 22.6881, 120.2930 }, { "鼓山區", 22.6524, 120.2810 }, { "楠梓區", 22.7285, 120.3284 },
        { "鳳山區", 22.6273, 120.3581 }, { "小港區", 22.5653, 120.3541 }, { "新興區", 22.6311, 120.3065 },
        { "前金區", 22.6267, 120.2947 }, { "鹽埕區", 22.6247, 120.2830 }, { "仁武區", 22.7016, 120.3477 },
        { "岡山區", 22.7960, 120.2957 }, { "橋頭區", 22.7575, 120.3057 }, { "旗山區", 22.8884, 120.4816 },
    }},
    { city = "屏東縣", dists = {
        { "屏東市", 22.6714, 120.4879 }, { "潮州鎮", 22.5504, 120.5428 }, { "東港鎮", 22.4650, 120.4494 },
        { "恆春鎮", 22.0040, 120.7439 },
    }},
    { city = "宜蘭縣", dists = {
        { "宜蘭市", 24.7570, 121.7530 }, { "羅東鎮", 24.6770, 121.7669 }, { "礁溪鄉", 24.8234, 121.7668 },
    }},
    { city = "花蓮縣", dists = {
        { "花蓮市", 23.9872, 121.6015 }, { "吉安鄉", 23.9722, 121.5641 }, { "新城鄉", 24.0285, 121.6048 },
    }},
    { city = "台東縣", dists = {
        { "台東市", 22.7583, 121.1444 }, { "卑南鄉", 22.7860, 121.1217 }, { "鹿野鄉", 22.9125, 121.1355 },
    }},
    { city = "澎湖縣", dists = {
        { "馬公市", 23.5655, 119.5663 }, { "湖西鄉", 23.5833, 119.6596 },
    }},
    { city = "金門縣", dists = {
        { "金城鎮", 24.4325, 118.3186 }, { "金湖鎮", 24.4395, 118.4148 },
    }},
    { city = "連江縣", dists = {
        { "南竿鄉", 26.1573, 119.9365 }, { "北竿鄉", 26.2244, 119.9977 },
    }},
}

local function pageKeyEvents()
    return {
        PageNext = { { "RPgFwd" }, { "LPgFwd" } },
        PagePrev = { { "RPgBack" }, { "LPgBack" } },
    }
end

local FACE_NAME, SIZE_SCALE = "cfont", 1.0
local GRAY8_CACHE = {}
local FONT_OPTIONS_CACHE

local function nowTs()
    if ok_sock and socket and socket.gettime then
        return socket.gettime()
    end
    return os.time()
end

local function getFace(size)
    local sz = math.max(8, math.floor((size or 19) * SIZE_SCALE + 0.5))
    if FACE_NAME ~= "cfont" then
        local ok, face = pcall(Font.getFace, Font, FACE_NAME, sz)
        if ok and face then return face end
    end
    return Font:getFace("cfont", sz)
end

local function getFaceRaw(size)
    local sz = math.max(8, math.min(260, math.floor(size or 19)))
    if FACE_NAME ~= "cfont" then
        local ok, face = pcall(Font.getFace, Font, FACE_NAME, sz)
        if ok and face then return face end
    end
    local ok, face = pcall(Font.getFace, Font, "cfont", sz)
    if ok and face then return face end
    return Font:getFace("cfont", math.min(sz, 120))
end

-- 輕量實心/空白繪製元件（取代無子元件的 FrameContainer，避免 KOReader self[1]:getSize() 閃退）
local BlankBox = Widget:extend{ width = 0, height = 0, bg = nil }
function BlankBox:getSize()
    return Geom:new{ w = math.max(0, self.width or 0), h = math.max(0, self.height or 0) }
end
function BlankBox:paintTo(bb, x, y)
    if self.bg and (self.width or 0) > 0 and (self.height or 0) > 0 then
        bb:paintRect(x, y, self.width, self.height, self.bg)
    end
end

local DividerLine = Widget:extend{ width = 0, height = 4, thickness = 2 }
function DividerLine:getSize()
    return Geom:new{ w = math.max(0, self.width or 0), h = math.max(1, self.height or 4) }
end
function DividerLine:paintTo(bb, x, y)
    local w = self.width or 0
    local h = self.height or 4
    local t = self.thickness or 2
    if w > 0 and t > 0 then
        local ly = y + math.max(0, math.floor((h - t) / 2))
        bb:paintRect(x, ly, w, t, Blitbuffer.COLOR_BLACK)
    end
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
                    list[#list + 1] = line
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
    if cached then return cached end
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

local function urlEncode(str)
    if type(str) ~= "string" then return "" end
    return (str:gsub("([^%w%-_%.~])", function(c)
        return string.format("%%%02X", string.byte(c))
    end))
end

local function shortLocationLabel(prefs)
    local city = prefs.wx_city or ""
    local dist = prefs.wx_dist or ""
    if dist == "" then return city end
    if dist == "東區" or dist == "西區" or dist == "南區" or dist == "北區" or dist == "中區" then
        return city:gsub("市$", ""):gsub("縣$", "") .. dist
    end
    return dist
end

local function cycleOption(list, current)
    for i, v in ipairs(list) do
        if v == current then
            return list[(i % #list) + 1]
        end
    end
    return list[1]
end

local function tryParseHHMM(raw)
    if type(raw) ~= "string" then return nil end
    local s = raw:gsub("：", ":"):gsub("^%s+", ""):gsub("%s+$", "")
    local h, m = s:match("^(%d%d?):(%d%d)$")
    if not h then h, m = s:match("^(%d%d)(%d%d)$") end
    if h and m then
        local hn, mn = tonumber(h), tonumber(m)
        if hn and mn and hn >= 0 and hn <= 23 and mn >= 0 and mn <= 59 then
            return hn, mn, string.format("%02d:%02d", hn, mn)
        end
    end
    return nil
end

local function parseHHMM(raw, fb_h, fb_m)
    local hn, mn, norm = tryParseHHMM(raw)
    if hn then return hn, mn, norm end
    local dh, dm = fb_h or 9, fb_m or 0
    return dh, dm, string.format("%02d:%02d", dh, dm)
end

local function normalizeSymbol(raw)
    if type(raw) ~= "string" then return nil end
    local s = raw:gsub("^%s+", ""):gsub("%s+$", ""):upper()
    if s == "" then return nil end
    if s == "^TWII" or s == "TWII" or s == "TAIEX" or s == "大盤" then
        return "^TWII", "加權指數"
    end
    -- 4~5 位數字 + 選填英文字尾（0050、2330、00878、00919、00981A、00400A 等）
    if s:match("^%d%d%d%d%d?[A-Z]?$") then
        return s .. ".TW", s
    end
    return s, (s:gsub("%.TWO?$", ""))
end

-- 上櫃股票在 Yahoo 為 .TWO；上市 .TW 查不到時用來做備援
local function otcAlt(sym)
    if type(sym) == "string" and sym:match("^%d+[A-Z]?%.TW$") then
        return sym .. "O"
    end
    return nil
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
    for i = 1, 2 do
        local ev = (i == 1) and ges or arg
        if type(ev) == "table" then
            if type(ev.pos) == "table" and ev.pos.x and ev.pos.y then return ev.pos.x, ev.pos.y end
            if type(ev.start_pos) == "table" and ev.start_pos.x and ev.start_pos.y then return ev.start_pos.x, ev.start_pos.y end
            if ev.x and ev.y then return ev.x, ev.y end
        end
    end
    return nil, nil
end

local function copySlots(src)
    local out = {}
    for i = 1, #DEFAULT_SLOTS do
        out[i] = (type(src) == "table" and type(src[i]) == "string" and src[i] ~= "") and src[i] or DEFAULT_SLOTS[i]
    end
    return out
end

-- 輕量 Log 機制（異常錯誤必寫入 last_error.txt；一般追蹤附開關與 40KB 上限）
local function writeErrorLog(tag, err)
    pcall(function()
        local f = io.open(ERROR_LOG, "a")
        if not f then return end
        if (f:seek("end") or 0) > 40000 then
            f:close()
            f = io.open(ERROR_LOG, "w")
            if not f then return end
        end
        f:write(string.format("%s [%s] %s: %s\n", os.date("%Y-%m-%d %H:%M:%S"), APP_VERSION, tostring(tag), tostring(err)))
        f:close()
    end)
end

local function touchLog(ctx, ...)
    local first = ...
    if first == "ERROR" then
        local _, tag, err = ...
        writeErrorLog(tag, err)
    elseif not (ctx and ctx.prefs and ctx.prefs.touch_log == true) then
        return
    end
    local parts = {}
    local n = select("#", ...)
    for i = 1, n do parts[i] = tostring(select(i, ...)) end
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

-- 雙重安全防護：捕捉內部排程/觸控異常，連續 3 次異常自動呼叫 main.lua 回滾穩定版
function App:safeRun(ctx, tag, fn)
    local ok, res = xpcall(fn, debug.traceback)
    if ok then
        if ctx then ctx._err_streak = 0 end
        return true, res
    end
    touchLog(ctx, "ERROR", tag, res)
    if ctx then
        ctx._err_streak = (ctx._err_streak or 0) + 1
        if ctx._err_streak >= 3 and type(ctx.rollbackToGood) == "function" then
            ctx._err_streak = 0
            pcall(ctx.rollbackToGood, ctx, tag .. ": " .. tostring(res))
        end
    end
    return false, res
end

function App:getBatteryText(prefs)
    if prefs.top_show_battery == false then return nil end
    local ok, cap = pcall(function()
        local pd = Device:getPowerDevice()
        if pd and pd.getCapacity then return pd:getCapacity() end
        return nil
    end)
    if ok and type(cap) == "number" then
        return string.format("%d%%", math.max(0, math.min(100, math.floor(cap + 0.5))))
    end
    return nil
end

function App:applyTextPrefs(prefs)
    FACE_NAME  = prefs.font_face or "cfont"
    SIZE_SCALE = (tonumber(prefs.text_scale) or 100) / 100
end

function App:mergePrefsTable(prefs, src)
    if type(src) ~= "table" then return 0 end
    local changed = 0
    for k, dv in pairs(DEFAULT_PREFS) do
        local v = src[k]
        if v ~= nil then
            if k == "custom_slots" and type(v) == "table" then
                prefs.custom_slots = copySlots(v)
                changed = changed + 1
            elseif type(v) == type(dv) then
                -- 字串型列舉欄位必須在 OPTS 選項內，避免雲端 config 打錯字造成異常
                local allowed = OPTS[k]
                if type(v) == "string" and allowed then
                    local hit = false
                    for _, a in ipairs(allowed) do
                        if a == v then hit = true; break end
                    end
                    if not hit then v = nil end
                end
                if v ~= nil then
                    prefs[k] = v
                    changed = changed + 1
                end
            end
        end
    end
    if src.cal_start_offset == nil and type(src.cal_roll_mode) == "string" then
        prefs.cal_range_mode = "relative"
        prefs.cal_start_offset = (src.cal_roll_mode == "prev2") and -2 or ((src.cal_roll_mode == "prev1") and -1 or 0)
    end
    if src.clock_fill_pct == nil and type(src.clock_scale) == "number" then
        prefs.clock_fill_pct = (src.clock_scale == 0) and 100 or math.max(50, math.min(105, src.clock_scale))
    end
    if prefs.wknd_bg_hex == 0xEE then prefs.wknd_bg_hex = DEFAULT_PREFS.wknd_bg_hex end
    local _, _, norm_s = parseHHMM(prefs.sched_start, OPEN_HOUR, OPEN_MIN)
    local _, _, norm_e = parseHHMM(prefs.sched_end, CLOSE_HOUR, CLOSE_MIN)
    prefs.sched_start = norm_s
    prefs.sched_end = norm_e
    prefs.cal_start_offset = math.max(-11, math.min(6, math.floor(prefs.cal_start_offset or -2)))
    prefs.cal_fixed_start_month = math.max(1, math.min(12, math.floor(prefs.cal_fixed_start_month or 1)))
    if prefs.clock_style == "auto" then prefs.clock_style = "horizontal" end
    prefs.clock_y_offset = math.max(-50, math.min(50, math.floor(prefs.clock_y_offset or -15)))
    prefs.clock_colon_y = math.max(-20, math.min(20, math.floor(prefs.clock_colon_y or 0)))
    prefs.clock_fill_pct = math.max(40, math.min(110, math.floor(prefs.clock_fill_pct or 100)))
    if prefs.clock_height_pct ~= 0 then
        prefs.clock_height_pct = math.max(15, math.min(75, math.floor(prefs.clock_height_pct or 0)))
    end
    -- 數值型欄位上下限保護（避免不合法負值或極端值導致異常刷新/排版）
    if (prefs.full_refresh_every or 0) < 0 then prefs.full_refresh_every = DEFAULT_PREFS.full_refresh_every end
    if (prefs.rotate_min or 0) < 1 then prefs.rotate_min = DEFAULT_PREFS.rotate_min end
    if (prefs.stock_refresh_sec or 0) < 10 then prefs.stock_refresh_sec = DEFAULT_PREFS.stock_refresh_sec end
    if (prefs.weather_refresh_min or 0) < 5 then prefs.weather_refresh_min = DEFAULT_PREFS.weather_refresh_min end
    if (prefs.idle_return_sec or 0) < 0 then prefs.idle_return_sec = DEFAULT_PREFS.idle_return_sec end
    if (prefs.nav_return_sec or 0) < 10 then prefs.nav_return_sec = DEFAULT_PREFS.nav_return_sec end
    if (prefs.fl_auto_off_sec or 0) < 0 then prefs.fl_auto_off_sec = DEFAULT_PREFS.fl_auto_off_sec end
    if (prefs.settings_auto_close_sec or 0) < 0 then prefs.settings_auto_close_sec = 0 end
    prefs.text_scale       = math.max(50, math.min(150, math.floor(prefs.text_scale or 100)))
    prefs.fl_touch_level   = math.max(0,  math.min(24,  math.floor(prefs.fl_touch_level or 10)))
    prefs.cal_font_size    = math.max(10, math.min(36,  math.floor(prefs.cal_font_size or 19)))
    prefs.top_font_size    = math.max(10, math.min(36,  math.floor(prefs.top_font_size or 19)))
    prefs.three_focus_size = math.max(12, math.min(40,  math.floor(prefs.three_focus_size or 23)))
    prefs.three_other_size = math.max(12, math.min(40,  math.floor(prefs.three_other_size or 20)))
    prefs.clock_sub_size   = math.max(10, math.min(36,  math.floor(prefs.clock_sub_size or 18)))
    prefs.wknd_fg_hex      = math.max(0,  math.min(255, math.floor(prefs.wknd_fg_hex or 0x00)))
    prefs.wknd_bg_hex      = math.max(0,  math.min(255, math.floor(prefs.wknd_bg_hex or 0xDD)))
    return changed
end

function App:loadPrefs(ctx)
    if not ctx then return DEFAULT_PREFS end
    if ctx.prefs then return ctx.prefs end
    local prefs = {}
    for k, v in pairs(DEFAULT_PREFS) do
        prefs[k] = (k == "custom_slots") and copySlots(v) or v
    end
    -- 先讀主檔，解析失敗再退回 .bak（避免斷電寫壞導致設定歸零）
    for _, path in ipairs({ PREFS_PATH, PREFS_PATH .. ".bak" }) do
        local f = io.open(path, "r")
        if f then
            local content = f:read("*a")
            f:close()
            if content and content ~= "" then
                local ok, dec = pcall(json.decode, content)
                if ok and type(dec) == "table" then
                    self:mergePrefsTable(prefs, dec)
                    break
                end
            end
        end
    end
    self:applyTextPrefs(prefs)
    ctx.prefs = prefs
    return prefs
end

function App:savePrefs(ctx)
    if not ctx or not ctx.prefs then return end
    local ok, encoded = pcall(json.encode, ctx.prefs)
    if ok and encoded then
        App.atomicWrite(PREFS_PATH, encoded, true)
    end
end

-- 雲端 config.json 同步（透過 GitHub HTTPS，完全免開 SSH）
function App:syncCloudConfig(ctx, force_apply)
    if not self:hasWifi() then return false, "目前無網路" end
    local prefs = self:loadPrefs(ctx)
    if not force_apply and prefs.cloud_config_auto == false then return false, "已停用自動同步" end
    local body = self:httpGet(RAW_CONFIG_URL, false)
    if not body or body == "" then return false, "倉庫尚無 config.json" end

    if not force_apply then
        local prev_raw
        local sf = io.open(CLOUD_SIG_PATH, "r")
        if sf then prev_raw = sf:read("*a"); sf:close() end
        if prev_raw == body then return false, "雲端設定未變更" end
    end

    local ok, dec = pcall(json.decode, body)
    if not ok or type(dec) ~= "table" then
        touchLog(ctx, "ERROR", "cloud_config_json", "invalid json")
        return false, "config.json 格式錯誤"
    end

    local cnt = self:mergePrefsTable(prefs, dec)
    self:applyTextPrefs(prefs)
    self:savePrefs(ctx)
    pcall(App.atomicWrite, CLOUD_SIG_PATH, body, false)
    ctx.weather_data = nil
    ctx.weather_retry_after = nil
    ctx.weather_failed = nil
    ctx.quote_cache = {}
    ctx.sym_alias = {}
    ctx.stock_sig = nil
    ctx._clk_sz_cache = nil
    -- 同步完雲端設定後立即補抓一次天氣，避免重繪後出現 15 秒空白
    self:safeRun(ctx, "cloud_cfg_wx", function() self:refreshWeatherIfDue(ctx) end)
    touchLog(ctx, "cloud_config", "APPLIED keys=" .. tostring(cnt))
    return true, string.format("已套用雲端 config.json (%d項)", cnt)
end

function App:getStockRefreshInterval(ctx, in_sched)
    local prefs = self:loadPrefs(ctx)
    local grid = STOCK_LAYOUT_GRID[prefs.stock_layout or "dual"] or STOCK_LAYOUT_GRID.dual
    local sec = tonumber(prefs.stock_refresh_sec) or 15
    sec = math.max((grid.total >= 6) and 30 or 10, math.floor(sec))
    if in_sched == false and sec < 60 then return 60 end
    return sec
end

function App:getActiveStocks(ctx)
    local prefs = self:loadPrefs(ctx)
    local slots = copySlots(prefs.custom_slots)
    local grid = STOCK_LAYOUT_GRID[prefs.stock_layout or "dual"] or STOCK_LAYOUT_GRID.dual
    local list = { { code = FIXED_TWII.code, name = FIXED_TWII.name, locked = true } }
    for i = 1, grid.total - 1 do
        local sym, disp = normalizeSymbol(slots[i] or DEFAULT_SLOTS[i])
        if sym then list[#list + 1] = { code = sym, name = disp, locked = false } end
    end
    return list, grid
end

function App:shouldShowStockChart(prefs, grid)
    local mode = prefs.stock_show_chart or "auto"
    if mode == "off" then return false end
    if mode == "on" then return grid.total <= 8 end
    return grid.total <= 4
end

function App:hasWifi()
    if not NetworkMgr then return true end
    local ok, connected = pcall(function()
        if NetworkMgr.isConnected then return NetworkMgr:isConnected() end
        if NetworkMgr.isWifiOn then return NetworkMgr:isWifiOn() end
        return true
    end)
    if ok then return connected == true end
    return true
end

-- KOReader 標準 socketutil 逾時保護
function App:httpGet(url, no_cache_buster, block_to, total_to)
    if not self:hasWifi() then return nil end
    local resp = {}
    local target = url
    if not no_cache_buster then
        local sep = url:find("?") and "&" or "?"
        target = url .. sep .. "t=" .. os.time()
    end
    if socketutil and socketutil.set_timeout then
        pcall(socketutil.set_timeout, socketutil, block_to or 3, total_to or 6)
    end
    local sink_fn = (socketutil and socketutil.table_sink) and socketutil.table_sink(resp) or ltn12.sink.table(resp)
    local ok, _, code = pcall(https.request, {
        url = target,
        headers = {
            ["User-Agent"] = "Mozilla/5.0 (Linux; Android 10) AppleWebKit/537.36",
            ["Cache-Control"] = "no-cache",
            ["Pragma"] = "no-cache",
        },
        sink = sink_fn,
    })
    if socketutil and socketutil.reset_timeout then
        pcall(socketutil.reset_timeout, socketutil)
    end
    if ok and code == 200 then
        return table.concat(resp), 200
    end
    return nil, (ok and type(code) == "number") and code or nil
end

function App:pickRefreshType(ctx, requested, is_clock_tick)
    if requested == "full" then
        ctx.partial_refresh_count = 0
        return "full"
    end
    local every = self:loadPrefs(ctx).full_refresh_every
    if every == nil then every = 30 end
    if every == 0 then return requested or "ui" end
    if is_clock_tick then every = math.max(every, 30) end
    if every == 1 then
        ctx.partial_refresh_count = 0
        return "full"
    end
    ctx.partial_refresh_count = (ctx.partial_refresh_count or 0) + 1
    if ctx.partial_refresh_count >= every then
        ctx.partial_refresh_count = 0
        return "full"
    end
    return requested or "ui"
end

-- 台灣國定假日（內建 2026-2027 + 自動線上抓取與整月查表快取）
function App:getYearHolidayTable(ctx, year, force_fetch)
    ctx.holidays_by_year = ctx.holidays_by_year or {}
    ctx.holiday_fallback_at = ctx.holiday_fallback_at or {}
    ctx.holiday_offline = ctx.holiday_offline or {}
    local now_ts = os.time()
    local HOLIDAY_RETRY_SEC = 21600       -- 線上抓取失敗後，6 小時再重試
    local HOLIDAY_TTL_SEC   = 30 * 86400  -- 線上資料超過 30 天視為過期重抓
    local online = self:hasWifi()

    local mem = ctx.holidays_by_year[year]
    if not force_fetch and mem then
        if ctx.holiday_offline[year] then
            -- 離線快取：無網路時直接回傳（免重複讀磁碟）；一旦連上 Wi-Fi 立刻補抓，不鎖 6 小時
            if not online then return mem end
        else
            local fb_at = ctx.holiday_fallback_at[year]
            local need
            if fb_at then
                need = online and ((now_ts - fb_at) >= HOLIDAY_RETRY_SEC)
            else
                local fa = mem.fetched_at
                need = online and (type(fa) == "number") and ((now_ts - fa) > HOLIDAY_TTL_SEC)
            end
            if not need then return mem end
        end
    end

    local cache_path = PLUGIN_DIR .. string.format("holidays_%d.json", year)
    local stale_disk = nil
    if not force_fetch then
        local f = io.open(cache_path, "r")
        if f then
            local content = f:read("*a"); f:close()
            local ok, dec = pcall(json.decode, content or "")
            if ok and type(dec) == "table" and type(dec.holidays) == "table" then
                dec.workdays = dec.workdays or {}
                local fa = tonumber(dec.fetched_at)
                if fa and (now_ts - fa) <= HOLIDAY_TTL_SEC then
                    ctx.holidays_by_year[year] = dec
                    ctx.holiday_fallback_at[year] = nil
                    ctx.holiday_offline[year] = nil
                    return dec
                end
                stale_disk = dec
            end
        end
    end

    ctx.holiday_fetch_tried = ctx.holiday_fetch_tried or {}
    if online and (force_fetch or (now_ts - (ctx.holiday_fetch_tried[year] or 0)) >= HOLIDAY_RETRY_SEC) then
        ctx.holiday_fetch_tried[year] = now_ts
        local body = self:httpGet(string.format("https://cdn.jsdelivr.net/gh/ruyut/TaiwanCalendar/data/%d.json", year), true, 4, 8)
        if body and body ~= "" then
            local ok, list = pcall(json.decode, body)
            if ok and type(list) == "table" and #list > 300 then
                local tbl = { holidays = {}, workdays = {}, fetched_at = now_ts }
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
                if eok and enc then App.atomicWrite(cache_path, enc, false) end
                ctx.holidays_by_year[year] = tbl
                ctx.holiday_fallback_at[year] = nil
                ctx.holiday_offline[year] = nil
                return tbl
            end
        end
    end

    local fallback = stale_disk or mem or BUILTIN_TW_HOLIDAYS[year] or { holidays = {}, workdays = {} }
    ctx.holidays_by_year[year] = fallback
    if not online then
        ctx.holiday_offline[year] = true
    else
        ctx.holiday_offline[year] = nil
        ctx.holiday_fallback_at[year] = now_ts
    end
    return fallback
end

function App:buildMonthFlags(ctx, year, month, dim)
    local tbl = self:getYearHolidayTable(ctx, year, false)
    local hols = tbl.holidays or {}
    local wds  = tbl.workdays or {}
    local prefix = string.format("%04d-%02d-", year, month)
    local flags = {}
    for d = 1, dim do
        local key = prefix .. string.format("%02d", d)
        flags[d] = { h = hols[key], mk = (wds[key] == true) }
    end
    return flags
end

function App:getDayHolidayInfo(ctx, year, month, day, is_weekend)
    local tbl = self:getYearHolidayTable(ctx, year, false)
    local key = string.format("%04d-%02d-%02d", year, month, day)
    local h_name = tbl.holidays and tbl.holidays[key] or nil
    local is_makeup = (tbl.workdays and tbl.workdays[key] == true) or false
    return (h_name ~= nil) or (is_weekend and not is_makeup), h_name, is_makeup
end

function App:buildMonthHolidaySummary(ctx, year, month, dim)
    local flags = self:buildMonthFlags(ctx, year, month, dim)
    local items, seen = {}, nil
    for d = 1, dim do
        local name = flags[d] and flags[d].h
        if name then
            local short = shortenHolidayName(name)
            if short ~= seen then
                items[#items + 1] = string.format("%d%s", d, short)
                seen = short
            end
        end
    end
    if #items == 0 then return "" end
    return "  [" .. table.concat(items, " ") .. "]"
end

function App:formatTime12(now)
    local h = now.hour
    local h12 = h % 12
    if h12 == 0 then h12 = 12 end
    return string.format("%02d:%02d %s", h12, now.min, (h >= 12) and "PM" or "AM")
end

function App:isWeatherEnabled(prefs)
    return (prefs.wx_temp_mode ~= "off") or prefs.wx_show_sky or prefs.wx_show_humidity or prefs.wx_show_rain
end

function App:formatWeatherFromData(prefs, wd)
    if not wd then return "離線" end
    local parts = {}
    if prefs.top_show_loc then
        local loc = shortLocationLabel(prefs)
        if loc ~= "" then parts[#parts + 1] = loc end
    end
    local mode = prefs.wx_temp_mode or "now"
    if mode == "now" and wd.temp then
        parts[#parts + 1] = string.format("%d°C", wd.temp)
    elseif mode == "range" and wd.tmin and wd.tmax then
        parts[#parts + 1] = string.format("%d-%d°C", wd.tmin, wd.tmax)
    elseif mode == "range" and wd.temp then
        parts[#parts + 1] = string.format("%d°C", wd.temp)
    elseif mode == "both" and wd.temp then
        if wd.tmin and wd.tmax then
            parts[#parts + 1] = string.format("%d°C(%d-%d)", wd.temp, wd.tmin, wd.tmax)
        else
            parts[#parts + 1] = string.format("%d°C", wd.temp)
        end
    end
    if prefs.wx_show_sky and wd.desc then parts[#parts + 1] = wd.desc end
    if prefs.wx_show_humidity and wd.humidity then parts[#parts + 1] = string.format("濕%d%%", wd.humidity) end
    if prefs.wx_show_rain and wd.rain then parts[#parts + 1] = string.format("雨%d%%", wd.rain) end
    return table.concat(parts, " ")
end

-- peek=true：只讀快取、絕不連網（供 paintTo 使用，避免繪圖途中卡住 UI）
function App:getWeatherText(ctx, force_fetch, peek)
    local prefs = self:loadPrefs(ctx)
    if not self:isWeatherEnabled(prefs) then return "" end
    if not self:hasWifi() then return "離線" end

    if peek then
        if ctx.weather_data then return self:formatWeatherFromData(prefs, ctx.weather_data) end
        return ctx.weather_failed and "離線" or ""
    end

    local cache_sec = (prefs.weather_refresh_min or 30) * 60
    local now_ts = os.time()
    local lat = tonumber(prefs.wx_lat) or WEATHER_LAT
    local lon = tonumber(prefs.wx_lon) or WEATHER_LON
    local wkey = string.format("%.4f,%.4f", lat, lon)
    if not force_fetch then
        if ctx.weather_data and (now_ts - ctx.weather_data.fetched_at) < cache_sec then
            return self:formatWeatherFromData(prefs, ctx.weather_data)
        end
        -- 負快取：失敗後 3 分鐘內不重試（換地點時不受限）
        if ctx.weather_retry_key == wkey and now_ts < (ctx.weather_retry_after or 0) then
            if ctx.weather_data then return self:formatWeatherFromData(prefs, ctx.weather_data) end
            return "離線"
        end
    end
    local url = string.format(
        "https://api.open-meteo.com/v1/forecast?latitude=%.4f&longitude=%.4f&current=temperature_2m,relative_humidity_2m,weather_code&daily=temperature_2m_min,temperature_2m_max,precipitation_probability_max&timezone=Asia%%2FTaipei&forecast_days=1",
        lat, lon
    )
    local body = self:httpGet(url, true, 3, 6)
    if body and body ~= "" then
        local ok, data = pcall(json.decode, body)
        if ok and data and data.current and type(data.current.temperature_2m) == "number" then
            local daily = data.daily or {}
            local tmin = daily.temperature_2m_min and daily.temperature_2m_min[1]
            local tmax = daily.temperature_2m_max and daily.temperature_2m_max[1]
            local rain = daily.precipitation_probability_max and daily.precipitation_probability_max[1]
            local hum  = data.current.relative_humidity_2m
            ctx.weather_data = {
                temp       = math.floor(data.current.temperature_2m + 0.5),
                tmin       = (type(tmin) == "number") and math.floor(tmin + 0.5) or nil,
                tmax       = (type(tmax) == "number") and math.floor(tmax + 0.5) or nil,
                desc       = WEATHER_TEXT[data.current.weather_code] or "多雲",
                humidity   = (type(hum) == "number") and math.floor(hum + 0.5) or nil,
                rain       = (type(rain) == "number") and math.floor(rain + 0.5) or nil,
                fetched_at = now_ts,
            }
            ctx.net_failed = false
            ctx.weather_failed = false
            ctx.weather_retry_after = nil
            return self:formatWeatherFromData(prefs, ctx.weather_data)
        end
    end
    ctx.weather_failed = true
    ctx.weather_retry_key = wkey
    ctx.weather_retry_after = now_ts + 180
    if ctx.weather_data then
        return self:formatWeatherFromData(prefs, ctx.weather_data)
    end
    return "離線"
end

-- 由 onTick 或設定完成後呼叫：快取過期才連網；回傳 true 代表拿到了新資料
function App:refreshWeatherIfDue(ctx)
    local prefs = self:loadPrefs(ctx)
    if not self:isWeatherEnabled(prefs) or not self:hasWifi() then return false end
    local before = ctx.weather_data and ctx.weather_data.fetched_at
    self:getWeatherText(ctx, false, false)
    local after = ctx.weather_data and ctx.weather_data.fetched_at
    return after ~= nil and after ~= before
end

function App:shiftMonth(year, month, delta)
    local m, y = month + delta, year
    while m < 1 do m = m + 12; y = y - 1 end
    while m > 12 do m = m - 12; y = y + 1 end
    return y, m
end

-- 排程引擎
function App:isScheduleDayAllowed(ctx, dt, sched_days)
    if sched_days == "off" then return false end
    if sched_days == "daily" then return true end
    if dt.wday == 1 or dt.wday == 7 then return false end
    if sched_days == "weekdays_all" then return true end
    if ctx then
        local _, h_name = self:getDayHolidayInfo(ctx, dt.year, dt.month, dt.day, false)
        if h_name then return false end
    end
    return true
end

function App:isInScheduleWindow(ctx)
    local prefs = ctx and self:loadPrefs(ctx) or DEFAULT_PREFS
    local sched_days = prefs.sched_days or "weekdays"
    if sched_days == "off" then return false end
    local now = os.date("*t")
    local sh, sm = parseHHMM(prefs.sched_start, OPEN_HOUR, OPEN_MIN)
    local eh, em = parseHHMM(prefs.sched_end, CLOSE_HOUR, CLOSE_MIN)
    local start_m, end_m, cur_m = sh * 60 + sm, eh * 60 + em, now.hour * 60 + now.min
    if start_m == end_m then
        return self:isScheduleDayAllowed(ctx, now, sched_days)
    elseif start_m < end_m then
        if cur_m < start_m or cur_m >= end_m then return false end
        return self:isScheduleDayAllowed(ctx, now, sched_days)
    else
        if cur_m >= start_m then return self:isScheduleDayAllowed(ctx, now, sched_days)
        elseif cur_m < end_m then
            return self:isScheduleDayAllowed(ctx, os.date("*t", os.time(now) - 86400), sched_days)
        end
        return false
    end
end

function App:getScheduledTargetMode(ctx)
    local prefs = self:loadPrefs(ctx)
    local in_sched = self:isInScheduleWindow(ctx)
    return in_sched and (prefs.sched_mode or "stock") or (prefs.other_mode or "year_cal"), in_sched
end

function App:getRotateList(prefs, allow_stock)
    local base = ROTATE_LISTS[prefs.rotate_set or "all"] or ROTATE_LISTS.all
    local out = {}
    for _, m in ipairs(base) do
        if allow_stock or m ~= "stock" then out[#out + 1] = m end
    end
    if #out == 0 then out[1] = "year_cal" end
    return out
end

function App:isMarketHours(ctx)
    local mode = self:getScheduledTargetMode(ctx)
    if mode == "stock" then return true end
    if mode == "rotate" then
        local list = self:getRotateList(ctx and self:loadPrefs(ctx) or DEFAULT_PREFS, true)
        return list[1] == "stock"
    end
    return false
end

function App:switchToMode(ctx, target_mode, is_manual, refresh_type, force_fetch)
    if target_mode == "stock" then
        return self:showDashboard(ctx, is_manual, refresh_type or "full", force_fetch ~= false, false)
    elseif target_mode == "month_cal" then
        local now = os.date("*t")
        self:showThreeMonthCalendar(ctx, now.year, now.month, refresh_type or "full", false)
        return true
    else
        ctx.year_view = nil
        self:showYearCalendar(ctx, refresh_type or "full", false)
        return true
    end
end

function App:showScheduledView(ctx, refresh_type)
    ctx.manual_override = false
    ctx.last_rotate_ts = 0
    local target = self:getScheduledTargetMode(ctx)
    local online = self:hasWifi()
    if target == "rotate" then
        local list = self:getRotateList(self:loadPrefs(ctx), online)
        ctx.rotate_idx = 1
        ctx.last_rotate_ts = os.time()
        local chosen = list[1]
        if not self:switchToMode(ctx, chosen, false, refresh_type or "full", chosen == "stock") then
            self:switchToMode(ctx, "year_cal", false, refresh_type or "full", false)
        end
    else
        local desired = (target == "stock" and not online) and "year_cal" or target
        if not self:switchToMode(ctx, desired, false, refresh_type or "full", desired == "stock") then
            self:switchToMode(ctx, "year_cal", false, refresh_type or "full", false)
        end
    end
end

-- 電源、背光與精準整分 :00 局部刷新計時器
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

function App:refreshClockAreaOnly(ctx)
    if not ctx.screen_widget or ctx.settings_dialog or ctx.settings_editing then return end
    local today_str = os.date("%Y-%m-%d")
    if (ctx.current_mode == "year_cal" or ctx.current_mode == "month_cal") and ctx.cal_rendered_date ~= today_str then
        self:redrawCurrentView(ctx, "full", false)
        return
    end
    ctx.rendered_min_key = os.date("%Y-%m-%d %H:%M")
    local rf = self:pickRefreshType(ctx, "ui", true)
    if rf == "full" then
        UIManager:setDirty(ctx.screen_widget, "full")
        touchLog(ctx, "clock_tick", "full_clear")
        return
    end
    local did_partial = false
    if ctx.clock_panel_widget and ctx.clock_panel_widget._paint_rect then
        UIManager:setDirty(ctx.screen_widget, "ui", ctx.clock_panel_widget._paint_rect)
        did_partial = true
    elseif ctx.top_clock_widget and ctx.top_clock_widget._paint_rect then
        UIManager:setDirty(ctx.screen_widget, "ui", ctx.top_clock_widget._paint_rect)
        did_partial = true
    end
    if not did_partial then
        UIManager:setDirty(ctx.screen_widget, "ui")
    end
    touchLog(ctx, "clock_tick", "partial=" .. tostring(did_partial))
end

function App:armExactMinuteTick(ctx)
    self:unscheduleKey(ctx, "minute_tick_task")
    local prefs = self:loadPrefs(ctx)
    local need_min = (ctx.current_mode == "year_cal" and (prefs.cal_layout or "year_12") ~= "year_12")
        or (prefs.top_show_time ~= false)
    if not need_min then return end
    local sec_now = os.time() % 60
    local delay = (60 - sec_now)
    if delay <= 0 then delay = 60 end
    local app = self
    ctx.minute_tick_task = function()
        ctx.minute_tick_task = nil
        app:safeRun(ctx, "minute_tick", function()
            if not ctx.screen_widget then return end
            if not ctx.settings_dialog and not ctx.settings_editing then
                app:refreshClockAreaOnly(ctx)
            end
            app:armExactMinuteTick(ctx)
        end)
    end
    UIManager:scheduleIn(delay, ctx.minute_tick_task)
end

function App:resetIdleTimer(ctx)
    self:unscheduleKey(ctx, "idle_task")
    local idle_sec = self:loadPrefs(ctx).idle_return_sec
    if idle_sec == nil then idle_sec = IDLE_RETURN_SECONDS end
    if idle_sec <= 0 then return end
    local target = self:getScheduledTargetMode(ctx)
    local needs_return = ctx.manual_override or (target ~= "rotate" and ctx.current_mode ~= target) or (target == "rotate")
    if not needs_return then return end
    local app = self
    ctx.idle_task = function()
        ctx.idle_task = nil
        app:safeRun(ctx, "idle_return", function()
            if ctx.settings_dialog or ctx.settings_editing then
                app:resetIdleTimer(ctx)
                return
            end
            ctx.manual_override = false
            ctx.last_rotate_ts = 0
            app:onTick(ctx)
        end)
    end
    UIManager:scheduleIn(idle_sec, ctx.idle_task)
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
        app:safeRun(ctx, "nav_reset", function()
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
    end
    UIManager:scheduleIn(self:loadPrefs(ctx).nav_return_sec or 60, ctx.nav_reset_task)
end

-- 設定面板管理（關閉時才寫檔 + 自訂設定收回秒數，預設不自動關）
function App:closeSubDialogs(ctx)
    for _, key in ipairs({ "loc_dialog", "chart_dialog", "slot_dialog" }) do
        if ctx[key] then
            local d = ctx[key]
            ctx[key] = nil
            UIManager:close(d)
        end
    end
end

function App:closeSettingsDialog(ctx)
    self:unscheduleKey(ctx, "settings_idle")
    self:closeSubDialogs(ctx)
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
        local sched_changed = (ctx.prefs_sched_changed == true)
        ctx.prefs_dirty = false
        ctx.prefs_need_fetch = false
        ctx.prefs_sched_changed = false
        self:savePrefs(ctx)
        ctx._clk_sz_cache = nil
        if fetch then ctx.quote_cache = {}; ctx.sym_alias = {}; ctx.stock_sig = nil end
        if ctx.weather_data == nil then
            self:safeRun(ctx, "settings_wx", function() self:refreshWeatherIfDue(ctx) end)
        end
        if sched_changed then
            self:showScheduledView(ctx, "full")
        else
            self:redrawCurrentView(ctx, "full", fetch)
        end
    else
        self:armExactMinuteTick(ctx)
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
        reason = "dialog-open"
    elseif ctx.settings_opening_at and (t - ctx.settings_opening_at) < 1.5 then
        reason = "opening"
    elseif ctx.settings_editing then
        reason = "editing-slot"
    elseif (t - (ctx.settings_closed_at or 0)) < 0.8 then
        reason = "just-closed"
    elseif (t - (ctx.last_touch_ts or 0)) < 0.45 then
        reason = "debounce"
    end
    if not reason then
        ctx.last_touch_ts = t
        if ctx.current_mode == "year_cal" or ctx.current_mode == "month_cal" then
            self:armNavReset(ctx)
        end
    end
    touchLog(ctx, tag, (type(ges) == "table" and ges.ges) or "?", tostring(x) .. "," .. tostring(y), reason or "PASS")
    return reason ~= nil
end

function App:openSettingsDeferred(ctx, start_mode)
    local t = nowTs()
    if ctx.settings_dialog or (ctx.settings_opening_at and (t - ctx.settings_opening_at) < 1.5) then return end
    ctx.settings_opening_at = t
    ctx.settings_mode = start_mode or "quick"
    ctx.settings_page = ctx.settings_page or 2
    local app = self
    UIManager:scheduleIn(0.25, function()
        app:safeRun(ctx, "openSettings", function()
            app:showSettingsDialog(ctx)
        end)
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
        self:showYearCalendar(ctx, self:pickRefreshType(ctx, "partial", false), false)
    elseif ctx.current_mode == "month_cal" and ctx.focus_year then
        local y, m = self:shiftMonth(ctx.focus_year, ctx.focus_month, dir)
        if y >= 2000 and y <= 2100 then
            self:showThreeMonthCalendar(ctx, y, m, self:pickRefreshType(ctx, "partial", false), false)
        end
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

-- 子對話框：自訂股票代號（全部 11 個自訂槽位）
function App:promptEditSlot(ctx, slot_idx)
    local app = self
    local prefs = app:loadPrefs(ctx)
    prefs.custom_slots = copySlots(prefs.custom_slots)
    ctx.settings_editing = true
    local input_dlg
    input_dlg = InputDialog:new{
        title = string.format("自訂第 %d 格代號 (例: 2330、0050、TSM、AAPL)", slot_idx + 1),
        input = prefs.custom_slots[slot_idx] or "",
        buttons = {{
            {
                text = "取消",
                callback = function()
                    UIManager:close(input_dlg)
                    ctx.settings_editing = false
                    app:showSlotListDialog(ctx)
                end,
            },
            {
                text = "確定",
                is_enter_default = true,
                callback = function()
                    local sym = normalizeSymbol(input_dlg:getInputText())
                    UIManager:close(input_dlg)
                    if sym then
                        prefs.custom_slots[slot_idx] = sym
                        ctx.prefs_dirty = true
                        ctx.prefs_need_fetch = true
                    end
                    ctx.settings_editing = false
                    app:showSlotListDialog(ctx)
                end,
            },
        }},
    }
    UIManager:show(input_dlg)
    if input_dlg.onShowKeyboard then input_dlg:onShowKeyboard() end
end

function App:showSlotListDialog(ctx)
    local app = self
    local prefs = app:loadPrefs(ctx)
    prefs.custom_slots = copySlots(prefs.custom_slots)
    app:closeSettingsDialog(ctx)
    ctx.settings_editing = true
    local grid = STOCK_LAYOUT_GRID[prefs.stock_layout or "dual"] or STOCK_LAYOUT_GRID.dual
    local rows, cur = {}, { { text = "1: ^TWII(固定)", enabled = false, callback = function() end } }
    for i = 1, 11 do
        local idx = i
        local mark = (idx < grid.total) and "●" or ""
        cur[#cur + 1] = {
            text = string.format("%s%d:%s", mark, idx + 1, tostring(prefs.custom_slots[idx]):gsub("%.TWO?$", "")),
            callback = function()
                app:closeSubDialogs(ctx)
                app:promptEditSlot(ctx, idx)
            end,
        }
        if #cur == 2 then rows[#rows + 1] = cur; cur = {} end
    end
    if #cur > 0 then rows[#rows + 1] = cur end
    rows[#rows + 1] = {
        { text = "返回設定", callback = function() app:closeSubDialogs(ctx); ctx.settings_editing = false; app:showSettingsDialog(ctx) end },
        { text = "完成並套用", callback = function() app:closeSubDialogs(ctx); ctx.settings_editing = false; app:onSettingsClosed(ctx) end },
    }
    local dlg = ButtonDialog:new{
        title = "自訂股票代號 (●=目前格數使用中)",
        title_align = "center",
        tap_close_callback = function() ctx.slot_dialog = nil; ctx.settings_editing = false; app:onSettingsClosed(ctx) end,
        buttons = rows,
    }
    ctx.slot_dialog = dlg
    UIManager:show(dlg)
end

function App:promptEditTime(ctx, pref_key, title_txt)
    local app = self
    local prefs = app:loadPrefs(ctx)
    ctx.settings_editing = true
    local input_dlg
    input_dlg = InputDialog:new{
        title = title_txt .. " (24時制 HH:MM，例: 09:00 或 2130)",
        input = prefs[pref_key] or "09:00",
        buttons = {{
            { text = "取消", callback = function() UIManager:close(input_dlg); ctx.settings_editing = false; app:showSettingsDialog(ctx) end },
            {
                text = "確定", is_enter_default = true,
                callback = function()
                    local raw = input_dlg:getInputText()
                    UIManager:close(input_dlg)
                    if raw and raw:gsub("%s+", "") ~= "" then
                        local hn, _, norm = tryParseHHMM(raw)
                        if hn and norm then
                            prefs[pref_key] = norm
                            ctx.prefs_dirty = true
                            ctx.prefs_sched_changed = true
                        else
                            UIManager:show(InfoMessage:new{ text = "時間格式錯誤，請輸入 00:00 ~ 23:59", timeout = 3 })
                        end
                    end
                    ctx.settings_editing = false
                    app:showSettingsDialog(ctx)
                end,
            },
        }},
    }
    UIManager:show(input_dlg)
    if input_dlg.onShowKeyboard then input_dlg:onShowKeyboard() end
end

function App:promptCustomLocation(ctx)
    local app = self
    local prefs = app:loadPrefs(ctx)
    ctx.settings_editing = true
    local input_dlg
    input_dlg = InputDialog:new{
        title = "輸入台灣地名(如 恆春) 或 緯度,經度",
        input = string.format("%.4f, %.4f", tonumber(prefs.wx_lat) or WEATHER_LAT, tonumber(prefs.wx_lon) or WEATHER_LON),
        buttons = {{
            { text = "取消", callback = function() UIManager:close(input_dlg); ctx.settings_editing = false; app:showCityPicker(ctx) end },
            {
                text = "確定", is_enter_default = true,
                callback = function()
                    local raw = input_dlg:getInputText() or ""
                    UIManager:close(input_dlg)
                    local s = raw:gsub("，", ","):gsub("^%s+", ""):gsub("%s+$", "")
                    if s ~= "" then
                        local lat_s, lon_s = s:match("^([%-]?%d+%.?%d*)%s*[,%s]+%s*([%-]?%d+%.?%d*)$")
                        local lat_n, lon_n = tonumber(lat_s), tonumber(lon_s)
                        if lat_n and lon_n and lat_n >= -90 and lat_n <= 90 and lon_n >= -180 and lon_n <= 180 then
                            prefs.wx_city, prefs.wx_dist = "自訂", string.format("%.2f,%.2f", lat_n, lon_n)
                            prefs.wx_lat, prefs.wx_lon = lat_n, lon_n
                            ctx.weather_data = nil; ctx.weather_retry_after = nil; ctx.weather_failed = nil; ctx.prefs_dirty = true
                        else
                            local geo_url = "https://geocoding-api.open-meteo.com/v1/search?name=" .. urlEncode(s) .. "&count=1&language=zh&countryCode=TW"
                            local body = app:httpGet(geo_url, true)
                            local ok, data = pcall(json.decode, body or "")
                            if ok and data and data.results and data.results[1] and type(data.results[1].latitude) == "number" then
                                local r = data.results[1]
                                prefs.wx_city = (type(r.admin1) == "string" and r.admin1 ~= "") and r.admin1 or "台灣"
                                prefs.wx_dist = (type(r.name) == "string" and r.name ~= "") and r.name or s
                                prefs.wx_lat, prefs.wx_lon = r.latitude, r.longitude
                                ctx.weather_data = nil; ctx.weather_retry_after = nil; ctx.weather_failed = nil; ctx.prefs_dirty = true
                            else
                                UIManager:show(InfoMessage:new{ text = "查無「" .. s .. "」座標", timeout = 3 })
                            end
                        end
                    end
                    ctx.settings_editing = false
                    app:showSettingsDialog(ctx)
                end,
            },
        }},
    }
    UIManager:show(input_dlg)
    if input_dlg.onShowKeyboard then input_dlg:onShowKeyboard() end
end

function App:showDistrictPicker(ctx, city_entry)
    local app = self
    local prefs = app:loadPrefs(ctx)
    app:closeSubDialogs(ctx)
    ctx.settings_editing = true
    local rows, cur = {}, {}
    for _, d in ipairs(city_entry.dists) do
        local is_cur = (prefs.wx_city == city_entry.city and prefs.wx_dist == d[1])
        cur[#cur + 1] = {
            text = is_cur and ("●" .. d[1]) or d[1],
            callback = function()
                app:closeSubDialogs(ctx)
                prefs.wx_city, prefs.wx_dist, prefs.wx_lat, prefs.wx_lon = city_entry.city, d[1], d[2], d[3]
                ctx.weather_data = nil; ctx.weather_retry_after = nil; ctx.weather_failed = nil; ctx.prefs_dirty = true; ctx.settings_editing = false
                app:showSettingsDialog(ctx)
            end,
        }
        if #cur == 3 then rows[#rows + 1] = cur; cur = {} end
    end
    if #cur > 0 then rows[#rows + 1] = cur end
    rows[#rows + 1] = {
        { text = "換縣市", callback = function() app:closeSubDialogs(ctx); app:showCityPicker(ctx) end },
        { text = "搜尋座標", callback = function() app:closeSubDialogs(ctx); app:promptCustomLocation(ctx) end },
        { text = "返回設定", callback = function() app:closeSubDialogs(ctx); ctx.settings_editing = false; app:showSettingsDialog(ctx) end },
    }
    local dlg = ButtonDialog:new{
        title = "選擇行政區：" .. city_entry.city, title_align = "center",
        tap_close_callback = function() ctx.loc_dialog = nil; ctx.settings_editing = false; app:onSettingsClosed(ctx) end,
        buttons = rows,
    }
    ctx.loc_dialog = dlg
    UIManager:show(dlg)
end

function App:showCityPicker(ctx)
    local app = self
    local prefs = app:loadPrefs(ctx)
    app:closeSettingsDialog(ctx)
    ctx.settings_editing = true
    local rows, cur = {}, {}
    for _, entry in ipairs(TW_LOCATIONS) do
        cur[#cur + 1] = {
            text = (prefs.wx_city == entry.city) and ("●" .. entry.city) or entry.city,
            callback = function() app:closeSubDialogs(ctx); app:showDistrictPicker(ctx, entry) end,
        }
        if #cur == 3 then rows[#rows + 1] = cur; cur = {} end
    end
    cur[#cur + 1] = { text = "搜尋/座標", callback = function() app:closeSubDialogs(ctx); app:promptCustomLocation(ctx) end }
    cur[#cur + 1] = { text = "返回設定", callback = function() app:closeSubDialogs(ctx); ctx.settings_editing = false; app:showSettingsDialog(ctx) end }
    rows[#rows + 1] = cur
    local dlg = ButtonDialog:new{
        title = "選擇天氣縣市 (" .. tostring(prefs.wx_city) .. " " .. tostring(prefs.wx_dist) .. ")", title_align = "center",
        tap_close_callback = function() ctx.loc_dialog = nil; ctx.settings_editing = false; app:onSettingsClosed(ctx) end,
        buttons = rows,
    }
    ctx.loc_dialog = dlg
    UIManager:show(dlg)
end

function App:showChartOptionsDialog(ctx)
    local app = self
    local prefs = app:loadPrefs(ctx)
    app:closeSettingsDialog(ctx)
    ctx.settings_editing = true
    local function togC(key)
        prefs[key] = not (prefs[key] ~= false)
        ctx.prefs_dirty = true
        app:showChartOptionsDialog(ctx)
    end
    local function cbtn(lbl, key, on_t, off_t)
        local on = (prefs[key] ~= false)
        return { text = lbl .. "：" .. (on and (on_t or "開") or (off_t or "關")), callback = function() togC(key) end }
    end
    local rows = {
        { cbtn("時間軸", "chart_full_day", "全日固定", "撐滿全寬"), cbtn("平盤置中", "chart_sym_y", "對稱置中", "緊貼高低") },
        { cbtn("左側價位", "chart_show_yaxis"), cbtn("底部時間", "chart_show_xaxis") },
        { cbtn("背景格線", "chart_show_grid"), cbtn("高低標註", "chart_show_hl") },
        { cbtn("底部成交量", "chart_show_vol"),
          { text = "高低避讓：" .. (LABELS.hl_mode[prefs.chart_hl_mode or "smart"] or "智慧避讓"),
            callback = function()
                prefs.chart_hl_mode = cycleOption(OPTS.chart_hl_mode, prefs.chart_hl_mode or "smart")
                ctx.prefs_dirty = true; app:showChartOptionsDialog(ctx)
            end } },
        { { text = "返回設定", callback = function() app:closeSubDialogs(ctx); ctx.settings_editing = false; app:showSettingsDialog(ctx) end },
          { text = "完成並套用", callback = function() app:closeSubDialogs(ctx); ctx.settings_editing = false; app:onSettingsClosed(ctx) end } },
    }
    local dlg = ButtonDialog:new{
        title = "走勢圖細項設定", title_align = "center",
        tap_close_callback = function() ctx.chart_dialog = nil; ctx.settings_editing = false; app:onSettingsClosed(ctx) end,
        buttons = rows,
    }
    ctx.chart_dialog = dlg
    UIManager:show(dlg)
end

-- 雙層設定面板：簡易快速面板 ⇄ 六分頁進階設定
function App:buildAdvancedPageRows(ctx, prefs, page, reopen, cyc, tog)
    local app = self
    if page == 1 then
        return {
            { tog("頂列日期", "top_show_date"), tog("頂列星期", "top_show_wday") },
            { tog("頂列時間", "top_show_time"), cyc("頂列字級", "top_font_size") },
            { tog("左上切換鈕", "top_show_left"), tog("右上電量%", "top_show_battery") },
            { tog("頂列浮動省位", "top_bar_overlay"), tog("右上退出鈕", "top_show_exit") },
            { { text = "地點：" .. tostring(prefs.wx_city):gsub("市$", ""):gsub("縣$", "") .. " " .. tostring(prefs.wx_dist),
                callback = function() app:showCityPicker(ctx) end },
              cyc("氣溫顯示", "wx_temp_mode", function(v) return LABELS.wx_temp[v] or v end) },
            { tog("晴陰文字", "wx_show_sky"), tog("空氣濕度", "wx_show_humidity") },
            { tog("降雨機率", "wx_show_rain"), tog("頂列地名", "top_show_loc") },
        }
    elseif page == 2 then
        local function stepBtn(lbl, key, delta, minv, maxv)
            return {
                text = lbl,
                callback = function()
                    reopen(function()
                        local cur = tonumber(prefs[key]) or 0
                        prefs[key] = math.max(minv, math.min(maxv, cur + delta))
                    end)
                end,
            }
        end
        local function stepMonth(delta)
            reopen(function()
                if prefs.cal_range_mode == "fixed" then
                    local m = (prefs.cal_fixed_start_month or 1) + delta
                    if m < 1 then m = 12 elseif m > 12 then m = 1 end
                    prefs.cal_fixed_start_month = m
                else
                    prefs.cal_start_offset = math.max(-11, math.min(6, (prefs.cal_start_offset or -2) + delta))
                end
            end)
        end
        local off_lbl = (prefs.cal_range_mode == "fixed")
            and string.format("固定%d月起", prefs.cal_fixed_start_month or 1)
            or ((prefs.cal_start_offset == 0) and "當月起算" or ((prefs.cal_start_offset < 0) and ("前" .. math.abs(prefs.cal_start_offset) .. "月起") or ("後" .. prefs.cal_start_offset .. "月起")))
        local function autoPctForLayout(lay)
            if lay == "months_9" then return 26
            elseif lay == "months_3" then return 60
            else return 42 end
        end
        return {
            { cyc("版面", "cal_layout", function(v) return LABELS.layout[v] or v end, false, function() prefs.clock_height_pct = 0 end),
              cyc("時鐘樣式", "clock_style", function(v) return LABELS.clk_sty[v] or v end) },
            { cyc("時鐘位置", "clock_pos", function(v) return LABELS.clk_pos[v] or v end),
              tog("24小時制", "clock_24h") },
            { stepBtn("▲上移", "clock_y_offset", -5, -50, 50),
              { text = string.format("位置:%d%%(歸0)", prefs.clock_y_offset or 0), callback = function() reopen(function() prefs.clock_y_offset = 0 end) end },
              stepBtn("▼下移", "clock_y_offset", 5, -50, 50) },
            { stepBtn(": ▲上", "clock_colon_y", -1, -20, 20),
              { text = (prefs.clock_colon_y and prefs.clock_colon_y ~= 0) and string.format("冒號:%+d", prefs.clock_colon_y) or "冒號:自動(0)",
                callback = function() reopen(function() prefs.clock_colon_y = 0 end) end },
              stepBtn(": ▼下", "clock_colon_y", 1, -20, 20) },
            { stepBtn("字級－", "clock_fill_pct", -5, 40, 110),
              { text = string.format("字級:%d%%", prefs.clock_fill_pct or 100), callback = function() reopen(function() prefs.clock_fill_pct = 100 end) end },
              stepBtn("字級＋", "clock_fill_pct", 5, 40, 110) },
            { { text = "區高－", callback = function()
                  reopen(function()
                      local base = (prefs.clock_height_pct and prefs.clock_height_pct > 0) and prefs.clock_height_pct or autoPctForLayout(prefs.cal_layout)
                      prefs.clock_height_pct = math.max(15, base - 5)
                  end)
              end },
              { text = (prefs.clock_height_pct and prefs.clock_height_pct > 0) and string.format("區高:%d%%", prefs.clock_height_pct) or string.format("區高:自動(%d%%)", autoPctForLayout(prefs.cal_layout)),
                callback = function() reopen(function() prefs.clock_height_pct = 0 end) end },
              { text = "區高＋", callback = function()
                  reopen(function()
                      local base = (prefs.clock_height_pct and prefs.clock_height_pct > 0) and prefs.clock_height_pct or autoPctForLayout(prefs.cal_layout)
                      prefs.clock_height_pct = math.min(75, base + 5)
                  end)
              end } },
            { { text = "◀區間", callback = function() stepMonth(-1) end },
              { text = off_lbl, callback = function() reopen(function() prefs.cal_range_mode = (prefs.cal_range_mode == "fixed") and "relative" or "fixed" end) end },
              { text = "區間▶", callback = function() stepMonth(1) end } },
            { cyc("日期角落", "clock_date_pos", function(v) return LABELS.corner[v] or v end),
              cyc("天氣角落", "clock_wx_pos", function(v) return LABELS.corner[v] or v end) },
            { cyc("角落字級", "clock_sub_size"), tog("分隔黑線", "clock_divider") },
        }
    elseif page == 3 then
        return {
            { cyc("假日樣式", "style_mode", function(v) return LABELS.style[v] or v end), tog("數字加粗", "cal_bold") },
            { cyc("週末底色", "wknd_bg_hex", function(v) return LABELS.wknd_bg[v] or formatHexByte(v) end),
              cyc("週末字色", "wknd_fg_hex", function(v) return LABELS.wknd_fg[v] or formatHexByte(v) end) },
            { cyc("月曆字級", "cal_font_size"), cyc("整體縮放", "text_scale", function(v) return v .. "%" end) },
            { cyc("放大主月字", "three_focus_size"), cyc("放大上下字", "three_other_size") },
            { tog("放大星期欄", "show_wd_header"), tog("月曆星期欄", "year_wd_header") },
            { cyc("星期格式", "wd_style", function(v) return LABELS.wd[v] or v end),
              { text = "字型：" .. (LABELS.font[prefs.font_face] or tostring(prefs.font_face):sub(1, 8)),
                callback = function() reopen(function() prefs.font_face = cycleOption(getFontOptions(), prefs.font_face) end) end } },
        }
    elseif page == 4 then
        return {
            { cyc("股票格數", "stock_layout", function(v) return LABELS.s_grid[v] or v end, true),
              cyc("線圖顯示", "stock_show_chart", function(v) return LABELS.s_chart[v] or v end) },
            { cyc("報價更新", "stock_refresh_sec", function(v) return LABELS.s_sec[v] or (tostring(v) .. "秒") end),
              { text = "自訂股票代號 ▸", callback = function() app:showSlotListDialog(ctx) end } },
            { { text = "走勢圖細項 ▸", callback = function() app:showChartOptionsDialog(ctx) end },
              tog("看盤更新時間", "stock_show_updated") },
            { tog("看盤底部說明", "stock_show_hint"),
              { text = "立即強制刷新報價",
                callback = function()
                    ctx.prefs_dirty = false; ctx.quote_cache = {}; ctx.quote_fetched_at = 0; ctx.stock_sig = nil
                    app:closeSettingsDialog(ctx)
                    app:showDashboard(ctx, true, "full", true, false)
                end } },
        }
    elseif page == 5 then
        return {
            { { text = "主時段開始：" .. tostring(prefs.sched_start), callback = function() app:closeSettingsDialog(ctx); app:promptEditTime(ctx, "sched_start", "主時段開始") end },
              { text = "主時段結束：" .. tostring(prefs.sched_end), callback = function() app:closeSettingsDialog(ctx); app:promptEditTime(ctx, "sched_end", "主時段結束") end } },
            { cyc("排程適用日", "sched_days", function(v) return LABELS.s_days[v] or v end, false, nil, true),
              cyc("主時段顯示", "sched_mode", function(v) return LABELS.s_mode[v] or v end, false, nil, true) },
            { cyc("其他時間", "other_mode", function(v) return LABELS.s_mode[v] or v end, false, nil, true),
              cyc("閒置回排程", "idle_return_sec", function(v) return (v > 0) and (v .. "秒") or "不自動回" end, false, nil, true) },
            { cyc("輪替頁面", "rotate_set", function(v) return LABELS.rot_set[v] or v end, false, nil, true),
              cyc("輪替間隔", "rotate_min", function(v) return v .. "分" end, false, nil, true) },
        }
    else
        return {
            { cyc("電子紙全刷", "full_refresh_every", function(v) return LABELS.full_rf[v] or (tostring(v) .. "次") end),
              cyc("設定收回", "settings_auto_close_sec", function(v) return (v > 0) and (v .. "秒") or "不自動關" end) },
            { cyc("亮燈秒數", "fl_auto_off_sec", function(v) return (v > 0) and (v .. "秒關") or "手動" end, false, function(v) if v == 0 then app:unscheduleKey(ctx, "fl_off_task") end end),
              cyc("亮燈亮度", "fl_touch_level", nil, false, function(v)
                  pcall(function() local pd = Device:hasFrontlight() and Device:getPowerDevice(); if pd and pd.setIntensity then pd:setIntensity(v) end end)
              end) },
            { tog("雲端自動同步", "cloud_config_auto"), tog("實體翻頁鍵", "page_keys") },
            { cyc("翻頁回今天", "nav_return_sec", function(v) return v .. "秒" end),
              cyc("天氣更新", "weather_refresh_min", function(v) return v .. "分" end) },
            { tog("追蹤 Log", "touch_log"),
              { text = "恢復出廠預設",
                callback = function()
                    reopen(function()
                        for k, v in pairs(DEFAULT_PREFS) do prefs[k] = (k == "custom_slots") and copySlots(v) or v end
                        ctx.weather_data = nil; ctx.weather_retry_after = nil; ctx.weather_failed = nil
                    end, true, true)
                end } },
            { { text = "一鍵回滾穩定版",
                callback = function()
                    app:closeSettingsDialog(ctx)
                    if type(ctx.rollbackToGood) == "function" then
                        ctx:rollbackToGood("使用者手動觸發回滾")
                    else
                        UIManager:show(InfoMessage:new{ text = "目前無可回滾備份", timeout = 3 })
                    end
                end },
              { text = "退出看板回書庫", callback = function() ctx.prefs_dirty = false; app:closeView(ctx, true, false) end } },
        }
    end
end

function App:showSettingsDialog(ctx)
    local app = self
    app:wakeFrontlight(ctx)
    app:closeSettingsDialog(ctx)
    ctx.settings_opening_at = nowTs()

    app:safeRun(ctx, "showSettingsDialog", function()
        local prefs = app:loadPrefs(ctx)
        local mode = ctx.settings_mode or "quick"
        local page = (ctx.settings_page and ctx.settings_page >= 1 and ctx.settings_page <= 6) and ctx.settings_page or 2

        local function reopen(mutator, need_fetch, sched_changed)
            mutator()
            ctx.prefs_dirty = true
            if need_fetch then ctx.prefs_need_fetch = true end
            if sched_changed then ctx.prefs_sched_changed = true end
            app:applyTextPrefs(prefs)
            app:showSettingsDialog(ctx)
        end
        local function cyc(label, key, fmt, need_fetch, extra, sched_changed)
            return {
                text = label .. "：" .. (fmt and fmt(prefs[key]) or tostring(prefs[key])),
                callback = function()
                    reopen(function()
                        prefs[key] = cycleOption(OPTS[key], prefs[key])
                        if extra then extra(prefs[key]) end
                    end, need_fetch, sched_changed)
                end,
            }
        end
        local function tog(label, key)
            return {
                text = label .. "：" .. (prefs[key] and "開" or "關"),
                callback = function() reopen(function() prefs[key] = not prefs[key] end) end,
            }
        end

        local rows = {}
        local title_txt
        if mode == "quick" then
            title_txt = "快速面板 " .. APP_VERSION .. "（暫停背景刷新）"
            rows[#rows + 1] = {
                { text = "切看盤", callback = function() ctx.prefs_dirty = false; app:closeSettingsDialog(ctx); app:showDashboard(ctx, true, "full", true, false) end },
                { text = "切日曆", callback = function() ctx.prefs_dirty = false; app:closeSettingsDialog(ctx); ctx.manual_override = true; app:showYearCalendar(ctx, "full", false) end },
                { text = "放大3月", callback = function() ctx.prefs_dirty = false; app:closeSettingsDialog(ctx); ctx.manual_override = true; local n = os.date("*t"); app:showThreeMonthCalendar(ctx, n.year, n.month, "full", false) end },
            }
            rows[#rows + 1] = {
                { text = (prefs.cal_layout == "year_12" and "●" or "") .. "整年12月", callback = function() reopen(function() prefs.cal_layout = "year_12"; prefs.clock_height_pct = 0 end) end },
                { text = (prefs.cal_layout == "months_9" and "●" or "") .. "9月+鐘", callback = function() reopen(function() prefs.cal_layout = "months_9"; prefs.clock_height_pct = 0 end) end },
                { text = (prefs.cal_layout == "months_6" and "●" or "") .. "半年+鐘", callback = function() reopen(function() prefs.cal_layout = "months_6"; prefs.clock_height_pct = 0 end) end },
                { text = (prefs.cal_layout == "months_3" and "●" or "") .. "3月+大鐘", callback = function() reopen(function() prefs.cal_layout = "months_3"; prefs.clock_height_pct = 0 end) end },
            }
            if prefs.cal_layout ~= "year_12" then
                rows[#rows + 1] = {
                    cyc("時鐘樣式", "clock_style", function(v) return LABELS.clk_sty[v] or v end),
                    cyc("時鐘位置", "clock_pos", function(v) return LABELS.clk_pos[v] or v end),
                }
            end
            rows[#rows + 1] = {
                cyc("看盤格數", "stock_layout", function(v) return LABELS.s_grid[v] or v end, true),
                cyc("線圖", "stock_show_chart", function(v) return LABELS.s_chart[v] or v end),
            }
            rows[#rows + 1] = {
                { text = "套用雲端 config.json",
                  callback = function()
                      app:closeSettingsDialog(ctx)
                      local ok, msg = app:syncCloudConfig(ctx, true)
                      UIManager:show(InfoMessage:new{ text = msg, timeout = 3 })
                      if ok then app:showScheduledView(ctx, "full") end
                  end },
                { text = "立即刷新畫面",
                  callback = function()
                      ctx.prefs_dirty = false; ctx.weather_data = nil; ctx.weather_retry_after = nil; ctx.weather_failed = nil
                      ctx.quote_cache = {}; ctx.sym_alias = {}; ctx.stock_sig = nil; ctx._clk_sz_cache = nil
                      app:closeSettingsDialog(ctx)
                      app:safeRun(ctx, "manual_wx", function() app:refreshWeatherIfDue(ctx) end)
                      app:redrawCurrentView(ctx, "full", true)
                  end },
            }
            rows[#rows + 1] = {
                { text = "進階六分頁設定 ▸", callback = function() ctx.settings_mode = "advanced"; app:showSettingsDialog(ctx) end },
            }
            rows[#rows + 1] = { { text = "完成並套用", callback = function() app:finishSettings(ctx) end } }
        else
            title_txt = "進階設定 " .. APP_VERSION .. "（關閉時存檔）"
            local function tab(n, lbl)
                return { text = (page == n) and ("●" .. lbl) or lbl, callback = function() ctx.settings_page = n; app:showSettingsDialog(ctx) end }
            end
            rows[#rows + 1] = { tab(1, "頂列"), tab(2, "時鐘"), tab(3, "日曆"), tab(4, "看盤"), tab(5, "排程"), tab(6, "系統") }
            for _, r in ipairs(app:buildAdvancedPageRows(ctx, prefs, page, reopen, cyc, tog)) do
                rows[#rows + 1] = r
            end
            rows[#rows + 1] = {
                { text = "◂ 返回快速面板", callback = function() ctx.settings_mode = "quick"; app:showSettingsDialog(ctx) end },
                { text = "完成並套用", callback = function() app:finishSettings(ctx) end },
            }
        end

        local dialog = ButtonDialog:new{
            title = title_txt, title_align = "center",
            tap_close_callback = function() app:onSettingsClosed(ctx) end,
            buttons = rows,
        }
        local shown_at
        local orig_tap_close = dialog.onTapClose
        if orig_tap_close then
            dialog.onTapClose = function(self_, a, g)
                if shown_at and (nowTs() - shown_at) < 0.8 then return true end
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
            local auto_sec = tonumber(prefs.settings_auto_close_sec) or 0
            if auto_sec > 0 then
                ctx.settings_idle = function()
                    ctx.settings_idle = nil
                    if ctx.settings_dialog == dialog then app:finishSettings(ctx) end
                end
                UIManager:scheduleIn(auto_sec, ctx.settings_idle)
            end
        end)
    end)
end

-- 頂部狀態列（含可局部刷新頂列時鐘元件與電量%）
function App:getHeaderHeight(ctx)
    local sz = self:loadPrefs(ctx).top_font_size or 19
    return Screen:scaleBySize(math.max(46, math.floor(sz * 2.1 + 8)))
end

function App:computeTopCenterText(ctx, prefs)
    local now = os.date("*t")
    if ctx.current_mode == "year_cal" and (prefs.cal_layout or "year_12") ~= "year_12" then
        if ctx.year_view and ctx.year_view ~= now.year then
            return string.format("【%d年】", ctx.year_view)
        end
        return ""
    end
    local dt_parts = {}
    if ctx.current_mode == "year_cal" and ctx.year_view and ctx.year_view ~= now.year then
        dt_parts[#dt_parts + 1] = string.format("【%d年】", ctx.year_view)
    end
    local dc = ""
    if prefs.top_show_date then dc = string.format("%02d/%02d", now.month, now.day) end
    if prefs.top_show_wday then dc = dc .. string.format("(%s)", WDAY_ZH[now.wday] or "") end
    if dc ~= "" then dt_parts[#dt_parts + 1] = dc end
    if prefs.top_show_time then dt_parts[#dt_parts + 1] = self:formatTime12(now) end
    local left_txt = table.concat(dt_parts, " ")
    local wx_txt = self:getWeatherText(ctx, false, true)
    if left_txt ~= "" and wx_txt ~= "" then return left_txt .. " | " .. wx_txt
    elseif left_txt ~= "" then return left_txt
    elseif wx_txt ~= "" then return wx_txt
    else return "·" end
end

function App:buildTopBar(ctx, grid_w, header_h, btn_w, left_label, right_label)
    local app = self
    local prefs = self:loadPrefs(ctx)
    local bar_h = header_h - Screen:scaleBySize(4)
    local has_left  = (left_label ~= nil and left_label ~= "")
    local bat_txt   = (not right_label) and self:getBatteryText(prefs) or nil
    local has_right = (right_label ~= nil and right_label ~= "")
    local has_right_slot = has_right or (bat_txt ~= nil)
    local true_center = (prefs.top_align ~= "fill_center")

    local pad_l = (true_center and (not has_left) and has_right_slot)
    local pad_r = (true_center and has_left and (not has_right_slot))
    local mid_w = math.max(80, grid_w - ((has_left or pad_l) and btn_w or 0) - ((has_right_slot or pad_r) and btn_w or 0))
    local top_sz = prefs.top_font_size or 19

    local function navBtn(txt)
        return FrameContainer:new{
            width = btn_w, height = bar_h, padding = 0,
            bordersize = Screen:scaleBySize(2), color = Blitbuffer.COLOR_BLACK, background = Blitbuffer.COLOR_WHITE,
            CenterContainer:new{
                dimen = Geom:new{ w = btn_w, h = bar_h },
                TextWidget:new{ text = txt, face = getFace(math.min(21, math.max(16, top_sz))), bold = true },
            },
        }
    end

    local TopClock = Widget:extend{ width = mid_w, height = bar_h }
    function TopClock:getSize() return Geom:new{ w = self.width, h = self.height } end
    function TopClock:paintTo(bb, x, y)
        local widget_self = self
        app:safeRun(ctx, "TopClock:paintTo", function()
            widget_self._paint_rect = Geom:new{ x = x, y = y, w = widget_self.width, h = widget_self.height }
            bb:paintRect(x, y, widget_self.width, widget_self.height, Blitbuffer.COLOR_WHITE)
            local txt = app:computeTopCenterText(ctx, prefs)
            if not txt or txt == "" then return end
            local tw = TextWidget:new{
                text = txt, face = getFace(top_sz), bold = prefs.cal_bold,
                max_width = math.max(20, widget_self.width - Screen:scaleBySize(6)),
            }
            local sz = tw:getSize()
            tw:paintTo(bb, x + math.max(0, math.floor((widget_self.width - sz.w) / 2)), y + math.max(0, math.floor((widget_self.height - sz.h) / 2)))
            if tw.free then tw:free() end
        end)
    end
    local top_mid = TopClock:new{}
    ctx.top_clock_widget = top_mid

    local bar = HorizontalGroup:new{ align = "center" }
    if has_left then table.insert(bar, navBtn(left_label))
    elseif pad_l then table.insert(bar, HorizontalSpan:new{ width = btn_w }) end
    table.insert(bar, top_mid)
    if has_right then
        table.insert(bar, navBtn(right_label))
    elseif bat_txt then
        table.insert(bar, FrameContainer:new{
            width = btn_w, height = bar_h, padding = 0, bordersize = 0, background = Blitbuffer.COLOR_WHITE,
            CenterContainer:new{
                dimen = Geom:new{ w = btn_w, h = bar_h },
                TextWidget:new{ text = bat_txt, face = getFace(math.min(20, math.max(15, top_sz))), bold = true },
            },
        })
    elseif pad_r then
        table.insert(bar, HorizontalSpan:new{ width = btn_w })
    end
    return bar, has_left, has_right
end

-- 類小米電子紙大數字時鐘元件（中間冒號 : 改為幾何像素置中雙點，絕不偏移）
function App:buildClockPanelWidget(ctx, prefs, panel_w, panel_h, overlay_top_bar, left_btn_w)
    local app = self
    local ClockPanel = Widget:extend{ width = panel_w, height = panel_h }
    function ClockPanel:getSize() return Geom:new{ w = self.width, h = self.height } end
    function ClockPanel:paintTo(bb, x, y)
        local self = self
        app:safeRun(ctx, "ClockPanel:paintTo", function()
        self._paint_rect = Geom:new{ x = x, y = y, w = self.width, h = self.height }
        bb:paintRect(x, y, self.width, self.height, Blitbuffer.COLOR_WHITE)

        local now = os.date("*t")
        local h_num = now.hour
        local ampm = ""
        if prefs.clock_24h == false then
            ampm = (h_num >= 12) and "PM" or "AM"
            h_num = h_num % 12
            if h_num == 0 then h_num = 12 end
        end
        local hh_s = string.format("%02d", h_num)
        local mm_s = string.format("%02d", now.min)

        local dpos = prefs.clock_date_pos or "bl"
        local wpos = prefs.clock_wx_pos or "br"
        local sub_sz = prefs.clock_sub_size or 18
        local has_top = (dpos == "tl" or dpos == "tr" or dpos == "tc" or wpos == "tl" or wpos == "tr" or wpos == "tc")
        local has_bot = (dpos == "bl" or dpos == "br" or dpos == "bc" or wpos == "bl" or wpos == "br" or wpos == "bc")

        local sub_face = getFace(sub_sz)
        local sub_h = Screen:scaleBySize(math.floor(sub_sz * 1.45))
        local top_safe = has_top and (sub_h + Screen:scaleBySize(4)) or Screen:scaleBySize(2)
        local bot_safe = has_bot and (sub_h + Screen:scaleBySize(4)) or Screen:scaleBySize(2)
        local avail_h = math.max(30, self.height - top_safe - bot_safe)

        local y_off = math.max(-50, math.min(50, tonumber(prefs.clock_y_offset) or -15))
        local norm = (y_off + 50) / 100
        local btn_h_ov = Screen:scaleBySize(38)
        local eff_top_safe = top_safe
        local side_pad = Screen:scaleBySize(12)
        -- 浮動頂列模式：若靠上且尚未留上角落文字，僅在極靠上時才避開左右鈕寬度，避免往上一點就突然縮字
        if overlay_top_bar and (not has_top) and norm < 0.12 then
            side_pad = left_btn_w * 2 + Screen:scaleBySize(16)
        elseif overlay_top_bar and (not has_top) and norm < 0.30 then
            eff_top_safe = math.max(top_safe, btn_h_ov + Screen:scaleBySize(4))
        end
        local c_avail_h = math.max(30, self.height - eff_top_safe - bot_safe)
        local avail_w = math.max(100, self.width - side_pad)

        -- 預設一律左右橫排，僅使用者明確選 "stacked" 才改上下直排
        local eff_style = (prefs.clock_style == "stacked") and "stacked" or "horizontal"

        local tight = (prefs.clock_tight ~= false)
        local fill_pct = math.max(40, math.min(110, tonumber(prefs.clock_fill_pct) or 100))
        local sz_key = string.format("%s|%d|%d|%d|%d|%d|%s", eff_style, avail_w, c_avail_h, fill_pct, tight and 1 or 0, (ampm ~= "") and 1 or 0, FACE_NAME)
        ctx._clk_sz_cache = ctx._clk_sz_cache or {}
        local cached_sz = ctx._clk_sz_cache[sz_key]

        local function measureProbe()
            local probe_sz = 100
            local p_tw = TextWidget:new{ text = "88", face = getFaceRaw(probe_sz), bold = true }
            local p_sz = p_tw:getSize()
            if p_tw.free then p_tw:free() end
            return probe_sz, p_sz
        end

        if eff_style == "stacked" then
            -- 直排雙層超大數字時鐘：上排 HH、下排 MM，吃滿整個直向電子紙高度
            local final_sz = cached_sz
            if not final_sz then
                local probe_sz, p_sz = measureProbe()
                local ref_w = math.max(10, p_sz.w + (ampm ~= "" and p_sz.w * 0.34 or 0))
                local line_ink_ref = math.max(10, p_sz.h * 0.76)
                local ref_h = line_ink_ref * 2.12
                local full_sz = math.min(probe_sz * (avail_w * 0.94 / ref_w), probe_sz * (c_avail_h * 0.94 / ref_h))
                final_sz = math.max(24, math.min(340, math.floor(full_sz * (fill_pct / 100))))
                ctx._clk_sz_cache[sz_key] = final_sz
            end

            local hh_tw = TextWidget:new{ text = hh_s, face = getFaceRaw(final_sz), bold = true }
            local mm_tw = TextWidget:new{ text = mm_s, face = getFaceRaw(final_sz), bold = true }
            local hh_sz, mm_sz = hh_tw:getSize(), mm_tw:getSize()
            local max_w = math.max(hh_sz.w, mm_sz.w)
            local ink_h = math.floor(hh_sz.h * 0.72)
            local row_gap = math.max(Screen:scaleBySize(4), math.floor(ink_h * 0.12))
            local block_h = ink_h * 2 + row_gap
            if max_w > avail_w or block_h > c_avail_h then
                local ratio = math.min(avail_w / math.max(1, max_w), c_avail_h / math.max(1, block_h)) * 0.97
                final_sz = math.max(20, math.floor(final_sz * ratio))
                if hh_tw.free then hh_tw:free() end
                if mm_tw.free then mm_tw:free() end
                hh_tw = TextWidget:new{ text = hh_s, face = getFaceRaw(final_sz), bold = true }
                mm_tw = TextWidget:new{ text = mm_s, face = getFaceRaw(final_sz), bold = true }
                hh_sz, mm_sz = hh_tw:getSize(), mm_tw:getSize()
                ink_h = math.floor(hh_sz.h * 0.72)
                row_gap = math.max(Screen:scaleBySize(4), math.floor(ink_h * 0.12))
                block_h = ink_h * 2 + row_gap
            end

            local free_y = math.max(0, c_avail_h - block_h)
            local box_top = y + eff_top_safe + math.floor(free_y * norm)
            local asc_pad = math.floor(hh_sz.h * 0.13)
            local hh_x = x + math.max(2, math.floor((self.width - hh_sz.w) / 2))
            local mm_x = x + math.max(2, math.floor((self.width - mm_sz.w) / 2))
            local top_draw_y = math.max(y, box_top - asc_pad)
            hh_tw:paintTo(bb, hh_x, top_draw_y)
            mm_tw:paintTo(bb, mm_x, math.max(y, top_draw_y + ink_h + row_gap))
            if ampm ~= "" then
                local am_tw = TextWidget:new{ text = ampm, face = getFaceRaw(math.max(12, math.floor(final_sz * 0.22))), bold = true }
                local am_sz = am_tw:getSize()
                am_tw:paintTo(bb, math.min(x + self.width - am_sz.w - 4, mm_x + mm_sz.w + Screen:scaleBySize(6)), box_top + block_h - am_sz.h)
                if am_tw.free then am_tw:free() end
            end
            if hh_tw.free then hh_tw:free() end
            if mm_tw.free then mm_tw:free() end
        else
            -- 橫排經典小米大數字時鐘（中間冒號 : 改為幾何像素置中雙點，絕不偏移）
            local colon_ratio = tight and 0.20 or 0.28
            local final_sz = cached_sz
            if not final_sz then
                local probe_sz, p_sz = measureProbe()
                local ref_w = math.max(10, p_sz.w * (2.0 + colon_ratio) + (ampm ~= "" and p_sz.w * 0.52 or 0))
                local ref_h = math.max(10, p_sz.h * 0.78)
                local full_sz = math.min(probe_sz * (avail_w * 0.95 / ref_w), probe_sz * (c_avail_h * 0.95 / ref_h))
                final_sz = math.max(20, math.min(280, math.floor(full_sz * (fill_pct / 100))))
                ctx._clk_sz_cache[sz_key] = final_sz
            end

            local hh_tw = TextWidget:new{ text = hh_s, face = getFaceRaw(final_sz), bold = true }
            local mm_tw = TextWidget:new{ text = mm_s, face = getFaceRaw(final_sz), bold = true }
            local hh_sz, mm_sz = hh_tw:getSize(), mm_tw:getSize()
            local am_tw, am_sz = nil, nil
            if ampm ~= "" then
                am_tw = TextWidget:new{ text = ampm, face = getFaceRaw(math.max(12, math.floor(final_sz * 0.26))), bold = true }
                am_sz = am_tw:getSize()
            end

            local colon_w = math.max(Screen:scaleBySize(10), math.floor(hh_sz.w * colon_ratio))
            local total_w = hh_sz.w + colon_w + mm_sz.w + (am_sz and (am_sz.w + Screen:scaleBySize(6)) or 0)
            if total_w > avail_w then
                final_sz = math.max(20, math.floor(final_sz * (avail_w / total_w) * 0.97))
                if hh_tw.free then hh_tw:free() end
                if mm_tw.free then mm_tw:free() end
                if am_tw and am_tw.free then am_tw:free() end
                hh_tw = TextWidget:new{ text = hh_s, face = getFaceRaw(final_sz), bold = true }
                mm_tw = TextWidget:new{ text = mm_s, face = getFaceRaw(final_sz), bold = true }
                hh_sz, mm_sz = hh_tw:getSize(), mm_tw:getSize()
                if ampm ~= "" then
                    am_tw = TextWidget:new{ text = ampm, face = getFaceRaw(math.max(12, math.floor(final_sz * 0.26))), bold = true }
                    am_sz = am_tw:getSize()
                end
                colon_w = math.max(Screen:scaleBySize(10), math.floor(hh_sz.w * colon_ratio))
                total_w = hh_sz.w + colon_w + mm_sz.w + (am_sz and (am_sz.w + Screen:scaleBySize(6)) or 0)
            end

            local ink_h = math.floor(hh_sz.h * 0.72)
            local free_y = math.max(0, c_avail_h - ink_h)
            local draw_x = x + math.max(2, math.floor((self.width - total_w) / 2))
            local box_top = y + eff_top_safe + math.floor(free_y * norm)
            local text_y = math.max(y, box_top - math.floor(hh_sz.h * 0.13))

            hh_tw:paintTo(bb, draw_x, text_y)
            mm_tw:paintTo(bb, draw_x + hh_sz.w + colon_w, text_y)
            if am_tw and am_sz then
                am_tw:paintTo(bb, draw_x + hh_sz.w + colon_w + mm_sz.w + Screen:scaleBySize(6), box_top + ink_h - am_sz.h)
            end

            local dot = math.max(Screen:scaleBySize(5), math.floor(ink_h * 0.15))
            local cx = draw_x + hh_sz.w + math.floor((colon_w - dot) / 2)
            local colon_adj = math.max(-20, math.min(20, tonumber(prefs.clock_colon_y) or 0))
            local cy = text_y + math.floor(hh_sz.h * (0.46 + colon_adj * 0.01))
            local spread = math.max(dot + Screen:scaleBySize(2), math.floor(ink_h * 0.23))
            local d1_y = math.max(y, math.min(y + self.height - dot, cy - spread - math.floor(dot / 2)))
            local d2_y = math.max(y, math.min(y + self.height - dot, cy + spread - math.floor(dot / 2)))
            bb:paintRect(cx, d1_y, dot, dot, Blitbuffer.COLOR_BLACK)
            bb:paintRect(cx, d2_y, dot, dot, Blitbuffer.COLOR_BLACK)

            if hh_tw.free then hh_tw:free() end
            if mm_tw.free then mm_tw:free() end
            if am_tw and am_tw.free then am_tw:free() end
        end

        local function paintCorner(pos, txt)
            if not pos or pos == "off" or not txt or txt == "" then return end
            local tw = TextWidget:new{ text = txt, face = sub_face, bold = true, max_width = self.width - Screen:scaleBySize(12) }
            local sz = tw:getSize()
            local pad = Screen:scaleBySize(4)
            local px, py
            if pos == "tl" or pos == "bl" then px = x + pad
            elseif pos == "tr" or pos == "br" then px = x + self.width - sz.w - pad
            else px = x + math.floor((self.width - sz.w) / 2) end
            if pos == "tl" or pos == "tr" or pos == "tc" then py = y + pad
            else py = y + self.height - sz.h - pad end
            tw:paintTo(bb, px, py)
            if tw.free then tw:free() end
        end

        local date_str = string.format("%04d/%02d/%02d 週%s", now.year, now.month, now.day, WDAY_ZH[now.wday] or "")
        paintCorner(dpos, date_str)
        paintCorner(wpos, app:getWeatherText(ctx, false, true))

        if overlay_top_bar then
            local btn_h = Screen:scaleBySize(38)
            if prefs.top_show_left ~= false then
                local bx, by = x, y
                bb:paintRect(bx, by, left_btn_w, btn_h, Blitbuffer.COLOR_WHITE)
                local bw = Screen:scaleBySize(2)
                bb:paintRect(bx, by, left_btn_w, bw, Blitbuffer.COLOR_BLACK)
                bb:paintRect(bx, by + btn_h - bw, left_btn_w, bw, Blitbuffer.COLOR_BLACK)
                bb:paintRect(bx, by, bw, btn_h, Blitbuffer.COLOR_BLACK)
                bb:paintRect(bx + left_btn_w - bw, by, bw, btn_h, Blitbuffer.COLOR_BLACK)
                local lt = TextWidget:new{ text = "看盤", face = getFace(18), bold = true }
                local lsz = lt:getSize()
                lt:paintTo(bb, bx + math.floor((left_btn_w - lsz.w) / 2), by + math.floor((btn_h - lsz.h) / 2))
                if lt.free then lt:free() end
            end
            local bat = app:getBatteryText(prefs)
            if bat then
                local bt = TextWidget:new{ text = bat, face = getFace(18), bold = true }
                local bsz = bt:getSize()
                bt:paintTo(bb, x + self.width - bsz.w - Screen:scaleBySize(4), y + math.max(0, math.floor((btn_h - bsz.h) / 2)))
                if bt.free then bt:free() end
            end
        end
        end)
    end
    local widget = ClockPanel:new{}
    ctx.clock_panel_widget = widget
    return widget
end

-- 日曆繪製元件（空白格免建 TextWidget，預查整月假日旗標）
function App:buildWeekdayRow(prefs, cell_w, wk_h, font_sz, c_wknd_fg, c_wknd_bg)
    local labels = (prefs.wd_style == "en") and WDAY_EN or WDAY_ZH
    local row = HorizontalGroup:new{ align = "center" }
    for i, wn in ipairs(labels) do
        local is_wknd = (i == 1 or i == 7)
        local wk_fg = (prefs.style_mode == "classic" and is_wknd) and Blitbuffer.COLOR_GRAY
            or ((prefs.style_mode == "high_contrast" and is_wknd) and c_wknd_fg or Blitbuffer.COLOR_BLACK)
        local wk_bg = (prefs.style_mode == "high_contrast" and is_wknd) and c_wknd_bg or Blitbuffer.COLOR_WHITE
        table.insert(row, FrameContainer:new{
            width = cell_w, height = wk_h, padding = 0, bordersize = 0, background = wk_bg,
            CenterContainer:new{
                dimen = Geom:new{ w = cell_w, h = wk_h },
                TextWidget:new{ text = wn, face = getFace(font_sz), bold = true, fgcolor = wk_fg },
            },
        })
    end
    return row
end

function App:buildDayCell(prefs, w, h, text_str, font_size, valid, is_today, is_rest_day, is_national_holiday)
    if not valid then
        return BlankBox:new{ width = w, height = h }
    end
    local style = prefs.style_mode or "high_contrast"
    local bg, fg, border, b_color = Blitbuffer.COLOR_WHITE, Blitbuffer.COLOR_BLACK, 0, Blitbuffer.COLOR_BLACK
    if is_today then
        bg, fg = Blitbuffer.COLOR_BLACK, Blitbuffer.COLOR_WHITE
    elseif is_rest_day then
        if style == "high_contrast" then
            bg = gray8(prefs.wknd_bg_hex or DEFAULT_PREFS.wknd_bg_hex)
            fg = gray8(prefs.wknd_fg_hex or DEFAULT_PREFS.wknd_fg_hex)
            if is_national_holiday then border = 1 end
        elseif style == "pure_black" then
            border = is_national_holiday and 2 or 1
            b_color = is_national_holiday and Blitbuffer.COLOR_BLACK or COLOR_BASELINE
        else
            fg = Blitbuffer.COLOR_GRAY
            if is_national_holiday then border = 1; b_color = Blitbuffer.COLOR_GRAY end
        end
    end
    return FrameContainer:new{
        width = w, height = h, padding = 0, bordersize = border, color = b_color, background = bg,
        CenterContainer:new{
            dimen = Geom:new{ w = math.max(4, w - border * 2), h = math.max(4, h - border * 2) },
            TextWidget:new{ text = text_str, face = getFace(font_size), bold = prefs.cal_bold, fgcolor = fg },
        },
    }
end

function App:appendMonthDays(ctx, m_box, prefs, year, m, dim, first_wday, is_cur_ym, today_day, cell_w, cell_h, font_sz)
    local flags = self:buildMonthFlags(ctx, year, m, dim)
    local d_row = HorizontalGroup:new{ align = "center" }
    for slot = 1, 42 do
        local d_num = slot - (first_wday - 1)
        local valid = (d_num >= 1 and d_num <= dim)
        local is_today = (is_cur_ym and valid and d_num == today_day)
        local is_wknd = (slot % 7 == 1 or slot % 7 == 0)
        local is_rest, is_hol = false, false
        if valid then
            local fl = flags[d_num]
            is_hol = (fl and fl.h ~= nil)
            is_rest = is_hol or (is_wknd and not (fl and fl.mk))
        end
        table.insert(d_row, self:buildDayCell(prefs, cell_w, cell_h, valid and tostring(d_num) or "", font_sz, valid, is_today, is_rest, is_hol))
        if slot % 7 == 0 then
            table.insert(m_box, d_row)
            d_row = HorizontalGroup:new{ align = "center" }
        end
    end
end

function App:mountView(ctx, opts)
    local app = self
    local sw, sh = Screen:getWidth(), Screen:getHeight()
    local top_hit_bottom = opts.pad_y + opts.header_h + Screen:scaleBySize(44)
    local left_lim  = opts.has_left and (opts.pad_x + opts.btn_w + Screen:scaleBySize(12)) or 0
    local right_lim = opts.has_right and (sw - opts.pad_x - opts.btn_w - Screen:scaleBySize(12)) or sw

    local view = InputContainer:new{
        key_events = opts.with_page_keys and pageKeyEvents() or nil,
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
            local n = select("#", ...)
            local args = { ... }
            local ok, res = app:safeRun(ctx, tag, function() return fn(unpack(args, 1, n)) end)
            if ok then return res end
            return true
        end
    end

    view.onTapTopSettings = guard("TapTop", function(_, arg, ges)
        if app:swallowTouch(ctx, "TapTop", arg, ges) then return true end
        app:openSettingsDeferred(ctx, "quick")
        return true
    end)
    view.onHoldTopSettings = guard("HoldTop", function(_, arg, ges)
        if app:swallowTouch(ctx, "HoldTop", arg, ges) then return true end
        app:openSettingsDeferred(ctx, "quick")
        return true
    end)
    view.onTapBody = guard(opts.tag, function(_, arg, ges)
        if app:swallowTouch(ctx, opts.tag, arg, ges) then return true end
        app:wakeFrontlight(ctx)
        local px, py = extractTouchPos(arg, ges)
        if px and py and py <= top_hit_bottom then
            if opts.has_left and px <= left_lim then
                if opts.on_left then opts.on_left() end
                return true
            elseif opts.has_right and px >= right_lim then
                if opts.on_right then opts.on_right() end
                return true
            else
                app:openSettingsDeferred(ctx, "quick")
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
    app:armExactMinuteTick(ctx)
    if not opts.is_clock_tick then
        if opts.arm_idle then app:resetIdleTimer(ctx) end
        if opts.arm_nav then app:armNavReset(ctx) end
    end
end

-- 股票抓取（Yahoo Finance 1m/5m，支援 2/4/6/8/12 格與純報價模式）
function App:fetchQuoteWithChart(ctx, item, force_fetch, need_series, tight_to)
    local key = item.code
    ctx.quote_cache = ctx.quote_cache or {}
    ctx.sym_alias = ctx.sym_alias or {}
    -- 熔斷或僅讀快取模式：force_fetch == false 時絕不連網，避免無快取時穿透卡死 UI
    if not force_fetch then
        local cached = ctx.quote_cache[key]
        return cached, (cached ~= nil)
    end
    local real = ctx.sym_alias[key] or key
    local q, ok, reachable = self:_fetchQuoteSym(ctx, item, real, key, need_series, tight_to)
    if ok then return q, true end
    -- 上市 .TW 有收到伺服器回應（含 HTTP 404）卻查無資料 → 改試上櫃 .TWO 並記住別名
    if reachable and real == key then
        local alt = otcAlt(key)
        if alt then
            q, ok = self:_fetchQuoteSym(ctx, item, alt, key, need_series, tight_to)
            if ok then
                ctx.sym_alias[key] = alt
                touchLog(ctx, "sym_alias", key .. " -> " .. alt)
                return q, true
            end
        end
    end
    return nil, false
end

-- symbol=實際查詢代號；key=快取/設定用的原始代號。第三個回傳值：是否收到任何 HTTP 狀態碼回應
function App:_fetchQuoteSym(ctx, item, symbol, key, need_series, tight_to)
    local reachable = false
    local enc_sym = urlEncode(symbol)
    local ivls = need_series and { "1m", "5m" } or { "5m", "15m" }
    local urls = {
        "https://query1.finance.yahoo.com/v8/finance/chart/" .. enc_sym .. "?interval=" .. ivls[1] .. "&range=1d&includePrePost=false",
        "https://query2.finance.yahoo.com/v8/finance/chart/" .. enc_sym .. "?interval=" .. ivls[2] .. "&range=1d&includePrePost=false",
    }

    for _, url in ipairs(urls) do
        local body, http_code = self:httpGet(url, false, 3, 6)
        if type(http_code) == "number" then
            reachable = true
            -- 若伺服器明確回傳 404（代號不存在於此市場），不必再打第二個 query2 網址
            if http_code == 404 then break end
        end
        if body and body ~= "" then
            local ok, data = pcall(json.decode, body)
            if ok and data and data.chart and data.chart.result and data.chart.result[1] then
                local res = data.chart.result[1]
                local meta = res.meta or {}
                local price = meta.regularMarketPrice
                local prev  = meta.chartPreviousClose or meta.previousClose
                if type(price) == "number" and type(prev) == "number" and prev > 0 then
                    local diff = price - prev
                    local pct  = (diff / prev) * 100
                    local m_ts = type(meta.regularMarketTime) == "number" and meta.regularMarketTime or os.time()
                    local gmt_off = type(meta.gmtoffset) == "number" and meta.gmtoffset or 28800
                    local reg = meta.currentTradingPeriod and meta.currentTradingPeriod.regular or nil
                    local sess_start = (reg and type(reg.start) == "number") and reg.start or nil
                    local sess_end   = (reg and type(reg["end"]) == "number") and reg["end"] or nil
                    if (not sess_start or not sess_end or sess_end <= sess_start) and (symbol == "^TWII" or symbol:match("%.TWO?$")) then
                        local d = os.date("*t", m_ts)
                        sess_start = os.time{ year = d.year, month = d.month, day = d.day, hour = 9, min = 0, sec = 0 }
                        sess_end   = os.time{ year = d.year, month = d.month, day = d.day, hour = 13, min = 30, sec = 0 }
                    end

                    local series, points = {}, {}
                    if need_series then
                        local timestamps = res.timestamp or {}
                        local q_ind = res.indicators and res.indicators.quote and res.indicators.quote[1] or {}
                        local closes = q_ind.close or {}
                        local vols   = q_ind.volume or {}
                        for i = 1, #timestamps do
                            local c, t = closes[i], timestamps[i]
                            if type(c) == "number" and type(t) == "number" then
                                series[#series + 1] = { ts = t, close = c, vol = (type(vols[i]) == "number" and vols[i] >= 0) and vols[i] or 0 }
                                points[#points + 1] = c
                            end
                        end
                    end
                    if #series == 0 then
                        series = { { ts = sess_start or (m_ts - 60), close = prev, vol = 0 }, { ts = m_ts, close = price, vol = 0 } }
                        points = { prev, price }
                    elseif math.abs(series[#series].close - price) > 0.0001 then
                        local append_ts = m_ts
                        if series[#series].ts and append_ts < series[#series].ts then append_ts = series[#series].ts end
                        series[#series + 1] = { ts = append_ts, close = price, vol = 0 }
                        points[#points + 1] = price
                    end

                    local high_v, low_v = points[1], points[1]
                    for _, v in ipairs(points) do
                        if v > high_v then high_v = v end
                        if v < low_v then low_v = v end
                    end
                    if type(meta.regularMarketDayHigh) == "number" and meta.regularMarketDayHigh > high_v then high_v = meta.regularMarketDayHigh end
                    if type(meta.regularMarketDayLow) == "number" and meta.regularMarketDayLow > 0 and meta.regularMarketDayLow < low_v then low_v = meta.regularMarketDayLow end

                    local m_date = os.date("%Y-%m-%d", m_ts)
                    local m_str  = os.date("%m/%d %H:%M", m_ts)
                    local is_flat = math.abs(diff) < 0.0001
                    local q = {
                        name        = item.name or (symbol:gsub("%.TWO?$", "")),
                        code        = key,
                        arrow       = is_flat and "─" or ((diff > 0) and "▲" or "▼"),
                        is_up       = (diff > 0),
                        is_flat     = is_flat,
                        diff        = diff,
                        pct         = pct,
                        price       = string.format("%.2f", price),
                        change      = string.format("%+.2f (%+.2f%%)", diff, pct),
                        change_diff = string.format("%+.2f", diff),
                        change_pct  = string.format("%+.2f%%", pct),
                        prev        = prev,
                        high        = high_v,
                        low         = low_v,
                        points      = points,
                        series      = series,
                        sess_start  = sess_start,
                        sess_end    = sess_end,
                        gmt_offset  = gmt_off,
                        market_time = m_ts,
                        market_date = m_date,
                        market_str  = m_str,
                    }
                    ctx.quote_cache[key] = q
                    ctx.quote_fetched_at = os.time()
                    ctx.quote_updated_str = self:formatTime12(os.date("*t"))
                    if key == FIXED_TWII.code or not ctx.quote_market_date then
                        ctx.quote_market_date = m_date
                        ctx.quote_market_str  = m_str
                    end
                    return q, true, true
                end
            end
        end
    end
    return nil, false, reachable
end

local function fmtChartPrice(val, ref_prev, compact)
    if (ref_prev or 0) >= 1000 then
        return compact and string.format("%.0f", val) or string.format("%.2f", val)
    end
    return compact and string.format("%.1f", val) or string.format("%.2f", val)
end

local function fmtChartVol(v)
    if v >= 1e8 then return (v >= 1e9) and string.format("%.0f億", v / 1e8) or string.format("%.1f億", v / 1e8)
    elseif v >= 1e4 then return (v >= 1e5) and string.format("%.0f萬", v / 1e4) or string.format("%.1f萬", v / 1e4)
    elseif v >= 1e3 then return string.format("%.1fK", v / 1e3) end
    return string.format("%.0f", v)
end

function App:buildChartWidget(prefs, quote, chart_w, chart_h, compact)
    local prev_close = quote.prev or 100
    local series = quote.series or { { ts = nil, close = prev_close, vol = 0 }, { ts = nil, close = prev_close, vol = 0 } }
    local full_day  = (prefs.chart_full_day ~= false)
    local sym_y     = (prefs.chart_sym_y ~= false)
    local show_y    = (prefs.chart_show_yaxis ~= false)
    local show_x    = (prefs.chart_show_xaxis ~= false)
    local show_grid = (prefs.chart_show_grid ~= false)
    local show_hl   = (prefs.chart_show_hl ~= false) and (not compact or chart_h >= Screen:scaleBySize(95))
    local show_vol  = (prefs.chart_show_vol ~= false) and (not compact or chart_h >= Screen:scaleBySize(105))

    local sess_start, sess_end, gmt_off = quote.sess_start, quote.sess_end, quote.gmt_offset or 28800
    local use_ts = full_day and sess_start and sess_end and (sess_end > sess_start) and (series[1].ts ~= nil)
    local sess_span = use_ts and (sess_end - sess_start) or 1

    local hi_v, lo_v, hi_idx, lo_idx, max_vol = series[1].close, series[1].close, 1, 1, 0
    for i, pt in ipairs(series) do
        if pt.close > hi_v then hi_v = pt.close; hi_idx = i end
        if pt.close < lo_v then lo_v = pt.close; lo_idx = i end
        if (pt.vol or 0) > max_vol then max_vol = pt.vol end
    end

    local min_v, max_v
    if sym_y then
        local dev = math.max(math.abs(hi_v - prev_close), math.abs(lo_v - prev_close), math.max(0.05, math.abs(prev_close) * 0.002))
        local pad_dev = dev * (show_hl and 1.15 or 1.08)
        min_v, max_v = prev_close - pad_dev, prev_close + pad_dev
    else
        min_v, max_v = math.min(prev_close, lo_v), math.max(prev_close, hi_v)
        local sp = math.max(0.01, max_v - min_v)
        min_v, max_v = min_v - sp * 0.12, max_v + sp * 0.14
    end

    local axis_face = getFace(compact and 11 or 13)
    local hl_face   = getFace(compact and 11 or 14)
    local c_down_tx = gray8(0x55)

    local y_levels, left_w = {}, Screen:scaleBySize(compact and 4 or 6)
    if show_y then
        local raw_vals = sym_y and { max_v, (max_v + prev_close) * 0.5, prev_close, (prev_close + min_v) * 0.5, min_v } or { max_v, (max_v + min_v) * 0.5, min_v }
        local max_tw = 0
        for idx, val in ipairs(raw_vals) do
            local is_dn = sym_y and (idx > 3)
            local tw = TextWidget:new{ text = fmtChartPrice(val, prev_close, compact), face = axis_face, bold = not is_dn, fgcolor = is_dn and c_down_tx or Blitbuffer.COLOR_BLACK }
            local sz = tw:getSize()
            if sz.w > max_tw then max_tw = sz.w end
            y_levels[#y_levels + 1] = { val = val, tw = tw, w = sz.w, h = sz.h }
        end
        left_w = max_tw + Screen:scaleBySize(6)
    end

    local vol_max_tw = nil
    if show_vol and show_y and max_vol > 0 then
        vol_max_tw = TextWidget:new{ text = fmtChartVol(max_vol), face = axis_face, bold = false, fgcolor = c_down_tx }
        if vol_max_tw:getSize().w + Screen:scaleBySize(6) > left_w then left_w = vol_max_tw:getSize().w + Screen:scaleBySize(6) end
    end

    local x_ticks, bottom_h = {}, Screen:scaleBySize(compact and 4 or 6)
    if (show_x or show_grid) and use_ts then
        local max_xh = 0
        local start_loc, end_loc = sess_start + gmt_off, sess_end + gmt_off
        local h_loc = math.floor(start_loc / 3600) * 3600
        if h_loc < start_loc then h_loc = h_loc + 3600 end
        while h_loc <= end_loc do
            local tk = { frac = (h_loc - start_loc) / sess_span }
            if show_x then
                local tw = TextWidget:new{ text = string.format("%02d", math.floor((h_loc % 86400) / 3600)), face = axis_face, bold = true }
                local sz = tw:getSize()
                if sz.h > max_xh then max_xh = sz.h end
                tk.tw, tk.w, tk.h = tw, sz.w, sz.h
            end
            x_ticks[#x_ticks + 1] = tk
            h_loc = h_loc + 3600
        end
        if show_x and max_xh > 0 then bottom_h = max_xh + Screen:scaleBySize(4) end
    end

    local hi_tw, lo_tw = nil, nil
    if show_hl and #series >= 1 then
        hi_tw = TextWidget:new{ text = fmtChartPrice(hi_v, prev_close, compact), face = hl_face, bold = true }
        if (hi_v - lo_v) > 0.0001 then lo_tw = TextWidget:new{ text = fmtChartPrice(lo_v, prev_close, compact), face = hl_face, bold = true } end
    end

    local st = {
        series = series, prev_close = prev_close, min_v = min_v, max_v = max_v, span = math.max(0.0001, max_v - min_v),
        compact = compact, use_ts = use_ts, sess_start = sess_start, sess_span = sess_span,
        sym_y = sym_y, show_y = show_y, show_x = show_x, show_grid = show_grid, show_hl = show_hl,
        hl_mode = prefs.chart_hl_mode or "smart", show_vol = show_vol, left_w = left_w, bottom_h = bottom_h,
        max_vol = max_vol, hi_v = hi_v, lo_v = lo_v, hi_idx = hi_idx, lo_idx = lo_idx,
        y_levels = y_levels, x_ticks = x_ticks, vol_max_tw = vol_max_tw, hi_tw = hi_tw, lo_tw = lo_tw,
        c_grid = gray8(0xCC), c_frame = gray8(0x99), c_vol = gray8(0x55),
    }

    local ChartWidget = Widget:extend{ width = chart_w, height = chart_h, st = st }
    function ChartWidget:getSize() return Geom:new{ w = self.width, h = self.height } end
    function ChartWidget:paintTo(bb, x, y)
        local self = self
        local ok_p, err_p = xpcall(function()
        local s = self.st
        local pad_top, pad_right = Screen:scaleBySize(4), Screen:scaleBySize(4)
        local ox = x + s.left_w
        local w  = math.max(20, self.width - s.left_w - pad_right)
        local total_h = math.max(28, self.height - pad_top - s.bottom_h)
        local price_oy, price_h, vol_oy, vol_h = y + pad_top, total_h, nil, 0
        if s.show_vol then
            local vgap = Screen:scaleBySize(4)
            vol_h = math.max(Screen:scaleBySize(18), math.floor(total_h * 0.24))
            price_h = math.max(22, total_h - vol_h - vgap)
            vol_oy = price_oy + price_h + vgap
        end
        local price_max_y = price_oy + price_h
        local inv_span = price_h / s.span
        local function valToY(v)
            local py = math.floor(price_max_y - (v - s.min_v) * inv_span)
            return math.max(price_oy, math.min(price_max_y, py))
        end
        local tbl, n = s.series, #s.series
        local function idxToX(i)
            if s.use_ts then
                local f = math.max(0, math.min(1, (tbl[i].ts - s.sess_start) / s.sess_span))
                return math.floor(ox + f * w)
            end
            return (n >= 2) and math.floor(ox + ((i - 1) / (n - 1)) * w) or ox
        end
        local prev_y = valToY(s.prev_close)

        bb:paintRect(ox, price_oy, 1, price_h, s.c_frame)
        bb:paintRect(ox, price_max_y, w, 1, s.c_frame)
        if s.show_vol and vol_oy then
            bb:paintRect(ox, vol_oy, 1, vol_h, s.c_frame)
            bb:paintRect(ox, vol_oy, w, 1, s.c_frame)
            bb:paintRect(ox, vol_oy + vol_h, w, 1, s.c_frame)
        end

        if s.show_grid then
            local gs = Screen:scaleBySize(5)
            local hvs = s.sym_y and { s.max_v, (s.max_v + s.prev_close) * 0.5, (s.prev_close + s.min_v) * 0.5, s.min_v } or { s.max_v, (s.max_v + s.min_v) * 0.5, s.min_v }
            for _, hv in ipairs(hvs) do
                local gy = valToY(hv)
                for gx = ox + 2, ox + w - 1, gs do bb:paintRect(gx, gy, 1, 1, s.c_grid) end
            end
            for _, tk in ipairs(s.x_ticks) do
                local gx = math.floor(ox + tk.frac * w)
                if gx > ox + 2 and gx < ox + w - 2 then
                    for gy = price_oy + 2, price_max_y - 1, gs do bb:paintRect(gx, gy, 1, 1, s.c_grid) end
                end
            end
        end

        if n >= 2 then
            for i = 1, n - 1 do
                local x1, y1, x2, y2 = idxToX(i), valToY(tbl[i].close), idxToX(i + 1), valToY(tbl[i + 1].close)
                if x2 < x1 then x1, x2, y1, y2 = x2, x1, y2, y1 end
                local dxs = math.max(1, x2 - x1)
                for px = x1, x2 do
                    local py = math.floor(y1 + (y2 - y1) * ((x2 == x1) and 0 or ((px - x1) / dxs)))
                    if py < prev_y then bb:paintRect(px, py, 1, prev_y - py, COLOR_FILL_UP)
                    elseif py > prev_y and ((px - ox) % 5) < 2 then bb:paintRect(px, prev_y + 1, 1, py - prev_y, COLOR_FILL_DN) end
                end
            end
        end

        local dash, gap = Screen:scaleBySize(6), Screen:scaleBySize(4)
        for dx = ox, ox + w - 1, dash + gap do
            bb:paintRect(dx, prev_y, math.min(dash, ox + w - dx), 2, COLOR_BASELINE)
        end

        local thick = Screen:scaleBySize(s.compact and 2 or 3)
        if thick < 2 then thick = 2 end
        if n >= 2 then
            local lx, ly = ox, prev_y
            for i = 1, n - 1 do
                local x1, y1, x2, y2 = idxToX(i), valToY(tbl[i].close), idxToX(i + 1), valToY(tbl[i + 1].close)
                local steps = math.max(math.abs(x2 - x1), math.abs(y2 - y1), 1)
                for k = 0, steps do
                    local r = k / steps
                    bb:paintRect(math.floor(x1 + (x2 - x1) * r) - 1, math.floor(y1 + (y2 - y1) * r) - 1, thick, thick, Blitbuffer.COLOR_BLACK)
                end
                lx, ly = x2, y2
            end
            local dot = Screen:scaleBySize(s.compact and 5 or 6)
            bb:paintRect(lx - math.floor(dot / 2), ly - math.floor(dot / 2), dot, dot, Blitbuffer.COLOR_BLACK)
        end

        if s.show_vol and vol_oy and s.max_vol > 0 then
            local bw = math.max(1, math.min(3, math.floor(w / 220)))
            for i = 1, n do
                local v = tbl[i].vol or 0
                if v > 0 then
                    local bh = math.max(1, math.floor((v / s.max_vol) * (vol_h - 2)))
                    bb:paintRect(idxToX(i), vol_oy + vol_h - bh, bw, bh, s.c_vol)
                end
            end
        end

        if s.show_y then
            local rx = ox - Screen:scaleBySize(4)
            for _, lv in ipairs(s.y_levels) do
                local ly = math.max(price_oy, math.min(price_max_y - lv.h, valToY(lv.val) - math.floor(lv.h / 2)))
                lv.tw:paintTo(bb, math.max(x, rx - lv.w), ly)
            end
            if s.vol_max_tw and vol_oy then
                s.vol_max_tw:paintTo(bb, math.max(x, rx - s.vol_max_tw:getSize().w), vol_oy + 1)
            end
        end
        if s.show_x then
            local ty = (s.show_vol and vol_oy) and (vol_oy + vol_h + 2) or (price_max_y + 2)
            for _, tk in ipairs(s.x_ticks) do
                if tk.tw then
                    local tx = math.max(ox, math.min(ox + w - tk.w, math.floor(ox + tk.frac * w - tk.w / 2)))
                    tk.tw:paintTo(bb, tx, ty)
                end
            end
        end
        if s.show_hl and s.hi_tw then
            local function paintHL(ax, ay, tw_obj, above)
                local sz = tw_obj:getSize()
                local rx = math.max(ox + 2, math.min(ox + w - sz.w - 4, ax - math.floor(sz.w / 2)))
                local ry = above and math.max(price_oy + 1, ay - sz.h - 4) or math.min(price_max_y - sz.h - 1, ay + 4)
                bb:paintRect(rx - 2, ry - 1, sz.w + 4, sz.h + 2, Blitbuffer.COLOR_WHITE)
                tw_obj:paintTo(bb, rx, ry)
            end
            paintHL(idxToX(s.hi_idx), valToY(s.hi_v), s.hi_tw, s.hl_mode ~= "bottom")
            if s.lo_tw then paintHL(idxToX(s.lo_idx), valToY(s.lo_v), s.lo_tw, s.hl_mode == "top") end
        end
        end, debug.traceback)
        if not ok_p then writeErrorLog("ChartWidget:paintTo", err_p) end
    end
    return ChartWidget:new{}
end

-- 台灣券商風格純報價卡片（無走勢圖時顯示：股名＋大現價＋▲/▼漲跌與幅度反白/框線徽章＋高低昨）
function App:buildBrokerTile(prefs, item, quote, card_w, card_h, total_cards)
    local is_dense = (total_cards >= 12)
    local is_mid   = (total_cards >= 6 and total_cards <= 8)
    local pad      = Screen:scaleBySize(is_dense and 6 or (is_mid and 8 or 12))
    local inner_w  = math.max(40, card_w - pad * 2)

    local name_sz  = is_dense and 17 or (is_mid and 20 or 26)
    local price_sz = is_dense and 26 or (is_mid and 34 or 48)
    local badge_sz = is_dense and 14 or (is_mid and 18 or 24)
    local meta_sz  = is_dense and 11 or (is_mid and 13 or 16)

    local title_str = item.locked and (item.name .. " [定]") or item.name
    local name_w = TextWidget:new{ text = title_str, face = getFace(name_sz), bold = true, max_width = inner_w }
    local price_w = TextWidget:new{ text = quote.price, face = getFace(price_sz), bold = true, max_width = inner_w }

    local badge_txt = is_dense and string.format("%s %s", quote.arrow, quote.change_pct or quote.change)
        or string.format("%s %s", quote.arrow, quote.change)
    local badge_bg = quote.is_up and Blitbuffer.COLOR_BLACK or Blitbuffer.COLOR_WHITE
    local badge_fg = quote.is_up and Blitbuffer.COLOR_WHITE or Blitbuffer.COLOR_BLACK
    local badge_bc = quote.is_flat and COLOR_BASELINE or Blitbuffer.COLOR_BLACK
    local badge_tw = TextWidget:new{
        text = badge_txt, face = getFace(badge_sz), bold = true,
        fgcolor = badge_fg, max_width = math.max(20, inner_w - Screen:scaleBySize(14)),
    }
    local bsz = badge_tw:getSize()
    local badge = FrameContainer:new{
        width = inner_w,
        padding_top = Screen:scaleBySize(is_dense and 3 or 5),
        padding_bottom = Screen:scaleBySize(is_dense and 3 or 5),
        padding_left = Screen:scaleBySize(4), padding_right = Screen:scaleBySize(4),
        bordersize = Screen:scaleBySize(2), radius = Screen:scaleBySize(5),
        color = badge_bc, background = badge_bg,
        CenterContainer:new{
            dimen = Geom:new{ w = math.max(20, inner_w - Screen:scaleBySize(12)), h = bsz.h + Screen:scaleBySize(4) },
            badge_tw,
        },
    }

    local content = VerticalGroup:new{ align = "center" }
    table.insert(content, name_w)
    table.insert(content, VerticalSpan:new{ width = Screen:scaleBySize(is_dense and 3 or 6) })
    table.insert(content, price_w)
    table.insert(content, VerticalSpan:new{ width = Screen:scaleBySize(is_dense and 4 or 7) })
    table.insert(content, badge)

    if not is_dense then
        table.insert(content, VerticalSpan:new{ width = Screen:scaleBySize(5) })
        table.insert(content, TextWidget:new{
            text = string.format("昨%.1f 高%.1f 低%.1f", quote.prev or 0, quote.high or quote.prev or 0, quote.low or quote.prev or 0),
            face = getFace(meta_sz), bold = false, fgcolor = gray8(0x33), max_width = inner_w,
        })
    elseif quote.change_diff then
        table.insert(content, VerticalSpan:new{ width = Screen:scaleBySize(2) })
        table.insert(content, TextWidget:new{
            text = string.format("%s  昨%.1f", quote.change_diff, quote.prev or 0),
            face = getFace(meta_sz), bold = false, fgcolor = gray8(0x44), max_width = inner_w,
        })
    end

    return FrameContainer:new{
        width = card_w, height = card_h, padding = pad,
        bordersize = Screen:scaleBySize(is_dense and 2 or 3),
        radius = Screen:scaleBySize(is_dense and 6 or 9),
        color = Blitbuffer.COLOR_BLACK, background = Blitbuffer.COLOR_WHITE,
        CenterContainer:new{ dimen = Geom:new{ w = inner_w, h = math.max(20, card_h - pad * 2) }, content },
    }
end

function App:buildStockCard(prefs, item, quote, card_w, card_h, compact, show_chart, total_cards)
    if not show_chart then
        return self:buildBrokerTile(prefs, item, quote, card_w, card_h, total_cards)
    end
    local pad = Screen:scaleBySize(compact and 7 or 12)
    local inner_w = math.max(40, card_w - pad * 2)
    local name_w = TextWidget:new{
        text = item.locked and (item.name .. " [定]") or item.name,
        face = getFace(compact and 17 or 23), bold = true, max_width = math.floor(inner_w * 0.48),
    }
    local meta_w = TextWidget:new{
        text = string.format("昨%.1f 高%.1f 低%.1f", quote.prev, quote.high or quote.prev, quote.low or quote.prev),
        face = getFace(compact and 12 or 15), bold = true, max_width = math.floor(inner_w * 0.50),
    }
    local header_row = HorizontalGroup:new{
        align = "bottom", name_w,
        HorizontalSpan:new{ width = math.max(4, inner_w - name_w:getSize().w - meta_w:getSize().w) },
        meta_w,
    }
    local price_w = TextWidget:new{ text = quote.price, face = getFace(compact and 26 or 42), bold = true, max_width = math.floor(inner_w * 0.52) }
    local change_badge = FrameContainer:new{
        padding = Screen:scaleBySize(compact and 3 or 6), bordersize = Screen:scaleBySize(2),
        color = Blitbuffer.COLOR_BLACK, background = quote.is_up and Blitbuffer.COLOR_BLACK or Blitbuffer.COLOR_WHITE,
        TextWidget:new{
            text = string.format("%s %s", quote.arrow, quote.change),
            face = getFace(compact and 14 or 22), bold = true, max_width = math.floor(inner_w * 0.44),
            fgcolor = quote.is_up and Blitbuffer.COLOR_WHITE or Blitbuffer.COLOR_BLACK,
        },
    }
    local top_row = HorizontalGroup:new{
        align = "center", price_w,
        HorizontalSpan:new{ width = math.max(4, inner_w - price_w:getSize().w - change_badge:getSize().w) },
        change_badge,
    }
    local used_h = header_row:getSize().h + top_row:getSize().h + Screen:scaleBySize(compact and 8 or 14)
    local chart_h = math.max(Screen:scaleBySize(compact and 54 or 110), card_h - pad * 2 - used_h)
    local content = VerticalGroup:new{ align = "left" }
    table.insert(content, header_row)
    table.insert(content, VerticalSpan:new{ width = Screen:scaleBySize(2) })
    table.insert(content, top_row)
    table.insert(content, VerticalSpan:new{ width = Screen:scaleBySize(3) })
    table.insert(content, self:buildChartWidget(prefs, quote, inner_w, chart_h, compact))
    return FrameContainer:new{
        width = card_w, height = card_h, padding = pad,
        bordersize = Screen:scaleBySize(compact and 2 or 3), radius = Screen:scaleBySize(compact and 7 or 10),
        color = Blitbuffer.COLOR_BLACK, background = Blitbuffer.COLOR_WHITE, content,
    }
end

-- 三大主畫面與生命週期
function App:closeView(ctx, is_manual, keep_timers)
    self:closeSettingsDialog(ctx)
    ctx.top_clock_widget = nil
    ctx.clock_panel_widget = nil
    if not keep_timers then
        self:unscheduleKey(ctx, "idle_task")
        self:unscheduleKey(ctx, "nav_reset_task")
        self:unscheduleKey(ctx, "refresh_task")
        self:unscheduleKey(ctx, "minute_tick_task")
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
    ctx._gc_count = (ctx._gc_count or 0) + 1
    if ctx._gc_count >= 10 then
        ctx._gc_count = 0
        collectgarbage("collect")
    end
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
        if is_manual then UIManager:show(InfoMessage:new{ text = "目前無網路，維持日曆顯示。", timeout = 2 }) end
        return false
    end

    local active_stocks, grid = app:getActiveStocks(ctx)
    local show_chart = app:shouldShowStockChart(prefs, grid)
    local quotes, any_ok, fail_streak = {}, false, 0
    local tight_to = (grid.total >= 6)
    for i, item in ipairs(active_stocks) do
        local try_net = do_fetch and (fail_streak < 2)
        local q, ok = app:fetchQuoteWithChart(ctx, item, try_net, show_chart, tight_to)
        -- 熔斷：僅在實際連網時更新失敗計數；跳過的格子絕不歸零且絕不穿透連網
        if try_net then
            fail_streak = ok and 0 or (fail_streak + 1)
        end
        if not q and ctx.quote_cache and ctx.quote_cache[item.code] then
            q, ok = ctx.quote_cache[item.code], true
        end
        if ok and q then any_ok = true; quotes[i] = q end
    end

    if not any_ok then
        ctx.net_failed = true
        ctx.net_retry_after = os.time() + 180
        if ctx.current_mode ~= "year_cal" and ctx.current_mode ~= "month_cal" then
            app:showYearCalendar(ctx, "full", false)
        end
        if is_manual then UIManager:show(InfoMessage:new{ text = "無法連線報價伺服器，維持日曆顯示。", timeout = 2 }) end
        return false
    end
    ctx.net_failed = false

    local sig_parts = { prefs.stock_layout or "dual", tostring(show_chart) }
    for i = 1, #active_stocks do
        local q = quotes[i]
        sig_parts[#sig_parts + 1] = q and (q.price .. q.change .. #(q.series or {})) or "nil"
    end
    -- 移除 @%H:%M：報價沒變動時不再每分鐘整頁重建，僅在跨分時局部更新頂列時鐘
    local sig = table.concat(sig_parts, "|")
    if refresh_type == "ui" and ctx.current_mode == "stock" and ctx.screen_widget and ctx.stock_sig == sig then
        touchLog(ctx, "stock", "sig_unchanged_skip")
        if ctx.rendered_min_key ~= os.date("%Y-%m-%d %H:%M") then
            app:refreshClockAreaOnly(ctx)
        end
        return true
    end
    ctx.stock_sig = sig

    app:closeView(ctx, false, is_clock_tick)
    app:setKeepAwake(ctx, true)
    ctx.current_mode = "stock"
    ctx.rendered_min_key = os.date("%Y-%m-%d %H:%M")
    if is_manual ~= nil then ctx.manual_override = is_manual and true or false end

    local sw, sh = Screen:getWidth(), Screen:getHeight()
    local pad_x, pad_y = Screen:scaleBySize(10), Screen:scaleBySize(8)
    local header_h, btn_w, gap_top = app:getHeaderHeight(ctx), Screen:scaleBySize(86), Screen:scaleBySize(6)
    local grid_w = sw - pad_x * 2

    local footer_parts = {}
    if prefs.stock_show_updated ~= false then
        local upd = "更新 " .. (ctx.quote_updated_str or app:formatTime12(os.date("*t")))
        if ctx.quote_market_str then
            local today_str = os.date("%Y-%m-%d")
            if ctx.quote_market_date and ctx.quote_market_date ~= today_str then
                upd = upd .. " (盤 " .. ctx.quote_market_str .. " 延遲/休市)"
            else
                upd = upd .. " (盤 " .. ctx.quote_market_str:sub(7) .. ")"
            end
        end
        footer_parts[#footer_parts + 1] = upd
    end
    if prefs.stock_show_hint ~= false then
        footer_parts[#footer_parts + 1] = show_chart and "虛線=昨收平盤 | 點畫面切日曆" or "黑底=上漲 白框=下跌 | 點畫面切日曆"
    end
    local footer_w, footer_h = nil, 0
    if #footer_parts > 0 then
        footer_w = TextWidget:new{ text = table.concat(footer_parts, " | "), face = getFace(14), bold = true, max_width = grid_w - Screen:scaleBySize(8) }
        footer_h = footer_w:getSize().h + Screen:scaleBySize(8)
    end

    local left_lbl  = (prefs.top_show_left ~= false) and "日曆" or nil
    local right_lbl = prefs.top_show_exit and "退出" or nil
    local top_bar, has_left, has_right = app:buildTopBar(ctx, grid_w, header_h, btn_w, left_lbl, right_lbl)

    local main_group = VerticalGroup:new{ align = "center" }
    table.insert(main_group, top_bar)
    table.insert(main_group, VerticalSpan:new{ width = gap_top })

    local avail_h = sh - pad_y * 2 - header_h - gap_top - footer_h
    local col_gap = Screen:scaleBySize(grid.cols >= 3 and 6 or 8)
    local row_gap = Screen:scaleBySize(grid.rows >= 4 and 6 or 8)
    local card_w  = math.floor((grid_w - col_gap * (grid.cols - 1)) / grid.cols)
    local card_h  = math.floor((avail_h - row_gap * grid.rows) / grid.rows)
    local compact = (grid.total >= 4)
    local fallback_q = { arrow = "─", is_up = false, is_flat = true, price = "--", change = "--", change_pct = "--", prev = 0, high = 0, low = 0, points = { 100, 100 } }

    for r = 0, grid.rows - 1 do
        local row_grp = HorizontalGroup:new{ align = "center" }
        for c = 0, grid.cols - 1 do
            local idx = r * grid.cols + c + 1
            local item = active_stocks[idx] or { code = "--", name = "--", locked = false }
            table.insert(row_grp, app:buildStockCard(prefs, item, quotes[idx] or fallback_q, card_w, card_h, compact, show_chart, grid.total))
            if c < grid.cols - 1 then table.insert(row_grp, HorizontalSpan:new{ width = col_gap }) end
        end
        table.insert(main_group, row_grp)
        table.insert(main_group, VerticalSpan:new{ width = row_gap })
    end
    if footer_w then table.insert(main_group, footer_w) end

    app:mountView(ctx, {
        tag = "BodyStock", content = main_group, pad_x = pad_x, pad_y = pad_y,
        header_h = header_h, btn_w = btn_w, has_left = has_left, has_right = has_right,
        refresh_type = app:pickRefreshType(ctx, refresh_type or "full", is_clock_tick),
        is_clock_tick = is_clock_tick, arm_idle = true,
        on_left = function() ctx.manual_override = true; app:showYearCalendar(ctx, "full", false) end,
        on_right = function() app:closeView(ctx, true, false) end,
        on_body = function() ctx.manual_override = true; app:showYearCalendar(ctx, "full", false) end,
    })
    return true
end

function App:buildCalendarMonthList(ctx, prefs)
    local now = os.date("*t")
    local layout = prefs.cal_layout or "year_12"
    local base_y = ctx.year_view or now.year
    local base_m = (ctx.year_view and ctx.year_view ~= now.year) and 1 or now.month
    if layout == "year_12" then
        local out = {}
        for m = 1, 12 do out[m] = { y = base_y, m = m, show_year = false } end
        return out
    end
    local count = (layout == "months_9") and 9 or ((layout == "months_3") and 3 or 6)
    local sy, sm
    if prefs.cal_range_mode == "fixed" then
        sy, sm = base_y, math.max(1, math.min(12, prefs.cal_fixed_start_month or 1))
    else
        sy, sm = self:shiftMonth(base_y, base_m, prefs.cal_start_offset or -2)
    end
    local out, prev_y = {}, nil
    for i = 0, count - 1 do
        local y, m = self:shiftMonth(sy, sm, i)
        out[#out + 1] = { y = y, m = m, show_year = (i == 0 or y ~= prev_y) }
        prev_y = y
    end
    return out
end

function App:buildMonthGridRows(ctx, prefs, months, grid_w, sec_h, start_y, pad_x, is_full_year, month_rects)
    local now = os.date("*t")
    local rows_n = math.max(1, math.floor(#months / 3))
    local col_gap, row_gap = Screen:scaleBySize(12), Screen:scaleBySize(6)
    local block_w = math.max(42, math.floor((grid_w - col_gap * 2) / 3))
    local block_h = math.max(80, math.floor((sec_h - row_gap * (rows_n - 1)) / rows_n))
    local title_h = Screen:scaleBySize(26)
    local day_w   = math.floor(block_w / 7)
    local show_wk = is_full_year and (prefs.year_wd_header == true) or (prefs.year_wd_header ~= false)
    local wk_h    = show_wk and Screen:scaleBySize(16) or 0
    local day_h   = math.max(10, math.floor((block_h - title_h - wk_h) / 6))
    local c_fg    = gray8(prefs.wknd_fg_hex or DEFAULT_PREFS.wknd_fg_hex)
    local c_bg    = gray8(prefs.wknd_bg_hex or DEFAULT_PREFS.wknd_bg_hex)
    local title_bg_norm = is_full_year and Blitbuffer.COLOR_WHITE or gray8(0xEE)

    local box = VerticalGroup:new{ align = "left" }
    for r = 0, rows_n - 1 do
        local m_row = HorizontalGroup:new{ align = "top" }
        for c = 0, 2 do
            local item = months[r * 3 + c + 1]
            if item then
                local y, m = item.y, item.m
                local is_cur_m = (y == now.year and m == now.month)
                local first_wday = os.date("*t", os.time{ year = y, month = m, day = 1 }).wday
                local ny, nm = (m == 12) and (y + 1) or y, (m == 12) and 1 or (m + 1)
                local dim = os.date("*t", os.time{ year = ny, month = nm, day = 0 }).day
                local title_txt = item.show_year and string.format("%d %d月", y, m) or string.format("%d月", m)

                local m_box = VerticalGroup:new{ align = "left" }
                table.insert(m_box, FrameContainer:new{
                    width = day_w * 7, height = title_h, padding = 0, bordersize = 0,
                    background = is_cur_m and Blitbuffer.COLOR_BLACK or title_bg_norm,
                    CenterContainer:new{
                        dimen = Geom:new{ w = day_w * 7, h = title_h },
                        TextWidget:new{
                            text = title_txt, face = getFace(is_full_year and 21 or 19), bold = true,
                            fgcolor = is_cur_m and Blitbuffer.COLOR_WHITE or Blitbuffer.COLOR_BLACK,
                        },
                    },
                })
                if show_wk then table.insert(m_box, self:buildWeekdayRow(prefs, day_w, wk_h, 13, c_fg, c_bg)) end
                self:appendMonthDays(ctx, m_box, prefs, y, m, dim, first_wday, is_cur_m, now.day, day_w, day_h, prefs.cal_font_size or 19)
                table.insert(m_row, m_box)
                if c < 2 then table.insert(m_row, HorizontalSpan:new{ width = col_gap }) end
                local actual_bw = day_w * 7
                local actual_bh = title_h + wk_h + day_h * 6
                month_rects[#month_rects + 1] = {
                    year = y, month = m,
                    x = pad_x + c * (actual_bw + col_gap),
                    y = start_y + r * (actual_bh + row_gap),
                    w = actual_bw + col_gap, h = actual_bh + row_gap,
                }
            end
        end
        table.insert(box, m_row)
        if r < rows_n - 1 then table.insert(box, VerticalSpan:new{ width = row_gap }) end
    end
    return box
end

function App:showYearCalendar(ctx, refresh_type, is_clock_tick)
    local app = self
    local prefs = app:loadPrefs(ctx)
    app:closeView(ctx, false, is_clock_tick)
    app:setKeepAwake(ctx, true)
    ctx.current_mode = "year_cal"
    ctx.cal_rendered_date = os.date("%Y-%m-%d")
    ctx.rendered_min_key = os.date("%Y-%m-%d %H:%M")

    local sw, sh = Screen:getWidth(), Screen:getHeight()
    local pad_x, pad_y = Screen:scaleBySize(10), Screen:scaleBySize(8)
    local btn_w = Screen:scaleBySize(86)
    local grid_w = sw - pad_x * 2
    local layout = prefs.cal_layout or "year_12"
    local is_full_year = (layout == "year_12")
    local clk_pos = prefs.clock_pos or "top"
    local use_overlay = (not is_full_year) and (clk_pos == "top") and (prefs.top_bar_overlay ~= false)

    local header_h = use_overlay and Screen:scaleBySize(40) or app:getHeaderHeight(ctx)
    local gap_top = use_overlay and 0 or Screen:scaleBySize(6)
    local left_lbl  = (prefs.top_show_left ~= false) and "看盤" or nil
    local right_lbl = prefs.top_show_exit and "退出" or nil

    local main_group = VerticalGroup:new{ align = "left" }
    local has_left, has_right = (left_lbl ~= nil), (not use_overlay) and (right_lbl ~= nil)
    local cur_y = pad_y
    if not use_overlay then
        local top_bar
        top_bar, has_left, has_right = app:buildTopBar(ctx, grid_w, header_h, btn_w, left_lbl, right_lbl)
        table.insert(main_group, top_bar)
        table.insert(main_group, VerticalSpan:new{ width = gap_top })
        cur_y = pad_y + header_h + gap_top
    end

    local avail_h = sh - pad_y - cur_y
    local months = app:buildCalendarMonthList(ctx, prefs)
    local month_rects = {}
    local clock_rect = nil

    if is_full_year then
        table.insert(main_group, app:buildMonthGridRows(ctx, prefs, months, grid_w, avail_h, cur_y, pad_x, true, month_rects))
    else
        local m_count = #months
        local custom_pct = tonumber(prefs.clock_height_pct) or 0
        local clk_pct = (custom_pct > 0) and custom_pct or ((m_count == 9) and 26 or ((m_count == 6) and 42 or 60))
        local div_h = (prefs.clock_divider ~= false) and Screen:scaleBySize(8) or Screen:scaleBySize(4)
        local div_count = (clk_pos == "middle" and m_count >= 6) and 2 or 1
        local body_h = math.max(120, avail_h - div_h * div_count)
        local clk_h = math.floor(body_h * (clk_pct / 100))
        local cal_h = body_h - clk_h

        local function makeDivider()
            if prefs.clock_divider == false then return VerticalSpan:new{ width = div_h } end
            return DividerLine:new{ width = grid_w, height = div_h, thickness = 2 }
        end

        if clk_pos == "top" then
            clock_rect = { x = pad_x, y = cur_y, w = grid_w, h = clk_h }
            table.insert(main_group, app:buildClockPanelWidget(ctx, prefs, grid_w, clk_h, use_overlay, btn_w))
            table.insert(main_group, makeDivider())
            table.insert(main_group, app:buildMonthGridRows(ctx, prefs, months, grid_w, cal_h, cur_y + clk_h + div_h, pad_x, false, month_rects))
        elseif clk_pos == "bottom" then
            table.insert(main_group, app:buildMonthGridRows(ctx, prefs, months, grid_w, cal_h, cur_y, pad_x, false, month_rects))
            table.insert(main_group, makeDivider())
            clock_rect = { x = pad_x, y = cur_y + cal_h + div_h, w = grid_w, h = clk_h }
            table.insert(main_group, app:buildClockPanelWidget(ctx, prefs, grid_w, clk_h, false, btn_w))
        else
            local top_m, bot_m = {}, {}
            local split_n = (m_count >= 6) and 3 or 0
            for i = 1, m_count do
                if i <= split_n then top_m[#top_m + 1] = months[i] else bot_m[#bot_m + 1] = months[i] end
            end
            if split_n > 0 then
                local top_h = math.floor(cal_h * (split_n / m_count))
                local bot_h = cal_h - top_h
                table.insert(main_group, app:buildMonthGridRows(ctx, prefs, top_m, grid_w, top_h, cur_y, pad_x, false, month_rects))
                table.insert(main_group, makeDivider())
                clock_rect = { x = pad_x, y = cur_y + top_h + div_h, w = grid_w, h = clk_h }
                table.insert(main_group, app:buildClockPanelWidget(ctx, prefs, grid_w, clk_h, false, btn_w))
                table.insert(main_group, makeDivider())
                table.insert(main_group, app:buildMonthGridRows(ctx, prefs, bot_m, grid_w, bot_h, cur_y + top_h + div_h * 2 + clk_h, pad_x, false, month_rects))
            else
                clock_rect = { x = pad_x, y = cur_y, w = grid_w, h = clk_h }
                table.insert(main_group, app:buildClockPanelWidget(ctx, prefs, grid_w, clk_h, false, btn_w))
                table.insert(main_group, makeDivider())
                table.insert(main_group, app:buildMonthGridRows(ctx, prefs, bot_m, grid_w, cal_h, cur_y + clk_h + div_h, pad_x, false, month_rects))
            end
        end
    end

    app:mountView(ctx, {
        tag = "BodyYear", content = main_group, pad_x = pad_x, pad_y = pad_y,
        header_h = header_h, btn_w = btn_w, has_left = has_left, has_right = has_right,
        refresh_type = app:pickRefreshType(ctx, refresh_type or "full", is_clock_tick),
        is_clock_tick = is_clock_tick,
        with_page_keys = true, arm_idle = true, arm_nav = true,
        on_left = function() app:showDashboard(ctx, true, "full", true, false) end,
        on_right = function() app:closeView(ctx, true, false) end,
        on_body = function(px, py)
            if px and py then
                if clock_rect and px >= clock_rect.x and px <= (clock_rect.x + clock_rect.w) and py >= clock_rect.y and py <= (clock_rect.y + clock_rect.h) then
                    app:openSettingsDeferred(ctx, "quick")
                    return
                end
                for _, mr in ipairs(month_rects) do
                    if px >= mr.x and px <= (mr.x + mr.w) and py >= mr.y and py <= (mr.y + mr.h) then
                        ctx.manual_override = true
                        app:showThreeMonthCalendar(ctx, mr.year, mr.month, "full", false)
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
    ctx.cal_rendered_date = os.date("%Y-%m-%d")
    ctx.rendered_min_key = os.date("%Y-%m-%d %H:%M")

    local now = os.date("*t")
    local sw, sh = Screen:getWidth(), Screen:getHeight()
    local pad_x, pad_y = Screen:scaleBySize(10), Screen:scaleBySize(8)
    local header_h, btn_w, gap_top = app:getHeaderHeight(ctx), Screen:scaleBySize(86), Screen:scaleBySize(6)
    local grid_w = sw - pad_x * 2
    local block_gap = Screen:scaleBySize(8)
    local block_h = math.floor((sh - pad_y * 2 - header_h - gap_top - Screen:scaleBySize(4) - block_gap * 2) / 3)

    local left_lbl  = (prefs.top_show_left ~= false) and "看盤" or nil
    local right_lbl = (prefs.top_show_left ~= false) and "日曆" or nil
    local top_bar, has_left, has_right = app:buildTopBar(ctx, grid_w, header_h, btn_w, left_lbl, right_lbl)
    local main_group = VerticalGroup:new{ align = "left" }
    table.insert(main_group, top_bar)
    table.insert(main_group, VerticalSpan:new{ width = gap_top })

    local c_fg = gray8(prefs.wknd_fg_hex or DEFAULT_PREFS.wknd_fg_hex)
    local c_bg = gray8(prefs.wknd_bg_hex or DEFAULT_PREFS.wknd_bg_hex)

    for idx, delta in ipairs({ -1, 0, 1 }) do
        local y, m = app:shiftMonth(focus_year, focus_month, delta)
        local is_focus = (delta == 0)
        local first_wday = os.date("*t", os.time{ year = y, month = m, day = 1 }).wday
        local ny, nm = (m == 12) and (y + 1) or y, (m == 12) and 1 or (m + 1)
        local dim = os.date("*t", os.time{ year = ny, month = nm, day = 0 }).day

        local border = Screen:scaleBySize(is_focus and 3 or 1)
        local b_pad = Screen:scaleBySize(4)
        local m_title_h = Screen:scaleBySize(26)
        local wk_h = (prefs.show_wd_header ~= false) and Screen:scaleBySize(22) or 0
        local cell_w = math.floor((grid_w - border * 2 - b_pad * 2) / 7)
        local cell_h = math.floor((block_h - border * 2 - b_pad * 2 - m_title_h - wk_h) / 6)

        local m_box = VerticalGroup:new{ align = "left" }
        table.insert(m_box, FrameContainer:new{
            width = cell_w * 7, height = m_title_h, padding = 0, bordersize = 0,
            background = is_focus and Blitbuffer.COLOR_BLACK or Blitbuffer.COLOR_WHITE,
            CenterContainer:new{
                dimen = Geom:new{ w = cell_w * 7, h = m_title_h },
                TextWidget:new{
                    text = string.format("%d 年 %02d 月%s", y, m, app:buildMonthHolidaySummary(ctx, y, m, dim)),
                    face = getFace(19), bold = true, max_width = cell_w * 7 - Screen:scaleBySize(10),
                    fgcolor = is_focus and Blitbuffer.COLOR_WHITE or Blitbuffer.COLOR_BLACK,
                },
            },
        })
        if prefs.show_wd_header ~= false then table.insert(m_box, app:buildWeekdayRow(prefs, cell_w, wk_h, 16, c_fg, c_bg)) end
        app:appendMonthDays(ctx, m_box, prefs, y, m, dim, first_wday, (now.year == y and now.month == m), now.day,
            cell_w, cell_h, is_focus and (prefs.three_focus_size or 23) or (prefs.three_other_size or 20))
        table.insert(main_group, FrameContainer:new{
            width = grid_w, height = block_h, padding = b_pad, bordersize = border, radius = Screen:scaleBySize(6),
            color = Blitbuffer.COLOR_BLACK, background = Blitbuffer.COLOR_WHITE, m_box,
        })
        if idx < 3 then table.insert(main_group, VerticalSpan:new{ width = block_gap }) end
    end

    app:mountView(ctx, {
        tag = "BodyThree", content = main_group, pad_x = pad_x, pad_y = pad_y,
        header_h = header_h, btn_w = btn_w, has_left = has_left, has_right = has_right,
        refresh_type = app:pickRefreshType(ctx, refresh_type or "full", is_clock_tick),
        is_clock_tick = is_clock_tick, with_page_keys = true, arm_idle = true, arm_nav = true,
        on_left = function() app:showDashboard(ctx, true, "full", true, false) end,
        on_right = function() ctx.manual_override = true; app:showYearCalendar(ctx, "full", false) end,
        on_body = function() ctx.manual_override = true; app:showYearCalendar(ctx, "full", false) end,
    })
end

-- 統一排程心跳（單一入口，含休市退避、明年假日預抓、雲端 config.json 自動同步）
function App:onTick(ctx)
    if ctx.settings_dialog or ctx.settings_editing then return end
    if ctx.settings_opening_at and (nowTs() - ctx.settings_opening_at) < 2 then return end

    local prefs = self:loadPrefs(ctx)
    local now_ts = os.time()
    local today_str = os.date("%Y-%m-%d")
    local cur_min = os.date("%Y-%m-%d %H:%M")

    if not ctx._next_year_prefetched then
        ctx._next_year_prefetched = true
        local app = self
        UIManager:scheduleIn(5, function()
            app:safeRun(ctx, "prefetch_holiday", function()
                if app:hasWifi() then app:getYearHolidayTable(ctx, os.date("*t").year + 1, false) end
            end)
        end)
    end

    if prefs.cloud_config_auto ~= false and (now_ts - (ctx._last_cloud_cfg_check or 0)) >= 300 then
        ctx._last_cloud_cfg_check = now_ts
        local applied = self:syncCloudConfig(ctx, false)
        if applied then
            self:showScheduledView(ctx, "full")
            return
        end
    end

    -- 天氣只在心跳連網（paintTo 僅讀快取）；拿到新資料時局部更新頂列/時鐘
    local wx_ok, wx_new = self:safeRun(ctx, "weather_refresh", function()
        return self:refreshWeatherIfDue(ctx)
    end)
    if wx_ok and wx_new and ctx.screen_widget then
        self:refreshClockAreaOnly(ctx)
    end

    local target_cfg, in_sched = self:getScheduledTargetMode(ctx)
    local online = self:hasWifi()

    if ctx.last_in_sched ~= nil and ctx.last_in_sched ~= in_sched then
        ctx.manual_override = false
        ctx.rotate_idx = 0
        ctx.last_rotate_ts = 0
        ctx.stale_tries = 0
    end
    ctx.last_in_sched = in_sched

    if not online then
        ctx.net_failed = true
        if ctx.current_mode == "stock" then
            self:switchToMode(ctx, (target_cfg == "month_cal") and "month_cal" or "year_cal", false, "full", false)
            return
        end
    end

    local stock_ready = online and (not ctx.net_failed or now_ts >= (ctx.net_retry_after or 0))

    if not ctx.manual_override then
        if target_cfg == "rotate" then
            local list = self:getRotateList(prefs, stock_ready)
            local rot_sec = math.max(60, (prefs.rotate_min or 5) * 60)
            local in_list = false
            for _, m in ipairs(list) do if m == ctx.current_mode then in_list = true; break end end
            if (not in_list) or ((now_ts - (ctx.last_rotate_ts or 0)) >= rot_sec) then
                local next_idx = ((ctx.rotate_idx or 0) % #list) + 1
                if list[next_idx] == ctx.current_mode and #list > 1 then next_idx = (next_idx % #list) + 1 end
                ctx.rotate_idx, ctx.last_rotate_ts = next_idx, now_ts
                local next_mode = list[next_idx]
                local ok = self:switchToMode(ctx, next_mode, false, "full", next_mode == "stock")
                if not ok and next_mode == "stock" then
                    self:switchToMode(ctx, self:getRotateList(prefs, false)[1] or "year_cal", false, "full", false)
                end
                return
            end
        else
            local desired = (target_cfg == "stock" and not stock_ready) and "year_cal" or target_cfg
            if ctx.current_mode ~= desired then
                if self:switchToMode(ctx, desired, false, "full", desired == "stock") then return end
            end
        end
    end

    if ctx.current_mode == "year_cal" or ctx.current_mode == "month_cal" then
        if ctx.cal_rendered_date ~= today_str then
            self:redrawCurrentView(ctx, "full", false)
        elseif ctx.rendered_min_key ~= cur_min then
            self:refreshClockAreaOnly(ctx)
        end
    elseif ctx.current_mode == "stock" then
        local refresh_sec = self:getStockRefreshInterval(ctx, in_sched)
        local age = now_ts - (ctx.quote_fetched_at or 0)
        local now_dt = os.date("*t")
        local stale_today = in_sched and (ctx.quote_market_date ~= today_str)
        local in_open_burst = (now_dt.hour == 9 and now_dt.min <= 10)
        local min_gap
        if stale_today then
            if in_open_burst then
                min_gap = math.min(60, 8 * (2 ^ math.min(3, ctx.stale_tries or 0)))
            else
                min_gap = 60
            end
        else
            ctx.stale_tries = 0
            min_gap = math.max(10, refresh_sec - 1)
        end
        if online and age >= min_gap then
            if stale_today then ctx.stale_tries = (ctx.stale_tries or 0) + 1 end
            self:showDashboard(ctx, nil, "ui", true, true)
        elseif ctx.rendered_min_key ~= cur_min then
            self:refreshClockAreaOnly(ctx)
        end
    end
end

return App
