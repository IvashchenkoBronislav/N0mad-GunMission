-- N0mad-GunMission — контейнери місій (лут через ox_inventory). Кожен контейнер
-- рану — ОКРЕМИЙ ephemeral-стеш 'gm_stash_<runId>_<cid>': реєструється на спавні,
-- наповнюється лутом, чиститься на завершенні (анти-дюп/анти-персист). Патерн
-- узгоджено з N0mad-NameTeam/server/faction_stash.lua.

GM = GM or {}
local EVT = 'N0mad-GunMission:'
local OX = 'ox_inventory'
local function oxReady() return GetResourceState(OX) == 'started' end

-- local→world (той самий підхід, що спавн/редактор §2.4)
local function localToWorld(a, lx, ly, lz)
    local r = math.rad(a.h or 0.0); local c, s = math.cos(r), math.sin(r)
    return { x = a.x + (lx * c - ly * s), y = a.y + (lx * s + ly * c), z = a.z + (lz or 0.0) }
end

-- Розвʼязати лут-таблицю: назва (рядок) → Config.Loot.tables[name];
-- вбудований спец (table) → як є; nil → дефолтна таблиця.
local function resolveTable(ref)
    if type(ref) == 'string' then return Config.Loot.tables[ref] end
    if type(ref) == 'table' then return ref end
    return Config.Loot.tables[Config.Loot.defaultTable]
end

-- Вибір одного елемента з пулу за вагою.
local function pickWeighted(pool)
    local total = 0
    for _, e in ipairs(pool) do total = total + (e.weight or 1) end
    if total <= 0 then return nil end
    local r = math.random() * total
    local acc = 0
    for _, e in ipairs(pool) do
        acc = acc + (e.weight or 1)
        if r <= acc then return e end
    end
    return pool[#pool]
end

local function giveItem(stashId, item, mn, mx)
    if not item then return end
    local count = math.random(mn or 1, mx or mn or 1)
    if count > 0 then pcall(function() exports[OX]:AddItem(stashId, item, count) end) end
end

-- Наповнити стеш випадковим лутом за таблицею (items + pool/rolls).
local function rollLoot(stashId, ref)
    if not oxReady() then return end
    local t = resolveTable(ref)
    if not t then return end

    -- 1) гарантований список: кожен рядок — свій шанс
    for _, l in ipairs(t.items or {}) do
        if math.random(100) <= (l.chance or 100) then
            giveItem(stashId, l.item, l.min, l.max)
        end
    end

    -- 2) зважений пул: N кидків, кожен обирає предмет за вагою
    if t.pool and #t.pool > 0 then
        local n = math.random((t.rolls and t.rolls.min) or 1, (t.rolls and t.rolls.max) or 1)
        for _ = 1, n do
            local e = pickWeighted(t.pool)
            if e then giveItem(stashId, e.item, e.min, e.max) end
        end
    end
end

