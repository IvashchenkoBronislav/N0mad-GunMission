# N0mad-GunMission — Технічний дизайн (рушій, дані, рантайм, NPC)

Ресурс екшен-завдань для фракцій + відкритих світових подій.
**Ключовий інваріант: місія — це дані, а не код.** Один рушій, одна модель даних,
один редактор. Фракційна місія й світова подія — це **два `preset_kind` однієї
сутності**, а не дві гілки логіки (див. §2.6).

Стек і конвенції — як у решті N0mad: ESX Legacy (`es_extended` 1.13.5) + `oxmysql`,
власний React+Vite NUI у `dist/`, `ox_lib` тільки як `lib.callback`/хелпери,
взаємодія — `ox_target`, нотифікації — тільки `exports['N0mad-UI']:Notify`,
уся авторитетність — на сервері.

Оточення, звірене по коду: `sv_enforceGameBuild 3570`, OneSync (Infinity),
`esx_addonaccount` встановлено, `N0mad-Bank` дає `AddOrgMoney/RemoveOrgMoney/GetOrgBalance`,
`N0mad-NameTeam` дає публічний API фракцій (`server/faction.lua:641-694`),
`N0mad-PD` має систему викликів MDT (`server/50_calls.lua`), але **без exports** (§7.4).

---

## 1. Шар «актор» — уніфікація ESX-джобів і NameTeam-фракцій

### 1.1 Проблема

Два незалежні світи належності:

| | ESX job | NameTeam faction |
|---|---|---|
| Ідентифікатор | `job.name` (рядок, `police`) | `groupId` (int, `42`) |
| Грейд | `job.grade` (int 0..N, глобально впорядкований) | `gradeId` (глобальний AUTO_INCREMENT) + `rank` (int, локальний для фракції) |
| «Бос» | найвищий грейд за домовленістю | явне поле `fac.boss == staticId`, `role='boss'` |
| Тип | `ESX.Jobs[name].type` (`civ`/`police`/`gang`/…) | `kind` (`crime`/`state`) |
| Каса | `esx_addonaccount` `society_<job>` | `RewardFaction(groupId)` → `N0mad-Bank` org-рахунок |
| Онлайн-склад | `ESX.GetExtendedPlayers('job', name)` | `GetFactionMembers(groupId)` |

