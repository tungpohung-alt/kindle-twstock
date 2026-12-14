local WidgetContainer = require("ui/widget/container/widgetcontainer")
local InfoMessage = require("ui/widget/infomessage")
local UIManager = require("ui/uimanager")
local https = require("ssl.https")
local ltn12 = require("ltn12")

pcall(function() https.TIMEOUT = 4 end)

local PLUGIN_DIR      = "/mnt/us/koreader/plugins/twstock.koplugin/"
local LOCAL_MAIN_PATH = PLUGIN_DIR .. "main.lua"
local LOCAL_APP_PATH  = PLUGIN_DIR .. "app.lua"
local GOOD_APP_PATH   = PLUGIN_DIR .. "app.lua.good"
local ERROR_LOG_PATH  = PLUGIN_DIR .. "last_error.txt"
local NO_AUTOSTART    = "/mnt/us/NO_AUTOSTART"
local RAW_MAIN_URL    = "https://raw.githubusercontent.com/tungpohung-alt/kindle-twstock/main/main.lua"
local RAW_APP_URL     = "https://raw.githubusercontent.com/tungpohung-alt/kindle-twstock/main/app.lua"

local TwStock = WidgetContainer:extend{
    name = "twstock",
    is_doc_only = false,
}

function TwStock:httpGet(url)
    local resp = {}
    local sep = url:find("?") and "&" or "?"
    local ok, _, code = pcall(https.request, {
        url = url .. sep .. "t=" .. os.time(),
        headers = { ["User-Agent"] = "Mozilla/5.0" },
        sink = ltn12.sink.table(resp),
    })
    if ok and code == 200 then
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

function TwStock:writeLocalFile(path, content)
    local f = io.open(path, "w")
    if not f then return false end
    f:write(content)
    f:close()
    return true
end

function TwStock:fileExists(path)
    local f = io.open(path, "r")
    if f then
        f:close()
        return true
    end
    return false
end

function TwStock:logError(tag, err)
    local msg = string.format("%s [%s]\n%s\n", os.date("%Y-%m-%d %H:%M:%S"), tostring(tag), tostring(err))
    self:writeLocalFile(ERROR_LOG_PATH, msg)
end

function TwStock:loadModuleFromCode(code, tag)
    if not code or not code:find("App") then
        return nil, "invalid app.lua content"
    end
    local chunk, lerr = loadstring(code)
    if not chunk then
        self:logError(tag .. ":syntax", lerr)
        return nil, lerr
    end
    local ok, mod = pcall(chunk)
    if not ok or type(mod) ~= "table" then
        self:logError(tag .. ":exec", mod)
        return nil, mod
    end
    return mod, nil
end

function TwStock:rollbackToGood(trigger_err)
    if self._rolling_back then return end
    self._rolling_back = true
    self.last_run_failed = true
    self.bad_code = self:readLocalFile(LOCAL_APP_PATH)

    local good_code = self:readLocalFile(GOOD_APP_PATH)
    if good_code and good_code ~= self.bad_code then
        local mod = self:loadModuleFromCode(good_code, "rollback")
        if mod then
            self:writeLocalFile(LOCAL_APP_PATH, good_code)
            self.app = mod
            self.manual_override = false
            self.current_mode = nil
            UIManager:show(InfoMessage:new{
                text = "新版 app.lua 發生錯誤，已自動回滾穩定版並寫入 last_error.txt：\n" .. tostring(trigger_err):sub(1, 220),
                timeout = 8,
            })
            UIManager:scheduleIn(1, function()
                self._rolling_back = false
                self:safeCall("onTick", self)
            end)
            return
        end
    end

    UIManager:show(InfoMessage:new{
        text = "twstock 錯誤（已寫入 last_error.txt）：\n" .. tostring(trigger_err):sub(1, 260),
        timeout = 10,
    })
    self._rolling_back = false
end

