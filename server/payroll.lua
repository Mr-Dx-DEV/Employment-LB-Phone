--[[
    Payroll engine.

    Modes (ServerConfig.Payroll.Mode, see docs/PAYROLL.md):
      disabled  default; issues no money, records nothing
      observe   framework payroll stays authoritative; verified framework
                paychecks are recorded for statistics only
      managed   neon_employment is the only payroll engine; pays only when
                activated by an admin and no blocking conflict exists

    Settlement pipeline (managed), per character and per server cycle:
       1  validate session + character identity
       2  validate the cycle (server-generated id, due)
       3  acquire the per-character lock
       4  stop if this cycle already has a ledger row (idempotency)
       5  resolve salary and eligibility from server-side data only
       6  reserve the ledger row (UNIQUE idem_key and (citizenid, cycle_id))
       7  society funding: verify funds and debit (or apply the fallback)
       8  mark the row 'paying', re-verify identity, deposit via the framework
       9  record the verified outcome (settled / failed / unknown)
      10  open the next cycle, release the lock
      11  refresh statistics (summary recompute)
      12  notify the player and push the app
    A failed database write never leads to a payment: money only moves after
    the 'paying' transition is confirmed. A payment whose outcome cannot be
    recorded or proven ends as 'unknown' and is never repeated automatically.
]]

Payroll = {
    mode = 'disabled',
    activated = false,
    activation = nil,
    suspended = false,
    suspendReason = nil,
    conflicts = {},
    fwLastAt = nil,
    fwInterval = 50,
    running = 0,
    cidLocks = {},
    pendingWrites = {},
}

local P = ServerConfig.Payroll

---------------------------------------------------------------------------
-- Configuration normalisation (accepts 1.1.x keys with a warning)
---------------------------------------------------------------------------
local function normalize()
    local raw = P.Mode
    if raw == nil and P.Engine ~= nil then
        raw = P.Engine
        Utils.Warn('ServerConfig.Payroll.Engine is deprecated; use Mode = disabled | observe | managed.')
    end
    local map = { neon = 'managed', off = 'disabled', disabled = 'disabled', observe = 'observe', managed = 'managed' }
    local mode = map[raw or 'disabled']
    if not mode then
        Utils.Error(('unknown payroll Mode "%s"; payroll is disabled.'):format(tostring(raw)))
        mode = 'disabled'
    end
    if P.IntervalSeconds == nil and tonumber(P.IntervalMinutes) then
        P.IntervalSeconds = math.floor(tonumber(P.IntervalMinutes) * 60)
        Utils.Warn('ServerConfig.Payroll.IntervalMinutes is deprecated; use IntervalSeconds.')
    end
    if P.JobIntervalMinutes and next(P.JobIntervalMinutes) then
        Utils.Warn('ServerConfig.Payroll.JobIntervalMinutes is no longer supported: one interval applies to everyone.')
    end
    P.Salary = P.Salary or {}
    if P.Salary.MinDutySeconds == nil and P.MinActiveDutySeconds ~= nil then
        P.Salary.MinDutySeconds = P.MinActiveDutySeconds
    end
    P.Salary.Basis = P.Salary.Basis or 'settlement'
    P.Funding = type(P.Funding) == 'table' and P.Funding or { Default = P.Funding or 'government' }
    return mode
end

---------------------------------------------------------------------------
-- State
---------------------------------------------------------------------------
function Payroll.IsPaying()
    return Payroll.mode == 'managed' and Payroll.activated and not Payroll.suspended
        and DB.ready and Conflicts.Blocking(Payroll.conflicts) == nil
end

---disabled | observe | awaiting_activation | blocked | suspended | active
function Payroll.Status()
    if Payroll.mode == 'disabled' then return 'disabled' end
    if Payroll.mode == 'observe' then return 'observe' end
    if Payroll.suspended then return 'suspended' end
    if not Payroll.activated then return 'awaiting_activation' end
    if Conflicts.Blocking(Payroll.conflicts) then return 'blocked' end
    return 'active'
end

local function loadOnline(adopt)
    for _, st in pairs(State.players) do
        if not st.cycle then Cycles.Load(st, { adopt = adopt }) end
    end
end

local function pauseAll(reason, async)
    for _, st in pairs(State.players) do
        if st.cycle then Cycles.Pause(st, reason, async) end
    end
