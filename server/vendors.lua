-- N0mad-GunMission — NPC-замовники (сервер, §7.2). Педи в SQL (gm_vendors),
-- керовані адмін-меню; ox_target у гравця → перелік доступних місій → старт із
-- перевіркою доступу (шар «актор»), кулдауну й мінімуму учасників. Патерн педів
-- узгоджено з N0mad-NameTeam/server/npc.lua.

GM = GM or {}
local EVT = 'N0mad-GunMission:'
local vendors = {}   -- [id] = { id, model, x, y, z, heading, label, preset_id }

local function parseJson(raw, fb)
    if type(raw) == 'table' then return raw end
    if raw == nil or raw == '' then return fb end
    local ok, v = pcall(json.decode, raw); return (ok and v) or fb
end

local function vendorList()
    local out = {}
    for _, v in pairs(vendors) do out[#out + 1] = v end
    return out
end

local function broadcast()
    TriggerClientEvent(EVT .. 'client:vendor:sync', -1, vendorList())
end

-- ── Завантаження ─────────────────────────────────────────────────────────────
AddEventHandler('onResourceStart', function(res)
    if res ~= GetCurrentResourceName() then return end
    CreateThread(function()
        GMWaitReady()
        local rows = MySQL.query.await('SELECT * FROM gm_vendors WHERE enabled = 1') or {}
        for _, r in ipairs(rows) do
            r.blip = parseJson(r.blip, nil)
            vendors[r.id] = r
        end
        broadcast()
    end)
end)

RegisterNetEvent(EVT .. 'server:vendor:requestSync', function()
    TriggerClientEvent(EVT .. 'client:vendor:sync', source, vendorList())
end)

-- ── Кулдаун і доступність ────────────────────────────────────────────────────
-- Кулдаун пресету — за останнім завершеним раном (точно, переживає рестарт).
local function presetCooldownLeft(preset)
    if (preset.cooldown_s or 0) <= 0 then return 0 end
    local row = MySQL.single.await(
        'SELECT ended_at FROM gm_runs WHERE preset_id = ? AND ended_at IS NOT NULL ORDER BY ended_at DESC LIMIT 1',
        { preset.id })
    if not row or not row.ended_at then return 0 end
    local left = (row.ended_at + preset.cooldown_s) - os.time()
    return left > 0 and left or 0
end

-- Список місій, які гравець може взяти у цього замовника.
local function availableFor(src, vendor)
    local out = {}
    for id, p in pairs(GM.presets) do
        local match = (vendor.preset_id ~= nil and vendor.preset_id == id)
            or (vendor.preset_id == nil and p.start_npc == 1)
        if match and p.enabled == 1 then
            local actor = GM.PlayerCanLaunch(src, p)
            if actor then
                local cd = presetCooldownLeft(p)
                out[#out + 1] = {
                    presetId = id, name = p.name, tier = p.tier, kind = p.preset_kind,
                    reward = p.reward_money, cooldown = cd,
                }
            end
        end
    end
    return out
end

lib.callback.register(EVT .. 'vendor:available', function(src, vendorId)
    local v = vendors[tonumber(vendorId) or -1]
    if not v then return { missions = {} } end
    -- серверна перевірка дистанції до замовника
    local ped = GetPlayerPed(src)
    if ped ~= 0 and #(GetEntityCoords(ped) - vector3(v.x, v.y, v.z)) > 6.0 then
        return { missions = {} }
    end
    return { missions = availableFor(src, v) }
end)

-- ── Старт місії (єдина точка перевірок перед StartRun) ──────────────────────
local function distinctNearby(src, radius)
    local ped = GetPlayerPed(src)
    if ped == 0 then return 0 end
    local c = GetEntityCoords(ped)
    local n = 0
    for _, s in ipairs(GetPlayers()) do
        local pp = GetPlayerPed(tonumber(s))
        if pp ~= 0 and #(GetEntityCoords(pp) - c) <= radius then n = n + 1 end
    end
    return n
end

function GM.TryStartMission(src, presetId, mode)
    local p = GM.presets[tonumber(presetId) or -1]
    if not p then return false, 'not_found' end
    if p.enabled ~= 1 then return false, 'disabled' end

    local actor, reason = GM.PlayerCanLaunch(src, p)
    if not actor then return false, reason or 'no_access' end

    if presetCooldownLeft(p) > 0 then return false, 'cooldown' end

    if (p.min_players or 1) > 1 and distinctNearby(src, 60.0) < p.min_players then
        return false, 'need_players'
    end

    local runId, err = GM.StartRun(presetId, { startMode = mode or 'npc', byServerId = src })
    if not runId then return false, err end
    return true, runId
end

lib.callback.register(EVT .. 'vendor:take', function(src, data)
    data = type(data) == 'table' and data or {}
    local v = vendors[tonumber(data.vendorId) or -1]
    if not v then return { ok = false, error = 'no_vendor' } end
    local ped = GetPlayerPed(src)
    if ped ~= 0 and #(GetEntityCoords(ped) - vector3(v.x, v.y, v.z)) > 6.0 then
        return { ok = false, error = 'too_far' }
    end
    local ok, res = GM.TryStartMission(src, data.presetId, 'npc')
    if not ok then
        GM.notify(src, 'error', ({
            no_access = 'Ваша фракція не має доступу', cooldown = 'Місія на кулдауні',
            need_grade = 'Це завдання бере лише глава фракції', need_players = 'Замало людей поруч',
            disabled = 'Місію вимкнено', too_many = 'Забагато активних місій',
            empty_layout = 'Місія порожня',
        })[res] or ('Не вдалося: ' .. tostring(res)))
        return { ok = false, error = res }
    end
    return { ok = true, runId = res }
end)

-- ── Телефон: застосунок «Роботодавець» (запуск без NPC, §7.1) ───────────────
-- Показує місії, доступні цьому гравцю (грейд+доступ) із увімкненим запуском з
-- телефону (start_boss=1). Глава бачить складні, учасник — лише прості.
lib.callback.register(EVT .. 'employer:list', function(src)
    local out = {}
    for id, p in pairs(GM.presets) do
        if p.enabled == 1 and p.start_boss == 1 then
            local actor = GM.PlayerCanLaunch(src, p)
            if actor then
                out[#out + 1] = {
                    presetId = id, name = p.name, tier = p.tier, kind = p.preset_kind,
                    reward = p.reward_money, cooldown = presetCooldownLeft(p),
                    bossOnly = (p.launch_min_grade or 0) >= 999,
                }
            end
        end
    end
    return { missions = out }
end)

lib.callback.register(EVT .. 'employer:take', function(src, presetId)
    local p = GM.presets[tonumber(presetId) or -1]
    if not p then return { ok = false, error = 'not_found' } end
    if p.start_boss ~= 1 then return { ok = false, error = 'no_phone' } end
    local ok, res = GM.TryStartMission(src, presetId, 'boss')
    if not ok then
        GM.notify(src, 'error', ({
            no_access = 'Ваша фракція не має доступу', cooldown = 'Місія на кулдауні',
            need_grade = 'Це завдання бере лише глава фракції', need_players = 'Замало людей поруч',
        })[res] or ('Не вдалося: ' .. tostring(res)))
        return { ok = false, error = res }
    end
    return { ok = true, runId = res }
end)

-- ── Адмін: керування замовниками ─────────────────────────────────────────────
lib.callback.register(EVT .. 'admin:vendorList', function(src)
    if not GM.isAdmin(src) then return {} end
    return vendorList()
end)

lib.callback.register(EVT .. 'admin:vendorAdd', function(src, data)
    if not GM.isAdmin(src) then return { ok = false } end
    data = type(data) == 'table' and data or {}
    local ped = GetPlayerPed(src)
    if ped == 0 then return { ok = false } end
    local c = GetEntityCoords(ped)
    local h = GetEntityHeading(ped)
    local model = (type(data.model) == 'string' and data.model ~= '') and data.model or 's_m_y_dealer_01'
    local presetId = tonumber(data.presetId)   -- nil = будь-яка npc-місія
    local label = data.label or 'Поговорити'
    local id = MySQL.insert.await(
        'INSERT INTO gm_vendors (preset_id, model, x, y, z, heading, label, created_by) VALUES (?, ?, ?, ?, ?, ?, ?, ?)',
        { presetId, model, c.x, c.y, c.z, h, label, Framework.GetIdentifier(src) or ('src:' .. src) })
    if not id then return { ok = false } end
    vendors[id] = { id = id, preset_id = presetId, model = model, x = c.x, y = c.y, z = c.z, heading = h, label = label }
    broadcast()
    GM.notify(src, 'success', 'Замовника додано')
    return { ok = true, vendors = vendorList() }
end)

lib.callback.register(EVT .. 'admin:vendorRemove', function(src, vendorId)
    if not GM.isAdmin(src) then return { ok = false } end
    local id = tonumber(vendorId)
    if not id or not vendors[id] then return { ok = false } end
    vendors[id] = nil
    MySQL.update.await('DELETE FROM gm_vendors WHERE id = ?', { id })
    broadcast()
    return { ok = true, vendors = vendorList() }
end)
