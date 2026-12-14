-- twstock.koplugin | v1.10.8 (Kindle Voyage / KOReader 精簡自訂排程版)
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
local APP_VERSION = "v1.10.8"

-- 供 index.html 同步解析的核心排程與常數（維持變數名稱格式）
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
local ERROR_LOG          = PLUGIN_DIR .. "last_error.txt"

local DEFAULT_PREFS = {
    -- 日曆視覺
    style_mode          = "high_contrast", -- "high_contrast" | "pure_black" | "classic"
    cal_font_size       = 19,              -- 全年12個月日期字大小 (17 ~ 22)
    three_focus_size    = 23,              -- 放大月中間主月字大小 (20 ~ 26)
    three_other_size    = 20,              -- 放大月上下兩月字大小 (18 ~ 24)
    cal_bold            = true,            -- 數字加粗
    wknd_fg_hex         = 0x00,            -- 週末字色 (0x00 純黑 ~ 0x55 灰)
    wknd_bg_hex         = 0xDD,            -- 週末底色 (0xFF 無 ~ 0x99 深；16 階灰用 0x11 倍數)
    font_face           = "cfont",
    text_scale          = 100,             -- 整體文字縮放 % (90 ~ 120)
    show_wd_header      = true,            -- 放大月星期欄
    year_wd_header      = false,           -- 全年月曆星期欄
    wd_style            = "zh",            -- "zh" | "en"
    -- 頂部狀態列與天氣細節開關
    top_show_date       = true,            -- 頂列日期 (12/14)
    top_show_wday       = true,            -- 頂列星期 ((一))
    top_show_time       = true,            -- 頂列時間 (08:05 AM)
    top_show_left       = true,            -- 左上切換鈕（看盤/年曆）
    top_show_exit       = false,           -- 右上退出鈕（預設收進「設定 -> 系統」）
    top_font_size       = 19,              -- 頂部狀態列字級 (15 ~ 25)
    top_align           = "true_center",   -- "true_center"(畫面正中) | "fill_center"(可用區置中)
    top_show_loc        = false,           -- 頂列顯示行政區地名 (如 苓雅區)
    wx_city             = "高雄市",         -- 台灣縣市
    wx_dist             = "苓雅區",         -- 行政區/鄉鎮
    wx_lat              = 22.6273,         -- 緯度（選地區時自動更新）
    wx_lon              = 120.3125,        -- 經度（選地區時自動更新）
    wx_temp_mode        = "now",           -- "now"(22°C) | "range"(22-28°C) | "both"(22°C(22-28)) | "off"
    wx_show_sky         = true,            -- 天氣晴/多雲/陰文字
    wx_show_humidity    = false,           -- 空氣濕度 (濕68%)
    wx_show_rain        = true,            -- 降雨機率 (雨20%)
    -- 看盤設定與底部列開關
    stock_layout        = "dual",          -- "dual"(2格) | "quad"(4格)
    custom_slots        = { "0050.TW", "2330.TW", "AAPL" },
    stock_refresh_sec   = 15,              -- 盤中報價抓取秒數 (5, 10, 15, 20, 30, 60, 180, 300)
    stock_refresh_min   = 5,               -- 保留相容欄位（由 stock_refresh_sec 主導，預設 15 秒）
    stock_show_updated  = true,            -- 看盤底部更新時間
    stock_show_hint     = true,            -- 看盤底部操作說明
    chart_full_day      = true,            -- true(固定全日09~13:30軸) | false(撐滿全寬)
    chart_sym_y         = true,            -- true(昨收平盤置中上下對稱) | false(緊貼高低)
    chart_show_yaxis    = true,            -- 左側價位刻度
    chart_show_xaxis    = true,            -- 底部整點時間刻度 (09 10 11 12 13)
    chart_show_grid     = true,            -- 背景淡灰參考格線
    chart_show_hl       = true,            -- 圖上標註最高/最低價
    chart_hl_mode       = "smart",         -- "smart"(智慧避讓) | "top"(偏上方) | "bottom"(偏下方)
    chart_show_vol      = true,            -- 底部成交量柱狀圖
    -- 自訂排程與自動輪替
    sched_days          = "weekdays",      -- "weekdays"(一~五避假日) | "weekdays_all"(一~五含假) | "daily"(每天) | "off"(停用時段)
    sched_start         = "09:00",         -- 主時段起點 (HH:MM，支援跨夜如 21:30)
    sched_end           = "13:30",         -- 主時段終點 (HH:MM，支援跨夜如 04:00)
    sched_mode          = "stock",         -- 主時段顯示: "stock" | "year_cal" | "month_cal" | "rotate"
    other_mode          = "year_cal",      -- 非開盤預設固定年曆，不輪替      -- 其他時間顯示: "year_cal" | "month_cal" | "stock" | "rotate"
    rotate_set          = "all",           -- 輪替組合: "all"(看盤/年/月) | "cal_only"(年/月) | "stock_year"(看盤/年) | "stock_month"(看盤/月)
    rotate_min          = 5,               -- 輪替間隔: 1, 3, 5, 10, 15, 30, 60 分
    idle_return_sec     = 120,             -- 手動切頁後多久回排程: 0(不自動回), 30, 60, 120, 300, 600 秒
    -- 系統與電子紙刷新
    weather_refresh_min = 30,              -- 15, 30, 60, 120 分
    full_refresh_every  = 5,               -- 1(每次) | 3 | 5 | 10 | 30 | 0(僅切頁)
    fl_auto_off_sec     = 30,              -- 0(手動), 15, 30, 60 秒
    fl_touch_level      = 10,              -- 4, 8, 10, 14, 18
    touch_log           = false,           -- 預設關，減少磁碟寫入（異常錯誤必寫 last_error.txt）
    page_keys           = true,            -- Voyage 實體翻頁鍵切年/切月
    nav_return_sec      = 60,              -- 翻頁看別的年/月後閒置回今天
}

-- 精簡離線台灣國定假日（2026 & 2027；連網自動同步 ruyut/TaiwanCalendar 並快取）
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
    top_font_size       = { 15, 17, 19, 21, 23, 25 },
    top_align           = { "true_center", "fill_center" },
    three_focus_size    = { 20, 22, 23, 24, 26 },
    three_other_size    = { 18, 19, 20, 22, 24 },
    wknd_fg_hex         = { 0x00, 0x33, 0x55 },
    wknd_bg_hex         = { 0xFF, 0xDD, 0xCC, 0xBB, 0xAA, 0x99 },
    wx_temp_mode        = { "now", "range", "both", "off" },
    stock_layout        = { "dual", "quad" },
    chart_hl_mode       = { "smart", "top", "bottom" },
    stock_refresh_sec   = { 5, 10, 15, 20, 30, 60, 180, 300 },
    stock_refresh_min   = { 1, 3, 5, 10, 15 },
    sched_days          = { "weekdays", "weekdays_all", "daily", "off" },
    sched_mode          = { "stock", "year_cal", "month_cal", "rotate" },
    other_mode          = { "year_cal", "month_cal", "stock", "rotate" },
    rotate_set          = { "all", "cal_only", "stock_year", "stock_month" },
    rotate_min          = { 1, 3, 5, 10, 15, 30, 60 },
    idle_return_sec     = { 0, 30, 60, 120, 300, 600 },
    weather_refresh_min = { 15, 30, 60, 120 },
    full_refresh_every  = { 1, 3, 5, 10, 30, 0 },
    fl_auto_off_sec     = { 0, 15, 30, 60 },
    fl_touch_level      = { 4, 8, 10, 14, 18 },
    text_scale          = { 90, 100, 110, 120 },
    nav_return_sec      = { 30, 60, 120, 300 },
    wd_style            = { "zh", "en" },
}

