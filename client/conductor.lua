-- N0mad-GunMission — клієнт-диригент (§4.3, §4.6 TECH). Виконується ЛИШЕ на
-- призначеному сервером клієнті: бере контроль над серверними NPC/авто, застосовує
-- бойовий профіль, веде авто-прибуття до точки й висаджує бійців, шле хартбіт і
-- доповідає смерті. Ростер = { peds = {...}, vehicles = {...} }.

local EVT = 'N0mad-GunMission:'
local conducting = {}   -- [runId] = { peds, vehicles, reported = {}, veh = {} }

local ENEMY_GROUP = joaat('GM_ENEMY')

CreateThread(function()
    AddRelationshipGroup('GM_ENEMY')
    SetRelationshipBetweenGroups(5, ENEMY_GROUP, joaat('PLAYER'))   -- 5 = hate
    SetRelationshipBetweenGroups(5, joaat('PLAYER'), ENEMY_GROUP)
end)

local function requestControl(netId, timeoutMs)
    if not NetworkDoesNetworkIdExist(netId) then return 0 end
    local ent = NetworkGetEntityFromNetworkId(netId)
    if ent == 0 or not DoesEntityExist(ent) then return 0 end
    local t = GetGameTimer() + (timeoutMs or 800)
    NetworkRequestControlOfNetworkId(netId)
    while not NetworkHasControlOfNetworkId(netId) and GetGameTimer() < t do
        NetworkRequestControlOfNetworkId(netId)
        Wait(0)
    end
    return ent
end

-- Спорядження педа (relationship, зброя, атрибути) — БЕЗ бойового таску.
local function applyLoadout(ent, entry)
    local prof = Combat.profiles[entry.profile] or Combat.profiles.soldier
    SetPedRelationshipGroupHash(ent, ENEMY_GROUP)
    SetEntityInvincible(ent, false)
    SetBlockingOfNonTemporaryEvents(ent, false)
    SetPedDropsWeaponsWhenDead(ent, false)
    SetPedSuffersCriticalHits(ent, true)
    SetPedFleeAttributes(ent, 0, false)
    GiveWeaponToPed(ent, joaat(entry.weapon or 'WEAPON_PISTOL'), 250, false, true)
    SetPedAccuracy(ent, prof.accuracy or 40)
    SetPedShootRate(ent, prof.shootRate or 100)
    SetPedCombatAbility(ent, prof.ability or 1)
    SetPedCombatRange(ent, prof.range or 1)
    SetPedCombatMovement(ent, prof.movement or 2)
    SetPedSeeingRange(ent, (prof.seeing or 60) + 0.0)
    SetPedHearingRange(ent, (prof.hearing or 90) + 0.0)
    SetPedArmour(ent, prof.armour or 0)
    SetPedAlertness(ent, prof.alertness or 2)
    for flag, val in pairs(prof.attrs or {}) do
        SetPedCombatAttributes(ent, flag, val and true or false)
    end
end

local function startCombat(ent, entry)
    local prof = Combat.profiles[entry.profile] or Combat.profiles.soldier
    TaskCombatHatedTargetsAroundPed(ent, prof.seeing or 80, 0)
end

