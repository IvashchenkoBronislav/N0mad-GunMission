-- N0mad-GunMission — серверний спавн NPC + керування диригентом (§4, §7 TECH).
-- Рішення: варіант C — сутності створює СЕРВЕР (авторитет, гарантоване
-- прибирання), а AI видає обраний сервером клієнт-диригент. Тут: спавн із
-- розкладки, вибір/міграція диригента, хартбіт, деспавн.

GM = GM or {}
local EVT = 'N0mad-GunMission:'

-- ── Локальні координати → світові (той самий підхід, що в редакторі §2.4) ────
local function localToWorld(a, lx, ly, lz)
    local rad = math.rad(a.h or 0.0)
    local c, s = math.cos(rad), math.sin(rad)
    return
        a.x + (lx * c - ly * s),
        a.y + (lx * s + ly * c),
        a.z + (lz or 0.0)
end

-- Координати гравця на сервері (OneSync).
local function playerCoords(src)
    local ped = GetPlayerPed(src)
    if ped == 0 then return nil end
    return GetEntityCoords(ped)
end

-- Множник к-сті ворогів за к-стю учасників (§6.1). Найбільший ключ ≤ n.
-- tonumber(k) — бо після JSON-раунд-тріпу з БД цілі ключі стають рядковими.
function GM.EnemyMult(n)
    if not Config.Scaling.enabled then return 1.0 end
    if n <= 0 then n = 1 end
    local best, bestK = 1.0, 0
    for k, m in pairs(Config.Scaling.byPlayers or {}) do
        local kn = tonumber(k)
        if kn and kn <= n and kn > bestK then best, bestK = m, kn end
    end
    if n > 10 then best = Config.Scaling.maxMult end
    return best
end