end
Payroll.PauseAll = pauseAll

function Payroll.Suspend(reason, actor)
    if Payroll.suspended then return end
    Payroll.suspended = true
    Payroll.suspendReason = reason
    DB.SetMeta('payroll_suspended', reason:sub(1, 250))
    pauseAll('suspended')
    Utils.Error(('PAYROLL SUSPENDED: %s'):format(reason))
    Audit.Log('payroll_suspended', nil, nil, { reason = reason }, actor or 'system')
    Sync.PushAll()
end

---@return boolean ok, string|nil err
function Payroll.Resume(actor)
    if Payroll.mode ~= 'managed' then return false, 'Mode is not "managed"' end
    if not Payroll.suspended then return false, 'payroll is not suspended' end
    Payroll.conflicts = Conflicts.Check()
    local blocking = Conflicts.Blocking(Payroll.conflicts)
    if blocking then return false, blocking end
    Payroll.suspended = false
    Payroll.suspendReason = nil
    DB.DeleteMeta('payroll_suspended')
    Audit.Log('payroll_resumed', nil, nil, {}, actor)
    if Payroll.IsPaying() then loadOnline(true) end
    Sync.PushAll()
    return true
end

---Explicit admin activation of managed payroll.
function Payroll.Activate(actor)
    if Payroll.mode ~= 'managed' then return false, 'set ServerConfig.Payroll.Mode = "managed" and restart first' end
    if not DB.ready then return false, 'database not ready' end
    if Payroll.activated and not Payroll.suspended then return false, 'already active' end
    Payroll.conflicts = Conflicts.Check()
    local blocking = Conflicts.Blocking(Payroll.conflicts)
    if blocking then return false, blocking end
    local record = { at = os.time(), by = actor }
    local _, err = DB.SetMeta('payroll_activation', json.encode(record))
    if err then return false, 'could not store the activation' end
    Payroll.activation = record
    Payroll.activated = true
    if Payroll.suspended then
        Payroll.suspended = false
        Payroll.suspendReason = nil
        DB.DeleteMeta('payroll_suspended')
    end
    Audit.Log('payroll_activated', nil, nil, { interval = Cycles.Interval() }, actor)
    loadOnline(true)
    Sync.PushAll()
    return true
end

function Payroll.Deactivate(actor)
    if not Payroll.activated then return false, 'not active' end
    pauseAll('deactivated')
    Payroll.activated = false
    Payroll.activation = nil
    DB.DeleteMeta('payroll_activation')
    Audit.Log('payroll_deactivated', nil, nil, {}, actor)
    Sync.PushAll()
    return true
end

function Payroll.Init()
    Payroll.mode = normalize()
    local _, fwInterval = Bridge.FrameworkPaycheck()
    Payroll.fwInterval = tonumber(fwInterval) or ServerConfig.Observe.FallbackIntervalMinutes

    -- qb-core starts its paycheck timer when qb-core itself starts (server
    -- boot), then repeats every PayCheckTimeOut minutes. Without an observed
    -- paycheck, estimate from the server start so the app shows a time right
    -- away; the first observed paycheck replaces this anchor.
    if Bridge.Framework == 'qb' and type(GetGameTimer) == 'function' then
        Payroll.fwAnchorAt = os.time() - math.floor(GetGameTimer() / 1000)
    end

    -- Rows left mid-flight by a previous run (independent of the mode).
    local counts = Ledger.ReconcileStartup()
    local total = 0
    for _, n in pairs(counts) do total = total + n end
    if total > 0 then
        Utils.Warn(('reconciliation: %d paycheck row(s) from the previous run were closed (%s). Review with /employment ledger.'):format(
            total, json.encode(counts)))
        Audit.Log('payroll_reconcile_startup', nil, nil, counts, 'system')
    end

    if Payroll.mode == 'managed' then
        local act = DB.GetMeta('payroll_activation')
        if act then
            local ok, rec = pcall(json.decode, act)
            Payroll.activation = ok and type(rec) == 'table' and rec or { at = 0, by = 'unknown' }
            Payroll.activated = true
        end
        local susp = DB.GetMeta('payroll_suspended')
        if susp then
            Payroll.suspended = true
            Payroll.suspendReason = susp
        end
        Payroll.conflicts = Conflicts.Check()
        local blocking = Conflicts.Blocking(Payroll.conflicts)
        if Payroll.activated and blocking and not Payroll.suspended then
            Payroll.Suspend(('conflict at startup: %s'):format(blocking))
        end
        Utils.Info(('payroll: managed, status=%s%s'):format(Payroll.Status(),
            blocking and (' - ' .. blocking) or ''))
        if not Payroll.activated then
            Utils.Warn('managed payroll is NOT active. Check `/employment conflicts`, then run `/employment activate confirm`.')
        end
    elseif Payroll.mode == 'observe' then
        Utils.Info(('payroll: observe (framework pays every %s min; nothing is issued by neon_employment)'):format(Payroll.fwInterval))
    else
        Utils.Info('payroll: disabled (no money is issued or recorded)')
    end
