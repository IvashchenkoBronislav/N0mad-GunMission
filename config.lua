Config = {}

Config.Debug = true
Config.Framework = 'auto'            -- 'esx' | 'qb' | 'ox' | 'auto'

-- ── Адмін-права ─────────────────────────────────────────────────────────────
Config.Admin = {
    acePerm = 'gunmission.admin',
    groups  = { 'admin', 'superadmin' },   -- ESX groups fallback
    command = 'gm_admin',
}

-- ── Шар «актор» (§4): уніфікація ESX-джобів і NameTeam-фракцій ───────────────
Config.Actor = {
    -- Пріоритет джерел, якщо гравець має обидві належності (для дефолтного вибору).
    priority = { 'nt', 'esx' },
    cacheMs  = 5000,                 -- TTL кешу акторів гравця
    bossRank = 999,                  -- умовний ранг «боса» — проходить будь-який min_grade

    -- Нормалізація ESX job.type → kind актора.
    esxKindMap = {
        police = 'state', leo = 'state', ems = 'state', gov = 'state',
        gang = 'crime', mafia = 'crime',
        civ = 'civ', default = 'civ',
    },
    -- Поіменні винятки (важливіше за type).
    esxKindOverride = {
        sheriff = 'state', ballas = 'crime', vagos = 'crime', mechanic = 'civ',
    },
    -- Грейд, з якого ESX-гравець вважається «босом» (для доступу «лише бос»).
    -- nil → береться максимальний грейд джоба.
    esxBossGrade = {},

    -- ESX society-рахунок за джобом (для виплати у скарбничку). nil → 'society_<job>'.
    societyName = {},
    -- Джоби, у яких взагалі є society-рахунок (інакше org-частина йде гравцям).
    hasSociety = { police = true, sheriff = true, mechanic = true, ambulance = true },
}

-- ── Dispatch (§13, рішення Р-10): одна умовна GM.FireDispatch → адаптер ──────
Config.Dispatch = {
    enabled  = true,
    provider = 'native',             -- 'native' | 'n0mad-pd' | 'ps-dispatch' | 'cd_dispatch' | 'custom'
    onTest   = false,                -- слати dispatch у тест-прогонах
    -- Кому шле вбудований адаптер 'native': актори з цим kind (поліція/держ).
    nativeAudienceKind = 'state',
    alertDelayS = 90,                -- фора крайму до першого алерту (§13)
}

-- ── Рантайм місій (§6, §7 TECH) ─────────────────────────────────────────────
Config.Runtime = {
    tickMs            = 500,          -- головний тік рушія при активних ранах
    idleTickMs        = 2000,         -- коли активних ранів нема
    maxConcurrentRuns = 4,            -- усього по серверу
    maxNpcPerRun      = 24,
    maxNpcTotal       = 60,
    scopeRadius       = 180.0,        -- «гравець у зоні»
    cullingRadius     = 500.0,        -- для рухомих сутностей (конвой/гелі)
    abandonS          = 180,          -- нікого в зоні → провал/таймаут
    dormantGrace      = 300,          -- макс. сумарна пауза
    failCooldownPct   = 50,           -- кулдаун після провалу — частка від повного
    armedAckMs        = 15000,        -- очікування ack розкладки від диригента
    beatMs            = 2000,         -- хартбіт диригента
    beatMissToMigrate = 2,            -- скільки пропущених бітів → міграція
    mainShare         = 0.7,          -- частка нагороди за термінальну дію (§3.6 TECH)
    minShare          = 0.10,         -- поріг внеску для участі в розподілі
}

-- ── Планувальник світових подій (§7 TECH) ───────────────────────────────────
Config.Scheduler = {
    tickMs            = 15000,
    maxTotal          = 3,            -- одночасних світових подій
    warmupS           = 90,           -- не стартувати одразу після старту ресурсу
    retryS            = 120,          -- пул локацій зайнятий → повторити через
    minSpawnDist      = 250.0,        -- не ближче до гравця
    maxSpawnDist      = 1200.0,       -- і не далі
    minRunSeparation  = 300.0,        -- між активними ранами
}

-- ── Редактор на місці (§14, §6 TECH) ────────────────────────────────────────
Config.Editor = {
    gizmo         = true,            -- нативне DrawGizmo (фолбек — клавіші), R8
    ghostAlpha    = 180,
    testInvincible = true,           -- адмін невразливий у тест-прогоні
    placeRepeatMs = 400,             -- серійна розстановка при затиснутому «поставити»
    undoDepth     = 50,
    -- Whitelist моделей педів для розкладки (порожньо = будь-яка валідна ped-модель).
    pedModelWhitelist = {},
}

-- ── Безпека / анти-абуз (§8 TECH, §9 GAMEPLAY) ──────────────────────────────
Config.Security = {
    maxKillDist    = 150.0,          -- макс. дистанція заявки «я вбив»
    maxDpsPerTick  = 400,            -- стеля заявленої шкоди за тік
    actorDailyCap  = 150000,         -- стеля виплат у скарбничку на добу
    playerDailyCap = 90000,          -- стеля особистих виплат на добу
    rate = {                         -- токен-бакет net-подій (на source)
        npcDown   = 10,              -- /с
        damage    = 2,
        objective = 2,
        start     = 0.1,             -- 1 на 10 с
    },
}

