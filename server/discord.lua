-- N0mad-GunMission — логування подій у Discord через вебхук. Увімкнення й URL —
-- у Config.Discord (редагується через вкладку «Баланс» → БД). Надсилає embed на
-- старті/завершенні місій і адмін-діях.

GM = GM or {}

local function enabled()
    return Config.Discord and Config.Discord.enabled and Config.Discord.webhook ~= ''
end

-- Надіслати один embed.
function GM.DiscordSend(embed)
    if not enabled() then return end
    embed.timestamp = embed.timestamp or os.date('!%Y-%m-%dT%H:%M:%SZ')
    local body = json.encode({
        username   = Config.Discord.botName or 'GunMission',
        avatar_url = (Config.Discord.avatar and Config.Discord.avatar ~= '') and Config.Discord.avatar or nil,
        embeds     = { embed },
    })
    PerformHttpRequest(Config.Discord.webhook, function() end, 'POST', body,
        { ['Content-Type'] = 'application/json' })
end

-- Імена онлайн-учасників (для полів embed).
local function participantSummary(run)
    local names, cops = {}, 0
    for _, p in pairs(run.participants or {}) do
        if p.kind == 'state' then cops = cops + 1 end
        if p.src and GetPlayerName(p.src) then
            names[#names + 1] = GetPlayerName(p.src)
        end
    end
    return names, cops
end

-- ── Події ────────────────────────────────────────────────────────────────────
function GM.DiscordRunStart(run, mode)
    if not (Config.Discord and Config.Discord.events.runStart) then return end
    GM.DiscordSend({
        title = '▶ Місію розпочато',
        color = Config.Discord.colors.start,
        fields = {
            { name = 'Місія',   value = tostring(run.preset and run.preset.name or run.presetKey), inline = true },
            { name = 'Тір',     value = tostring(run.preset and run.preset.tier or '?'), inline = true },
            { name = 'Тип',     value = run.kind == 'world' and 'подія' or 'фракційна', inline = true },
            { name = 'Запуск',  value = tostring(mode or '?'), inline = true },
            { name = 'Власник', value = tostring(run.ownerKey or 'нічия'), inline = true },
        },
    })
end

local OUTCOME_ICON = { success = '✅', failed = '❌', timeout = '⏱', aborted = '⛔', cancelled = '🚫' }

function GM.DiscordRunEnd(run, outcome)
    if not (Config.Discord and Config.Discord.events.runEnd) then return end
    local names, cops = participantSummary(run)
    local color = Config.Discord.colors[outcome] or Config.Discord.colors.aborted
    if run.outcomeActor == 'police' then color = Config.Discord.colors.police end
    local dur = (run.timers and run.startedAt) and '' or ''
    GM.DiscordSend({
        title = ('%s Місію завершено — %s'):format(OUTCOME_ICON[outcome] or '•', outcome),
        color = color,
        fields = {
            { name = 'Місія',     value = tostring(run.preset and run.preset.name or run.presetKey), inline = true },
            { name = 'Результат', value = tostring(outcome), inline = true },
            { name = 'Кому',      value = tostring(run.outcomeActor or '—'), inline = true },
            { name = 'Виплата',   value = tostring(run.rewardPaid or 0), inline = true },
            { name = 'Копів',     value = tostring(cops), inline = true },
            { name = ('Учасники (%d)'):format(#names),
              value = #names > 0 and table.concat(names, ', '):sub(1, 1000) or '—' },
        },
    })
end

function GM.DiscordAdmin(action, run, byName)
    if not (Config.Discord and Config.Discord.events.adminAction) then return end
    GM.DiscordSend({
        title = '🛠 Адмін-дія: ' .. tostring(action),
        color = Config.Discord.colors.aborted,
        fields = {
            { name = 'Місія', value = tostring(run and (run.preset and run.preset.name or run.presetKey) or '—'), inline = true },
            { name = 'Адмін', value = tostring(byName or '?'), inline = true },
        },
    })
end