end

---------------------------------------------------------------------------
-- Salary resolution (server-side inputs only)
---------------------------------------------------------------------------
local function offDutyAmount()
    local od = P.OffDuty or {}
    local amount = math.floor(tonumber(od.Amount) or 0)
    if not od.Enabled or amount <= 0 then return 0 end
    return amount
end

local function offDutyEligible(src)
    if offDutyAmount() <= 0 then return false end
    local e = P.OffDuty.Eligibility
    if e == 'everyone' then return true end
    local employed = Membership.IsEmployed(src)
    if e == 'employed' then return employed end
    if e == 'unemployed' then return not employed end
    return false
end
Payroll.OffDutyEligible = offDutyEligible

local function jobRule(job)
    local r = P.JobOverrides and P.JobOverrides[job]
    return type(r) == 'table' and r or {}
end

local function salaryFor(jobName, grade, def)
    local rule = jobRule(jobName)
    local s = rule.salary
    if type(s) == 'number' then return math.max(0, math.floor(s)) end
    if type(s) == 'table' then
        local v = s[grade]
        if v ~= nil then return math.max(0, math.floor(tonumber(v) or 0)) end
    end
    local g = def and def.grades and def.grades[grade]
    return g and math.max(0, math.floor(tonumber(g.payment) or 0)) or 0
end

Payroll.SalaryFor = salaryFor

local function minDuty(jobName)
    local rule = jobRule(jobName)
    return math.max(0, math.floor(tonumber(rule.minDutySeconds) or tonumber(P.Salary.MinDutySeconds) or 0))
end

---Decide the paycheck for this cycle.
---ctx = { cycle, now, afk, preview }
---@return table plan { kind = on_duty|off_duty|none, amount, job, jobLabel, grade, funding, reason, dutySeconds, skip }
function Payroll.Plan(st, ctx)
    ctx = ctx or {}
    local src = st.src
    local job = Bridge.GetPrimaryJob(src)
    local reason, onPlan, dutySeconds

    if job and job.onduty and not Config.IgnoredJobs[job.name] then
        local rule = jobRule(job.name)
        if Conflicts.ExcludedJobs()[job.name] then
            reason = 'excluded'
        elseif rule.disabled then
            reason = 'job_disabled'
        else
            local member = Membership.Find(src, job.name)
            local salary = member and salaryFor(job.name, member.grade, member.def) or 0
            if not member then
                reason = 'not_member'
            elseif salary <= 0 then
                reason = 'no_salary'
            elseif ctx.preview then
                onPlan = { amount = salary }
            else
                local cycle = ctx.cycle
                dutySeconds = Sessions.DutyInWindow(st.cid, job.name, cycle.startedAt, ctx.now)
                if dutySeconds == nil then
                    reason = 'duty_unknown' -- database error: do not pay on-duty salary blindly
                elseif dutySeconds < minDuty(job.name) then
                    reason = 'min_duty'
                elseif ctx.afk then
                    reason = 'afk'
                else
                    local amount = salary
                    if P.Salary.Basis == 'prorated' then
                        amount = math.floor(salary * math.min(1, dutySeconds / cycle.interval))
                    end
                    onPlan = { amount = amount }
                end
            end
            if onPlan then
                onPlan.kind = 'on_duty'
                onPlan.job = job.name
                onPlan.jobLabel = member.def.label
                onPlan.grade = member.grade
                onPlan.funding = rule.funding or (P.Funding.Default or 'government')
                onPlan.dutySeconds = dutySeconds
            end
        end
    end

    if onPlan and onPlan.amount > 0 then
        -- Prorated pay never drops below the off-duty salary.
        if P.Salary.Basis == 'prorated' and offDutyEligible(src) and onPlan.amount < offDutyAmount() then
            reason = 'prorated_below_offduty'
        else
            return onPlan
        end
    end

    if onPlan and onPlan.amount <= 0 then reason = reason or 'prorated_zero' end

    if ctx.afk and P.Afk.Behaviour == 'skip' and not ctx.preview then
        return {
            kind = 'none', amount = 0, reason = 'afk', skip = true,
            job = job and job.name or 'unemployed', jobLabel = job and job.label or 'Unemployed', grade = job and job.grade or 0,
        }
    end

    if offDutyEligible(src) then
        return {
            kind = 'off_duty', amount = offDutyAmount(),
            job = job and job.name or 'unemployed', jobLabel = job and job.label or 'Unemployed',
            grade = job and job.grade or 0, funding = 'government', reason = reason, dutySeconds = dutySeconds,
        }
    end
    return { kind = 'none', amount = 0, reason = reason }
