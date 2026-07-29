-- Bridge-шар: детект фреймворку + лукап identifier/джоба/грошей.
-- v0.1 — ESX Legacy; QB/ox — заглушки на майбутнє (патерн NameTeam/PhonPad).

Framework = {}
Framework.type = 'standalone'

if Config.Framework == 'auto' then
    if GetResourceState('es_extended') ~= 'missing' then
        Framework.type = 'esx'
    elseif GetResourceState('qb-core') ~= 'missing' then
        Framework.type = 'qbcore'
    elseif GetResourceState('ox_core') ~= 'missing' then
        Framework.type = 'ox'
    end
else
    Framework.type = Config.Framework
end

local ESX
local function getESX()
    if not ESX and Framework.type == 'esx' then
        ESX = exports['es_extended']:getSharedObject()
    end
    return ESX
end
Framework.GetESX = getESX

-- Серверні хелпери (тільки на сервері).
if not IsDuplicityVersion() then return end

function Framework.GetIdentifier(source)
    if Framework.type == 'esx' then
        local xP = getESX() and getESX().GetPlayerFromId(source)
        return xP and xP.identifier or nil
    end
    return nil
end

-- Повна інформація про джоб: name, grade, grade_label, label, type, onDuty, maxGrade.
function Framework.GetJobInfo(source)
    if Framework.type == 'esx' then
        local xP = getESX() and getESX().GetPlayerFromId(source)
        if not xP then return nil end
        local job = xP.getJob and xP.getJob()
        if not job then return nil end
        local maxGrade = 0
        local jobs = getESX().GetJobs and getESX().GetJobs()
        if jobs and jobs[job.name] and jobs[job.name].grades then
            for g in pairs(jobs[job.name].grades) do
                local gi = tonumber(g) or 0
                if gi > maxGrade then maxGrade = gi end
            end
        end
        return {
            name = job.name, grade = job.grade or 0,
            grade_label = job.grade_label, label = job.label,
            type = job.type, onDuty = job.onDuty ~= false, maxGrade = maxGrade,
        }
    end
    return nil
end

function Framework.GetGroup(source)
    if Framework.type == 'esx' then
        local xP = getESX() and getESX().GetPlayerFromId(source)
        return xP and xP.getGroup and xP.getGroup() or nil
    end
    return nil
end

-- Видати гроші на рахунок ('money'|'bank'). true, якщо видано.
function Framework.AddMoney(source, account, amount)
    amount = math.floor(tonumber(amount) or 0)
    if amount <= 0 then return true end
    if Framework.type == 'esx' then
        local xP = getESX() and getESX().GetPlayerFromId(source)
        if not xP then return false end
        xP.addAccountMoney(account, amount)
        return true
    end
    return false
end

-- Списати гроші з рахунку. true, якщо списано.
function Framework.ChargeMoney(source, account, amount)
    amount = math.floor(tonumber(amount) or 0)
    if amount <= 0 then return true end
    if Framework.type == 'esx' then
        local xP = getESX() and getESX().GetPlayerFromId(source)
        if not xP or not xP.getAccount then return false end
        local acc = xP.getAccount(account)
        if not acc or (acc.money or 0) < amount then return false end
        xP.removeAccountMoney(account, amount)
        return true
    end
    return false
end

-- Додати гроші у ESX society-рахунок (esx_addonaccount). true, якщо додано.
function Framework.AddSociety(societyName, amount)
    amount = math.floor(tonumber(amount) or 0)
    if amount <= 0 then return true end
    if Framework.type ~= 'esx' then return false end
    if GetResourceState('esx_addonaccount') == 'missing' then return false end
    local done = false
    TriggerEvent('esx_addonaccount:getSharedAccount', societyName, function(acc)
        if acc then acc.addMoney(amount); done = true end
    end)
    return done
end
