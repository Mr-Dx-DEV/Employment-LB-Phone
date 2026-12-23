-- In-memory replacements for the SQL-backed modules, faithful to the
-- constraints in sql/install.sql (UNIQUE idem_key, UNIQUE (citizenid, cycle_id),
-- conditional status transitions).

FAIL = {}      -- FAIL.find / FAIL.reserve / FAIL.flag = true, FAIL.transition[to] = true, FAIL.cycleSave = true
YIELD = {}     -- YIELD.find = true -> FindCycle yields once (simulates an await)
DUTY = {}      -- DUTY[cid .. ':' .. job] = seconds returned by Sessions.DutyInWindow

local ledger = { rows = {}, nextId = 1 }
LEDGER = ledger

function RESET_LEDGER()
    ledger.rows = {}
    ledger.nextId = 1
end

local function rowsWhere(fn)
    local out = {}
    for _, r in ipairs(ledger.rows) do if fn(r) then out[#out + 1] = r end end
    return out
end
ROWS = rowsWhere

Ledger = {}
function Ledger.FindCycle(cid, cycleId)
    if YIELD.find then YIELD.find = nil; coroutine.yield() end
    if FAIL.find then return nil, 'db down' end
    for _, r in ipairs(ledger.rows) do
        if r.citizenid == cid and r.cycle_id == cycleId then return { id = r.id, status = r.status, amount = r.amount } end
    end
    return nil
end
function Ledger.Reserve(r)
    if FAIL.reserve then return nil, 'db down', false end
    for _, x in ipairs(ledger.rows) do
        if x.idem_key == r.ref or (x.citizenid == r.cid and r.cycleId and x.cycle_id == r.cycleId) then
            return nil, "Duplicate entry 'x' for key 'uq_idem'", true
        end
    end
    assert(math.type(r.amount) == 'integer', 'amount must be an integer, got ' .. tostring(r.amount))
    local row = {
        id = ledger.nextId, idem_key = r.ref, citizenid = r.cid, cycle_id = r.cycleId, job = r.job, job_label = r.jobLabel,
        grade = r.grade, kind = r.kind, engine = 'neon', amount = r.amount, account = r.account, funding = r.funding,
        status = r.status or 'reserved', failure_reason = r.reason, duty_seconds = r.dutySeconds,
        society_debited = 0, society_refunded = 0, created_at = NOW,
    }
    ledger.nextId = ledger.nextId + 1
    ledger.rows[#ledger.rows + 1] = row
    return row.id, nil, false
end
function Ledger.Transition(id, from, to, fields)
    if FAIL.transition and FAIL.transition[to] then return false, 'db down' end
    local r = ledger.rows[id]
    if not r then return false end
    local okFrom = false
    for _, f in ipairs(from) do if r.status == f then okFrom = true end end
    if not okFrom then return false end
    r.status = to
    for k, v in pairs(fields or {}) do r[k] = v end
    return true
end
function Ledger.Flag(id, col, status)
    if FAIL.flag then return false, 'db down' end
    local r = ledger.rows[id]
    if not r or r.status ~= status then return false end
    r[col] = 1
    return true
end
function Ledger.ReconcileStartup()
    local c = { reserved_failed = 0, reserved_refund = 0, reserved_unknown = 0, paying_unknown = 0, legacy_unknown = 0 }
    for _, r in ipairs(ledger.rows) do
        if r.status == 'reserved' and r.funding ~= 'society' then r.status, r.failure_reason = 'failed', 'interrupted_before_payment'; c.reserved_failed = c.reserved_failed + 1
        elseif r.status == 'reserved' and r.society_debited == 1 then r.status, r.failure_reason = 'failed', 'interrupted_refund_required'; c.reserved_refund = c.reserved_refund + 1
        elseif r.status == 'reserved' then r.status, r.failure_reason = 'unknown', 'interrupted_society_debit'; c.reserved_unknown = c.reserved_unknown + 1
        elseif r.status == 'paying' then r.status, r.failure_reason = 'unknown', 'interrupted_during_payment'; c.paying_unknown = c.paying_unknown + 1
        elseif r.status == 'pending' then r.status = 'unknown'; c.legacy_unknown = c.legacy_unknown + 1 end
    end
    return c
end

-- Cycle store
STATE_ROWS = {}
Cycles.store = {}
function Cycles.store.load(cid)
    if FAIL.cycleLoad then return nil, 'db down' end
    local r = STATE_ROWS[cid]
    if not r then return nil end
    local o = {}
    for k, v in pairs(r) do o[k] = v end
    return o
end
local function save(cid, c, paused)
    STATE_ROWS[cid] = {
        citizenid = cid, cycle_id = c.id, cycle_seq = c.seq, cycle_started_at = c.startedAt, interval_seconds = c.interval,
        next_pay_at = c.dueAt, paused_remaining = paused and paused.remaining or nil, paused_at = paused and paused.at or nil,
        pause_reason = paused and paused.reason or nil, last_paid_at = c.lastPaidAt, last_paid_cycle = c.lastPaidCycle, updated_at = NOW,
    }
end
function Cycles.store.save(cid, c, paused)
    if FAIL.cycleSave then return false end
    save(cid, c, paused)
    return true
end
function Cycles.store.saveAsync(cid, c, paused) save(cid, c, paused) end

-- Sessions / summary / stats / sync
RealSessions = Sessions -- used by the server event tests
Sessions = {}
function Sessions.DutyInWindow(cid, job, from, to)
    if FAIL.duty then return nil end
    return DUTY[cid .. ':' .. job] or 0
end
function Sessions.Touch() end
function Sessions.Close(st) st.session = nil end
function Sessions.ActiveSeconds() return 0 end
SUMMARY_TOUCHES = 0
Summary = { Touch = function() SUMMARY_TOUCHES = SUMMARY_TOUCHES + 1 end, DateOf = Summary.DateOf }
Stats = { Invalidate = function() end }
NOTIFY = {}
Sync = {
    Push = function() end, PushAll = function() end,
    Notify = function(src, title, msg) NOTIFY[#NOTIFY + 1] = { src = src, msg = msg } end,
}

-- Society via the real Society module + the 'custom' adapter
SOCIETY = { mechanic = 1000 }
SOCIETY_MODE = 'ok'  -- ok | throw
ServerConfig.Payroll.Funding.Adapter = 'custom'
ServerConfig.Payroll.Funding.Custom = {
    balance = function(job) return SOCIETY[job] end,
    remove = function(job, amount)
        if SOCIETY_MODE == 'throw' then error('society exploded') end
        if (SOCIETY[job] or 0) < amount then return false end
        SOCIETY[job] = SOCIETY[job] - amount
        return true
    end,
    add = function(job, amount) SOCIETY[job] = (SOCIETY[job] or 0) + amount; return true end,
}

-- Capture audit actions and errors.
local realAudit = Audit.Log
Audit.Log = function(action, src, cid, detail, actor)
    LOG.audit[#LOG.audit + 1] = { action = action, cid = cid, detail = detail, actor = actor }
    return realAudit(action, src, cid, detail, actor)
end
Utils.Error = function(m) LOG.errors[#LOG.errors + 1] = m end
Utils.Warn = function(m) LOG.warns[#LOG.warns + 1] = m end
Utils.Info = function() end
