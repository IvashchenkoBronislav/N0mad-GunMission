-- N0mad-GunMission — повітряні world-події: аірдроп і гелікоптер (§2.11.2-3, §4.7).
-- Рух — ДЕТЕРМІНОВАНИЙ сервером (SetEntityCoords), без фізики/TaskHeliMission —
-- це прибирає клас багів «фізика в OneSync» (R9). Клієнт лише малює візуал.

GM = GM or {}
local EVT = 'N0mad-GunMission:'

local function ltw(a, lx, ly, lz)
    local r = math.rad(a.h or 0.0); local c, s = math.cos(r), math.sin(r)
    return a.x + (lx * c - ly * s), a.y + (lx * s + ly * c), a.z + (lz or 0.0)
end

-- Лінійний рух сутності між точками за швидкістю (м/с), 10 Гц. Носом до цілі.
local function moveEntityTo(ent, fx, fy, fz, tx, ty, tz, speed)
    local dist = #(vector3(tx - fx, ty - fy, tz - fz))
    if dist < 0.1 then return end
    local steps = math.max(1, math.ceil((dist / (speed or 15.0)) / 0.1))
    local heading = math.deg(math.atan(ty - fy, tx - fx)) - 90.0
    for i = 1, steps do
        if not DoesEntityExist(ent) then return end
        local t = i / steps
        SetEntityCoordsNoOffset(ent, fx + (tx - fx) * t, fy + (ty - fy) * t, fz + (tz - fz) * t, false, false, false)
        SetEntityHeading(ent, heading)
        Wait(100)
    end
end

-- ── Аірдроп ──────────────────────────────────────────────────────────────────
function GM.SpawnAirdrop(run)
    local ad = run.layout and run.layout.airdrop
    if not ad then return end
    local dx, dy, dz = ltw(run.anchor, ad.pos[1], ad.pos[2], ad.pos[3])
    local hash = joaat(Config.Airdrop.crateModel)
    local startZ = dz + (Config.Airdrop.height or 150.0)

    local crate = CreateObject(hash, dx, dy, startZ, true, true, false)
    if not crate or crate == 0 then return end
    FreezeEntityPosition(crate, true)
    pcall(SetEntityOrphanMode, crate, 2)
    local net = NetworkGetNetworkIdFromEntity(crate)
    run.entities[net] = { kind = 'obj', role = 'airdrop', alive = true }
    run.entityHandles[net] = crate
    run.airLanded = run.airLanded or {}

    GM.RegisterNetworkedLoot(run, 'ad', net, {
        kind = 'airdrop', lootTable = ad.lootTable or Config.Airdrop.lootTable,
        label = 'Забрати вантаж', icon = 'fa-solid fa-parachute-box',
    })

    -- клієнтський візуал (парашут/дим)
    TriggerClientEvent(EVT .. 'client:run:airdrop', -1, {
        runId = run.id, net = net, x = dx, y = dy, z = dz, fromZ = startZ,
    })

    -- детермінований спуск
    CreateThread(function()
        local z = startZ
        local fall = (Config.Airdrop.fallSpeed or 12.0) * 0.1
        while z > dz + 0.15 do
            if not DoesEntityExist(crate) then return end
            z = math.max(dz, z - fall)
            SetEntityCoordsNoOffset(crate, dx, dy, z, false, false, false)
            Wait(100)
        end
        if DoesEntityExist(crate) then
            SetEntityCoordsNoOffset(crate, dx, dy, dz, false, false, false)
            PlaceObjectOnGroundProperly(crate)
        end
        run.airLanded['ad'] = true
    end)
end

-- ── Гелікоптер ───────────────────────────────────────────────────────────────
function GM.SpawnHeli(run, mult)
    local h = run.layout and run.layout.heli
    if not h then return end
    local lx, ly, lz = ltw(run.anchor, h.pos[1], h.pos[2], h.pos[3])
    local hash = joaat(h.model or Config.Heli.model)

    local ang = math.random() * 2 * math.pi
    local off = Config.Heli.offsetDist or 220.0
    local sx, sy = lx + math.cos(ang) * off, ly + math.sin(ang) * off
    local approachZ = lz + (Config.Heli.approachHeight or 40.0)
    local sz = approachZ + 40.0

    local heli = CreateVehicle(hash, sx, sy, sz, 0.0, true, true)
    if not heli or heli == 0 then return end
    pcall(SetEntityOrphanMode, heli, 2)
    local net = NetworkGetNetworkIdFromEntity(heli)
    run.entities[net] = { kind = 'veh', role = 'heli', alive = true }
    run.entityHandles[net] = heli
    run.heliLanded = false

    GM.RegisterNetworkedLoot(run, 'he', net, {
        kind = 'heli', lootTable = h.lootTable or Config.Heli.lootTable,
        label = 'Забрати вантаж', icon = 'fa-solid fa-helicopter',
    })

    -- охорона на землі біля майданчика (вороги; рахуються в kill_all)
    local escProf = (h.escort and h.escort.profile) or Config.Heli.escortProfile
    local escCount = math.max(0, math.floor(((h.escort and h.escort.count) or Config.Heli.escortCount) * (mult or 1) + 0.5))
    for i = 1, escCount do
        local a = math.random() * 2 * math.pi
        local d = 3.0 + math.random() * 8.0
        GM.SpawnEnemyPed(run, { id = 'heli_esc', profile = escProf, model = 's_m_y_blackops_01', tag = 'heli' },
            lx + math.cos(a) * d, ly + math.sin(a) * d, lz)
    end

    -- детермінований приліт → підліт → посадка
    CreateThread(function()
        moveEntityTo(heli, sx, sy, sz, lx, ly, approachZ, 22.0)         -- підліт
        moveEntityTo(heli, lx, ly, approachZ, lx, ly, lz + 1.0, 6.0)    -- посадка
        if DoesEntityExist(heli) then
            SetEntityCoordsNoOffset(heli, lx, ly, lz, false, false, false)
            SetVehicleOnGroundProperly(heli)
            FreezeEntityPosition(heli, true)
        end
        run.heliLanded = true
        if GM.PushRunState then GM.PushRunState(run) end

        -- вікно 90 с: не забрали → злітає з вантажем (провал)
        SetTimeout((Config.Heli.groundWindowS or 90) * 1000, function()
            local r = GM.runs[run.id]
            if r and r.state == 'active' and not (r.secured and r.secured['he']) then
                GM.Teardown(r, 'failed')
            end
        end)
    end)
end
