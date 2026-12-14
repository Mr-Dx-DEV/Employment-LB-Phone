--[[
    Pay cycles (managed mode). One cycle per character at a time, persisted in
    neon_employment_payroll_state. Cycle ids are generated here only.

    Lifecycle (docs/PAYROLL.md "Cycle lifecycle"):
      * A cycle counts time only while the character is loaded AND payroll is
        active. It is never reset by job switches, duty changes, opening the
        app or a grade change.
      * Clean logout / disconnect / character switch / resource stop /
        suspension / deactivation: the cycle is PAUSED with its remaining
        seconds saved.
      * Login / resource start / resume: a paused cycle RESUMES with at least
        Resume.MinRemainingSeconds left, so reconnecting can never trigger an
        immediate payment. Paused cycles older than Resume.MaxPausedHours are
        abandoned (no payment) and a fresh cycle starts.
      * A cycle still marked running at login means the previous session ended
        uncleanly (server crash): it is abandoned without payment, because the
        time the character was really online cannot be proven.
      * Resource restart while the character stays online: a running cycle is
        kept; if its due time passed during the restart it is rescheduled
        MinRemainingSeconds ahead (same cycle id, still paid at most once).
      * Settlement completes a cycle and opens the next one, anchored on the
        previous due time (no drift). Missed cycles are never paid later.
]]

Cycles = {}

local P = ServerConfig.Payroll

function Cycles.Interval()
    return math.max(60, math.floor(tonumber(P.IntervalSeconds) or 420))
end

local function minRemaining()
    return math.max(5, math.floor(tonumber(P.Resume and P.Resume.MinRemainingSeconds) or 60))
end

local function maxPaused()
    return math.floor((tonumber(P.Resume and P.Resume.MaxPausedHours) or 24) * 3600)
end

local B36 = '0123456789abcdefghijklmnopqrstuvwxyz'
local function base36(n)
    n = math.floor(n)
    if n <= 0 then return '0' end
    local s = ''
    while n > 0 do
        local r = n % 36
        s = B36:sub(r + 1, r + 1) .. s
        n = n // 36
    end
    return s
end

local function randomHex(len)
    local t = {}
    for i = 1, len do t[i] = ('%x'):format(math.random(0, 15)) end
    return table.concat(t)
end

---Server-generated cycle id: <time36>-<seq36>-<random>, at most 40 chars.
function Cycles.NewId(now, seq)
    return ('%s-%s-%s'):format(base36(now), base36(seq), randomHex(8))
end

---------------------------------------------------------------------------
-- Persistence (replaceable in tests)
---------------------------------------------------------------------------
Cycles.store = {}

function Cycles.store.load(cid)
    return DB.single('SELECT * FROM neon_employment_payroll_state WHERE citizenid = ?', { cid })
end

local UPSERT = [[
    INSERT INTO neon_employment_payroll_state
        (citizenid, cycle_id, cycle_seq, cycle_started_at, interval_seconds, next_pay_at,
         paused_remaining, paused_at, pause_reason, last_paid_at, last_paid_cycle, updated_at)
    VALUES (?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?)
    ON DUPLICATE KEY UPDATE cycle_id = VALUES(cycle_id), cycle_seq = VALUES(cycle_seq),
        cycle_started_at = VALUES(cycle_started_at), interval_seconds = VALUES(interval_seconds),
        next_pay_at = VALUES(next_pay_at), paused_remaining = VALUES(paused_remaining),
        paused_at = VALUES(paused_at), pause_reason = VALUES(pause_reason),
        last_paid_at = VALUES(last_paid_at), last_paid_cycle = VALUES(last_paid_cycle),
        updated_at = VALUES(updated_at)
]]

local function params(cid, c, paused)
    return {
        cid, c.id, c.seq, c.startedAt, c.interval, c.dueAt,
        paused and paused.remaining or nil, paused and paused.at or nil, paused and paused.reason or nil,
        c.lastPaidAt, c.lastPaidCycle, os.time(),
    }
end

---@return boolean ok
function Cycles.store.save(cid, c, paused)
    local _, err = DB.query(UPSERT, params(cid, c, paused))
    return err == nil
end

---Fire-and-forget save (resource stop: awaiting is not possible there).
function Cycles.store.saveAsync(cid, c, paused)
    if not DB.ready then return end
    MySQL.query(UPSERT, params(cid, c, paused), function() end)
end

---------------------------------------------------------------------------
-- Helpers
---------------------------------------------------------------------------
local function position(src)
    local ped = GetPlayerPed(src)
    if not ped or ped == 0 then return nil end
    return GetEntityCoords(ped)
end