local LABELS = {
    style   = { high_contrast = "粗黑+底色", pure_black = "純黑框", classic = "灰字" },
    wd      = { zh = "日一二", en = "SMTWTFS" },
    font    = { cfont = "預設", ffont = "襯線", tfont = "粗標題", infofont = "資訊" },
    wknd_bg = { [0xFF] = "無", [0xDD] = "淺", [0xCC] = "中淺", [0xBB] = "中", [0xAA] = "中深", [0x99] = "深" },
    wknd_fg = { [0x00] = "純黑", [0x33] = "深灰", [0x55] = "灰" },
    wx_temp = { now = "目前氣溫", range = "高低區間", both = "目前+區間", off = "關" },
    full_rf = { [1] = "每次都全刷", [3] = "每3次全刷", [5] = "每5次全刷", [10] = "每10次全刷", [30] = "每30次全刷", [0] = "僅切頁全刷" },
    s_days  = { weekdays = "一~五(避假)", weekdays_all = "一~五(含假)", daily = "每天", off = "關閉時段" },
    s_mode  = { stock = "看盤", year_cal = "年曆", month_cal = "月曆", rotate = "自動輪替" },
    rot_set = { all = "看盤/年/月", cal_only = "年曆/月曆", stock_year = "看盤/年曆", stock_month = "看盤/月曆" },
    t_align = { true_center = "畫面正中", fill_center = "可用區置中" },
    hl_mode = { smart = "智慧避讓", top = "偏上方", bottom = "偏下方" },
    s_sec   = { [5] = "5秒", [10] = "10秒", [15] = "15秒", [20] = "20秒", [30] = "30秒", [60] = "1分", [180] = "3分", [300] = "5分" },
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

-- 台灣 22 縣市與主要行政區座標表（離線兩層快選；另支援線上搜尋其他鄉鎮或手動輸入經緯度）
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
        { "五股區", 25.0828, 121.4381 }, { "泰山區", 25.0588, 121.4310 }, { "鶯歌區", 24.9558, 121.3545 },
        { "三峽區", 24.9344, 121.3689 }, { "瑞芳區", 25.1091, 121.8058 }, { "金山區", 25.2219, 121.6375 },
    }},
    { city = "基隆市", dists = {
        { "仁愛區", 25.1283, 121.7419 }, { "中正區", 25.1469, 121.7662 }, { "信義區", 25.1301, 121.7652 },
        { "中山區", 25.1460, 121.7279 }, { "安樂區", 25.1340, 121.7160 }, { "暖暖區", 25.0998, 121.7372 },
        { "七堵區", 25.0959, 121.7131 },
    }},
    { city = "桃園市", dists = {
        { "桃園區", 24.9936, 121.3010 }, { "中壢區", 24.9537, 121.2257 }, { "平鎮區", 24.9457, 121.2184 },
        { "八德區", 24.9288, 121.2846 }, { "楊梅區", 24.9078, 121.1458 }, { "蘆竹區", 25.0454, 121.2929 },
        { "龜山區", 24.9927, 121.3378 }, { "龍潭區", 24.8639, 121.2116 }, { "大溪區", 24.8807, 121.2869 },
        { "大園區", 25.0644, 121.1966 }, { "觀音區", 25.0358, 121.0825 }, { "新屋區", 24.9722, 121.1060 },
        { "復興區", 24.8195, 121.3515 },
    }},
    { city = "新竹市", dists = {
        { "東區", 24.8039, 120.9912 }, { "北區", 24.8153, 120.9554 }, { "香山區", 24.7695, 120.9277 },
    }},
    { city = "新竹縣", dists = {
        { "竹北市", 24.8397, 121.0040 }, { "竹東鎮", 24.7364, 121.0919 }, { "新埔鎮", 24.8282, 121.0728 },
        { "關西鎮", 24.7927, 121.1774 }, { "湖口鄉", 24.9036, 121.0436 }, { "新豐鄉", 24.8994, 120.9850 },
        { "芎林鄉", 24.7753, 121.0794 }, { "寶山鄉", 24.7604, 120.9877 }, { "北埔鄉", 24.6993, 121.0573 },
    }},
    { city = "苗栗縣", dists = {
        { "苗栗市", 24.5602, 120.8214 }, { "頭份市", 24.6879, 120.9125 }, { "竹南鎮", 24.6857, 120.8780 },
        { "苑裡鎮", 24.4414, 120.6540 }, { "通霄鎮", 24.4895, 120.6765 }, { "後龍鎮", 24.6164, 120.7897 },
    }},
    { city = "台中市", dists = {
        { "中區", 24.1434, 120.6797 }, { "東區", 24.1367, 120.7034 }, { "南區", 24.1197, 120.6634 },
        { "西區", 24.1417, 120.6637 }, { "北區", 24.1604, 120.6806 }, { "北屯區", 24.1823, 120.7132 },
        { "西屯區", 24.1790, 120.6410 }, { "南屯區", 24.1383, 120.6401 }, { "太平區", 24.1264, 120.7185 },
        { "大里區", 24.0994, 120.6775 }, { "霧峰區", 24.0616, 120.7003 }, { "烏日區", 24.1044, 120.6238 },
        { "豐原區", 24.2520, 120.7229 }, { "潭子區", 24.2096, 120.7052 }, { "大雅區", 24.2291, 120.6478 },
        { "沙鹿區", 24.2332, 120.5660 }, { "清水區", 24.2686, 120.5597 }, { "大甲區", 24.3489, 120.6224 },
    }},
    { city = "彰化縣", dists = {
        { "彰化市", 24.0809, 120.5420 }, { "員林市", 23.9591, 120.5746 }, { "鹿港鎮", 24.0569, 120.4354 },
        { "和美鎮", 24.1107, 120.4981 }, { "溪湖鎮", 23.9624, 120.4793 }, { "田中鎮", 23.8615, 120.5855 },
    }},
    { city = "南投縣", dists = {
        { "南投市", 23.9157, 120.6845 }, { "埔里鎮", 23.9663, 120.9694 }, { "草屯鎮", 23.9776, 120.6844 },
        { "竹山鎮", 23.7563, 120.6841 }, { "集集鎮", 23.8266, 120.7836 }, { "魚池鄉", 23.8967, 120.9367 },
    }},
    { city = "雲林縣", dists = {
        { "斗六市", 23.7094, 120.5433 }, { "斗南鎮", 23.6793, 120.4793 }, { "虎尾鎮", 23.7082, 120.4313 },
        { "西螺鎮", 23.7985, 120.4660 }, { "北港鎮", 23.5754, 120.3025 }, { "麥寮鄉", 23.7495, 120.2528 },
    }},
    { city = "嘉義市", dists = {
        { "東區", 23.4801, 120.4648 }, { "西區", 23.4801, 120.4339 },
    }},
    { city = "嘉義縣", dists = {
        { "太保市", 23.4590, 120.3328 }, { "朴子市", 23.4650, 120.2470 }, { "民雄鄉", 23.5515, 120.4285 },
        { "水上鄉", 23.4281, 120.3979 }, { "中埔鄉", 23.4250, 120.5222 }, { "阿里山鄉", 23.5082, 120.8062 },
    }},
    { city = "台南市", dists = {
        { "中西區", 22.9917, 120.1972 }, { "東區", 22.9804, 120.2241 }, { "南區", 22.9616, 120.1886 },
        { "北區", 23.0108, 120.2059 }, { "安平區", 22.9964, 120.1645 }, { "安南區", 23.0472, 120.1847 },
        { "永康區", 23.0260, 120.2570 }, { "歸仁區", 22.9673, 120.2939 }, { "新化區", 23.0385, 120.3108 },
        { "仁德區", 22.9410, 120.2414 }, { "善化區", 23.1322, 120.2966 }, { "新市區", 23.0789, 120.2951 },
        { "新營區", 23.3102, 120.3167 }, { "佳里區", 23.1651, 120.1772 }, { "麻豆區", 23.1817, 120.2482 },
    }},
    { city = "高雄市", dists = {
        { "苓雅區", 22.6273, 120.3125 }, { "前鎮區", 22.5880, 120.3177 }, { "三民區", 22.6468, 120.3121 },
        { "左營區", 22.6881, 120.2930 }, { "鼓山區", 22.6524, 120.2810 }, { "楠梓區", 22.7285, 120.3284 },
        { "鳳山區", 22.6273, 120.3581 }, { "小港區", 22.5653, 120.3541 }, { "新興區", 22.6311, 120.3065 },
        { "前金區", 22.6267, 120.2947 }, { "鹽埕區", 22.6247, 120.2830 }, { "旗津區", 22.5934, 120.2693 },
        { "仁武區", 22.7016, 120.3477 }, { "大寮區", 22.6054, 120.3954 }, { "岡山區", 22.7960, 120.2957 },
        { "路竹區", 22.8565, 120.2618 }, { "橋頭區", 22.7575, 120.3057 }, { "林園區", 22.5015, 120.3958 },
        { "大社區", 22.7301, 120.3466 }, { "美濃區", 22.8997, 120.5416 }, { "旗山區", 22.8884, 120.4816 },
    }},
    { city = "屏東縣", dists = {
        { "屏東市", 22.6714, 120.4879 }, { "潮州鎮", 22.5504, 120.5428 }, { "東港鎮", 22.4650, 120.4494 },
        { "恆春鎮", 22.0040, 120.7439 }, { "萬丹鄉", 22.5898, 120.4847 }, { "內埔鄉", 22.6119, 120.5665 },
    }},
    { city = "宜蘭縣", dists = {
        { "宜蘭市", 24.7570, 121.7530 }, { "羅東鎮", 24.6770, 121.7669 }, { "蘇澳鎮", 24.5947, 121.8427 },
        { "頭城鎮", 24.8592, 121.8233 }, { "礁溪鄉", 24.8234, 121.7668 }, { "冬山鄉", 24.6345, 121.7922 },
    }},
    { city = "花蓮縣", dists = {
        { "花蓮市", 23.9872, 121.6015 }, { "吉安鄉", 23.9722, 121.5641 }, { "新城鄉", 24.0285, 121.6048 },
        { "壽豐鄉", 23.8698, 121.5112 }, { "玉里鎮", 23.3365, 121.3164 }, { "瑞穗鄉", 23.4976, 121.3767 },
    }},
    { city = "台東縣", dists = {
        { "台東市", 22.7583, 121.1444 }, { "卑南鄉", 22.7860, 121.1217 }, { "鹿野鄉", 22.9125, 121.1355 },
        { "關山鎮", 23.0475, 121.1636 }, { "池上鄉", 23.1225, 121.2194 }, { "成功鎮", 23.1003, 121.3795 },
    }},
    { city = "澎湖縣", dists = {
        { "馬公市", 23.5655, 119.5663 }, { "湖西鄉", 23.5833, 119.6596 }, { "白沙鄉", 23.6667, 119.5981 },
    }},
    { city = "金門縣", dists = {
        { "金城鎮", 24.4325, 118.3186 }, { "金湖鎮", 24.4395, 118.4148 }, { "金寧鄉", 24.4567, 118.3347 },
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
        local cshort = city:gsub("市$", ""):gsub("縣$", "")
        return cshort .. dist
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
    if not h then
        h, m = s:match("^(%d%d)(%d%d)$")
    end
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
    if s:match("^%d%d%d%d[A-Z]?$") then
        return s .. ".TW", s
    end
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

local function writeErrorLog(tag, err)
    pcall(function()
        local f = io.open(ERROR_LOG, "w")
        if f then
            f:write(string.format("%s [%s] %s: %s\n", os.date("%Y-%m-%d %H:%M:%S"), APP_VERSION, tostring(tag), tostring(err)))
            f:close()
        end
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
    for _, v in ipairs({ ... }) do
        parts[#parts + 1] = tostring(v)
    end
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

-- 設定讀寫與網路工具
function App:applyTextPrefs(prefs)
    FACE_NAME  = prefs.font_face or "cfont"
    SIZE_SCALE = (tonumber(prefs.text_scale) or 100) / 100
end

function App:loadPrefs(ctx)
    if not ctx then return DEFAULT_PREFS end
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
            local ok, dec = pcall(json.decode, content)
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
    end
    if prefs.wknd_bg_hex == 0xEE then
        prefs.wknd_bg_hex = DEFAULT_PREFS.wknd_bg_hex
    end
    local _, _, norm_s = parseHHMM(prefs.sched_start, OPEN_HOUR, OPEN_MIN)
    local _, _, norm_e = parseHHMM(prefs.sched_end, CLOSE_HOUR, CLOSE_MIN)
    prefs.sched_start = norm_s
    prefs.sched_end = norm_e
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


function App:getStockRefreshInterval(ctx, in_sched)
    local prefs = self:loadPrefs(ctx)
    local sec = tonumber(prefs.stock_refresh_sec)
    if not sec or sec <= 0 then
        sec = (tonumber(prefs.stock_refresh_min) or 5) * 60
    end
    sec = math.max(5, math.floor(sec))
    -- 非開盤時間若仍停留在看盤頁，放慢抓取節奏避免無謂打網
    if in_sched == false and sec < 60 then
        return 60
    end
    return sec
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
            list[#list + 1] = { code = sym, name = disp, locked = false }
        end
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
    if ok then return connected == true end
    return true
end

function App:httpGet(url, no_cache_buster)
    if not self:hasWifi() then return nil end
    local resp = {}
    local target = url
    if not no_cache_buster then
        local sep = url:find("?") and "&" or "?"
        target = url .. sep .. "t=" .. os.time()
    end
    local _, code = https.request{
        url = target,
        headers = {
            ["User-Agent"] = "Mozilla/5.0 (Linux; Android 10) AppleWebKit/537.36",
            ["Cache-Control"] = "no-cache",
            ["Pragma"] = "no-cache",
        },
        sink = ltn12.sink.table(resp),
    }
    if code == 200 then
        return table.concat(resp)
    end
    return nil
end

-- 電子紙刷新策略（依設定決定局部更新或每 N 次全刷新）
function App:pickRefreshType(ctx, requested)
    if requested == "full" then
        ctx.partial_refresh_count = 0
        return "full"
    end
    local every = self:loadPrefs(ctx).full_refresh_every
    if every == nil then every = 5 end
    if every == 1 then
        ctx.partial_refresh_count = 0
        return "full"
    elseif every == 0 then
        return requested or "ui"
    else
        ctx.partial_refresh_count = (ctx.partial_refresh_count or 0) + 1
        if ctx.partial_refresh_count >= every then
            ctx.partial_refresh_count = 0
            return "full"
        end
        return requested or "ui"
    end
end

-- 台灣國定假日與天氣資料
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
            local ok, dec = pcall(json.decode, content or "")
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
                local eok, enc = pcall(json.encode, tbl)
                if eok and enc then
                    local wf = io.open(cache_path, "w")
                    if wf then
                        wf:write(enc)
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
    local is_makeup = (tbl.workdays and tbl.workdays[key] == true) or false
    local is_rest = (h_name ~= nil) or (is_weekend and not is_makeup)
    return is_rest, h_name, is_makeup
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
    if prefs.wx_show_sky and wd.desc then
        parts[#parts + 1] = wd.desc
    end
    if prefs.wx_show_humidity and wd.humidity then
        parts[#parts + 1] = string.format("濕%d%%", wd.humidity)
    end
    if prefs.wx_show_rain and wd.rain then
        parts[#parts + 1] = string.format("雨%d%%", wd.rain)
    end
    return table.concat(parts, " ")
end

function App:getWeatherText(ctx, force_fetch)
    local prefs = self:loadPrefs(ctx)
    if not self:isWeatherEnabled(prefs) then return "" end
    if not self:hasWifi() then return "離線" end

    local cache_sec = (prefs.weather_refresh_min or 30) * 60
    local now_ts = os.time()
    if not force_fetch and ctx.weather_data and (now_ts - ctx.weather_data.fetched_at) < cache_sec then
        return self:formatWeatherFromData(prefs, ctx.weather_data)
    end

    local lat = tonumber(prefs.wx_lat) or WEATHER_LAT
    local lon = tonumber(prefs.wx_lon) or WEATHER_LON
    local url = string.format(
        "https://api.open-meteo.com/v1/forecast?latitude=%.4f&longitude=%.4f&current=temperature_2m,relative_humidity_2m,weather_code&daily=temperature_2m_min,temperature_2m_max,precipitation_probability_max&timezone=Asia%%2FTaipei&forecast_days=1",
        lat, lon
    )
    local body = self:httpGet(url, true)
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
            return self:formatWeatherFromData(prefs, ctx.weather_data)
        end
    end

    if ctx.weather_data then
        ctx.weather_data.fetched_at = now_ts - cache_sec + 180
        return self:formatWeatherFromData(prefs, ctx.weather_data)
    end
    return "離線"
end

function App:shiftMonth(year, month, delta)
    local m, y = month + delta, year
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

-- 自訂排程與自動輪替引擎（支援跨夜時段、國定假日避開、雙時段與輪替組合）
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
    local start_m = sh * 60 + sm
    local end_m   = eh * 60 + em
    local cur_m   = now.hour * 60 + now.min

    if start_m == end_m then
        return self:isScheduleDayAllowed(ctx, now, sched_days)
    elseif start_m < end_m then
        if cur_m < start_m or cur_m >= end_m then return false end
        return self:isScheduleDayAllowed(ctx, now, sched_days)
    else
        -- 跨午夜時段（例如 21:30 ~ 04:00）
        if cur_m >= start_m then
            return self:isScheduleDayAllowed(ctx, now, sched_days)
        elseif cur_m < end_m then
            local prev_dt = os.date("*t", os.time(now) - 86400)
            return self:isScheduleDayAllowed(ctx, prev_dt, sched_days)
        end
        return false
    end
end

function App:getScheduledTargetMode(ctx)
    local prefs = self:loadPrefs(ctx)
    local in_sched = self:isInScheduleWindow(ctx)
    local mode = in_sched and (prefs.sched_mode or "stock") or (prefs.other_mode or "year_cal")
    return mode, in_sched
end

function App:getRotateList(prefs, allow_stock)
    local base = ROTATE_LISTS[prefs.rotate_set or "all"] or ROTATE_LISTS.all
    local out = {}
    for _, m in ipairs(base) do
        if allow_stock or m ~= "stock" then
            out[#out + 1] = m
        end
    end
    if #out == 0 then out[1] = "year_cal" end
    return out
end

-- 保留給舊版 main.lua 啟動相容：若目前排程目標即看盤則回傳 true
function App:isMarketHours(ctx)
    local mode = self:getScheduledTargetMode(ctx)
    if mode == "stock" then return true end
    if mode == "rotate" then
        local prefs = ctx and self:loadPrefs(ctx) or DEFAULT_PREFS
        local list = self:getRotateList(prefs, true)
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

-- 電源、背光與計時器管理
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

-- 手動切頁後，閒置達到 idle_return_sec 秒自動交回排程接管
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
        pcall(function()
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
        pcall(function()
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

-- 設定面板與觸控防誤觸
function App:closeLocationDialog(ctx)
    if ctx.loc_dialog then
        local d = ctx.loc_dialog
        ctx.loc_dialog = nil
        UIManager:close(d)
    end
end

function App:closeChartDialog(ctx)
    if ctx.chart_dialog then
        local d = ctx.chart_dialog
        ctx.chart_dialog = nil
        UIManager:close(d)
    end
end

function App:closeSettingsDialog(ctx)
    self:unscheduleKey(ctx, "settings_idle")
    self:closeLocationDialog(ctx)
    self:closeChartDialog(ctx)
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
        if fetch then ctx.quote_cache = {} end
        if sched_changed then
            self:showScheduledView(ctx, "full")
        else
            self:redrawCurrentView(ctx, "full", fetch)
        end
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
        if ctx.current_mode == "year_cal" or ctx.current_mode == "month_cal" then
            self:armNavReset(ctx)
        end
    end
    touchLog(ctx, tag, (type(ges) == "table" and ges.ges) or "?", tostring(x) .. "," .. tostring(y), reason or "PASS")
    return reason ~= nil
end

function App:openSettingsDeferred(ctx)
    local t = nowTs()
    if ctx.settings_dialog or (ctx.settings_opening_at and (t - ctx.settings_opening_at) < 1.5) then return end
    ctx.settings_opening_at = t
    ctx.settings_page = ctx.settings_page or 1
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
        self:showYearCalendar(ctx, self:pickRefreshType(ctx, "partial"), false)
    elseif ctx.current_mode == "month_cal" and ctx.focus_year then
        local y, m = self:shiftMonth(ctx.focus_year, ctx.focus_month, dir)
        if y >= 2000 and y <= 2100 then
            self:showThreeMonthCalendar(ctx, y, m, self:pickRefreshType(ctx, "partial"), false)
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
                    local sym = normalizeSymbol(input_dlg:getInputText())
                    UIManager:close(input_dlg)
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
        }},
    }
    UIManager:show(input_dlg)
    if input_dlg.onShowKeyboard then input_dlg:onShowKeyboard() end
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
                    if raw and raw:gsub("%s+", "") ~= "" then
                        local hn, _, norm = tryParseHHMM(raw)
                        if hn and norm then
                            prefs[pref_key] = norm
                            ctx.prefs_dirty = true
                            ctx.prefs_sched_changed = true
                            app:savePrefs(ctx)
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
        title = "輸入台灣地名(如 恆春、綠島) 或 緯度,經度",
        input = string.format("%.4f, %.4f", tonumber(prefs.wx_lat) or WEATHER_LAT, tonumber(prefs.wx_lon) or WEATHER_LON),
        buttons = {{
            {
                text = "取消",
                callback = function()
                    UIManager:close(input_dlg)
                    ctx.settings_editing = false
                    app:showCityPicker(ctx)
                end,
            },
            {
                text = "確定",
                is_enter_default = true,
                callback = function()
                    local raw = input_dlg:getInputText() or ""
                    UIManager:close(input_dlg)
                    local s = raw:gsub("，", ","):gsub("^%s+", ""):gsub("%s+$", "")
                    if s ~= "" then
                        local lat_s, lon_s = s:match("^([%-]?%d+%.?%d*)%s*[,%s]+%s*([%-]?%d+%.?%d*)$")
                        local lat_n, lon_n = tonumber(lat_s), tonumber(lon_s)
                        if lat_n and lon_n and lat_n >= -90 and lat_n <= 90 and lon_n >= -180 and lon_n <= 180 then
                            prefs.wx_city = "自訂"
                            prefs.wx_dist = string.format("%.2f,%.2f", lat_n, lon_n)
                            prefs.wx_lat = lat_n
                            prefs.wx_lon = lon_n
                            ctx.weather_data = nil
                            ctx.prefs_dirty = true
                            app:savePrefs(ctx)
                            ctx.settings_editing = false
                            app:showSettingsDialog(ctx)
                            return
                        else
                            -- 線上搜尋台灣地名座標（Open-Meteo Geocoding API）
                            local geo_url = "https://geocoding-api.open-meteo.com/v1/search?name=" .. urlEncode(s) .. "&count=1&language=zh&countryCode=TW"
                            local body = app:httpGet(geo_url, true)
                            local ok, data = pcall(json.decode, body or "")
                            if ok and data and data.results and data.results[1] and type(data.results[1].latitude) == "number" then
                                local r = data.results[1]
                                prefs.wx_city = (type(r.admin1) == "string" and r.admin1 ~= "") and r.admin1 or "台灣"
                                prefs.wx_dist = (type(r.name) == "string" and r.name ~= "") and r.name or s
                                prefs.wx_lat = r.latitude
                                prefs.wx_lon = r.longitude
                                ctx.weather_data = nil
                                ctx.prefs_dirty = true
                                app:savePrefs(ctx)
                                ctx.settings_editing = false
                                app:showSettingsDialog(ctx)
                                return
                            else
                                UIManager:show(InfoMessage:new{ text = "查無「" .. s .. "」座標（請確認已連網或直接輸入 緯度,經度）", timeout = 4 })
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
    app:closeLocationDialog(ctx)
    ctx.settings_editing = true

    local rows, cur_row = {}, {}
    for _, d in ipairs(city_entry.dists) do
        local is_cur = (prefs.wx_city == city_entry.city and prefs.wx_dist == d[1])
        cur_row[#cur_row + 1] = {
            text = is_cur and ("●" .. d[1]) or d[1],
            callback = function()
                app:closeLocationDialog(ctx)
                prefs.wx_city = city_entry.city
                prefs.wx_dist = d[1]
                prefs.wx_lat  = d[2]
                prefs.wx_lon  = d[3]
                ctx.weather_data = nil
                ctx.prefs_dirty = true
                app:savePrefs(ctx)
                ctx.settings_editing = false
                app:showSettingsDialog(ctx)
            end,
        }
        if #cur_row == 3 then
            rows[#rows + 1] = cur_row
            cur_row = {}
        end
    end
    if #cur_row > 0 then rows[#rows + 1] = cur_row end

    rows[#rows + 1] = {
        {
            text = "換其他縣市",
            callback = function()
                app:closeLocationDialog(ctx)
                app:showCityPicker(ctx)
            end,
        },
        {
            text = "搜尋/輸入座標",
            callback = function()
                app:closeLocationDialog(ctx)
                app:promptCustomLocation(ctx)
            end,
        },
        {
            text = "返回設定",
            callback = function()
                app:closeLocationDialog(ctx)
                ctx.settings_editing = false
                app:showSettingsDialog(ctx)
            end,
        },
    }

    local dlg = ButtonDialog:new{
        title = "選擇行政區：" .. city_entry.city,
        title_align = "center",
        tap_close_callback = function()
            ctx.loc_dialog = nil
            ctx.settings_editing = false
            app:onSettingsClosed(ctx)
        end,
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

    local rows, cur_row = {}, {}
    for _, entry in ipairs(TW_LOCATIONS) do
        local is_cur = (prefs.wx_city == entry.city)
        cur_row[#cur_row + 1] = {
            text = is_cur and ("●" .. entry.city) or entry.city,
            callback = function()
                app:closeLocationDialog(ctx)
                app:showDistrictPicker(ctx, entry)
            end,
        }
        if #cur_row == 3 then
            rows[#rows + 1] = cur_row
            cur_row = {}
        end
    end
    cur_row[#cur_row + 1] = {
        text = "搜尋/座標",
        callback = function()
            app:closeLocationDialog(ctx)
            app:promptCustomLocation(ctx)
        end,
    }
    cur_row[#cur_row + 1] = {
        text = "返回設定",
        callback = function()
            app:closeLocationDialog(ctx)
            ctx.settings_editing = false
            app:showSettingsDialog(ctx)
        end,
    }
    rows[#rows + 1] = cur_row

    local dlg = ButtonDialog:new{
        title = "選擇天氣縣市 (" .. tostring(prefs.wx_city or "") .. " " .. tostring(prefs.wx_dist or "") .. ")",
        title_align = "center",
        tap_close_callback = function()
            ctx.loc_dialog = nil
            ctx.settings_editing = false
            app:onSettingsClosed(ctx)
        end,
        buttons = rows,
    }
    ctx.loc_dialog = dlg
    UIManager:show(dlg)
end


function App:getChartComplexityLabel(prefs)
    local full_day  = (prefs.chart_full_day ~= false)
    local sym_y     = (prefs.chart_sym_y ~= false)
    local show_y    = (prefs.chart_show_yaxis ~= false)
    local show_x    = (prefs.chart_show_xaxis ~= false)
    local show_grid = (prefs.chart_show_grid ~= false)
    local show_hl   = (prefs.chart_show_hl ~= false)
    local show_vol  = (prefs.chart_show_vol ~= false)
    local hl_mode   = prefs.chart_hl_mode or "smart"
    if full_day and sym_y and show_y and show_x and show_grid and show_hl and show_vol and hl_mode == "smart" then
        return "完整"
    elseif full_day and sym_y and show_y and show_x and show_grid and (not show_hl) and (not show_vol) then
        return "標準"
    elseif (not show_y) and (not show_x) and (not show_grid) and (not show_hl) and (not show_vol) then
        return "極簡"
    end
    return "自訂"
end

function App:applyChartPreset(prefs, preset)
    if preset == "minimal" then
        prefs.chart_full_day   = true
        prefs.chart_sym_y      = true
        prefs.chart_show_yaxis = false
        prefs.chart_show_xaxis = false
        prefs.chart_show_grid  = false
        prefs.chart_show_hl    = false
        prefs.chart_show_vol   = false
    elseif preset == "standard" then
        prefs.chart_full_day   = true
        prefs.chart_sym_y      = true
        prefs.chart_show_yaxis = true
        prefs.chart_show_xaxis = true
        prefs.chart_show_grid  = true
        prefs.chart_show_hl    = false
        prefs.chart_show_vol   = false
    else
        prefs.chart_full_day   = true
        prefs.chart_sym_y      = true
        prefs.chart_show_yaxis = true
        prefs.chart_show_xaxis = true
        prefs.chart_show_grid  = true
        prefs.chart_show_hl    = true
        prefs.chart_show_vol   = true
        prefs.chart_hl_mode    = "smart"
    end
end

function App:showChartOptionsDialog(ctx)
    local app = self
    local prefs = app:loadPrefs(ctx)
    app:closeSettingsDialog(ctx)
    ctx.settings_editing = true

    local function toggleChart(key)
        prefs[key] = not (prefs[key] ~= false)
        ctx.prefs_dirty = true
        app:savePrefs(ctx)
        app:showChartOptionsDialog(ctx)
    end
    local function setPreset(preset)
        app:applyChartPreset(prefs, preset)
        ctx.prefs_dirty = true
        app:savePrefs(ctx)
        app:showChartOptionsDialog(ctx)
    end
    local function cbtn(label, key, on_txt, off_txt)
        local is_on = (prefs[key] ~= false)
        return {
            text = label .. "：" .. (is_on and (on_txt or "開") or (off_txt or "關")),
            callback = function() toggleChart(key) end,
        }
    end

    local mode_lbl = app:getChartComplexityLabel(prefs)
    local rows = {
        {
            { text = (mode_lbl == "極簡" and "●極簡" or "極簡"), callback = function() setPreset("minimal") end },
            { text = (mode_lbl == "標準" and "●標準" or "標準"), callback = function() setPreset("standard") end },
            { text = (mode_lbl == "完整" and "●完整" or "完整"), callback = function() setPreset("full") end },
        },
        { cbtn("時間軸比例", "chart_full_day", "全日固定", "撐滿全寬"), cbtn("平盤置中", "chart_sym_y", "對稱置中", "緊貼高低") },
        { cbtn("左側價位", "chart_show_yaxis"), cbtn("底部時間", "chart_show_xaxis") },
        { cbtn("背景格線", "chart_show_grid"), cbtn("高低標註", "chart_show_hl") },
        { cbtn("底部成交量", "chart_show_vol"),
          {
              text = "高低避讓：" .. (LABELS.hl_mode[prefs.chart_hl_mode or "smart"] or "智慧避讓"),
              callback = function()
                  prefs.chart_hl_mode = cycleOption(OPTS.chart_hl_mode, prefs.chart_hl_mode or "smart")
                  ctx.prefs_dirty = true
                  app:savePrefs(ctx)
                  app:showChartOptionsDialog(ctx)
              end,
          } },
        {
            {
                text = "返回上層設定",
                callback = function()
                    app:closeChartDialog(ctx)
                    ctx.settings_editing = false
                    app:showSettingsDialog(ctx)
                end,
            },
        },
        {
            {
                text = "完成並套用",
                callback = function()
                    app:closeChartDialog(ctx)
                    ctx.settings_editing = false
                    app:onSettingsClosed(ctx)
                end,
            },
        },
    }

    local dlg = ButtonDialog:new{
        title = "走勢圖複雜度設定 (" .. mode_lbl .. ")",
        title_align = "center",
        tap_close_callback = function()
            ctx.chart_dialog = nil
            ctx.settings_editing = false
            app:onSettingsClosed(ctx)
        end,
        buttons = rows,
    }
    ctx.chart_dialog = dlg
    UIManager:show(dlg)
end

-- 五分頁白話設定面板：頂列 / 日曆 / 看盤 / 排程 / 系統
function App:showSettingsDialog(ctx)
    local app = self
    app:wakeFrontlight(ctx)
    app:closeSettingsDialog(ctx)
    ctx.settings_opening_at = nowTs()

    local ok, err = pcall(function()
        local prefs = app:loadPrefs(ctx)
        prefs.custom_slots = prefs.custom_slots or { "0050.TW", "2330.TW", "AAPL" }
        local page = (ctx.settings_page and ctx.settings_page >= 1 and ctx.settings_page <= 5) and ctx.settings_page or 1

        local function reopen(mutator, need_fetch, sched_changed)
            mutator()
            ctx.prefs_dirty = true
            if need_fetch then ctx.prefs_need_fetch = true end
            if sched_changed then ctx.prefs_sched_changed = true end
            app:applyTextPrefs(prefs)
            app:savePrefs(ctx)
            app:showSettingsDialog(ctx)
        end
        local function cyc(label, key, fmt, need_fetch, extra, sched_changed)
            local opts = OPTS[key]
            local v = prefs[key]
            return {
                text = label .. "：" .. (fmt and fmt(v) or tostring(v)),
                callback = function()
                    reopen(function()
                        prefs[key] = cycleOption(opts, prefs[key])
                        if extra then extra(prefs[key]) end
                    end, need_fetch, sched_changed)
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
                text = (page == n) and ("●" .. label) or label,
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

        local pages = {
            -- 第 1 頁：頂列（頂部文字、按鈕開關、對齊與天氣地點/細節）
            {
                { tog("頂列日期", "top_show_date"), tog("頂列星期", "top_show_wday") },
                { tog("頂列時間", "top_show_time"), cyc("頂列字級", "top_font_size") },
                { cyc("頂列對齊", "top_align", function(v) return LABELS.t_align[v] or v end), tog("左上切換鈕", "top_show_left") },
                { tog("右上退出鈕", "top_show_exit"), tog("頂列地名", "top_show_loc") },
                {
                    {
                        text = "地點：" .. tostring(prefs.wx_city or ""):gsub("市$", ""):gsub("縣$", "") .. " " .. tostring(prefs.wx_dist or ""),
                        callback = function()
                            app:showCityPicker(ctx)
                        end,
                    },
                    cyc("氣溫顯示", "wx_temp_mode", function(v) return LABELS.wx_temp[v] or v end),
                },
                { tog("晴陰文字", "wx_show_sky"), tog("空氣濕度", "wx_show_humidity") },
                { tog("降雨機率", "wx_show_rain"),
                  {
                      text = "立即刷新天氣",
                      callback = function()
                          ctx.prefs_dirty = false
                          ctx.weather_data = nil
                          app:closeSettingsDialog(ctx)
                          app:getWeatherText(ctx, true)
                          app:redrawCurrentView(ctx, "full", false)
                      end,
                  } },
            },
            -- 第 2 頁：日曆（全年月曆與放大月字級／底色）
            {
                { cyc("假日樣式", "style_mode", function(v) return LABELS.style[v] or v end), tog("數字加粗", "cal_bold") },
                { cyc("週末底色", "wknd_bg_hex", function(v) return LABELS.wknd_bg[v] or formatHexByte(v) end),
                  cyc("週末字色", "wknd_fg_hex", function(v) return LABELS.wknd_fg[v] or formatHexByte(v) end) },
                { cyc("全年月曆字", "cal_font_size"), cyc("整體縮放", "text_scale", function(v) return v .. "%" end) },
                { cyc("放大月主月字", "three_focus_size"), cyc("放大月上下字", "three_other_size") },
                { tog("放大月星期欄", "show_wd_header"), tog("全年星期欄", "year_wd_header") },
                { cyc("星期格式", "wd_style", function(v) return LABELS.wd[v] or v end),
                  {
                      text = "字型：" .. (LABELS.font[prefs.font_face] or (tostring(prefs.font_face):gsub("%.%w+$", "")):sub(1, 10)),
                      callback = function()
                          reopen(function() prefs.font_face = cycleOption(getFontOptions(), prefs.font_face) end)
                      end,
                  } },
            },
            -- 第 3 頁：看盤（股票版面、自訂代號、走勢圖複雜度與手動刷新）
            {
                { cyc("股票格數", "stock_layout", function(v) return (v == "quad") and "4格(田字)" or "2格(上下)" end, true),
                  cyc("報價更新", "stock_refresh_sec", function(v) return LABELS.s_sec[v] or (tostring(v) .. "秒") end) },
                { { text = "第1格: ^TWII (固定)", enabled = false, callback = function() end }, slot_btn(1, "第2格: ") },
                {
                    {
                        text = "走勢圖：" .. app:getChartComplexityLabel(prefs),
                        callback = function()
                            reopen(function()
                                local cur = app:getChartComplexityLabel(prefs)
                                if cur == "完整" then
                                    app:applyChartPreset(prefs, "minimal")
                                elseif cur == "極簡" then
                                    app:applyChartPreset(prefs, "standard")
                                else
                                    app:applyChartPreset(prefs, "full")
                                end
                            end)
                        end,
                    },
                    {
                        text = "走勢圖細項 ▸",
                        callback = function()
                            app:showChartOptionsDialog(ctx)
                        end,
                    },
                },
                { tog("看盤更新時間", "stock_show_updated"), tog("看盤底部說明", "stock_show_hint") },
                {
                    {
                        text = "立即強制刷新報價",
                        callback = function()
                            ctx.prefs_dirty = false
                            ctx.quote_cache = {}
                            ctx.quote_fetched_at = 0
                            app:closeSettingsDialog(ctx)
                            app:showDashboard(ctx, true, "full", true, false)
                        end,
                    },
                },
            },
            -- 第 4 頁：排程（主時段、其他時間、自動輪替與回排程秒數）
            {
                {
                    {
                        text = "主時段開始：" .. tostring(prefs.sched_start),
                        callback = function()
                            app:closeSettingsDialog(ctx)
                            app:promptEditTime(ctx, "sched_start", "主時段開始時間")
                        end,
                    },
                    {
                        text = "主時段結束：" .. tostring(prefs.sched_end),
                        callback = function()
                            app:closeSettingsDialog(ctx)
                            app:promptEditTime(ctx, "sched_end", "主時段結束時間")
                        end,
                    },
                },
                { cyc("排程適用日", "sched_days", function(v) return LABELS.s_days[v] or v end, false, nil, true),
                  cyc("主時段顯示", "sched_mode", function(v) return LABELS.s_mode[v] or v end, false, nil, true) },
                { cyc("其他時間顯示", "other_mode", function(v) return LABELS.s_mode[v] or v end, false, nil, true),
                  cyc("閒置回排程", "idle_return_sec", function(v) return (v > 0) and (v .. "秒") or "不自動回" end, false, nil, true) },
                { cyc("輪替頁面", "rotate_set", function(v) return LABELS.rot_set[v] or v end, false, nil, true),
                  cyc("輪替間隔", "rotate_min", function(v) return v .. "分" end, false, nil, true) },
            },
            -- 第 5 頁：系統（刷新策略、背光、操作、退出）
            {
                { cyc("電子紙全刷", "full_refresh_every", function(v) return LABELS.full_rf[v] or (tostring(v) .. "次") end),
                  cyc("天氣更新", "weather_refresh_min", function(v) return v .. "分" end) },
                { cyc("亮燈秒數", "fl_auto_off_sec", function(v) return (v > 0) and (v .. "秒關") or "手動" end, false, function(v)
                      if v == 0 then app:unscheduleKey(ctx, "fl_off_task") end
                  end),
                  cyc("亮燈亮度", "fl_touch_level", nil, false, function(v)
                      pcall(function()
                          local powerd = Device:hasFrontlight() and Device:getPowerDevice()
                          if powerd and powerd.setIntensity then powerd:setIntensity(v) end
                      end)
                  end) },
                { tog("實體翻頁鍵", "page_keys"), cyc("翻頁回今天", "nav_return_sec", function(v) return v .. "秒" end) },
                { {
                      text = "立即刷新天氣假日",
                      callback = function()
                          ctx.prefs_dirty = false
                          app:closeSettingsDialog(ctx)
                          local cy = os.date("*t").year
                          app:getWeatherText(ctx, true)
                          app:getYearHolidayTable(ctx, cy, true)
                          app:getYearHolidayTable(ctx, cy + 1, true)
                          app:redrawCurrentView(ctx, "full", false)
                      end,
                  },
                  {
                      text = "恢復出廠預設",
                      callback = function()
                          reopen(function()
                              for k, v in pairs(DEFAULT_PREFS) do
                                  prefs[k] = (type(v) == "table") and { v[1], v[2], v[3] } or v
                              end
                              ctx.weather_data = nil
                          end, true, true)
                      end,
                  } },
                { tog("觸控除錯紀錄", "touch_log"),
                  {
                      text = "退出看板回書庫",
                      callback = function()
                          ctx.prefs_dirty = false
                          app:closeView(ctx, true, false)
                      end,
                  } },
            },
        }
        if prefs.stock_layout == "quad" then
            table.insert(pages[3], 3, { slot_btn(2, "第3格: "), slot_btn(3, "第4格: ") })
        end

        local rows = { { tab(1, "頂列"), tab(2, "日曆"), tab(3, "看盤"), tab(4, "排程"), tab(5, "系統") } }
        for _, r in ipairs(pages[page]) do rows[#rows + 1] = r end
        rows[#rows + 1] = {
            {
                text = "切到看盤",
                callback = function()
                    ctx.prefs_dirty = false
                    app:closeSettingsDialog(ctx)
                    app:showDashboard(ctx, true, "full", true, false)
                end,
            },
            {
                text = "切到年曆",
                callback = function()
                    ctx.prefs_dirty = false
                    app:closeSettingsDialog(ctx)
                    ctx.manual_override = true
                    app:showYearCalendar(ctx, "full", false)
                end,
            },
            {
                text = "切到月曆",
                callback = function()
                    ctx.prefs_dirty = false
                    app:closeSettingsDialog(ctx)
                    ctx.manual_override = true
                    local n = os.date("*t")
                    app:showThreeMonthCalendar(ctx, n.year, n.month, "full", false)
                end,
            },
        }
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
        ctx.settings_dialog = nil
        ctx.settings_opening_at = nil
        touchLog(ctx, "ERROR", "showSettingsDialog", err)
        UIManager:show(InfoMessage:new{ text = "開啟設定失敗: " .. tostring(err), timeout = 5 })
    end
end

-- 共用 UI 元件：動態頂部狀態列（支援獨立字級、左右按鈕開關與畫面正中對齊）
function App:getHeaderHeight(ctx)
    local sz = self:loadPrefs(ctx).top_font_size or 19
    local px = math.max(48, math.floor(sz * 2.15 + 10))
    return Screen:scaleBySize(px)
end

function App:buildTopBar(ctx, grid_w, header_h, btn_w, left_label, right_label)
    local prefs = self:loadPrefs(ctx)
    local now = os.date("*t")
    local bar_h = header_h - Screen:scaleBySize(4)
    local has_left  = (left_label ~= nil and left_label ~= "")
    local has_right = (right_label ~= nil and right_label ~= "")
    local true_center = (prefs.top_align ~= "fill_center")

    local pad_left_span  = (true_center and (not has_left) and has_right)
    local pad_right_span = (true_center and has_left and (not has_right))
    local left_used  = (has_left or pad_left_span) and btn_w or 0
    local right_used = (has_right or pad_right_span) and btn_w or 0
    local mid_w = math.max(80, grid_w - left_used - right_used)
    local top_sz = prefs.top_font_size or 19

    local function navBtn(txt)
        return FrameContainer:new{
            width = btn_w, height = bar_h, padding = 0,
            bordersize = Screen:scaleBySize(2), color = Blitbuffer.COLOR_BLACK, background = Blitbuffer.COLOR_WHITE,
            CenterContainer:new{
                dimen = { w = btn_w, h = bar_h },
                TextWidget:new{ text = txt, face = getFace(math.min(21, math.max(17, top_sz))), bold = true },
            },
        }
    end

    local dt_parts = {}
    if ctx.current_mode == "year_cal" and ctx.year_view and ctx.year_view ~= now.year then
        dt_parts[#dt_parts + 1] = string.format("【%d年】", ctx.year_view)
    end
    local date_chunk = ""
    if prefs.top_show_date then
        date_chunk = string.format("%02d/%02d", now.month, now.day)
    end
    if prefs.top_show_wday then
        date_chunk = date_chunk .. string.format("(%s)", WDAY_ZH[now.wday] or "")
    end
    if date_chunk ~= "" then dt_parts[#dt_parts + 1] = date_chunk end
    if prefs.top_show_time then dt_parts[#dt_parts + 1] = self:formatTime12(now) end

    local left_txt = table.concat(dt_parts, " ")
    local wx_txt = self:getWeatherText(ctx, false)
    local center_text
    if left_txt ~= "" and wx_txt ~= "" then
        center_text = left_txt .. " | " .. wx_txt
    elseif left_txt ~= "" then
        center_text = left_txt
    elseif wx_txt ~= "" then
        center_text = wx_txt
    else
        center_text = "·"
    end

    local bar = HorizontalGroup:new{ align = "center" }
    if has_left then
        table.insert(bar, navBtn(left_label))
    elseif pad_left_span then
        table.insert(bar, HorizontalSpan:new{ width = btn_w })
    end
    table.insert(bar, FrameContainer:new{
        width = mid_w, height = bar_h, padding = 0, bordersize = 0, background = Blitbuffer.COLOR_WHITE,
        CenterContainer:new{
            dimen = { w = mid_w, h = bar_h },
            TextWidget:new{
                text = center_text,
                face = getFace(top_sz),
                bold = prefs.cal_bold,
                max_width = mid_w - Screen:scaleBySize(8),
            },
        },
    })
    if has_right then
        table.insert(bar, navBtn(right_label))
    elseif pad_right_span then
        table.insert(bar, HorizontalSpan:new{ width = btn_w })
    end
    return bar, has_left, has_right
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
            width = cell_w, height = wk_h, padding = 0, bordersize = 0, background = wk_bg,
            CenterContainer:new{
                dimen = { w = cell_w, h = wk_h },
                TextWidget:new{ text = wn, face = getFace(font_sz), bold = true, fgcolor = wk_fg },
            },
        })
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
            if is_national_holiday then
                border = 1
                b_color = Blitbuffer.COLOR_GRAY
            end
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
        if valid then
            is_rest, h_name = self:getDayHolidayInfo(ctx, year, m, d_num, is_wknd)
        end
        table.insert(d_row, self:buildDayCell(prefs, cell_w, cell_h, tostring(d_num), font_sz, valid, is_today, is_rest, h_name ~= nil))
        if slot % 7 == 0 then
            table.insert(m_box, d_row)
            d_row = HorizontalGroup:new{ align = "center" }
        end
    end
end

-- 統一全螢幕視窗裝載器（永遠 modal = false，無右上按鈕時設定點擊區延伸至最右）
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
            TapTopSettings = {
                GestureRange:new{
                    ges = "tap",
                    range = Geom:new{ x = left_lim, y = 0, w = math.max(40, right_lim - left_lim), h = top_hit_bottom },
                },
            },
            HoldTopSettings = {
                GestureRange:new{
                    ges = "hold",
                    range = Geom:new{ x = 0, y = 0, w = sw, h = top_hit_bottom + Screen:scaleBySize(16) },
                },
            },
            TapBody = {
                GestureRange:new{ ges = "tap", range = Geom:new{ x = 0, y = 0, w = sw, h = sh } },
            },
            PanBody = {
                GestureRange:new{ ges = "pan_release", range = Geom:new{ x = 0, y = 0, w = sw, h = sh } },
            },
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
            UIManager:show(InfoMessage:new{ text = "外掛錯誤(" .. tag .. "): " .. tostring(res), timeout = 5 })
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
            if opts.has_left and px <= left_lim then
                if opts.on_left then opts.on_left() end
                return true
            elseif opts.has_right and px >= right_lim then
                if opts.on_right then opts.on_right() end
                return true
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
    if not force_fetch and ctx.quote_cache[symbol] then
        return ctx.quote_cache[symbol], true
    end

    local enc_sym = urlEncode(symbol)
    local urls = {
        "https://query1.finance.yahoo.com/v8/finance/chart/" .. enc_sym .. "?interval=1m&range=1d&includePrePost=false",
        "https://query2.finance.yahoo.com/v8/finance/chart/" .. enc_sym .. "?interval=5m&range=1d&includePrePost=false",
    }

    for _, url in ipairs(urls) do
        local body = self:httpGet(url, false)
        if body and body ~= "" then
            local ok, data = pcall(json.decode, body)
            if ok and data and data.chart and data.chart.result and data.chart.result[1] then
                local res = data.chart.result[1]
                local meta = res.meta or {}
                local price = meta.regularMarketPrice
                local prev  = meta.chartPreviousClose or meta.previousClose
                if type(price) == "number" and type(prev) == "number" and prev > 0 then
                    local diff = price - prev
                    local pct = (diff / prev) * 100
                    local m_ts = type(meta.regularMarketTime) == "number" and meta.regularMarketTime or os.time()
                    local gmt_off = type(meta.gmtoffset) == "number" and meta.gmtoffset or 28800

                    local reg = meta.currentTradingPeriod and meta.currentTradingPeriod.regular or nil
                    local sess_start = (reg and type(reg.start) == "number") and reg.start or nil
                    local sess_end   = (reg and type(reg["end"]) == "number") and reg["end"] or nil

                    -- 若 Yahoo 未附帶 regular 交易區間，台股預設推算當日 09:00 ~ 13:30
                    if (not sess_start or not sess_end or sess_end <= sess_start) and (symbol == "^TWII" or symbol:match("%.TW$")) then
                        local d = os.date("*t", m_ts)
                        sess_start = os.time{ year = d.year, month = d.month, day = d.day, hour = 9, min = 0, sec = 0 }
                        sess_end   = os.time{ year = d.year, month = d.month, day = d.day, hour = 13, min = 30, sec = 0 }
                    end

                    local timestamps = res.timestamp or {}
                    local q_ind = res.indicators and res.indicators.quote and res.indicators.quote[1] or {}
                    local closes = q_ind.close or {}
                    local vols   = q_ind.volume or {}

                    local series, points = {}, {}
                    local n_ts = #timestamps
                    if n_ts > 0 then
                        for i = 1, n_ts do
                            local c = closes[i]
                            local t = timestamps[i]
                            if type(c) == "number" and type(t) == "number" then
                                local v = (type(vols[i]) == "number" and vols[i] >= 0) and vols[i] or 0
                                series[#series + 1] = { ts = t, close = c, vol = v }
                                points[#points + 1] = c
                            end
                        end
                    else
                        for _, c in ipairs(closes) do
                            if type(c) == "number" then
                                series[#series + 1] = { ts = nil, close = c, vol = 0 }
                                points[#points + 1] = c
                            end
                        end
                    end

                    if #series == 0 then
                        local t0 = sess_start or (m_ts - 60)
                        series = { { ts = t0, close = prev, vol = 0 }, { ts = m_ts, close = price, vol = 0 } }
                        points = { prev, price }
                    else
                        local last_pt = series[#series]
                        if math.abs(last_pt.close - price) > 0.0001 then
                            local append_ts = m_ts
                            if last_pt.ts and append_ts < last_pt.ts then append_ts = last_pt.ts end
                            series[#series + 1] = { ts = append_ts, close = price, vol = 0 }
                            points[#points + 1] = price
                        end
                    end

                    if not sess_start and series[1].ts then sess_start = series[1].ts end
                    if not sess_end and series[#series].ts then sess_end = series[#series].ts end

                    local high_v, low_v = points[1], points[1]
                    for _, v in ipairs(points) do
                        if v > high_v then high_v = v end
                        if v < low_v then low_v = v end
                    end
                    if type(meta.regularMarketDayHigh) == "number" and meta.regularMarketDayHigh > high_v then
                        high_v = meta.regularMarketDayHigh
                    end
                    if type(meta.regularMarketDayLow) == "number" and meta.regularMarketDayLow > 0 and meta.regularMarketDayLow < low_v then
                        low_v = meta.regularMarketDayLow
                    end

                    local m_date = os.date("%Y-%m-%d", m_ts)
                    local m_str  = os.date("%m/%d %H:%M", m_ts)
                    local q = {
                        name        = item.name or symbol:gsub("%.TW$", ""),
                        code        = symbol,
                        arrow       = (diff >= 0) and "▲" or "▼",
                        is_up       = (diff >= 0),
                        price       = string.format("%.2f", price),
                        change      = string.format("%+.2f (%+.2f%%)", diff, pct),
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
                    ctx.quote_cache[symbol] = q
                    ctx.quote_fetched_at = os.time()
                    ctx.quote_updated_str = self:formatTime12(os.date("*t"))
                    if symbol == FIXED_TWII.code or not ctx.quote_market_date then
                        ctx.quote_market_date = m_date
                        ctx.quote_market_str  = m_str
                    end
                    return q, true
                end
            end
        end
    end
    return nil, false
end

local function fmtChartPrice(val, ref_prev, compact)
    if (ref_prev or 0) >= 1000 then
        return compact and string.format("%.0f", val) or string.format("%.2f", val)
    end
    return compact and string.format("%.1f", val) or string.format("%.2f", val)
end

local function fmtChartVol(v)
    if v >= 1e8 then
        return (v >= 1e9) and string.format("%.0f億", v / 1e8) or string.format("%.1f億", v / 1e8)
    elseif v >= 1e4 then
        return (v >= 1e5) and string.format("%.0f萬", v / 1e4) or string.format("%.1f萬", v / 1e4)
    elseif v >= 1e3 then
        return string.format("%.1fK", v / 1e3)
    end
    return string.format("%.0f", v)
end

function App:buildChartWidget(prefs, quote, chart_w, chart_h, compact)
    local prev_close = quote.prev or 100
    local series = quote.series
    if not series or #series == 0 then
        series = {}
        for _, v in ipairs(quote.points or { prev_close, prev_close }) do
            series[#series + 1] = { ts = nil, close = v, vol = 0 }
        end
    end

    local full_day  = (prefs.chart_full_day ~= false)
    local sym_y     = (prefs.chart_sym_y ~= false)
    local show_y    = (prefs.chart_show_yaxis ~= false)
    local show_x    = (prefs.chart_show_xaxis ~= false)
    local show_grid = (prefs.chart_show_grid ~= false)
    local show_hl   = (prefs.chart_show_hl ~= false)
    local show_vol  = (prefs.chart_show_vol ~= false)

    local sess_start = quote.sess_start
    local sess_end   = quote.sess_end
    local gmt_off    = quote.gmt_offset or 28800
    local use_ts     = full_day and sess_start and sess_end and (sess_end > sess_start) and (series[1].ts ~= nil)
    local sess_span  = use_ts and (sess_end - sess_start) or 1

    local hi_v, lo_v = series[1].close, series[1].close
    local hi_idx, lo_idx = 1, 1
    local max_vol = 0
    for i, pt in ipairs(series) do
        if pt.close > hi_v then hi_v = pt.close; hi_idx = i end
        if pt.close < lo_v then lo_v = pt.close; lo_idx = i end
        if (pt.vol or 0) > max_vol then max_vol = pt.vol end
    end

    local min_v, max_v
    if sym_y then
        local dev = math.max(math.abs(hi_v - prev_close), math.abs(lo_v - prev_close))
        local min_dev = math.max(0.05, math.abs(prev_close) * 0.002)
        if dev < min_dev then dev = min_dev end
        local pad_dev = dev * (show_hl and 1.15 or 1.08)
        min_v = prev_close - pad_dev
        max_v = prev_close + pad_dev
    else
        min_v = math.min(prev_close, lo_v)
        max_v = math.max(prev_close, hi_v)
        local sp = max_v - min_v
        if sp < 0.0001 then sp = math.max(1, math.abs(prev_close) * 0.01) end
        min_v = min_v - sp * (show_hl and 0.12 or 0.10)
        max_v = max_v + sp * (show_hl and 0.16 or 0.10)
    end

    local axis_face = getFace(compact and 11 or 13)
    local hl_face   = getFace(compact and 11 or 14)
    local c_down_tx = gray8(0x55)

    -- 預先建立左側價位刻度 TextWidget（5 檔對稱或 3 檔）
    local y_levels = {}
    local left_w = Screen:scaleBySize(compact and 4 or 6)
    if show_y then
        local raw_vals = sym_y
            and { max_v, (max_v + prev_close) * 0.5, prev_close, (prev_close + min_v) * 0.5, min_v }
            or  { max_v, (max_v + min_v) * 0.5, min_v }
        local max_tw = 0
        for idx, val in ipairs(raw_vals) do
            local is_dn = sym_y and (idx > 3)
            local tw = TextWidget:new{
                text = fmtChartPrice(val, prev_close, compact),
                face = axis_face,
                bold = not is_dn,
                fgcolor = is_dn and c_down_tx or Blitbuffer.COLOR_BLACK,
            }
            local sz = tw:getSize()
            if sz.w > max_tw then max_tw = sz.w end
            y_levels[#y_levels + 1] = { val = val, tw = tw, w = sz.w, h = sz.h }
        end
        left_w = max_tw + Screen:scaleBySize(6)
    end

    local vol_max_tw, vol_mid_tw = nil, nil
    if show_vol and show_y and max_vol > 0 then
        vol_max_tw = TextWidget:new{ text = fmtChartVol(max_vol), face = axis_face, bold = false, fgcolor = c_down_tx }
        vol_mid_tw = TextWidget:new{ text = fmtChartVol(max_vol * 0.5), face = axis_face, bold = false, fgcolor = c_down_tx }
        local vmw = math.max(vol_max_tw:getSize().w, vol_mid_tw:getSize().w)
        if vmw + Screen:scaleBySize(6) > left_w then
            left_w = vmw + Screen:scaleBySize(6)
        end
    end

    -- 預先建立整點時間刻度（含垂直格線位置，即使關閉底部文字格線仍準確）
    local x_ticks = {}
    local bottom_h = Screen:scaleBySize(compact and 4 or 6)
    if show_x or show_grid then
        local max_xh = 0
        if use_ts then
            local start_loc = sess_start + gmt_off
            local end_loc   = sess_end + gmt_off
            local h_loc = math.floor(start_loc / 3600) * 3600
            if h_loc < start_loc then h_loc = h_loc + 3600 end
            while h_loc <= end_loc do
                local frac = (h_loc - start_loc) / sess_span
                local tk = { frac = frac }
                if show_x then
                    local hr = math.floor((h_loc % 86400) / 3600)
                    local tw = TextWidget:new{ text = string.format("%02d", hr), face = axis_face, bold = true, fgcolor = Blitbuffer.COLOR_BLACK }
                    local sz = tw:getSize()
                    if sz.h > max_xh then max_xh = sz.h end
                    tk.tw, tk.w, tk.h = tw, sz.w, sz.h
                end
                x_ticks[#x_ticks + 1] = tk
                h_loc = h_loc + 3600
            end
        elseif show_x then
            local idxs = { 1, math.max(1, math.floor(#series / 2)), #series }
            local seen_f = -1
            for _, ii in ipairs(idxs) do
                local pt = series[ii]
                local frac = (#series > 1) and ((ii - 1) / (#series - 1)) or 0
                if pt and pt.ts and math.abs(frac - seen_f) > 0.15 then
                    seen_f = frac
                    local tw = TextWidget:new{ text = os.date("!%H:%M", pt.ts + gmt_off), face = axis_face, bold = true, fgcolor = Blitbuffer.COLOR_BLACK }
                    local sz = tw:getSize()
                    if sz.h > max_xh then max_xh = sz.h end
                    x_ticks[#x_ticks + 1] = { frac = frac, tw = tw, w = sz.w, h = sz.h }
                end
            end
        end
        if show_x and max_xh > 0 then bottom_h = max_xh + Screen:scaleBySize(4) end
    end

    local hi_tw, lo_tw = nil, nil
    if show_hl and #series >= 1 then
        hi_tw = TextWidget:new{ text = fmtChartPrice(hi_v, prev_close, compact), face = hl_face, bold = true, fgcolor = Blitbuffer.COLOR_BLACK }
        if (hi_v - lo_v) > 0.0001 then
            lo_tw = TextWidget:new{ text = fmtChartPrice(lo_v, prev_close, compact), face = hl_face, bold = true, fgcolor = Blitbuffer.COLOR_BLACK }
        end
    end

    local st = {
        series = series, prev_close = prev_close, min_v = min_v, max_v = max_v,
        span = math.max(0.0001, max_v - min_v), compact = compact,
        use_ts = use_ts, sess_start = sess_start, sess_span = sess_span,
        sym_y = sym_y, show_y = show_y, show_x = show_x, show_grid = show_grid,
        show_hl = show_hl, hl_mode = prefs.chart_hl_mode or "smart", show_vol = show_vol,
        left_w = left_w, bottom_h = bottom_h, max_vol = max_vol,
        hi_v = hi_v, lo_v = lo_v, hi_idx = hi_idx, lo_idx = lo_idx,
        y_levels = y_levels, x_ticks = x_ticks,
        vol_max_tw = vol_max_tw, vol_mid_tw = vol_mid_tw, hi_tw = hi_tw, lo_tw = lo_tw,
        c_grid = gray8(0xCC), c_frame = gray8(0x99), c_vol = gray8(0x55),
    }

    local ChartWidget = Widget:extend{ width = chart_w, height = chart_h, st = st }
    function ChartWidget:getSize()
        return Geom:new{ w = self.width, h = self.height }
    end
    function ChartWidget:paintTo(bb, x, y)
        local s = self.st
        local pad_top   = Screen:scaleBySize(s.compact and 4 or 6)
        local pad_right = Screen:scaleBySize(s.compact and 4 or 6)
        local ox = x + s.left_w
        local w  = math.max(20, self.width - s.left_w - pad_right)
        local total_h = math.max(30, self.height - pad_top - s.bottom_h)

        local price_oy = y + pad_top
        local price_h, vol_oy, vol_h = total_h, nil, 0
        if s.show_vol then
            local vol_gap = Screen:scaleBySize(s.compact and 4 or 6)
            vol_h = math.max(Screen:scaleBySize(s.compact and 18 or 28), math.floor(total_h * (s.compact and 0.22 or 0.25)))
            price_h = math.max(24, total_h - vol_h - vol_gap)
            vol_oy = price_oy + price_h + vol_gap
        end
        local price_max_y = price_oy + price_h
        local inv_span = price_h / s.span

        local function valToY(val)
            local py = math.floor(price_max_y - (val - s.min_v) * inv_span)
            if py < price_oy then return price_oy end
            if py > price_max_y then return price_max_y end
            return py
        end

        local series_tbl = s.series
        local n = #series_tbl
        local function idxToX(i)
            if s.use_ts then
                local frac = (series_tbl[i].ts - s.sess_start) / s.sess_span
                if frac < 0 then frac = 0 elseif frac > 1 then frac = 1 end
                return math.floor(ox + frac * w)
            end
            return (n >= 2) and math.floor(ox + ((i - 1) / (n - 1)) * w) or ox
        end

        local prev_y = valToY(s.prev_close)

        -- 1. 軸線外框
        bb:paintRect(ox, price_oy, 1, price_h, s.c_frame)
        bb:paintRect(ox, price_max_y, w, 1, s.c_frame)
        if s.show_vol and vol_oy then
            bb:paintRect(ox, vol_oy, 1, vol_h, s.c_frame)
            bb:paintRect(ox, vol_oy, w, 1, s.c_frame)
            bb:paintRect(ox, vol_oy + vol_h, w, 1, s.c_frame)
        end

        -- 2. 淡灰背景格線
        if s.show_grid then
            local g_step = Screen:scaleBySize(5)
            local h_vals = s.sym_y
                and { s.max_v, (s.max_v + s.prev_close) * 0.5, (s.prev_close + s.min_v) * 0.5, s.min_v }
                or  { s.max_v, (s.max_v + s.min_v) * 0.5, s.min_v }
            for _, hv in ipairs(h_vals) do
                local gy = valToY(hv)
                local gx = ox + 2
                while gx < ox + w do
                    bb:paintRect(gx, gy, 1, 1, s.c_grid)
                    gx = gx + g_step
                end
            end
            for _, tk in ipairs(s.x_ticks) do
                local gx = math.floor(ox + tk.frac * w)
                if gx > ox + 2 and gx < ox + w - 2 then
                    local gy = price_oy + 2
                    while gy < price_max_y do
                        bb:paintRect(gx, gy, 1, 1, s.c_grid)
                        gy = gy + g_step
                    end
                    if s.show_vol and vol_oy then
                        local vy = vol_oy + 2
                        while vy < vol_oy + vol_h do
                            bb:paintRect(gx, vy, 1, 1, s.c_grid)
                            vy = vy + g_step
                        end
                    end
                end
            end
        end

        -- 3. 漲跌區填色（僅填已交易時段）
        if n >= 2 then
            for i = 1, n - 1 do
                local x1, y1 = idxToX(i), valToY(series_tbl[i].close)
                local x2, y2 = idxToX(i + 1), valToY(series_tbl[i + 1].close)
                if x2 < x1 then x1, x2 = x2, x1; y1, y2 = y2, y1 end
                local dx_seg = math.max(1, x2 - x1)
                for px = x1, x2 do
                    local t = (x2 == x1) and 0 or ((px - x1) / dx_seg)
                    local py = math.floor(y1 + (y2 - y1) * t)
                    if py < price_oy then py = price_oy elseif py > price_max_y then py = price_max_y end
                    if py < prev_y then
                        bb:paintRect(px, py, 1, prev_y - py, COLOR_FILL_UP)
                    elseif py > prev_y and ((px - ox) % 5) < 2 then
                        bb:paintRect(px, prev_y + 1, 1, py - prev_y, COLOR_FILL_DN)
                    end
                end
            end
        end

        -- 4. 昨收平盤基準虛線
        local dash = Screen:scaleBySize(s.compact and 5 or 7)
        local gap  = Screen:scaleBySize(4)
        local line_h = Screen:scaleBySize(1)
        if line_h < 2 then line_h = 2 end
        local dx = ox
        while dx < ox + w do
            bb:paintRect(dx, prev_y, math.min(dash, ox + w - dx), line_h, COLOR_BASELINE)
            dx = dx + dash + gap
        end

        -- 5. 走勢折線與最新點
        local thick = Screen:scaleBySize(s.compact and 2 or 3)
        if thick < 2 then thick = 2 end
        if n >= 2 then
            local last_x, last_y = ox, prev_y
            for i = 1, n - 1 do
                local x1, y1 = idxToX(i), valToY(series_tbl[i].close)
                local x2, y2 = idxToX(i + 1), valToY(series_tbl[i + 1].close)
                local steps = math.max(math.abs(x2 - x1), math.abs(y2 - y1), 1)
                for k = 0, steps do
                    local r = k / steps
                    bb:paintRect(math.floor(x1 + (x2 - x1) * r) - 1, math.floor(y1 + (y2 - y1) * r) - 1, thick, thick, Blitbuffer.COLOR_BLACK)
                end
                last_x, last_y = x2, y2
            end
            local dot = Screen:scaleBySize(s.compact and 5 or 6)
            local half = math.floor(dot / 2)
            bb:paintRect(last_x - half, last_y - half, dot, dot, Blitbuffer.COLOR_BLACK)
        elseif n == 1 then
            local x1, y1 = idxToX(1), valToY(series_tbl[1].close)
            local dot = Screen:scaleBySize(s.compact and 5 or 6)
            bb:paintRect(x1 - math.floor(dot / 2), y1 - math.floor(dot / 2), dot, dot, Blitbuffer.COLOR_BLACK)
        end

        -- 6. 底部成交量柱狀圖
        if s.show_vol and vol_oy and s.max_vol > 0 then
            local bw = math.max(1, math.min(3, math.floor(w / 220)))
            local bar_col = (bw == 1) and Blitbuffer.COLOR_BLACK or s.c_vol
            local v_bottom = vol_oy + vol_h
            for i = 1, n do
                local vol = series_tbl[i].vol or 0
                if vol > 0 then
                    local bx = idxToX(i)
                    local bh = math.max(1, math.floor((vol / s.max_vol) * (vol_h - 2)))
                    bb:paintRect(bx, v_bottom - bh, bw, bh, bar_col)
                end
            end
        end

        -- 7. 左側價位與量能刻度文字
        if s.show_y then
            local rx = ox - Screen:scaleBySize(4)
            for _, lv in ipairs(s.y_levels) do
                local ly = valToY(lv.val) - math.floor(lv.h / 2)
                if ly < price_oy then ly = price_oy end
                if ly + lv.h > price_max_y then ly = price_max_y - lv.h end
                lv.tw:paintTo(bb, math.max(x, rx - lv.w), ly)
            end
            if s.vol_max_tw and vol_oy then
                local vsz = s.vol_max_tw:getSize()
                s.vol_max_tw:paintTo(bb, math.max(x, rx - vsz.w), vol_oy + 1)
                if s.vol_mid_tw and vol_h >= vsz.h * 2 + 4 then
                    local msz = s.vol_mid_tw:getSize()
                    s.vol_mid_tw:paintTo(bb, math.max(x, rx - msz.w), vol_oy + math.floor(vol_h * 0.5) - math.floor(msz.h / 2))
                end
            end
        end

        -- 8. 底部整點時間刻度
        if s.show_x and #s.x_ticks > 0 then
            local ty = (s.show_vol and vol_oy) and (vol_oy + vol_h + Screen:scaleBySize(2)) or (price_max_y + Screen:scaleBySize(2))
            for _, tk in ipairs(s.x_ticks) do
                if tk.tw then
                    local tx = math.floor(ox + tk.frac * w - tk.w / 2)
                    if tx < ox then tx = ox end
                    if tx + tk.w > ox + w then tx = ox + w - tk.w end
                    tk.tw:paintTo(bb, tx, ty)
                end
            end
        end

        -- 9. 圖上最高/最低價智慧避讓標註（優先避開走勢線與其他標註，不壓線圖）
        if s.show_hl and s.hi_tw then
            local gap_px = Screen:scaleBySize(3)
            local function rectsOverlap(ax, ay, aw, ah, bx, by, bw, bh)
                return (ax < bx + bw) and (ax + aw > bx) and (ay < by + bh) and (ay + ah > by)
            end
            local function lineHitsBox(rx, ry, rw, rh)
                if n < 2 then return false end
                for i = 1, n - 1 do
                    local lx1, ly1 = idxToX(i), valToY(series_tbl[i].close)
                    local lx2, ly2 = idxToX(i + 1), valToY(series_tbl[i + 1].close)
                    local min_lx = math.min(lx1, lx2) - 1
                    local max_lx = math.max(lx1, lx2) + 1
                    if max_lx >= rx and min_lx <= rx + rw then
                        local steps = math.max(1, math.abs(lx2 - lx1))
                        for k = 0, steps do
                            local r = k / steps
                            local sx = lx1 + (lx2 - lx1) * r
                            local sy = ly1 + (ly2 - ly1) * r
                            if sx >= rx and sx <= rx + rw and sy >= ry and sy <= ry + rh then
                                return true
                            end
                        end
                    end
                end
                return false
            end
            local function placeLabel(anchor_x, anchor_y, tw_obj, prefer_above, avoid_rect)
                local sz = tw_obj:getSize()
                local bw, bh = sz.w + 4, sz.h + 2
                local cands = {}
                local cx_center = math.max(ox + 2, math.min(ox + w - bw - 2, anchor_x - math.floor(bw / 2)))
                local cx_right  = math.min(ox + w - bw - 2, anchor_x + gap_px + 2)
                local cx_left   = math.max(ox + 2, anchor_x - bw - gap_px - 2)
                local y_above   = anchor_y - bh - gap_px
                local y_below   = anchor_y + gap_px

                if prefer_above then
                    cands[#cands + 1] = { cx_center, y_above }
                    cands[#cands + 1] = { cx_right,  y_above }
                    cands[#cands + 1] = { cx_left,   y_above }
                    cands[#cands + 1] = { cx_right,  math.max(price_oy + 1, anchor_y - math.floor(bh / 2)) }
                    cands[#cands + 1] = { cx_left,   math.max(price_oy + 1, anchor_y - math.floor(bh / 2)) }
                    cands[#cands + 1] = { cx_center, y_below }
                else
                    cands[#cands + 1] = { cx_center, y_below }
                    cands[#cands + 1] = { cx_right,  y_below }
                    cands[#cands + 1] = { cx_left,   y_below }
                    cands[#cands + 1] = { cx_right,  math.min(price_max_y - bh - 1, anchor_y - math.floor(bh / 2)) }
                    cands[#cands + 1] = { cx_left,   math.min(price_max_y - bh - 1, anchor_y - math.floor(bh / 2)) }
                    cands[#cands + 1] = { cx_center, y_above }
                end

                local best_rect, best_score = nil, 1e9
                for _, cand in ipairs(cands) do
                    local rx = math.max(ox + 2, math.min(ox + w - bw - 2, cand[1]))
                    local ry = math.max(price_oy + 1, math.min(price_max_y - bh - 1, cand[2]))
                    local score = 0
                    if lineHitsBox(rx, ry, bw, bh) then score = score + 100 end
                    if avoid_rect and rectsOverlap(rx - 2, ry - 2, bw + 4, bh + 4, avoid_rect.x, avoid_rect.y, avoid_rect.w, avoid_rect.h) then
                        score = score + 200
                    end
                    score = score + math.abs((rx + bw * 0.5) - anchor_x) * 0.15 + math.abs((ry + bh * 0.5) - anchor_y) * 0.2
                    if score < best_score then
                        best_score = score
                        best_rect = { x = rx, y = ry, w = bw, h = bh }
                    end
                    if score < 5 then break end
                end
                if best_rect then
                    bb:paintRect(best_rect.x - 2, best_rect.y - 1, best_rect.w + 4, best_rect.h + 2, Blitbuffer.COLOR_WHITE)
                    tw_obj:paintTo(bb, best_rect.x + 2, best_rect.y + 1)
                end
                return best_rect
            end

            local pref_hi = (s.hl_mode ~= "bottom")
            local pref_lo = (s.hl_mode == "bottom")
            local hi_rect = placeLabel(idxToX(s.hi_idx), valToY(s.hi_v), s.hi_tw, pref_hi, nil)
            if s.lo_tw then
                placeLabel(idxToX(s.lo_idx), valToY(s.lo_v), s.lo_tw, pref_lo, hi_rect)
            end
        end
    end
    return ChartWidget:new{}
end
function App:buildStockCard(prefs, item, quote, card_w, card_h, compact)
    local pad = Screen:scaleBySize(compact and 8 or 12)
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
        align = "bottom",
        name_w,
        HorizontalSpan:new{ width = math.max(6, inner_w - name_w:getSize().w - meta_w:getSize().w) },
        meta_w,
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
        align = "center",
        price_w,
        HorizontalSpan:new{ width = math.max(6, inner_w - price_w:getSize().w - change_badge:getSize().w) },
        change_badge,
    }

    local used_h = header_row:getSize().h + top_row:getSize().h + Screen:scaleBySize(compact and 10 or 16)
    local chart_h = math.max(Screen:scaleBySize(compact and 75 or 120), card_h - pad * 2 - used_h)
    local content = VerticalGroup:new{ align = "left" }
    table.insert(content, header_row)
    table.insert(content, VerticalSpan:new{ width = Screen:scaleBySize(compact and 2 or 3) })
    table.insert(content, top_row)
    table.insert(content, VerticalSpan:new{ width = Screen:scaleBySize(compact and 3 or 5) })
    table.insert(content, self:buildChartWidget(prefs, quote, inner_w, chart_h, compact))

    return FrameContainer:new{
        width = card_w, height = card_h, padding = pad,
        bordersize = Screen:scaleBySize(compact and 2 or 3), radius = Screen:scaleBySize(compact and 8 or 10),
        color = Blitbuffer.COLOR_BLACK, background = Blitbuffer.COLOR_WHITE,
        content,
    }
end

-- 三大主畫面與生命週期
function App:closeView(ctx, is_manual, keep_timers)
    self:closeSettingsDialog(ctx)
    if not keep_timers then
        self:unscheduleKey(ctx, "idle_task")
        self:unscheduleKey(ctx, "nav_reset_task")
        self:unscheduleKey(ctx, "refresh_task")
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
        ctx.net_failed = true
        ctx.net_retry_after = os.time() + 180
        if ctx.current_mode ~= "year_cal" and ctx.current_mode ~= "month_cal" then
            app:showYearCalendar(ctx, "full", false)
        end
        if is_manual then
            UIManager:show(InfoMessage:new{ text = "目前無網路，維持日曆顯示。", timeout = 2 })
        end
        return false
    end

    local active_stocks = app:getActiveStocks(ctx)
    local quotes, any_ok = {}, false
    for i, item in ipairs(active_stocks) do
        local q, ok = app:fetchQuoteWithChart(ctx, item, do_fetch)
        if not q and ctx.quote_cache and ctx.quote_cache[item.code] and not do_fetch then
            q, ok = ctx.quote_cache[item.code], true
        end
        if ok and q then
            any_ok = true
            quotes[i] = q
        end
    end

    if not any_ok then
        ctx.net_failed = true
        ctx.net_retry_after = os.time() + 180
        if ctx.current_mode ~= "year_cal" and ctx.current_mode ~= "month_cal" then
            app:showYearCalendar(ctx, "full", false)
        end
        if is_manual then
            UIManager:show(InfoMessage:new{ text = "無法連線報價伺服器，維持日曆顯示。", timeout = 2 })
        end
        return false
    end
    ctx.net_failed = false

    app:closeView(ctx, false, is_clock_tick)
    app:setKeepAwake(ctx, true)
    ctx.current_mode = "stock"
    ctx.rendered_min_key = os.date("%Y-%m-%d %H:%M")
    if is_manual ~= nil then ctx.manual_override = is_manual and true or false end

    local sw, sh = Screen:getWidth(), Screen:getHeight()
    local pad_x, pad_y = Screen:scaleBySize(10), Screen:scaleBySize(8)
    local header_h, btn_w = app:getHeaderHeight(ctx), Screen:scaleBySize(86)
    local grid_w = sw - pad_x * 2
    local gap_top = Screen:scaleBySize(6)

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
        footer_parts[#footer_parts + 1] = "虛線=昨收平盤 | 點畫面切年曆"
    end
    local footer_w, footer_h = nil, 0
    if #footer_parts > 0 then
        footer_w = TextWidget:new{
            text = table.concat(footer_parts, " | "),
            face = getFace(15), bold = true, max_width = grid_w - Screen:scaleBySize(8),
        }
        footer_h = footer_w:getSize().h + Screen:scaleBySize(10)
    end

    local left_lbl  = (prefs.top_show_left ~= false) and "年曆" or nil
    local right_lbl = prefs.top_show_exit and "退出" or nil
    local top_bar, has_left, has_right = app:buildTopBar(ctx, grid_w, header_h, btn_w, left_lbl, right_lbl)

    local main_group = VerticalGroup:new{ align = "center" }
    table.insert(main_group, top_bar)
    table.insert(main_group, VerticalSpan:new{ width = gap_top })

    local avail_h = sh - pad_y * 2 - header_h - gap_top - footer_h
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
                table.insert(row_grp, app:buildStockCard(prefs, active_stocks[idx], quotes[idx] or fallback_q, card_w, card_h, true))
                if c == 0 then table.insert(row_grp, HorizontalSpan:new{ width = col_gap }) end
            end
            table.insert(main_group, row_grp)
            table.insert(main_group, VerticalSpan:new{ width = row_gap })
        end
    else
        local count = math.max(1, #active_stocks)
        local card_h = math.floor((avail_h - row_gap * count) / count)
        for i, item in ipairs(active_stocks) do
            table.insert(main_group, app:buildStockCard(prefs, item, quotes[i] or fallback_q, grid_w, card_h, false))
            table.insert(main_group, VerticalSpan:new{ width = row_gap })
        end
    end
    if footer_w then table.insert(main_group, footer_w) end

    app:mountView(ctx, {
        tag = "BodyStock", content = main_group, pad_x = pad_x, pad_y = pad_y,
        header_h = header_h, btn_w = btn_w, has_left = has_left, has_right = has_right,
        refresh_type = app:pickRefreshType(ctx, refresh_type or "full"),
        is_clock_tick = is_clock_tick,
        arm_idle = true,
        on_left = function()
            ctx.manual_override = true
            app:showYearCalendar(ctx, "full", false)
        end,
        on_right = function() app:closeView(ctx, true, false) end,
        on_body = function()
            ctx.manual_override = true
            app:showYearCalendar(ctx, "full", false)
        end,
    })

    app:unscheduleKey(ctx, "refresh_task")
    local _, cur_in_sched = app:getScheduledTargetMode(ctx)
    local interval_sec = app:getStockRefreshInterval(ctx, cur_in_sched)
    ctx.refresh_task = function()
        ctx.refresh_task = nil
        if ctx.current_mode == "stock" and ctx.screen_widget and not ctx.settings_dialog and not ctx.settings_editing then
            if app:hasWifi() then
                app:showDashboard(ctx, ctx.manual_override, "ui", true, false)
            end
        end
    end
    UIManager:scheduleIn(interval_sec, ctx.refresh_task)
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
    local header_h, btn_w, gap_top = app:getHeaderHeight(ctx), Screen:scaleBySize(86), Screen:scaleBySize(6)
    local grid_w = sw - pad_x * 2
    local grid_h = sh - pad_y * 2 - header_h - gap_top
    local col_gap, row_gap = Screen:scaleBySize(12), Screen:scaleBySize(8)
    local block_w = math.floor((grid_w - col_gap * 2) / 3)
    local block_h = math.floor((grid_h - row_gap * 3) / 4)
    local title_h = Screen:scaleBySize(28)
    local day_w = math.floor(block_w / 7)
    local yr_wk_h = prefs.year_wd_header and Screen:scaleBySize(16) or 0
    local day_h = math.floor((block_h - title_h - yr_wk_h) / 6)

    local left_lbl  = (prefs.top_show_left ~= false) and "看盤" or nil
    local right_lbl = prefs.top_show_exit and "退出" or nil
    local top_bar, has_left, has_right = app:buildTopBar(ctx, grid_w, header_h, btn_w, left_lbl, right_lbl)
    local main_group = VerticalGroup:new{ align = "left" }
    table.insert(main_group, top_bar)
    table.insert(main_group, VerticalSpan:new{ width = gap_top })

    local month_rects = {}
    local c_fg = gray8(prefs.wknd_fg_hex or DEFAULT_PREFS.wknd_fg_hex)
    local c_bg = gray8(prefs.wknd_bg_hex or DEFAULT_PREFS.wknd_bg_hex)

    for r = 0, 3 do
        local m_row = HorizontalGroup:new{ align = "top" }
        for c = 0, 2 do
            local m = r * 3 + c + 1
            local is_cur_m = (year == now.year and m == now.month)
            local first_wday = os.date("*t", os.time{ year = year, month = m, day = 1 }).wday
            local ny = (m == 12) and (year + 1) or year
            local nm = (m == 12) and 1 or (m + 1)
            local dim = os.date("*t", os.time{ year = ny, month = nm, day = 0 }).day

            local m_box = VerticalGroup:new{ align = "left" }
            table.insert(m_box, FrameContainer:new{
                width = day_w * 7, height = title_h, padding = 0, bordersize = 0,
                background = is_cur_m and Blitbuffer.COLOR_BLACK or Blitbuffer.COLOR_WHITE,
                TextWidget:new{
                    text = string.format(" %d月", m),
                    face = getFace(22), bold = true,
                    fgcolor = is_cur_m and Blitbuffer.COLOR_WHITE or Blitbuffer.COLOR_BLACK,
                },
            })
            if prefs.year_wd_header then
                table.insert(m_box, app:buildWeekdayRow(prefs, day_w, yr_wk_h, 13, c_fg, c_bg))
            end
            app:appendMonthDays(ctx, m_box, prefs, year, m, dim, first_wday, is_cur_m, now.day, day_w, day_h, prefs.cal_font_size or 19)

            table.insert(m_row, m_box)
            if c < 2 then table.insert(m_row, HorizontalSpan:new{ width = col_gap }) end
            month_rects[#month_rects + 1] = {
                month = m,
                x = pad_x + c * (block_w + col_gap),
                y = pad_y + header_h + gap_top + r * (block_h + row_gap),
                w = block_w,
                h = block_h,
            }
        end
        table.insert(main_group, m_row)
        if r < 3 then table.insert(main_group, VerticalSpan:new{ width = row_gap }) end
    end

    app:mountView(ctx, {
        tag = "BodyYear", content = main_group, pad_x = pad_x, pad_y = pad_y,
        header_h = header_h, btn_w = btn_w, has_left = has_left, has_right = has_right,
        refresh_type = app:pickRefreshType(ctx, refresh_type or "full"),
        is_clock_tick = is_clock_tick,
        with_page_keys = true, arm_idle = true, arm_nav = true,
        on_left = function() app:showDashboard(ctx, true, "full", true, false) end,
        on_right = function() app:closeView(ctx, true, false) end,
        on_body = function(px, py)
            if px and py then
                for _, mr in ipairs(month_rects) do
                    if px >= mr.x and px <= (mr.x + mr.w) and py >= mr.y and py <= (mr.y + mr.h) then
                        ctx.manual_override = true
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
    ctx.focus_year = focus_year
    ctx.focus_month = focus_month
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
    local right_lbl = (prefs.top_show_left ~= false) and "年曆" or nil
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
        local ny = (m == 12) and (y + 1) or y
        local nm = (m == 12) and 1 or (m + 1)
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
                dimen = { w = cell_w * 7, h = m_title_h },
                TextWidget:new{
                    text = string.format("%d 年 %02d 月%s", y, m, app:buildMonthHolidaySummary(ctx, y, m, dim)),
                    face = getFace(19), bold = true, max_width = cell_w * 7 - Screen:scaleBySize(10),
                    fgcolor = is_focus and Blitbuffer.COLOR_WHITE or Blitbuffer.COLOR_BLACK,
                },
            },
        })
        if prefs.show_wd_header ~= false then
            table.insert(m_box, app:buildWeekdayRow(prefs, cell_w, wk_h, 16, c_fg, c_bg))
        end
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
        refresh_type = app:pickRefreshType(ctx, refresh_type or "full"),
        is_clock_tick = is_clock_tick,
        with_page_keys = true, arm_idle = true, arm_nav = true,
        on_left = function() app:showDashboard(ctx, true, "full", true, false) end,
        on_right = function()
            ctx.manual_override = true
            app:showYearCalendar(ctx, "full", false)
        end,
        on_body = function()
            ctx.manual_override = true
            app:showYearCalendar(ctx, "full", false)
        end,
    })
end

function App:onTick(ctx)
    if ctx.settings_dialog or ctx.settings_editing then return end
    if ctx.settings_opening_at and (nowTs() - ctx.settings_opening_at) < 2 then return end

    local prefs = self:loadPrefs(ctx)
    local target_cfg, in_sched = self:getScheduledTargetMode(ctx)
    local online = self:hasWifi()
    local now_ts = os.time()
    local today_str = os.date("%Y-%m-%d")
    local cur_min = os.date("%Y-%m-%d %H:%M")

    -- 跨越主時段邊界時自動解除手動鎖定並重啟排程
    if ctx.last_in_sched ~= nil and ctx.last_in_sched ~= in_sched then
        ctx.manual_override = false
        ctx.rotate_idx = 0
        ctx.last_rotate_ts = 0
    end
    ctx.last_in_sched = in_sched

    if not online then
        ctx.net_failed = true
        if ctx.current_mode == "stock" then
            local fb = (target_cfg == "month_cal") and "month_cal" or "year_cal"
            self:switchToMode(ctx, fb, false, "full", false)
            return
        end
    end

    local stock_ready = online and (not ctx.net_failed or now_ts >= (ctx.net_retry_after or 0))

    if not ctx.manual_override then
        if target_cfg == "rotate" then
            local list = self:getRotateList(prefs, stock_ready)
            local rot_sec = math.max(60, (prefs.rotate_min or 5) * 60)
            local in_list = false
            for _, m in ipairs(list) do
                if m == ctx.current_mode then
                    in_list = true
                    break
                end
            end
            if (not in_list) or ((now_ts - (ctx.last_rotate_ts or 0)) >= rot_sec) then
                local next_idx = ((ctx.rotate_idx or 0) % #list) + 1
                if list[next_idx] == ctx.current_mode and #list > 1 then
                    next_idx = (next_idx % #list) + 1
                end
                ctx.rotate_idx = next_idx
                ctx.last_rotate_ts = now_ts
                local next_mode = list[next_idx]
                local ok = self:switchToMode(ctx, next_mode, false, "full", next_mode == "stock")
                if not ok and next_mode == "stock" then
                    local fb_list = self:getRotateList(prefs, false)
                    self:switchToMode(ctx, fb_list[1] or "year_cal", false, "full", false)
                end
                return
            end
        else
            local desired = target_cfg
            if desired == "stock" and not stock_ready then
                desired = "year_cal"
            end
            if ctx.current_mode ~= desired then
                local ok = self:switchToMode(ctx, desired, false, "full", desired == "stock")
                if ok then return end
            end
        end
    end

    if ctx.current_mode == "year_cal" then
        if ctx.cal_rendered_date ~= today_str then
            self:showYearCalendar(ctx, "full", false)
        elseif ctx.rendered_min_key ~= cur_min then
            self:showYearCalendar(ctx, "ui", true)
        end
    elseif ctx.current_mode == "month_cal" and ctx.focus_year and ctx.focus_month then
        if ctx.cal_rendered_date ~= today_str then
            local n = os.date("*t")
            self:showThreeMonthCalendar(ctx, n.year, n.month, "full", false)
        elseif ctx.rendered_min_key ~= cur_min then
            self:showThreeMonthCalendar(ctx, ctx.focus_year, ctx.focus_month, "ui", true)
        end
    elseif ctx.current_mode == "stock" then
        local refresh_sec = self:getStockRefreshInterval(ctx, in_sched)
        local age = now_ts - (ctx.quote_fetched_at or 0)
        local stale_today = in_sched and (ctx.quote_market_date ~= today_str)
        local min_gap = stale_today and 8 or math.max(5, refresh_sec - 1)
        if online and age >= min_gap then
            self:showDashboard(ctx, nil, "ui", true, true)
        elseif ctx.rendered_min_key ~= cur_min then
            self:showDashboard(ctx, nil, "ui", false, true)
        end
    end
end

return App
