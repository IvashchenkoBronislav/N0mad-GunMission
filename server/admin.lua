-- N0mad-GunMission — адмін CRUD пресетів + команда /gm_admin (§14).
-- Кожен виклик перевіряє GM.isAdmin окремо (§8.3 TECH). lib.callback — транспорт.
-- Збереження без рестарту: SQL → інмемори GM.presets → broadcast (патерн NameTeam npc.lua).

GM = GM or {}
local EVT = 'N0mad-GunMission:'

-- ── ACE-права для команди (патерн NameTeam admin.lua) ───────────────────────
local function grantAdminCommandAces()
    ExecuteCommand(('add_ace %s command.%s allow'):format(Config.Admin.acePerm, Config.Admin.command))
    for _, grp in ipairs(Config.Admin.groups) do
        ExecuteCommand(('add_ace group.%s command.%s allow'):format(grp, Config.Admin.command))
    end
end

AddEventHandler('onResourceStart', function(res)
    if res == GetCurrentResourceName() then grantAdminCommandAces() end
end)

-- ── Валідація вхідних ───────────────────────────────────────────────────────
local VALID_TIER = { T1 = true, T2 = true, T3 = true }
local VALID_KIND = { faction = true, world = true }
local VALID_SIDE = { crime = true, state = true, any = true }

local function slug(s)
    s = tostring(s or ''):lower():gsub('[^%w]+', '_'):gsub('^_+', ''):gsub('_+$', '')
    return s ~= '' and s or nil
end