-- Оживити ростер. Статичні педи — одразу в бій; авто-прибуття — спорядити,
-- посадити в авто й вести до точки висадки.
local function armRoster(runId)
    local c = conducting[runId]
    if not c then return end

    -- усі педи: спорядження (arrival/convoy — бій керується окремо)
    for _, entry in ipairs(c.peds or {}) do
        local ent = requestControl(entry.netId, 800)
        if ent ~= 0 then
            applyLoadout(ent, entry)
            if not entry.arrival and not entry.convoy then startCombat(ent, entry) end
        end
    end

    -- авто-прибуття: посадити пасажирів і поїхати
    for _, v in ipairs(c.vehicles or {}) do
        local veh = requestControl(v.netId, 1000)
        if veh ~= 0 then
            for idx, pn in ipairs(v.passengers) do
                local ped = requestControl(pn, 500)
                if ped ~= 0 then
                    local seat = (idx == 1) and -1 or (idx - 2)   -- -1 водій, далі пасажири
                    SetPedIntoVehicle(ped, veh, seat)
                end
            end
            local driver = v.driver and NetworkGetEntityFromNetworkId(v.driver) or 0
            if driver ~= 0 and DoesEntityExist(driver) then
                SetVehicleEngineOn(veh, true, true, false)
                TaskVehicleDriveToCoordLongRange(driver, veh,
                    v.drop.x, v.drop.y, v.drop.z,
                    Config.Arrival.driveSpeed or 20.0, Config.Arrival.driveStyle or 786603, 8.0)
            end
            c.veh[v.netId] = { drop = v.drop, passengers = v.passengers, disembarked = false }
        end
    end

    -- конвой: посадити, дати drivebys, поїхати маршрутом
    local cv = c.convoy
    if cv and cv.carrier then
        local carrier = requestControl(cv.carrier, 1000)
        if carrier ~= 0 then
            for idx, pn in ipairs(cv.passengers or {}) do
                local ped = requestControl(pn, 500)
                if ped ~= 0 then
                    local seat = (idx == 1) and -1 or (idx - 2)
                    SetPedIntoVehicle(ped, carrier, seat)
                    if idx > 1 then
                        SetPedCombatAttributes(ped, 2, true)   -- CanDoDrivebys
                        local entry = { profile = (function()
                            for _, e in ipairs(c.peds) do if e.netId == pn then return e.profile end end
                            return 'gang'
                        end)() }
                        startCombat(ped, entry)                -- стріляють із вікон
                    end
                end
            end
            SetVehicleEngineOn(carrier, true, true, false)
            c.cvState = { carrier = cv.carrier, driver = cv.driver, route = cv.route or {}, idx = 1, disembarked = false, arrived = false }
            -- перший наказ їхати
            local driver = cv.driver and NetworkGetEntityFromNetworkId(cv.driver) or 0
            local wp = c.cvState.route[1]
            if driver ~= 0 and wp then
                TaskVehicleDriveToCoordLongRange(driver, carrier, wp.x, wp.y, wp.z,
                    Config.Convoy.driveSpeed or 14.0, Config.Convoy.driveStyle or 786603, 8.0)
            end
        end
    end

    TriggerServerEvent(EVT .. 'server:armed', runId)
end

-- Крок конвою: рух маршрутом; зупинка й висадка при смерті водія.
local function stepConvoy(runId, s)
    local carrier = NetworkGetEntityFromNetworkId(s.carrier)
    if carrier == 0 or not DoesEntityExist(carrier) then return end
    local driver = s.driver and NetworkGetEntityFromNetworkId(s.driver) or 0
    local driverDead = driver == 0 or not DoesEntityExist(driver) or IsEntityDead(driver)

    if driverDead and Config.Convoy.stopOnDriverDead then
        if not s.disembarked then
            s.disembarked = true
            BringVehicleToHalt(carrier, 5.0, 1, false)
            local c = conducting[runId]
            for _, entry in ipairs((c and c.peds) or {}) do
                if entry.convoy then
                    local ent = NetworkGetEntityFromNetworkId(entry.netId)
                    if ent ~= 0 and DoesEntityExist(ent) and not IsEntityDead(ent) then
                        TaskLeaveVehicle(ent, carrier, 0)
                        startCombat(ent, entry)
                    end
                end
            end
        end
        return
    end

    if s.arrived or #s.route == 0 then return end
    if driver == 0 then return end
    local wp = s.route[s.idx]
    if not wp then s.arrived = true; return end
    local d = #(GetEntityCoords(carrier) - vector3(wp.x, wp.y, wp.z))
    if d <= (Config.Convoy.waypointDist or 20.0) then
        s.idx = s.idx + 1
        local nxt = s.route[s.idx]
        if nxt then
            TaskVehicleDriveToCoordLongRange(driver, carrier, nxt.x, nxt.y, nxt.z,
                Config.Convoy.driveSpeed or 14.0, Config.Convoy.driveStyle or 786603, 8.0)
        else
            s.arrived = true
            BringVehicleToHalt(carrier, 5.0, 1, false)
        end
    end
