-- N0mad-GunMission — dispatch-шар (§13, рішення Р-10).
-- ОДНА умовна функція GM.FireDispatch — єдине місце, що знає про існування
-- dispatch-систем. Рушій усюди пише лише GM.FireDispatch(run, 'alert', {...}).
-- Конкретна система — змінний адаптер (Config.Dispatch.provider); адаптери
-- реєструються через GM.RegisterDispatch у server/dispatch/<name>.lua.

GM = GM or {}
GM.dispatchAdapters = GM.dispatchAdapters or {}

-- Реєстрація адаптера. impl = { requires?, alert, update, resolve }.
function GM.RegisterDispatch(name, impl)
    GM.dispatchAdapters[name] = impl
    if Config.Debug then print(('[GunMission] dispatch-адаптер: %s'):format(name)) end
end

-- Обрати робочий адаптер: за конфігом, з тихим фолбеком на native, якщо
-- зовнішній ресурс провайдера не запущено.
local function pickAdapter()
    local a = GM.dispatchAdapters[Config.Dispatch.provider] or GM.dispatchAdapters.native
    if a and a.requires and GetResourceState(a.requires) ~= 'started' then
        if Config.Debug then
            print(('^3[GunMission] dispatch %s недоступний (%s не запущено) → native^0')
                :format(Config.Dispatch.provider, a.requires))
        end
        a = GM.dispatchAdapters.native
    end
    return a
end

-- ── Єдина точка виклику dispatch з рушія ────────────────────────────────────
-- event: 'alert' | 'update' | 'resolve'. Уся умовність — тут.
function GM.FireDispatch(run, event, data)
    if not run then return end
    if not Config.Dispatch.enabled then return end
    if run.isTest and not Config.Dispatch.onTest then return end
    if run.preset and run.preset.dispatch_enabled == 0 then return end

    local adapter = pickAdapter()
    if not adapter then return end
    local fn = adapter[event]
    if not fn then return end

    -- callRef зберігається в рані й передається у наступні виклики (update/resolve).
    run.dispatchRef = fn(run, data or {}, run.dispatchRef)
end