-- ── Тіри місій — база нагороди й тривалості (§8 GAMEPLAY) ────────────────────
-- Стартові числа −25% від таблиці §8.3 (рішення ліда §12): піднімати по замірах.
Config.Tiers = {
    T1 = { personalBase = 3750,  factionBase = 7500,  durationS = 720,  cooldownFaction = 25 },
    T2 = { personalBase = 8250,  factionBase = 22500, durationS = 1320, cooldownFaction = 40 },
    T3 = { personalBase = 16500, factionBase = 52500, durationS = 2100, cooldownFaction = 75 },
}

-- ── Контейнери (лут через ox_inventory) ────────────────────────────────────
-- КОЖЕН контейнер місії — окремий ephemeral-стеш 'gm_stash_<runId>_<cid>':
-- реєструється на спавні, наповнюється лутом, чиститься на завершенні (анти-дюп).
-- ── Лут-таблиці (випадкова генерація) ───────────────────────────────────────
-- Два режими (можна поєднувати в одній таблиці):
--   items = {...} — ГАРАНТОВАНИЙ список: кожен рядок кидається окремо за chance%.
--   pool + rolls — ЗВАЖЕНИЙ ПУЛ: робимо N кидків (rolls.min..max), кожен кидок
--   обирає один предмет із пулу за вагою (weight), кількість — random(min..max).
-- ⚠️ Назви предметів (item) — приклади; замінити на реальні з ox_inventory сервера.
Config.Loot = {
    defaultTable = 'standard',
    tables = {
        standard = {
            label = 'Стандарт',
            rolls = { min = 2, max = 4 },
            pool = {
                { item = 'money',          min = 300, max = 900,  weight = 35 },
                { item = 'black_money',    min = 500, max = 1500, weight = 25 },
                { item = 'bandage',        min = 1,   max = 3,    weight = 15 },
                { item = 'weapon_pistol',  min = 1,   max = 1,    weight = 8  },
                { item = 'goldbar',        min = 1,   max = 2,    weight = 5  },
            },
        },
        weapons = {
            label = 'Зброя',
            rolls = { min = 1, max = 3 },
            pool = {
                { item = 'weapon_pistol',       min = 1,  max = 1,  weight = 30 },
                { item = 'weapon_smg',          min = 1,  max = 1,  weight = 15 },
                { item = 'weapon_assaultrifle', min = 1,  max = 1,  weight = 6  },
                { item = 'ammo-9',              min = 30, max = 90, weight = 40 },
            },
        },
        rich = {
            label = 'Цінне',
            items = {   -- гарантований стиль
                { item = 'money',      min = 2000, max = 5000, chance = 100 },
                { item = 'goldbar',    min = 2,    max = 5,    chance = 80  },
                { item = 'rolex',      min = 1,    max = 2,    chance = 40  },
                { item = 'weapon_smg', min = 1,    max = 1,    chance = 20  },
            },
        },
    },
}

-- Носій луту — проп (ящик) АБО транспорт (багажник). Той самий стеш-механізм.
Config.Container = {
    defaultModel  = 'prop_mil_crate_01',  -- модель пропа-контейнера
    vehicleModel  = 'speedo',             -- модель транспорту-носія за замовч.
    defaultSlots  = 20,
    defaultWeight = 100000,               -- грам
    target        = { label = 'Обшукати контейнер', icon = 'fa-solid fa-box-open', distance = 2.0 },
    vehicleTarget = { label = 'Обшукати багажник',   icon = 'fa-solid fa-car',      distance = 3.0 },
    openDistance     = 3.5,               -- серверна перевірка дистанції відкриття
    clearOnEnd       = true,              -- чистити вміст на завершенні місії
    objectiveDefault = true,              -- контейнер за замовч. — ЦІЛЬ місії (забрати лут)
}

