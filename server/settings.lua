-- N0mad-GunMission — шар налаштувань (вимога: усі налаштування через БД).
-- config.lua — це СІД (значення за замовчуванням) + фолбек. Джерело правди —
-- таблиця gm_settings (ключі 'cfg:<група>', значення — JSON). На першому старті
-- групи сідяться з конфіга; далі рантайм читає з БД-кешу, а адмінка редагує БД.

GM = GM or {}
GM._settings = {}          -- [group] = розібрана таблиця
GMSettingsReady = false
local EVT = 'N0mad-GunMission:'

-- Групи, що зберігаються в БД (сід — з config.lua).
local function seedGroups()
    return {
        scaling   = Config.Scaling,
        waves     = Config.Waves,
        pvpve     = Config.Pvpve,
        arrival   = Config.Arrival,
        convoy    = Config.Convoy,
        airdrop   = Config.Airdrop,
        heli      = Config.Heli,
        container = Config.Container,
        loot      = Config.Loot,
        tiers     = Config.Tiers,
        dispatch  = Config.Dispatch,
        discord   = Config.Discord,
        runtime   = Config.Runtime,
        security  = Config.Security,
        editor    = Config.Editor,
    }
end

-- Групи, потрібні клієнту (диригент/редактор/контейнери) — синкаються.
local CLIENT_GROUPS = { 'scaling', 'arrival', 'convoy', 'airdrop', 'heli', 'container', 'editor' }

-- Відповідність група → поле Config (щоб живий Config.* був БД-значенням).
local CONFIG_KEY = {
    scaling = 'Scaling', waves = 'Waves', pvpve = 'Pvpve', arrival = 'Arrival', convoy = 'Convoy',
    airdrop = 'Airdrop', heli = 'Heli', container = 'Container', loot = 'Loot',
    tiers = 'Tiers', dispatch = 'Dispatch', runtime = 'Runtime', security = 'Security', editor = 'Editor',
}

-- Отримати групу налаштувань (з БД-кешу; фолбек — сід із config).
function GM.Setting(group)
    return GM._settings[group] or seedGroups()[group]
end

-- Застосувати групу в живий Config, щоб увесь наявний код (Config.X) читав БД.
local function applyToConfig(group, value)
    local key = CONFIG_KEY[group]
    if key then Config[key] = value end
end

local function clientSnapshot()
    local snap = {}
    for _, g in ipairs(CLIENT_GROUPS) do snap[g] = GM.Setting(g) end
    return snap
end

local function syncClients(target)
    local snap = clientSnapshot()
    if target then
        TriggerClientEvent(EVT .. 'client:settings:sync', target, snap)
    else
        TriggerClientEvent(EVT .. 'client:settings:sync', -1, snap)
    end
end
GM.SyncSettings = syncClients

-- Змінити групу (адмінка): памʼять + живий Config + БД + синк клієнтам.
function GM.SetSetting(group, value)
    GM._settings[group] = value
    applyToConfig(group, value)
    CreateThread(function()
        MySQL.insert.await(
            "INSERT INTO gm_settings (`key`, value) VALUES (?, ?) "
            .. "ON DUPLICATE KEY UPDATE value = VALUES(value)",
            { 'cfg:' .. group, json.encode(value) })
    end)
    syncClients()
end

-- ── Завантаження/сідінг на старті ───────────────────────────────────────────
AddEventHandler('onResourceStart', function(res)
    if res ~= GetCurrentResourceName() then return end
    CreateThread(function()
        GMWaitReady()
        for name, def in pairs(seedGroups()) do
            local row = MySQL.scalar.await("SELECT value FROM gm_settings WHERE `key` = ?", { 'cfg:' .. name })
            if row then
                local ok, parsed = pcall(json.decode, row)
                GM._settings[name] = (ok and parsed) or def
            else
                GM._settings[name] = def
                MySQL.insert.await("INSERT INTO gm_settings (`key`, value) VALUES (?, ?)",
                    { 'cfg:' .. name, json.encode(def) })
            end
            applyToConfig(name, GM._settings[name])   -- живий Config = БД-значення
        end
        GMSettingsReady = true
        syncClients()
        if Config.Debug then print('^2[GunMission] налаштування завантажено з БД^0') end
    end)
end)

-- Новий клієнт просить налаштування.
RegisterNetEvent(EVT .. 'server:settings:request', function()
    if GMSettingsReady then syncClients(source) end
end)

-- Усі групи налаштувань (для адмін-редактора). Порядок — стабільний.
GM.SettingGroupOrder = { 'tiers', 'scaling', 'waves', 'pvpve', 'arrival', 'convoy', 'airdrop', 'heli', 'container', 'loot', 'dispatch', 'runtime', 'security', 'editor' }

function GM.AllSettings()
    local out = {}
    for _, g in ipairs(GM.SettingGroupOrder) do out[g] = GM.Setting(g) end
    return out
end

function GM.IsSettingGroup(name)
    return CONFIG_KEY[name] ~= nil
end

-- Exports для адмінки/інтеграцій.
exports('GetSetting', function(group) return GM.Setting(group) end)
exports('SetSetting', function(group, value) GM.SetSetting(group, value) end)
