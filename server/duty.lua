--[[
    Duty actions. Every action:
      * runs on the server with server-side inputs only (job name is the only
        client-supplied value and is validated against real memberships)
      * holds the per-player lock (no overlapping actions) and cooldowns
      * verifies the framework state after each step and rolls back on a
        partial failure
]]

Duty = {}

local function snapshot(src)
    local j = Bridge.GetPrimaryJob(src)
    return j and { name = j.name, grade = j.grade, onduty = j.onduty } or nil
end

---Restore a previous primary job / duty state after a failed switch.
local function rollback(src, prev)
    if not prev then return end
    local now = Bridge.GetPrimaryJob(src)
    if not now or now.name ~= prev.name then
        Bridge.SetPrimaryJob(src, prev.name, prev.grade)
    end
    Bridge.SetDuty(src, prev.onduty == true)
end

local function finish(st, ok, msg, action, detail)
    State.Release(st)
    if st then
        Sessions.Reconcile(st)
        st.job = Bridge.GetPrimaryJob(st.src)
        -- The payroll cycle is intentionally NOT touched by job/duty changes.
        State.Save(st)
        Sync.Push(st.src)
        -- Leaving a job that is not the primary one fires no framework event.
        Events.CheckEmployment(st)
    end
    if action then
        detail = detail or {}
        detail.ok = ok
        if not ok then detail.error = msg end
        Audit.Log(action, st and st.src, st and st.cid, detail)
    end
    return ok, msg
end

---Switch the primary job (if needed). Duty is left OFF afterwards.
---@return boolean ok, string|nil err, table|nil prev
local function switchTo(src, member)
    local current = snapshot(src)
    if current and current.name == member.name then return true, nil, current end

    -- 1. clock out of the previous job
    if current and current.onduty then
        Bridge.SetDuty(src, false)
    end

    -- 2. switch the primary job with the membership grade
    local ok = Bridge.SetPrimaryJob(src, member.name, member.grade)
    local now = Bridge.GetPrimaryJob(src)
    if not ok or not now or now.name ~= member.name then
        rollback(src, current)
        return false, L('switch_failed'), current
    end

    -- SetJob applies the job's defaultDuty; force off so duty is always an
    -- explicit, restriction-checked clock-in.
    if now.onduty then Bridge.SetDuty(src, false) end
    return true, nil, current
end

function Duty.ClockIn(src, jobName, opts)
    opts = opts or {}
    local st = State.GetVerified(src)
    if not st then return false, L('not_loaded') end

    local current = Bridge.GetPrimaryJob(src)
    local switching = not current or current.name ~= jobName
    local acquired, err = State.Acquire(st, switching and 'switch' or 'action')
    if not acquired then
        -- force (exports/admin) skips cooldowns, never the lock.
        if not opts.force or st.lock then return false, err end
        st.lock = true
    end

    local member = Membership.Find(src, jobName)
    if not member then return finish(st, false, L('not_employed'), 'clock_in', { job = jobName }) end
    if not member.gradeDef then return finish(st, false, L('grade_invalid'), 'clock_in', { job = jobName, grade = member.grade }) end

    if current and current.name == jobName and current.onduty then
        return finish(st, false, L('already_on_duty', member.def.label))
    end

    if not opts.bypassRestrictions then
        local allowed, reason = Restrictions.CanClockIn(src, jobName, member.grade)
        if not allowed then return finish(st, false, reason, 'clock_in_denied', { job = jobName, reason = reason }) end
    end

    local ok, switchErr, prev = switchTo(src, member)
    if not ok then return finish(st, false, switchErr, 'clock_in', { job = jobName, step = 'switch' }) end

    -- 3. clock in
    Bridge.SetDuty(src, true)
    local after = Bridge.GetPrimaryJob(src)
    if not after or after.name ~= jobName or not after.onduty then
        if switching then rollback(src, prev) else Bridge.SetDuty(src, false) end
        return finish(st, false, L('duty_failed'), 'clock_in', { job = jobName, step = 'duty' })
    end

    -- Job scripts that follow framework duty (nn_ambulancejob, nn_policejob,
    -- ...) may refuse it a moment later (duty point only, grade permission,
    -- suspension). Re-check so the player is told instead of a false success.
    Wait(1000)
    after = Bridge.GetPrimaryJob(src)
    if not after or after.name ~= jobName or not after.onduty then
        return finish(st, false, L('duty_reverted', member.def.label), 'clock_in', { job = jobName, step = 'reverted_by_job_script' })
    end

    return finish(st, true, L('clocked_in', member.def.label), 'clock_in', {
        job = jobName, grade = member.grade, from = prev and prev.name, switched = switching,
    })
end

