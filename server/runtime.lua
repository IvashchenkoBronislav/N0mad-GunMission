-- N0mad-GunMission — рушій рантайму (§3, §6 TECH). Машина станів рану, машина
-- етапів, валідація кілів (сервер — джерело правди), завершення й виплата,
-- прибирання. Вертикальний зріз фази 2: наскрізна «зачистка» від старту до
-- виплати. Складніші цілі/хвилі/рухомі — надбудова наступних ітерацій.

GM = GM or {}
GM.runs = GM.runs or {}
local EVT = 'N0mad-GunMission:'
local nextLocalRunId = 0   -- памʼятковий id до запису в БД

-- ── Синтез стадій ────────────────────────────────────────────────────────────
-- Якщо пресет ще без явних стадій (розкладка фази 1 — лише педи), рушій робить
-- одну стадію «зачистити всіх». Це дає іграбельну зачистку одразу.
local function resolveStages(run)
    local st = run.layout and run.layout.stages
    if st and #st > 0 then return st end
    -- Синтез стадії з наявного. Зона утримання = «зачистити й утримати» (hold
    -- з requireClear сам вимагає вбити всіх). Інакше — зачистити + (лут).
    local objs = {}
    local holdZone
    for _, z in ipairs(run.zones or {}) do
        if z.purpose == 'hold' then holdZone = z; break end
    end
    local reachZone
    for _, z in ipairs(run.zones or {}) do
        if z.purpose == 'reach' then reachZone = z; break end
    end

    if reachZone then objs[#objs + 1] = { type = 'reach_zone', zone = reachZone.id } end
    if (run.maxWave or 0) > 0 then
        objs[#objs + 1] = { type = 'waves' }
    elseif holdZone then
        objs[#objs + 1] = { type = 'hold_zone', zone = holdZone.id, seconds = holdZone.seconds }
    elseif (run.pedCount or 0) > 0 then
        objs[#objs + 1] = { type = 'kill_all' }
    end
    if run.objectiveContainers and #run.objectiveContainers > 0 then objs[#objs + 1] = { type = 'secure_all' } end
    if #objs == 0 then objs = { { type = 'kill_all' } } end

    local label = ((run.maxWave or 0) > 0 and 'Відбити хвилі')
        or (holdZone and 'Зачистити й утримати точку')
        or (run.objectiveContainers and #run.objectiveContainers > 0
            and ((run.pedCount or 0) > 0 and 'Зачистити й забрати лут' or 'Забрати лут')
            or 'Зачистити ворогів')
    return { { idx = 0, label = label, objectives = objs, objectives_mode = 'all', on_complete = 'success' } }
end

-- Контролер хвиль: наступна приходить, коли поточну зачищено + затримка.
local function updateWaves(run)
    if (run.maxWave or 0) == 0 or run.currentWave >= run.maxWave then return end
    if aliveWaveCount(run, run.currentWave) > 0 then run.waveTimer = nil; return end
    if not run.waveTimer then
        run.waveTimer = os.time() + (Config.Waves.delayS or 20)
        return
    end
    if os.time() >= run.waveTimer then
        run.currentWave = run.currentWave + 1
        run.waveTimer = nil
        local roster = GM.SpawnWave(run, run.currentWave, run._enemyMult)
        if #roster > 0 and run.conductor then
            TriggerClientEvent(EVT .. 'client:run:reinforce', run.conductor.src, run.id, roster)
        end
        if Config.Waves.announce then
            for _, s in ipairs(GM.PlayersInScope(run, 1.5)) do
                TriggerClientEvent('nomad:notify', s,
                    { type = 'error', message = ('Хвиля %d з %d'):format(run.currentWave, run.maxWave) })
            end
        end
    end
end

-- Оновлення зон цілей (reach/hold) — серверна авторитетність.
local function updateZones(run, dt)
    if not run.zones or #run.zones == 0 then return end
    local scope = GM.PlayersInScope(run)
    for _, z in ipairs(run.zones) do
        local occupied = false
        for _, s in ipairs(scope) do
            if playerInZone(s, z) then
                occupied = true
                if not run.reached[z.id] then run.reached[z.id] = true end
                if GM.EnsureParticipant then GM.EnsureParticipant(run, s) end
                break
            end
        end
        if z.purpose == 'hold' and occupied then
            if not z.requireClear or aliveCount(run) == 0 then
                run.zoneHold[z.id] = (run.zoneHold[z.id] or 0) + dt
            end
        end
    end
end

-- local→world (зони цілей у світові координати)
local function ltw(a, lx, ly, lz)
    local r = math.rad(a.h or 0.0); local c, s = math.cos(r), math.sin(r)
    return a.x + (lx * c - ly * s), a.y + (lx * s + ly * c), a.z + (lz or 0.0)
end

local function findZone(run, zoneId)
    for _, z in ipairs(run.zones or {}) do if z.id == zoneId then return z end end
end

local function playerInZone(src, z)
    local ped = GetPlayerPed(src)
    if ped == 0 then return false end
    return #(GetEntityCoords(ped) - vector3(z.x, z.y, z.z)) <= (z.radius or 15.0)
end

-- ── Оцінка цілей стадії ──────────────────────────────────────────────────────
local function aliveCount(run, filter)
    local n = 0
    for _, e in pairs(run.entities) do
        if e.kind == 'ped' and e.alive then
            if not filter or filter(e) then n = n + 1 end
        end
    end
    return n
end

local function aliveWaveCount(run, w)
    return aliveCount(run, function(e) return (e.wave or 0) == w end)
end

local function objectiveDone(run, obj)
    local t = obj.type
    if t == 'kill_all' then
        return aliveCount(run) == 0 and run.everSpawned
    elseif t == 'kill_group' then
        local groups = {}
        for _, g in ipairs(obj.groups or {}) do groups[g] = true end
        return aliveCount(run, function(e) return groups[e.layoutId] end) == 0
    elseif t == 'kill_count' then
        return (run.killsByTag[obj.tag] or 0) >= (obj.n or 1)
    elseif t == 'reach_zone' then
        return run.reached[obj.zone] == true
    elseif t == 'hold_zone' then
        local z = findZone(run, obj.zone)
        return (run.zoneHold[obj.zone] or 0) >= (obj.seconds or (z and z.seconds) or 120)
    elseif t == 'waves' then
        return run.currentWave >= (run.maxWave or 0) and aliveWaveCount(run, run.currentWave) == 0 and run.everSpawned
    elseif t == 'secure_all' then
        if not run.objectiveContainers or #run.objectiveContainers == 0 then return true end
        for _, cid in ipairs(run.objectiveContainers) do
            if not run.secured[cid] then return false end
        end
        return true
    elseif t == 'loot_container' then
        return run.secured[obj.container] == true
    end
    return false   -- невідома ціль у зрізі фази 2 не блокує назавжди (див. таймер)
end

local function stageDone(run, stage)
    local mode = stage.objectives_mode or 'all'
    local anyDone = false
    for _, obj in ipairs(stage.objectives or {}) do
        local done = objectiveDone(run, obj)
        if mode == 'any' and done then return true end
        if mode ~= 'any' and not done then return false end
        anyDone = anyDone or done
    end
    return mode == 'any' and anyDone or true
end

-- ── Прогрес для HUD (перша невиконана ціль) ─────────────────────────────────
local function securedCount(run)
    local n = 0
    for _, cid in ipairs(run.objectiveContainers or {}) do
        if run.secured[cid] then n = n + 1 end
    end
    return n
end

local function objProgress(run, obj)
    local t = obj.type
    if t == 'kill_all' or t == 'kill_group' then
        local total = run.pedCount or 0
        return { text = 'Ліквідувати ворогів', have = total - aliveCount(run), need = total }
    elseif t == 'kill_count' then
        return { text = 'Ліквідувати ворогів', have = run.killsByTag[obj.tag] or 0, need = obj.n or 1 }
    elseif t == 'secure_all' then
        local total = #(run.objectiveContainers or {})
        return { text = 'Забрати лут', have = securedCount(run), need = total }
    elseif t == 'loot_container' then
        return { text = 'Забрати лут', have = run.secured[obj.container] and 1 or 0, need = 1 }
    elseif t == 'reach_zone' then
        return { text = 'Прибути на місце', have = run.reached[obj.zone] and 1 or 0, need = 1 }
    elseif t == 'hold_zone' then
        local z = findZone(run, obj.zone)
        local need = obj.seconds or (z and z.seconds) or 120
        return { text = 'Утримувати точку (сек)', have = math.floor(run.zoneHold[obj.zone] or 0), need = need }
    elseif t == 'waves' then
        return { text = 'Відбити хвилі', have = run.currentWave or 0, need = run.maxWave or 0 }
    end
    return { text = 'У процесі', have = 0, need = 0 }
end

local function stageProgress(run, stage)
    local last
    for _, obj in ipairs(stage.objectives or {}) do
        local p = objProgress(run, obj)
        p.label = stage.label
        last = p
        if p.need == 0 or p.have < p.need then return p end   -- перша невиконана
    end
    return last or { label = stage.label, text = 'Готово', have = 0, need = 0 }
end

local function pushState(run)
    local stages = resolveStages(run)
    local stage = stages[(run.stageIdx or 0) + 1]
    if not stage then return end
    local payload = {
        runId = run.id, state = run.state, stageIdx = run.stageIdx,
        progress = stageProgress(run, stage),
        deadline = run.timers and run.timers.stageDeadline,
        zones = run._zonePayload,
        coords = run.anchor and { x = run.anchor.x, y = run.anchor.y, z = run.anchor.z } or nil,
    }
    for _, s in ipairs(GM.PlayersInScope(run, 1.5)) do
        TriggerClientEvent(EVT .. 'client:run:state', s, payload)
    end
end
GM.PushRunState = pushState   -- доступно loot.lua (оновлення HUD при заборі луту)

-- ── Участь і кредит ──────────────────────────────────────────────────────────
local function ensureParticipant(run, src)
    local ident = Framework.GetIdentifier(src)
    if not ident then return nil end
    if not run.participants[ident] then
        local actor = GM.PrimaryActor(src)
        run.participants[ident] = {
            actorKey = actor and actor.key or ('civ:' .. ident),
            kind = actor and actor.kind or 'civ',
            src = src, kills = 0, damage = 0, score = 0, joinedAt = os.time(),
        }
    end
    return run.participants[ident]
end
-- Доступно іншим модулям (loot.lua — відкриття контейнера реєструє учасника).
GM.EnsureParticipant = ensureParticipant

-- ── Валідація кіла (сервер — джерело правди, §8.3 TECH) ──────────────────────
-- Диригент доповідає смерть педа + serverId вбивці (з GetPedSourceOfDeath —
-- гра сама знає, хто вбив). Кредит іде ВБИВЦІ, не диригенту.
RegisterNetEvent(EVT .. 'server:npcDown', function(runId, netId, killerServerId)
    local run = GM.runs[runId]
    if not run or run.state ~= 'active' then return end
    if not run.conductor or run.conductor.src ~= source then return end   -- лише диригент доповідає
    local e = run.entities[netId]
    if not e or not e.alive or e.credited then return end   -- ідемпотентно

    e.alive = false
    e.credited = true

    -- зарахувати вбивці, якщо він валідний гравець у межах дистанції
    local killer = tonumber(killerServerId)
    local handle = run.entityHandles[netId]
    if killer and GetPlayerPed(killer) ~= 0 and handle and DoesEntityExist(handle) then
        local d = #(GetEntityCoords(GetPlayerPed(killer)) - GetEntityCoords(handle))
        if d <= Config.Security.maxKillDist then
            local p = ensureParticipant(run, killer)
            if p then
                p.kills = p.kills + 1
                p.score = p.score + 10
                run.lastKillActor = p.actorKey
            end
        end
    end
    if e.tag then run.killsByTag[e.tag] = (run.killsByTag[e.tag] or 0) + 1 end
end)

-- Учасник увійшов у зону цілі (reach_zone).
RegisterNetEvent(EVT .. 'server:reachZone', function(runId, zoneId)
    local run = GM.runs[runId]
    if not run then return end
    run.reached[zoneId] = true
    ensureParticipant(run, source)
end)

-- ── PvPvE: розшук на крайм-учасників після успіху (§10.6) ───────────────────
-- Тільки БЕЗ маски (у масці — не впізнали). Виконується у потоці, бо перевірка
-- маски — це callback до клієнта (не блокуємо тік).
local function setWanted(run)
    if not Config.Pvpve.wantedOnSuccess then return end
    if GetResourceState('N0mad-NameTeam') ~= 'started' then return end
    local reason = ('Збройний напад — %s'):format(run.preset.name or '?')
    local level = Config.Pvpve.wantedLevel or 2
    local mins = Config.Pvpve.wantedMinutes or 15

    local targets = {}
    for _, p in pairs(run.participants) do
        if p.kind == 'crime' and p.src and GetPlayerPed(p.src) ~= 0 then
            targets[#targets + 1] = p.src
        end
    end

    CreateThread(function()
        local wanted = {}
        for _, src in ipairs(targets) do
            local skip = false
            if Config.Pvpve.wantedRequiresNoMask then
                local ok, masked = pcall(function()
                    return lib.callback.await('N0mad-GunMission:client:hasMask', src)
                end)
                if ok and masked == true then skip = true end   -- у масці — не впізнали
            end
            if not skip then
                pcall(function()
                    exports['N0mad-NameTeam']:SetWantedByServerId(src, true, level, reason, 'GunMission')
                end)
                wanted[#wanted + 1] = src
            end
        end
        if #wanted > 0 then
            SetTimeout(mins * 60 * 1000, function()
                for _, s in ipairs(wanted) do
                    pcall(function() exports['N0mad-NameTeam']:SetWantedByServerId(s, false) end)
                end
            end)
        end
    end)
end

-- ── Виплата крайму за успіх (§1.7, §3.6 TECH) ───────────────────────────────
local function payout(run)
    if run.isTest then return end
    local tier = Config.Tiers[run.preset.tier] or Config.Tiers.T2
    local diffMult = ({ [1] = 0.75, [2] = 1.0, [3] = 1.0, [4] = 1.35, [5] = 1.75 })[run.preset.difficulty] or 1.0

    -- особисто крайм-учасникам готівкою (копи на успіху крайму не отримують)
    local personal = math.floor(tier.personalBase * diffMult)
    for _, p in pairs(run.participants) do
        if p.kind ~= 'state' and p.src and GetPlayerPed(p.src) ~= 0 then
            GM.PayPlayerCash(p.src, personal, 'mission:' .. run.presetKey, run.id, p.actorKey)
            run.rewardPaid = (run.rewardPaid or 0) + personal
        end
    end

    -- у скарбничку власника (термінальна дія / стартовий owner)
    local orgKey = run.lastKillActor or run.ownerKey
    if orgKey and orgKey:match('^[en]') then
        local org = math.floor(tier.factionBase * diffMult)
        GM.PayActorOrg(orgKey, org, 'mission:' .. run.presetKey, run.id)
        run.rewardPaid = (run.rewardPaid or 0) + org
        run.outcomeActor = orgKey
    end

    if run.preset.side == 'crime' then setWanted(run) end
end

-- ── Виплата копам за зрив (крайм провалив, копи були в зоні, §8.7) ──────────
local function payPolice(run)
    if run.isTest then return end
    local pr = Config.Pvpve.policeReward[run.preset.tier] or Config.Pvpve.policeReward.T2
    if not pr then return false end
    local anyCop, societyKey = false, nil
    for _, p in pairs(run.participants) do
        if p.kind == 'state' and p.src and GetPlayerPed(p.src) ~= 0 then
            anyCop = true
            GM.PayPlayerCash(p.src, pr.personal, 'disrupt:' .. run.presetKey, run.id, p.actorKey)
            if not societyKey and p.actorKey:match('^esx:') then societyKey = p.actorKey end
        end
    end
    if anyCop then
        if societyKey then GM.PayActorOrg(societyKey, pr.society, 'disrupt:' .. run.presetKey, run.id) end
        run.outcomeActor = 'police'
        for _, p in pairs(run.participants) do
            if p.kind == 'state' and p.src and GetPlayerPed(p.src) ~= 0 then
                GM.notify(p.src, 'success', 'Операцію зірвано — нагороду нараховано')
            end
        end
    end
    return anyCop
end

-- ── Завершення й прибирання (єдина точка) ───────────────────────────────────
function GM.Teardown(run, outcome)
    if run.torn then return end
    run.torn = true
    run.state = outcome

    if outcome == 'success' then
        payout(run)
    elseif outcome == 'failed' or outcome == 'timeout' then
        payPolice(run)   -- зрив копами (якщо були в зоні)
    end

    if GM.DiscordRunEnd then GM.DiscordRunEnd(run, outcome) end

    GM.ReleaseConductor(run)
    GM.DespawnRunEntities(run)
    if GM.ClearRunContainers then GM.ClearRunContainers(run) end
    GM.FireDispatch(run, 'resolve', { outcome = outcome })

    for _, s in ipairs(GM.PlayersInScope(run, 2.0)) do
        TriggerClientEvent(EVT .. 'client:run:end', s, run.id, outcome)
    end
    -- зняти анонс-блип у всіх (world-події)
    TriggerClientEvent(EVT .. 'client:run:announceClear', -1, run.id)

    -- лог у БД
    CreateThread(function()
        MySQL.update.await(
            'UPDATE gm_runs SET state=?, ended_at=?, outcome_actor=?, reward_paid=? WHERE id=?',
            { outcome, os.time(), run.outcomeActor, run.rewardPaid or 0, run.dbId or run.id })
    end)

    GM.runs[run.id] = nil
    if Config.Debug then print(('[GunMission] run %s завершено: %s'):format(run.id, outcome)) end
end

-- ── Просування етапів ────────────────────────────────────────────────────────
local function advanceStage(run)
    local stages = resolveStages(run)
    local idx = (run.stageIdx or 0) + 1
    local stage = stages[idx]
    if not stage then GM.Teardown(run, 'success'); return end

    if stageDone(run, stage) then
        if idx >= #stages then
            GM.Teardown(run, 'success')
        else
            run.stageIdx = idx
            local nextStage = stages[idx + 1]
            run.timers.stageDeadline = nextStage and nextStage.timeout_s
                and (os.time() + nextStage.timeout_s) or nil
            pushState(run)
        end
    end
end

-- ── Головний тік рушія (один на всі рани) ───────────────────────────────────
CreateThread(function()
    while true do
        local active = 0
        for id, run in pairs(GM.runs) do
            if run.state == 'active' or run.state == 'dormant' then
                active = active + 1
                GM.CheckConductor(run)

                local inScope = #GM.PlayersInScope(run) > 0
                if inScope and run.everSpawned == false then run.everSpawned = true end

                -- dormant ↔ active
                if not inScope then
                    if run.state == 'active' then
                        run.state = 'dormant'
                        run.timers.dormantSince = os.time()
                    elseif (os.time() - (run.timers.dormantSince or os.time())) > Config.Runtime.abandonS then
                        GM.Teardown(run, run.kind == 'world' and 'timeout' or 'failed')
                    end
                else
                    if run.state == 'dormant' then run.state = 'active' end
                    updateZones(run, Config.Runtime.tickMs / 1000)
                    updateWaves(run)
                    if run.everSpawned then advanceStage(run) end
                    pushState(run)
                end

                -- жорсткий таймаут
                if run.timers.hardDeadline and os.time() > run.timers.hardDeadline then
                    GM.Teardown(run, 'timeout')
                end
            end
        end
        Wait(active > 0 and Config.Runtime.tickMs or Config.Runtime.idleTickMs)
    end
end)

-- ── StartRun — єдина точка запуску (§3.7 TECH) ──────────────────────────────
-- opts = { startMode='test'|'admin'|'boss'|'npc'|'auto', isTest, byServerId, anchor? }
function GM.StartRun(presetId, opts)
    opts = opts or {}
    local preset = GM.presets[presetId]
    if not preset then return nil, 'no_preset' end

    -- ліміт одночасних ранів
    local n = 0
    for _ in pairs(GM.runs) do n = n + 1 end
    if n >= Config.Runtime.maxConcurrentRuns then return nil, 'too_many' end

    -- якір: точка гравця-ініціатора (зріз фази 2 — старт «тут»)
    local anchor = opts.anchor
    if not anchor and opts.byServerId then
        local c = GetEntityCoords(GetPlayerPed(opts.byServerId))
        anchor = { x = c.x, y = c.y, z = c.z, h = GetEntityHeading(GetPlayerPed(opts.byServerId)) }
    end
    if not anchor then return nil, 'no_anchor' end

    nextLocalRunId = nextLocalRunId + 1
    local runId = 'r' .. nextLocalRunId

    local ownerActor = opts.byServerId and GM.PrimaryActor(opts.byServerId)
    local run = {
        id = runId, preset = preset, presetId = presetId, presetKey = preset.preset_key,
        kind = preset.preset_kind, layout = preset.layoutParsed or {},
        anchor = anchor, radius = Config.Runtime.scopeRadius,
        isTest = opts.isTest == true, ownerKey = ownerActor and ownerActor.key or nil,
        adminSrc = opts.isTest and opts.byServerId or nil,
        state = 'arming', stageIdx = 0,
        entities = {}, entityHandles = {}, participants = {},
        killsByTag = {}, reached = {}, secured = {}, objectiveContainers = {},
        zones = {}, zoneHold = {}, currentWave = 0, everSpawned = false,
        timers = { hardDeadline = os.time() + (preset.duration_s or Config.Tiers[preset.tier].durationS or 900) },
    }
    GM.runs[runId] = run

    -- зони цілей (світові координати з локальних) + payload для клієнта
    run._zonePayload = {}
    for _, z in ipairs((run.layout.zones) or {}) do
        local wx, wy, wz = ltw(anchor, z.pos[1], z.pos[2], z.pos[3])
        run.zones[#run.zones + 1] = {
            id = z.id, x = wx, y = wy, z = wz, radius = z.radius or 15.0,
            purpose = z.purpose or 'hold', requireClear = z.requireClear ~= false,
            seconds = z.holdSeconds or z.seconds or 120,
        }
        run._zonePayload[#run._zonePayload + 1] = {
            id = z.id, x = wx, y = wy, z = wz, radius = z.radius or 15.0, purpose = z.purpose or 'hold',
        }
    end

    -- спавн: спершу статичні контейнери (ініціалізують run.containers), потім
    -- сутності (спавн конвою може ДОДАТИ контейнер 'cv' у той самий набір).
    if GM.SpawnRunContainers then GM.SpawnRunContainers(run) end
    local spawned = GM.SpawnRunEntities(run)
    -- повітряні події (додають ворогів/контейнери 'ad'/'he')
    if GM.SpawnAirdrop then GM.SpawnAirdrop(run) end
    if GM.SpawnHeli then GM.SpawnHeli(run, GM.EnemyMult(math.max(1, #GM.PlayersInScope(run)))) end
    local containerN = run.containers and (function() local n = 0; for _ in pairs(run.containers) do n = n + 1 end; return n end)() or 0
    if spawned == 0 and containerN == 0 and #run.zones == 0 and (run.maxWave or 0) == 0 then
        GM.runs[runId] = nil
        return nil, 'empty_layout'
    end
    run.everSpawned = true

    -- запис у БД
    CreateThread(function()
        run.dbId = MySQL.insert.await(
            'INSERT INTO gm_runs (preset_id, preset_key, preset_kind, layout_version, owner_key, '
            .. 'started_by, start_mode, state, is_test, x, y, z, started_at) '
            .. 'VALUES (?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?)',
            { presetId, run.presetKey, run.kind, preset.version or 1, run.ownerKey,
              opts.byServerId and Framework.GetIdentifier(opts.byServerId) or nil,
              opts.startMode or 'admin', 'active', run.isTest and 1 or 0,
              anchor.x, anchor.y, anchor.z, os.time() })
    end)

    -- диригент + активний стан
    run.state = 'active'
    GM.AssignConductor(run)

    -- dispatch-алерт із форою (§13); у тесті — за конфігом
    SetTimeout(Config.Dispatch.alertDelayS * 1000, function()
        local r = GM.runs[runId]
        if r and r.state == 'active' then
            GM.FireDispatch(r, 'alert', {
                level = 'area300', coords = r.anchor,
                title = 'Стрілянина', note = r.preset.name,
            })
        end
    end)

    pushState(run)
    if GM.SyncContainers then GM.SyncContainers(run) end
    if GM.DiscordRunStart then GM.DiscordRunStart(run, opts.startMode) end

    -- анонс на карті для world-подій (блип усім + Notify)
    if run.kind == 'world' or opts.startMode == 'auto' then
        TriggerClientEvent(EVT .. 'client:run:announce', -1, {
            runId = runId, x = anchor.x, y = anchor.y, z = anchor.z,
            label = preset.name, kind = run.kind,
        })
    end

    if Config.Debug then print(('[GunMission] StartRun %s (%s), педів: %d'):format(runId, run.presetKey, spawned)) end
    return runId
end

-- Учасник просить синк стану (зайшов у зону).
RegisterNetEvent(EVT .. 'server:run:hello', function(runId)
    local run = GM.runs[runId]
    if run then
        pushState(run)
        if GM.SyncContainers then GM.SyncContainers(run, source) end
    end
end)

-- Прибирання активних ранів при зупинці ресурсу (§3.5 TECH).
AddEventHandler('onResourceStop', function(res)
    if res ~= GetCurrentResourceName() then return end
    for _, run in pairs(GM.runs) do
        GM.DespawnRunEntities(run)
    end
end)

-- ── Exports рантайму ─────────────────────────────────────────────────────────
exports('StartRun', function(presetId, opts) return GM.StartRun(presetId, opts) end)
exports('GetActiveRuns', function()
    local out = {}
    for id, r in pairs(GM.runs) do
        out[#out + 1] = { runId = id, presetKey = r.presetKey, kind = r.kind,
                          state = r.state, coords = r.anchor }
    end
    return out
end)
exports('CancelRun', function(runId, reason)
    local r = GM.runs[runId]
    if r then GM.Teardown(r, 'cancelled'); return true end
    return false
end)
