-- N0mad-GunMission — редактор сцени (§14, §6 TECH). Персистентна вільна камера +
-- заморожений персонаж на весь час сесії (рішення користувача). Керування —
-- усталена схема (K-4): WASD рух, Space/Ctrl висота, мишка огляд, скрол дистанція
-- розстановки, Q/E поворот, ENTER поставити обраний обʼєкт, M відкрити палітру.
-- Гізмо/мультивибір/маршрути — надбудова наступних ітерацій.

local EVT = 'N0mad-GunMission:'

GM_Editor = {
    active = false, presetId = nil, anchor = nil,
    objects = {}, nextUid = 1,
    brush = nil,                 -- поточний «пензель» палітри
    panelOpen = false,           -- чи відкрита React-панель (тоді камера на паузі)
    cam = nil, ghostHeading = 0.0, placeDist = 4.0,
    route = { points = {} },     -- маршрут конвою (світові координати)
}

local NT = 'N0mad-NameTeam'

-- ── Локальні ↔ світові координати (§2.4 TECH) ───────────────────────────────
local function localToWorld(a, lx, ly, lz)
    local r = math.rad(a.h or 0.0); local c, s = math.cos(r), math.sin(r)
    return { x = a.x + (lx * c - ly * s), y = a.y + (lx * s + ly * c), z = a.z + (lz or 0.0) }
end
local function worldToLocal(a, wx, wy, wz)
    local r = math.rad(a.h or 0.0); local c, s = math.cos(r), math.sin(r)
    local dx, dy = wx - a.x, wy - a.y
    return { x = dx * c + dy * s, y = -dx * s + dy * c, z = (wz or 0.0) - a.z }
end

local function probeGroundZ(x, y, fromZ, ignore)
    RequestCollisionAtCoord(x, y, fromZ)
    local ray = StartExpensiveSynchronousShapeTestLosProbe(x, y, fromZ, x, y, fromZ - 100.0, 17, ignore or 0, 4)
    local _, hit, pos = GetShapeTestResult(ray)
    if hit == 1 then return pos.z end
    local found, gz = GetGroundZFor_3dCoord(x, y, fromZ, false)
    if found then return gz end
    return nil
end

-- ── Привиди ──────────────────────────────────────────────────────────────────
local function spawnGhostEntity(model, coords, heading)
    if not model then return nil end
    local hash = joaat(model)
    if not IsModelInCdimage(hash) then return nil end
    RequestModel(hash)
    local t = GetGameTimer() + 5000
    while not HasModelLoaded(hash) do Wait(10); if GetGameTimer() > t then return nil end end
    local ent
    if IsModelAPed(hash) then
        ent = CreatePed(4, hash, coords.x, coords.y, coords.z, heading or 0.0, false, false)
        SetBlockingOfNonTemporaryEvents(ent, true); SetPedCanRagdoll(ent, false)
        SetPedDefaultComponentVariation(ent)
    elseif IsModelAVehicle(hash) then
        ent = CreateVehicle(hash, coords.x, coords.y, coords.z, heading or 0.0, false, false)
    else
        ent = CreateObject(hash, coords.x, coords.y, coords.z, false, false, false)
    end
    if ent then
        SetEntityAlpha(ent, Config.Editor.ghostAlpha, false)
        SetEntityInvincible(ent, true); SetEntityCollision(ent, false, false)
        FreezeEntityPosition(ent, true); SetEntityAsMissionEntity(ent, true, true)
        SetModelAsNoLongerNeeded(hash)
    end
    return ent
end

local function clearGhosts()
    for _, o in pairs(GM_Editor.objects) do
        if o.ghost and DoesEntityExist(o.ghost) then DeleteEntity(o.ghost) end
    end
    GM_Editor.objects = {}
end

