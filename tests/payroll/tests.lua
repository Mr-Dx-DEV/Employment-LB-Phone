-- Scenario tests for the real payroll engine (server/payroll.lua,
-- server/cycles.lua, server/conflicts.lua, server/society.lua,
-- bridge/server/qb.lua, server/time.lua) with in-memory storage.

local P = ServerConfig.Payroll
local T = { passed = 0, failed = 0, names = {} }
local current

local function check(cond, msg)
    if cond then T.passed = T.passed + 1 else
        T.failed = T.failed + 1
        print(('  FAIL [%s]: %s'):format(current, msg))
    end
end
local function eq(a, b, msg) check(a == b, ('%s (expected %s, got %s)'):format(msg, tostring(b), tostring(a))) end

local BASE = 1765400000
local origMemberships = Bridge.GetMemberships
local KNOWN = P.KnownPayrollSystems

local function reset()
    NOW = BASE
    RESET_LEDGER()
    STATE_ROWS, PLAYERS, FAIL, YIELD, DUTY, META, NOTIFY = {}, {}, {}, {}, {}, {}, {}
    LOG.audit, LOG.errors, LOG.warns = {}, {}, {}
    SOCIETY, SOCIETY_MODE = { mechanic = 1000 }, 'ok'
    RESOURCES = { ['qb-core'] = 'started', ['lb-phone'] = 'started' }
    QB_CONFIG.Money.PayCheckEnabled = false
    State.players = {}
    P.Mode = 'managed'
    P.IntervalSeconds = 420
    P.OffDuty = { Enabled = true, Amount = 200, Eligibility = 'everyone' }
    P.Salary = { Basis = 'settlement', MinDutySeconds = 120, MaxAmount = 25000 }
    P.JobOverrides = {}
    P.ExcludedJobs = {}
    P.KnownPayrollSystems = KNOWN
    P.Funding.Default = 'government'
    P.Funding.InsufficientFunds = 'skip'
    P.Afk = { Enabled = false, MinDistance = 5.0, Behaviour = 'offduty' }
    P.Resume = { MinRemainingSeconds = 60, MaxPausedHours = 24 }
    Payroll.mode, Payroll.activated, Payroll.suspended, Payroll.suspendReason = 'managed', true, false, nil
    Payroll.conflicts, Payroll.cidLocks, Payroll.pendingWrites, Payroll.running = {}, {}, {}, 0
    Payroll.fwLastAt = nil
    Bridge.GetMemberships = origMemberships
    THREADS = {}
    EMITTED = {}
end