end

---------------------------------------------------------------------------
-- Settlement
---------------------------------------------------------------------------
local function notify(src, msg)
    if P.Notify then Sync.Notify(src, L('paycheck_title'), msg) end
end

---Queue a final ledger write that failed (database outage) for retry.
local function queueWrite(id, from, to, fields)
    Payroll.pendingWrites[id] = { from = from, to = to, fields = fields, tries = 0 }
    Utils.Warn(('ledger row #%d: could not record "%s"; retrying in the background'):format(id, to))
end

local function flushWrites()
    for id, w in pairs(Payroll.pendingWrites) do
        local ok, err = Ledger.Transition(id, w.from, w.to, w.fields)
        if ok then
            Payroll.pendingWrites[id] = nil
        elseif not err then
            -- No error but nothing changed: the row is already final (e.g.
            -- startup reconciliation of another run). Leave it to the admin.
            Payroll.pendingWrites[id] = nil
            Audit.Log('ledger_write_dropped', nil, nil, { id = id, to = w.to }, 'system')
        else
            w.tries = w.tries + 1
        end
    end
end

local function afkCheck(st, cycle)
    if not (P.Afk and P.Afk.Enabled) or not cycle.startPos then return false end
    local ped = GetPlayerPed(st.src)
    if not ped or ped == 0 then return false end
    return #(GetEntityCoords(ped) - cycle.startPos) < (tonumber(P.Afk.MinDistance) or 5.0)
end