-- ── Вибір / інспектор ────────────────────────────────────────────────────────
local function selInfo()
    local uid = GM_Editor.selected
    local o = uid and GM_Editor.objects[uid]
    if not o then return nil end
    return { uid = uid, type = o.type, carrier = o.carrier, model = o.model,
             profile = o.profile, lootTable = o.lootTable, count = o.count or 1,
             arrival = (o.arrival == 'vehicle'), wave = o.wave or 0,
             escortProfile = o.escortProfile, escortCount = o.escortCount,
             radius = o.radius, purpose = o.purpose, holdSeconds = o.holdSeconds,
             objective = (o.objective ~= false) }
end

local function sendSelection()
    SendNUIMessage({ type = 'gm:editor:selection', data = selInfo() })
end

local function setSelected(uid)
    -- зняти підсвітку з попереднього
    local prev = GM_Editor.selected and GM_Editor.objects[GM_Editor.selected]
    if prev and prev.ghost and DoesEntityExist(prev.ghost) then
        SetEntityDrawOutline(prev.ghost, false)
    end
    GM_Editor.selected = uid
    local o = uid and GM_Editor.objects[uid]
    if o and o.ghost and DoesEntityExist(o.ghost) then
        SetEntityDrawOutline(o.ghost, true)
        SetEntityDrawOutlineColor(90, 200, 255, 255)
    end
    sendSelection()
end

-- Найближчий обʼєкт до точки (для вибору під прицілом).
local function nearestObject(point, maxDist)
    local best, bestD
    for uid, o in pairs(GM_Editor.objects) do
        local d = #(vector3(o.coords.x, o.coords.y, o.coords.z) - point)
        if d <= (maxDist or 3.5) and (not bestD or d < bestD) then best, bestD = uid, d end
    end
    return best
end

local function deleteSelected()
    local uid = GM_Editor.selected
    local o = uid and GM_Editor.objects[uid]
    if not o then return end
    if o.ghost and DoesEntityExist(o.ghost) then DeleteEntity(o.ghost) end
    GM_Editor.objects[uid] = nil
    GM_Editor.selected = nil
    sendSelection()
end

-- Унікальні типи (один на пресет): прибрати попередній перед новим.
local UNIQUE_TYPE = { convoy = true, airdrop = true, heli = true }
local function removeUniqueType(t)
    for uid, o in pairs(GM_Editor.objects) do
        if o.type == t then
            if o.ghost and DoesEntityExist(o.ghost) then DeleteEntity(o.ghost) end
            GM_Editor.objects[uid] = nil
        end
    end
end

local function addObject(brush, coords, heading)
    if UNIQUE_TYPE[brush.type] then removeUniqueType(brush.type) end
    local model = brush.model
    if brush.type == 'zone' then model = nil end
    local uid = GM_Editor.nextUid; GM_Editor.nextUid = uid + 1
    local tag = brush.carrier == 'vehicle' and 'транспорт-лут'
        or (brush.type == 'container' and 'контейнер' or (brush.profile or model or brush.type))
    local count = brush.count and math.max(1, math.floor(brush.count)) or 1
    if count > 1 then tag = ('%s ×%d'):format(brush.profile or tag, count) end
    if brush.wave and brush.wave > 0 then tag = ('%s ×%d [хв.%d]'):format(brush.profile or 'ped', count, brush.wave) end
    local obj = {
        type = brush.type or 'ped', carrier = brush.carrier, model = model, profile = brush.profile,
        lootTable = brush.lootTable, count = count, wave = brush.wave or 0,
        escortProfile = brush.escortProfile, escortCount = brush.escortCount,
        radius = brush.radius or (brush.type == 'zone' and 15.0 or nil),
        purpose = brush.purpose or (brush.type == 'zone' and 'hold' or nil),
        holdSeconds = brush.holdSeconds or (brush.type == 'zone' and 120 or nil),
        coords = { x = coords.x, y = coords.y, z = coords.z }, heading = heading or 0.0,
        label = ('%s · %s'):format(brush.type or 'ped', tag),
        ghost = spawnGhostEntity(model, coords, heading or 0.0),
    }
    GM_Editor.objects[uid] = obj
    return obj
end

