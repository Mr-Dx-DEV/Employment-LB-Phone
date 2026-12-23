--[[
    Server events for other resources (docs/EXPORTS.md "Server events").

    Local server events only: they are sent with TriggerEvent and are never
    registered as net events, so a client cannot trigger them here. They report
    what already happened. Nothing in this resource listens to them, so a
    listener can never influence duty, jobs or payroll.
]]

Events = {}

-- Membership providers may write a moment after the framework event
-- (snipe-multijob does), so a change is read twice before it is reported.
local CONFIRM_MS = 1000

---@param name string event name without the neon_employment:server: prefix
---@param st PlayerState
---@param data table
function Events.Emit(name, st, data)
    data.source = st.src
    data.citizenid = st.cid
    data.at = os.time()
    local ok, err = pcall(TriggerEvent, 'neon_employment:server:' .. name, data)
    if not ok then Utils.Error(('event "%s" failed: %s'):format(name, err)) end
end

---Report audit records that staff may want to see elsewhere (server/audit.lua).
---`detail` is already sanitized; listeners get their own copy.
function Events.Audit(action, citizenid, detail, actor)
    local name
    if actor:sub(1, 6) == 'admin:' then
        name = 'adminAction'
    elseif action == 'payroll_suspended' then
        name = 'payrollSuspended'
    else
        return
    end
    local ok, err = pcall(TriggerEvent, 'neon_employment:server:' .. name, {
        action = action, actor = actor, citizenid = citizenid, detail = detail or {}, at = os.time(),
    })
    if not ok then Utils.Error(('event "%s" failed: %s'):format(name, err)) end
end

---------------------------------------------------------------------------
-- Employment changes
---------------------------------------------------------------------------
---Current jobs and grades, or nil when they cannot be read reliably. A failed
---read must never look like a player losing their jobs.
local function read(st)
    local provider = Bridge.MembershipProvider()
    local ok, list, complete = pcall(Bridge.GetMemberships, st.src)
    if not ok or complete == false then return nil end
    -- The read may have waited for the database: check again who this is.
    if State.Get(st.src) ~= st or State.GetVerified(st.src) ~= st then return nil end
    if Bridge.MembershipProvider() ~= provider then return nil end
    local primary = Bridge.GetPrimaryJob(st.src)
    if not primary then return nil end

    local jobs = {}
    for _, m in ipairs(list) do
        if not Config.IgnoredJobs[m.name] then jobs[m.name] = m.grade end
    end
    if not Config.IgnoredJobs[primary.name] then
        -- Primary job changed during the read; its own framework event follows.
        if jobs[primary.name] == nil then return nil end
        jobs[primary.name] = primary.grade
    end
    return { provider = provider, jobs = jobs, primary = primary.name }
end

local function same(a, b)
    if a.primary ~= b.primary then return false end
    for job, grade in pairs(a.jobs) do if b.jobs[job] ~= grade then return false end end
    for job in pairs(b.jobs) do if a.jobs[job] == nil then return false end end
    return true
end

local function label(job)
    local def = Bridge.GetJobDef(job)
    return def and def.label or job
end

local function check(st)
    local prev, cur = st.employment, read(st)
    if not cur then return end
    if prev and prev.provider == cur.provider then
        if same(prev, cur) then return end
        Wait(CONFIRM_MS)
        cur = read(st)
        if not cur then return end
    end
    st.employment = cur
    -- First read, or another membership provider: nothing to compare with.
    if not prev or prev.provider ~= cur.provider then return end

    for job, grade in pairs(cur.jobs) do
        local old = prev.jobs[job]
        if old == nil then
            Events.Emit('employmentAdded', st, { job = job, jobLabel = label(job), grade = grade })
        elseif old ~= grade then
            Events.Emit('gradeUpdated', st, { job = job, jobLabel = label(job), grade = grade, previousGrade = old })
        end
    end
    for job, grade in pairs(prev.jobs) do
        if cur.jobs[job] == nil then
            Events.Emit('employmentRemoved', st, { job = job, jobLabel = label(job), grade = grade })
        end
    end
    if prev.primary ~= cur.primary then
        Events.Emit('primaryJobSwitched', st, { job = cur.primary, jobLabel = label(cur.primary), previousJob = prev.primary })
    end
end

---Compare the player's jobs with the last known ones and report differences.
---Runs in its own thread; overlapping calls for one player are merged.
function Events.CheckEmployment(st)
    if not st then return end
    if st.checkingJobs then
        st.checkJobsAgain = true
        return
    end
    st.checkingJobs = true
    CreateThread(function()
        repeat
            st.checkJobsAgain = false
            local ok, err = pcall(check, st)
            if not ok then Utils.Error(('employment check failed: %s'):format(err)) end
        until not st.checkJobsAgain
        st.checkingJobs = false
    end)
end
