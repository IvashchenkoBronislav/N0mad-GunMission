-- N0mad-GunMission — авто-міграція схеми (рішення Р-9). Ресурс сам створює/оновлює
-- таблиці на старті, вручну SQL запускати НЕ треба. Виставляє глобальний GMReady.
-- Патерн узгоджено з N0mad-NameTeam/server/migrate.lua.

GMReady = false

-- Розбити sql/gunmission.sql на окремі стейтменти (без рядків-коментарів) і виконати.
local function runSchemaFile()
    local raw = LoadResourceFile(GetCurrentResourceName(), 'sql/gunmission.sql')
    if not raw then
        print('^3[GunMission] sql/gunmission.sql не знайдено — пропускаю схему^0')
        return
    end
    local kept = {}
    for line in (raw .. '\n'):gmatch('(.-)\n') do
        -- прибрати коментар (-- до кінця рядка), щоб ';' у коментарі не ламав поділ
        local noComment = line:gsub('%-%-.*$', '')
        if noComment:gsub('%s', '') ~= '' then kept[#kept + 1] = noComment end
    end
    for stmt in (table.concat(kept, '\n') .. ';'):gmatch('(.-);') do
        local s = stmt:gsub('^%s+', ''):gsub('%s+$', '')
        if s ~= '' then
            local ok, err = pcall(function() MySQL.query.await(s) end)
            if not ok and Config.Debug then
                print(('^3[GunMission] SQL-стейтмент пропущено: %s^0'):format(tostring(err)))
            end
        end
    end
end

-- Додати колонку, якщо її немає (для наявних БД, що були до нових полів).
local function ensureColumn(tbl, col, def)
    local n = MySQL.scalar.await([[
        SELECT COUNT(*) FROM information_schema.COLUMNS
        WHERE TABLE_SCHEMA = DATABASE() AND TABLE_NAME = ? AND COLUMN_NAME = ?
    ]], { tbl, col })
    if (tonumber(n) or 0) == 0 then
        pcall(function()
            MySQL.query.await(('ALTER TABLE `%s` ADD COLUMN `%s` %s'):format(tbl, col, def))
        end)
        if Config.Debug then print(('[GunMission] + колонка %s.%s'):format(tbl, col)) end
    end
end

AddEventHandler('onResourceStart', function(res)
    if res ~= GetCurrentResourceName() then return end
    CreateThread(function()
        runSchemaFile()

        -- Нові колонки на наявних БД (доповнюється з еволюцією схеми).
        ensureColumn('gm_presets', 'schema_version', 'INT UNSIGNED NOT NULL DEFAULT 1')
        ensureColumn('gm_presets', 'launch_min_grade', 'INT NOT NULL DEFAULT 0')

        GMReady = true
        print('^2[GunMission] схему БД перевірено/оновлено^0')
    end)
end)

-- Хелпер для модулів: дочекатися готовності схеми перед запитами на старті.
function GMWaitReady()
    local tries = 0
    while not GMReady and tries < 200 do Wait(50); tries = tries + 1 end
end
