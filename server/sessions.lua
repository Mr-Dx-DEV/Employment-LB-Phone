--[[
    Duty session tracking.

    Sessions follow the framework's real duty state, whoever changed it (this
    app, a duty marker, /duty, a boss menu, ...). Reconcile() is called on every
    job/duty hint and serialises itself per player so concurrent hints can
    never open duplicate sessions.

    status: open | closed | recovered (closed by crash recovery at last_seen_at)
]]

Sessions = {}

local function maxSeconds()
    return math.floor((tonumber(ServerConfig.Duty.MaxSessionHours) or 16) * 3600)
end

local function closeRow(cid, id, startedAt, endedAt, reason, status)
    endedAt = math.max(startedAt, math.min(endedAt, startedAt + maxSeconds()))
    local n = DB.update('UPDATE neon_employment_sessions SET ended_at = ?, last_seen_at = ?, duration = ?, end_reason = ?, status = ? WHERE id = ? AND ended_at IS NULL', {
        endedAt, endedAt, endedAt - startedAt, reason, status or 'closed', id,
    })
    if n == 1 and cid then Summary.Touch(cid, endedAt) end
    return endedAt - startedAt
end

---Close the player's open session (if any).
function Sessions.Close(st, reason)
    local s = st.session
    if not s then return end
    st.session = nil
    if not DB.ready then return end
    local duration = closeRow(st.cid, s.id, s.startedAt, os.time(), reason)
    Audit.Log('duty_session_closed', st.src, st.cid, { job = s.job, duration = duration, reason = reason })
    Events.Emit('clockedOut', st, { job = s.job, grade = s.grade, startedAt = s.startedAt, duration = duration, reason = reason })
end

local function open(st, job)
    local now = os.time()
    -- Resume an open row for the same job (resource restart while on duty).
    local existing = DB.single('SELECT id, started_at FROM neon_employment_sessions WHERE citizenid = ? AND job = ? AND ended_at IS NULL ORDER BY id DESC LIMIT 1', { st.cid, job.name })
    if existing then
        st.session = { id = existing.id, job = job.name, grade = job.grade, startedAt = tonumber(existing.started_at) }
        return
    end
    local id = DB.insert("INSERT INTO neon_employment_sessions (citizenid, job, grade, started_at, last_seen_at, status) VALUES (?, ?, ?, ?, ?, 'open')", {
        st.cid, job.name, job.grade or 0, now, now,
    })
    if id then
        st.session = { id = id, job = job.name, grade = job.grade, startedAt = now }
        Audit.Log('duty_session_opened', st.src, st.cid, { job = job.name, grade = job.grade })
        Events.Emit('clockedIn', st, { job = job.name, jobLabel = job.label, grade = job.grade, startedAt = now })
    end
end

---Bring the session table in line with the framework's duty state.
function Sessions.Reconcile(st)
    if not DB.ready then return end
    if st.reconciling then
        st.reconcileAgain = true
        return
    end
    st.reconciling = true
    repeat
        st.reconcileAgain = false
        local job = Bridge.GetPrimaryJob(st.src)
        st.job = job
        local shouldBeOn = job and job.onduty and not Config.IgnoredJobs[job.name]

        if st.session and (not shouldBeOn or st.session.job ~= job.name) then
            Sessions.Close(st, shouldBeOn and 'switch' or 'clock_out')
        end
        if shouldBeOn and not st.session then
            -- Close any stray open rows for other jobs before opening.
            local n = DB.update("UPDATE neon_employment_sessions SET ended_at = GREATEST(started_at, last_seen_at), duration = GREATEST(started_at, last_seen_at) - started_at, end_reason = ?, status = 'closed' WHERE citizenid = ? AND ended_at IS NULL AND job <> ?", {
                'superseded', st.cid, job.name,
            })
            if n and n > 0 then Summary.Touch(st.cid, os.time()) end
            open(st, job)
        end
    until not st.reconcileAgain
    st.reconciling = false
end

---Mark the open session as seen now (called on paychecks; bounds crash loss).
function Sessions.Touch(st)
    if not st.session or not DB.ready then return end
    MySQL.update('UPDATE neon_employment_sessions SET last_seen_at = ? WHERE id = ?', { os.time(), st.session.id }, function() end)
end

---Seconds the player has been continuously on duty in their current session.
function Sessions.ActiveSeconds(st)
    if not st.session then return 0 end
    return math.max(0, os.time() - st.session.startedAt)
end

---Seconds on duty in `job` inside [from, to) (closed and open sessions).
---Used by payroll to verify duty time in the paying job during the cycle.
---@return integer|nil seconds (nil = database error)
function Sessions.DutyInWindow(cid, job, from, to)
    if to <= from then return 0 end
    local v, err = DB.scalar([[
        SELECT COALESCE(SUM(GREATEST(0,
            CAST(LEAST(COALESCE(ended_at, ?), ?) AS SIGNED) - CAST(GREATEST(started_at, ?) AS SIGNED))), 0)
        FROM neon_employment_sessions
        WHERE citizenid = ? AND job = ? AND started_at >= ? AND started_at < ? AND (ended_at IS NULL OR ended_at > ?)
    ]], { to, to, from, cid, job, from - maxSeconds(), to, from })
    -- started_at lower bound: sessions are capped at MaxSessionHours, so the
    -- range scan on idx_cid_job_start stays bounded.
    if err then return nil end
    return math.floor(tonumber(v) or 0)
end

---Close sessions of characters that are not online (crash / restart recovery).
function Sessions.RecoverOrphans(onlineCids)
    local rows = DB.query('SELECT id, citizenid, started_at, last_seen_at FROM neon_employment_sessions WHERE ended_at IS NULL')
    local closed = 0
    for _, r in ipairs(rows or {}) do
        if not onlineCids[r.citizenid] then
            closeRow(r.citizenid, r.id, tonumber(r.started_at), tonumber(r.last_seen_at), 'recovered', 'recovered')
            closed = closed + 1
        end
    end
    if closed > 0 then
        Utils.Info(('recovered %d orphaned duty session(s)'):format(closed))
        Audit.Log('sessions_recovered', nil, nil, { count = closed }, 'system')
    end
end

---Total duty seconds per job for a character: closed sessions from the
---daily summary (bounded) + the current open session.
function Sessions.Totals(st)
    local rows = DB.query('SELECT job, SUM(duty_seconds) AS total FROM neon_employment_daily_earnings WHERE citizenid = ? GROUP BY job', { st.cid })
    local totals, all = {}, 0
    for _, r in ipairs(rows or {}) do
        local t = math.floor(tonumber(r.total) or 0)
        if t > 0 then
            totals[r.job] = t
            all = all + t
        end
    end
    if st.session then
        local live = Sessions.ActiveSeconds(st)
        totals[st.session.job] = (totals[st.session.job] or 0) + live
        all = all + live
    end
    return totals, all
end
