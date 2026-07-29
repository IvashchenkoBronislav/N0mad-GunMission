-- N0mad-GunMission — шар «актор» (§4). Уніфікує ESX-джоби і NameTeam-фракції в
-- один вигляд, вирішує доступ до пресетів і платить нагороду в обидва світи.
-- Actor = { src, id, key, kind, grade, gradeLabel, isBoss, label, onDuty }

GM = GM or {}

local NT = 'N0mad-NameTeam'
local function ntStarted() return GetResourceState(NT) == 'started' end

-- ── Нормалізація ESX kind ───────────────────────────────────────────────────
local function esxKind(jobName, jobType)
    local o = Config.Actor.esxKindOverride[jobName]
    if o then return o end
    return Config.Actor.esxKindMap[jobType or 'default'] or Config.Actor.esxKindMap.default
end

-- ── Збір усіх акторів гравця (0..2) ─────────────────────────────────────────
local cache = {}   -- [src] = { actors, ts }

local function buildActors(src)
    local out = {}

    -- 1) ESX job
    local job = Framework.GetJobInfo(src)
    if job and job.name and job.name ~= 'unemployed' then
        local bossGrade = Config.Actor.esxBossGrade[job.name] or job.maxGrade
        out[#out + 1] = {
            src = 'esx', id = job.name, key = 'esx:' .. job.name,
            kind = esxKind(job.name, job.type),
            grade = job.grade, gradeLabel = job.grade_label,
            isBoss = (job.grade or 0) >= (bossGrade or 0),
            label = job.label or job.name, onDuty = job.onDuty ~= false,
        }
    end

    -- 2) NameTeam faction
    if ntStarted() then
        local ok, f = pcall(function() return exports[NT]:GetPlayerFaction(src) end)
        if ok and f and f.groupId then
            -- gradeRank/gradeName — гранулярний ранг грейду з NameTeam
            -- (бос завжди проходить будь-який мін. грейд через bossRank).
            local grade = f.isBoss and Config.Actor.bossRank or (f.gradeRank or 0)
            out[#out + 1] = {
                src = 'nt', id = f.groupId, key = 'nt:' .. f.groupId,
                kind = f.kind or 'crime',
                grade = grade, gradeLabel = f.gradeName,
                isBoss = f.isBoss == true, label = f.name or ('Фракція #' .. f.groupId),
                onDuty = true,
            }
        end
    end

    return out
end

function GM.GetActors(src)
    local c = cache[src]
    if c and (GetGameTimer() - c.ts) < Config.Actor.cacheMs then return c.actors end
    local actors = buildActors(src)
    cache[src] = { actors = actors, ts = GetGameTimer() }
    return actors
end

function GM.InvalidateActors(src)
    cache[src] = nil
end

-- Швидка перевірка належності за key ('esx:police' | 'nt:42').
function GM.HasActor(src, key)
    for _, a in ipairs(GM.GetActors(src)) do
        if a.key == key then return a end
    end
    return nil
end

-- Основний (пріоритетний) актор гравця — для дефолтного owner_key.
function GM.PrimaryActor(src)
    local actors = GM.GetActors(src)
    for _, want in ipairs(Config.Actor.priority) do
        for _, a in ipairs(actors) do
            if a.src == want then return a end
        end
    end
    return actors[1]
end

-- ── Доступ: чи може актор запустити пресет (§4.6, §1.6 TECH) ─────────────────
-- rules — масив рядків gm_preset_access; порожньо/nil = відкрито всім.
local function actorMatchesRule(a, r)
    if r.actor_src ~= '*' and r.actor_src ~= a.src then return false end
    if r.actor_id ~= nil and tostring(r.actor_id) ~= tostring(a.id) then return false end
    if r.actor_kind ~= nil and r.actor_kind ~= a.kind then return false end
    if (a.grade or 0) < (r.min_grade or 0) then return false end
    if r.require_duty == 1 and not a.onDuty then return false end
    return true
end

function GM.CanActorStart(actor, rules)
    if not rules or #rules == 0 then return true end   -- open (world event)
    local allowed = false
    for _, r in ipairs(rules) do
        if actorMatchesRule(actor, r) then
            if r.mode == 'deny' then return false end
            allowed = true
        end
    end
    return allowed
end

-- Будь-який актор гравця, що проходить доступ (для запуску місії).
function GM.PlayerCanStart(src, rules)
    for _, a in ipairs(GM.GetActors(src)) do
        if GM.CanActorStart(a, rules) then return a end
    end
    return nil
end

-- Чи може гравець ЗАПУСТИТИ пресет: доступ (правила) + грейд ≥ launch_min_grade.
-- Прості місії — minGrade 0 (будь-який учасник); складні — 999 (тільки бос).
-- Повертає актор або nil + причина ('no_access' | 'need_grade').
function GM.PlayerCanLaunch(src, preset)
    local minGrade = preset.launch_min_grade or 0
    local passedAccess = false
    for _, a in ipairs(GM.GetActors(src)) do
        if GM.CanActorStart(a, preset.access) then
            passedAccess = true
            if (a.grade or 0) >= minGrade then return a end
        end
    end
    if passedAccess then return nil, 'need_grade' end
    return nil, 'no_access'
end

-- ── Виплата у скарбничку актора (§1.7 TECH, рішення K-2) ─────────────────────
-- NT → RewardFaction (він і платить у Bank, і нотифікує членів).
-- ESX → society-рахунок через esx_addonaccount.
function GM.PayActorOrg(actorKey, amount, reason, runId)
    amount = math.floor(tonumber(amount) or 0)
    if amount <= 0 then return false end
    local src, id = actorKey:match('^(%a+):(.+)$')
    local ok = false

    if src == 'nt' then
        if ntStarted() then
            local pcOk, res = pcall(function()
                return exports[NT]:RewardFaction(tonumber(id), amount)
            end)
            ok = pcOk and res == true
        end
    elseif src == 'esx' then
        if Config.Actor.hasSociety[id] then
            local society = Config.Actor.societyName[id] or ('society_' .. id)
            ok = Framework.AddSociety(society, amount)
        end
    end

    if GM.LogReward then GM.LogReward(runId, actorKey, nil, 'org', amount, reason, ok) end
    return ok
end

-- Особиста виплата учаснику готівкою (§8.6 GAMEPLAY — ризик при арешті).
function GM.PayPlayerCash(src, amount, reason, runId, actorKey)
    amount = math.floor(tonumber(amount) or 0)
    if amount <= 0 then return false end
    local ok = Framework.AddMoney(src, 'money', amount)
    local ident = Framework.GetIdentifier(src)
    if GM.LogReward then GM.LogReward(runId, actorKey, ident, 'player', amount, reason, ok) end
    return ok
end

-- Інвалідація кешу при зміні джоба/фракції.
AddEventHandler('esx:setJob', function(src) GM.InvalidateActors(src) end)
RegisterNetEvent('nameteam:faction:changed', function() GM.InvalidateActors(source) end)
AddEventHandler('playerDropped', function()
    if source then GM.InvalidateActors(source) end
end)

-- ── Exports (шар корисний і іншим ресурсам) ─────────────────────────────────
exports('GetActors', function(src) return GM.GetActors(src) end)
exports('HasActor', function(src, key) return GM.HasActor(src, key) end)
exports('PayActorOrg', function(key, amount, reason) return GM.PayActorOrg(key, amount, reason) end)