-- ── Конвой (рухома world-подія: носій із вантажем + охорона їдуть маршрутом) ─
Config.Convoy = {
    carrierModel   = 'stockade',      -- інкасаторка-носій вантажу
    escortProfile  = 'gang',          -- бойовий профіль охорони
    escortCount    = 3,               -- бійців у носії (drivebys), + водій
    driveSpeed     = 14.0,            -- м/с
    driveStyle     = 786603,          -- нормальний стиль (об'їзд)
    waypointDist   = 20.0,            -- перехід до наступної точки маршруту
    lootSpeedMax   = 2.5,             -- багажник відкривається лише коли швидкість < цього
    stopOnDriverDead = true,          -- носій зупиняється, коли водій убитий
}

-- ── Аірдроп (ящик падає з неба — детермінований спуск, без фізики) ──────────
Config.Airdrop = {
    crateModel  = 'prop_mil_crate_01',
    height      = 150.0,             -- звідки починає спуск (над точкою)
    fallSpeed   = 12.0,              -- м/с спуску
    lootTable   = 'rich',           -- дефолтна таблиця вантажу
    smokeColor  = { 200, 60, 60 },  -- колір диму-маяка (візуал клієнта)
}

-- ── Гелікоптер (прилітає, сідає, вивантажує охорону; вікно 90 с) ────────────
Config.Heli = {
    model         = 'frogger',
    approachHeight = 40.0,           -- висота підльоту над майданчиком
    offsetDist    = 220.0,           -- звідки прилітає
    escortProfile = 'merc',
    escortCount   = 3,
    groundWindowS = 90,              -- скільки стоїть на землі, поки не забрали
    lootTable     = 'rich',
    landTimeoutS  = 25,              -- таймаут на посадку → примусова посадка (R9)
}

-- ── Прибуття на транспорті (варіант спавну «під'їжджає машинка») ────────────
-- Група спавниться в авто на відстані від точки висадки й під'їжджає; біля
-- точки бійці висаджуються й вступають у бій. Веде диригент (§4.3).
Config.Arrival = {
    vehicleModel  = 'baller2',        -- модель авто-підкріплення за замовч.
    offsetDist    = 90.0,             -- звідки під'їжджає (м від точки висадки)
    driveSpeed    = 20.0,             -- м/с
    driveStyle    = 786603,           -- нормальний стиль водіння (об'їзд перешкод)
    disembarkDist = 20.0,             -- на якій відстані до точки висаджуються
    maxSeats      = 4,                -- скільки бійців в одному авто (решта — пішки на точці)
}

-- ── Бойові профілі — 7 канонічних (§11, K-1). Реалізація — shared/combat.lua ─
-- Тут лише перемикач; числа й нативи — у combat.lua, щоб редактор бачив список.
Config.CombatDefaultProfile = 'soldier'

-- ── Discord-вебхуки (логування подій у канал) ──────────────────────────────
-- Увімкнути: задати webhook і enabled=true (можна через вкладку «Баланс» у БД).
Config.Discord = {
    enabled = true,
    -- ⚠️ СЕКРЕТ. Тримати репозиторій приватним; краще перенести в БД (вкладка
    -- «Баланс»), а тут лишити ''. При витоку — видалити вебхук у Discord.
    webhook = 'https://discord.com/api/webhooks/1530265700021567600/1BHdrOOWVwmD9naaCjG2TW3FGNFrMXDQB7g7FGF_Ht_Bgx-NmuWmfDXFjTblNA444DkZ',
    botName = 'GunMission',
    avatar  = '',
    events  = { runStart = true, runEnd = true, adminAction = true },
    colors  = { start = 3447003, success = 3066993, failed = 15158332,
                aborted = 9807270, police = 3447003 },
}

-- ── PvPvE: поліція зриває крайм-місії (§10 GAMEPLAY, рішення Р-4) ────────────
Config.Pvpve = {
    wantedOnSuccess = true,   -- розшук на крайм-учасників після успіху (§10.6)
    wantedMinutes   = 15,
    wantedLevel     = 2,
    -- Розшук лише БЕЗ маски (у масці — не впізнали). Маска = компонент 1;
    -- «без маски» — коли drawable компонента 1 у списку maskNone.
    wantedRequiresNoMask = true,
    maskComponent   = 1,
    maskNone        = { 0 },   -- drawable-и, що вважаються «без маски» (0 — базове обличчя)
    -- Виплата копам за зрив (крайм провалив за наявності копів у зоні, §8.7).
    policeReward = {
        T1 = { personal = 2500, society = 6000 },
        T2 = { personal = 5000, society = 18000 },
        T3 = { personal = 9000, society = 42000 },
    },
}

-- ── Хвилі (наростаючі атаки для оборони, §2.3 GAMEPLAY) ─────────────────────
-- Ворог має поле wave: 0 = початкова оборона (спавн одразу), 1..N = хвилі.
-- Наступна хвиля приходить, коли попередню зачищено + затримка.
Config.Waves = {
    delayS   = 20,      -- пауза між хвилями (передих на аптечки/перезарядку)
    announce = true,    -- нотифікація «Хвиля N»
}

-- ── Масштабування ворогів під к-сть гравців (§6.1 GAMEPLAY) ─────────────────
-- Множник СУБЛІНІЙНИЙ: велика група відчуває свою силу, але виплата на голову
-- не росте (баланс тримається економікою, не к-стю ворогів).
Config.Scaling = {
    enabled = true,
    byPlayers = {          -- к-сть учасників у зоні → множник к-сті ворогів
        [1] = 0.60, [2] = 0.60, [3] = 0.80, [4] = 1.00,
        [5] = 1.15, [6] = 1.30, [7] = 1.45, [8] = 1.55, [10] = 1.80,
    },
    maxMult = 1.80,
    spreadDefault = 3.0,   -- радіус розкиду педів у групі (м), якщо не задано
}
