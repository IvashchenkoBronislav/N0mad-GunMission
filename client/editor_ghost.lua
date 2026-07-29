-- N0mad-GunMission — інструмент розстановки з привидом (§6 TECH, рішення K-4).
-- Адаптовано з N0mad-VehicleShop/client/admin_ghost.lua: та сама усталена схема
-- керування (WASD рух, Space/Ctrl вгору/вниз, мишка огляд, скрол дистанція,
-- Q/E поворот, ENTER підтвердити, BACKSPACE скасувати). Узагальнено під ped/
-- vehicle/prop; результат повертає через callback GM.GhostResult(ok, coords, extra).

local GhostActive = false

local function loadGhostModel(modelName, kind)
    if type(modelName) ~= 'string' or modelName == '' then return nil end
    local hash = joaat(modelName)
    if not IsModelInCdimage(hash) then return nil end
    if kind == 'vehicle' and not IsModelAVehicle(hash) then return nil end
    if kind == 'ped' and not IsModelAPed(hash) then return nil end
    RequestModel(hash)
    local timeout = GetGameTimer() + 5000
    while not HasModelLoaded(hash) do
        Wait(10)
        if GetGameTimer() > timeout then return nil end
    end
    return hash
end

-- Проба землі шейптестом (працює і в інтерʼєрах, на відміну від GetGroundZFor).
local function probeGroundZ(x, y, fromZ, ignoreEntity)
    RequestCollisionAtCoord(x, y, fromZ)
    local ray = StartExpensiveSynchronousShapeTestLosProbe(
        x, y, fromZ, x, y, fromZ - 100.0, 17, ignoreEntity or 0, 4)
    local _, hit, hitPos = GetShapeTestResult(ray)
    if hit == 1 then return hitPos.z end
    local found, gz = GetGroundZFor_3dCoord(x, y, fromZ, false)
    if found then return gz end
    return nil
end

local function drawGhostHelp()
    BeginTextCommandDisplayText('STRING')
    SetTextFont(4); SetTextScale(0.32, 0.32)
    SetTextColour(231, 237, 246, 220); SetTextCentre(true); SetTextOutline()
    AddTextComponentSubstringPlayerName(
        '~b~WASD~s~ рух  ~b~Space/Ctrl~s~ висота  ~b~Мишка~s~ огляд  ~b~Скрол~s~ дистанція  ~b~Q/E~s~ поворот  ~g~ENTER~s~ поставити  ~r~BACKSPACE~s~ скасувати')
    EndTextCommandDisplayText(0.5, 0.93)
end

