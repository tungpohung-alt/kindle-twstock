local WidgetContainer = require("ui/widget/container/widgetcontainer")
local InfoMessage = require("ui/widget/infomessage")
local UIManager = require("ui/uimanager")
local https = require("ssl.https")
local ltn12 = require("ltn12")

local PLUGIN_DIR      = "/mnt/us/koreader/plugins/twstock.koplugin/"
local LOCAL_MAIN_PATH = PLUGIN_DIR .. "main.lua"
local LOCAL_APP_PATH  = PLUGIN_DIR .. "app.lua"
local RAW_MAIN_URL    = "https://raw.githubusercontent.com/tungpohung-alt/kindle-twstock/main/main.lua"
local RAW_APP_URL     = "https://raw.githubusercontent.com/tungpohung-alt/kindle-twstock/main/app.lua"

local TwStock = WidgetContainer:extend{
    name = "twstock",
    is_doc_only = false,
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

function TwStock:readLocalFile(path)
    local f = io.open(path, "r")
    if not f then return nil end
    local content = f:read("*a")
    f:close()
    return content
end

function TwStock:syncAndHotReload(force_redraw)
    local remote_code = self:httpGet(RAW_APP_URL)
    local local_code = self:readLocalFile(LOCAL_APP_PATH)
    local updated = false

    -- 只要 GitHub 程式碼有變動且語法正確，立刻寫入本機並熱重載
    if remote_code and remote_code ~= local_code and remote_code:find("App") then
        local chunk = loadstring(remote_code)
        if chunk then
            local ok, mod = pcall(chunk)
            if ok and type(mod) == "table" then
                local f = io.open(LOCAL_APP_PATH, "w")
                if f then
                    f:write(remote_code)
                    f:close()
                    self.app = mod
                    updated = true
                end
            end
        end
    end

    -- 若尚未載入 app，從本機檔案載入
    if not self.app then
        local ok, mod = pcall(dofile, LOCAL_APP_PATH)
        if ok and type(mod) == "table" then
            self.app = mod
        end
    end

    -- 熱重載成功或初次啟動時，自動關閉舊視窗並立即重繪最新畫面
    if self.app and (updated or force_redraw) then
        if self.app.closeView then
            self.app:closeView(self, false)
        end
        self.manual_override = false
        self.current_mode = nil
        self.app:onTick(self)
    end
    return updated
end

function TwStock:init()
    self.ui.menu:registerToMainMenu(self)
    if not _G._twstock_hot_started then
        _G._twstock_hot_started = true
        -- KOReader 開啟後 2 秒自動檢查更新並打開看板/年曆
        UIManager:scheduleIn(2, function()
            self:syncAndHotReload(true)
            self:startLoops()
        end)
    end
end

function TwStock:startLoops()
    -- 每 60 秒執行時段排程檢查
    local function scheduleTick()
        if self.app and self.app.onTick then
            self.app:onTick(self)
        end
        UIManager:scheduleIn(60, scheduleTick)
    end
    scheduleTick()

    -- 每 5 分鐘背景自動檢查 GitHub app.lua 是否有新版并熱重載
    local function updateTick()
        self:syncAndHotReload(false)
        UIManager:scheduleIn(300, updateTick)
    end
    UIManager:scheduleIn(300, updateTick)
end

function TwStock:addToMainMenu(menu_items)
    menu_items.twstock = {
        text = "台股即時看盤",
        sub_item_table = {
            {
                text = "啟動看盤",
                callback = function()
                    if self.app then
                        self.manual_override = true
                        self.app:showDashboard(self)
                    end
                end,
            },
            {
                text = "顯示極限滿版年曆",
                callback = function()
                    if self.app then
                        self.manual_override = true
                        self.app:showYearCalendar(self)
                    end
                end,
            },
            {
                text = "恢復自動排程",
                callback = function()
                    if self.app then
                        self.manual_override = false
                        self.current_mode = nil
                        self.app:onTick(self)
                    end
                end,
            },
            {
                text = "立即檢查 GitHub 熱更新",
                callback = function()
                    local ok = self:syncAndHotReload(true)
                    UIManager:show(InfoMessage:new{
                        text = ok and "已抓取最新版並自動重繪！" or "目前已是最新版（或無法連線）。",
                    })
                end,
            },
            {
                text = "更新啟動器 (main.lua)",
                callback = function()
                    local code = self:httpGet(RAW_MAIN_URL)
                    if code and code:find("TwStock") and loadstring(code) then
                        local f = io.open(LOCAL_MAIN_PATH, "w")
                        if f then
                            f:write(code)
                            f:close()
                            UIManager:show(InfoMessage:new{ text = "啟動器更新完成，請重啟 KOReader。" })
                        end
                    end
                end,
            },
        },
    }
end

return TwStock
