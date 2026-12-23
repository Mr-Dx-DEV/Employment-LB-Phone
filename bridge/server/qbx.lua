--[[
    QBox adapter.

    Written against the documented qbx_core server API
    (https://docs.qbox.re/resources/qbx_core/exports/server). It is NOT
    exercised on the current server (which runs qb-core) and must be
    integration-tested after a QBox migration. See docs/INTEGRATION.md.

    Membership source: qbx_core native multijob (PlayerData.jobs, a map of
    jobName -> grade). Hiring stays with qbx_core / qbx_management
    (AddPlayerToJob / RemovePlayerFromJob). Switching uses
    SetPlayerPrimaryJob, duty uses SetJobDuty.
]]

if Bridge.Framework ~= 'qbx' then return end

local coreName = Config.Resources.qbx
local qbx = exports[coreName]

local function getPlayer(src)
    src = tonumber(src)
    if not src then return nil end
    local ok, p = pcall(function() return qbx:GetPlayer(src) end)
    return ok and p or nil
end

function Bridge.Ready()
    return GetResourceState(coreName) == 'started'
end

function Bridge.MembershipProvider()
    return 'qbx_core native multijob'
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

local function readJob(name)
    -- qbx_core exposes GetJob/GetJobs as shared exports.
    local ok, def = pcall(function() return qbx:GetJob(name) end)
    if ok and type(def) == 'table' then return def end
    ok, def = pcall(function() return qbx:GetJobs() end)
    if ok and type(def) == 'table' then return def[name] end
    return nil
end

function Bridge.GetJobDef(name)
    if not Utils.IsValidJobName(name) then return nil end
    local def = readJob(name)
    if type(def) ~= 'table' or type(def.grades) ~= 'table' then return nil end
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
        label = def.label or name,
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
        payment = math.max(0, math.floor(tonumber(job.payment) or tonumber(grade.payment) or 0)),
        onduty = job.onduty == true,
        isboss = job.isboss == true,
    }
end

function Bridge.GetMemberships(src)
    local p = getPlayer(src)
    if not p or not p.PlayerData then return {}, false end
    local list, seen = {}, {}
    for name, grade in pairs(p.PlayerData.jobs or {}) do
        if Utils.IsValidJobName(name) then
            seen[name] = true
            list[#list + 1] = { name = name, grade = tonumber(grade) or 0 }
        end
    end
    local primary = p.PlayerData.job
    if primary and primary.name and not seen[primary.name] then
        list[#list + 1] = { name = primary.name, grade = tonumber(primary.grade and primary.grade.level) or 0 }
    end
    return list, true
end

function Bridge.SetPrimaryJob(src, name)
    local cid = Bridge.GetCitizenId(src)
    if not cid then return false end
    local ok = pcall(function() qbx:SetPlayerPrimaryJob(cid, name) end)
    return ok
end

function Bridge.RemoveMembership(src, name)
    local cid = Bridge.GetCitizenId(src)
    if not cid then return false end
    local ok = pcall(function() qbx:RemovePlayerFromJob(cid, name) end)
    return ok
end

function Bridge.SetDuty(src, onDuty)
    local ok = pcall(function() qbx:SetJobDuty(src, onDuty == true) end)
    return ok
end

function Bridge.GetBalance(src, account)
    local p = getPlayer(src)
    local m = p and p.PlayerData and p.PlayerData.money
    local v = m and tonumber(m[account])
    return v and math.floor(v) or nil
end

---See bridge/server/qb.lua Bridge.Deposit for the outcome contract.
---UNTESTED on this server (qbx_core is not installed).
function Bridge.Deposit(src, account, amount, reason)
    local before = Bridge.GetBalance(src, account)
    if not before then return 'rejected', 'player_or_account_missing' end
    local ok, res = pcall(function() return qbx:AddMoney(src, account, amount, reason) end)
    local after = Bridge.GetBalance(src, account)
    local delta = after and (after - before) or nil
    if ok and res == true then return 'paid', delta ~= amount and ('balance_delta_%s'):format(tostring(delta)) or nil end
    if delta == amount then return 'paid', 'verified_by_balance' end
    if delta == 0 then return 'rejected', ok and 'framework_refused' or 'framework_error' end
    return 'uncertain', ('call_%s_delta_%s'):format(ok and 'returned' or 'errored', tostring(delta))
end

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
    if p and p.Functions and p.Functions.Save then pcall(p.Functions.Save) end
end

function Bridge.GetLoadedPlayers()
    local out = {}
    for _, id in ipairs(GetPlayers()) do
        local src = tonumber(id)
        if src and getPlayer(src) then out[#out + 1] = src end
    end
    return out
end

---qbx_core's paycheck configuration is not exposed through an API, so it
---cannot be verified. The administrator must acknowledge it in config.
function Bridge.FrameworkPaycheck()
    if ServerConfig.Payroll.QbxFrameworkPaycheckDisabledAck then
        return false, ServerConfig.Observe.FallbackIntervalMinutes, 'acknowledged as disabled in config (unverified)'
    end
    return true, ServerConfig.Observe.FallbackIntervalMinutes, 'qbx_core paycheck assumed enabled'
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

AddEventHandler('QBCore:Server:SetDuty', function(src)
    src = tonumber(src)
    if src then Bridge.Emit('job', src) end
end)

AddEventHandler('qbx_core:server:onGroupUpdate', function(src)
    src = tonumber(src)
    if src then Bridge.Emit('groups', src) end
end)

AddEventHandler('QBCore:Server:OnMoneyChange', function(src, account, amount, op, reason)
    src = tonumber(src)
    if src then Bridge.Emit('money', src, account, tonumber(amount) or 0, op, reason) end
end)