end

-- Висадка біля точки: бійці виходять і вступають у бій.
local function checkDisembark(runId, v, state)
    if state.disembarked then return end
    local veh = NetworkGetEntityFromNetworkId(v.netId)
    if veh == 0 or not DoesEntityExist(veh) then return end
    local d = #(GetEntityCoords(veh) - vector3(state.drop.x, state.drop.y, state.drop.z))
    if d <= (Config.Arrival.disembarkDist or 20.0) then
        state.disembarked = true
        for _, pn in ipairs(state.passengers) do
            local ped = NetworkGetEntityFromNetworkId(pn)
            if ped ~= 0 and DoesEntityExist(ped) then
                if NetworkHasControlOfNetworkId(pn) then
                    TaskLeaveVehicle(ped, veh, 0)
                end
            end
        end
        -- дати вийти й почати бій
        CreateThread(function()
            Wait(1500)
            local c = conducting[runId]
            if not c then return end
            for _, entry in ipairs(c.peds or {}) do
                if entry.arrival then
                    local ent = NetworkGetEntityFromNetworkId(entry.netId)
                    if ent ~= 0 and DoesEntityExist(ent) and not IsEntityDead(ent) then
                        startCombat(ent, entry)
                    end
                end
            end
        end)
    end
end

local function conductLoop(runId)
    CreateThread(function()
        local lastBeat = 0
        while conducting[runId] do
            local c = conducting[runId]
            if not c then break end
            local now = GetGameTimer()

            -- смерті педів → доповідь (кредит вбивці)
            for _, entry in ipairs(c.peds or {}) do
                local netId = entry.netId
                if not c.reported[netId] and NetworkDoesNetworkIdExist(netId) then
                    local ent = NetworkGetEntityFromNetworkId(netId)
                    if ent ~= 0 and DoesEntityExist(ent) and IsEntityDead(ent) then
                        local killer = GetPedSourceOfDeath(ent)
                        local killerSid = 0
                        if killer and killer ~= 0 and IsPedAPlayer(killer) then
                            local pl = NetworkGetPlayerIndexFromPed(killer)
                            if pl ~= -1 then killerSid = GetPlayerServerId(pl) end
                        end
                        c.reported[netId] = true
                        TriggerServerEvent(EVT .. 'server:npcDown', runId, netId, killerSid)
                    end
                end
            end

            -- авто-прибуття: перевірка висадки
            for vNet, state in pairs(c.veh or {}) do
                checkDisembark(runId, { netId = vNet }, state)
            end

            -- конвой: рух маршрутом
            if c.cvState then stepConvoy(runId, c.cvState) end

            if now - lastBeat >= Config.Runtime.beatMs then
                lastBeat = now
                TriggerServerEvent(EVT .. 'server:beat', runId, {})
            end
            Wait(300)
        end
    end)
end

RegisterNetEvent(EVT .. 'client:run:conduct', function(runId, roster)
    roster = roster or {}
    conducting[runId] = {
        peds = roster.peds or {}, vehicles = roster.vehicles or {}, convoy = roster.convoy,
        reported = {}, veh = {},
    }
    armRoster(runId)
    conductLoop(runId)
end)

-- Підкріплення (нова хвиля) — оживити й додати в детект смертей.
RegisterNetEvent(EVT .. 'client:run:reinforce', function(runId, roster)
    local c = conducting[runId]
    if not c then return end
    for _, entry in ipairs(roster or {}) do
        local ent = requestControl(entry.netId, 800)
        if ent ~= 0 then
            applyLoadout(ent, entry)
            startCombat(ent, entry)
        end
        c.peds[#c.peds + 1] = entry
    end
end)

RegisterNetEvent(EVT .. 'client:run:release', function(runId) conducting[runId] = nil end)
RegisterNetEvent(EVT .. 'client:run:end', function(runId) conducting[runId] = nil end)

AddEventHandler('onResourceStop', function(res)
    if res == GetCurrentResourceName() then
        for id in pairs(conducting) do conducting[id] = nil end
    end
end)
