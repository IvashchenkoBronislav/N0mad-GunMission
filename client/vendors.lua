-- N0mad-GunMission — NPC-замовники (клієнт). Спавнить педів із серверного списку,
-- вішає ox_target «Взяти завдання» → панель пропозицій. Патерн узгоджено з
-- N0mad-NameTeam/client/npc.lua.

local EVT = 'N0mad-GunMission:'
local spawned = {}   -- [vendorId] = ped
local currentVendor = nil

local function hasTarget() return GetResourceState('ox_target') ~= 'missing' end

local function loadModel(m)
    local hash = (type(m) == 'number') and m or joaat(m)
    RequestModel(hash)
    local t = GetGameTimer()
    while not HasModelLoaded(hash) and GetGameTimer() - t < 5000 do Wait(10) end
    return hash
end

local function clearPeds()
    for id, ped in pairs(spawned) do
        if DoesEntityExist(ped) then
            if hasTarget() then exports.ox_target:removeLocalEntity(ped) end
            DeleteEntity(ped)
        end
        spawned[id] = nil
    end
end

local function openOffer(vendorId)
    currentVendor = vendorId
    local res = lib.callback.await(EVT .. 'vendor:available', false, vendorId)
    local missions = (res and res.missions) or {}
    if #missions == 0 then
        exports['N0mad-UI']:Notify({ type = 'info', message = 'Зараз немає завдань для вас' })
        return
    end
    SetNuiFocus(true, true)
    SendNUIMessage({ type = 'gm:offer:open', data = { vendorId = vendorId, missions = missions } })
end

local function spawnVendor(v)
    local hash = loadModel(v.model or 's_m_y_dealer_01')
    local ped = CreatePed(4, hash, v.x + 0.0, v.y + 0.0, v.z - 1.0, v.heading + 0.0, false, true)
    SetEntityInvincible(ped, true)
    FreezeEntityPosition(ped, true)
    SetBlockingOfNonTemporaryEvents(ped, true)
    SetModelAsNoLongerNeeded(hash)
    spawned[v.id] = ped

    if hasTarget() then
        exports.ox_target:addLocalEntity(ped, {
            {
                name = 'gm_vendor_' .. v.id,
                icon = 'fa-solid fa-briefcase',
                label = v.label or 'Взяти завдання',
                distance = 2.5,
                onSelect = function() openOffer(v.id) end,
            },
        })
    end

    if v.blip then
        local b = AddBlipForCoord(v.x + 0.0, v.y + 0.0, v.z + 0.0)
        SetBlipSprite(b, v.blip.sprite or 351)
        SetBlipColour(b, v.blip.colour or 5)
        SetBlipAsShortRange(b, true)
        BeginTextCommandSetBlipName('STRING')
        AddTextComponentSubstringPlayerName(v.blip.name or 'Замовник')
        EndTextCommandSetBlipName(b)
    end
end

RegisterNetEvent(EVT .. 'client:vendor:sync', function(list)
    clearPeds()
    for _, v in ipairs(list or {}) do spawnVendor(v) end
end)

AddEventHandler('onClientResourceStart', function(res)
    if res == GetCurrentResourceName() then
        TriggerServerEvent(EVT .. 'server:vendor:requestSync')
    end
end)

-- Гравець узяв місію з панелі пропозицій.
RegisterNUICallback('gm:offer:take', function(data, cb)
    SetNuiFocus(false, false)
    local res = lib.callback.await(EVT .. 'vendor:take', false,
        { vendorId = currentVendor, presetId = data.presetId })
    cb(res or { ok = false })
end)

RegisterNUICallback('gm:offer:close', function(_, cb)
    SetNuiFocus(false, false)
    cb({ ok = true })
end)

AddEventHandler('onResourceStop', function(res)
    if res == GetCurrentResourceName() then clearPeds() end
end)
