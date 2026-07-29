-- N0mad-GunMission — 7 канонічних бойових профілів (§11, рішення K-1).
-- Shared: сервер валідує, диригент застосовує, редактор показує список.
-- Числа — з GAMEPLAY §5.1; прапорці attrs — з TECH §5.3 (перевірити на build 3570, R7).
--
-- attrs — мапа SetPedCombatAttributes: [flag]=bool.
-- Ключові прапорці: 0 CanUseCover · 2 CanDoDrivebys · 8 BlindFireInCover ·
-- 9 Aggressive · 16 RequiresLosToShoot(true!) · 20 PerfectAccuracy(лише boss) ·
-- 21 FrustratedAdvance · 27 CanFlank · 28 SwitchToAdvanceIfCantFindCover ·
-- 34 UseEnemyAccuracyScaling(true — справедливо) · 42 DisableFleeFromCombat · 46 AlwaysFight.

Combat = {}

-- Порядок для UI редактора (палітра «Вороги»).
Combat.order = { 'thug', 'guard', 'soldier', 'pro', 'sniper', 'breacher', 'boss' }

Combat.profiles = {
    thug = {   -- вулична шпана: багато, шумно, не страшно
        label = "М'ясо",
        accuracy = 25, shootRate = 60, ability = 0, range = 0, movement = 2,
        seeing = 45, hearing = 70, alertness = 1, armour = 0, health = 120,
        weapons = { 'WEAPON_PISTOL', 'WEAPON_SAWNOFFSHOTGUN', 'WEAPON_MICROSMG' },
        attrs = { [0]=true, [46]=true, [16]=true, [34]=true, [42]=true, [5]=true },
    },
    guard = {  -- вартовий: патрулює, тримає точку, не переслідує
        label = 'Охоронець',
        accuracy = 40, shootRate = 90, ability = 1, range = 1, movement = 1,
        seeing = 55, hearing = 80, alertness = 1, armour = 20, health = 160,
        weapons = { 'WEAPON_PISTOL', 'WEAPON_SMG' },
        attrs = { [0]=true, [46]=true, [16]=true, [34]=true, [42]=true, [14]=false, [3]=false },
    },
    soldier = {  -- базова одиниця складності: укриття, перебіжки
        label = 'Боєць',
        accuracy = 55, shootRate = 100, ability = 1, range = 1, movement = 2,
        seeing = 70, hearing = 90, alertness = 2, armour = 40, health = 200,
        weapons = { 'WEAPON_SMG', 'WEAPON_ASSAULTRIFLE' },
        attrs = { [0]=true, [8]=true, [27]=true, [28]=true, [46]=true, [16]=true,
                  [34]=true, [42]=true, [21]=true },
    },
    pro = {   -- професіонал: тиск, фланг, броня. Маркер «дорога місія», не в T1
        label = 'Професіонал',
        accuracy = 75, shootRate = 250, ability = 2, range = 1, movement = 2,
        seeing = 95, hearing = 120, alertness = 3, armour = 100, health = 200,
        weapons = { 'WEAPON_CARBINERIFLE', 'WEAPON_SPECIALCARBINE' },
        attrs = { [0]=true, [8]=true, [9]=true, [27]=true, [28]=true, [21]=true,
                  [17]=true, [46]=true, [16]=true, [34]=true, [42]=true },
    },
    sniper = {  -- контролює двір з даху/вікна, статичний, дистанція
        label = 'Снайпер',
        accuracy = 90, shootRate = 60, ability = 2, range = 2, movement = 1,
        seeing = 160, hearing = 60, alertness = 3, armour = 0, health = 150,
        weapons = { 'WEAPON_MARKSMANRIFLE' },
        attrs = { [0]=true, [16]=true, [34]=false, [42]=true, [46]=true, [14]=false },
    },
    breacher = {  -- дробовик, суне вперед, ламає позиційну гру. Не раніше 3-ї хвилі
        label = 'Штурмовик',
        accuracy = 60, shootRate = 300, ability = 2, range = 0, movement = 2,
        seeing = 60, hearing = 100, alertness = 3, armour = 100, health = 250,
        weapons = { 'WEAPON_PUMPSHOTGUN', 'WEAPON_ASSAULTSHOTGUN' },
        attrs = { [0]=true, [9]=true, [21]=true, [28]=true, [46]=true, [16]=true,
                  [42]=true, [5]=true },
    },
    boss = {  -- фінал: унікальна модель, гарантований дроп, відходить на 40% HP
        label = 'Бос',
        accuracy = 80, shootRate = 400, ability = 2, range = 1, movement = 2,
        seeing = 120, hearing = 150, alertness = 3, armour = 100, health = 600,
        weapons = { 'WEAPON_HEAVYRIFLE', 'WEAPON_COMBATMG' },
        attrs = { [0]=true, [8]=true, [9]=true, [27]=true, [28]=true, [21]=true,
                  [26]=true, [46]=true, [16]=true, [42]=true },
        scaleWithPlayers = false,
    },
}

-- Список для NUI (палітра/інспектор редактора).
function Combat.list()
    local out = {}
    for _, id in ipairs(Combat.order) do
        local p = Combat.profiles[id]
        out[#out + 1] = { id = id, label = p.label, health = p.health,
                          armour = p.armour, accuracy = p.accuracy }
    end
    return out
end