-- data = { kind='ped'|'vehicle'|'prop'|'none', model?, extra? }
local function startGhostPlacement(data)
    if GhostActive then return end
    GhostActive = true

    local kind = tostring(data.kind or 'none')
    local wantsEntity = (kind == 'ped' or kind == 'vehicle' or kind == 'prop')
    local extra = data.extra

    local ped = PlayerPedId()
    local startCoords = GetEntityCoords(ped)
    local startHeading = GetEntityHeading(ped)

    FreezeEntityPosition(ped, true)

    local ghost, ghostZOffset = nil, 0.0
    if wantsEntity then
        local hash = loadGhostModel(data.model, kind)
        if hash then
            if kind == 'vehicle' then
                ghost = CreateVehicle(hash, startCoords.x, startCoords.y, startCoords.z, startHeading, false, false)
            elseif kind == 'ped' then
                ghost = CreatePed(4, hash, startCoords.x, startCoords.y, startCoords.z, startHeading, false, false)
            else
                ghost = CreateObject(hash, startCoords.x, startCoords.y, startCoords.z, false, false, false)
            end
            local minDim = GetModelDimensions(hash)
            ghostZOffset = -(minDim and minDim.z or 0.0)
            SetEntityAsMissionEntity(ghost, true, true)
            SetEntityAlpha(ghost, Config.Editor.ghostAlpha, false)
            SetEntityCollision(ghost, false, false)
            FreezeEntityPosition(ghost, true)
            SetEntityInvincible(ghost, true)
            SetModelAsNoLongerNeeded(hash)
        end
    end

    local camCoord = startCoords + vector3(0.0, 0.0, 1.6)
    local cam = CreateCamWithParams('DEFAULT_SCRIPTED_CAMERA', camCoord.x, camCoord.y, camCoord.z, 0.0, 0.0, startHeading, 60.0, false, 0)
    SetCamActive(cam, true)
    RenderScriptCams(true, false, 0, true, true)

    local yaw, pitch, distance, ghostHeading = startHeading, 0.0, 3.0, startHeading
    local confirmed, resultCoords, lastGroundZ = false, nil, nil

    while GhostActive do
        Wait(0)
        drawGhostHelp()

        DisableControlAction(0, 1, true);  DisableControlAction(0, 2, true)
        DisableControlAction(0, 32, true); DisableControlAction(0, 33, true)
        DisableControlAction(0, 34, true); DisableControlAction(0, 35, true)
        DisableControlAction(0, 22, true); DisableControlAction(0, 36, true)
        DisablePlayerFiring(PlayerId(), true)

        local mx = GetDisabledControlNormal(0, 1)
        local my = GetDisabledControlNormal(0, 2)
        yaw = yaw - mx * 4.0
        pitch = math.max(-85.0, math.min(85.0, pitch - my * 4.0))

        local rad = math.rad(yaw)
        local forward = vector3(-math.sin(rad), math.cos(rad), 0.0)
        local right = vector3(math.cos(rad), math.sin(rad), 0.0)
        local sp = 0.12

        if IsDisabledControlPressed(0, 32) then camCoord = camCoord + forward * sp end
        if IsDisabledControlPressed(0, 33) then camCoord = camCoord - forward * sp end
        if IsDisabledControlPressed(0, 34) then camCoord = camCoord - right * sp end
        if IsDisabledControlPressed(0, 35) then camCoord = camCoord + right * sp end
        if IsDisabledControlPressed(0, 22) then camCoord = camCoord + vector3(0.0, 0.0, sp) end
        if IsDisabledControlPressed(0, 36) then camCoord = camCoord - vector3(0.0, 0.0, sp) end

        if IsDisabledControlJustPressed(0, 15) then distance = math.min(15.0, distance + 0.5) end
        if IsDisabledControlJustPressed(0, 16) then distance = math.max(1.0, distance - 0.5) end
        if IsControlPressed(0, 44) then ghostHeading = ghostHeading - 1.5 end  -- Q
        if IsControlPressed(0, 38) then ghostHeading = ghostHeading + 1.5 end  -- E

        SetCamCoord(cam, camCoord.x, camCoord.y, camCoord.z)
        SetCamRot(cam, pitch, 0.0, yaw, 2)

        local pr, yr = math.rad(pitch), math.rad(yaw)
        local dir = vector3(-math.sin(yr) * math.cos(pr), math.cos(yr) * math.cos(pr), math.sin(pr))
        local ghostPos = camCoord + dir * distance

        local probeFrom = math.max(ghostPos.z, camCoord.z) + 0.5
        local gz = probeGroundZ(ghostPos.x, ghostPos.y, probeFrom, ghost)
        if gz then lastGroundZ = gz end
        local groundZ = gz or lastGroundZ or ghostPos.z
        ghostPos = vector3(ghostPos.x, ghostPos.y, groundZ + ghostZOffset)

        if ghost then
            SetEntityCoordsNoOffset(ghost, ghostPos.x, ghostPos.y, ghostPos.z, false, false, false)
            SetEntityHeading(ghost, ghostHeading)
        else
            DrawMarker(27, ghostPos.x, ghostPos.y, ghostPos.z + 0.03, 0,0,0, 0,0,0,
                1.0, 1.0, 1.0, 123, 92, 255, 200, false, true, 2, false, nil, nil, false)
        end

        if IsControlJustReleased(0, 191) then           -- ENTER
            confirmed = true
            resultCoords = { x = ghostPos.x, y = ghostPos.y, z = ghostPos.z, heading = ghostHeading }
            GhostActive = false
        elseif IsControlJustPressed(0, 200) then         -- BACKSPACE
            GhostActive = false
        end
    end

    RenderScriptCams(false, false, 0, true, true)
    DestroyCam(cam, false)
    if ghost and DoesEntityExist(ghost) then DeleteEntity(ghost) end
    DisablePlayerFiring(PlayerId(), false)
    FreezeEntityPosition(ped, false)

    if GM_Editor and GM_Editor.OnGhostResult then
        GM_Editor.OnGhostResult(confirmed, resultCoords, extra)
    end
end

-- Публічний вхід для editor.lua.
GM_Ghost = {}
function GM_Ghost.Place(data)
    CreateThread(function() startGhostPlacement(data) end)
end
function GM_Ghost.Active() return GhostActive end
