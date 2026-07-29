-- N0mad-GunMission — dispatch-адаптер 'n0mad-pd' (§13.1, TECH §7.4).
-- Активний лише коли Config.Dispatch.provider = 'n0mad-pd'.
--
-- ⚠️ ПОТРЕБУЄ ПАТЧУ N0mad-PD: dispatch там наразі живе внутрішніми глобалами
-- (N0MAD_PD_CreateSystemCall/CloseSystemCall), а не exports — глобали не
-- перетинають межу ресурсу. Потрібні серверні exports 'CreateSystemCall' /
-- 'CloseSystemCall' (обгортки над наявними функціями). До появи патчу цей
-- адаптер тихо не робить нічого, а pickAdapter() у dispatch.lua усе одно
-- відкотиться на native. Заготовка навмисно повна — увімкнути = дати exports у PD.

local PD = 'N0mad-PD'

local function pdReady()
    if GetResourceState(PD) ~= 'started' then return false end
    -- перевірка, що патч застосовано (export існує)
    local ok = pcall(function() return exports[PD].CreateSystemCall end)
    return ok and exports[PD].CreateSystemCall ~= nil
end

GM.RegisterDispatch('n0mad-pd', {
    requires = PD,

    alert = function(run, data, ref)
        if not pdReady() then return ref end
        local coords = data.coords or run.anchor
        local ok, callId = pcall(function()
            return exports[PD]:CreateSystemCall({
                typeId    = (run.preset and run.preset.dispatch_type) or 'shooting',
                priority  = (run.preset and run.preset.dispatch_priority) or 3,
                note      = data.note or (run.preset and run.preset.name),
                coords    = coords and { x = coords.x, y = coords.y, z = coords.z } or nil,
                createdBy = 'Служба 911',
                payload   = { source = 'N0mad-GunMission', runId = run.id,
                              presetKey = run.presetKey },
            })
        end)
        if ok and callId then return tostring(callId) end
        return ref
    end,

    update = function(run, data, ref)
        -- N0mad-PD не має окремого «update» — оновлення точки поки no-op.
        return ref
    end,

    resolve = function(run, data, ref)
        if ref and pdReady() then
            pcall(function() exports[PD]:CloseSystemCall(ref) end)
        end
        return nil
    end,
})
