-- N0mad-GunMission — контейнери місій (клієнт). Статичні носії — локальний проп/
-- авто + ox_target. Конвой — ox_target на МЕРЕЖЕВОМУ носії (сервер його володіє),
-- тож проп не створюємо, лише чіпляємо таргет. Відкриття гейтить сервер.

local EVT = 'N0mad-GunMission:'
local props = {}   -- [runId] = { [cid] = { ent, convoy } }

local function hasTarget() return GetResourceState('ox_target') ~= 'missing' end

local function removeRun(runId)
    for _, e in pairs(props[runId] or {}) do
        if e.ent and DoesEntityExist(e.ent) then
            if hasTarget() then exports.ox_target:removeLocalEntity(e.ent) end
            if not e.convoy then DeleteEntity(e.ent) end   -- конвой-носій видаляє сервер
        end
    end
    props[runId] = nil
end

local function attachTarget(runId, cid, ent, c)
    if not hasTarget() then return end
    exports.ox_target:addLocalEntity(ent, {
        {
            name = ('gm_ctn_%s_%s'):format(runId, cid),
            icon = c.icon or Config.Container.target.icon,
            label = c.label or Config.Container.target.label,
            distance = c.distance or Config.Container.target.distance,
            onSelect = function()
                TriggerServerEvent(EVT .. 'server:container:open', runId, cid)
            end,
        },
    })
end

-- Статичний носій: локальний проп/авто.
local function spawnProp(runId, c)
    local model = joaat(c.model)
    RequestModel(model)
    local t = 0
    while not HasModelLoaded(model) and t < 100 do Wait(10); t = t + 1 end
    if not HasModelLoaded(model) then return end

    local obj
    if c.carrier == 'vehicle' then
        obj = CreateVehicle(model, c.x + 0.0, c.y + 0.0, c.z + 0.0, c.heading or 0.0, false, false)
        SetVehicleDoorsLocked(obj, 2)
        SetVehicleOnGroundProperly(obj)
    else
        obj = CreateObject(model, c.x + 0.0, c.y + 0.0, c.z + 0.0, false, false, false)
        SetEntityHeading(obj, c.heading or 0.0)
        PlaceObjectOnGroundProperly(obj)
    end
    FreezeEntityPosition(obj, true)
    SetModelAsNoLongerNeeded(model)

    props[runId] = props[runId] or {}
    props[runId][c.cid] = { ent = obj, convoy = false }
    attachTarget(runId, c.cid, obj, c)
end

-- Мережевий носій (конвой/аірдроп/гелі): дочекатися стриму сутності й повісити
-- таргет. Сутність належить серверу — не створюємо й не видаляємо.
local function attachNetworked(runId, c)
    CreateThread(function()
        local tries = 0
        while tries < 300 do
            if NetworkDoesNetworkIdExist(c.entNet) then
                local ent = NetworkGetEntityFromNetworkId(c.entNet)
                if ent ~= 0 and DoesEntityExist(ent) then
                    props[runId] = props[runId] or {}
                    props[runId][c.cid] = { ent = ent, convoy = true }   -- convoy=true → не видаляти
                    attachTarget(runId, c.cid, ent, c)
                    return
                end
            end
            tries = tries + 1
            Wait(200)
        end
    end)
end

RegisterNetEvent(EVT .. 'client:run:containers', function(runId, list)
    removeRun(runId)
    for _, c in ipairs(list or {}) do
        if c.networked then attachNetworked(runId, c) else spawnProp(runId, c) end
    end
end)

RegisterNetEvent(EVT .. 'client:run:end', function(runId)
    removeRun(runId)
end)

AddEventHandler('onResourceStop', function(res)
    if res == GetCurrentResourceName() then
        for id in pairs(props) do removeRun(id) end
    end
end)