Гравець може мати **обидві** належності одночасно (працює механіком і полягає у
крайм-«Сім'ї»). Отже актор — не одиничне значення, а **множина**.

### 1.2 Формат актора

```lua
---@class Actor
Actor = {
  src    = 'esx' | 'nt',      -- джерело належності
  id     = 'police' | 42,     -- job.name | NameTeam groupId
  key    = 'esx:police' | 'nt:42',  -- канонічний рядок, що йде в SQL/JSON
  kind   = 'state' | 'crime' | 'civ',  -- нормалізований тип
  grade  = 0,                 -- числовий ранг, ЄДИНА шкала (див. 1.4)
  gradeLabel = 'Сержант',
  isBoss = false,
  label  = 'Поліція Лос-Сантоса',
  onDuty = true,              -- тільки для esx; для nt завжди true
}
```

`key` — **єдине, що зберігається в БД і передається в NUI**. Парсинг —
`src, id = key:match('^(%a+):(.+)$')`, для `esx` `id` лишається рядком, для `nt`
`tonumber(id)`. Це дає одну колонку `VARCHAR(48)` з індексом замість двох.

### 1.3 Визначення належності гравця

`server/actor.lua`:

```lua
-- Усі актори гравця, впорядковані за пріоритетом (Config.Actor.priority).
function GM.GetActors(src)
  local out = {}

  -- 1) ESX job
  local xP = ESX.GetPlayerFromId(src)
  if xP and xP.job and xP.job.name ~= 'unemployed' then
    local j = xP.job
    out[#out+1] = {
      src='esx', id=j.name, key='esx:'..j.name,
      kind = GM.EsxKind(j.name, j.type),          -- 1.5
      grade = j.grade, gradeLabel = j.grade_label,
      isBoss = j.grade >= (Config.Actor.esxBossGrade[j.name] or GM.MaxGrade(j.name)),
      label = j.label, onDuty = j.onDuty ~= false,
    }
  end

  -- 2) NameTeam faction
  if GetResourceState('N0mad-NameTeam') == 'started' then
    local f = exports['N0mad-NameTeam']:GetPlayerFaction(src)
    if f then
      out[#out+1] = {
        src='nt', id=f.groupId, key='nt:'..f.groupId,
        kind = f.kind,                            -- 'crime' | 'state'
        grade = f.isBoss and Config.Actor.bossRank or (f.gradeRank or 0),
        gradeLabel = f.gradeName,
        isBoss = f.isBoss, label = f.name, onDuty = true,
      }
    end
  end

  return out   -- 0..2 елементи
end

function GM.HasActor(src, key)  -- швидка перевірка «чи належить»
  for _, a in ipairs(GM.GetActors(src)) do if a.key == key then return a end end
end
```

Кеш: `actorCache[src] = {actors, ts}`, TTL 5 с; інвалідація на `esx:setJob`
(server event) і на `nameteam:faction:changed` — обидві події вже існують.
`GetActors` **не** можна кешувати надовго: сесія служби (`onDuty`) міняється часто.

### 1.4 Єдина шкала грейду — і що для цього треба від NameTeam

ESX дає `job.grade` як int — беремо як є.
NameTeam зберігає **дві** різні речі: `gradeId` (глобальний PK у
`nameteam_faction_grades`) і `rank` (порядок усередині фракції). Для порівняння
«мін. грейд» релевантний **тільки `rank`**.

> ⚠️ **Розрив у чинному API.** `exports['N0mad-NameTeam']:GetPlayerFaction(src)`
> (`server/faction.lua:645-654`) повертає `gradeId`, але **не** `rank` і не
> `gradeName`. Порівнювати `gradeId` між фракціями безглуздо (він глобальний).
>
> **Потрібна правка в NameTeam** (тривіальна — `fac.grades[m.gradeId]` уже в памʼяті):
> ```lua
> exports('GetPlayerFaction', function(src)
>   ...
>   local g = m and m.gradeId and fac.grades[m.gradeId]
>   return { groupId=..., name=..., tag=..., kind=..., isBoss=..., role=...,
>            gradeId = m and m.gradeId,
>            gradeRank = g and g.rank or 0,        -- ← ДОДАТИ
>            gradeName = g and g.name or nil }     -- ← ДОДАТИ
> end)
> ```
> До появи правки — фолбек: `grade = isBoss and 999 or 0` (тобто працює тільки
> гейт «лише бос»). Це блокер для пресетів із мін. грейдом на NT-фракції.

`Config.Actor.bossRank = 999` — бос завжди проходить будь-який `min_grade`.

### 1.5 Нормалізація `kind`

```lua
Config.Actor.esxKindMap = {          -- за ESX.Jobs[name].type
  police='state', leo='state', ems='state', gov='state',
  gang='crime', mafia='crime',
  civ='civ', default='civ',
}
Config.Actor.esxKindOverride = {     -- поіменні винятки, важливіше за type
  ['ballas']='crime', ['vagos']='crime', ['mechanic']='civ', ['sheriff']='state',
}
```
NameTeam `kind` уже нормалізований (`crime`/`state`, `config.lua:75-78`) — беремо напряму.

### 1.6 Як пресет описує доступ

Не колонками в пресеті (не витримує «усі крайм-фракції»), а окремою таблицею
правил — див. `gm_preset_access` (§2.2). Правило = кортеж:

| Поле | Значення | Семантика |
|---|---|---|
| `actor_src` | `esx` / `nt` / `*` | джерело; `*` = будь-яке |
| `actor_id` | `police` / `42` / `NULL` | конкретний актор; `NULL` = будь-який цього джерела |
| `actor_kind` | `crime` / `state` / `civ` / `NULL` | фільтр за типом |
| `min_grade` | int | мін. `Actor.grade` |
| `require_duty` | bool | тільки для `esx`: вимагати `onDuty` |
| `mode` | `allow` / `deny` | `deny` має пріоритет |

Приклади:
- «тільки поліція від сержанта, на службі»: `esx / police / NULL / 3 / true / allow`
- «будь-яка крайм-фракція NameTeam, тільки бос»: `nt / NULL / crime / 999 / — / allow`
- «усі крайм, і ESX-банди, і NT-«Сім'ї»»: `* / NULL / crime / 0 / — / allow`
- Світова подія: **жодного рядка** → відкрито всім (§2.6).

```lua
function GM.CanActorStart(actor, presetId)
  local rules = presetAccess[presetId]
  if not rules or #rules == 0 then return true end   -- open (world event)
  local allowed = false
  for _, r in ipairs(rules) do
    if (r.actor_src == '*' or r.actor_src == actor.src)
      and (r.actor_id == nil or tostring(r.actor_id) == tostring(actor.id))
      and (r.actor_kind == nil or r.actor_kind == actor.kind)
      and actor.grade >= r.min_grade
      and (not r.require_duty or actor.onDuty) then
      if r.mode == 'deny' then return false end
      allowed = true
    end
  end
  return allowed
end
```

### 1.7 Виплата нагороди в обидва світи

```lua
-- server/actor.lua
local function esxSociety(job)
  return Config.Actor.societyName[job] or ('society_' .. job)
end

function GM.PayActor(actorKey, amount, reason, runId)
  amount = math.floor(tonumber(amount) or 0)
  if amount <= 0 then return false end
  local src, id = actorKey:match('^(%a+):(.+)$')

  if src == 'nt' then
    -- Іде у скарбничку фракції через N0mad-Bank; працює навіть якщо всі офлайн.
    local ok = exports['N0mad-NameTeam']:RewardFaction(tonumber(id), amount)
    GM.LogReward(runId, actorKey, amount, reason, ok)
    return ok

  elseif src == 'esx' then
    if not Config.Actor.hasSociety[id] then return false end
    local done = false
    TriggerEvent('esx_addonaccount:getSharedAccount', esxSociety(id), function(acc)
      if acc then acc.addMoney(amount); done = true end
    end)
    GM.LogReward(runId, actorKey, amount, reason, done)
    return done
  end
  return false
end
```

- `esx_addonaccount:getSharedAccount` — **синхронний** колбек у ESX Legacy 1.13
  (`server/main.lua:82`), тому `done` читається одразу; але код лишаємо толерантним.
- **Персональна виплата** учасникам — окремо, через bridge:
  `Framework.AddMoney(src, 'bank'|'money', amount)` (дзеркало `ChargeMoney` з
  `N0mad-NameTeam/shared/framework.lua:102`, якого там ще немає — додаємо у свій
  `shared/framework.lua`).
- **Розкладка виплати** з пресету: `reward_org_pct` / `reward_player_pct` (сума 100).
  Для NT-фракцій `org` іде у скарбничку (доступ до неї вже гейтується правами
  грейдів у NameTeam); для ESX — у `society_*`, який знімає бос через штатне
  бос-меню. Якщо `hasSociety[job] == false` — уся сума розподіляється між
  гравцями, org-частина не «зникає».
- **Кожна виплата** пишеться в `gm_rewards_log` (§2.2) — інакше баланс не
  ретроспективується.

---

## 2. Модель даних і SQL-схема

### 2.1 Принцип розкладки: колонки vs JSON

| Іде **колонкою** | Іде в **JSON-блоб** |
|---|---|
| усе, за чим фільтруємо/сортуємо/агрегуємо в SQL: `preset_kind`, `enabled`, `start_modes`, `cooldown_s`, `duration_s`, часи, стан рану, `actor_key`, лічильники | розкладка сцени: педи, транспорт, пропи, зони, маршрути, хвилі, етапи, бойові профілі, dispatch-текст |
| усе, що читає **планувальник** щосекунди | усе, що читає **тільки рушій при старті рану** |

Правило: якщо поле колись зʼявиться у `WHERE` або `ORDER BY` — воно колонка.
Розкладка ніколи не запитується частково → блоб.

### 2.2 DDL

```sql
-- ─────────────────────────────────────────────────────────────────────────────
-- N0mad-GunMission — sql/gunmission.sql   (MySQL 8 / MariaDB 10.6+, InnoDB, utf8mb4)
-- ─────────────────────────────────────────────────────────────────────────────

CREATE TABLE IF NOT EXISTS `gm_presets` (
  `id`            INT UNSIGNED NOT NULL AUTO_INCREMENT,
  `preset_key`    VARCHAR(64)  NOT NULL,                       -- 'convoy_paleto', людський ключ
  `name`          VARCHAR(96)  NOT NULL,
  `description`   VARCHAR(512) NULL,
  `preset_kind`   ENUM('faction','world') NOT NULL DEFAULT 'faction',
  `enabled`       TINYINT(1)   NOT NULL DEFAULT 0,
  `version`       INT UNSIGNED NOT NULL DEFAULT 1,             -- ++ на кожне збереження розкладки

  -- запуск (набір режимів; можуть бути увімкнені кілька одночасно)
  `start_boss`    TINYINT(1)   NOT NULL DEFAULT 0,             -- бос фракції з PhonPad
  `start_npc`     TINYINT(1)   NOT NULL DEFAULT 0,             -- NPC-замовник (ox_target)
  `start_auto`    TINYINT(1)   NOT NULL DEFAULT 0,             -- автоспавн/планувальник

  -- планувальник (актуально при start_auto=1; світові події та авто-фракційні)
  `sched_min_s`   INT UNSIGNED NOT NULL DEFAULT 3600,
  `sched_max_s`   INT UNSIGNED NOT NULL DEFAULT 7200,
  `sched_windows` JSON NULL,                                   -- [{"from":"18:00","to":"23:59"}]
  `sched_clock`   ENUM('real','game') NOT NULL DEFAULT 'real',
  `min_online`    SMALLINT UNSIGNED NOT NULL DEFAULT 0,        -- не стартувати, якщо онлайн менше
  `max_concurrent` TINYINT UNSIGNED NOT NULL DEFAULT 1,        -- одночасних ранів цього пресету
  `next_at`       INT UNSIGNED NULL,                           -- unix, план наступного запуску

  -- балансні ліміти
  `cooldown_s`    INT UNSIGNED NOT NULL DEFAULT 1800,          -- кулдаун на пресет глобально
  `actor_cooldown_s` INT UNSIGNED NOT NULL DEFAULT 3600,       -- кулдаун на актора
  `duration_s`    INT UNSIGNED NOT NULL DEFAULT 900,           -- жорсткий таймаут рану
  `min_players`   TINYINT UNSIGNED NOT NULL DEFAULT 1,
  `max_players`   TINYINT UNSIGNED NOT NULL DEFAULT 8,
  `difficulty`    TINYINT UNSIGNED NOT NULL DEFAULT 2,         -- 1..5, множник нагороди/HP

  -- нагорода
  `reward_money`  INT UNSIGNED NOT NULL DEFAULT 0,
  `reward_org_pct` TINYINT UNSIGNED NOT NULL DEFAULT 50,       -- у касу актора
  `reward_items`  JSON NULL,                                   -- [{"item":"weapon_pistol","count":1,"chance":0.2}]

  -- dispatch у PD
  `dispatch_enabled` TINYINT(1) NOT NULL DEFAULT 1,
  `dispatch_type`  VARCHAR(32) NOT NULL DEFAULT 'shooting',    -- typeId у N0mad-PD
  `dispatch_delay_s` SMALLINT UNSIGNED NOT NULL DEFAULT 30,
  `dispatch_priority` TINYINT UNSIGNED NOT NULL DEFAULT 3,

  `layout`        JSON NOT NULL,                               -- уся розкладка (2.3)
  `created_by`    VARCHAR(64) NULL,
  `updated_by`    VARCHAR(64) NULL,
  `updated_at`    TIMESTAMP NOT NULL DEFAULT CURRENT_TIMESTAMP ON UPDATE CURRENT_TIMESTAMP,
  PRIMARY KEY (`id`),
  UNIQUE KEY `uq_preset_key` (`preset_key`),
  KEY `idx_sched` (`enabled`, `start_auto`, `next_at`),
  KEY `idx_kind`  (`preset_kind`, `enabled`)
) ENGINE=InnoDB DEFAULT CHARSET=utf8mb4;

-- Хто має право запускати / кому місія доступна. Порожньо = відкрито всім.
CREATE TABLE IF NOT EXISTS `gm_preset_access` (
  `id`          INT UNSIGNED NOT NULL AUTO_INCREMENT,
  `preset_id`   INT UNSIGNED NOT NULL,
  `mode`        ENUM('allow','deny') NOT NULL DEFAULT 'allow',
  `actor_src`   ENUM('esx','nt','*') NOT NULL DEFAULT '*',
  `actor_id`    VARCHAR(32) NULL,          -- job.name | groupId | NULL = будь-який
  `actor_kind`  ENUM('state','crime','civ') NULL,
  `min_grade`   SMALLINT NOT NULL DEFAULT 0,
  `require_duty` TINYINT(1) NOT NULL DEFAULT 0,
  PRIMARY KEY (`id`),
  KEY `idx_preset` (`preset_id`),
  CONSTRAINT `fk_access_preset` FOREIGN KEY (`preset_id`)
    REFERENCES `gm_presets`(`id`) ON DELETE CASCADE
) ENGINE=InnoDB DEFAULT CHARSET=utf8mb4;

-- Пул локацій (варіантів) пресету. Фракційна місія — зазвичай 1 рядок,
-- світова подія — 5..20. Розкладка з gm_presets.layout — у ЛОКАЛЬНИХ координатах
-- відносно якоря цього рядка (2.4).
CREATE TABLE IF NOT EXISTS `gm_preset_locations` (
  `id`          INT UNSIGNED NOT NULL AUTO_INCREMENT,
  `preset_id`   INT UNSIGNED NOT NULL,
  `label`       VARCHAR(64) NULL,
  `x` FLOAT NOT NULL, `y` FLOAT NOT NULL, `z` FLOAT NOT NULL,
  `heading`     FLOAT NOT NULL DEFAULT 0,
  `radius`      FLOAT NOT NULL DEFAULT 60,      -- ігрова зона місії
  `weight`      TINYINT UNSIGNED NOT NULL DEFAULT 10,  -- вага у випадковому виборі
  `cooldown_s`  INT UNSIGNED NOT NULL DEFAULT 0,       -- локальний кулдаун точки
  `enabled`     TINYINT(1) NOT NULL DEFAULT 1,
  `layout_patch` JSON NULL,                     -- локальні відмінності (маршрут, доп. пропи)
  PRIMARY KEY (`id`),
  KEY `idx_preset` (`preset_id`, `enabled`),
  CONSTRAINT `fk_loc_preset` FOREIGN KEY (`preset_id`)
    REFERENCES `gm_presets`(`id`) ON DELETE CASCADE
) ENGINE=InnoDB DEFAULT CHARSET=utf8mb4;

-- Запуски: активні + історія (кулдауни, баланс, аудит).
CREATE TABLE IF NOT EXISTS `gm_runs` (
  `id`            BIGINT UNSIGNED NOT NULL AUTO_INCREMENT,
  `preset_id`     INT UNSIGNED NOT NULL,
  `preset_key`    VARCHAR(64) NOT NULL,          -- денормалізовано: пресет можуть видалити
  `preset_kind`   ENUM('faction','world') NOT NULL,
  `location_id`   INT UNSIGNED NULL,
  `layout_version` INT UNSIGNED NOT NULL,        -- версія розкладки, з якою стартували
  `owner_key`     VARCHAR(48) NULL,              -- 'nt:42' | 'esx:police' | NULL для world
  `started_by`    VARCHAR(64) NULL,              -- identifier ініціатора
  `start_mode`    ENUM('boss','npc','auto','admin','test') NOT NULL,
  `state`         ENUM('queued','arming','active','dormant','resolving',
                       'success','failed','cancelled','timeout','aborted')
                  NOT NULL DEFAULT 'queued',
  `stage_idx`     TINYINT UNSIGNED NOT NULL DEFAULT 0,
  `is_test`       TINYINT(1) NOT NULL DEFAULT 0,
  `x` FLOAT NULL, `y` FLOAT NULL, `z` FLOAT NULL,
  `pd_call_id`    INT UNSIGNED NULL,             -- id виклику в N0mad-PD
  `started_at`    INT UNSIGNED NOT NULL,
  `ended_at`      INT UNSIGNED NULL,
  `outcome_actor` VARCHAR(48) NULL,              -- кому зарахували успіх
  `reward_paid`   INT UNSIGNED NOT NULL DEFAULT 0,
  `state_blob`    JSON NULL,                     -- снапшот для відновлення/аудиту (3.5)
  PRIMARY KEY (`id`),
  KEY `idx_active`   (`state`),
  KEY `idx_cooldown` (`preset_id`, `ended_at`),
  KEY `idx_actor_cd` (`owner_key`, `ended_at`),
  KEY `idx_loc_cd`   (`location_id`, `ended_at`)
) ENGINE=InnoDB DEFAULT CHARSET=utf8mb4;

-- Внесок кожної сторони. Для фракційних місій — переважно один actor_key,
-- для світових подій — усі, хто щось зробив (включно з PD і одинаками).
CREATE TABLE IF NOT EXISTS `gm_run_participants` (
  `run_id`      BIGINT UNSIGNED NOT NULL,
  `identifier`  VARCHAR(64) NOT NULL,            -- ESX identifier гравця
  `actor_key`   VARCHAR(48) NOT NULL,            -- 'nt:42' | 'esx:police' | 'civ:<ident>'
  `static_id`   INT UNSIGNED NULL,               -- NameTeam StaticId, якщо є
  `kills`       SMALLINT UNSIGNED NOT NULL DEFAULT 0,
  `damage`      INT UNSIGNED NOT NULL DEFAULT 0,
  `objective_score` INT NOT NULL DEFAULT 0,      -- утримання точки, вантаж, доставка
  `downs`       SMALLINT UNSIGNED NOT NULL DEFAULT 0,  -- скільки разів ліг сам
  `joined_at`   INT UNSIGNED NOT NULL,
  `left_at`     INT UNSIGNED NULL,
  `paid`        INT UNSIGNED NOT NULL DEFAULT 0,
  PRIMARY KEY (`run_id`, `identifier`),
  KEY `idx_actor` (`run_id`, `actor_key`),
  CONSTRAINT `fk_part_run` FOREIGN KEY (`run_id`)
    REFERENCES `gm_runs`(`id`) ON DELETE CASCADE
) ENGINE=InnoDB DEFAULT CHARSET=utf8mb4;

-- Аудит виплат (без нього неможливо ловити накрутку й балансувати економіку).
CREATE TABLE IF NOT EXISTS `gm_rewards_log` (
  `id`         BIGINT UNSIGNED NOT NULL AUTO_INCREMENT,
  `run_id`     BIGINT UNSIGNED NULL,
  `actor_key`  VARCHAR(48) NULL,
  `identifier` VARCHAR(64) NULL,
  `channel`    ENUM('org','player','item') NOT NULL,
  `amount`     INT NOT NULL,
  `reason`     VARCHAR(64) NOT NULL,
  `ok`         TINYINT(1) NOT NULL DEFAULT 1,
  `created_at` TIMESTAMP NOT NULL DEFAULT CURRENT_TIMESTAMP,
  PRIMARY KEY (`id`),
  KEY `idx_run` (`run_id`),
  KEY `idx_actor_time` (`actor_key`, `created_at`)
) ENGINE=InnoDB DEFAULT CHARSET=utf8mb4;

-- NPC-замовники на карті (start_npc). Патерн nameteam_npcs 1:1.
CREATE TABLE IF NOT EXISTS `gm_vendors` (
  `id`        INT UNSIGNED NOT NULL AUTO_INCREMENT,
  `preset_id` INT UNSIGNED NULL,               -- NULL = дає будь-яку доступну місію
  `model`     VARCHAR(48) NOT NULL DEFAULT 's_m_y_dealer_01',
  `x` FLOAT NOT NULL, `y` FLOAT NOT NULL, `z` FLOAT NOT NULL, `heading` FLOAT NOT NULL DEFAULT 0,
  `label`     VARCHAR(64) NOT NULL DEFAULT 'Поговорити',
  `blip`      JSON NULL,                       -- {"sprite":84,"colour":1,"name":"Замовник"}
  `enabled`   TINYINT(1) NOT NULL DEFAULT 1,
  `created_by` VARCHAR(64) NULL,
  PRIMARY KEY (`id`),
  KEY `idx_preset` (`preset_id`)
) ENGINE=InnoDB DEFAULT CHARSET=utf8mb4;

-- Глобальні налаштування (патерн nameteam_settings).
CREATE TABLE IF NOT EXISTS `gm_settings` (
  `key`   VARCHAR(64) NOT NULL,
  `value` TEXT NOT NULL,
  PRIMARY KEY (`key`)
) ENGINE=InnoDB DEFAULT CHARSET=utf8mb4;
```

**Кулдауни навмисно не мають своєї таблиці** — вони похідні від `gm_runs`
(індекси `idx_cooldown` / `idx_actor_cd` / `idx_loc_cd`) + інмемори-кеш, що
відбудовується при старті ресурсу одним запитом. Одне джерело правди, немає
розсинхрону «історія каже одне, кулдаун інше».

### 2.3 Схема `layout` (JSON-блоб)

```jsonc
{
  "space": "local",              // "local" — координати відносно якоря локації; "world" — абсолютні
  "combat_profile": "gang",      // дефолтний бойовий пресет (§5.4)
  "peds": [
    { "id":"g1", "model":"g_m_y_lost_01", "pos":[12.4,-3.1,0.0], "h":180.0,
      "weapon":"WEAPON_MICROSMG", "profile":"gang", "armour":25,
      "scenario":"WORLD_HUMAN_SMOKING",        // до тригера
      "guard":{"type":"sphere","r":18.0},      // оборонна зона
      "stage":0, "wave":0 }
  ],
  "vehicles": [
    { "id":"v1", "model":"stockade", "pos":[0,0,0], "h":90.0, "locked":true,
      "role":"convoy_lead", "seats":{"-1":"d1","0":"g2"}, "plate":"GM CNV" }
  ],
  "props":  [ { "model":"prop_boxpile_07d", "pos":[3,2,0], "rot":[0,0,45], "frozen":true } ],
  "zones":  [ { "id":"z1", "type":"sphere", "pos":[0,0,0], "r":25.0, "label":"Точка" } ],
  "routes": [ { "id":"r1", "points":[ {"pos":[0,0,0],"speed":18.0,"style":786603,"wait":0} ],
                "loop":false } ],
  "loot":   [ { "id":"l1", "pos":[5,1,0], "prop":"prop_mil_crate_01",
                "carry":true, "deliver_zone":"z_drop" } ],
  "stages": [
    { "idx":0, "label":"Зачистка охорони", "timeout_s":420,
      "objectives":[ {"type":"kill_group","group":"wave0"} ],
      "on_complete":"next" },
    { "idx":1, "label":"Вивезти вантаж", "timeout_s":300,
      "objectives":[ {"type":"deliver","loot":"l1","zone":"z_drop"} ] }
  ],
  "waves":  [ { "idx":1, "trigger":{"type":"stage","stage":0},
                "delay_s":20, "peds":["g5","g6"], "spawn_from":"veh:v2" } ],
  "dispatch": { "title":"Перестрілка на складі", "note":"Постріли, кілька озброєних" }
}
```

### 2.4 Локальний простір координат (ключове)

Розкладка зберігається **відносно якоря локації**: `world = anchor + Rz(anchor.h) * local`.
Це дає:
- один пресет працює на **всіх** локаціях пулу (вимога світових подій);
- адмін може перенести всю сцену, змінивши одну точку;
- дифи розкладки читабельні.

Виняток — `space:"world"` для сцен, привʼязаних до конкретного MLO/інтерʼєру
(один якір, `weight` ігнорується). Редактор пише `local` за замовчуванням і
показує тумблер.

Маршрути (`routes`) — теж локальні за замовчуванням, але для конвоїв на весь
острів це незручно: там `routes` виносяться в `gm_preset_locations.layout_patch`
у **світових** координатах (шлях привʼязаний до реальних доріг, а не до сцени).
Правило: `layout.routes[].space` перебиває глобальний `layout.space`.

### 2.5 Версіонування

`gm_presets.version` інкрементується на **кожне** збереження розкладки.
`gm_runs.layout_version` фіксує, з чим стартував ран. Наслідок: редагування
пресету під час активного рану **не ламає** його — рушій уже тримає розібрану
розкладку в памʼяті, а нова версія застосується до наступного запуску. Це
дозволяє «зберегти без рестарту» бути безпечним за замовчуванням.

### 2.6 Один рушій на два типи контенту

| Аспект | `preset_kind='faction'` | `preset_kind='world'` |
|---|---|---|
| Хто стартує | бос / NPC-замовник / авто | **тільки** планувальник (`start_auto=1`) |
| `gm_preset_access` | ≥1 правило | 0 правил (відкрито) |
| `gm_runs.owner_key` | заповнений на старті | `NULL` до розвʼязки |
| Локації | зазвичай 1 | пул 5..20 |
| Кому зараховується | власнику | за внеском, термінальна дія вирішує (§3.6) |
| Dispatch у PD | так (PvPvE) | так, зазвичай із затримкою 0 (подія публічна) |
| Розкладка / спавн / етапи / бої / редактор | **ідентично** | **ідентично** |

Розгалуження логіки — **рівно у трьох місцях**: тригер старту, гейт доступу,
розвʼязка кредиту. Усе інше — спільний код. Це і є перевірка, що схема витримує.

---

## 3. Рантайм місії

### 3.1 Життєвий цикл

```
                 ┌── cancelled (ініціатор скасував, ще не заармлено)
queued ──► arming ──► active ⇄ dormant ──► resolving ──► success
   │          │          │        │                      failed
   │          │          │        └── abandon_timeout ──► failed(abandoned)
   │          │          └── duration_s ──────────────► timeout
   │          └── spawn_failed ─────────────────────► aborted
   └── prechecks failed (кулдаун/ліміт/онлайн) — ран не створюється
```

| Стан | Що робить сервер |
|---|---|
| `queued` | ран у БД, зона зарезервована, локація забронювана; чекає на диригента |
| `arming` | обрано диригента, надіслано розкладку, чекаємо `armed`-ack (≤ 15 с) |
| `active` | тік місії 500 мс: етапи, таймери, зони, дистанції, dispatch |
| `dormant` | у зоні немає жодного гравця; таймери етапів **на паузі**, працює `abandon_timeout` |
| `resolving` | цілі виконано/провалено; рахуємо внески, платимо, пишемо історію |
| термінальні | ентіті видалені, блипи зняті, PD-виклик закрито, кулдауни зафіксовано |

### 3.2 Машина етапів

Етап — набір `objectives`, усі мають бути `done` (AND) або задано
`objectives_mode:"any"` (OR). Типи цілей і хто їх рахує:

| `type` | Джерело правди |
|---|---|
| `kill_group` / `kill_count` | сервер: реєстр `netId → runId`, підтвердження смерті серверним `GetEntityHealth` |
| `hold_zone` | сервер: серверні координати гравців, тік 1 с, лічильник «секунд утримання» на актора |
| `deliver` | сервер: чи вантаж-ентіті у зоні призначення (серверні координати) або предмет у інвентарі (`ox_inventory` server API) |
| `survive` | серверний таймер |
| `escort` | сервер: транспорт живий + доїхав до фінальної точки маршруту |
| `destroy` | сервер: `GetEntityHealth(entity) <= 0` / `IsEntityDead` |
| `interact` (злом/розтин) | сервер: прогрес-бар відіграє клієнт, але **час і завершення** валідує сервер (мінімальна тривалість, дистанція) |

Перехід етапу — тільки на сервері, розсилка `:client:run:stage` усім у зоні.
Хвилі (`waves`) тригеряться на переході етапу або таймері й спавняться так само,
як стартова розкладка (§4).

### 3.3 Стан у памʼяті

```lua
runs[runId] = {
  id, presetId, kind, locationId, ownerKey, state, stageIdx,
  anchor = {x,y,z,h}, radius,
  entities = { [netId] = {kind='ped'|'veh'|'prop', layoutId='g1', alive=true, stage=0} },
  ents     = { [entityHandle] = netId },      -- зворотний індекс для серверних натівів
  conductor = { src=12, since=ts, beats=ts }, -- §4.3
  participants = { [identifier] = {actorKey, kills, damage, score, joinedAt} },
  objectives = { ['0:kill_group:wave0'] = {need=6, have=2} },
  timers = { stageDeadline=ts, hardDeadline=ts, dormantSince=nil },
  pdCallId = nil, dirty = false,
}
```

Один `CreateThread` на **весь** рушій (не на ран): `Wait(500)`, ітерація по
активних ранах. При нулі активних — `Wait(2000)`.

### 3.4 Завершення

| Результат | Тригер | Наслідки |
|---|---|---|
| `success` | усі етапи `done` | виплата (§1.7, §3.6), кулдауни, PD-виклик закривається `resolved` |
| `failed` | провал критичної цілі (вантаж знищено, VIP убитий, усі учасники мертві `wipe_timeout`) | без виплати, кулдаун **скорочений** (`Config.Runtime.failCooldownPct = 50`) |
| `cancelled` | ініціатор/бос скасував до `arming` | без кулдауну |
| `timeout` | `duration_s` вичерпано | як `failed` |
| `aborted` | спавн не вдався / рестарт ресурсу / адмін-стоп | **без кулдауну**, без виплати, у логах помітка |
| `denied` (світові) | PD/інша сторона зірвала | нагорода йде стороні, що зірвала (§3.6) |

Прибирання — завжди в одному місці `GM.Teardown(run)`: серверний
`DeleteEntity` по всіх `entities` (працює навіть якщо в зоні нуль гравців —
головна перевага серверних сутностей), `:client:run:end` усім, зняття блипів,
закриття PD-виклику, `UPDATE gm_runs`.

### 3.5 Рестарт ресурсу під час активного рану

Чесна оцінка: **повне відновлення сцени — пастка**. При `stop` ресурсу серверні
ентіті видаляються (ми самі їх видаляємо в `onResourceStop`; якщо не видалити —
вони лишаються висіти без власника й без логіки, що гірше). Відновити бойову
ситуацію «як було» неможливо: гравці вже перемістилися, вороги мали інший HP.

**Рішення для v1:**
1. `onResourceStop`: для кожного активного рану — `Teardown`, `state='aborted'`,
   `state_blob` = снапшот (етап, лічильники, учасники), **кулдаун не нараховується**,
   `N0mad-UI:Notify` учасникам «Місію перервано технічними роботами».
2. `onResourceStart`: `UPDATE gm_runs SET state='aborted', ended_at=? WHERE state IN
   ('queued','arming','active','dormant','resolving')` — підбираємо «сироти» після
   краху сервера. Плюс глобальний прибиральник: `Config.Runtime.orphanSweep` — за
   моделями/плейтами з нашого пулу видалити ентіті, що лишилися (див. ризик R6).
3. Опційно `Config.Runtime.resumeSimple = true`: рани з `preset_kind='faction'`,
   лише статичними педами і **без** зібраного вантажу/маршруту відновлюються
   з нуля на тому ж етапі (переспавн з початкового стану етапу). Це чесний
   компроміс: гравець бачить «вороги повернулися», але місія не пропала.
   Для конвоїв/гелікоптерів/аірдропів — **ніколи** не відновлюємо.

Дублювання захищене унікальністю: `gm_runs.id` — той самий ран, повторний
`Teardown` ідемпотентний.

### 3.6 Кредит успіху (і фракційні, і відкриті події)

Загальна формула для **обох** типів — фракційна місія просто вироджений випадок.

```
score(actor) = w_kill*kills + w_dmg*(damage/100) + w_hold*hold_seconds
             + w_loot*loot_carried_meters/100 + w_obj*objectives_done
```

Розвʼязка:
1. **Термінальна дія важить абсолютно.** Хто виконав фінальну ціль (здав вантаж,
   утримав точку до нуля таймера, добив останнього) — його `actor_key` іде в
   `gm_runs.outcome_actor` і отримує `reward_money * mainShare` (дефолт 0.7).
2. **Решта — за внеском.** `pool = reward_money * (1 - mainShare)`, ділиться
   пропорційно `score` між акторами з `share >= Config.Runtime.minShare` (0.10).
   Актори нижче порогу відсіюються, їхня частка перерозподіляється.
3. **PD як сторона.** Якщо крайм-сторона провалилася (усі мертві/арештовані/
   вантаж вилучено), `outcome='denied'`, `outcome_actor` — актор PD із найбільшим
   `score`; нагорода — `Config.Runtime.pdDenyReward` (окреме число, не крайм-пул,
   щоб не створювати мотивацію «злити місію другові з PD»).
4. **Одинаки** (без ESX-джоба і без NT-фракції) отримують `actor_key='civ:<identifier>'`
   — вони можуть виграти подію, але org-частина автоматично йде їм у кишеню
   (`hasSociety` немає → 100% player).
5. Для `preset_kind='faction'` кредит **не змінюється**: власник має великий
   `score` за замовчуванням, а сторонні можуть відібрати перемогу — це і є PvPvE.
   Опційно `preset.owner_locked=1` (у `gm_settings` per-preset) робить власника
   єдиним, хто взагалі може завершити цілі.

Реєстрація учасника: гравець потрапляє в `participants` при **першій зарахованій
дії** (шкода ворогу / вхід у зону цілі), а не за фактом присутності.

### 3.7 Три способи запуску

| Режим | Точка входу | Серверна перевірка |
|---|---|---|
| `boss` | застосунок «Завдання» у N0mad-PhonPad → `lib.callback 'N0mad-GunMission:server:mission:start'` | `IsFactionBoss`/грейд, `CanActorStart`, кулдаун актора+пресету, `min_players` онлайн у фракції (`GetFactionMembers`), ліміт активних |
| `npc` | `ox_target` на педі з `gm_vendors` → та сама callback + `vendorId` | усе вище + **дистанція до вендора на сервері** (патерн `NTNpc.isNear`, `npc.lua:28`) |
| `auto` | серверний планувальник (§3.8) | ліміти, вікна, онлайн, пул локацій |

Усі три сходяться в **одну** функцію `GM.StartRun(presetId, opts)` — жодного
дубльованого коду перевірок (патерн `createCall` з `N0mad-PD/server/50_calls.lua:216`).

### 3.8 Планувальник світових подій

```lua
CreateThread(function()
  while true do
    Wait(Config.Scheduler.tickMs)             -- 15 000
    local now, online = os.time(), GM.OnlineCount()
    for _, p in ipairs(GM.AutoPresets()) do   -- enabled=1 AND start_auto=1
      if now >= (p.next_at or 0)
         and online >= p.min_online
         and GM.ActiveCount(p.id) < p.max_concurrent
         and GM.ActiveTotal() < Config.Scheduler.maxTotal
         and GM.InWindow(p, now) then
        local loc = GM.PickLocation(p)        -- зважений вибір, з фільтрами
        if loc then
          GM.StartRun(p.id, { startMode='auto', locationId=loc.id })
          p.next_at = now + math.random(p.sched_min_s, p.sched_max_s)
        else
          p.next_at = now + Config.Scheduler.retryS   -- 120: пул зайнятий
        end
        GM.PersistNextAt(p)
      end
    end
  end
end)
```

`GM.PickLocation` фільтрує:
- `enabled=1`, локальний `cooldown_s` не минув (за `gm_runs.idx_loc_cd`);
- відстань до найближчого гравця в `[Config.Scheduler.minSpawnDist, maxSpawnDist]`
  (напр. 250..1200 м) — щоб подія не зʼявилася в гравця на очах і не була на
  іншому кінці мапи. Для аірдропу верхню межу піднімають, для конвою беруть
  точку **старту маршруту**;
- жодного активного рану ближче за `Config.Scheduler.minRunSeparation` (300 м);
- зважений випадковий вибір за `weight`.

`next_at` персиститься в `gm_presets.next_at` → **рестарт не скидає розклад** і
не викликає залпу подій одразу після старту (на старті ресурсу `next_at` не
менше ніж `now + Config.Scheduler.warmupS`, 90 с).

**Вікна часу** (`sched_windows`) підтримують реальний і ігровий годинник
(`sched_clock`); ігровий читається серверно з `GetGameTimer`-незалежного
джерела — у нас це просто конфіг-мапа з ресурсу погоди/часу, тому дефолт `real`
(менше залежностей).

**Анонс.** На `queued`: блип у всіх (`Config.World.announce`), `N0mad-UI:Notify`
за фільтром (`all` / `kind='crime'` / нікому — «тихі» події тільки з блипом),
відлік `announce_delay_s` до `arming`, щоб сторони встигли доїхати.

---

## 4. Спавн і синхронізація NPC — **рекомендація**

### 4.1 Варіанти

| | A. Локальні педи в кожного | B. Клієнт-хост (мережеві ентіті створює клієнт) | C. **Серверні сутності + клієнт-«диригент»** |
|---|---|---|---|
| Однакова картина для всіх | ✗ (кожен убиває «свого») | ✓ | ✓ |
| Валідація кілів на сервері | ✗ | частково (звіт клієнта) | ✓ (`GetEntityHealth` серверно) |
| Виживання при виході хоста | n/a | ✗ ентіті зникають/сиротіють | ✓ ентіті серверні |
| Гарантоване прибирання | ✓ | ✗ (сироти при краші клієнта) | ✓ `DeleteEntity` з сервера завжди |
| Робота при нулі гравців у зоні | n/a | ✗ | ✓ (сутність жива, AI спить) |
| AI/таски | локально | у хоста | у власника (auto-migrate), налаштовує диригент |
| Складність | низька | середня | середня-висока |

### 4.2 Рекомендація: **варіант C**

Спавн — **серверний** (`CreatePed`/`CreateVehicle`/`CreateObject` на сервері,
OneSync Infinity), AI — **клієнт-диригент**, обраний сервером.

Обґрунтування (по спаданню ваги):
1. **Прибирання й сироти.** Це головна операційна біль екшен-місій. Серверна
   сутність гарантовано видаляється `DeleteEntity(entity)` з сервера в
   `Teardown`/`onResourceStop`, незалежно від того, чи є хтось поруч. У варіанті B
   краш хоста лишає озброєних педів на мапі назавжди.
2. **Авторитетність.** Сервер має handle ентіті → може читати `GetEntityHealth`,
   `GetEntityCoords`, `IsEntityDead` **сам**, без довіри клієнту. Це фундамент §8.
3. **Стан «нуль гравців у зоні».** Сцена не розпадається — вона просто «спить»
   (`dormant`), бо AI не має власника. Для конвою/аірдропу це критично.
4. **Реєстр.** `netId → runId → layoutId` живе на сервері як єдина мапа; клієнти
   отримують її як дані, а не як істину.

Ціна (чесно): серверні ентіті — «холодні». Вони не мають зброї, тасок,
relationship-групи і бойових атрибутів, доки якийсь клієнт їх не застосує.
Тому диригент **обовʼязковий**, і момент «диригент є / диригента немає» —
головна складність цієї архітектури (§4.3–4.4).

**Routing buckets не використовуємо.** Місія має бути видима поліції й іншим
фракціям (PvPvE) — бакети це вбивають. Ізоляція тільки для `is_test=1`
(опційно, щоб тест адміна не лякав гравців).

### 4.3 Диригент: вибір, обовʼязки, хартбіт

**Вибір.** Сервер обирає з гравців у зоні (серверні координати, без довіри):
`нижчий пінг > довше в зоні > менше активних диригентських обовʼязків`.
Пріоритет учасникам місії, але **не обмежуємось ними** (у світовій події
першим може приїхати випадковий гравець).

**Обовʼязки диригента (і тільки його):**
```lua
-- client/conductor.lua  (виконується лише на призначеному клієнті)
for _, e in ipairs(roster) do
  local ent = NetworkGetEntityFromNetworkId(e.netId)
  if DoesEntityExist(ent) and GM.RequestControl(ent, 800) then
    if e.kind == 'ped' then
      SetPedRelationshipGroupHash(ent, GM.RelGroup(e.side))
      GiveWeaponToPed(ent, joaat(e.weapon), 250, false, true)
      GM.ApplyCombatProfile(ent, e.profile)            -- §5
      if e.guard then TaskGuardSphereDefensiveArea(...) end
      if e.scenario and not e.engaged then TaskStartScenarioInPlace(ent, e.scenario, 0, true) end
    elseif e.kind == 'veh' and e.route then
      GM.DriveRoute(ent, e.route, e.pointIdx)
    end
  end
end
```
`GM.RequestControl(ent, ms)` — цикл `NetworkRequestControlOfNetworkId(netId)` +
`NetworkHasControlOfNetworkId` до таймауту. Без контролю таски мовчки ігноруються —
це найчастіший баг у таких системах.

**Хартбіт.** `N0mad-GunMission:server:beat(runId, {alive={netId=hp}, pointIdx})`
кожні 2 с. Сервер:
- звіряє `alive` зі **своїми** `GetEntityHealth` (розбіжність > 1 → лог + довіра серверу);
- пропущено 2 біти (5 с) або `playerDropped` → **міграція**.

### 4.4 Міграція диригента

```
playerDropped(src) / beat timeout
  └─► for each run where run.conductor.src == src:
        candidates = гравці в межах radius*1.5 (серверні координати)
        if #candidates == 0 → run:enterDormant()
        else
          new = pickBest(candidates)
          run.conductor = { src=new, since=now, beats=now }
          TriggerClientEvent(':client:run:conduct', new, runId, fullRoster, run.stageIdx, progress)
          -- roster містить поточні тактичні стани: pointIdx маршруту, ціль бою,
          -- прапорець engaged, накопичені хвилі
```
Новий диригент **перезастосовує** таски (див. 4.3). GTA-двигун сам передає
ownership ентіті найближчому клієнту — ми лише перевидаємо накази тому, хто
зараз їх може віддати. Тому важливо: `roster` містить **тактичний стан**, а не
тільки розкладку — інакше конвой почне маршрут спочатку.

Ідемпотентність: `TaskCombatPed` на педа, що вже бʼється, безпечна;
`TaskVehicleDriveToCoordLongRange` на поточну точку — теж. Тому «перезастосувати
все» — правильна стратегія, ніж «доапплаїти різницю».

### 4.5 Коли всі розбіглися (`dormant`)

Сервер тримає ран, але:
1. **Таймери етапів на паузі** (`stageDeadline` зсувається на тривалість сну).
   Інакше гравці провалюють місію, поки нікого немає.
2. Жорсткий `duration_s` **не** на паузі (щоб ран не жив вічно) — але подовжується
   максимум на `Config.Runtime.dormantGrace` (5 хв сумарно).
3. Ентіті лишаються: `SetEntityOrphanMode(entity, 2 /* KeepEntity */)` на сервері
   при спавні — щоб OneSync не прибрав їх, коли зникне останній власник.
   ⚠️ Наявність і семантику цього натіва на серверному білді треба **перевірити
   на живому** (R5); фолбек — періодичний `DoesEntityExist` + переспавн у тій самій
   точці при поверненні гравця.
4. `abandon_timeout` (`Config.Runtime.abandonS`, дефолт 180 с):
   - фракційна місія → `failed(abandoned)`, кулдаун 50%;
   - світова подія → `timeout`, локація йде в кулдаун, нагороду ніхто не отримує.
5. Повернення гравця в радіус (`radius * 1.5`) до таймауту → вибір диригента,
   `:client:run:conduct`, `active`, таймери відновлюються.

Детект «є хтось у зоні» — серверний, у тому ж 500 мс тіку: ітерація
`GetPlayers()` + `GetEntityCoords(GetPlayerPed(src))`. За 100+ онлайн це дешево,
але кешуємо координати гравців один раз за тік для всіх ранів.

### 4.6 Рухомі цілі (конвой)

**Дані.** Маршрут — `layout.routes[].points[]` (§2.3): `{pos, speed, style, wait}`.
Точки редагуються в світі (§6.6) і сноупляться на дорожні ноди
(`GetClosestVehicleNode`), як у `N0mad-PD/client/58_events.lua:31`.

**Рантайм.**
- Транспорт і водії створюються **серверно**; посадка — диригентом
  (`SetPedIntoVehicle`) одразу після `RequestControl` (серверний
  `SET_PED_INTO_VEHICLE` існує, але поводиться нестабільно з непритомними
  ентіті — робимо клієнтом).
- Диригент веде: `TaskVehicleDriveToCoordLongRange(driver, veh, x,y,z, speed, style, 12.0)`;
  перехід до наступної точки, коли `#(coords - point) < 15.0`.
  `SetDriveTaskDrivingStyle`, `SetVehicleMaxSpeed` для колони; лідер їде на
  `speed`, решта — `speed * 0.95` + `TaskVehicleFollow(follower, veh, lead, speed, style, 8.0)`.
- Пасажири стріляють: `SetPedCombatAttributes(ped, 2, true)` (CanDoDrivebys) +
  `TaskCombatPed` на найближчого ворога; водій при атаці — або тікає
  (`SetDriveTaskDrivingStyle` rush + `TaskVehicleEscort`), або зупиняється й
  висаджує охорону (`TaskLeaveVehicle`) — це поле `route.on_attack` у розкладці.
- **Прогрес — на сервері.** Сервер сам семплить `GetEntityCoords(vehEntity)` раз
  на секунду й веде авторитетний `pointIdx`. Диригент може брехати про прогрес —
  не важливо, цілі рахує сервер.

**Конвой поза скоупом усіх гравців.** Дві політики, вибір у конфігу:
- `Config.Convoy.offscope = 'pause'` (**дефолт для v1**): колона просто стоїть
  (немає власника → немає AI). Ран іде в `dormant`, таймери на паузі. Просто,
  передбачувано, нічого не ламається.
- `Config.Convoy.offscope = 'deadReckon'`: сервер сам рухає колону вздовж
  маршруту серверним `SetEntityCoords`/`SetEntityHeading` з номінальною
  швидкістю, 2 Гц, без фізики й AI. Коли зʼявляється гравець — передаємо
  диригенту з поточної точки. Дає ефект «конвой реально їхав, поки вас не було»,
  але: пасажири в салоні мають телепортуватися разом із транспортом (перевірити),
  колізій немає, вʼїзд у стіну при кривому маршруті. **Вмикати тільки після
  живого тесту** (R4).

### 4.7 Повітряні сутності — надійність і як обходити

| Механіка | Натів | Реальна надійність | Наша стратегія |
|---|---|---|---|
| Приліт гелікоптера | `TaskHeliMission(ped, heli, 0,0, x,y,z, 4, speed, radius, heading, maxH, minH, 0, 0)` | **добра** на відкритій місцевості; погана біля будівель (кружляє, «шукає» підхід) | летимо до точки **підльоту** (30 м над майданчиком), не одразу до землі |
| Посадка | `TaskHeliMission(..., mission=20 /* land at coords */)` або `TaskPlaneLand` | **слабка**: перельоти, відмова сідати на нерівність/пропи, різні результати у різних власників | майданчики з пулу — заздалегідь перевірені пласкі точки; таймер 25 с → **примусова посадка**: `SetEntityCoords` + `SetEntityRotation` + `SetHeliBladesSpeed(heli, 0.0)`, `FreezeEntityPosition(true)` |
| Утримання власника | — | ownership мігрує в польоті → інші клієнти бачать телепорти/ривки | диригент **форсує** контроль: `NetworkRequestControlOfNetworkId` кожні 1 с у фазі `landing`; сервер не переобирає диригента у цій фазі, якщо він живий |
| Вивантаження | `TaskLeaveVehicle(ped, heli, 0)` + `TaskGoToCoord` | добра | після `landed` |
| Падіння аірдропу | фізика прописа / `ApplyForceToEntity` | **погана**: різні клієнти бачать різні траєкторії, ящик провалюється крізь мапу | **не використовуємо фізику** (див. нижче) |

**Аірдроп — детермінований спуск.** Ящик створюється серверно на
`z_ground + Config.Airdrop.height` (150 м), `FreezeEntityPosition(entity, true)`,
і **сервер** сам опускає його: `SetEntityCoords(ent, x, y, z, ...)` 10 Гц,
лінійно, `Config.Airdrop.fallS` (≈10 с). Парашут — окремий локальний
(немережевий) проп/партикл, який кожен клієнт вішає сам, побачивши
`:client:run:airdrop` (візуал не потребує синку). На землі: `z = groundZ`,
далі `ox_target` на ящику. Літак-носій — опційно, чисто декоративний,
локальний у кожного клієнта (`CreateVehicle(..., isNetwork=false)`), бо на нього
ніхто не впливає.

Цим ми прибираємо клас багів «фізика в OneSync» повністю: рухає ящик той самий
сервер, який рахує цілі.

### 4.8 Ліміти та скоуп

```lua
Config.Runtime = {
  maxConcurrentRuns = 4,        -- усього по серверу
  maxNpcPerRun      = 24,
  maxNpcTotal       = 60,       -- глобальна стеля; спавн хвилі відкладається
  cullingRadius     = 500.0,    -- SetEntityDistanceCullingRadius для конвою/гелі
  scopeRadius       = 180.0,    -- «гравець у зоні»
  abandonS          = 180,
  dormantGrace      = 300,
}
```
`SetEntityDistanceCullingRadius(entity, r)` (серверний натів) — обовʼязково для
конвою/гелікоптера, інакше вони «зникають» для гравця, що відстав.

---

## 5. Бойова поведінка педів

### 5.1 Що реально формує відчуття бою

Порядок важливості на практиці: **точність → темп вогню → рух/укриття →
дальність виявлення → HP/броня**. Кількість ворогів впливає менше, ніж їхня
точність — 4 влучні бійці страшніші за 12 «сліпих».

### 5.2 Числові регулятори

| Натів | Діапазон | Що дає | Рекоменд. коридор |
|---|---|---|---|
| `SetPedAccuracy(ped, n)` | 0–100 | базовий шанс влучити (множиться на модифікатор зброї) | 15–25 гопник, 30–45 бандит, 50–65 найманець, 70–85 спецназ |
| `SetPedShootRate(ped, n)` | 0–1000 | темп вогню; >100 прискорює помітно | 40–80 «ліниві», 100 норма, 250–500 «шквал» |
| `SetPedCombatAbility(ped, n)` | 0/1/2 | Poor/Average/Professional — тактика загалом | 0 / 1 / 2 за тиром |
| `SetPedCombatRange(ped, n)` | 0/1/2 | Near/Medium/Far — на якій дистанції тримається | 0 для ближнього бою в приміщенні, 2 для снайпера |
| `SetPedCombatMovement(ped, n)` | 0..3 | Stationary/Defensive/Offensive/Suicidal | 1 для охорони точки, 2 для штурмовиків |
| `SetPedSeeingRange(ped, f)` | 0–200 м | дальність виявлення | 45 (пасивні), 80 (насторожені), 120 (вартові) |
| `SetPedHearingRange(ped, f)` | 0–200 м | реакція на постріли | 60–120 |
| `SetPedAlertness(ped, n)` | 0..3 | 0 неуважний → 3 повна готовність | 0 до тригера, 3 після |
| `SetPedVisualFieldMinAngle/MaxAngle` | -180..180 | конус зору | -60/60 (звичайний), -90/90 (вартовий) |
| `SetPedVisualFieldPeripheralRange` | м | периферія | 20–40 |
| `SetPedArmour(ped, n)` | 0–100 | броня | 0 / 25 / 50 / 100 за тиром |
| `SetEntityMaxHealth` + `SetEntityHealth` | 100–400 | живучість (база 200) | **не задирати** вище 300: «губчасті» вороги псують відчуття |
| `SetPedSuffersCriticalHits(ped, b)` | bool | хедшот = смерть | `true` завжди (вимикати — це шлях до бул-спонжів) |
| `SetPedDropsWeaponsWhenDead(ped, b)` | bool | лут зброї з трупа | `false` — інакше місія стає фермою стволів (§8) |
| `SetPedFleeAttributes(ped, 0, false)` | — | заборона тікати | для всіх бойових |
| `SetBlockingOfNonTemporaryEvents(ped, b)` | bool | ігнорувати світові подразники | `true` до тригера (щоб не розбігалися), `false` у бою |

### 5.3 `SetPedCombatAttributes(ped, flag, bool)` — робочі прапорці

> Нумерація прапорців у GTA V стабільна, але **перевіряється на build 3570**
> одним тестовим прогоном (R7). Нижче — ті, що дійсно змінюють відчуття.

| # | Назва | Ефект / коли вмикати |
|---|---|---|
| 0 | `CanUseCover` | ✅ база для «нормального» бою; вимкнути → вороги стоять у полі |
| 1 | `CanUseVehicles` | сідають у транспорт (конвой, погоня) |
| 2 | `CanDoDrivebys` | стрільба з вікна — **обовʼязково** для конвою |
| 3 | `CanLeaveVehicle` | висаджуються при атаці; вимкнути для «водій не виходить» |
| 5 | `CanFightArmedPedsWhenNotArmed` | беззбройні лізуть у бій |
| 8 | `BlindFireInCover` | стріляють наосліп із укриття — дуже піднімає «тиск» |
| 9 | `Aggressive` | коротша дистанція зближення |
| 14 | `CanChaseTargetOnFoot` | переслідують; вимкнути для «вартовий не покидає пост» |
| 16 | `RequiresLosToShoot` | ✅ **тримати `true`** — інакше стріляють крізь стіни |
| 17 | `UseProximityFiringRate` | темп вогню зростає зблизька |
| 20 | `PerfectAccuracy` | ☠️ **не вмикати** нікому, крім «босів» — миттєва смерть гравця |
| 21 | `CanUseFrustratedAdvance` | якщо не дістає — йде вперед (не дає засісти в укритті) |
| 26 | `CanCommandeerVehicles` | віджимають авто для погоні |
| 27 | `CanFlank` | обхід із флангу — головний «розумний» прапорець |
| 28 | `SwitchToAdvanceIfCantFindCover` | не зависають без укриття |
| 34 | `UseEnemyAccuracyScaling` | точність падає з дистанцією — **вмикати**, робить бій справедливим |
| 42 | `DisableFleeFromCombat` | не тікають |
| 46 | `AlwaysFight` | ✅ базовий для будь-якого ворога (використано в `N0mad-PD/client/65_behavior.lua:56`) |
| 50 | `DisableBlindFiringInShotReactions` | менше «панічної» стрільби |

Тактичні зони: `TaskSetSphereDefensiveArea(ped, x,y,z, r)` +
`SetPedSphereDefensiveArea` — вартовий не залишає периметр
(`layout.peds[].guard`); `ClearPedDefensiveArea` при переході в переслідування.

### 5.4 Пресети для дизайнера

```lua
Config.Combat.profiles = {
  thug = {   -- вулична шпана: багато, шумно, не страшно
    accuracy=18, shootRate=60, ability=0, range=0, movement=2,
    seeing=45, hearing=70, alertness=1, armour=0, health=180,
    attrs={ [0]=true,[46]=true,[16]=true,[34]=true,[42]=true,[5]=true },
  },
  gang = {   -- основна маса: тримають укриття, обходять
    accuracy=35, shootRate=100, ability=1, range=1, movement=2,
    seeing=70, hearing=90, alertness=2, armour=25, health=200,
    attrs={ [0]=true,[8]=true,[27]=true,[28]=true,[46]=true,[16]=true,[34]=true,[42]=true,[21]=true },
  },
  merc = {   -- наймана охорона: тиск, дисципліна
    accuracy=55, shootRate=250, ability=2, range=1, movement=2,
    seeing=95, hearing=120, alertness=3, armour=50, health=220,
    attrs={ [0]=true,[8]=true,[9]=true,[27]=true,[28]=true,[21]=true,[17]=true,
            [46]=true,[16]=true,[34]=true,[42]=true,[38]=true },
  },
  swat = {   -- фінальна хвиля / зрив події
    accuracy=70, shootRate=400, ability=2, range=1, movement=2,
    seeing=120, hearing=150, alertness=3, armour=100, health=240,
    attrs={ [0]=true,[8]=true,[9]=true,[27]=true,[28]=true,[21]=true,[26]=true,
            [46]=true,[16]=true,[34]=true,[42]=true,[44]=true },
  },
  guard_static = {  -- вартовий на точці, не переслідує
    accuracy=30, shootRate=90, ability=1, range=1, movement=1,
    attrs={ [0]=true,[46]=true,[16]=true,[34]=true,[42]=true,[14]=false,[3]=false },
  },
}
```
`difficulty` пресету (1..5) множить `accuracy` (×0.8…×1.25) і `health`
(×0.9…×1.2) — дизайнер крутить одну ручку, не переписуючи профіль.

### 5.5 Застосування

`GM.ApplyCombatProfile(ped, name)` — **єдина** функція, викликається диригентом
після `RequestControl`, і **повторно** після кожної міграції. Профілі — у
`shared/combat.lua`, щоб редактор міг показати їх у списку без дублювання.

Порядок важливий: спершу `SetPedRelationshipGroupHash` +
`SetRelationshipBetweenGroups(5 /* hate */, groupEnemy, groupPlayer)`, потім
зброя, потім атрибути, і **в кінці** `TaskCombatPed`/`TaskGuard*`.

---

## 6. Редактор на місці — технічна частина

### 6.1 Привиди

```lua
local function spawnGhost(model, pos, h)
  local hash = GM.LoadModel(model)                       -- як npc.lua:7
  local ped = CreatePed(4, hash, pos.x, pos.y, pos.z, h, false, false)  -- локальний!
  SetEntityAlpha(ped, 180, false)
  SetEntityInvincible(ped, true)
  SetEntityCanBeDamaged(ped, false)
  FreezeEntityPosition(ped, true)
  SetEntityCollision(ped, false, false)
  SetBlockingOfNonTemporaryEvents(ped, true)
  SetPedCanRagdoll(ped, false)
  SetPedDefaultComponentVariation(ped)
  SetEntityAsMissionEntity(ped, true, true)              -- щоб рушій не вивантажив
  SetPedDiesWhenInjured(ped, false)
  SetModelAsNoLongerNeeded(hash)
  return ped
end
```
`isNetwork=false, netMissionEntity=false` — **критично**: привиди бачить лише
редактор, вони не потрапляють у мережу й не турбують інших гравців.
Транспорт/пропи — аналогічно (`CreateVehicle(..., false, false)`,
`SetVehicleDoorsLocked(ped, 4)`, `SetEntityAlpha`).

Підсвітка виділеного: `SetEntityDrawOutline(ent, true)` +
`SetEntityDrawOutlineColour(r,g,b,a)` (доступно з b2372+, на 3570 точно є).
Плюс `DrawMarker` під ентіті з кольором за фракцією сторони.

### 6.2 Переміщення: гізмо + фолбек

**Основний шлях — нативне гізмо.** `DrawGizmo(matrixPtr /* float[16] */, id)`
(`0xEB2EDCA2`) доступний на клієнтських білдах FiveM починаючи з b2802;
у нас `sv_enforceGameBuild 3570` → **доступний**. Патерн (як в `object_gizmo`):

```lua
local buf = require 'buffer'  -- або DataView з ox_lib
CreateThread(function()
  while editing and selected do
    local m = GetEntityMatrix(selected)          -- заповнюємо 4x4
    GM.MatrixToBuffer(m, buffer)
    if DrawGizmo(buffer:tointeger(), 'gm_gizmo') then
      GM.BufferToEntity(buffer, selected)        -- застосовуємо назад
      dirty = true
    end
    DisableControlAction(0, 24, true)            -- атака, щоб не стріляв
    Wait(0)
  end
end)
```
⚠️ **Що треба перевірити живим прогоном** (R8): гізмо перехоплює мишу — воно
працює або при закритому NUI, або при `SetNuiFocus(true,true)` +
`SetNuiFocusKeepInput(true)`; у нашому випадку React-панель `/gm_admin` має
йти у «компактний» режим (панель збоку, `pointer-events` тільки на панелі) під
час маніпуляції. Також гізмо не має публічного натіва перемикання
translate/rotate/scale — режим міняється власними клавішами ImGuizmo,
що треба емпірично звірити.

**Фолбек `Config.Editor.gizmo = false`** (і аварійний вихід, якщо гізмо
поводиться дивно):
- **Розміщення** — райкаст з камери: `GetGameplayCamCoord` +
  `GetGameplayCamRot(2)` → напрямок → `StartExpensiveSynchronousShapeTestLosProbe`
  (або `StartShapeTestLosProbe` + опитування) з маскою `1|16|256` (мапа, обʼєкти,
  транспорт), `GetShapeTestResult` → точка під прицілом; `GetGroundZFor_3dCoord`
  для просадки.
- **Клавіші:**
  | Клавіша | Дія |
  |---|---|
  | ЛКМ (у режимі розміщення) | поставити/перемістити на точку райкасту |
  | Стрілки / WASD | зсув по XY на 0.05 м (з `Shift` — 0.5 м) |
  | `PgUp`/`PgDn` | Z ±0.05 (з `Shift` — ±0.5) |
  | `Q`/`E` | heading ±2° (з `Shift` — ±15°) |
  | `G` | «прилипнути до землі» |
  | `Delete` | видалити привида |
  | `Ctrl+D` | дублювати |
  | `Ctrl+Z` | undo (стек у клієнті, 50 кроків) |
  | `Esc` | зняти виділення |

**Вибір** — подвійний: `ox_target` на привиді (пункти «Вибрати / Дублювати /
Видалити / Властивості») **і** ЛКМ по райкасту. `ox_target` зручний мишею,
райкаст — швидкий.

### 6.3 Панель властивостей

React-панель праворуч, поля залежать від типу вибраного обʼєкта:
ped → модель (пошук по списку), зброя, `combat_profile` (з `shared/combat.lua`),
броня, `stage`/`wave`, тип оборонної зони, сценарій до тригера;
veh → модель, роль, `route`, замки, розсадка;
zone → тип/радіус/лейбл; loot → проп, зона доставки.

### 6.4 Збереження без рестарту (патерн `nameteam_npcs`)

```
Адмін тисне «Зберегти»
  └─► client: серіалізація привидів → world→local відносно якоря (§2.4)
      └─► lib.callback 'N0mad-GunMission:server:admin:savePreset' {presetId, layout, locations}
          └─► server: isAdmin → валідація (ліміти, моделі з whitelist, координати в межах мапи)
              → UPDATE gm_presets SET layout=?, version=version+1, updated_by=?
              → presetsCache[id] = розібрана розкладка
              → TriggerClientEvent ':client:preset:sync', -1, {id, version, meta}
                 (лише метадані: назва/блип/вендори — повна розкладка клієнтам не потрібна)
              → TriggerClientEvent ':client:admin:saved', src   (оновити панель)
```
Ідентично `N0mad-NameTeam/server/npc.lua:87-107`: `isAdmin` → SQL → інмемори →
broadcast → нотифікація. Жодного `ensure`. Активні рани не зачіпаються (§2.5).

Вендори (`gm_vendors`) — точно той самий цикл, включно з переспавном педів на
клієнтах (`:client:vendor:sync` → `spawnAll`, дзеркало `client/npc.lua:65-81`).

### 6.5 Тест-прогін

Кнопка «Тест» у `/gm_admin`:
- `GM.StartRun(presetId, {startMode='test', is_test=1, locationId=обрана})`;
- `reward_money = 0`, `gm_rewards_log` не пишеться, кулдауни **не** нараховуються,
  dispatch у PD вимкнено (тумблер «слати dispatch» окремо);
- `Config.Editor.testInvincible` — адмін-ініціатор невразливий;
- HUD-оверлей тестового режиму: етап, лічильники цілей, живі NPC, ID диригента,
  таймери (той самий React, окремий компонент `RunDebugHud.jsx`);
- кнопки «Наступний етап» / «Убити всіх NPC» / «Стоп» — серверні події, тільки
  для `is_test=1` ранів;
- після `Стоп` — `Teardown` і повернення в режим редагування.

### 6.6 Маршрути й пул локацій у редакторі

**Режим «Маршрут».** Тумблер у панелі → ЛКМ по дорозі ставить точку:
```lua
local hit, node = GetClosestVehicleNode(p.x, p.y, p.z, 1, 3.0, 0)   -- як 58_events.lua:31
```
Точка сноупиться на дорожню ноду (з можливістю вимкнути снап для бездоріжжя).
Візуалізація: `DrawLine` між сусідніми точками, `DrawMarker` (циліндр) у кожній,
номер точки через 3D-текст; у панелі — список із полями `speed`/`style`/`wait`,
drag-and-drop для перестановки, кнопка «Проїхати маршрут» (спавнить локальний
привид-авто і жене `TaskVehicleDriveToCoordLongRange` — миттєва перевірка, що
маршрут проїжджий).

**Режим «Локації».** Список пулу з панелі: «Додати тут» (беремо серверні
координати гравця, як `npc:add`), «Телепорт до», «Вимкнути», `weight`,
`cooldown_s`, `radius`. У світі — `DrawMarker` над кожною точкою пулу + сфера
радіуса; при виборі локації сцена **перемальовується** привидами в цьому місці
(бо розкладка локальна) — миттєва перевірка, що вона всюди «сідає» коректно.
Кнопка «Перевірити пул» проганяє по всіх точках: чи є земля під кожним педом
(`GetGroundZFor_3dCoord`), чи не в стіні, чи маршрут стартує на дорозі — і
підсвічує проблемні локації червоним у списку.

---

## 7. Контракти

### 7.1 Net-події

```lua
-- Server → Client
'N0mad-GunMission:client:preset:sync'    (presets[])           -- метадані пресетів (блипи, вендори)
'N0mad-GunMission:client:vendor:sync'    (vendors[])           -- переспавн NPC-замовників
'N0mad-GunMission:client:run:announce'   ({runId, kind, coords, label, at})
'N0mad-GunMission:client:run:conduct'    (runId, roster, stageIdx, progress)  -- ТІЛЬКИ диригенту
'N0mad-GunMission:client:run:release'    (runId)               -- зняти обовʼязки диригента
'N0mad-GunMission:client:run:state'      (runId, {state, stageIdx, objectives, deadline})
'N0mad-GunMission:client:run:stage'      (runId, stageIdx, stageDef)
'N0mad-GunMission:client:run:airdrop'    (runId, netId, fromZ)  -- локальний візуал парашута
'N0mad-GunMission:client:run:end'        (runId, outcome, summary)
'N0mad-GunMission:client:admin:open'     (payload)             -- відкрити /gm_admin
'N0mad-GunMission:client:admin:saved'    (presetId, version)

-- Client → Server
'N0mad-GunMission:server:beat'           (runId, snapshot)      -- хартбіт диригента, 2 с
'N0mad-GunMission:server:armed'          (runId, ok, failed[])  -- ack розкладки
'N0mad-GunMission:server:npcDown'        (runId, netId, weaponHash)
'N0mad-GunMission:server:damage'         (runId, netId, amount) -- батч, ≤1 Гц
'N0mad-GunMission:server:objective'      (runId, objId, payload)-- заявка, сервер перевіряє
'N0mad-GunMission:server:leave'          (runId)
```

### 7.2 `lib.callback` (запит-відповідь)

```lua
-- гравець / бос / вендор
'N0mad-GunMission:server:missions:available' (opts)      -> { missions[] }  -- що доступно моїм акторам
'N0mad-GunMission:server:mission:start'      (presetId, opts) -> { ok, runId, error }
'N0mad-GunMission:server:mission:cancel'     (runId)     -> { ok, error }
'N0mad-GunMission:server:run:info'           (runId)     -> { state, stage, objectives, scoreboard }

-- адмін (/gm_admin) — кожен виклик перевіряє isAdmin окремо
'N0mad-GunMission:server:admin:listPresets'  ()          -> { presets[] }
'N0mad-GunMission:server:admin:getPreset'    (presetId)  -> { preset, access[], locations[], layout }
'N0mad-GunMission:server:admin:savePreset'   (payload)   -> { ok, version, error }
'N0mad-GunMission:server:admin:createPreset' (payload)   -> { ok, presetId }
'N0mad-GunMission:server:admin:deletePreset' (presetId)  -> { ok }
'N0mad-GunMission:server:admin:setAccess'    (presetId, rules[]) -> { ok }
'N0mad-GunMission:server:admin:locations'    (presetId, locations[]) -> { ok }
'N0mad-GunMission:server:admin:vendorAdd'    ({presetId, model, label}) -> { ok, id }  -- координати з сервера
'N0mad-GunMission:server:admin:vendorRemove' (id)        -> { ok }
'N0mad-GunMission:server:admin:testStart'    (presetId, locationId) -> { ok, runId }
'N0mad-GunMission:server:admin:testCmd'      (runId, cmd) -> { ok }   -- nextStage|killAll|stop
'N0mad-GunMission:server:admin:actors'       ()          -> { esxJobs[], ntFactions[] }  -- для селектів доступу
'N0mad-GunMission:server:admin:runs'         (filter)    -> { runs[] }  -- історія/активні
```

Команда `/gm_admin` — **серверна**, ACE-restricted (`gunmission.admin`) +
фолбек на ESX-групи, як `Config.Admin` у NameTeam.

### 7.3 Exports (server)

```lua
-- Стан і керування
exports['N0mad-GunMission']:GetActiveRuns()                      --> { {runId, presetKey, kind, coords, state, ownerKey} }
exports['N0mad-GunMission']:GetRun(runId)                        --> table|nil
exports['N0mad-GunMission']:StartMission(presetKey, opts)        --> runId|nil, err
exports['N0mad-GunMission']:CancelRun(runId, reason)             --> bool
exports['N0mad-GunMission']:IsPlayerInRun(src)                   --> runId|nil

-- Шар «актор» (корисно й іншим ресурсам)
exports['N0mad-GunMission']:GetActors(src)                       --> Actor[]
exports['N0mad-GunMission']:HasActor(src, actorKey)              --> Actor|nil
exports['N0mad-GunMission']:PayActor(actorKey, amount, reason)   --> bool

-- Хуки (реєстрація колбеків іншими ресурсами)
exports['N0mad-GunMission']:OnRunStarted(cb)   -- cb(runId, info)
exports['N0mad-GunMission']:OnRunEnded(cb)     -- cb(runId, outcome, summary)
```
Плюс серверні події для слабозвʼязаних споживачів (аналітика, N0mad-UI):
`'N0mad-GunMission:runStarted'`, `'N0mad-GunMission:runEnded'`.

### 7.4 Dispatch — абстрактний шар з адаптерами (рішення ліда Р-10)

> **Оновлено лідом.** Рушій **не** прив'язується до N0mad-PD. Уся PvPvE-логіка
> кличе внутрішній `GM.Dispatch` (4 методи: `alert`/`update`/`resolve`/`isActive`),
> а `server/dispatch.lua` мапить їх на **адаптер** із `Config.Dispatch.provider`.
> Адаптери реєструються через `GM.RegisterDispatch(name, impl)` і повертають
> непрозорий `callRef`; рушій ніде не згадує назву системи. Дефолт v1 — `native`
> (нижче), тож dispatch **знято з критичного шляху**. Розділ нижче — деталі
> адаптера `n0mad-pd`, який пишеться, лише коли обрано цей провайдер.
>
> **Вбудований адаптер `native`:** сервер шле `:client:run:announce` + блип +
> `N0mad-UI:Notify` гравцям, чий актор `kind='state'` (через `GM.GetActors`) —
> той самий код, що анонс світових подій. `resolve` знімає блип. Жодних
> зовнішніх залежностей, повний цикл алерт→розшук→виплата за зрив.

**Адаптер `n0mad-pd` — факт із коду.** `N0mad-PD/server/50_calls.lua` має все, що
треба, але **тільки як внутрішні глобали ресурсу**:
- `N0MAD_PD_CreateSystemCall(typeId, note, coords, payload, priority)` (рядок 400)
- `N0MAD_PD_CloseSystemCall(callId)` (408)
- `N0MAD_PD_OnCallAssigned(fn)` / `N0MAD_PD_OnCallClosed(fn)` (416-417)

Глобальні функції Lua **не перетинають межу ресурсу** в FiveM. `grep exports(`
по всьому N0mad-PD дає рівно два клієнтські exports (`CallForensic`, `CallTow`).
Отже **dispatch-контракту зараз не існує — його треба додати в N0mad-PD.**

**Запропонований контракт** (мінімальна правка, обгортки над наявним кодом):

```lua
-- N0mad-PD/server/50_calls.lua  (додати в кінець)

--- Створити системний виклик з іншого ресурсу.
--- @param opts table { typeId, priority?, note?, coords?={x,y,z}, createdBy?, payload? }
--- @return number|nil callId, string|nil err
exports('CreateSystemCall', function(opts)
  if type(opts) ~= 'table' then return nil, 'bad_args' end
  local s, err = createCall({
    typeId   = tostring(opts.typeId or ''),
    priority = opts.priority,
    note     = opts.note and tostring(opts.note) or nil,
    coords   = type(opts.coords) == 'table' and opts.coords or nil,
    createdBy= tostring(opts.createdBy or 'Диспетчер'),
    payload  = opts.payload,
  })
  return s and s.id or nil, err
end)

--- Закрити виклик, створений цим ресурсом.
exports('CloseSystemCall', function(callId)
  return N0MAD_PD_CloseSystemCall(tonumber(callId)) ~= nil
end)

--- Стан виклику (взяв офіцер / закрито) — для PvPvE-логіки.
exports('GetCall', function(callId) ... end)   --> {status, assignedTo} | nil
```
плюс **глобальні серверні події** замість приватних хуків
(`fireAssigned`/`fireClosed` уже викликаються в потрібних місцях):
```lua
TriggerEvent('N0mad-PD:server:callAssigned', callId, officerSrc)
TriggerEvent('N0mad-PD:server:callClosed',   callId, officerSrc)
```

**Використання в GunMission:**
```lua
if Config.Dispatch.enabled and preset.dispatch_enabled == 1
   and GetResourceState('N0mad-PD') == 'started' then
  SetTimeout(preset.dispatch_delay_s * 1000, function()
    if not runs[runId] or runs[runId].state ~= 'active' then return end
    local id = exports['N0mad-PD']:CreateSystemCall({
      typeId   = preset.dispatch_type,       -- 'shooting'|'robbery'|'wanted_spotted'
      priority = preset.dispatch_priority,
      note     = layout.dispatch and layout.dispatch.note or preset.name,
      coords   = run.anchor,
      createdBy= 'Служба 911',
      payload  = { source='N0mad-GunMission', runId=runId, presetKey=preset.preset_key },
    })
    run.pdCallId = id
  end)
end
```
`preset.dispatch_type` **має бути** одним із `Config.Calls.Types` у PD
(`shooting`, `robbery`, `wanted_spotted`, `suspicious_person`, `public_disorder`) —
валідуємо це в адмін-меню селектом, а не вільним текстом.

**Фолбек без N0mad-PD:** власний бродкаст — сервер шле `:client:run:announce`
гравцям, чий актор має `kind='state'` (через `GM.GetActors`), клієнт малює блип
+ `N0mad-UI:Notify`. Той самий код, що й для анонсу світових подій.

### 7.5 Залежності від інших ресурсів (зведення)

| Ресурс | Що беремо | Стан |
|---|---|---|
| `N0mad-NameTeam` | `GetPlayerFaction`, `GetFactionKind`, `IsFactionBoss`, `GetFactionMembers`, `RewardFaction` | ✅ є; **потрібна правка**: `gradeRank`/`gradeName` у `GetPlayerFaction` (§1.4) |
| `N0mad-Bank` | опосередковано через `RewardFaction` → `AddOrgMoney` | ✅ є |
| `esx_addonaccount` | `esx_addonaccount:getSharedAccount` для `society_*` | ✅ є |
| `N0mad-PD` | dispatch | ❌ **немає export** — контракт вище (§7.4) |
| `N0mad-PhonPad` | app «Завдання» для боса (start-режим `boss`) | потрібен bridge-файл у PhonPad, за патерном `pd_bridge.lua`/`nameteam_bridge.lua` |
| `N0mad-UI` | `Notify`, `ShowPrompt` | ✅ |
| `ox_target` | вендори, лут, зони взаємодії | ✅ |
| `ox_inventory` | лут-предмети, перевірка «вантаж у гравця» | ✅ |
| `ox_lib` | `lib.callback` | ✅ |

---

## 8. Продуктивність і безпека

### 8.1 Тіки

| Де | Частота | Умова |
|---|---|---|
| Сервер, головний тік рушія | 500 мс | є ≥1 активний ран; інакше 2000 мс |
| Сервер, семпл координат гравців | 500 мс, **один раз на тік для всіх ранів** | завжди при активних ранах |
| Сервер, планувальник | 15 с | завжди |
| Клієнт-диригент | 250 мс | тільки він, тільки поки в зоні |
| Клієнт-учасник | 1 с | у зоні: HUD, підказки, зони цілей |
| Клієнт поза зоною | **0** | тільки блипи (оновлення на подію, не в тіку) |

Жодних `Wait(0)` у продакшн-логіці. `Wait(0)` живе рівно у двох місцях:
цикл гізмо в редакторі й `DrawMarker`/`DrawLine` редактора — обидва **тільки**
поки редактор відкритий.

### 8.2 Скоуп і деспавн

- Ентіті створюються **на старті рану** цілком (не по одному при наближенні):
  серверні ентіті без гравців поруч не коштують нічого, а поетапний спавн дає
  «поп-ін» ворогів у гравця на очах.
- Хвилі — виняток: спавняться на тригері етапу.
- `SetEntityDistanceCullingRadius` для рухомих (конвой/гелі) — 500 м.
- Деспавн — **тільки** в `GM.Teardown` (одна точка). Плюс `onResourceStop`.
- `Config.Runtime.maxNpcTotal` — глобальна стеля; при досягненні планувальник
  не стартує нові рани, а хвилі відкладаються на 10 с.
- NUI: HUD місії шле `SendNUIMessage` **на зміну стану**, не в тіку (лічильники
  цілей рідко міняються); таймер тікає в React локально від `deadline`.

### 8.3 Що валідується на сервері

| Що клієнт заявляє | Як сервер перевіряє |
|---|---|
| «я вбив NPC» (`npcDown`) | (1) `netId` належить **цьому** рану; (2) `GetEntityHealth(entity) <= 0` серверним натівом; (3) заявник у межах `Config.Security.maxKillDist` (150 м) за **серверними** координатами; (4) `entities[netId].credited` ще не стоїть — **ідемпотентно**; (5) зброя з whitelist |
| «я завдав шкоди» (`damage`) | батч ≤1 Гц, сума за тік ≤ `maxDpsPerTick`; кросчек із серверною дельтою `GetEntityHealth` — сума заявок усіх гравців не може перевищити реальну втрату HP більш ніж на 10% |
| «я в зоні цілі» | ігнорується; **сервер сам** рахує `hold_zone` за серверними координатами |
| «я доставив вантаж» | сервер перевіряє серверні координати ентіті-вантажу / наявність item через `ox_inventory` server API + дистанцію до зони |
| «етап завершено» | клієнт **не може** заявити; тільки сервер |
| «я диригент» | `run.conductor.src == source` — інакше подія ігнорується мовчки + лог |
| «стартувати місію» | `CanActorStart` + кулдауни + ліміти + для `npc`-режиму серверна дистанція до вендора |
| адмін-дії | `isAdmin(src)` на **кожен** виклик, не лише при відкритті меню |

**Сервер ніколи не приймає суму нагороди від клієнта.** `reward` рахується
виключно з `gm_presets.reward_money`, `difficulty`, серверних лічильників
`gm_run_participants` і формули §3.6.

### 8.4 Анти-фарм і економіка

- Кулдаун **два рівні**: на пресет (`cooldown_s`) і на актора (`actor_cooldown_s`);
  обидва похідні від `gm_runs` → не обходяться рестартом.
- `min_players` — мінімум **різних identifier** у зоні на старті; додатково
  `Config.Security.minDistinctIps` (опційно) проти мультиакаунтів.
- Стеля виплат: `Config.Security.actorDailyCap` — сума з `gm_rewards_log`
  за 24 год на `actor_key`; при перевищенні виплата ріжеться й логується.
- `SetPedDropsWeaponsWhenDead(ped, false)` — інакше місія стає фермою зброї
  (це не «баланс», це діра в економіці).
- Лут із розкладки видається **сервером** у момент зарахування цілі
  (`ox_inventory` server API), а не підбирається з землі клієнтом.
- Кожна виплата — рядок у `gm_rewards_log` з `run_id` і `reason`; без цього
  неможливо ні знайти накрутку, ні відкалібрувати економіку.
- Rate-limit усіх net-подій: токен-бакет на `source`
  (`npcDown` 10/с, `damage` 2/с, `objective` 2/с, старт місії 1/10 с);
  перевищення → drop + лічильник у логах.

### 8.5 Логи

`Config.Debug` рівнями (як `N0MAD_PD_Debugf`): `run` (старт/етап/кінець),
`conductor` (вибір/міграція/втрата), `combat` (кіли, відхилені заявки),
`reward`, `admin` (усі зміни пресетів із `updated_by`). Відхилені валідації —
**завжди** з `source`, `runId` і причиною.

---

## 9. Технічні ризики

| # | Ризик | Чому серйозно | Що робимо |
|---|---|---|---|
| **R1** | **Диригент — єдина точка відмови AI.** Між втратою хартбіту й переобранням (до 5 с) вороги «завмирають»; при частих міграціях (гравці бігають) таски перезастосовуються постійно | Прямо ламає відчуття бою, найпомітніший гравцю дефект | Хартбіт 2 с, hysteresis (не міняти диригента, поки поточний живий і в зоні), `roster` із тактичним станом, ідемпотентні таски. **Потрібен замір на 8+ гравцях** |
| **R2** | **`GetEntityHealth`/`GetEntityCoords` серверно для серверних ентіті** можуть повертати застарілі/спавнові значення, поки ентіті не застрімлений жодним клієнтом | Уся валідація кілів і прогресу конвою стоїть на цьому | Перевірити першим прототипом. Фолбек: кросчек звітів ≥2 клієнтів + серверна перевірка з лагом 1 с |
| **R3** | **`gradeRank` відсутній у `GetPlayerFaction`** | Пресети з мін. грейдом для NT-фракцій не працюють узагалі | Правка в `N0mad-NameTeam/server/faction.lua` (§1.4) — блокер, узгодити з власником ресурсу |
| **R4** | **Конвой поза скоупом.** `deadReckon` через серверний `SetEntityCoords` може відривати пасажирів від транспорту, вʼїжджати в геометрію, ламати наступний `TaskVehicleDriveToCoord` | Ключова механіка світової події | v1 — `pause` (безпечно). `deadReckon` тільки після живого тесту з пасажирами |
| **R5** | **`SetEntityOrphanMode` / поведінка серверних ентіті без власника** | Якщо ентіті прибираються при виході останнього гравця зі скоупу — `dormant` не працює, сцена розсипається | Перевірити на серверному білді. Фолбек: `DoesEntityExist` у тіку + переспавн з поточним HP при поверненні гравця |
| **R6** | **Сироти-ентіті** після краху сервера / kill -9 | Озброєні педи назавжди на мапі | `onResourceStart` sweep: `GetAllPeds()`/`GetAllVehicles()` серверно + помітка через statebag `gm_run` при спавні → видалення всіх із нашою міткою |
| **R7** | **Номери `SetPedCombatAttributes`** на build 3570 могли зсунутися для рідковживаних прапорців | Профіль може мовчки не працювати (натів не кидає помилок) | Тестовий пресет «полігон»: по одному прапорцю, візуальна перевірка. Задокументувати підтверджений список |
| **R8** | **`DrawGizmo`**: спосіб перемикання режимів і взаємодія з NUI-фокусом не документовані | Редактор — головна фіча; без гізмо він на клавішах, що повільніше | Прототип гізмо **першим** у фазі редактора; фолбек на клавіші реалізувати **завжди** (він же — для тонкої підгонки) |
| **R9** | **Посадка гелікоптера** (`TaskHeliMission` mission 20) — нестабільна | Одна з трьох названих світових подій | Тільки перевірені пласкі майданчики в пулі + примусова посадка по таймауту (§4.7) |
| **R10** | **PvPvE-баланс vs експлойт**: крайм і PD змовляються, щоб «зливати» події | Тиха дірка в економіці | `pdDenyReward` — окреме фіксоване число, не крайм-пул; `gm_rewards_log` + звіт «пари акторів, що підозріло часто зустрічаються» |
| **R11** | **Пікові витрати спавну**: 24 педи + 6 авто серверно за один тік | Може дати хітч на сервері й у клієнтів у скоупі | Спавн батчами по 4 з `Wait(0)` між ними; `arming` існує саме для цього |
| **R12** | **Локальний простір координат** — сцена, «підігнана» під одну локацію, на іншій зависає в повітрі/в стіні | Пул локацій — сенс світових подій | Кнопка «Перевірити пул» у редакторі (§6.6) + серверна перевірка `GetGroundZFor_3dCoord` неможлива (це клієнтський натів) → перевірка робиться клієнтом адміна при збереженні й пише прапорець `validated` у локацію |

---

## 10. Відкриті питання для ліда

1. **Правка в N0mad-NameTeam (`gradeRank`/`gradeName`)** — хто її робить і коли?
   Без неї доступ по грейду для NT-фракцій не існує (тільки «бос / не бос»).
2. **Exports у N0mad-PD** (`CreateSystemCall`/`CloseSystemCall`/`GetCall` +
   події `callAssigned`/`callClosed`) — приймаємо запропонований контракт (§7.4)
   чи PD хоче інший? Це блокує PvPvE-петлю.
3. **Кредит успіху у світових подіях**: `mainShare = 0.7` за термінальну дію —
   правильна пропорція? Чи має «хто найбільше настріляв» вигравати над «хто виніс»?
   Це геймдизайнерське рішення з прямим впливом на рантайм.
4. **`PayActor` для ESX-джобів без society** (`mechanic` без `society_mechanic`):
   уся сума гравцям, чи місія просто недоступна таким акторам?
5. **Чи можуть держ-актори (PD) *запускати* місії**, чи вони тільки реагують?
   Від цього залежить, чи `gm_preset_access` треба показувати в UI для `state`-акторів.
6. **Відновлення після рестарту**: приймаємо `aborted` + без кулдауну як дефолт
   (§3.5), чи лід хоче `resumeSimple` увімкненим із першого дня?
7. **Час подій**: реальний годинник чи ігровий (`sched_clock`)? Реальний простіший
   і не залежить від ресурсу погоди; ігровий кращий для «нічних» подій.
8. **Ліміт одночасних подій** `Config.Scheduler.maxTotal` — 2, 3 чи 4? Впливає на
   `maxNpcTotal` і на серверний бюджет.
9. **Спільні кулдауни між пресетами**: чи має «конвой» блокувати «аірдроп»
   (категорія кулдауну), щоб події не сипалися пачкою?
10. **Ізоляція тестових ранів** у routing bucket — вмикати за замовчуванням
    (адмін тестує «в іншому вимірі») чи ні (щоб можна було тестувати вдвох)?

---

*Технічний дизайн N0mad-GunMission (FiveM, ESX Legacy 1.13.5, build 3570, OneSync Infinity)*