---Steps 4-9. Runs with the lock held. Returns the result table.
local function process(st, cid, cycle, now)
    local src = st.src
    local function result(status, plan, reason, id)
        return { status = status, plan = plan, reason = reason, id = id }
    end

    -- 4. already processed?
    local existing, ferr = Ledger.FindCycle(cid, cycle.id)
    if ferr then return result('deferred', nil, 'database') end
    if existing then
        Audit.Log('paycheck_duplicate_blocked', src, cid, { cycle = cycle.id, row = existing.id, status = existing.status }, 'system')
        return result('duplicate', nil, 'already_processed')
    end

    -- 5. salary & eligibility
    local plan = Payroll.Plan(st, { cycle = cycle, now = now, afk = afkCheck(st, cycle) })
    if plan.kind == 'none' and not plan.skip then
        return result('none', plan, plan.reason)
    end

    local maxAmount = math.floor(tonumber(P.Salary.MaxAmount) or 25000)
    local skipReason = plan.skip and plan.reason or nil
    if not skipReason and (plan.amount ~= math.floor(plan.amount) or plan.amount <= 0) then skipReason = 'invalid_amount' end
    if not skipReason and plan.amount > maxAmount then
        skipReason = 'amount_cap'
        Audit.Log('paycheck_amount_cap', src, cid, { job = plan.job, amount = plan.amount, cap = maxAmount }, 'system')
    end

    -- 6. reserve (or record the skipped cycle)
    local row = {
        ref = ('neon:%s:%s'):format(cid, cycle.id), cid = cid, cycleId = cycle.id,
        job = plan.job or 'unemployed', jobLabel = plan.jobLabel, grade = plan.grade, kind = plan.kind == 'none' and 'off_duty' or plan.kind,
        amount = math.max(0, math.floor(plan.amount or 0)), account = P.Account, funding = plan.funding or 'government',
        dutySeconds = plan.dutySeconds, status = skipReason and 'skipped' or 'reserved', reason = skipReason,
    }
    local id, rerr, dup = Ledger.Reserve(row)
    if dup then
        Audit.Log('paycheck_duplicate_blocked', src, cid, { cycle = cycle.id }, 'system')
        return result('duplicate', nil, 'already_processed')
    end
    if not id then return result('deferred', nil, 'database') end
    if skipReason then return result('skipped', plan, skipReason, id) end

    -- 7. society funding
    local debited = false
    if plan.funding == 'society' then
        local res = Society.Debit(plan.job, plan.amount, ('Payroll %s'):format(cid))
        if res == 'debited' then
            debited = true
            if not Ledger.Flag(id, 'society_debited', 'reserved') then
                -- The debit cannot be recorded: undo it and stop. Without the
                -- flag the row reconciles to unknown, so record the truth.
                local refunded = Society.Credit(plan.job, plan.amount, 'Payroll refund')
                queueWrite(id, { 'reserved' }, refunded and 'failed' or 'unknown', {
                    failure_reason = refunded and 'db_write_failed_refunded' or 'db_write_failed_refund_failed',
                    society_debited = 1, society_refunded = refunded and 1 or 0,
                })
                return result('failed', plan, 'database', id)
            end
        elseif res == 'uncertain' then
            if not Ledger.Transition(id, { 'reserved' }, 'unknown', { failure_reason = 'society_debit_uncertain' }) then
                queueWrite(id, { 'reserved' }, 'unknown', { failure_reason = 'society_debit_uncertain' })
            end
            return result('unknown', plan, 'society', id)
        else
            local behaviour = P.Funding.InsufficientFunds or 'skip'
            local why = res == 'unavailable' and 'society_unavailable' or 'insufficient_society_funds'
            Audit.Log('paycheck_society_' .. (res == 'unavailable' and 'unavailable' or 'insufficient'), src, cid,
                { job = plan.job, amount = plan.amount, behaviour = behaviour }, 'system')
            local fields
            if behaviour == 'government' then
                fields = { funding = 'government', note = why .. '; government fallback' }
                plan.funding = 'government'
            elseif behaviour == 'offduty' and offDutyEligible(src) then
                fields = { funding = 'government', kind = 'off_duty', amount = offDutyAmount(), note = why .. '; off-duty fallback' }
                plan.funding, plan.kind, plan.amount = 'government', 'off_duty', offDutyAmount()
            end
            if not fields then
                local ok = Ledger.Transition(id, { 'reserved' }, 'skipped', { failure_reason = why })
                if not ok then queueWrite(id, { 'reserved' }, 'skipped', { failure_reason = why }) end
                return result('skipped', plan, 'funds', id)
            end
            if not Ledger.Transition(id, { 'reserved' }, 'reserved', fields) then
                queueWrite(id, { 'reserved' }, 'failed', { failure_reason = 'db_write_failed' })
                return result('failed', plan, 'database', id)
            end
        end
    end

    local function refund(reasonText)
        if not debited then return 0 end
        return Society.Credit(plan.job, plan.amount, reasonText) and 1 or 0
    end

    -- 8. pay
    local marked = Ledger.Transition(id, { 'reserved' }, 'paying')
    if not marked then
        local r = refund('Payroll refund')
        queueWrite(id, { 'reserved' }, 'failed', { failure_reason = 'db_write_failed', society_refunded = r })
        return result('failed', plan, 'database', id)
    end
    -- Identity re-check right before money moves (the awaits above yield).
    if Bridge.GetCitizenId(src) ~= cid or State.Get(src) ~= st then
        local r = refund('Payroll refund')
        if not Ledger.Transition(id, { 'paying' }, 'failed', { failure_reason = 'identity_changed', society_refunded = r }) then
            queueWrite(id, { 'paying' }, 'failed', { failure_reason = 'identity_changed', society_refunded = r })
        end
        return result('failed', plan, 'identity', id)
    end

    local outcome, detail = Bridge.Deposit(src, P.Account, plan.amount, P.MoneyReason)

    -- 9. record
    local status, fields
    if outcome == 'paid' then
        status, fields = 'settled', { settled_at = os.time(), note = detail }
    elseif outcome == 'rejected' then
        status, fields = 'failed', { failure_reason = detail or 'deposit_rejected', society_refunded = refund('Payroll refund') }
    else
        status, fields = 'unknown', { failure_reason = detail or 'deposit_uncertain' }
    end
    if not Ledger.Transition(id, { 'paying' }, status, fields) then
        queueWrite(id, { 'paying' }, status, fields)
    end
    Audit.Log('paycheck_' .. status, src, cid, {
        id = id, cycle = cycle.id, kind = plan.kind, job = plan.job, amount = plan.amount,
        funding = plan.funding, detail = detail,
    }, 'system')
    return result(status, plan, status ~= 'settled' and (detail or status) or nil, id)
