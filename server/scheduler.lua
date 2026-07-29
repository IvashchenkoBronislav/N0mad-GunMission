-- N0mad-GunMission — планувальник world-подій (§3.8 TECH). Раз на тік перебирає
-- пресети з start_auto=1 і за розкладом (інтервал/вікна часу/онлайн/ліміти)
-- запускає їх на випадковій точці пулу. next_at персиститься — рестарт не скидає
-- розклад і не викликає залпу подій одразу після старту.

GM = GM or {}
local EVT = 'N0mad-GunMission:'

function GM.OnlineCount() return #GetPlayers() end

function GM.ActiveCount(presetId)
    local n = 0
    for _, r in pairs(GM.runs) do if r.presetId == presetId then n = n + 1 end end
    return n
end

function GM.TotalActive()
    local n = 0
    for _ in pairs(GM.runs) do n = n + 1 end
    return n
end

-- Вікна часу (реальний годинник). Формат: [{from="18:00", to="23:59"}].
local function parseHM(s)
    local h, m = tostring(s or ''):match('(%d+):(%d+)')
    if not h then return 0 end
    return tonumber(h) * 60 + tonumber(m)
end

local function inWindow(preset, now)
    local w = preset.sched_windows
    if not w or #w == 0 then return true end
    local t = tonumber(os.date('%H', now)) * 60 + tonumber(os.date('%M', now))
    for _, win in ipairs(w) do
        local a, b = parseHM(win.from or '00:00'), parseHM(win.to or '23:59')
        if a <= b then
            if t >= a and t <= b then return true end
        else   -- нічне вікно через північ
            if t >= a or t <= b then return true end
        end
    end
    return false
end

local function persistNextAt(preset)
    local id = preset.id
    local at = preset.next_at
    CreateThread(function()
        MySQL.update.await('UPDATE gm_presets SET next_at = ? WHERE id = ?', { at, id })
    end)
end

-- Стартовий розкид: не палити події одразу після старту ресурсу.
AddEventHandler('onResourceStart', function(res)
    if res ~= GetCurrentResourceName() then return end
    CreateThread(function()
        GMWaitReady()
        while not GMSettingsReady do Wait(50) end
        local now = os.time()
        for _, p in pairs(GM.presets) do
            if p.start_auto == 1 then
                if not p.next_at or p.next_at < now then
                    p.next_at = now + Config.Scheduler.warmupS + math.random(0, 60)
                    persistNextAt(p)
                end
            end
        end
    end)
end)

-- ── Головний тік планувальника ───────────────────────────────────────────────
CreateThread(function()
    while true do
        Wait(Config.Scheduler.tickMs)
        if GMSettingsReady then
            local now = os.time()
            local online = GM.OnlineCount()
            for id, p in pairs(GM.presets) do
                if p.enabled == 1 and p.start_auto == 1
                    and now >= (p.next_at or 0)
                    and online >= (p.min_online or 0)
                    and GM.ActiveCount(id) < (p.max_concurrent or 1)
                    and GM.TotalActive() < Config.Scheduler.maxTotal
                    and inWindow(p, now) then

                    local loc = GM.PickLocation and GM.PickLocation(p) or nil
                    local anchor = loc and { x = loc.x, y = loc.y, z = loc.z, h = loc.heading } or nil

                    local runId = GM.StartRun(id, { startMode = 'auto', anchor = anchor })
                    if runId then
                        p.next_at = now + math.random(p.sched_min_s or 3600, p.sched_max_s or 7200)
                        if Config.Debug then print(('[GunMission] авто-старт %s'):format(p.preset_key)) end
                    else
                        -- немає локації/зайнято — повторити скоро
                        p.next_at = now + (Config.Scheduler.retryS or 120)
                    end
                    persistNextAt(p)
                end
            end
        end
    end
end)
