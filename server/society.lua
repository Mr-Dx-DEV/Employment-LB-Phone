--[[
    Society (business account) adapters for society-funded salaries.

    Verified against the installed resources:
      qb-management 2.1.0 (server/sv_boss.lua, server_exports):
        GetAccount(job)            -> number (0 when the account is unknown)
        RemoveMoney(job, amount)   -> boolean; checks the balance first and never
                                      goes below zero; single Lua thread, no
                                      yield between check and decrement
        AddMoney(job, amount)      -> no return value
      dc_banking 1.0.0: GetSocietyBalance / RemoveSocietyMoney / AddSocietyMoney
        are listed in its fxmanifest but the implementation is escrowed and the
        argument / return contract is UNDOCUMENTED. The adapter treats only a
        literal `true` as success and is reported as "unverified" by the
        conflict check. Test it on a staging server before use.

    Contract used by the payroll engine:
      Society.Debit(job, amount, reason)  -> 'debited' | 'insufficient' |
                                             'unavailable' | 'uncertain'
      Society.Credit(job, amount, reason) -> boolean (refunds)
]]

Society = {}

local F = function() return ServerConfig.Payroll.Funding or {} end

local adapters = {}

adapters['qb-management'] = {
    resource = 'qb-management',
    verified = true,
    balance = function(job)
        return exports['qb-management']:GetAccount(job)
    end,
    remove = function(job, amount)
        return exports['qb-management']:RemoveMoney(job, amount)
    end,
    add = function(job, amount)
        exports['qb-management']:AddMoney(job, amount)
        return true
    end,
}

adapters['dc_banking'] = {
    resource = 'dc_banking',
    verified = false,
    balance = function(job)
        return exports['dc_banking']:GetSocietyBalance(job)
    end,
    remove = function(job, amount, reason)
        return exports['dc_banking']:RemoveSocietyMoney(job, amount, reason)
    end,
    add = function(job, amount, reason)
        return exports['dc_banking']:AddSocietyMoney(job, amount, reason)
    end,
}

adapters['custom'] = {
    resource = nil,
    verified = true,
    balance = function(job)
        local c = F().Custom
        return c and c.balance and c.balance(job) or nil
    end,
    remove = function(job, amount, reason)
        local c = F().Custom
        return c and c.remove and c.remove(job, amount, reason) or false
    end,
    add = function(job, amount, reason)
        local c = F().Custom
        return c and c.add and c.add(job, amount, reason) or false
    end,
}

local function current()
    local name = F().Adapter or 'qb-management'
    return adapters[name], name
end

---@return boolean available, string detail
function Society.Available()
    local a, name = current()
    if not a then return false, ('unknown adapter "%s"'):format(tostring(name)) end
    if a.resource and GetResourceState(a.resource) ~= 'started' then
        return false, ('%s is not started'):format(a.resource)
    end
    return true, a.verified and name or (name .. ' (unverified API)')
end

function Society.Verified()
    local a = current()
    return a ~= nil and a.verified == true
end

---Integer balance, or nil when the adapter cannot tell.
function Society.Balance(job)
    local a = current()
    if not a or not Society.Available() then return nil end
    local ok, v = pcall(a.balance, job)
    v = ok and tonumber(v) or nil
    return v and math.floor(v) or nil
end

---Take `amount` from the job's society account.
function Society.Debit(job, amount, reason)
    local a = current()
    if not a or not Society.Available() then return 'unavailable' end
    amount = math.floor(amount)
    if amount <= 0 then return 'insufficient' end

    -- Pre-check (read only). The adapter's own remove is the final guard.
    local bal = Society.Balance(job)
    if bal ~= nil and bal < amount then return 'insufficient' end

    local ok, res = pcall(a.remove, job, amount, reason)
    if not ok then
        Utils.Error(('society debit for %s threw: %s'):format(job, tostring(res)))
        return 'uncertain'
    end
    if res == true then return 'debited' end
    return 'insufficient'
end

---Give `amount` back to the job's society account (refund of a debit).
function Society.Credit(job, amount, reason)
    local a = current()
    if not a or not Society.Available() then return false end
    local ok, res = pcall(a.add, job, math.floor(amount), reason)
    if not ok then
        Utils.Error(('society refund for %s threw: %s'):format(job, tostring(res)))
        return false
    end
    return res ~= false
end