-- Гравці в межах радіуса рану (серверні координати, без довіри клієнту).
function GM.PlayersInScope(run, mult)
    local out = {}
    local r = (run.radius or Config.Runtime.scopeRadius) * (mult or 1.0)
    local a = run.anchor
    for _, s in ipairs(GetPlayers()) do
        s = tonumber(s)
        local c = playerCoords(s)
        if c and #(c - vector3(a.x, a.y, a.z)) <= r then
            out[#out + 1] = s
        end
    end
    return out
end

-- ── Спавн сутностей рану ─────────────────────────────────────────────────────
-- Повертає к-сть заспавнених педів. entities[netId] = {kind, layoutId, profile,
-- weapon, alive, credited}. entityHandles[netId] = серверний хендл.
-- Заспавнити одного педа за профілем у точці. Повертає netId або nil.
local function spawnOnePed(run, p, profile, wx, wy, wz)
    local hash = joaat(p.model or 'g_m_y_lost_01')
    -- Серверний спавн (OneSync): модель не потребує RequestModel на сервері.
    local ped = CreatePed(4, hash, wx, wy, wz, p.h or 0.0, true, true)
    if not ped or ped == 0 then return nil end

    local hp = profile.health or 200
    SetEntityMaxHealth(ped, hp)
    SetEntityHealth(ped, hp)
    local ok = pcall(SetEntityOrphanMode, ped, 2)   -- 2 = KeepEntity (R5: звірити на білді)
    if not ok and Config.Debug then
        print('^3[GunMission] SetEntityOrphanMode недоступний — фолбек у runtime^0')
    end

    local netId = NetworkGetNetworkIdFromEntity(ped)
    local weapon = profile.weapons and profile.weapons[math.random(#profile.weapons)] or 'WEAPON_PISTOL'
    run.entities[netId] = {
        kind = 'ped', layoutId = p.id, profile = p.profile or Config.CombatDefaultProfile,
        weapon = weapon, tag = p.tag or p.id, wave = p.wave or 0, alive = true, credited = false,
    }
    run.entityHandles[netId] = ped
    run.pedCount = run.pedCount + 1
    return netId
end

-- Публічний спавн одного ворога (для air.lua — аірдроп/гелі-охорона).
function GM.SpawnEnemyPed(run, spec, x, y, z)
    local profile = Combat.profiles[spec.profile] or Combat.profiles[Config.CombatDefaultProfile]
    return spawnOnePed(run, spec, profile, x, y, z)
end
GM.EnemyMultPublic = GM.EnemyMult   -- вже глобальна

-- Спавн групи «на місці» (розкид навколо точки).
local function spawnStaticGroup(run, p, profile, count, spread)
    for i = 1, count do
        if run.pedCount >= Config.Runtime.maxNpcPerRun then break end
        local ox, oy = 0.0, 0.0
        if i > 1 then
            local ang = math.random() * 2 * math.pi
            local dist = math.random() * spread
            ox, oy = math.cos(ang) * dist, math.sin(ang) * dist
        end
        local wx, wy, wz = localToWorld(run.anchor, p.pos[1] + ox, p.pos[2] + oy, p.pos[3])
        spawnOnePed(run, p, profile, wx, wy, wz)
    end
end

-- Спавн групи, що ПРИБУВАЄ НА АВТО: машина за offsetDist від точки висадки,
-- бійці в салоні; диригент везе до точки й висаджує (§4.6).
local function spawnArrivalGroup(run, p, profile, count)
    run.arrivalVehicles = run.arrivalVehicles or {}
    local dropx, dropy, dropz = localToWorld(run.anchor, p.pos[1], p.pos[2], p.pos[3])
    local ang = math.random() * 2 * math.pi
    local off = Config.Arrival.offsetDist
    local vx, vy = dropx + math.cos(ang) * off, dropy + math.sin(ang) * off
    local heading = math.deg(math.atan(dropy - vy, dropx - vx))   -- носом до точки

    local vhash = joaat(p.vehicleModel or Config.Arrival.vehicleModel)
    local veh = CreateVehicle(vhash, vx, vy, dropz, heading, true, true)
    if not veh or veh == 0 then
        -- фолбек: якщо авто не створилось — звичайна група на точці
        spawnStaticGroup(run, p, profile, count, Config.Scaling.spreadDefault)
        return
    end
    pcall(SetEntityOrphanMode, veh, 2)
    local vNet = NetworkGetNetworkIdFromEntity(veh)
    run.entities[vNet] = { kind = 'veh', role = 'arrival', alive = true }
    run.entityHandles[vNet] = veh

    local seats = math.min(count, Config.Arrival.maxSeats)
    local passengers = {}
    for i = 1, seats do
        if run.pedCount >= Config.Runtime.maxNpcPerRun then break end
        local pedNet = spawnOnePed(run, p, profile, vx, vy, dropz)
        if pedNet then
            run.entities[pedNet].arrival = true
            passengers[#passengers + 1] = pedNet
        end
    end
    run.arrivalVehicles[vNet] = {
        netId = vNet, driver = passengers[1], passengers = passengers,
        drop = { x = dropx, y = dropy, z = dropz },
    }

    -- решта бійців понад місткість авто — пішки на точці
    if count > seats then
        spawnStaticGroup(run, p, profile, count - seats, Config.Scaling.spreadDefault)
    end
end

-- Спавн КОНВОЮ: носій із вантажем + водій + охорона їдуть маршрутом (§4.6, §2.11.1).
local function spawnConvoy(run, mult)
    local cv = run.layout and run.layout.convoy
    if not cv then return end
    local route = run.layout.route
    local startL = (route and route.points and route.points[1]) or cv.pos
    if not startL then return end
    local sx, sy, sz = localToWorld(run.anchor, startL[1], startL[2], startL[3])

    local carrier = CreateVehicle(joaat(cv.model or Config.Convoy.carrierModel), sx, sy, sz, cv.h or 0.0, true, true)
    if not carrier or carrier == 0 then return end
    pcall(SetEntityOrphanMode, carrier, 2)
    local cNet = NetworkGetNetworkIdFromEntity(carrier)
    run.entities[cNet] = { kind = 'veh', role = 'convoy', alive = true }
    run.entityHandles[cNet] = carrier

    -- маршрут у світові координати
    local worldRoute = {}
    if route and route.points then
        for _, p in ipairs(route.points) do
            local wx, wy, wz = localToWorld(run.anchor, p[1], p[2], p[3])
            worldRoute[#worldRoute + 1] = { x = wx, y = wy, z = wz }
        end
    end

    -- водій + охорона (вороги; рахуються в kill_all). Охорона масштабується.
    local escProfName = (cv.escort and cv.escort.profile) or Config.Convoy.escortProfile
    local profile = Combat.profiles[escProfName] or Combat.profiles[Config.CombatDefaultProfile]
    local escCount = (cv.escort and cv.escort.count) or Config.Convoy.escortCount
    escCount = math.max(0, math.floor(escCount * mult + 0.5))
    local total = 1 + escCount    -- + водій
    local pedSpec = { id = 'convoy_esc', profile = escProfName, model = 'g_m_y_lost_01', tag = 'convoy' }

    local passengers = {}
    for i = 1, total do
        if run.pedCount >= Config.Runtime.maxNpcPerRun then break end
        local pn = spawnOnePed(run, pedSpec, profile, sx, sy, sz)
        if pn then
            run.entities[pn].convoy = true
            passengers[#passengers + 1] = pn
        end
    end

    run.convoy = {
        carrier = cNet, driver = passengers[1], passengers = passengers,
        route = worldRoute, cid = 'cv',
    }

    -- лут у багажнику носія (об'єктний контейнер на рухомій сутності)
    if GM.RegisterConvoyLoot then GM.RegisterConvoyLoot(run, cNet, cv.lootTable) end
end

-- Спавн одного ped-спека (група/прибуття) з масштабуванням.
local function spawnPedSpec(run, p, mult)
    local profile = Combat.profiles[p.profile] or Combat.profiles[Config.CombatDefaultProfile]
    local baseCount = math.max(1, p.count or 1)
    local count = (p.scaleWithPlayers == false or profile.scaleWithPlayers == false)
        and baseCount or math.max(1, math.floor(baseCount * mult + 0.5))
    if p.arrival == 'vehicle' then
        spawnArrivalGroup(run, p, profile, count)
    else
        spawnStaticGroup(run, p, profile, count, p.spread or Config.Scaling.spreadDefault)
    end
end

-- Спавн конкретної хвилі; повертає roster-записи нових педів (для диригента).
function GM.SpawnWave(run, waveNum, mult)
    local specs = run.waveSpecs and run.waveSpecs[waveNum]
    if not specs then return {} end
    local before = {}
    for net in pairs(run.entities) do before[net] = true end
    for _, p in ipairs(specs) do spawnPedSpec(run, p, mult or run._enemyMult or 1.0) end
    local roster = {}
    for net, e in pairs(run.entities) do
        if not before[net] and e.kind == 'ped' and e.alive then
            roster[#roster + 1] = { netId = net, profile = e.profile, weapon = e.weapon }
        end
    end
    return roster
end

function GM.SpawnRunEntities(run)
    local layout = run.layout or {}
    run.entities = {}
    run.entityHandles = {}
    run.arrivalVehicles = {}
    run.convoy = nil
    run.pedCount = 0
    run.waveSpecs = {}
    run.maxWave = 0

    -- Масштабування к-сті під гравців у зоні на старті (мінімум 1).
    local players = math.max(1, #GM.PlayersInScope(run))
    local mult = GM.EnemyMult(players)
    run._enemyMult = mult

    for _, p in ipairs(layout.peds or {}) do
        local wave = p.wave or 0
        if wave > 0 then
            -- відкласти до своєї хвилі
            run.maxWave = math.max(run.maxWave, wave)
            run.waveSpecs[wave] = run.waveSpecs[wave] or {}
            run.waveSpecs[wave][#run.waveSpecs[wave] + 1] = p
        else
            spawnPedSpec(run, p, mult)
        end
    end

    spawnConvoy(run, mult)

    return run.pedCount
end

-- Ростер для диригента: педи (для оживлення/детекту смерті) + авто-прибуття.
local function buildRoster(run)
    local peds = {}
    for netId, e in pairs(run.entities) do
        if e.kind == 'ped' and e.alive then
            peds[#peds + 1] = {
                netId = netId, profile = e.profile, weapon = e.weapon,
                arrival = e.arrival == true, convoy = e.convoy == true,
            }
        end
    end
    local vehicles = {}
    for vNet, v in pairs(run.arrivalVehicles or {}) do
        local e = run.entities[vNet]
        if e and e.alive then
            -- лишити тільки живих пасажирів
            local pax = {}
            for _, pn in ipairs(v.passengers) do
                local pe = run.entities[pn]
                if pe and pe.alive then pax[#pax + 1] = pn end
            end
            vehicles[#vehicles + 1] = {
                netId = vNet, driver = v.driver, passengers = pax, drop = v.drop,
            }
        end
    end
    -- конвой (рухомий носій із маршрутом)
    local convoy = nil
    if run.convoy then
        local e = run.entities[run.convoy.carrier]
        if e and e.alive then
            local pax = {}
            for _, pn in ipairs(run.convoy.passengers) do
                local pe = run.entities[pn]
                if pe and pe.alive then pax[#pax + 1] = pn end
            end
            convoy = {
                carrier = run.convoy.carrier, driver = run.convoy.driver,
                passengers = pax, route = run.convoy.route,
            }
        end
    end
    return { peds = peds, vehicles = vehicles, convoy = convoy }
end

-- ── Диригент: вибір / призначення / міграція ────────────────────────────────
local function pickConductor(run, excludeSrc)
    local a = run.anchor
    local best, bestD
    for _, s in ipairs(GM.PlayersInScope(run)) do
        if s ~= excludeSrc then
            local c = playerCoords(s)
            local d = c and #(c - vector3(a.x, a.y, a.z)) or 9999
            if not bestD or d < bestD then best, bestD = s, d end
        end
    end
    return best
end

function GM.AssignConductor(run, excludeSrc)
    local src = pickConductor(run, excludeSrc)
    if not src then
        run.conductor = nil
        return nil
    end
    run.conductor = { src = src, since = os.time(), beats = os.time() }
    TriggerClientEvent(EVT .. 'client:run:conduct', src, run.id, buildRoster(run), run.stageIdx or 0)
    if Config.Debug then print(('[GunMission] run %s: диригент → %d'):format(run.id, src)) end
    return src
end

function GM.ReleaseConductor(run)
    if run.conductor and run.conductor.src then
        TriggerClientEvent(EVT .. 'client:run:release', run.conductor.src, run.id)
    end
    run.conductor = nil
end

-- Викликається runtime-тіком: перевірити хартбіт, мігрувати за потреби.
function GM.CheckConductor(run)
    local c = run.conductor
    if not c then
        -- немає диригента — спробувати призначити, якщо хтось у зоні
        if #GM.PlayersInScope(run) > 0 then GM.AssignConductor(run) end
        return
    end
    -- диригент вийшов зі скоупу або відпав хартбіт
    local coords = playerCoords(c.src)
    local a = run.anchor
    local inScope = coords and #(coords - vector3(a.x, a.y, a.z)) <= (run.radius or Config.Runtime.scopeRadius) * 1.5
    local beatStale = (os.time() - (c.beats or 0)) > (Config.Runtime.beatMs / 1000 * Config.Runtime.beatMissToMigrate)
    if not inScope or beatStale then
        if Config.Debug then print(('[GunMission] run %s: міграція диригента (inScope=%s stale=%s)')
            :format(run.id, tostring(inScope), tostring(beatStale))) end
        GM.AssignConductor(run, c.src)
    end
end

-- Хартбіт від диригента: {alive={netId=hp}}.
RegisterNetEvent(EVT .. 'server:beat', function(runId, snapshot)
    local run = GM.runs and GM.runs[runId]
    if not run or not run.conductor or run.conductor.src ~= source then return end
    run.conductor.beats = os.time()
end)

-- Диригент підтвердив застосування розкладки.
RegisterNetEvent(EVT .. 'server:armed', function(runId)
    local run = GM.runs and GM.runs[runId]
    if not run or not run.conductor or run.conductor.src ~= source then return end
    run.armedAck = true
end)

-- ── Деспавн усіх сутностей рану (єдина точка, §3.4 TECH) ─────────────────────
function GM.DespawnRunEntities(run)
    if not run.entityHandles then return end
    for netId, ped in pairs(run.entityHandles) do
        if ped and DoesEntityExist(ped) then
            DeleteEntity(ped)
        end
        run.entityHandles[netId] = nil
    end
    run.entities = {}
end
