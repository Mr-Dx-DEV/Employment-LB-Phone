--[[
    Framework bridge (server).

    Every framework call made by neon_employment goes through `Bridge`.
    Adapters (bridge/server/qb.lua, bridge/server/qbx.lua) fill in the
    functions below when their framework is selected.

    Interface (all server-side):
      Bridge.Framework                      'qb' | 'qbx' | nil
      Bridge.Ready()                        -> boolean
      Bridge.GetCitizenId(src)              -> string|nil
      Bridge.GetCharacterName(src)          -> string
      Bridge.GetPrimaryJob(src)             -> JobState|nil
      Bridge.GetJobDef(name)                -> JobDef|nil
      Bridge.GetMemberships(src)            -> { {name, grade}, ... } (authoritative),
                                            complete:boolean (false = the list could not be read in full)
      Bridge.SetPrimaryJob(src, name, grade)-> boolean
      Bridge.RemoveMembership(src, name)    -> boolean (resignation; caller verifies)
      Bridge.SetDuty(src, onDuty)           -> boolean
      Bridge.AddMoney(src, account, amount, reason) -> boolean (legacy)
      Bridge.Deposit(src, account, amount, reason)  -> 'paid'|'rejected'|'uncertain', detail
      Bridge.GetBalance(src, account)       -> integer|nil (fresh read)
      Bridge.GetMetadata(src, key)          -> any
      Bridge.SavePlayer(src)
      Bridge.GetLoadedPlayers()             -> { src, ... }
      Bridge.FrameworkPaycheck()            -> enabled:boolean, intervalMinutes:number, detail:string
      Bridge.MembershipProvider()           -> string (for diagnostics)

    JobState = { name, label, type, grade, gradeName, payment, onduty, isboss }
    JobDef   = { name, label, type, defaultDuty, grades = { [level] = { name, payment, isboss } } }

    Events emitted to the core (Bridge.On(name, fn)):
      'loaded'  (src)                      character fully loaded
      'unload'  (src)                      character logged out / dropped
      'job'     (src)                      primary job or duty changed (re-read state!)
      'groups'  (src)                      membership changed (qbx only)
      'money'   (src, account, amount, op, reason)
]]

Bridge = {
    Framework = nil,
    handlers = {},
}

function Bridge.On(name, fn)
    Bridge.handlers[name] = Bridge.handlers[name] or {}
    local list = Bridge.handlers[name]
    list[#list + 1] = fn
end

function Bridge.Emit(name, ...)
    local list = Bridge.handlers[name]
    if not list then return end
    for i = 1, #list do
        local ok, err = pcall(list[i], ...)
        if not ok then Utils.Error(('bridge handler "%s" failed: %s'):format(name, err)) end
    end
end

--[[
    NOTE ON FRAMEWORK EVENTS
    Some installed resources register framework server events as *net*
    events (snipe-multijob does RegisterNetEvent('QBCore:Server:OnJobUpdate')),
    which means a client could fire them. neon_employment therefore treats
    every framework event purely as a hint: it never uses the payload, it
    re-reads the authoritative state from the framework instead. Money hints
    used by observe mode are cross-checked against the expected framework
    paycheck amount before being recorded (server/payroll.lua).
]]

local function detect()
    local wanted = Config.Framework
    local qbx = GetResourceState(Config.Resources.qbx)
    local qb = GetResourceState(Config.Resources.qb)

    if wanted == 'qbx' or (wanted == 'auto' and (qbx == 'started' or qbx == 'starting')) then
        return 'qbx'
    end
    if wanted == 'qb' or (wanted == 'auto' and (qb == 'started' or qb == 'starting')) then
        return 'qb'
    end
    return nil
end

Bridge.Framework = detect()

if not Bridge.Framework then
    Utils.Error('No supported framework found (qbx_core / qb-core). neon_employment will stay idle.')
end

-- Defaults so callers never index nil functions.
local noop = function() return nil end
for _, fn in ipairs({ 'GetCitizenId', 'GetPrimaryJob', 'GetJobDef', 'GetMetadata', 'SavePlayer' }) do
    Bridge[fn] = noop
end
Bridge.Ready = function() return false end
Bridge.GetCharacterName = function() return 'Unknown' end
Bridge.GetMemberships = function() return {} end
Bridge.SetPrimaryJob = function() return false end
Bridge.RemoveMembership = function() return false end
Bridge.SetDuty = function() return false end
Bridge.AddMoney = function() return false end
Bridge.Deposit = function() return 'rejected', 'no_framework' end
Bridge.GetBalance = function() return nil end
Bridge.GetLoadedPlayers = function() return {} end
Bridge.FrameworkPaycheck = function() return true, 0, 'unknown framework' end
Bridge.MembershipProvider = function() return 'none' end
