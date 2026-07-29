-- N0mad-GunMission — клієнтське ядро: кеш метаданих пресетів, відкриття
-- адмін-NUI, обробка native-dispatch (блип алерту поліції, §13.1).

local EVT = 'N0mad-GunMission:'

GMClient = { presets = {}, adminOpen = false }

-- ── Синк метаданих пресетів ─────────────────────────────────────────────────
RegisterNetEvent(EVT .. 'client:preset:sync', function(list)
    GMClient.presets = list or {}
end)

AddEventHandler('onClientResourceStart', function(res)
    if res == GetCurrentResourceName() then
        TriggerServerEvent(EVT .. 'server:requestSync')
        TriggerServerEvent(EVT .. 'server:settings:request')
    end
end)

-- Налаштування з БД (вимога: усі налаштування через БД). Перезаписуємо живий
-- Config, тож увесь клієнтський код читає Config.X як БД-значення.
RegisterNetEvent(EVT .. 'client:settings:sync', function(snap)
    if type(snap) ~= 'table' then return end
    if snap.scaling   then Config.Scaling   = snap.scaling end
    if snap.arrival   then Config.Arrival   = snap.arrival end
    if snap.convoy    then Config.Convoy     = snap.convoy end
    if snap.airdrop   then Config.Airdrop    = snap.airdrop end
    if snap.heli      then Config.Heli        = snap.heli end
    if snap.container then Config.Container  = snap.container end
    if snap.editor    then Config.Editor     = snap.editor end
end)

-- ── Відкриття адмін-меню ────────────────────────────────────────────────────
RegisterNetEvent(EVT .. 'client:admin:open', function(payload)
    GMClient.adminOpen = true
    SetNuiFocus(true, true)
    SendNUIMessage({ type = 'gm:admin:open', data = payload })
end)

RegisterNUICallback('gm:close', function(_, cb)
    GMClient.adminOpen = false
    SetNuiFocus(false, false)
    cb({ ok = true })
end)

-- Проксі lib.callback з NUI → сервер (список/CRUD пресетів).
local function nuiToServer(name)
    RegisterNUICallback(name, function(data, cb)
        local res = lib.callback.await(EVT .. name, false, data)
        cb(res or {})
    end)
end
for _, cbName in ipairs({
    'admin:listPresets', 'admin:getPreset', 'admin:actors',
    'admin:createPreset', 'admin:savePreset', 'admin:setEnabled',
    'admin:deletePreset', 'admin:duplicatePreset',
    'admin:testStart', 'admin:testStop',
    'admin:listLocations', 'admin:addLocation', 'admin:removeLocation', 'admin:testAtLocation',
    'admin:getSettings', 'admin:setSetting', 'admin:saveLaunch',
    'admin:vendorList', 'admin:vendorAdd', 'admin:vendorRemove',
    'admin:runs', 'admin:runAction', 'admin:runsHistory', 'admin:runRewards',
}) do
    nuiToServer(cbName)
end

-- Телепорт адміна до місії (з монітора).
RegisterNUICallback('gm:teleport', function(data, cb)
    if type(data) == 'table' and data.x then
        local ped = PlayerPedId()
        SetEntityCoords(ped, data.x + 0.0, data.y + 0.0, data.z + 0.0, false, false, false, false)
        GMClient.adminOpen = false
        SetNuiFocus(false, false)
    end
    cb({ ok = true })
end)

-- ── Детект маски (для PvPvE-розшуку: у масці — не впізнали) ──────────────────
lib.callback.register('N0mad-GunMission:client:hasMask', function()
    local ped = PlayerPedId()
    local comp = Config.Pvpve and Config.Pvpve.maskComponent or 1
    local drawable = GetPedDrawableVariation(ped, comp)
    for _, none in ipairs((Config.Pvpve and Config.Pvpve.maskNone) or { 0 }) do
        if drawable == none then return false end   -- без маски
    end
    return true   -- щось надіто на компонент маски
end)

-- ── Native dispatch: блип алерту поліції (вбудований адаптер, §13.1) ─────────
local dispatchBlips = {}   -- [runId] = { blip, radiusBlip }

local function clearDispatch(runId)
    local b = dispatchBlips[runId]
    if not b then return end
    if b.blip and DoesBlipExist(b.blip) then RemoveBlip(b.blip) end
    if b.radiusBlip and DoesBlipExist(b.radiusBlip) then RemoveBlip(b.radiusBlip) end
    dispatchBlips[runId] = nil
end

RegisterNetEvent(EVT .. 'client:dispatch:native', function(p)
    if type(p) ~= 'table' or not p.coords then return end
    clearDispatch(p.runId)
    local c = p.coords
    local entry = {}

    if (p.radius or 0) > 0 then
        local rb = AddBlipForRadius(c.x + 0.0, c.y + 0.0, c.z + 0.0, p.radius + 0.0)
        SetBlipColour(rb, 1); SetBlipAlpha(rb, 128)
        entry.radiusBlip = rb
    end

    local blip = AddBlipForCoord(c.x + 0.0, c.y + 0.0, c.z + 0.0)
    SetBlipSprite(blip, 60)                 -- значок «злочин»
    SetBlipColour(blip, 1)
    SetBlipScale(blip, 0.9)
    SetBlipAsShortRange(blip, false)
    BeginTextCommandSetBlipName('STRING')
    AddTextComponentSubstringPlayerName(p.title or 'Виклик 911')
    EndTextCommandSetBlipName(blip)
    entry.blip = blip
    dispatchBlips[p.runId] = entry

    if p.note and p.note ~= '' then
        exports['N0mad-UI']:Notify({ type = 'error', title = p.title or 'Виклик 911', message = p.note })
    end
end)

RegisterNetEvent(EVT .. 'client:dispatch:nativeClear', function(runId)
    clearDispatch(runId)
end)

AddEventHandler('onResourceStop', function(res)
    if res ~= GetCurrentResourceName() then return end
    for id in pairs(dispatchBlips) do clearDispatch(id) end
    if GMClient.adminOpen then SetNuiFocus(false, false) end
end)