local function fromRow(row)
    return {
        id = row.cycle_id,
        seq = math.floor(tonumber(row.cycle_seq) or 0),
        startedAt = math.floor(tonumber(row.cycle_started_at) or 0),
        interval = math.max(60, math.floor(tonumber(row.interval_seconds) or Cycles.Interval())),
        dueAt = math.floor(tonumber(row.next_pay_at) or 0),
        lastPaidAt = tonumber(row.last_paid_at),
        lastPaidCycle = row.last_paid_cycle,
    }
end

local function persist(st)
    if Cycles.store.save(st.cid, st.cycle) then
        st.cycleDirty = nil
    else
        st.cycleDirty = true -- retried by the scheduler
    end
end

---Open a brand-new cycle starting at `startAt`.
local function open(st, startAt, prev, reason)
    local interval = Cycles.Interval()
    local seq = (prev and prev.seq or 0) + 1
    st.cycle = {
        id = Cycles.NewId(startAt, seq),
        seq = seq,
        startedAt = startAt,
        interval = interval,
        dueAt = startAt + interval,
        lastPaidAt = prev and prev.lastPaidAt or nil,
        lastPaidCycle = prev and prev.lastPaidCycle or nil,
        startPos = position(st.src),
    }
    persist(st)
    if reason ~= 'next' then -- routine rollovers are visible in the ledger
        Audit.Log('cycle_opened', st.src, st.cid, { cycle = st.cycle.id, due = st.cycle.dueAt, reason = reason }, 'system')
    end
    return st.cycle
end

---------------------------------------------------------------------------
-- Public API
---------------------------------------------------------------------------

---Load or create the character's cycle. opts.adopt = the character stayed
---online (resource restart, activation, resume after suspension).
---@return boolean ok (false = database error; caller retries later)
function Cycles.Load(st, opts)
    opts = opts or {}
    local now = os.time()
    local row, err = Cycles.store.load(st.cid)
    if err then
        st.cycle = nil
        st.cycleRetryAt = now + 30
        return false
    end
    st.cycleRetryAt = nil

    if not row then
        open(st, now, nil, 'first')
        return true
    end

    local c = fromRow(row)
    local pausedRemaining = tonumber(row.paused_remaining)

    if pausedRemaining then
        local pausedAt = tonumber(row.paused_at) or 0
        if now - pausedAt > maxPaused() then
            Audit.Log('cycle_abandoned', st.src, st.cid, { cycle = c.id, reason = 'pause_expired' }, 'system')
            open(st, now, c, 'pause_expired')
            return true
        end
        local remaining = math.min(c.interval, math.max(minRemaining(), math.floor(pausedRemaining)))
        c.dueAt = now + remaining
        c.startPos = position(st.src)
        st.cycle = c
        persist(st)
        Audit.Log('cycle_resumed', st.src, st.cid, { cycle = c.id, remaining = remaining, from = row.pause_reason }, 'system')
        return true
    end

    -- Running row.
    if opts.adopt then
        if c.dueAt > now + c.interval then c.dueAt = now + c.interval end
        if c.dueAt <= now then
            c.dueAt = now + minRemaining()
            Audit.Log('cycle_rescheduled', st.src, st.cid, { cycle = c.id, reason = 'due_during_restart' }, 'system')
        end
        c.startPos = position(st.src)
        st.cycle = c
        persist(st)
        return true
    end

    Audit.Log('cycle_abandoned', st.src, st.cid, { cycle = c.id, reason = 'unclean_shutdown' }, 'system')
    open(st, now, c, 'unclean_shutdown')
    return true
end

---Pause the character's cycle (logout, disconnect, switch, stop, suspend).
---@param async boolean|nil use fire-and-forget write (resource stop)
function Cycles.Pause(st, reason, async)
    local c = st.cycle
    if not c then return end
    st.cycle = nil
    local now = os.time()
    local paused = { remaining = math.max(0, c.dueAt - now), at = now, reason = reason }
    if async then
        Cycles.store.saveAsync(st.cid, c, paused)
    elseif not Cycles.store.save(st.cid, c, paused) then
        -- Not saved: the row stays "running" and the next login treats it as
        -- an unclean end (cycle abandoned, never paid twice).
        Utils.Warn(('could not pause payroll cycle for %s'):format(st.cid))
    end
end

---Finish the current cycle and open the next one.
---@param paid boolean the cycle ended with a verified payment
function Cycles.Complete(st, now, paid)
    local prev = st.cycle
    if not prev then return end
    if paid then
        prev.lastPaidAt = now
        prev.lastPaidCycle = prev.id
    end
    local interval = Cycles.Interval()
    local startAt = prev.dueAt
    if startAt + interval <= now then startAt = now end -- delayed settlement: never "catch up"
    if startAt > now then startAt = now end
    open(st, startAt, prev, 'next')
end

---Retry a failed state write.
function Cycles.Flush(st)
    if st.cycle and st.cycleDirty then persist(st) end
end