end

local function settle(st)
    local now = os.time()
    local src = st.src

    -- 1. session + character
    if State.Get(src) ~= st or st.unloading then return end
    local cid = Bridge.GetCitizenId(src)
    if not cid or cid ~= st.cid then
        Audit.Log('paycheck_identity_mismatch', src, st.cid, { current = cid }, 'system')
        return
    end
    -- 2. cycle
    local cycle = st.cycle
    if not cycle or not cycle.id or cycle.dueAt > now or not Payroll.IsPaying() then return end
    -- 3. lock (shared with duty actions; per character as well as per source)
    if st.lock or Payroll.cidLocks[cid] then return end
    st.lock, Payroll.cidLocks[cid] = true, true

    local ok, res = pcall(process, st, cid, cycle, now)
    if not ok then
        Utils.Error(('payroll error for %s: %s'):format(cid, tostring(res)))
        res = { status = 'deferred', reason = 'error' }
    end

    -- 10. next payment time (inside the lock), then release
    if res.status == 'deferred' then
        st.backoffUntil = os.time() + 30
    elseif st.cycle == cycle then
        Cycles.Complete(st, os.time(), res.status == 'settled')
    end
    st.lock, Payroll.cidLocks[cid] = false, nil
    if res.status == 'deferred' then return end

    -- 11. statistics
    if res.status == 'settled' then
        Summary.Touch(cid, os.time())
        Stats.Invalidate(cid)
    end
    Sessions.Touch(st)

    -- 12. player
    local plan = res.plan
    st.lastResult = {
        status = (res.status == 'duplicate' or res.status == 'none') and 'none' or res.status,
        kind = plan and plan.kind or 'none', amount = plan and plan.amount or 0,
        job = plan and plan.jobLabel or nil, reason = res.reason, dueAt = cycle.dueAt, at = os.time(),
    }
    if plan and (res.status == 'settled' or res.status == 'failed' or res.status == 'unknown') then
        Events.Emit(res.status == 'settled' and 'paycheckSettled' or 'paycheckFailed', st, {
            id = res.id, engine = 'neon', status = res.status, reason = res.reason, kind = plan.kind,
            amount = plan.amount, account = P.Account, funding = plan.funding, job = plan.job, jobLabel = plan.jobLabel,
        })
    end
    if res.status == 'settled' then
        if plan.kind == 'on_duty' then
            notify(src, L('paycheck_onduty', Utils.Money(plan.amount), plan.jobLabel))
        else
            notify(src, L('paycheck_offduty', Utils.Money(plan.amount)))
        end
    elseif res.status == 'skipped' and res.reason == 'funds' then
        notify(src, L('paycheck_skipped_funds', plan.jobLabel or ''))
    elseif res.status == 'skipped' and res.reason == 'afk' then
        notify(src, L('paycheck_skipped_afk'))
    elseif res.status == 'failed' or res.status == 'unknown' then
        notify(src, L('paycheck_failed'))
    end
    Sync.Push(src)
end
Payroll._settle = settle -- tests