-- Список лут-таблиць для селекта в редакторі.
local function lootTableList()
    local out = {}
    for id, t in pairs(Config.Loot.tables) do
        out[#out + 1] = { id = id, label = t.label or id }
    end
    return out
end

-- ── Відкрити меню ────────────────────────────────────────────────────────────
function GM.OpenAdmin(src)
    TriggerClientEvent(EVT .. 'client:admin:open', src, {
        presets  = GM.PresetMeta(),
        combat   = Combat.list(),
        lootTables = lootTableList(),
        tiers    = { 'T1', 'T2', 'T3' },
        archetypes = { 'sweep', 'hold', 'waves', 'retrieval', 'ambush', 'assault',
                       'escort', 'hit', 'world_convoy', 'world_heli', 'world_airdrop' },
    })
end

RegisterCommand(Config.Admin.command, function(src)
    if not GM.isAdmin(src) then return end
    if src == 0 then print('[GunMission] /' .. Config.Admin.command .. ' — лише в грі') return end
    GM.OpenAdmin(src)
end, true)

-- ── Callbacks: читання ──────────────────────────────────────────────────────
lib.callback.register(EVT .. 'admin:listPresets', function(src)
    if not GM.isAdmin(src) then return {} end
    return GM.PresetMeta()
end)

lib.callback.register(EVT .. 'admin:getPreset', function(src, presetId)
    if not GM.isAdmin(src) then return nil end
    local p = GM.presets[tonumber(presetId) or -1]
    if not p then return nil end
    return {
        id = p.id, preset_key = p.preset_key, name = p.name, description = p.description,
        preset_kind = p.preset_kind, archetype = p.archetype, tier = p.tier, side = p.side,
        enabled = p.enabled == 1, version = p.version,
        start = { boss = p.start_boss == 1, npc = p.start_npc == 1, auto = p.start_auto == 1 },
        sched = { min_s = p.sched_min_s, max_s = p.sched_max_s,
                  min_online = p.min_online, max_concurrent = p.max_concurrent },
        launch_min_grade = p.launch_min_grade or 0,
        min_players = p.min_players, max_players = p.max_players, difficulty = p.difficulty,
        reward_money = p.reward_money, reward_org_pct = p.reward_org_pct,
        access = p.access, locations = p.locations, layout = p.layoutParsed,
    }
end)

-- Актори для селектів доступу: ESX-джоби + NameTeam-фракції.
lib.callback.register(EVT .. 'admin:actors', function(src)
    if not GM.isAdmin(src) then return { esx = {}, nt = {} } end
    local esxJobs, ntFactions = {}, {}
    local ESX = Framework.GetESX and Framework.GetESX()
    if ESX and ESX.GetJobs then
        for name, j in pairs(ESX.GetJobs()) do
            esxJobs[#esxJobs + 1] = { id = name, label = j.label or name }
        end
    end
    -- NameTeam не має export «усі фракції» — у фазі 1 фракції додаються по id вручну.
    return { esx = esxJobs, nt = ntFactions }
end)

-- ── Callbacks: запис (кожен перевіряє isAdmin) ──────────────────────────────
lib.callback.register(EVT .. 'admin:createPreset', function(src, data)
    if not GM.isAdmin(src) then return { ok = false, error = 'no_perm' } end
    data = type(data) == 'table' and data or {}
    local key = slug(data.preset_key or data.name)
    if not key then return { ok = false, error = 'bad_key' } end
    local name = tostring(data.name or ''):sub(1, 96)
    if name == '' then return { ok = false, error = 'bad_name' } end

    local kind = VALID_KIND[data.preset_kind] and data.preset_kind or 'faction'
    local tier = VALID_TIER[data.tier] and data.tier or 'T2'
    local side = VALID_SIDE[data.side] and data.side or 'crime'
    local archetype = tostring(data.archetype or 'sweep'):sub(1, 32)
    local ident = Framework.GetIdentifier(src) or ('src:' .. src)

    local id = MySQL.insert.await(
        'INSERT INTO gm_presets (preset_key, name, preset_kind, archetype, tier, side, layout, created_by, updated_by) '
        .. 'VALUES (?, ?, ?, ?, ?, ?, ?, ?, ?)',
        { key, name, kind, archetype, tier, side, '{}', ident, ident })
    if not id then return { ok = false, error = 'db' } end

    GM.LoadPresets()
    GM.BroadcastMeta()
    GM.notify(src, 'success', ('Місію «%s» створено'):format(name))
    return { ok = true, presetId = id }
end)

-- Зберегти розкладку/метадані (версія++). Активні рани не зачіпаються (§2.5 TECH).
lib.callback.register(EVT .. 'admin:savePreset', function(src, payload)
    if not GM.isAdmin(src) then return { ok = false, error = 'no_perm' } end
    payload = type(payload) == 'table' and payload or {}
    local id = tonumber(payload.id)
    local p = id and GM.presets[id]
    if not p then return { ok = false, error = 'not_found' } end

    local layout = type(payload.layout) == 'table' and payload.layout or p.layoutParsed
    local ident = Framework.GetIdentifier(src) or ('src:' .. src)
    local m = payload.meta or {}

    local tier = VALID_TIER[m.tier] and m.tier or p.tier
    local side = VALID_SIDE[m.side] and m.side or p.side

    MySQL.update.await(
        'UPDATE gm_presets SET name=?, description=?, tier=?, side=?, archetype=?, '
        .. 'start_boss=?, start_npc=?, start_auto=?, min_players=?, max_players=?, '
        .. 'difficulty=?, reward_money=?, reward_org_pct=?, layout=?, version=version+1, updated_by=? '
        .. 'WHERE id=?',
        {
            (m.name or p.name), m.description or p.description, tier, side,
            m.archetype or p.archetype,
            (m.start and m.start.boss) and 1 or 0,
            (m.start and m.start.npc) and 1 or 0,
            (m.start and m.start.auto) and 1 or 0,
            tonumber(m.min_players) or p.min_players,
            tonumber(m.max_players) or p.max_players,
            tonumber(m.difficulty) or p.difficulty,
            tonumber(m.reward_money) or p.reward_money,
            tonumber(m.reward_org_pct) or p.reward_org_pct,
            json.encode(layout), ident, id,
        })

    -- Правила доступу — перезаписуємо повністю, якщо надіслані.
    if type(payload.access) == 'table' then
        MySQL.update.await('DELETE FROM gm_preset_access WHERE preset_id=?', { id })
        for _, r in ipairs(payload.access) do
            MySQL.insert.await(
                'INSERT INTO gm_preset_access (preset_id, mode, actor_src, actor_id, actor_kind, min_grade, require_duty) '
                .. 'VALUES (?, ?, ?, ?, ?, ?, ?)',
                { id, r.mode or 'allow', r.actor_src or '*', r.actor_id, r.actor_kind,
                  tonumber(r.min_grade) or 0, r.require_duty and 1 or 0 })
        end
    end

    GM.LoadPresets()
    GM.BroadcastMeta()
    return { ok = true, version = (p.version or 1) + 1 }
end)

lib.callback.register(EVT .. 'admin:setEnabled', function(src, data)
    if not GM.isAdmin(src) then return { ok = false } end
    data = type(data) == 'table' and data or {}
    local id = tonumber(data.id)
    if not id or not GM.presets[id] then return { ok = false } end
    MySQL.update.await('UPDATE gm_presets SET enabled=? WHERE id=?', { data.enabled and 1 or 0, id })
    GM.LoadPresets()
    GM.BroadcastMeta()
    return { ok = true }
end)

lib.callback.register(EVT .. 'admin:deletePreset', function(src, presetId)
    if not GM.isAdmin(src) then return { ok = false } end
    local id = tonumber(presetId)
    if not id or not GM.presets[id] then return { ok = false } end
    local name = GM.presets[id].name
    MySQL.update.await('DELETE FROM gm_presets WHERE id=?', { id })   -- FK каскадом чистить access/locations
    GM.LoadPresets()
    GM.BroadcastMeta()
    GM.notify(src, 'info', ('Місію «%s» видалено'):format(name or id))
    return { ok = true }
end)

-- ── Тест-прогін (§6.5 GAMEPLAY): без виплат/кулдаунів, спавн «тут» ───────────
lib.callback.register(EVT .. 'admin:testStart', function(src, presetId)
    if not GM.isAdmin(src) then return { ok = false, error = 'no_perm' } end
    local id = tonumber(presetId)
    if not id or not GM.presets[id] then return { ok = false, error = 'not_found' } end
    local runId, err = GM.StartRun(id, { startMode = 'test', isTest = true, byServerId = src })
    if not runId then return { ok = false, error = err } end
    GM.notify(src, 'info', 'Тест-прогін запущено')
    return { ok = true, runId = runId }
end)

lib.callback.register(EVT .. 'admin:testStop', function(src, runId)
    if not GM.isAdmin(src) then return { ok = false } end
    local r = GM.runs[runId]
    if r and r.isTest then GM.Teardown(r, 'aborted') end
    return { ok = true }
end)

-- Аварійна зупинка всіх тест-ранів цього адміна.
RegisterCommand('gm_stoptest', function(src)
    if not GM.isAdmin(src) then return end
    for _, r in pairs(GM.runs) do
        if r.isTest and r.adminSrc == src then GM.Teardown(r, 'aborted') end
    end
end, true)

-- ── Пул точок спавну (кілька локацій на пресет, §3.13 GAMEPLAY) ──────────────
-- Розкладка місії — у ЛОКАЛЬНИХ координатах, тож той самий пресет спавниться на
-- будь-якій точці пулу. Для світових подій точку обирає планувальник; для теста
-- адмін обирає конкретну або випадкову.

local function locationList(presetId)
    local p = GM.presets[tonumber(presetId) or -1]
    if not p then return {} end
    local out = {}
    for _, l in ipairs(p.locations or {}) do
        out[#out + 1] = { id = l.id, label = l.label, x = l.x, y = l.y, z = l.z,
                          heading = l.heading, radius = l.radius, weight = l.weight,
                          enabled = l.enabled ~= 0 }
    end
    return out
end

-- Зважений випадковий вибір локації (для авто/world і випадкового теста).
function GM.PickLocation(preset)
    local locs = {}
    for _, l in ipairs(preset.locations or {}) do
        if l.enabled ~= 0 then locs[#locs + 1] = l end
    end
    if #locs == 0 then return nil end
    local total = 0
    for _, l in ipairs(locs) do total = total + (l.weight or 10) end
    local r = math.random() * total
    local acc = 0
    for _, l in ipairs(locs) do
        acc = acc + (l.weight or 10)
        if r <= acc then return l end
    end
    return locs[#locs]
end

lib.callback.register(EVT .. 'admin:listLocations', function(src, presetId)
    if not GM.isAdmin(src) then return {} end
    return locationList(presetId)
end)

-- Додати локацію = поточна позиція адміна (їде на місце, натискає «Додати тут»).
lib.callback.register(EVT .. 'admin:addLocation', function(src, data)
    if not GM.isAdmin(src) then return { ok = false } end
    data = type(data) == 'table' and data or {}
    local id = tonumber(data.presetId)
    if not id or not GM.presets[id] then return { ok = false, error = 'not_found' } end
    local ped = GetPlayerPed(src)
    if ped == 0 then return { ok = false, error = 'no_ped' } end
    local c = GetEntityCoords(ped)
    local h = GetEntityHeading(ped)
    MySQL.insert.await(
        'INSERT INTO gm_preset_locations (preset_id, label, x, y, z, heading) VALUES (?, ?, ?, ?, ?, ?)',
        { id, data.label or ('Точка ' .. os.date('%H:%M')), c.x, c.y, c.z, h })
    GM.LoadPresets()
    GM.notify(src, 'success', 'Локацію додано')
    return { ok = true, locations = locationList(id) }
end)

lib.callback.register(EVT .. 'admin:removeLocation', function(src, data)
    if not GM.isAdmin(src) then return { ok = false } end
    data = type(data) == 'table' and data or {}
    local locId = tonumber(data.locId)
    local presetId = tonumber(data.presetId)
    if not locId then return { ok = false } end
    MySQL.update.await('DELETE FROM gm_preset_locations WHERE id = ?', { locId })
    GM.LoadPresets()
    return { ok = true, locations = locationList(presetId) }
end)

-- Тест на конкретній локації (locId) або випадковій із пулу; фолбек — позиція адміна.
lib.callback.register(EVT .. 'admin:testAtLocation', function(src, data)
    if not GM.isAdmin(src) then return { ok = false } end
    data = type(data) == 'table' and data or {}
    local id = tonumber(data.presetId)
    local p = id and GM.presets[id]
    if not p then return { ok = false, error = 'not_found' } end

    local anchor
    if data.locId then
        for _, l in ipairs(p.locations or {}) do
            if l.id == tonumber(data.locId) then
                anchor = { x = l.x, y = l.y, z = l.z, h = l.heading }; break
            end
        end
    else
        local l = GM.PickLocation(p)
        if l then anchor = { x = l.x, y = l.y, z = l.z, h = l.heading } end
    end
    -- фолбек — тут
    local runId, err = GM.StartRun(id, { startMode = 'test', isTest = true, byServerId = src, anchor = anchor })
    if not runId then return { ok = false, error = err } end
    GM.notify(src, 'info', anchor and 'Тест на точці пулу' or 'Тест тут')
    return { ok = true, runId = runId }
end)

-- ── Логи: історія запусків (gm_runs) + деталізація виплат ───────────────────
lib.callback.register(EVT .. 'admin:runsHistory', function(src, filter)
    if not GM.isAdmin(src) then return {} end
    filter = type(filter) == 'table' and filter or {}
    local where, args = { '1=1' }, {}
    if filter.outcome and filter.outcome ~= '' then
        where[#where + 1] = 'state = ?'; args[#args + 1] = filter.outcome
    end
    if filter.kind and filter.kind ~= '' then
        where[#where + 1] = 'preset_kind = ?'; args[#args + 1] = filter.kind
    end
    local rows = MySQL.query.await(
        'SELECT id, preset_key, preset_kind, state, owner_key, outcome_actor, reward_paid, '
        .. 'started_at, ended_at, is_test FROM gm_runs WHERE ' .. table.concat(where, ' AND ')
        .. ' ORDER BY id DESC LIMIT 80', args) or {}
    return rows
end)

lib.callback.register(EVT .. 'admin:runRewards', function(src, runId)
    if not GM.isAdmin(src) then return {} end
    return MySQL.query.await(
        'SELECT channel, actor_key, identifier, amount, reason, ok, created_at '
        .. 'FROM gm_rewards_log WHERE run_id = ? ORDER BY id', { tostring(runId) }) or {}
end)

-- ── Монітор активних місій ───────────────────────────────────────────────────
lib.callback.register(EVT .. 'admin:runs', function(src)
    if not GM.isAdmin(src) then return {} end
    local out = {}
    for id, r in pairs(GM.runs or {}) do
        local alive, total = 0, 0
        for _, e in pairs(r.entities or {}) do
            if e.kind == 'ped' then total = total + 1; if e.alive then alive = alive + 1 end end
        end
        local parts, cops = 0, 0
        for _, p in pairs(r.participants or {}) do
            parts = parts + 1
            if p.kind == 'state' then cops = cops + 1 end
        end
        out[#out + 1] = {
            runId = id, name = r.preset and r.preset.name or r.presetKey,
            kind = r.kind, tier = r.preset and r.preset.tier, state = r.state,
            stage = r.stageIdx or 0, wave = r.currentWave or 0, maxWave = r.maxWave or 0,
            aliveNpc = alive, totalNpc = total, participants = parts, cops = cops,
            isTest = r.isTest == true, owner = r.ownerKey,
            x = r.anchor and r.anchor.x, y = r.anchor and r.anchor.y, z = r.anchor and r.anchor.z,
        }
    end
    return out
end)

lib.callback.register(EVT .. 'admin:runAction', function(src, data)
    if not GM.isAdmin(src) then return { ok = false } end
    data = type(data) == 'table' and data or {}
    local r = GM.runs and GM.runs[data.runId]
    if not r then return { ok = false, error = 'not_found' } end
    local a = data.action
    if a == 'tp' then
        return { ok = true, coords = { x = r.anchor.x, y = r.anchor.y, z = r.anchor.z } }
    elseif a == 'success' then GM.Teardown(r, 'success')
    elseif a == 'fail' then GM.Teardown(r, 'failed')
    elseif a == 'abort' then GM.Teardown(r, 'aborted')
    else return { ok = false, error = 'bad_action' } end
    return { ok = true }
end)

-- ── Спосіб запуску + розклад (вкладка «Запуск») ─────────────────────────────
lib.callback.register(EVT .. 'admin:saveLaunch', function(src, data)
    if not GM.isAdmin(src) then return { ok = false, error = 'no_perm' } end
    data = type(data) == 'table' and data or {}
    local id = tonumber(data.presetId)
    if not id or not GM.presets[id] then return { ok = false, error = 'not_found' } end
    local s = data.start or {}
    local sc = data.sched or {}
    MySQL.update.await(
        'UPDATE gm_presets SET start_boss=?, start_npc=?, start_auto=?, '
        .. 'sched_min_s=?, sched_max_s=?, min_online=?, max_concurrent=?, launch_min_grade=? WHERE id=?',
        {
            s.boss and 1 or 0, s.npc and 1 or 0, s.auto and 1 or 0,
            math.max(60, math.floor(tonumber(sc.min_s) or 3600)),
            math.max(60, math.floor(tonumber(sc.max_s) or 7200)),
            math.max(0, math.floor(tonumber(sc.min_online) or 0)),
            math.max(1, math.floor(tonumber(sc.max_concurrent) or 1)),
            math.max(0, math.floor(tonumber(data.launch_min_grade) or 0)),
            id,
        })
    GM.LoadPresets()
    GM.BroadcastMeta()
    GM.notify(src, 'success', 'Спосіб запуску збережено')
    return { ok = true }
end)

-- ── Налаштування (вкладка «Баланс») — редагування БД через UI ───────────────
lib.callback.register(EVT .. 'admin:getSettings', function(src)
    if not GM.isAdmin(src) then return {} end
    return { groups = GM.SettingGroupOrder, values = GM.AllSettings() }
end)

lib.callback.register(EVT .. 'admin:setSetting', function(src, data)
    if not GM.isAdmin(src) then return { ok = false, error = 'no_perm' } end
    data = type(data) == 'table' and data or {}
    local group = tostring(data.group or '')
    if not GM.IsSettingGroup(group) then return { ok = false, error = 'bad_group' } end
    if type(data.value) ~= 'table' then return { ok = false, error = 'bad_value' } end
    GM.SetSetting(group, data.value)
    GM.notify(src, 'success', ('Налаштування «%s» збережено'):format(group))
    return { ok = true }
end)

lib.callback.register(EVT .. 'admin:duplicatePreset', function(src, presetId)
    if not GM.isAdmin(src) then return { ok = false } end
    local id = tonumber(presetId)
    local p = id and GM.presets[id]
    if not p then return { ok = false } end
    local ident = Framework.GetIdentifier(src) or ('src:' .. src)
    local newKey = (p.preset_key .. '_copy'):sub(1, 60) .. '_' .. tostring(math.random(100, 999))
    local newId = MySQL.insert.await(
        'INSERT INTO gm_presets (preset_key, name, preset_kind, archetype, tier, side, '
        .. 'min_players, max_players, difficulty, reward_money, reward_org_pct, layout, created_by, updated_by) '
        .. 'VALUES (?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?)',
        { newKey, (p.name .. ' (копія)'):sub(1, 96), p.preset_kind, p.archetype, p.tier, p.side,
          p.min_players, p.max_players, p.difficulty, p.reward_money, p.reward_org_pct,
          json.encode(p.layoutParsed or {}), ident, ident })
    if not newId then return { ok = false } end
    GM.LoadPresets()
    GM.BroadcastMeta()
    return { ok = true, presetId = newId }
end)
