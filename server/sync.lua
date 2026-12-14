--[[
    Dashboard payloads, live pushes and notifications.

    Pushes are event driven (job/duty change, paycheck, payroll state) and
    debounced per player. They are only sent while the player has the app
    open; otherwise the player is marked dirty and the app pulls fresh data
    when it opens. The countdown itself never generates traffic: the UI
    counts down locally against server timestamps.
]]

Sync = { pending = {} }

local PUSH_DEBOUNCE_MS = 300

function Sync.BuildDashboard(src)
    local st = State.GetVerified(src)
    if not st then return nil, L('not_loaded') end

    local jobs, primary = Membership.Get(src)
    st.job = primary

    local stats = DB.ready and Stats.Get(st.cid) or nil
    -- Duty time: closed sessions from the cached summary + the live session
    -- (no extra query per phone open).
    local dutyByJob, dutyTotal = {}, 0
    for job, s in pairs(stats and stats.dutyByJob or {}) do
        dutyByJob[job] = s
        dutyTotal = dutyTotal + s
    end
    if st.session then
        local live = Sessions.ActiveSeconds(st)
        dutyByJob[st.session.job] = (dutyByJob[st.session.job] or 0) + live
        dutyTotal = dutyTotal + live
    end
    local earnedByJob = {}
    if stats and stats.byJob then
        for _, e in ipairs(stats.byJob) do earnedByJob[e.job] = e end
    end
    local resignOn = ServerConfig.Resignation and ServerConfig.Resignation.Enabled
    for _, j in ipairs(jobs) do
        j.dutySeconds = dutyByJob[j.name] or 0
        local e = earnedByJob[j.name]
        j.earned = e and e.total or 0
        j.paychecks = e and e.count or 0
        j.canResign = false
        if resignOn then
            local def = Bridge.GetJobDef(j.name)
            j.canResign = Duty.CanResign(src, def and { name = j.name, grade = j.grade, def = def, gradeDef = def.grades[j.grade] }) == true
        end
    end

    local ui = Utils.UiLocale()
    local active = nil
    if primary and not Config.IgnoredJobs[primary.name] then
        active = {
            name = primary.name, label = primary.label, grade = primary.grade,
            gradeName = primary.gradeName, onDuty = primary.onduty,
        }
    end

    return {
        app = { name = Config.App.name, subtitle = Config.App.subtitle },
        locale = ui,
        currency = Config.Currency,
        serverNow = os.time(),
        reporting = {
            utcOffsetMinutes = tonumber(ServerConfig.Reporting.UtcOffsetMinutes) or 0,
            timezone = ServerConfig.Reporting.TimezoneLabel,
            weekStartsOn = tonumber(ServerConfig.Reporting.WeekStartsOn) or 1,
        },
        maxJobs = Config.MaxJobs,
        jobs = jobs,
        active = active,
        onDuty = primary ~= nil and primary.onduty == true and not Config.IgnoredJobs[primary.name],
        payroll = Payroll.Describe(st),
        stats = stats,
        duty = {
            totalSeconds = dutyTotal,
            sessionStartedAt = st.session and st.session.startedAt or nil,
        },
        database = DB.healthy,
    }
end

---Debounced push of a fresh dashboard to one player.
function Sync.Push(src)
    local st = State.Get(src)
    if not st then return end
    if not st.appOpen then
        st.dirty = true
        return
    end
    if Sync.pending[src] then return end
    Sync.pending[src] = true
    SetTimeout(PUSH_DEBOUNCE_MS, function()
        Sync.pending[src] = nil
        local payload = Sync.BuildDashboard(src)
        if payload then TriggerClientEvent('neon_employment:client:update', src, payload) end
    end)
end

function Sync.PushAll()
    for src in pairs(State.players) do Sync.Push(src) end
end

---Phone notification (falls back to ox_lib notify when LB Phone is absent).
function Sync.Notify(src, title, content, kind)
    if Config.App.notifications and GetResourceState(Config.Resources.phone) == 'started' then
        local ok = pcall(function()
            exports[Config.Resources.phone]:SendNotification(src, {
                app = Config.App.identifier,
                title = title,
                content = content,
            })
        end)
        if ok then return end
    end
    TriggerClientEvent('ox_lib:notify', src, { title = title, description = content, type = kind or 'inform' })
end
