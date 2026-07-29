-- N0mad-GunMission — клієнт учасника (§3.2 TECH). Приймає стан рану від сервера,
-- живить React-HUD (оверлей без фокусу), тримає блип місії. Кіли рахує сервер
-- через диригента — учасник лише відображає й повідомляє вхід у зону.

local EVT = 'N0mad-GunMission:'
local runBlips = {}       -- [runId] = blip
local knownRuns = {}      -- [runId] = last coords (для блипа)

local function ensureBlip(runId, coords)
    if not coords then return end
    if runBlips[runId] and DoesBlipExist(runBlips[runId]) then
        SetBlipCoords(runBlips[runId], coords.x, coords.y, coords.z)
        return
    end
    local b = AddBlipForCoord(coords.x + 0.0, coords.y + 0.0, coords.z + 0.0)
    SetBlipSprite(b, 303)
    SetBlipColour(b, 1)
    SetBlipScale(b, 0.9)
    SetBlipAsShortRange(b, true)
    BeginTextCommandSetBlipName('STRING')
    AddTextComponentSubstringPlayerName('Завдання')
    EndTextCommandSetBlipName(b)
    runBlips[runId] = b
end

local function clearBlip(runId)
    if runBlips[runId] and DoesBlipExist(runBlips[runId]) then RemoveBlip(runBlips[runId]) end
    runBlips[runId] = nil
end

-- Зони цілей (маркер-циліндр + радіус-блип), поки ран живий.
local runZones = {}       -- [runId] = { zones, blips = {} }
local zoneDrawStarted = false

local ZONE_COLOR = {
    hold = { 90, 200, 120 }, reach = { 90, 160, 255 }, objective = { 230, 180, 60 },
}

local function startZoneDraw()
    if zoneDrawStarted then return end
    zoneDrawStarted = true
    CreateThread(function()
        while true do
            local any = false
            for _, rz in pairs(runZones) do
                for _, z in ipairs(rz.zones or {}) do
                    any = true
                    local col = ZONE_COLOR[z.purpose] or ZONE_COLOR.hold
                    DrawMarker(1, z.x, z.y, z.z - 1.0, 0,0,0, 0,0,0,
                        z.radius * 2.0, z.radius * 2.0, 2.0,
                        col[1], col[2], col[3], 90, false, false, 2, false, nil, nil, false)
                end
            end
            Wait(any and 0 or 500)
        end
    end)
end

local function clearZones(runId)
    local rz = runZones[runId]
    if not rz then return end
    for _, b in ipairs(rz.blips or {}) do if DoesBlipExist(b) then RemoveBlip(b) end end
    runZones[runId] = nil
end

local function setZones(runId, zones)
    if runZones[runId] then return end   -- уже маємо
    local blips = {}
    for _, z in ipairs(zones or {}) do
        local rb = AddBlipForRadius(z.x + 0.0, z.y + 0.0, z.z + 0.0, z.radius + 0.0)
        local col = (z.purpose == 'reach') and 3 or (z.purpose == 'objective' and 5 or 2)
        SetBlipColour(rb, col); SetBlipAlpha(rb, 128)
        blips[#blips + 1] = rb
    end
    runZones[runId] = { zones = zones, blips = blips }
    startZoneDraw()
end

-- Стан рану від сервера → React-HUD (оверлей без фокусу).
RegisterNetEvent(EVT .. 'client:run:state', function(payload)
    if type(payload) ~= 'table' then return end
    if not knownRuns[payload.runId] then
        knownRuns[payload.runId] = true
        TriggerServerEvent(EVT .. 'server:run:hello', payload.runId)
    end
    ensureBlip(payload.runId, payload.coords or (payload.progress and payload.progress.coords))
    if payload.zones and #payload.zones > 0 then setZones(payload.runId, payload.zones) end
    SendNUIMessage({ type = 'gm:run:state', data = payload })
end)

-- Анонс world-події: великий блип-область на всю карту, поки подія жива.
local announceBlips = {}   -- [runId] = { blip, radius }

local function clearAnnounce(runId)
    local a = announceBlips[runId]
    if not a then return end
    if a.blip and DoesBlipExist(a.blip) then RemoveBlip(a.blip) end
    if a.radius and DoesBlipExist(a.radius) then RemoveBlip(a.radius) end
    announceBlips[runId] = nil
end

-- Аірдроп: маяк-стовп на точці падіння + блип, поки ран живий.
local airBeacons = {}   -- [runId] = { x, y, z, blip }
local beaconDrawStarted = false

local function startBeaconDraw()
    if beaconDrawStarted then return end
    beaconDrawStarted = true
    CreateThread(function()
        while true do
            local any = false
            for _, b in pairs(airBeacons) do
                any = true
                DrawMarker(1, b.x, b.y, b.z, 0,0,0, 0,0,0, 2.5, 2.5, 80.0,
                    200, 60, 60, 90, false, false, 2, false, nil, nil, false)
            end
            Wait(any and 0 or 500)
        end
    end)
end

local function clearBeacon(runId)
    local b = airBeacons[runId]
    if b and b.blip and DoesBlipExist(b.blip) then RemoveBlip(b.blip) end
    airBeacons[runId] = nil
end

RegisterNetEvent(EVT .. 'client:run:airdrop', function(p)
    if type(p) ~= 'table' or not p.x then return end
    clearBeacon(p.runId)
    local blip = AddBlipForCoord(p.x + 0.0, p.y + 0.0, p.z + 0.0)
    SetBlipSprite(blip, 306); SetBlipColour(blip, 1); SetBlipFlashes(blip, true)
    BeginTextCommandSetBlipName('STRING'); AddTextComponentSubstringPlayerName('Вантаж')
    EndTextCommandSetBlipName(blip)
    airBeacons[p.runId] = { x = p.x, y = p.y, z = p.z, blip = blip }
    startBeaconDraw()
end)

RegisterNetEvent(EVT .. 'client:run:announce', function(p)
    if type(p) ~= 'table' or not p.x then return end
    clearAnnounce(p.runId)
    local rb = AddBlipForRadius(p.x + 0.0, p.y + 0.0, p.z + 0.0, 180.0)
    SetBlipColour(rb, 5); SetBlipAlpha(rb, 128)
    local b = AddBlipForCoord(p.x + 0.0, p.y + 0.0, p.z + 0.0)
    SetBlipSprite(b, 303); SetBlipColour(b, 5); SetBlipScale(b, 1.0)
    SetBlipAsShortRange(b, false); SetBlipFlashes(b, true)
    BeginTextCommandSetBlipName('STRING')
    AddTextComponentSubstringPlayerName(p.label or 'Активність')
    EndTextCommandSetBlipName(b)
    announceBlips[p.runId] = { blip = b, radius = rb }
    exports['N0mad-UI']:Notify({ type = 'info', title = 'Подія на карті', message = p.label or 'Активність' })
end)

RegisterNetEvent(EVT .. 'client:run:announceClear', function(runId)
    clearAnnounce(runId)
end)

RegisterNetEvent(EVT .. 'client:run:end', function(runId, outcome)
    knownRuns[runId] = nil
    clearBlip(runId)
    clearAnnounce(runId)
    clearZones(runId)
    clearBeacon(runId)
    SendNUIMessage({ type = 'gm:run:end', runId = runId, outcome = outcome })
end)

AddEventHandler('onResourceStop', function(res)
    if res == GetCurrentResourceName() then
        for id in pairs(runBlips) do clearBlip(id) end
        for id in pairs(announceBlips) do clearAnnounce(id) end
    end
end)