-- ── Панель ↔ камера ──────────────────────────────────────────────────────────
local function openPanel()
    GM_Editor.panelOpen = true
    SetNuiFocus(true, true)
    SendNUIMessage({ type = 'gm:switchTab', tab = 'editor' })
    SendNUIMessage({ type = 'gm:show' })
end
local function closePanel()
    GM_Editor.panelOpen = false
    SetNuiFocus(false, false)
    SendNUIMessage({ type = 'gm:hide' })
end

-- ── Підказки й підписи ───────────────────────────────────────────────────────
local function drawHelp()
    BeginTextCommandDisplayText('STRING'); SetTextFont(4); SetTextScale(0.32, 0.32)
    SetTextColour(231, 237, 246, 220); SetTextCentre(true); SetTextOutline()
    local b = GM_Editor.brush
    local brushName = b and (b.profile or b.type) or 'нічого'
    if b and b.type == 'route' then
        AddTextComponentSubstringPlayerName(
            ('~b~WASD~s~ рух  ~g~ENTER~s~ додати точку маршруту (%d)  ~r~BACKSPACE~s~ прибрати останню  ~y~M~s~ палітра')
            :format(#GM_Editor.route.points))
    else
        AddTextComponentSubstringPlayerName(
            ('~b~WASD~s~ рух  ~b~Скрол~s~ дальність  ~b~Q/E~s~ поворот  ~g~ENTER~s~ поставити [%s]  ~b~ЛКМ~s~ вибрати  ~y~M~s~ палітра')
            :format(brushName))
    end
    EndTextCommandDisplayText(0.5, 0.94)
end

local function drawLabels()
    for _, o in pairs(GM_Editor.objects) do
        if o.ghost and DoesEntityExist(o.ghost) then
            local c = GetEntityCoords(o.ghost)
            local on, sx, sy = World3dToScreen2d(c.x, c.y, c.z + 1.2)
            if on then
                SetTextScale(0.28, 0.28); SetTextFont(4); SetTextCentre(true)
                SetTextColour(120, 220, 140, 210); SetTextOutline()
                BeginTextCommandDisplayText('STRING')
                AddTextComponentSubstringPlayerName(o.label or o.type)
                EndTextCommandDisplayText(sx, sy)
            end
        end
    end
end

-- Малювання зон (циліндр за purpose; яскравіше, якщо вибрана).
local ZCOL = { hold = { 90, 200, 120 }, reach = { 90, 160, 255 }, objective = { 230, 180, 60 } }
local function drawEditorZones()
    for uid, o in pairs(GM_Editor.objects) do
        if o.type == 'zone' then
            local col = ZCOL[o.purpose] or ZCOL.hold
            local a = (uid == GM_Editor.selected) and 160 or 90
            local r = o.radius or 15.0
            DrawMarker(1, o.coords.x, o.coords.y, o.coords.z - 1.0, 0,0,0, 0,0,0,
                r * 2.0, r * 2.0, 2.0, col[1], col[2], col[3], a, false, false, 2, false, nil, nil, false)
        end
    end
end

-- Малювання маршруту конвою (точки + лінія + номери).
local function drawRoute()
    local pts = GM_Editor.route.points
    for i, p in ipairs(pts) do
        DrawMarker(1, p.x, p.y, p.z - 0.9, 0,0,0, 0,0,0, 1.2,1.2,1.0, 70,130,220,160,
            false, false, 2, false, nil, nil, false)
        if i < #pts then
            local n = pts[i + 1]
            DrawLine(p.x, p.y, p.z, n.x, n.y, n.z, 70, 130, 220, 200)
        end
        local on, sx, sy = World3dToScreen2d(p.x, p.y, p.z + 0.5)
        if on then
            SetTextScale(0.3, 0.3); SetTextFont(4); SetTextCentre(true)
            SetTextColour(120, 180, 255, 220); SetTextOutline()
            BeginTextCommandDisplayText('STRING')
            AddTextComponentSubstringPlayerName(tostring(i))
            EndTextCommandDisplayText(sx, sy)
        end
    end
end

-- ── Головний цикл камери редактора ──────────────────────────────────────────
local function cameraLoop()
    local ped = PlayerPedId()
    local coords = GetEntityCoords(ped)
    local camCoord = coords + vector3(0.0, 0.0, 1.6)
    local yaw, pitch = GetEntityHeading(ped), 0.0
    GM_Editor.cam = CreateCamWithParams('DEFAULT_SCRIPTED_CAMERA',
        camCoord.x, camCoord.y, camCoord.z, 0.0, 0.0, yaw, 60.0, false, 0)
    SetCamActive(GM_Editor.cam, true)
    RenderScriptCams(true, false, 0, true, true)

    CreateThread(function()
        while GM_Editor.active do
            Wait(0)
            if GM_Editor.panelOpen then goto continue end

            drawHelp(); drawLabels(); drawRoute(); drawEditorZones()

            DisableControlAction(0, 1, true);  DisableControlAction(0, 2, true)
            DisableControlAction(0, 32, true); DisableControlAction(0, 33, true)
            DisableControlAction(0, 34, true); DisableControlAction(0, 35, true)
            DisableControlAction(0, 22, true); DisableControlAction(0, 36, true)
            DisableControlAction(0, 24, true); DisablePlayerFiring(PlayerId(), true)

            local mx = GetDisabledControlNormal(0, 1)
            local my = GetDisabledControlNormal(0, 2)
            yaw = yaw - mx * 4.0
            pitch = math.max(-85.0, math.min(85.0, pitch - my * 4.0))

            local rad = math.rad(yaw)
            local fwd = vector3(-math.sin(rad), math.cos(rad), 0.0)
            local right = vector3(math.cos(rad), math.sin(rad), 0.0)
            local sp = IsDisabledControlPressed(0, 21) and 0.35 or 0.14   -- Shift = швидше
            if IsDisabledControlPressed(0, 32) then camCoord = camCoord + fwd * sp end
            if IsDisabledControlPressed(0, 33) then camCoord = camCoord - fwd * sp end
            if IsDisabledControlPressed(0, 34) then camCoord = camCoord - right * sp end
            if IsDisabledControlPressed(0, 35) then camCoord = camCoord + right * sp end
            if IsDisabledControlPressed(0, 22) then camCoord = camCoord + vector3(0.0, 0.0, sp) end
            if IsDisabledControlPressed(0, 36) then camCoord = camCoord - vector3(0.0, 0.0, sp) end

            if IsDisabledControlJustPressed(0, 15) then GM_Editor.placeDist = math.min(25.0, GM_Editor.placeDist + 0.5) end
            if IsDisabledControlJustPressed(0, 16) then GM_Editor.placeDist = math.max(1.0, GM_Editor.placeDist - 0.5) end
            if IsControlPressed(0, 44) then GM_Editor.ghostHeading = GM_Editor.ghostHeading - 1.5 end -- Q
            if IsControlPressed(0, 38) then GM_Editor.ghostHeading = GM_Editor.ghostHeading + 1.5 end -- E

            SetCamCoord(GM_Editor.cam, camCoord.x, camCoord.y, camCoord.z)
            SetCamRot(GM_Editor.cam, pitch, 0.0, yaw, 2)

            -- Точка розстановки під прицілом камери + просадка на землю.
            local pr, yr = math.rad(pitch), math.rad(yaw)
            local dir = vector3(-math.sin(yr) * math.cos(pr), math.cos(yr) * math.cos(pr), math.sin(pr))
            local target = camCoord + dir * GM_Editor.placeDist
            local gz = probeGroundZ(target.x, target.y, math.max(target.z, camCoord.z) + 0.5, 0) or target.z
            local place = vector3(target.x, target.y, gz)

            -- маркер-приціл
            DrawMarker(27, place.x, place.y, place.z + 0.03, 0,0,0, 0,0,0, 0.9,0.9,0.9,
                90, 200, 120, 200, false, true, 2, false, nil, nil, false)

            if IsDisabledControlJustPressed(0, 24) then   -- ЛКМ — вибрати обʼєкт під прицілом
                setSelected(nearestObject(place, 3.5))
            elseif IsControlJustReleased(0, 191) then     -- ENTER — поставити / точку маршруту
                local b = GM_Editor.brush
                if b and b.type == 'route' then
                    local pts = GM_Editor.route.points
                    pts[#pts + 1] = { x = place.x, y = place.y, z = place.z }
                elseif b then
                    addObject(b, place, GM_Editor.ghostHeading)
                else
                    exports['N0mad-UI']:Notify({ type = 'error', message = 'Оберіть обʼєкт у палітрі (M) або клікніть по поставленому' })
                end
            elseif IsControlJustPressed(0, 194) then      -- BACKSPACE — прибрати останню точку маршруту
                local pts = GM_Editor.route.points
                if GM_Editor.brush and GM_Editor.brush.type == 'route' and #pts > 0 then
                    pts[#pts] = nil
                end
            elseif IsControlJustPressed(0, 244) then      -- M — палітра/інспектор
                openPanel()
            end

            ::continue::
        end

        RenderScriptCams(false, false, 0, true, true)
        if GM_Editor.cam then DestroyCam(GM_Editor.cam, false); GM_Editor.cam = nil end
    end)
end

-- ── Сесія ────────────────────────────────────────────────────────────────────
local function enterEditor(payload)
    if GM_Editor.active then return end
    GM_Editor.active = true
    GM_Editor.presetId = payload.presetId
    GM_Editor.objects = {}
    GM_Editor.nextUid = 1
    GM_Editor.brush = nil
    GM_Editor.panelOpen = false

    local ped = PlayerPedId()
    local c = GetEntityCoords(ped)
    GM_Editor.anchor = { x = c.x, y = c.y, z = c.z, h = GetEntityHeading(ped) }

    FreezeEntityPosition(ped, true)                       -- заморожений персонаж
    if GetResourceState(NT) == 'started' then
        pcall(function() exports[NT]:SetLocalHidden(true) end)
    end

    -- відтворити наявну розкладку привидами
    local lay = payload.layout or {}
    for _, p in ipairs(lay.peds or {}) do
        local w = localToWorld(GM_Editor.anchor, p.pos[1], p.pos[2], p.pos[3])
        addObject({ type = 'ped', model = p.model, profile = p.profile,
                    count = p.count, wave = p.wave }, w, p.h or 0.0)
    end
    for _, cc in ipairs(lay.containers or {}) do
        local w = localToWorld(GM_Editor.anchor, cc.pos[1], cc.pos[2], cc.pos[3])
        local carrier = cc.carrier or 'prop'
        local model = cc.model or (carrier == 'vehicle' and Config.Container.vehicleModel or Config.Container.defaultModel)
        addObject({ type = 'container', carrier = carrier, model = model, lootTable = cc.lootTable }, w, cc.h or 0.0)
    end
    for _, zz in ipairs(lay.zones or {}) do
        local w = localToWorld(GM_Editor.anchor, zz.pos[1], zz.pos[2], zz.pos[3])
        addObject({ type = 'zone', radius = zz.radius, purpose = zz.purpose, holdSeconds = zz.holdSeconds }, w, 0.0)
    end
    -- конвой + маршрут
    GM_Editor.route = { points = {} }
    if lay.convoy then
        local cv = lay.convoy
        local w = localToWorld(GM_Editor.anchor, cv.pos[1], cv.pos[2], cv.pos[3])
        local o = addObject({ type = 'convoy', carrier = 'vehicle',
            model = cv.model or Config.Convoy.carrierModel, lootTable = cv.lootTable,
            escortProfile = cv.escort and cv.escort.profile or 'gang',
            escortCount = cv.escort and cv.escort.count or 3 }, w, cv.h or 0.0)
    end
    if lay.route and lay.route.points then
        for _, p in ipairs(lay.route.points) do
            local w = localToWorld(GM_Editor.anchor, p[1], p[2], p[3])
            GM_Editor.route.points[#GM_Editor.route.points + 1] = { x = w.x, y = w.y, z = w.z }
        end
    end
    if lay.airdrop then
        local w = localToWorld(GM_Editor.anchor, lay.airdrop.pos[1], lay.airdrop.pos[2], lay.airdrop.pos[3])
        addObject({ type = 'airdrop', model = Config.Airdrop.crateModel, lootTable = lay.airdrop.lootTable }, w, 0.0)
    end
    if lay.heli then
        local hh = lay.heli
        local w = localToWorld(GM_Editor.anchor, hh.pos[1], hh.pos[2], hh.pos[3])
        addObject({ type = 'heli', model = hh.model or Config.Heli.model, lootTable = hh.lootTable,
            escortProfile = hh.escort and hh.escort.profile or 'merc',
            escortCount = hh.escort and hh.escort.count or 3 }, w, 0.0)
    end

    closePanel()                                          -- старт у режимі камери
    cameraLoop()
    exports['N0mad-UI']:Notify({ type = 'info', message = 'Редактор: M — палітра, ENTER — поставити' })
end

local function exitEditor()
    if not GM_Editor.active then return end
    GM_Editor.active = false
    GM_Editor.selected = nil
    clearGhosts()
    local ped = PlayerPedId()
    FreezeEntityPosition(ped, false)                      -- розморозити персонаж
    if GetResourceState(NT) == 'started' then
        pcall(function() exports[NT]:SetLocalHidden(false) end)
    end
    SetNuiFocus(false, false)
end

-- ── Серіалізація й збереження ────────────────────────────────────────────────
local function serializeLayout()
    local a = GM_Editor.anchor
    local peds, containers, zones, i, ci, zi = {}, {}, {}, 0, 0, 0
    local convoy, airdrop, heli = nil, nil, nil
    for _, o in pairs(GM_Editor.objects) do
        local l = worldToLocal(a, o.coords.x, o.coords.y, o.coords.z)
        if o.type == 'airdrop' then
            airdrop = { pos = { l.x, l.y, l.z }, lootTable = o.lootTable }
        elseif o.type == 'heli' then
            heli = { pos = { l.x, l.y, l.z }, model = o.model, lootTable = o.lootTable,
                     escort = { profile = o.escortProfile or 'merc', count = o.escortCount or 3 } }
        elseif o.type == 'zone' then
            zi = zi + 1
            zones[#zones + 1] = { id = 'z' .. zi, pos = { l.x, l.y, l.z },
                                  radius = o.radius or 15.0, purpose = o.purpose or 'hold',
                                  holdSeconds = o.holdSeconds or 120 }
        elseif o.type == 'convoy' then
            convoy = {
                model = o.model, lootTable = o.lootTable,
                escort = { profile = o.escortProfile or 'gang', count = o.escortCount or 3 },
                pos = { l.x, l.y, l.z }, h = o.heading or 0.0,
            }
        elseif o.type == 'ped' then
            i = i + 1
            peds[#peds + 1] = { id = 'p' .. i, model = o.model, profile = o.profile or 'soldier',
                                count = o.count or 1, spread = o.spread, arrival = o.arrival,
                                wave = o.wave or 0,
                                pos = { l.x, l.y, l.z }, h = o.heading or 0.0 }
        elseif o.type == 'container' then
            ci = ci + 1
            -- lootTable — назва з Config.Loot; nil → дефолтна. objective за замовч. true.
            containers[#containers + 1] = { id = 'c' .. ci, carrier = o.carrier or 'prop',
                                            model = o.model, lootTable = o.lootTable,
                                            objective = (o.objective ~= false),
                                            pos = { l.x, l.y, l.z }, h = o.heading or 0.0 }
        end
    end
    -- маршрут → локальні координати
    local route = nil
    if #GM_Editor.route.points > 0 then
        local pts = {}
        for _, p in ipairs(GM_Editor.route.points) do
            local l = worldToLocal(a, p.x, p.y, p.z)
            pts[#pts + 1] = { l.x, l.y, l.z }
        end
        route = { points = pts }
    end

    return { space = 'local', anchor = a, peds = peds, containers = containers,
             zones = zones, convoy = convoy, route = route, airdrop = airdrop, heli = heli }
end

-- ── NUI-колбеки ──────────────────────────────────────────────────────────────
RegisterNetEvent(EVT .. 'client:editor:enter', function(payload) enterEditor(payload) end)

RegisterNUICallback('gm:editor:enter', function(data, cb)
    SetNuiFocus(false, false)
    enterEditor({ presetId = data.presetId, layout = data.layout })
    cb({ ok = true })
end)

-- Обрано пензель у палітрі → закрити панель, повернутися до камери.
RegisterNUICallback('gm:editor:setBrush', function(data, cb)
    GM_Editor.brush = data
    GM_Editor.ghostHeading = 0.0
    closePanel()
    cb({ ok = true })
end)

-- ── Інспектор: дії над вибраним обʼєктом ─────────────────────────────────────
RegisterNUICallback('gm:editor:deleteSelected', function(_, cb)
    deleteSelected()
    cb({ ok = true })
end)

RegisterNUICallback('gm:editor:dupSelected', function(_, cb)
    local uid = GM_Editor.selected
    local o = uid and GM_Editor.objects[uid]
    if o then
        local c = { x = o.coords.x + 1.5, y = o.coords.y + 1.5, z = o.coords.z }
        addObject({ type = o.type, carrier = o.carrier, model = o.model,
                    profile = o.profile, lootTable = o.lootTable }, c, o.heading)
    end
    cb({ ok = true })
end)

-- Змінити поля вибраного (profile / lootTable / objective).
RegisterNUICallback('gm:editor:updateSelected', function(data, cb)
    local uid = GM_Editor.selected
    local o = uid and GM_Editor.objects[uid]
    if o and type(data) == 'table' then
        if data.profile ~= nil then o.profile = data.profile end
        if data.lootTable ~= nil then o.lootTable = data.lootTable end
        if data.objective ~= nil then o.objective = data.objective and true or false end
        if data.count ~= nil then o.count = math.max(1, math.floor(tonumber(data.count) or 1)) end
        if data.arrival ~= nil then o.arrival = data.arrival and 'vehicle' or nil end
        if data.wave ~= nil then o.wave = math.max(0, math.floor(tonumber(data.wave) or 0)) end
        if data.escortProfile ~= nil then o.escortProfile = data.escortProfile end
        if data.escortCount ~= nil then o.escortCount = math.max(0, math.floor(tonumber(data.escortCount) or 0)) end
        if data.radius ~= nil then o.radius = math.max(2.0, tonumber(data.radius) or 15.0) end
        if data.purpose ~= nil then o.purpose = data.purpose end
        if data.holdSeconds ~= nil then o.holdSeconds = math.max(5, math.floor(tonumber(data.holdSeconds) or 120)) end
        -- оновити підпис
        local tag
        if o.carrier == 'vehicle' then tag = 'транспорт-лут'
        elseif o.type == 'container' then tag = 'контейнер'
        else tag = (o.count and o.count > 1) and ('%s ×%d'):format(o.profile or 'ped', o.count) or (o.profile or o.model or o.type) end
        o.label = ('%s · %s'):format(o.type, tag)
        sendSelection()
    end
    cb({ ok = true })
end)

RegisterNUICallback('gm:editor:save', function(_, cb)
    local res = lib.callback.await(EVT .. 'admin:savePreset', false,
        { id = GM_Editor.presetId, layout = serializeLayout() })
    exports['N0mad-UI']:Notify({ type = res and res.ok and 'success' or 'error',
        message = res and res.ok and 'Місію збережено' or 'Помилка збереження' })
    cb(res or { ok = false })
end)

RegisterNUICallback('gm:editor:exit', function(_, cb)
    exitEditor()
    cb({ ok = true })
end)

AddEventHandler('onResourceStop', function(res)
    if res == GetCurrentResourceName() then exitEditor() end
end)
