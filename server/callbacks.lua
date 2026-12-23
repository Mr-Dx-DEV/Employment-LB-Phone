--[[
    Client -> server API (ox_lib callbacks). The ONLY client-supplied value is
    a job name, validated against the player's real memberships. No callback
    accepts money, grades, timestamps, citizen ids or permissions.
]]

local RATE_WINDOW = 10   -- seconds
local RATE_MAX = 25      -- requests per window per player
local buckets = {}

local function rateLimited(src, name)
    local now = os.time()
    local b = buckets[src]
    if not b or now - b.start >= RATE_WINDOW then
        b = { start = now, count = 0, flagged = false }
        buckets[src] = b
    end
    b.count = b.count + 1
    if b.count > RATE_MAX then
        if not b.flagged then
            b.flagged = true
            Audit.Suspicious(src, 'rate_limited', { callback = name, count = b.count })
        end
        return true
    end
    return false
end

AddEventHandler('playerDropped', function()
    buckets[source] = nil
end)

local function guard(name, handler, allowWithoutDb)
    lib.callback.register(name, function(src, ...)
        if type(src) ~= 'number' or src <= 0 then return nil end
        if rateLimited(src, name) then return { ok = false, message = L('busy') } end
        if not DB.ready and not allowWithoutDb then return { ok = false, message = L('db_unavailable'), code = 'database' } end
        local ok, res = pcall(handler, src, ...)
        if not ok then
            Utils.Error(('%s failed: %s'):format(name, res))
            return { ok = false, message = L('duty_failed') }
        end
        return res
    end)
end

local function validJobArg(src, name, jobName)
    if not Utils.IsValidJobName(jobName) then
        Audit.Suspicious(src, 'invalid_job_argument', { callback = name, value = type(jobName) == 'string' and jobName:sub(1, 64) or type(jobName) })
        return false
    end
    return true
end

local function result(src, ok, message)
    return { ok = ok == true, message = message, dashboard = Sync.BuildDashboard(src) }
end

guard('neon_employment:getDashboard', function(src)
    local st = State.GetVerified(src)
    if not st then return { ok = false, message = L('not_loaded') } end
    st.appOpen = true
    st.dirty = false
    local payload, err = Sync.BuildDashboard(src)
    return { ok = payload ~= nil, message = err, dashboard = payload }
end, true)

guard('neon_employment:appState', function(src, open)
    local st = State.Get(src)
    if not st then return { ok = false } end
    st.appOpen = open == true
    if st.appOpen then Events.CheckEmployment(st) end
    -- Reopened after changes while it was closed: send fresh data now.
    if st.appOpen and st.dirty then
        st.dirty = false
        Sync.Push(src)
    end
    return { ok = true }
end, true)

-- Read-only detail of one membership (clock-in eligibility is evaluated
-- server-side, exactly as the clock-in itself would).
guard('neon_employment:getJob', function(src, jobName)
    if not validJobArg(src, 'getJob', jobName) then return { ok = false, message = L('job_invalid') } end
    local st = State.GetVerified(src)
    if not st then return { ok = false, message = L('not_loaded') } end
    local member = Membership.Find(src, jobName)
    if not member then return { ok = false, message = L('not_employed'), code = 'not_member' } end

    local eligible, reason = true, nil
    if not member.gradeDef then
        eligible, reason = false, L('grade_invalid')
    else
        eligible, reason = Restrictions.CanClockIn(src, jobName, member.grade)
    end
    local canResign, resignReason = Duty.CanResign(src, member)
    local totals = Stats.Job(st.cid, jobName) or { total = 0, count = 0, lastAt = 0 }
    local dutyByJob = Sessions.Totals(st) or {}

    return {
        ok = true,
        job = {
            name = jobName,
            earned = totals.total,
            paychecks = totals.count,
            lastPaidAt = totals.lastAt > 0 and totals.lastAt or nil,
            dutySeconds = dutyByJob[jobName] or 0,
            eligible = eligible == true,
            eligibleReason = reason,
            canResign = canResign == true,
            resignReason = (ServerConfig.Resignation and ServerConfig.Resignation.Enabled) and resignReason or nil,
            resignEnabled = (ServerConfig.Resignation and ServerConfig.Resignation.Enabled) == true,
        },
    }
end)

guard('neon_employment:getEarnings', function(src, range)
    local st = State.GetVerified(src)
    if not st then return { ok = false, message = L('not_loaded') } end
    if type(range) ~= 'string' or not Stats.Ranges[range] then range = 'all' end
    local data = Stats.Range(st.cid, range)
    if not data then return { ok = false, message = L('db_unavailable'), code = 'database' } end
    return { ok = true, earnings = data }
end)

guard('neon_employment:getHistory', function(src, query)
    local st = State.GetVerified(src)
    if not st then return { ok = false, message = L('not_loaded') } end
    query = type(query) == 'table' and query or {}
    local range = type(query.range) == 'string' and query.range or 'all'
    local status = type(query.status) == 'string' and query.status or 'all'
    local data = Stats.History(st.cid, tonumber(query.page) or 1, range, status)
    if not data then return { ok = false, message = L('db_unavailable'), code = 'database' } end
    return { ok = true, history = data }
end)

guard('neon_employment:resign', function(src, jobName)
    if not validJobArg(src, 'resign', jobName) then return { ok = false, message = L('job_invalid') } end
    return result(src, Duty.Resign(src, jobName))
end)

guard('neon_employment:clockIn', function(src, jobName)
    if not validJobArg(src, 'clockIn', jobName) then return { ok = false, message = L('job_invalid') } end
    return result(src, Duty.ClockIn(src, jobName))
end)

guard('neon_employment:clockOut', function(src)
    return result(src, Duty.ClockOut(src))
end)

guard('neon_employment:setActive', function(src, jobName)
    if not validJobArg(src, 'setActive', jobName) then return { ok = false, message = L('job_invalid') } end
    return result(src, Duty.SetActive(src, jobName))
end)
