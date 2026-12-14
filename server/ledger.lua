--[[
    Paycheck ledger (neon_employment_paychecks).

    Status machine (every transition is a conditional UPDATE, so a row can
    never move backwards or be settled twice):

        reserved --> paying --> settled
           |            |-----> failed
           |            '-----> unknown   (outcome cannot be proven)
           |-----> skipped                (insufficient funds, afk, cap)
           |-----> failed                 (could not start the payment)
           '-----> unknown                (society debit uncertain)

    Startup reconciliation (rows left by a previous run):
        reserved, government funded             -> failed  (no money moved)
        reserved, society funded, debit flagged -> failed  + refund required
        reserved, society funded, not flagged   -> unknown (debit may have run)
        paying                                  -> unknown (deposit may have run)
        pending (schema 1)                      -> unknown
    unknown rows are NEVER paid again automatically; an admin resolves them
    with /employment resolve after checking the bank logs.
]]

Ledger = {}

local function isDuplicate(err)
    local e = tostring(err or '')
    return e:find('Duplicate entry', 1, true) ~= nil or e:find('ER_DUP_ENTRY', 1, true) ~= nil
end

---@return table|nil row, any err
function Ledger.FindCycle(cid, cycleId)
    local row, err = DB.single('SELECT id, status, amount FROM neon_employment_paychecks WHERE citizenid = ? AND cycle_id = ? LIMIT 1', { cid, cycleId })
    return row, err
end

---Insert a ledger row. r.status defaults to 'reserved'.
---@return integer|nil id, any err, boolean duplicate
function Ledger.Reserve(r)
    local now = os.time()
    local id, err = DB.insert([[
        INSERT INTO neon_employment_paychecks
            (idem_key, citizenid, cycle_id, job, job_label, grade, kind, engine, amount, account, funding,
             status, failure_reason, duty_seconds, created_at, updated_at)
        VALUES (?, ?, ?, ?, ?, ?, ?, 'neon', ?, ?, ?, ?, ?, ?, ?, ?)
    ]], {
        r.ref, r.cid, r.cycleId, r.job, r.jobLabel, r.grade or 0, r.kind, r.amount, r.account, r.funding,
        r.status or 'reserved', r.reason, r.dutySeconds, now, now,
    })
    if id then return id, nil, false end
    return nil, err, isDuplicate(err)
end

local SETTABLE = {
    failure_reason = true, settled_at = true, note = true, kind = true, amount = true,
    funding = true, job_label = true, society_debited = true, society_refunded = true,
    resolved_by = true, resolved_at = true,
}

---Conditional status transition.
---@param from string[] allowed current statuses
---@param fields table|nil extra columns (whitelisted)
---@return boolean ok (exactly one row changed), any err
function Ledger.Transition(id, from, to, fields)
    local sets, args = { 'status = ?', 'updated_at = ?' }, { to, os.time() }
    for col, v in pairs(fields or {}) do
        if SETTABLE[col] then
            sets[#sets + 1] = col .. ' = ?'
            args[#args + 1] = v
        end
    end
    local marks = {}
    for i = 1, #from do marks[i] = '?' end
    args[#args + 1] = id
    for i = 1, #from do args[#args + 1] = from[i] end
    local n, err = DB.update(('UPDATE neon_employment_paychecks SET %s WHERE id = ? AND status IN (%s)'):format(
        table.concat(sets, ', '), table.concat(marks, ', ')), args)
    return n == 1, err
end

---Set a society flag without changing the status.
function Ledger.Flag(id, col, status)
    if col ~= 'society_debited' and col ~= 'society_refunded' then return false end
    local n, err = DB.update(('UPDATE neon_employment_paychecks SET %s = 1, updated_at = ? WHERE id = ? AND status = ?'):format(col), { os.time(), id, status })
    return n == 1, err
end

---Rows left in an intermediate state by a previous run.
---@return table counts
function Ledger.ReconcileStartup()
    local counts = {}
    local function run(label, sql)
        local n = DB.update(sql, { os.time() })
        counts[label] = n or 0
    end
    run('reserved_failed', [[UPDATE neon_employment_paychecks SET status = 'failed', failure_reason = 'interrupted_before_payment', updated_at = ?
        WHERE status = 'reserved' AND funding <> 'society']])
    run('reserved_refund', [[UPDATE neon_employment_paychecks SET status = 'failed', failure_reason = 'interrupted_refund_required', updated_at = ?
        WHERE status = 'reserved' AND funding = 'society' AND society_debited = 1]])
    run('reserved_unknown', [[UPDATE neon_employment_paychecks SET status = 'unknown', failure_reason = 'interrupted_society_debit', updated_at = ?
        WHERE status = 'reserved' AND funding = 'society' AND society_debited = 0]])
    run('paying_unknown', [[UPDATE neon_employment_paychecks SET status = 'unknown', failure_reason = 'interrupted_during_payment', updated_at = ?
        WHERE status = 'paying']])
    run('legacy_unknown', [[UPDATE neon_employment_paychecks SET status = 'unknown', failure_reason = 'legacy_pending', updated_at = ?
        WHERE status = 'pending']])
    return counts
end

---Rows needing attention (unknown, or failed with an outstanding refund).
function Ledger.Attention(limit)
    return DB.query([[
        SELECT id, citizenid, cycle_id, job, kind, amount, funding, status, failure_reason, society_debited, society_refunded, created_at
        FROM neon_employment_paychecks
        WHERE status = 'unknown' OR (status = 'failed' AND society_debited = 1 AND society_refunded = 0)
        ORDER BY id DESC LIMIT ?
    ]], { math.max(1, math.min(50, limit or 20)) })
end

function Ledger.Get(id)
    return DB.single('SELECT * FROM neon_employment_paychecks WHERE id = ?', { id })
end
