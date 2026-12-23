--[[
    QBCore adapter (verified against the installed qb-core 1.3.0 and
    snipe-multijob 1.3.5).

    Membership source:
      * snipe-multijob started -> rows of `snipe_multijob` (identifier = citizenid)
        are the authoritative job memberships. neon_employment only READS this
        table; hiring/firing stays with snipe-multijob / boss menus.
      * otherwise              -> only the primary job (QBCore has no native multijob).

    Switching the active job uses Player.Functions.SetJob(job, grade) with the
    grade stored by the membership provider. snipe-multijob observes the
    resulting QBCore:Server:OnJobUpdate itself, so its records stay in sync.
]]

if Bridge.Framework ~= 'qb' then return end

local coreName = Config.Resources.qb
local snipeName = Config.Resources.snipeMultijob

-- Only the Functions table (the full core object is large). Fetched lazily so
-- a late qb-core start does not break this file.
local QBCore

local function core()
    if not QBCore and GetResourceState(coreName) == 'started' then
        local ok, obj = pcall(function() return exports[coreName]:GetCoreObject({ 'Functions' }) end)
        if ok and type(obj) == 'table' and obj.Functions then QBCore = obj end
    end
    return QBCore
end

local function getPlayer(src)
    src = tonumber(src)
    local c = core()
    if not src or not c then return nil end
    local ok, p = pcall(c.Functions.GetPlayer, src)
    return ok and p or nil
end

local function snipeActive()
    return GetResourceState(snipeName) == 'started'
end

function Bridge.Ready()
    return GetResourceState(coreName) == 'started'
end

function Bridge.MembershipProvider()
    return snipeActive() and snipeName or 'qb-core (primary job only)'
end

function Bridge.GetCitizenId(src)
    local p = getPlayer(src)
    return p and p.PlayerData and p.PlayerData.citizenid or nil
end

function Bridge.GetCharacterName(src)
    local p = getPlayer(src)
    local ci = p and p.PlayerData and p.PlayerData.charinfo
    if ci then return ('%s %s'):format(ci.firstname or '', ci.lastname or '') end
    return GetPlayerName(src) or 'Unknown'
end

---@return table|nil
function Bridge.GetJobDef(name)
    if not Utils.IsValidJobName(name) then return nil end
    -- qb-core GetShared returns the whole namespace when the item is missing,
    -- so validate the shape before trusting it.
    local ok, def = pcall(function() return exports[coreName]:GetShared('Jobs', name) end)
    if not ok or type(def) ~= 'table' or type(def.grades) ~= 'table' or type(def.label) ~= 'string' then
        return nil
    end
    local grades = {}
    for k, g in pairs(def.grades) do
        local level = tonumber(k)
        if level and type(g) == 'table' then
            grades[level] = {
                name = g.name or tostring(level),
                payment = math.max(0, math.floor(tonumber(g.payment) or 0)),
                isboss = g.isboss == true,
            }
        end
    end
    return {
        name = name,
        label = def.label,
        type = def.type,
        defaultDuty = def.defaultDuty,
        offDutyPay = def.offDutyPay == true,
        grades = grades,
    }
end

function Bridge.GetPrimaryJob(src)
    local p = getPlayer(src)
    local job = p and p.PlayerData and p.PlayerData.job
    if not job or not job.name then return nil end
    local grade = job.grade or {}
    return {
        name = job.name,
        label = job.label or job.name,
        type = job.type,
        grade = tonumber(grade.level) or 0,
        gradeName = grade.name or '',
        payment = math.max(0, math.floor(tonumber(grade.payment) or tonumber(job.payment) or 0)),
        onduty = job.onduty == true,
        isboss = job.isboss == true or grade.isboss == true,
    }
end

