-- N0mad-GunMission — вбудований dispatch-адаптер 'native' (дефолт v1, §13.1).
-- Без зовнішніх залежностей: сервер сам шле блип + N0mad-UI:Notify гравцям, чий
-- актор має kind = Config.Dispatch.nativeAudienceKind ('state' = поліція/держ).
-- Дає повний PvPvE-цикл, поки не обрано «бойову» dispatch-систему.

local EVT = 'N0mad-GunMission:'

-- Знайти онлайн-аудиторію алерту (держ-актори).
local function audience()
    local out = {}
    for _, src in ipairs(GetPlayers()) do
        src = tonumber(src)
        for _, a in ipairs(GM.GetActors(src)) do
            if a.kind == Config.Dispatch.nativeAudienceKind then
                out[#out + 1] = src
                break
            end
        end
    end
    return out
end

local LEVEL_RADIUS = { area300 = 300.0, area120 = 120.0, point = 0.0 }

local function send(run, data, ref)
    ref = ref or { blipShown = false }
    local level = data.level or 'area300'
    local coords = data.coords or (run.anchor and { x = run.anchor.x, y = run.anchor.y, z = run.anchor.z })
    if not coords then return ref end

    local payload = {
        runId  = run.id,
        level  = level,
        radius = LEVEL_RADIUS[level] or 300.0,
        coords = coords,
        title  = data.title or 'Стрілянина',
        note   = data.note,
    }
    for _, src in ipairs(audience()) do
        TriggerClientEvent(EVT .. 'client:dispatch:native', src, payload)
    end
    ref.blipShown = true
    return ref
end

GM.RegisterDispatch('native', {
    alert = function(run, data, ref)
        return send(run, data, ref)
    end,
    update = function(run, data, ref)
        return send(run, data, ref)
    end,
    resolve = function(run, data, ref)
        for _, src in ipairs(audience()) do
            TriggerClientEvent(EVT .. 'client:dispatch:nativeClear', src, run.id)
        end
        return nil
    end,
})