-- ── Спавн контейнерів рану ───────────────────────────────────────────────────
function GM.SpawnRunContainers(run)
    run.containers = {}
    run.secured = run.secured or {}
    run.objectiveContainers = {}
    for _, spec in ipairs((run.layout or {}).containers or {}) do
        local w = localToWorld(run.anchor, spec.pos[1], spec.pos[2], spec.pos[3])
        local stashId = ('gm_stash_%s_%s'):format(run.id, spec.id)
        local carrier = spec.carrier == 'vehicle' and 'vehicle' or 'prop'
        local isObj = spec.objective
        if isObj == nil then isObj = Config.Container.objectiveDefault end
        if oxReady() then
            pcall(function()
                exports[OX]:RegisterStash(stashId, spec.label or 'Контейнер',
                    spec.slots or Config.Container.defaultSlots,
                    spec.weight or Config.Container.defaultWeight, false)
            end)
            -- spec.loot — вбудована таблиця; spec.lootTable — назва з Config.Loot;
            -- nil → дефолтна таблиця (resolveTable).
            rollLoot(stashId, spec.loot or spec.lootTable)
        end
        run.containers[spec.id] = {
            id = spec.id, stashId = stashId, coords = w, heading = spec.h or 0.0,
            carrier = carrier,
            model = spec.model or (carrier == 'vehicle' and Config.Container.vehicleModel or Config.Container.defaultModel),
            label = spec.label, icon = spec.icon,
            unlockStage = spec.unlockStage or 0,
            objective = isObj == true,
            requireParticipant = spec.requireParticipant ~= false,
        }
        if isObj == true then run.objectiveContainers[#run.objectiveContainers + 1] = spec.id end
    end
end

-- Реєстрація об'єктного контейнера на МЕРЕЖЕВІЙ сутності (конвой/аірдроп/гелі).
-- entNet — netId сутності, на якій висить ox_target; gate-прапорці керують, коли
-- її можна відкрити (convoy — зупинка; airdrop — приземлення; heli — посадка).
function GM.RegisterNetworkedLoot(run, cid, entNet, opts)
    opts = opts or {}
    run.containers = run.containers or {}
    run.secured = run.secured or {}
    run.objectiveContainers = run.objectiveContainers or {}
    local stashId = ('gm_stash_%s_%s'):format(run.id, cid)
    if oxReady() then
        pcall(function()
            exports[OX]:RegisterStash(stashId, opts.label or 'Вантаж',
                Config.Container.defaultSlots, Config.Container.defaultWeight, false)
        end)
        rollLoot(stashId, opts.lootTable)
    end
    run.containers[cid] = {
        id = cid, stashId = stashId, carrier = 'vehicle', networked = true, entNet = entNet,
        convoy = opts.kind == 'convoy', airdrop = opts.kind == 'airdrop', heli = opts.kind == 'heli',
        objective = true, unlockStage = 0, requireParticipant = true,
        label = opts.label or 'Обшукати вантаж', icon = opts.icon or Config.Container.vehicleTarget.icon,
    }
    run.objectiveContainers[#run.objectiveContainers + 1] = cid
end

-- Сумісність: конвой.
function GM.RegisterConvoyLoot(run, carrierNet, lootTable)
    GM.RegisterNetworkedLoot(run, 'cv', carrierNet, {
        kind = 'convoy', lootTable = lootTable, label = 'Обшукати вантаж',
        icon = Config.Container.vehicleTarget.icon,
    })
end

-- Позначити контейнер «забраним» (для цілі secure_all). Оновлює HUD.
function GM.MarkSecured(run, cid)
    if run.secured[cid] then return end
    run.secured[cid] = true
    if GM.PushRunState then GM.PushRunState(run) end
end

-- Список для клієнтів (носій + ox_target). Конвой — ціль на рухомій сутності
-- (клієнт бере entity за carrierNet), решта — статичний проп/авто за координатами.
function GM.ContainerList(run)
    local out = {}
    for _, c in pairs(run.containers or {}) do
        local tgt = c.carrier == 'vehicle' and Config.Container.vehicleTarget or Config.Container.target
        local entry = {
            runId = run.id, cid = c.id, carrier = c.carrier, model = c.model,
            label = c.label or tgt.label, icon = c.icon or tgt.icon,
            distance = tgt.distance, convoy = c.convoy == true,
        }
        if c.networked then
            entry.networked = true
            entry.entNet = c.entNet
        else
            entry.x, entry.y, entry.z, entry.heading = c.coords.x, c.coords.y, c.coords.z, c.heading
        end
        out[#out + 1] = entry
    end
    return out
end

function GM.SyncContainers(run, target)
    local list = GM.ContainerList(run)
    if target then
        TriggerClientEvent(EVT .. 'client:run:containers', target, run.id, list)
    else
        for _, s in ipairs(GM.PlayersInScope(run, 1.5)) do
            TriggerClientEvent(EVT .. 'client:run:containers', s, run.id, list)
        end
    end
end

-- ── Відкриття (гейт на сервері) ─────────────────────────────────────────────
RegisterNetEvent(EVT .. 'server:container:open', function(runId, cid)
    local src = source
    local run = GM.runs and GM.runs[runId]
    if not run or run.state ~= 'active' then return end
    local c = run.containers and run.containers[cid]
    if not c then return end

    if (run.stageIdx or 0) < (c.unlockStage or 0) then
        GM.notify(src, 'error', 'Контейнер ще недоступний')
        return
    end

    local ped = GetPlayerPed(src)
    if ped == 0 then return end

    -- позиція носія + gate за типом
    local cx, cy, cz
    if c.networked then
        local ent = run.entityHandles and run.entityHandles[c.entNet]
        if not ent or not DoesEntityExist(ent) then return end
        if c.convoy and GetEntitySpeed(ent) > (Config.Convoy.lootSpeedMax or 2.5) then
            GM.notify(src, 'error', 'Спершу зупиніть носій'); return
        end
        if c.airdrop and not (run.airLanded and run.airLanded[c.id]) then
            GM.notify(src, 'error', 'Ящик ще падає'); return
        end
        if c.heli and not run.heliLanded then
            GM.notify(src, 'error', 'Дочекайтеся посадки'); return
        end
        local ec = GetEntityCoords(ent)
        cx, cy, cz = ec.x, ec.y, ec.z
    else
        cx, cy, cz = c.coords.x, c.coords.y, c.coords.z
    end
    if #(GetEntityCoords(ped) - vector3(cx, cy, cz)) > Config.Container.openDistance then
        return
    end

    if GM.EnsureParticipant then GM.EnsureParticipant(run, src) end

    if oxReady() then
        exports[OX]:forceOpenInventory(src, 'stash', c.stashId)
        -- Доступ до луту = ціль виконана (для secure_all). Уточнення «спорожнено»
        -- замість «відкрито» — майбутня ітерація через хук ox_inventory.
        if c.objective then GM.MarkSecured(run, c.id) end
    else
        GM.notify(src, 'error', 'ox_inventory недоступний')
    end
end)

-- ── Прибирання на завершенні (анти-дюп) ─────────────────────────────────────
function GM.ClearRunContainers(run)
    if not run.containers then return end
    for _, c in pairs(run.containers) do
        if Config.Container.clearOnEnd and oxReady() then
            pcall(function() exports[OX]:ClearInventory(c.stashId) end)
        end
        local id = c.stashId
        CreateThread(function()
            MySQL.update.await('DELETE FROM ox_inventory WHERE name = ?', { id })
        end)
    end
    run.containers = {}
end

-- Прибрати «сироти»-стеші після краху сервера (per-session runId не повторюється).
AddEventHandler('onResourceStart', function(res)
    if res ~= GetCurrentResourceName() then return end
    CreateThread(function()
        GMWaitReady()
        pcall(function() MySQL.update.await("DELETE FROM ox_inventory WHERE name LIKE 'gm\\_stash\\_%'") end)
    end)
end)
