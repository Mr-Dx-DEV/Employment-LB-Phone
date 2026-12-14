--[[
    Payroll conflict detection (managed mode safety interlock).

    Managed mode never pays while a BLOCKING conflict exists:
      framework_paycheck    qb-core / qbx_core still runs its own paycheck loop
      unreviewed_payroll    a known payroll resource is started and not reviewed
      society_unavailable   society funding configured but the adapter is down
      invalid_config        unusable payroll configuration
    Warnings are reported but do not block:
      society_unverified    the selected society adapter's API is unverified
      payroll_resource      a reviewed payroll resource is running (its jobs
                            are excluded from on-duty salary)

    Nothing here changes another resource. Fixes are documented in
    docs/INTEGRATION.md and docs/PAYROLL.md.
]]

Conflicts = {}

local P = ServerConfig.Payroll

local function started(res)
    local s = GetResourceState(res)
    return s == 'started' or s == 'starting'
end

local function usesSociety()
    local f = P.Funding or {}
    if f.Default == 'society' then return true end
    for _, rule in pairs(P.JobOverrides or {}) do
        if type(rule) == 'table' and rule.funding == 'society' then return true end
    end
    return false
end

---Jobs that never get on-duty salary: ExcludedJobs plus every job listed by
---a known payroll system (listed = paid elsewhere, whether or not running).
function Conflicts.ExcludedJobs()
    local out = {}
    for job, v in pairs(P.ExcludedJobs or {}) do
        if v then out[job] = 'config' end
    end
    for _, sys in ipairs(P.KnownPayrollSystems or {}) do
        for _, job in ipairs(sys.jobs or {}) do
            out[job] = out[job] or sys.resource
        end
    end
    return out
end

---@return table list { { code, detail, blocking } ... }
function Conflicts.Check()
    local list = {}
    local function add(code, detail, blocking)
        list[#list + 1] = { code = code, detail = detail, blocking = blocking == true }
    end

    local fwEnabled, _, fwDetail = Bridge.FrameworkPaycheck()
    if fwEnabled then
        add('framework_paycheck', fwDetail, true)
    end

    for _, sys in ipairs(P.KnownPayrollSystems or {}) do
        if type(sys) == 'table' and type(sys.resource) == 'string' and started(sys.resource) then
            if sys.reviewed ~= true then
                add('unreviewed_payroll', ('%s is running and pays wages itself: %s'):format(sys.resource, sys.note or 'review it'), true)
            else
                add('payroll_resource', ('%s pays %s itself; excluded from on-duty salary'):format(
                    sys.resource, #(sys.jobs or {}) > 0 and table.concat(sys.jobs, ', ') or 'no framework jobs'), false)
            end
        end
    end

    local interval = tonumber(P.IntervalSeconds)
    if not interval or interval < 60 or interval ~= math.floor(interval) then
        add('invalid_config', 'IntervalSeconds must be an integer >= 60', true)
    end
    local od = P.OffDuty or {}
    local amount = tonumber(od.Amount)
    if od.Enabled and (not amount or amount < 0 or amount ~= math.floor(amount)) then
        add('invalid_config', 'OffDuty.Amount must be a non-negative integer', true)
    end
    if P.Account ~= 'bank' and P.Account ~= 'cash' then
        add('invalid_config', 'Account must be "bank" or "cash"', true)
    end
    local basis = P.Salary and P.Salary.Basis
    if basis ~= 'settlement' and basis ~= 'prorated' then
        add('invalid_config', 'Salary.Basis must be "settlement" or "prorated"', true)
    end

    if usesSociety() then
        local ok, detail = Society.Available()
        if not ok then
            add('society_unavailable', detail, true)
        elseif not Society.Verified() then
            add('society_unverified', detail, false)
        end
    end

    return list
end

---@return string|nil summary of blocking conflicts (nil = none)
function Conflicts.Blocking(list)
    local parts = {}
    for _, c in ipairs(list or {}) do
        if c.blocking then parts[#parts + 1] = ('%s: %s'):format(c.code, c.detail) end
    end
    return #parts > 0 and table.concat(parts, ' | ') or nil
end
