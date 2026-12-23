--[[
    Startup, restart recovery and framework event wiring.

    Payroll cycle rules applied here (details in server/cycles.lua):
      login / reconnect       -> Payroll.OnLoaded (paused cycle resumes, never
                                 an immediate payment)
      logout / disconnect     -> Payroll.OnUnloaded (cycle paused)
      character switch        -> old character paused, new character loaded
      job / duty change       -> NO effect on the cycle
      resource start          -> online characters adopted (cycle continues)
      resource stop           -> all cycles paused
]]

local started = false
local jobDebounce = {}

local function unloadState(st, reason)
    st.unloading = true
    Sessions.Close(st, reason)
    Payroll.OnUnloaded(st, reason)
    State.Save(st, { logoutAt = os.time() })
end

local function track(src, adopt)
    local cid = Bridge.GetCitizenId(src)
    if not cid then return nil end
    local existing = State.Get(src)
    if existing and existing.cid ~= cid then
        -- Same server id, different character: close the old one first.
        State.Remove(src)
        unloadState(existing, 'character_switch')
    elseif existing then
        return existing
    end
    local st = State.Create(src, cid)
    Payroll.OnLoaded(st, adopt)
    return st
end

---------------------------------------------------------------------------
-- Framework events (hints only; state is always re-read)
---------------------------------------------------------------------------
Bridge.On('loaded', function(src)
    if not started then return end
    CreateThread(function()
        local st = track(src, false)
        if not st then return end
        Duty.ApplyLoginPolicy(st)
        Sessions.Reconcile(st)
        st.job = Bridge.GetPrimaryJob(src)
        State.Save(st)
        Sync.Push(src)
        Events.CheckEmployment(st)
    end)
end)

local function unload(src, reason)
    local st = State.Get(src)
    if not st then return end
    State.Remove(src)
    st.unloading = true

    -- Synchronous part: the framework still has the player object here.
    local job = Bridge.GetPrimaryJob(src)
    local wasOnDuty = job and job.onduty or false
    st.job = job
    if ServerConfig.Duty.ClockOutOnDisconnect and wasOnDuty then
        Bridge.SetDuty(src, false)
        Bridge.SavePlayer(src)
    end

    -- Database part runs in its own thread.
    CreateThread(function()
        Sessions.Close(st, reason)
        Payroll.OnUnloaded(st, reason)
        if st.job then st.job.onduty = wasOnDuty end -- remembered for LoginPolicy 'restore'
        State.Save(st, { logoutAt = os.time() })
        Stats.Invalidate(st.cid)
        Audit.Log('player_unloaded', src, st.cid, { reason = reason, onduty = wasOnDuty, job = job and job.name }, 'system')
    end)
end

Bridge.On('unload', function(src)
    unload(src, 'logout')
end)

AddEventHandler('playerDropped', function()
    local src = source
    -- Fallback when the framework did not emit an unload for this player.
    if State.Get(src) then unload(src, 'disconnect') end
end)

Bridge.On('job', function(src)
    if not started or jobDebounce[src] then return end
    jobDebounce[src] = true
    SetTimeout(150, function()
        jobDebounce[src] = nil
        local st = State.GetVerified(src)
        if not st then
            -- The framework may report a different character on this source.
            if State.Get(src) then CreateThread(function() track(src, false) end) end
            return
        end
        Sessions.Reconcile(st)
        st.job = Bridge.GetPrimaryJob(src)
        State.Save(st)
        Sync.Push(src)
        Events.CheckEmployment(st)
    end)
end)

Bridge.On('groups', function(src)
    if not started then return end
    Sync.Push(src)
    Events.CheckEmployment(State.GetVerified(src))
end)

Bridge.On('money', function(src, account, amount, op, reason)
    if not started then return end
    if not ServerConfig.Observe.Reasons[reason] or op ~= 'add' then return end
    CreateThread(function()
        Payroll.OnMoney(src, account, amount, op, reason)
    end)
end)

---------------------------------------------------------------------------
-- Startup
---------------------------------------------------------------------------
CreateThread(function()
    if not Bridge.Framework then return end

    local waited = 0
    while not Bridge.Ready() and waited < 60000 do
        Wait(500)
        waited = waited + 500
    end
    if not Bridge.Ready() then
        Utils.Error('framework did not start in time; neon_employment is idle.')
        return
    end

    if not DB.Init() then
        Utils.Error('database initialisation failed; neon_employment is idle.')
        return
    end

    Payroll.Init()

    -- Resource restart recovery: adopt characters that are already loaded.
    local online = {}
    for _, src in ipairs(Bridge.GetLoadedPlayers()) do
        local st = track(src, true)
        if st then online[st.cid] = true end
    end
    Sessions.RecoverOrphans(online)
    for _, st in pairs(State.players) do
        Sessions.Reconcile(st)
        State.Save(st)
        Events.CheckEmployment(st)
    end

    started = true
    Payroll.StartScheduler()
    TriggerClientEvent('neon_employment:client:serverReady', -1)

    if DB.GetMeta('summary_rebuild_needed') then
        Utils.Info('rebuilding the earnings summary from the ledger (one-time, after the schema upgrade)...')
        Summary.RebuildAll(function(count, failed)
            if failed == 0 then DB.DeleteMeta('summary_rebuild_needed') end
            Utils.Info(('earnings summary rebuilt for %d character(s), %d failed'):format(count, failed))
        end)
    end

    Utils.Info(('started: framework=%s, membership=%s, payroll=%s (%s)'):format(
        Bridge.Framework, Bridge.MembershipProvider(), Payroll.mode, Payroll.Status()))
end)

AddEventHandler('onResourceStop', function(name)
    if name ~= GetCurrentResourceName() then return end
    -- Duty sessions stay open on purpose: they are resumed on the next start
    -- for players who are still on duty, or closed by RecoverOrphans.
    -- Payroll cycles are paused (async write) so a restart never counts as
    -- cycle time and never triggers a payment by itself.
    Payroll.PauseAll('resource_stop', true)
    for _, st in pairs(State.players) do State.Save(st) end
end)