local function test(name, fn)
    current = name
    reset()
    local ok, err = pcall(fn)
    if not ok then
        T.failed = T.failed + 1
        print(('  ERROR [%s]: %s'):format(name, tostring(err)))
    end
    T.names[#T.names + 1] = name
end

local function addPlayer(src, cid, job, grade, onduty, bank)
    PLAYERS[src] = { citizenid = cid, job = { name = job, grade = grade, onduty = onduty }, money = { bank = bank or 1000, cash = 0 }, pos = vec3(0, 0, 0) }
    local st = State.Create(src, cid)
    Payroll.OnLoaded(st, false)
    return st
end

local function settleAt(st, t)
    NOW = t or (st.cycle and st.cycle.dueAt or NOW)
    Payroll._settle(st)
    RUN_THREADS()
end

local function bank(src) return PLAYERS[src].money.bank end
local function rowsFor(cid) return ROWS(function(r) return r.citizenid == cid end) end
local function audited(action)
    for _, a in ipairs(LOG.audit) do if a.action == action then return a end end
    return nil
end

---------------------------------------------------------------------------
test('disabled mode issues no money and has no cycle', function()
    Payroll.mode, Payroll.activated = 'disabled', false
    local st = addPlayer(1, 'A', 'mechanic', 1, true)
    check(st.cycle == nil, 'no cycle in disabled mode')
    settleAt(st, NOW + 10000)
    eq(bank(1), 1000, 'bank unchanged')
    eq(#LEDGER.rows, 0, 'no ledger rows')
    eq(Payroll.Describe(st).timing, 'unknown', 'no countdown')
end)

test('awaiting activation: managed but not activated pays nothing', function()
    Payroll.activated = false
    local st = addPlayer(1, 'A', 'mechanic', 1, true)
    check(st.cycle == nil, 'no cycle before activation')
    eq(Payroll.Status(), 'awaiting_activation', 'status')
    settleAt(st, NOW + 10000)
    eq(bank(1), 1000, 'bank unchanged')
end)

test('no employment: off-duty salary 200', function()
    local st = addPlayer(1, 'A', 'unemployed', 0, false)
    eq(st.cycle.dueAt, BASE + 420, 'first cycle due after 420 s')
    settleAt(st)
    eq(bank(1), 1200, 'paid 200')
    local r = rowsFor('A')[1]
    eq(r.status, 'settled', 'row settled')
    eq(r.kind, 'off_duty', 'kind off_duty')
    eq(r.funding, 'government', 'government funded')
end)

test('one employment on duty with minimum duty met: grade salary', function()
    local st = addPlayer(1, 'A', 'mechanic', 1, true)
    DUTY['A:mechanic'] = 300
    settleAt(st)
    eq(bank(1), 1260, 'paid 260 grade salary')
    eq(rowsFor('A')[1].kind, 'on_duty', 'on_duty row')
    eq(rowsFor('A')[1].duty_seconds, 300, 'duty evidence stored')
end)

test('off duty with a job: off-duty salary only', function()
    local st = addPlayer(1, 'A', 'mechanic', 2, false)
    DUTY['A:mechanic'] = 420
    settleAt(st)
    eq(bank(1), 1200, 'paid off-duty 200 (not 400)')
end)

test('ten employments: only the active job pays, once per cycle', function()
    Bridge.GetMemberships = function()
        local l = {}
        for i = 1, 9 do l[i] = { name = 'job' .. i, grade = 0 } end
        l[10] = { name = 'mechanic', grade = 2 }
        return l
    end
    local st = addPlayer(1, 'A', 'mechanic', 2, true)
    DUTY['A:mechanic'] = 400
    settleAt(st)
    eq(bank(1), 1400, 'paid only the active job salary')
    eq(#rowsFor('A'), 1, 'exactly one row for the cycle')
end)

test('job switch before payday: cycle not reset, new salary needs duty in the new job', function()
    local st = addPlayer(1, 'A', 'taxi', 0, true)
    local id, due = st.cycle.id, st.cycle.dueAt
    NOW = BASE + 400
    PLAYERS[1].job = { name = 'mechanic', grade = 2, onduty = true } -- switched 20 s before payday
    DUTY['A:mechanic'] = 20
    DUTY['A:taxi'] = 380
    eq(st.cycle.id, id, 'cycle id unchanged by job switch')
    eq(st.cycle.dueAt, due, 'due time unchanged by job switch')
    settleAt(st)
    eq(bank(1), 1200, 'off-duty 200, not the 400 of the new job')
    eq(rowsFor('A')[1].kind, 'off_duty', 'off_duty row')
end)

test('grade change before payday: verified grade at settlement', function()
    local st = addPlayer(1, 'A', 'mechanic', 0, true)
    DUTY['A:mechanic'] = 420
    PLAYERS[1].job.grade = 2 -- promoted by a boss mid-cycle
    settleAt(st)
    eq(bank(1), 1400, 'paid grade 2 salary from the framework')
    eq(rowsFor('A')[1].grade, 2, 'grade recorded')
end)

test('duplicate request for the same cycle is blocked', function()
    local st = addPlayer(1, 'A', 'unemployed', 0, false)
    local old = {}
    for k, v in pairs(st.cycle) do old[k] = v end
    settleAt(st)
    eq(bank(1), 1200, 'first payment')
    st.cycle = old -- stale state replays the settled cycle
    settleAt(st, old.dueAt + 1)
    eq(bank(1), 1200, 'no second payment')
    local a = audited('paycheck_duplicate_blocked')
    check(a ~= nil and a.detail.row ~= nil, 'blocked by the explicit cycle check (step 4)')
    check(st.cycle.id ~= old.id, 'moved on to a new cycle')
end)

test('duplicate guard 2: UNIQUE constraint blocks even if the pre-check misses', function()
    local st = addPlayer(1, 'A', 'unemployed', 0, false)
    local old = {}
    for k, v in pairs(st.cycle) do old[k] = v end
    settleAt(st)
    local realFind = Ledger.FindCycle
    Ledger.FindCycle = function() return nil end -- stale read / replica lag
    st.cycle = old
    settleAt(st, old.dueAt + 1)
    Ledger.FindCycle = realFind
    eq(bank(1), 1200, 'no second payment')
    eq(#rowsFor('A'), 1, 'still one row for the cycle')
    check(st.cycle.id ~= old.id, 'cycle moves on instead of retrying forever')
end)

test('concurrent processing: lock blocks the second settlement', function()
    local st = addPlayer(1, 'A', 'unemployed', 0, false)
    NOW = st.cycle.dueAt
    YIELD.find = true
    CreateThread(function() Payroll._settle(st) end) -- suspends inside FindCycle holding the lock
    check(st.lock == true, 'first holds the lock')
    Payroll._settle(st) -- second attempt while the first is in flight
    RUN_THREADS()
    eq(bank(1), 1200, 'paid exactly once')
    eq(#rowsFor('A'), 1, 'one row')
    check(st.lock == false, 'lock released')
end)

test('reconnect: cycle paused offline, resumed without immediate payment', function()
    local st = addPlayer(1, 'A', 'unemployed', 0, false)
    local id = st.cycle.id
    NOW = BASE + 100
    Payroll.OnUnloaded(st, 'logout')
    eq(STATE_ROWS.A.paused_remaining, 320, 'remaining saved on logout')
    State.players[1] = nil
    NOW = BASE + 3 * 3600 -- offline for hours
    local st2 = addPlayer(1, 'A', 'unemployed', 0, false)
    eq(st2.cycle.id, id, 'same cycle resumed')
    eq(st2.cycle.dueAt, NOW + 320, 'offline time not counted')
    settleAt(st2, NOW) -- e.g. the app opens right after login
    eq(bank(1), 1000, 'no payment on reconnect')
end)

test('reconnect right before payday: at least MinRemainingSeconds left', function()
    local st = addPlayer(1, 'A', 'unemployed', 0, false)
    NOW = BASE + 415
    Payroll.OnUnloaded(st, 'disconnect')
    State.players[1] = nil
    NOW = NOW + 30
    local st2 = addPlayer(1, 'A', 'unemployed', 0, false)
    eq(st2.cycle.dueAt, NOW + 60, 'resumes with 60 s minimum')
    settleAt(st2, NOW + 59)
    eq(bank(1), 1000, 'not paid before the minimum elapsed')
    settleAt(st2, NOW + 1)
    eq(bank(1), 1200, 'paid once the cycle completes')
end)

test('offline payroll: no accumulation, expired pause abandoned', function()
    local st = addPlayer(1, 'A', 'unemployed', 0, false)
    local id = st.cycle.id
    Payroll.OnUnloaded(st, 'logout')
    State.players[1] = nil
    NOW = BASE + 25 * 3600
    local st2 = addPlayer(1, 'A', 'unemployed', 0, false)
    check(st2.cycle.id ~= id, 'pause older than 24 h abandoned')
    eq(st2.cycle.dueAt, NOW + 420, 'fresh full cycle')
    eq(bank(1), 1000, 'nothing paid for offline time')
    check(audited('cycle_abandoned') ~= nil, 'abandon audited')
end)

test('server crash: running cycle at login is abandoned, never paid', function()
    STATE_ROWS.A = { citizenid = 'A', cycle_id = 'old', cycle_seq = 4, cycle_started_at = BASE - 1000, interval_seconds = 420,
        next_pay_at = BASE - 580, updated_at = BASE - 900 }
    local st = addPlayer(1, 'A', 'unemployed', 0, false)
    check(st.cycle.id ~= 'old', 'new cycle id')
    eq(st.cycle.seq, 5, 'sequence continues')
    eq(st.cycle.dueAt, BASE + 420, 'full interval')
    eq(bank(1), 1000, 'no payment at login')
end)

test('resource restart while online: paused cycle resumes; overdue running cycle rescheduled', function()
    local st = addPlayer(1, 'A', 'unemployed', 0, false)
    local id = st.cycle.id
    NOW = BASE + 200
    Payroll.PauseAll('resource_stop', true)
    State.players = {}
    NOW = BASE + 260 -- 60 s downtime
    local st2 = State.Create(1, 'A')
    Payroll.OnLoaded(st2, true)
    eq(st2.cycle.id, id, 'same cycle after restart')
    eq(st2.cycle.dueAt, NOW + 220, 'downtime not counted')
    -- running row (stop write lost) that became due during the restart
    STATE_ROWS.A.paused_remaining = nil
    STATE_ROWS.A.next_pay_at = NOW - 5
    State.players = {}
    local st3 = State.Create(1, 'A')
    Payroll.OnLoaded(st3, true)
    eq(st3.cycle.id, id, 'same cycle id kept')
    eq(st3.cycle.dueAt, NOW + 60, 'rescheduled, not paid immediately')
    eq(bank(1), 1000, 'restart issued nothing')
end)

test('database failure before payday: deferred, then paid exactly once', function()
    local st = addPlayer(1, 'A', 'unemployed', 0, false)
    local id = st.cycle.id
    FAIL.find = true
    settleAt(st)
    eq(bank(1), 1000, 'no payment while the database is down')
    eq(st.cycle.id, id, 'cycle kept')
    check(st.backoffUntil ~= nil, 'backoff set')
    FAIL.find = nil
    settleAt(st, st.backoffUntil)
    eq(bank(1), 1200, 'paid once after recovery')
    NOW = NOW + 3600 -- long outage would not accumulate: only the next cycle is due
    eq(#rowsFor('A'), 1, 'one row')
end)

test('database failure at reservation: nothing paid', function()
    local st = addPlayer(1, 'A', 'unemployed', 0, false)
    FAIL.reserve = true
    settleAt(st)
    eq(bank(1), 1000, 'no payment without a reserved row')
    eq(#LEDGER.rows, 0, 'no row')
end)

test('database failure before deposit (paying not recorded): money never moves', function()
    local st = addPlayer(1, 'A', 'unemployed', 0, false)
    FAIL.transition = { paying = true }
    settleAt(st)
    eq(bank(1), 1000, 'no deposit when paying could not be recorded')
    check(next(Payroll.pendingWrites) ~= nil, 'final status queued')
    FAIL.transition = nil
    NOW = NOW + 1
    for id, w in pairs(Payroll.pendingWrites) do Ledger.Transition(id, w.from, w.to, w.fields) end
    eq(rowsFor('A')[1].status, 'failed', 'row closed as failed')
end)

test('database failure after deposit: paid once, never re-paid, reconciles to unknown', function()
    local st = addPlayer(1, 'A', 'unemployed', 0, false)
    local old = {}
    for k, v in pairs(st.cycle) do old[k] = v end
    FAIL.transition = { settled = true }
    settleAt(st)
    eq(bank(1), 1200, 'deposited once')
    eq(rowsFor('A')[1].status, 'paying', 'outcome not recorded yet')
    st.cycle = old
    settleAt(st, old.dueAt + 5)
    eq(bank(1), 1200, 'not re-paid on retry of the same cycle')
    -- resource restarts before the queued write lands
    Ledger.ReconcileStartup()
    eq(rowsFor('A')[1].status, 'unknown', 'marked unknown for admin review')
end)

test('startup reconciliation of interrupted rows', function()
    local function row(status, funding, debited)
        Ledger.Reserve({ ref = 'r' .. #LEDGER.rows, cid = 'Z', cycleId = 'c' .. #LEDGER.rows, job = 'mechanic', kind = 'on_duty', amount = 100, account = 'bank', funding = funding })
        local r = LEDGER.rows[#LEDGER.rows]
        r.status, r.society_debited = status, debited and 1 or 0
        return r
    end
    local a = row('reserved', 'government')
    local b = row('reserved', 'society', true)
    local c = row('reserved', 'society', false)
    local d = row('paying', 'government')
    local e = row('settled', 'government')
    Ledger.ReconcileStartup()
    eq(a.status, 'failed', 'reserved/government -> failed')
    eq(b.failure_reason, 'interrupted_refund_required', 'reserved/society debited -> refund required')
    eq(c.status, 'unknown', 'reserved/society unflagged -> unknown')
    eq(d.status, 'unknown', 'paying -> unknown')
    eq(e.status, 'settled', 'settled untouched')
end)

test('society funding: debit then pay, balance never negative', function()
    P.JobOverrides = { mechanic = { funding = 'society' } }
    local st = addPlayer(1, 'A', 'mechanic', 1, true)
    DUTY['A:mechanic'] = 420
    settleAt(st)
    eq(bank(1), 1260, 'player paid')
    eq(SOCIETY.mechanic, 740, 'society debited once')
    eq(rowsFor('A')[1].society_debited, 1, 'debit flagged')
end)

test('insufficient society funds: skip (default)', function()
    P.JobOverrides = { mechanic = { funding = 'society' } }
    SOCIETY.mechanic = 100
    local st = addPlayer(1, 'A', 'mechanic', 1, true)
    DUTY['A:mechanic'] = 420
    settleAt(st)
    eq(bank(1), 1000, 'not paid')
    eq(SOCIETY.mechanic, 100, 'society untouched, never negative')
    eq(rowsFor('A')[1].status, 'skipped', 'skipped row')
    eq(rowsFor('A')[1].failure_reason, 'insufficient_society_funds', 'reason')
end)

test('insufficient society funds: government fallback', function()
    P.JobOverrides = { mechanic = { funding = 'society' } }
    P.Funding.InsufficientFunds = 'government'
    SOCIETY.mechanic = 100
    local st = addPlayer(1, 'A', 'mechanic', 1, true)
    DUTY['A:mechanic'] = 420
    settleAt(st)
    eq(bank(1), 1260, 'paid by government')
    eq(SOCIETY.mechanic, 100, 'society untouched')
    eq(rowsFor('A')[1].funding, 'government', 'funding recorded')
end)

test('insufficient society funds: off-duty fallback', function()
    P.JobOverrides = { mechanic = { funding = 'society' } }
    P.Funding.InsufficientFunds = 'offduty'
    SOCIETY.mechanic = 0
    local st = addPlayer(1, 'A', 'mechanic', 1, true)
    DUTY['A:mechanic'] = 420
    settleAt(st)
    eq(bank(1), 1200, 'off-duty salary instead')
    eq(rowsFor('A')[1].kind, 'off_duty', 'kind updated')
end)

test('society adapter error: uncertain debit -> unknown, player not paid', function()
    P.JobOverrides = { mechanic = { funding = 'society' } }
    SOCIETY_MODE = 'throw'
    local st = addPlayer(1, 'A', 'mechanic', 1, true)
    DUTY['A:mechanic'] = 420
    settleAt(st)
    eq(bank(1), 1000, 'not paid')
    eq(rowsFor('A')[1].status, 'unknown', 'unknown for review')
end)

test('framework rejects the deposit: failed, society refunded', function()
    P.JobOverrides = { mechanic = { funding = 'society' } }
    PLAYERS[1] = nil
    local st = addPlayer(1, 'A', 'mechanic', 1, true)
    PLAYERS[1].addMode = 'reject'
    DUTY['A:mechanic'] = 420
    settleAt(st)
    eq(bank(1), 1000, 'not paid')
    eq(SOCIETY.mechanic, 1000, 'society refunded')
    eq(rowsFor('A')[1].status, 'failed', 'failed')
    eq(rowsFor('A')[1].society_refunded, 1, 'refund recorded')
end)

test('framework throws after crediting: verified as paid, not repeated', function()
    local st = addPlayer(1, 'A', 'unemployed', 0, false)
    PLAYERS[1].addMode = 'throw_after'
    settleAt(st)
    eq(bank(1), 1200, 'credited once')
    eq(rowsFor('A')[1].status, 'settled', 'settled by balance verification')
    eq(rowsFor('A')[1].note, 'verified_by_balance', 'evidence noted')
end)

test('framework throws before crediting: failed, nothing paid', function()
    local st = addPlayer(1, 'A', 'unemployed', 0, false)
    PLAYERS[1].addMode = 'throw_before'
    settleAt(st)
    eq(bank(1), 1000, 'nothing credited')
    eq(rowsFor('A')[1].status, 'failed', 'failed')
end)

test('disconnect during payment: identity re-check stops the deposit', function()
    P.JobOverrides = { mechanic = { funding = 'society' } }
    local st = addPlayer(1, 'A', 'mechanic', 1, true)
    DUTY['A:mechanic'] = 420
    local realT = Ledger.Transition
    Ledger.Transition = function(id, from, to, fields)
        local ok = realT(id, from, to, fields)
        if to == 'paying' then State.players[1] = nil end -- player dropped during the await
        return ok
    end
    settleAt(st)
    Ledger.Transition = realT
    eq(PLAYERS[1].deposits, nil, 'no deposit attempted')
    eq(rowsFor('A')[1].status, 'failed', 'failed')
    eq(rowsFor('A')[1].failure_reason, 'identity_changed', 'reason')
    eq(SOCIETY.mechanic, 1000, 'society refunded')
end)

test('stale character identity: other character on the same source is never paid', function()
    local st = addPlayer(1, 'A', 'unemployed', 0, false)
    PLAYERS[1].citizenid = 'B' -- character switch not yet processed
    settleAt(st)
    eq(bank(1), 1000, 'no payment')
    eq(#LEDGER.rows, 0, 'no row')
    check(audited('paycheck_identity_mismatch') ~= nil, 'mismatch audited')
end)

test('character switch: each character keeps its own cycle', function()
    local stA = addPlayer(1, 'A', 'unemployed', 0, false)
    NOW = BASE + 300
    Payroll.OnUnloaded(stA, 'character_switch')
    State.players[1] = nil
    local stB = addPlayer(1, 'B', 'unemployed', 0, false)
    eq(STATE_ROWS.A.paused_remaining, 120, 'A paused with 120 s left')
    eq(stB.cycle.dueAt, NOW + 420, 'B starts its own full cycle')
    settleAt(stB, NOW + 200)
    eq(bank(1), 1000, 'switching does not pay')
end)

test('amount cap and integer amounts', function()
    local st = addPlayer(1, 'A', 'banker', 0, true)
    DUTY['A:banker'] = 420
    settleAt(st)
    eq(bank(1), 1000, 'capped amount not paid')
    eq(rowsFor('A')[1].status, 'skipped', 'skipped')
    eq(rowsFor('A')[1].failure_reason, 'amount_cap', 'reason amount_cap')
end)

test('per-job salary override', function()
    P.JobOverrides = { taxi = { salary = { [0] = 333 } } }
    local st = addPlayer(1, 'A', 'taxi', 0, true)
    DUTY['A:taxi'] = 420
    settleAt(st)
    eq(bank(1), 1333, 'override salary paid')
end)

test('prorated basis', function()
    P.Salary.Basis = 'prorated'
    local st = addPlayer(1, 'A', 'mechanic', 2, true)
    DUTY['A:mechanic'] = 315
    settleAt(st)
    eq(bank(1), 1300, '400 x 315/420 = 300')
    DUTY['A:mechanic'] = 150
    settleAt(st)
    eq(bank(1), 1500, '400 x 150/420 = 142 < 200 -> off-duty 200')
end)

test('AFK: skip and off-duty behaviours', function()
    P.Afk = { Enabled = true, MinDistance = 5.0, Behaviour = 'offduty' }
    local st = addPlayer(1, 'A', 'mechanic', 1, true)
    DUTY['A:mechanic'] = 420
    settleAt(st)
    eq(bank(1), 1200, 'afk on duty -> off-duty salary')
    P.Afk.Behaviour = 'skip'
    settleAt(st)
    eq(bank(1), 1200, 'afk skip -> nothing')
    eq(rowsFor('A')[2].status, 'skipped', 'skipped row recorded')
    PLAYERS[1].pos = vec3(50, 0, 0)
    settleAt(st)
    eq(bank(1), 1460, 'moved -> paid')
end)

test('excluded job (paid by its own payroll): off-duty salary only', function()
    P.KnownPayrollSystems = { { resource = 'nn_policejob', jobs = { 'police' }, reviewed = true } }
    local st = addPlayer(1, 'A', 'police', 0, true)
    DUTY['A:police'] = 420
    settleAt(st)
    eq(bank(1), 1200, 'no double on-duty salary')
end)

test('cycle cadence: anchored on due time, no catch-up after delays', function()
    local st = addPlayer(1, 'A', 'unemployed', 0, false)
    local due = st.cycle.dueAt
    settleAt(st, due + 5)
    eq(st.cycle.dueAt, due + 420, 'next due anchored on previous due')
    local due2 = st.cycle.dueAt
    settleAt(st, due2 + 1000) -- long delay (outage)
    eq(st.cycle.dueAt, due2 + 1000 + 420, 'no catch-up cycles')
    eq(bank(1), 1400, 'two cycles, two payments')
end)

test('activation interlock: refused with conflicts, allowed when clear', function()
    Payroll.activated = false
    local st = addPlayer(1, 'A', 'unemployed', 0, false)
    QB_CONFIG.Money.PayCheckEnabled = nil -- qb-core not patched
    local ok, err = Payroll.Activate('admin:test')
    check(not ok and tostring(err):find('framework_paycheck') ~= nil, 'refused: framework paycheck')
    QB_CONFIG.Money.PayCheckEnabled = false
    RESOURCES.aty_restaurant = 'started'
    P.KnownPayrollSystems = { { resource = 'aty_restaurant', jobs = {}, reviewed = false } }
    ok, err = Payroll.Activate('admin:test')
    check(not ok and tostring(err):find('unreviewed_payroll') ~= nil, 'refused: unreviewed payroll resource')
    P.KnownPayrollSystems[1].reviewed = true
    ok = Payroll.Activate('admin:test')
    check(ok, 'activated when clear')
    check(st.cycle ~= nil, 'online players get a cycle on activation')
    check(META.payroll_activation ~= nil, 'activation persisted')
end)

test('conflict during operation: suspend pauses cycles, resume continues them', function()
    local st = addPlayer(1, 'A', 'unemployed', 0, false)
    local id = st.cycle.id
    NOW = BASE + 100
    Payroll.Suspend('test conflict')
    check(st.cycle == nil, 'cycle paused')
    settleAt(st, BASE + 1000)
    eq(bank(1), 1000, 'nothing paid while suspended')
    NOW = BASE + 5000
    local ok = Payroll.Resume('admin:test')
    check(ok, 'resumed')
    eq(st.cycle.id, id, 'same cycle')
    eq(st.cycle.dueAt, NOW + 320, 'suspended time not counted')
end)

test('framework paycheck observed while managed: engine suspends', function()
    local st = addPlayer(1, 'A', 'mechanic', 1, true)
    Payroll.OnMoney(1, 'bank', 260, 'add', 'paycheck')
    check(Payroll.suspended, 'suspended')
    check(st.cycle == nil, 'cycles paused')
end)

test('observe mode: records, never pays, timing unknown then estimated', function()
    Payroll.mode, Payroll.activated = 'observe', false
    Payroll.fwInterval = 50
    local st = addPlayer(1, 'A', 'mechanic', 1, true)
    check(st.cycle == nil, 'no neon cycle')
    eq(Payroll.Describe(st).timing, 'unknown', 'unknown before a paycheck is observed')
    check(Payroll.Describe(st).nextPayAt == nil, 'no fabricated time')
    Payroll.OnMoney(1, 'bank', 260, 'add', 'paycheck')
    local d = Payroll.Describe(st)
    eq(d.timing, 'estimated', 'estimated after observation')
    eq(d.nextPayAt, BASE + 3000, 'estimate = observed + 50 min')
    Payroll.OnMoney(1, 'bank', 999, 'add', 'paycheck')
    check(audited('suspicious') ~= nil, 'unexpected amount rejected')
    eq(bank(1), 1000, 'neon issued nothing')
end)

test('reporting boundaries: midnight and week start', function()
    ServerConfig.Reporting.UtcOffsetMinutes = 0
    local midnight = 20434 * 86400 -- a UTC midnight
    eq(Time.DayNumber(midnight - 1), 20433, '23:59:59 belongs to the previous day')
    eq(Time.DayNumber(midnight), 20434, '00:00:00 starts the new day')
    ServerConfig.Reporting.UtcOffsetMinutes = -300 -- UTC-5
    eq(Time.DayNumber(midnight + 4 * 3600 + 3599), 20433, '04:59:59Z is still yesterday in UTC-5')
    eq(Time.DayNumber(midnight + 5 * 3600), 20434, '05:00Z is local midnight in UTC-5')
    eq(Time.DayStart(20434), midnight + 5 * 3600, 'DayStart honours the offset')
    ServerConfig.Reporting.UtcOffsetMinutes = 0
    -- day 20434: weekday?
    local wd = Time.Weekday(20434)
    ServerConfig.Reporting.WeekStartsOn = 1
    local ws = Time.WeekStart(midnight + 3600)
    eq(Time.Weekday(Time.DayNumber(ws)), 1, 'week starts on Monday')
    check(midnight + 3600 - ws < 7 * 86400 and ws <= midnight + 3600, 'week contains the day')
    ServerConfig.Reporting.WeekStartsOn = 7
    ws = Time.WeekStart(midnight + 3600)
    eq(Time.Weekday(Time.DayNumber(ws)), 7, 'week starts on Sunday')
    ServerConfig.Reporting.WeekStartsOn = 1
    check(wd >= 1 and wd <= 7, 'weekday range')
end)

test('server-generated cycle ids are unique and bounded', function()
    local seen = {}
    for i = 1, 500 do
        local id = Cycles.NewId(NOW + i, i)
        check(not seen[id], 'unique id')
        check(#id <= 40, 'fits VARCHAR(40)')
        seen[id] = true
    end
end)

test('client cannot influence money: settlement reads only server state', function()
    -- The only entry points are the scheduler and framework hooks; Plan
    -- takes no client values. A forged framework paycheck event amount is
    -- validated against the expected framework salary.
    Payroll.mode, Payroll.activated = 'observe', false
    local st = addPlayer(1, 'A', 'unemployed', 0, false)
    Payroll.OnMoney(1, 'bank', 50000, 'add', 'paycheck')
    check(audited('suspicious') ~= nil, 'forged amount rejected as suspicious')
    check(Payroll.fwLastAt == nil, 'forged event does not move the observe estimate')
    eq(bank(1), 1000, 'nothing paid')
end)

---------------------------------------------------------------------------
-- Server events (server/events.lua)
---------------------------------------------------------------------------
local function emitted(name)
    local out = {}
    for _, e in ipairs(EMITTED) do if not name or e.name == name then out[#out + 1] = e.data end end
    return out
end

---Player with a scripted membership list (the primary job is always added).
local function withJobs(jobs)
    local st = addPlayer(1, 'A', 'mechanic', 1, false)
    local box = { jobs = jobs, complete = true }
    Bridge.GetMemberships = function()
        local list, primary = {}, PLAYERS[1].job
        local seen = false
        for name, grade in pairs(box.jobs) do
            seen = seen or name == primary.name
            list[#list + 1] = { name = name, grade = grade }
        end
        if not seen then list[#list + 1] = { name = primary.name, grade = primary.grade } end
        if box.onRead then box.onRead() end
        return list, box.complete
    end
    Events.CheckEmployment(st)
    EMITTED = {}
    return st, box
end

test('events: a paid paycheck is reported once with the paid amount', function()
    local st = addPlayer(1, 'A', 'mechanic', 1, true)
    DUTY['A:mechanic'] = 400
    settleAt(st)
    local e = emitted('paycheckSettled')
    eq(#e, 1, 'one event')
    eq(e[1].amount, 260, 'amount')
    eq(e[1].job, 'mechanic', 'job')
    eq(e[1].engine, 'neon', 'engine')
    eq(e[1].citizenid, 'A', 'citizen id')
    eq(e[1].source, 1, 'source')
    eq(e[1].id, rowsFor('A')[1].id, 'ledger row')
    eq(#emitted('paycheckFailed'), 0, 'no failure event')
end)

test('events: a rejected paycheck is reported as failed, not settled', function()
    local st = addPlayer(1, 'A', 'unemployed', 0, false)
    PLAYERS[1].addMode = 'throw_before'
    settleAt(st)
    local e = emitted('paycheckFailed')
    eq(#e, 1, 'one failure event')
    eq(e[1].status, 'failed', 'status')
    eq(#emitted('paycheckSettled'), 0, 'not reported as paid')
end)

test('events: a listener that throws cannot break a paycheck', function()
    local st = addPlayer(1, 'A', 'unemployed', 0, false)
    local real = TriggerEvent
    TriggerEvent = function() error('listener exploded') end
    settleAt(st)
    TriggerEvent = real
    eq(bank(1), 1200, 'paid')
    eq(rowsFor('A')[1].status, 'settled', 'settled')
end)

test('events: observe mode reports the framework paycheck, never a forged one', function()
    Payroll.mode, Payroll.activated = 'observe', false
    addPlayer(1, 'A', 'mechanic', 1, true)
    Payroll.OnMoney(1, 'bank', 50000, 'add', 'paycheck')
    eq(#emitted(), 0, 'forged amount is not reported')
    Payroll.OnMoney(1, 'bank', 260, 'add', 'paycheck')
    local e = emitted('paycheckSettled')
    eq(#e, 1, 'one event')
    eq(e[1].engine, 'framework', 'engine')
    eq(e[1].amount, 260, 'amount')
end)

test('events: hired, promoted, switched and fired', function()
    local st, box = withJobs({ mechanic = 1 })
    Events.CheckEmployment(st)
    eq(#emitted(), 0, 'no change, no event')

    box.jobs = { mechanic = 1, taxi = 0 }
    Events.CheckEmployment(st)
    eq(#emitted(), 1, 'hired: one event')
    eq(emitted('employmentAdded')[1].job, 'taxi', 'hired: job')

    EMITTED = {}
    PLAYERS[1].job.grade, box.jobs = 2, { mechanic = 2, taxi = 0 }
    Events.CheckEmployment(st)
    eq(#emitted(), 1, 'promoted: one event')
    eq(emitted('gradeUpdated')[1].grade, 2, 'promoted: grade')
    eq(emitted('gradeUpdated')[1].previousGrade, 1, 'promoted: previous grade')

    EMITTED = {}
    PLAYERS[1].job = { name = 'taxi', grade = 0, onduty = false }
    Events.CheckEmployment(st)
    eq(#emitted(), 1, 'switched: one event')
    eq(emitted('primaryJobSwitched')[1].previousJob, 'mechanic', 'switched: previous job')

    EMITTED, box.jobs = {}, { taxi = 0 }
    Events.CheckEmployment(st)
    eq(#emitted(), 1, 'fired: one event')
    eq(emitted('employmentRemoved')[1].job, 'mechanic', 'fired: job')
end)

test('events: a failed or late membership read never looks like a firing', function()
    local st, box = withJobs({ mechanic = 1, taxi = 0 })
    box.jobs, box.complete = {}, false
    Events.CheckEmployment(st)
    eq(#emitted(), 0, 'incomplete read')

    box.complete, box.onRead = true, function() error('db down') end
    Events.CheckEmployment(st)
    eq(#emitted(), 0, 'read error')

    -- The provider writes the row between the first and the second read.
    box.onRead = function() box.jobs = { mechanic = 1, taxi = 0 } end
    Events.CheckEmployment(st)
    eq(#emitted(), 0, 'late write')
    eq(#LOG.errors, 0, 'no errors')
end)

test('events: stopping snipe-multijob is not reported as losing jobs', function()
    RESOURCES['snipe-multijob'] = 'started'
    local st, box = withJobs({ mechanic = 1, taxi = 0 })
    RESOURCES['snipe-multijob'], box.jobs = 'stopped', {}
    Events.CheckEmployment(st)
    RESOURCES['snipe-multijob'], box.jobs = 'started', { mechanic = 1, taxi = 0 }
    Events.CheckEmployment(st)
    eq(#emitted(), 0, 'no events')
end)

test('events: another character on the same source gets no events of the first', function()
    local st, box = withJobs({ mechanic = 1, taxi = 0 })
    box.jobs = { mechanic = 1 }
    box.onRead = function() PLAYERS[1].citizenid = 'B' end
    Events.CheckEmployment(st)
    eq(#emitted(), 0, 'no events')
end)

test('events: clock in and out follow the duty session', function()
    local st = addPlayer(1, 'A', 'mechanic', 1, true)
    local fakeSessions, insert, update, single = Sessions, DB.insert, DB.update, DB.single
    Sessions = RealSessions
    DB.insert = function() return 7 end
    DB.update = function() return 1 end
    local ok, err = pcall(function()
        Sessions.Reconcile(st)
        Sessions.Reconcile(st)
        eq(#emitted('clockedIn'), 1, 'clocked in once')
        eq(emitted('clockedIn')[1].job, 'mechanic', 'job')
        NOW = NOW + 300
        PLAYERS[1].job.onduty = false
        Sessions.Reconcile(st)
        Sessions.Reconcile(st)
        eq(#emitted('clockedOut'), 1, 'clocked out once')
        eq(emitted('clockedOut')[1].duration, 300, 'duration')
        eq(emitted('clockedOut')[1].reason, 'clock_out', 'reason')

        -- Resource restart while on duty: the open session continues.
        EMITTED = {}
        PLAYERS[1].job.onduty = true
        DB.single = function() return { id = 7, started_at = NOW - 60 } end
        Sessions.Reconcile(st)
        eq(#emitted('clockedIn'), 0, 'a resumed session is not a new clock-in')
    end)
    Sessions, DB.insert, DB.update, DB.single = fakeSessions, insert, update, single
    if not ok then error(err, 0) end
end)

test('events: staff actions and a suspension are reported, player actions are not', function()
    Audit.Log('clock_in', 1, 'A', { job = 'taxi' })
    Audit.Log('cycle_opened', 1, 'A', {}, 'system')
    eq(#emitted(), 0, 'normal records are not reported')

    Audit.Log('paycheck_resolved', nil, 'A', { id = 4, verdict = 'paid', token = 'x' }, 'admin:Neon')
    local e = emitted('adminAction')
    eq(#e, 1, 'one staff event')
    eq(e[1].actor, 'admin:Neon', 'actor')
    eq(e[1].citizenid, 'A', 'citizen id')
    eq(e[1].detail.id, 4, 'detail')
    eq(e[1].detail.token, nil, 'secrets are removed')

    Payroll.Suspend('framework paycheck detected')
    eq(#emitted('payrollSuspended'), 1, 'suspension')
    eq(emitted('payrollSuspended')[1].detail.reason, 'framework paycheck detected', 'reason')
end)

test('events: staff actions are reported with the audit log switched off', function()
    ServerConfig.Audit.Enabled = false
    Audit.Log('payroll_resumed', nil, nil, {}, 'admin:console')
    ServerConfig.Audit.Enabled = true
    eq(#emitted('adminAction'), 1, 'reported')
end)

test('exports: pay cycle and reporting day', function()
    local st = addPlayer(1, 'A', 'mechanic', 1, true)
    local c = OWN_EXPORTS.GetPayCycle(1)
    eq(c.timing, 'exact', 'timing')
    eq(c.nextPayAt, st.cycle.dueAt, 'due time')
    eq(c.intervalSeconds, 420, 'interval')
    check(c.amount > 0, 'amount')
    eq(OWN_EXPORTS.GetPayCycle(99), nil, 'unknown player')
    eq(OWN_EXPORTS.GetEmployment(1).citizenid, 'A', 'citizen id')
    PLAYERS[1].citizenid = 'B'
    eq(OWN_EXPORTS.GetPayCycle(1), nil, 'another character on the source')

    local offset = ServerConfig.Reporting.UtcOffsetMinutes
    NOW = 1765411200 -- 2025-12-11 00:00 UTC
    ServerConfig.Reporting.UtcOffsetMinutes = -60
    eq(OWN_EXPORTS.GetReportingDay().date, '2025-12-10', 'day before UTC midnight')
    ServerConfig.Reporting.UtcOffsetMinutes = 360
    eq(OWN_EXPORTS.GetReportingDay().date, '2025-12-11', 'day after')
    ServerConfig.Reporting.UtcOffsetMinutes = offset
end)

print(('%d checks passed, %d failed, %d scenarios'):format(T.passed, T.failed, #T.names))
if T.failed > 0 then error('tests failed', 0) end