function Bridge.GetMemberships(src)
    local p = getPlayer(src)
    if not p or not p.PlayerData then return {}, false end
    local cid = p.PlayerData.citizenid
    local primary = p.PlayerData.job
    local list, seen, complete = {}, {}, true

    if snipeActive() then
        local rows = MySQL.query.await('SELECT job, MAX(grade) AS grade FROM snipe_multijob WHERE identifier = ? GROUP BY job', { cid })
        complete = rows ~= nil
        for _, row in ipairs(rows or {}) do
            if Utils.IsValidJobName(row.job) and not seen[row.job] then
                seen[row.job] = true
                list[#list + 1] = { name = row.job, grade = tonumber(row.grade) or 0 }
            end
        end
    end

    -- The primary job is always a membership; its live grade wins.
    if primary and primary.name then
        local level = tonumber(primary.grade and primary.grade.level) or 0
        if seen[primary.name] then
            for i = 1, #list do
                if list[i].name == primary.name then list[i].grade = level end
            end
        else
            list[#list + 1] = { name = primary.name, grade = level }
        end
    end

    return list, complete
end

function Bridge.SetPrimaryJob(src, name, grade)
    local p = getPlayer(src)
    if not p then return false end
    local ok, res = pcall(p.Functions.SetJob, name, grade)
    return ok and res ~= false
end

---Resignation. With snipe-multijob: its documented export
---RemoveJob(source, identifier, job). If the job is still the primary job
---afterwards, the character is set to unemployed (QBCore has no other way to
---leave a primary job). The caller re-reads memberships to verify.
function Bridge.RemoveMembership(src, name)
    local p = getPlayer(src)
    if not p or not p.PlayerData then return false end
    local cid = p.PlayerData.citizenid

    if snipeActive() then
        local ok, err = pcall(function() exports[snipeName]:RemoveJob(src, cid, name) end)
        if not ok then
            Utils.Error(('snipe-multijob RemoveJob failed: %s'):format(err))
            return false
        end
    end

    local primary = Bridge.GetPrimaryJob(src)
    if primary and primary.name == name then
        local ok, res = pcall(p.Functions.SetJob, 'unemployed', 0)
        if not ok or res == false then return false end
    end
    return true
end

function Bridge.SetDuty(src, onDuty)
    local p = getPlayer(src)
    if not p then return false end
    local ok = pcall(p.Functions.SetJobDuty, onDuty == true)
    if not ok then return false end
    -- Mirror qb-core's own QBCore:ToggleDuty so other resources
    -- (jobs_creator, snipe-multijob, lb-phone services, ...) see the change.
    TriggerEvent('QBCore:Server:SetDuty', src, onDuty == true)
    TriggerClientEvent('QBCore:Client:SetDuty', src, onDuty == true)
    return true
end

---Current balance of an account, read fresh from qb-core (objects returned
---through exports are copies, so this re-fetches every time).
function Bridge.GetBalance(src, account)
    local p = getPlayer(src)
    local m = p and p.PlayerData and p.PlayerData.money
    local v = m and tonumber(m[account])
    return v and math.floor(v) or nil
end

---Deposit through the framework API (never SQL). The outcome is verified:
---  'paid'      qb-core returned true (it only does so after crediting), or
---              the balance moved by exactly `amount`
---  'rejected'  nothing was credited (balance unchanged)
---  'uncertain' cannot be proven either way -> reconciliation, never retried
---qb-core 1.3.0 Player:AddMoney updates the balance synchronously before it
---fires its events, so before/after reads in this thread are meaningful.
---@return string outcome, string|nil detail
function Bridge.Deposit(src, account, amount, reason)
    local p = getPlayer(src)
    if not p or not p.Functions then return 'rejected', 'player_not_loaded' end
    local before = Bridge.GetBalance(src, account)
    if not before then return 'rejected', 'account_missing' end

    local ok, res = pcall(p.Functions.AddMoney, account, amount, reason)
    local after = Bridge.GetBalance(src, account)
    local delta = after and (after - before) or nil

    if ok and res == true then
        if delta ~= amount then
            -- Credited per the framework; another handler moved money too.
            return 'paid', ('balance_delta_%s'):format(tostring(delta))
        end
        return 'paid'
    end
    if delta == amount then return 'paid', 'verified_by_balance' end
    if delta == 0 then return 'rejected', ok and 'framework_refused' or 'framework_error' end
    return 'uncertain', ('call_%s_delta_%s'):format(ok and 'returned' or 'errored', tostring(delta))
end

---Legacy boolean helper (not used for payroll).
function Bridge.AddMoney(src, account, amount, reason)
    return (Bridge.Deposit(src, account, amount, reason)) == 'paid'
end

function Bridge.GetMetadata(src, key)
    local p = getPlayer(src)
    local md = p and p.PlayerData and p.PlayerData.metadata
    return md and md[key]
end

function Bridge.SavePlayer(src)
    local p = getPlayer(src)
    if p then pcall(p.Functions.Save) end
end

function Bridge.GetLoadedPlayers()
    local out = {}
    for _, id in ipairs(GetPlayers()) do
        local src = tonumber(id)
        if src and getPlayer(src) then out[#out + 1] = src end
    end
    return out
end

---qb-core's paycheck loop cannot be stopped from outside. Patch 01
---(docs/patches/01-qb-core-paycheck-toggle.patch) adds
---QBCore.Config.Money.PayCheckEnabled, read from the convar
---`qb_paycheck_enabled`. Unpatched = enabled.
function Bridge.FrameworkPaycheck()
    local ok, core = pcall(function() return exports[coreName]:GetCoreObject({ 'Config' }) end)
    if not ok or type(core) ~= 'table' or not core.Config or not core.Config.Money then
        return true, ServerConfig.Observe.FallbackIntervalMinutes, 'qb-core config unreadable'
    end
    local money = core.Config.Money
    local interval = tonumber(money.PayCheckTimeOut) or ServerConfig.Observe.FallbackIntervalMinutes
    if money.PayCheckEnabled == false then
        return false, interval, 'disabled by patch 01 (qb_paycheck_enabled=false)'
    end
    if money.PayCheckEnabled == nil then
        return true, interval, 'qb-core is not patched (PayCheckEnabled missing)'
    end
    return true, interval, 'enabled (qb_paycheck_enabled=true)'
end

---------------------------------------------------------------------------
-- Framework events -> core (hints only; state is always re-read)
---------------------------------------------------------------------------
AddEventHandler('QBCore:Server:PlayerLoaded', function(player)
    local src = player and player.PlayerData and tonumber(player.PlayerData.source)
    if src then Bridge.Emit('loaded', src) end
end)

AddEventHandler('QBCore:Server:OnPlayerUnload', function(src)
    src = tonumber(src)
    if src then Bridge.Emit('unload', src) end
end)

AddEventHandler('QBCore:Server:OnJobUpdate', function(src)
    src = tonumber(src)
    if src then Bridge.Emit('job', src) end
end)

AddEventHandler('QBCore:Server:OnMoneyChange', function(src, account, amount, op, reason)
    src = tonumber(src)
    if src then Bridge.Emit('money', src, account, tonumber(amount) or 0, op, reason) end
end)
