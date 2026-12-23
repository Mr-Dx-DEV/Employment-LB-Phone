--[[
    Server exports (server-side resources only; clients cannot call exports).
    See docs/EXPORTS.md.
]]

---Employment list for an online player.
exports('GetEmployment', function(src)
    src = tonumber(src)
    local st = src and State.GetVerified(src)
    if not st then return nil end
    local jobs, primary = Membership.Get(src)
    return { citizenid = st.cid, jobs = jobs, primary = primary }
end)

---Current duty state.
exports('GetDutyState', function(src)
    src = tonumber(src)
    local st = src and State.GetVerified(src)
    if not st then return nil end
    local job = Bridge.GetPrimaryJob(src)
    return {
        job = job and job.name,
        onDuty = job and job.onduty or false,
        sessionStartedAt = st.session and st.session.startedAt or nil,
        activeSeconds = Sessions.ActiveSeconds(st),
    }
end)

---Clock a player in. opts = { bypassRestrictions = bool, force = bool }
---force skips cooldowns (never the per-player lock).
exports('ClockIn', function(src, jobName, opts)
    src = tonumber(src)
    if not src or not Utils.IsValidJobName(jobName) then return false, 'invalid arguments' end
    opts = type(opts) == 'table' and opts or {}
    local ok, msg = Duty.ClockIn(src, jobName, { bypassRestrictions = opts.bypassRestrictions == true, force = opts.force == true })
    Audit.Log('export_clock_in', src, Bridge.GetCitizenId(src), { by = GetInvokingResource(), job = jobName, ok = ok })
    return ok, msg
end)

exports('ClockOut', function(src, opts)
    src = tonumber(src)
    if not src then return false, 'invalid arguments' end
    opts = type(opts) == 'table' and opts or {}
    local ok, msg = Duty.ClockOut(src, { force = opts.force == true, reason = GetInvokingResource() })
    return ok, msg
end)

---Settled earnings for an online player.
exports('GetEarnings', function(src)
    src = tonumber(src)
    local st = src and State.GetVerified(src)
    if not st then return nil end
    return Stats.Get(st.cid)
end)

---Payroll engine state.
exports('GetPayrollState', function()
    local fwEnabled, fwInterval, detail = Bridge.FrameworkPaycheck()
    local conflicts = {}
    for i, c in ipairs(Payroll.mode == 'managed' and Payroll.conflicts or {}) do
        conflicts[i] = { code = c.code, detail = c.detail, blocking = c.blocking }
    end
    return {
        mode = Payroll.mode,               -- disabled | observe | managed
        status = Payroll.Status(),         -- disabled | observe | awaiting_activation | blocked | suspended | active
        paying = Payroll.IsPaying(),
        activated = Payroll.activated,
        suspended = Payroll.suspended,
        suspendReason = Payroll.suspendReason,
        intervalSeconds = Cycles.Interval(),
        conflicts = conflicts,
        frameworkPaycheckEnabled = fwEnabled,
        frameworkIntervalMinutes = fwInterval,
        frameworkDetail = detail,
    }
end)

---When and what the player is paid next. The amount is a preview.
exports('GetPayCycle', function(src)
    src = tonumber(src)
    local st = src and State.GetVerified(src)
    if not st then return nil end
    local p = Payroll.Describe(st)
    return {
        status = p.status,
        timing = p.timing,                 -- exact | estimated | unknown
        nextPayAt = p.nextPayAt,
        intervalSeconds = p.intervalSeconds,
        amount = p.salary,
        kind = p.salaryKind,
    }
end)

---The reporting day used by neon_employment_daily_earnings.
exports('GetReportingDay', function()
    return {
        date = Summary.DateOf(Time.DayNumber()),
        utcOffsetMinutes = tonumber(ServerConfig.Reporting.UtcOffsetMinutes) or 0,
        timezone = ServerConfig.Reporting.TimezoneLabel,
    }
end)

---Ask the app to refresh a player (e.g. after hiring/firing in a boss menu).
exports('RefreshPlayer', function(src)
    src = tonumber(src)
    local st = src and State.Get(src)
    if not st then return end
    Sync.Push(src)
    Events.CheckEmployment(st)
end)
