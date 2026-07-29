fx_version 'cerulean'
game 'gta5'

name 'N0mad-GunMission'
description 'Екшен-завдання для фракцій: конструктор місій, редактор на місці, світові події, PvPvE'
author 'N0mad'
version '0.1.0'

-- Обовʼязкові залежності (ESX-оточення). N0mad-NameTeam / N0mad-Bank / N0mad-PD /
-- ox_target перевіряються в рантаймі (GetResourceState), тож «мʼякі».
dependencies {
    'ox_lib',
    'oxmysql',
    'es_extended',
    'N0mad-UI',
}

shared_scripts {
    '@ox_lib/init.lua',
    'config.lua',
    'shared/framework.lua',
    'shared/combat.lua',
}

client_scripts {
    'client/main.lua',
    'client/run.lua',
    'client/containers.lua',
    'client/conductor.lua',
    'client/vendors.lua',
    'client/editor_ghost.lua',
    'client/editor.lua',
}

server_scripts {
    '@oxmysql/lib/MySQL.lua',
    'server/migrate.lua',
    'server/settings.lua',
    'server/discord.lua',
    'server/main.lua',
    'server/actor.lua',
    'server/dispatch.lua',
    'server/dispatch/native.lua',
    'server/dispatch/n0mad-pd.lua',
    'server/spawn.lua',
    'server/loot.lua',
    'server/air.lua',
    'server/runtime.lua',
    'server/admin.lua',
    'server/vendors.lua',
    'server/scheduler.lua',
}

ui_page 'dist/index.html'

files {
    'dist/index.html',
    'dist/**',
}

lua54 'yes'
