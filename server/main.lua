-- N0mad-GunMission — серверне ядро: реєстр пресетів у памʼяті, isAdmin,
-- лог виплат, синк метаданих клієнтам. Рантайм місій (машина станів, спавн,
-- диригент) — окремі модулі наступних фаз; тут — фундамент фази 1.

GM = GM or {}
local EVT = 'N0mad-GunMission:'

-- presets[id] = розібраний рядок gm_presets + { access = {...}, locations = {...},
--               layoutParsed = {...} }. Єдине джерело правди в памʼяті.
GM.presets = {}

-- ── Адмін-права (єдина перевірка, патерн NameTeam) ──────────────────────────
function GM.isAdmin(src)
    if src == 0 then return true end
    if IsPlayerAceAllowed(src, Config.Admin.acePerm) then return true end
    local grp = Framework.GetGroup(src)
    if grp then
        for _, g in ipairs(Config.Admin.groups) do if g == grp then return true end end
    end
    return false
end

function GM.notify(src, ntype, message)
    TriggerClientEvent('nomad:notify', src, { type = ntype, message = message })
end

-- ── Лог виплат (аудит, §8.4 TECH) — викликається з actor.lua ────────────────
function GM.LogReward(runId, actorKey, identifier, channel, amount, reason, ok)
    CreateThread(function()
        MySQL.insert.await(
            'INSERT INTO gm_rewards_log (run_id, actor_key, identifier, channel, amount, reason, ok) '
            .. 'VALUES (?, ?, ?, ?, ?, ?, ?)',
            { runId, actorKey, identifier, channel, amount, reason, ok and 1 or 0 })
    end)
end

-- ── JSON-хелпери ────────────────────────────────────────────────────────────
local function parseJson(raw, fallback)
    if raw == nil or raw == '' then return fallback end
    if type(raw) == 'table' then return raw end
    local ok, v = pcall(json.decode, raw)
    if ok and v ~= nil then return v end
    return fallback
end

-- ── Завантаження пресетів у памʼять ─────────────────────────────────────────
function GM.LoadPresets()
    local rows = MySQL.query.await('SELECT * FROM gm_presets') or {}
    GM.presets = {}
    for _, r in ipairs(rows) do
        r.layoutParsed = parseJson(r.layout, {})
        r.reward_items = parseJson(r.reward_items, nil)
        r.sched_windows = parseJson(r.sched_windows, nil)
        r.access = {}
        r.locations = {}
        GM.presets[r.id] = r
    end

    local acc = MySQL.query.await('SELECT * FROM gm_preset_access') or {}
    for _, a in ipairs(acc) do
        local p = GM.presets[a.preset_id]
        if p then p.access[#p.access + 1] = a end
    end

    local locs = MySQL.query.await('SELECT * FROM gm_preset_locations') or {}
    for _, l in ipairs(locs) do
        local p = GM.presets[l.preset_id]
        if p then
            l.layout_patch = parseJson(l.layout_patch, nil)
            p.locations[#p.locations + 1] = l
        end
    end

    if Config.Debug then
        print(('[GunMission] завантажено пресетів: %d'):format(#rows))
    end
end

-- Легкі метадані пресетів для клієнтів (без повної розкладки).
function GM.PresetMeta()
    local out = {}
    for id, p in pairs(GM.presets) do
        out[#out + 1] = {
            id = id, key = p.preset_key, name = p.name, kind = p.preset_kind,
            tier = p.tier, side = p.side, archetype = p.archetype,
            enabled = p.enabled == 1,
            start = { boss = p.start_boss == 1, npc = p.start_npc == 1, auto = p.start_auto == 1 },
        }
    end
    return out
end

local function broadcastMeta()
    TriggerClientEvent(EVT .. 'client:preset:sync', -1, GM.PresetMeta())
end
GM.BroadcastMeta = broadcastMeta

-- ── Прибирання «сиріт»-ранів після краху сервера (§3.5 TECH) ────────────────
local function sweepOrphanRuns()
    MySQL.update.await(
        "UPDATE gm_runs SET state='aborted', ended_at=? "
        .. "WHERE state IN ('queued','arming','active','dormant','resolving')",
        { os.time() })
end

-- ── Старт ───────────────────────────────────────────────────────────────────
AddEventHandler('onResourceStart', function(res)
    if res ~= GetCurrentResourceName() then return end
    CreateThread(function()
        GMWaitReady()
        sweepOrphanRuns()
        GM.LoadPresets()
        broadcastMeta()
    end)
end)

-- Новий клієнт просить синк.
RegisterNetEvent(EVT .. 'server:requestSync', function()
    TriggerClientEvent(EVT .. 'client:preset:sync', source, GM.PresetMeta())
end)

-- ── Exports стану ───────────────────────────────────────────────────────────
exports('GetPreset', function(id) return GM.presets[tonumber(id) or -1] end)
exports('IsAdmin', function(src) return GM.isAdmin(src) end)