---------------------------------------------------------------------------
-- Scheduler: one thread, no database traffic unless something is due.
---------------------------------------------------------------------------
function Payroll.StartScheduler()
    local S = P.Scheduler or {}
    local batch = math.max(1, math.floor(tonumber(S.BatchSize) or 20))
    local concurrency = math.max(1, math.floor(tonumber(S.Concurrency) or 4))
    local checkEvery = math.max(15, math.floor(tonumber(S.ConflictCheckSeconds) or 60))
    local nextCheck = 0

    CreateThread(function()
        while true do
            local now = os.time()
            local sleep = 30

            if Payroll.mode == 'managed' and Payroll.activated and not Payroll.suspended and now >= nextCheck then
                nextCheck = now + checkEvery
                Payroll.conflicts = Conflicts.Check()
                local blocking = Conflicts.Blocking(Payroll.conflicts)
                if blocking then Payroll.Suspend(('conflict detected: %s'):format(blocking)) end
            end

            if next(Payroll.pendingWrites) and DB.ready then flushWrites() end

            if Payroll.IsPaying() then
                local due, soonest = {}, now + 30
                for _, st in pairs(State.players) do
                    if not st.cycle then
                        if st.cycleRetryAt and now >= st.cycleRetryAt and not st.loadingCycle then
                            st.loadingCycle = true
                            CreateThread(function()
                                Cycles.Load(st, { adopt = true })
                                st.loadingCycle = nil
                            end)
                        end
                    else
                        if st.cycleDirty then Cycles.Flush(st) end
                        if not st.paying and (st.backoffUntil or 0) <= now then
                            if st.cycle.dueAt <= now then
                                due[#due + 1] = st
                            elseif st.cycle.dueAt < soonest then
                                soonest = st.cycle.dueAt
                            end
                        end
                    end
                end
                table.sort(due, function(a, b) return a.cycle.dueAt < b.cycle.dueAt end)
                local startedNow = 0
                for _, st in ipairs(due) do
                    if startedNow >= batch or Payroll.running >= concurrency then break end
                    startedNow = startedNow + 1
                    st.paying = true
                    Payroll.running = Payroll.running + 1
                    CreateThread(function()
                        local ok, e = pcall(settle, st)
                        if not ok then Utils.Error(('payroll error: %s'):format(e)) end
                        st.paying = false
                        Payroll.running = Payroll.running - 1
                    end)
                end
                sleep = (#due > startedNow) and 1 or math.max(1, math.min(30, soonest - now))
            end
            Wait(sleep * 1000)
        end
    end)
end

---------------------------------------------------------------------------
-- Player lifecycle hooks (called by main.lua)
---------------------------------------------------------------------------
function Payroll.OnLoaded(st, adopt)
    if Payroll.IsPaying() then Cycles.Load(st, { adopt = adopt }) end
end

---Wait (bounded) for a running settlement, then pause the cycle.
function Payroll.OnUnloaded(st, reason)
    st.unloading = true
    local waited = 0
    while st.paying and waited < 15000 do
        Wait(100)
        waited = waited + 100
    end
    if st.cycle then Cycles.Pause(st, reason) end
end

---------------------------------------------------------------------------
-- Observe mode: record the framework's own paychecks
---------------------------------------------------------------------------
local function expectedFrameworkPay(src)
    local job = Bridge.GetPrimaryJob(src)
    if not job then return nil end
    local def = Bridge.GetJobDef(job.name)
    local gradeDef = def and def.grades[job.grade]
    local payment = gradeDef and gradeDef.payment or job.payment
    if not payment or payment <= 0 then return nil end
    if not (job.onduty or (def and def.offDutyPay)) then return nil end
    return payment, job, def
end

---Server-side QBCore:Server:OnMoneyChange (qb-core TriggerEvent only; no
---resource on this server registers it as a net event).
function Payroll.OnMoney(src, account, amount, op, reason)
    if Payroll.mode == 'disabled' or op ~= 'add' or not ServerConfig.Observe.Reasons[reason] then return end
    local st = State.GetVerified(src)
    if not st then return end

    if Payroll.mode == 'managed' then
        if Payroll.activated and not Payroll.suspended then
            -- Two engines paying: stop ours immediately (fail safe).
            Payroll.Suspend(('framework paycheck observed for %s ($%s)'):format(st.cid, amount))
            Sync.Notify(src, L('paycheck_title'), L('payroll_suspended'))
        end
        return
    end

    local expected, job, def = expectedFrameworkPay(src)
    local now = os.time()
    local minGap = math.floor(Payroll.fwInterval * 60 / 2)
    if not expected or math.floor(amount) ~= expected then
        Audit.Suspicious(src, 'framework_paycheck_mismatch', { amount = amount, expected = expected })
        return
    end
    if st.lastFwPaycheckAt and now - st.lastFwPaycheckAt < minGap then
        Audit.Suspicious(src, 'framework_paycheck_too_frequent', { amount = amount })
        return
    end
    st.lastFwPaycheckAt = now
    local kind = job.onduty and 'on_duty' or 'off_duty'
    st.lastResult = {
        status = 'settled', kind = kind, amount = math.floor(amount),
        job = def and def.label or job.label, dueAt = now, at = now,
    }
    Events.Emit('paycheckSettled', st, {
        engine = 'framework', status = 'settled', kind = kind, amount = math.floor(amount), account = account,
        funding = 'framework', job = job.name, jobLabel = def and def.label or job.label,
    })

    MySQL.insert([[
        INSERT IGNORE INTO neon_employment_paychecks
            (idem_key, citizenid, job, job_label, grade, kind, engine, amount, account, funding, status, created_at, settled_at, updated_at)
        VALUES (?, ?, ?, ?, ?, ?, 'framework', ?, ?, 'framework', 'settled', ?, ?, ?)
    ]], { ('fw:%s:%d'):format(st.cid, now), st.cid, job.name, def and def.label or job.label, job.grade, kind,
          math.floor(amount), account, now, now, now }, function()
        Summary.Touch(st.cid, now)
        Stats.Invalidate(st.cid)
        Sync.Push(src)
    end)

    if not Payroll.fwLastAt or now - Payroll.fwLastAt > 60 then
        Payroll.fwLastAt = now
        Sync.PushAll()
    end
    Sessions.Touch(st)
end

---------------------------------------------------------------------------
-- Dashboard description
---------------------------------------------------------------------------
function Payroll.Describe(st)
    local now = os.time()
    local status = Payroll.Status()
    local out = {
        engine = Payroll.mode,           -- disabled | observe | managed
        status = status,
        timing = 'unknown',              -- exact | estimated | unknown
        suspended = status == 'suspended',
        account = P.Account,
        offDutyEnabled = false,
        offDutyAmount = 0,
        nextPayAt = nil,
        cycleStartedAt = nil,
        lastResult = st and st.lastResult or nil,
        intervalMinutes = 0,
        intervalSeconds = 0,
        salary = 0,
        salaryKind = 'none',
        excluded = false,
        minDutySeconds = 0,
        basis = P.Salary.Basis,
    }
    local job = st and st.job

    if Payroll.mode == 'managed' then
        local interval = (st and st.cycle and st.cycle.interval) or Cycles.Interval()
        out.intervalSeconds = interval
        out.intervalMinutes = math.floor(interval / 60)
        out.offDutyEnabled = offDutyEligible(st.src)
        out.offDutyAmount = out.offDutyEnabled and offDutyAmount() or 0
        if status == 'active' and st.cycle then
            out.timing = 'exact'
            out.nextPayAt = st.cycle.dueAt
            out.cycleStartedAt = st.cycle.dueAt - interval
        end
        local plan = Payroll.Plan(st, { preview = true })
        out.salary = plan.amount or 0
        out.salaryKind = plan.kind
        out.excluded = plan.reason == 'excluded'
        out.minDutySeconds = (job and job.onduty) and minDuty(job.name) or 0
    elseif Payroll.mode == 'observe' then
        local interval = math.floor(Payroll.fwInterval * 60)
        out.intervalSeconds = interval
        out.intervalMinutes = math.floor(Payroll.fwInterval)
        local anchor = Payroll.fwLastAt or Payroll.fwAnchorAt
        if anchor and interval > 0 then
            -- Estimate only: qb-core's scheduler exposes no timing. Anchored on
            -- a paycheck observed in this server session, else on the
            -- framework start (see Payroll.Init).
            local k = math.max(1, math.ceil((now - anchor) / interval))
            out.timing = 'estimated'
            out.nextPayAt = anchor + k * interval
            out.cycleStartedAt = out.nextPayAt - interval
        end
        local expected = st and expectedFrameworkPay(st.src)
        out.salary = expected or 0
        out.salaryKind = expected and ((job and job.onduty) and 'on_duty' or 'off_duty') or 'none'
        local def = job and Bridge.GetJobDef(job.name)
        if def and def.offDutyPay then
            local g = def.grades[job.grade]
            out.offDutyEnabled = true
            out.offDutyAmount = g and g.payment or 0
        end
    end
    return out
end