function Duty.ClockOut(src, opts)
    opts = opts or {}
    local st = State.GetVerified(src)
    if not st then return false, L('not_loaded') end
    local acquired, err = State.Acquire(st, 'action')
    if not acquired then
        if not opts.force or st.lock then return false, err end
        st.lock = true
    end

    local current = Bridge.GetPrimaryJob(src)
    if not current or not current.onduty then return finish(st, false, L('not_on_duty')) end

    Bridge.SetDuty(src, false)
    local after = Bridge.GetPrimaryJob(src)
    if not after or after.onduty then
        return finish(st, false, L('duty_failed'), 'clock_out', { job = current.name })
    end
    return finish(st, true, L('clocked_out', current.label), 'clock_out', { job = current.name, reason = opts.reason })
end

function Duty.SetActive(src, jobName)
    local st = State.GetVerified(src)
    if not st then return false, L('not_loaded') end
    local acquired, err = State.Acquire(st, 'switch')
    if not acquired then return false, err end

    local member = Membership.Find(src, jobName)
    if not member then return finish(st, false, L('not_employed'), 'switch', { job = jobName }) end
    if not member.gradeDef then return finish(st, false, L('grade_invalid'), 'switch', { job = jobName }) end

    local ok, switchErr, prev = switchTo(src, member)
    if not ok then return finish(st, false, switchErr, 'switch', { job = jobName }) end
    return finish(st, true, L('switched', member.def.label), 'switch', { job = jobName, from = prev and prev.name })
end

---Can this player resign from this job? (Read-only; used by the job detail.)
---@return boolean ok, string|nil reason
function Duty.CanResign(src, member)
    local R = ServerConfig.Resignation or {}
    if not R.Enabled then return false, L('resign_disabled') end
    if not member then return false, L('not_employed') end
    if not (R.Jobs and (R.Jobs[member.name] or R.Jobs['*'])) then return false, L('resign_not_allowed') end
    if R.BlockBoss and member.gradeDef and member.gradeDef.isboss then return false, L('resign_boss') end
    if R.RequireOffDuty then
        local j = Bridge.GetPrimaryJob(src)
        if j and j.name == member.name and j.onduty then return false, L('resign_on_duty') end
    end
    return true
end

---Resign from a job. Server-authorised, audited, verified by re-reading the
---membership provider. Never touches any other membership.
function Duty.Resign(src, jobName)
    local st = State.GetVerified(src)
    if not st then return false, L('not_loaded') end
    local acquired, err = State.Acquire(st, 'switch')
    if not acquired then return false, err end

    local member = Membership.Find(src, jobName)
    local allowed, reason = Duty.CanResign(src, member)
    if not allowed then
        return finish(st, false, reason, member and 'resign_denied' or nil, { job = jobName, reason = reason })
    end

    if not Bridge.RemoveMembership(src, jobName) then
        return finish(st, false, L('resign_failed'), 'resign', { job = jobName, step = 'remove' })
    end

    -- The provider may write asynchronously: re-check a few times.
    local gone = false
    for _ = 1, 5 do
        if not Membership.Find(src, jobName) then gone = true break end
        Wait(200)
    end
    if not gone then
        return finish(st, false, L('resign_failed'), 'resign', { job = jobName, step = 'verify' })
    end
    return finish(st, true, L('resigned', member.def.label), 'resign', { job = jobName, grade = member.grade })
end

---Login duty policy (ServerConfig.Duty.LoginPolicy).
function Duty.ApplyLoginPolicy(st)
    local policy = ServerConfig.Duty.LoginPolicy
    if policy == 'off' then
        local j = Bridge.GetPrimaryJob(st.src)
        if j and j.onduty then Bridge.SetDuty(st.src, false) end
    elseif policy == 'restore' then
        local row = st.persisted
        if not row or not row.last_job then return end
        local window = (tonumber(ServerConfig.Duty.RestoreWindowMinutes) or 30) * 60
        if os.time() - (tonumber(row.last_logout_at) or 0) > window then return end
        local member = Membership.Find(st.src, row.last_job)
        if not member or not member.gradeDef then return end
        local j = Bridge.GetPrimaryJob(st.src)
        if not j or j.name ~= member.name then
            if not Bridge.SetPrimaryJob(st.src, member.name, member.grade) then return end
        end
        -- Restored duty still has to pass the clock-in restrictions.
        local wantOn = tonumber(row.last_onduty) == 1
        if wantOn and not Restrictions.CanClockIn(st.src, member.name, member.grade) then wantOn = false end
        Bridge.SetDuty(st.src, wantOn)
        Audit.Log('duty_restored', st.src, st.cid, { job = member.name, onduty = wantOn })
    end
end