function TwStock:safeCall(fn_name, ...)
    if not self.app or type(self.app[fn_name]) ~= "function" then
        return false
    end
    local args = { ... }
    local ok, res = xpcall(function()
        return self.app[fn_name](self.app, unpack(args))
    end, debug.traceback)
    if not ok then
        self:logError("app:" .. fn_name, res)
        self:rollbackToGood(res)
        return false
    end
    return true, res
end

function TwStock:schedulePromoteGood(expected_code)
    if self._promote_task then
        UIManager:unschedule(self._promote_task)
        self._promote_task = nil
    end
    self._promote_task = function()
        self._promote_task = nil
        if not self.last_run_failed and expected_code and self:readLocalFile(LOCAL_APP_PATH) == expected_code then
            self:writeLocalFile(GOOD_APP_PATH, expected_code)
        end
    end
    UIManager:scheduleIn(30, self._promote_task)
end

function TwStock:syncAndHotReload(force_redraw)
    local remote_code = self:httpGet(RAW_APP_URL)
    local local_code = self:readLocalFile(LOCAL_APP_PATH)
    local updated = false

    if remote_code and remote_code ~= local_code and remote_code ~= self.bad_code and remote_code:find("App") then
        local mod = self:loadModuleFromCode(remote_code, "remote")
        if mod then
            if local_code and not self.last_run_failed and self.app then
                self:writeLocalFile(GOOD_APP_PATH, local_code)
            end
            if self:writeLocalFile(LOCAL_APP_PATH, remote_code) then
                self.app = mod
                self.last_run_failed = false
                local_code = remote_code
                updated = true
            end
        end
    end

    if not self.app then
        local mod, err = self:loadModuleFromCode(local_code, "local")
        if mod then
            self.app = mod
            self.last_run_failed = false
        else
            local good_code = self:readLocalFile(GOOD_APP_PATH)
            if good_code then
                local gmod = self:loadModuleFromCode(good_code, "good_fallback")
                if gmod then
                    self:writeLocalFile(LOCAL_APP_PATH, good_code)
                    self.app = gmod
                    local_code = good_code
                end
            end
            if not self.app then
                UIManager:show(InfoMessage:new{
                    text = "載入 app.lua 失敗（詳見 last_error.txt）：\n" .. tostring(err):sub(1, 220),
                    timeout = 8,
                })
                return false
            end
        end
    end

    if self.app and (updated or force_redraw) then
        self:safeCall("closeView", self, false)
        self.manual_override = false
        self.current_mode = nil
        if self:safeCall("onTick", self) then
            self:schedulePromoteGood(local_code)
        end
    end
    return updated
end

function TwStock:init()
    self.ui.menu:registerToMainMenu(self)
    if self:fileExists(NO_AUTOSTART) then
        return
    end
    if not _G._twstock_hot_started then
        _G._twstock_hot_started = true
        UIManager:scheduleIn(2, function()
            self:syncAndHotReload(true)
            self:startLoops()
        end)
    end
end

function TwStock:startLoops()
    local function scheduleTick()
        self:safeCall("onTick", self)
        UIManager:scheduleIn(15, scheduleTick)
    end
    UIManager:scheduleIn(15, scheduleTick)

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
                        self:safeCall("showDashboard", self)
                    end
                end,
            },
            {
                text = "顯示極限滿版年曆",
                callback = function()
                    if self.app then
                        self.manual_override = true
                        self:safeCall("showYearCalendar", self)
                    end
                end,
            },
            {
                text = "恢復自動排程",
                callback = function()
                    if self.app then
                        self.manual_override = false
                        self.current_mode = nil
                        self:safeCall("onTick", self)
                    end
                end,
            },
            {
                text = "立即檢查 GitHub 熱更新",
                callback = function()
                    self.bad_code = nil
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
                        if self:writeLocalFile(LOCAL_MAIN_PATH, code) then
                            UIManager:show(InfoMessage:new{ text = "啟動器更新完成，請重啟 KOReader。" })
                        end
                    end
                end,
            },
        },
    }
end

return TwStock
