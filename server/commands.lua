--[[
    Admin commands (ACE: ServerConfig.Admin.Ace, also usable from the console).

    Payroll
      /employment status                    mode, status, conflicts summary
      /employment conflicts                 full conflict / interlock report
      /employment activate confirm          activate managed payroll
      /employment deactivate confirm        stop managed payroll (cycles paused)
      /employment resume                    resume after a suspension
      /employment player <id>               a player's duty / cycle state

    Reconciliation (never moves player money)
      /employment ledger [unknown|failed|refunds] list rows needing attention
      /employment inspect <row>             one ledger row
      /employment resolve <row> <paid|unpaid> [note]
                                            close an 'unknown' row after checking
                                            the bank logs: paid -> settled,
                                            unpaid -> failed
      /employment refund <row> confirm      return a society debit of a failed row
      /employment rebuild <citizenid|all>   recompute the earnings summary

    Duty
      /employment clockout <id>             force a player off duty
]]

local function allowed(src)
    return src == 0 or IsPlayerAceAllowed(src, ServerConfig.Admin.Ace)
end

local function reply(src, msg)
    if src == 0 then
        print(('[neon_employment] %s'):format(msg))
    else
        TriggerClientEvent('chat:addMessage', src, { args = { 'Employment', msg } })
    end
end

local function fmtTime(ts)
    ts = tonumber(ts)
    return ts and ts > 0 and os.date('!%Y-%m-%d %H:%M:%S', ts) .. 'Z' or '-'
end

local function printConflicts(src, list)
    if #list == 0 then return reply(src, 'no conflicts detected') end
    for _, c in ipairs(list) do
        reply(src, ('%s %s: %s'):format(c.blocking and '[BLOCKING]' or '[warning]', c.code, c.detail))
    end
end

local handlers = {}

handlers.status = function(src)
    local fwEnabled, fwInterval, detail = Bridge.FrameworkPaycheck()
    local online, cycles = 0, 0
    for _, st in pairs(State.players) do
        online = online + 1
        if st.cycle then cycles = cycles + 1 end
    end
    reply(src, ('framework=%s membership=%s mode=%s status=%s interval=%ss'):format(
        tostring(Bridge.Framework), Bridge.MembershipProvider(), Payroll.mode, Payroll.Status(), Cycles.Interval()))
    if Payroll.activation then
        reply(src, ('activated %s by %s'):format(fmtTime(Payroll.activation.at), tostring(Payroll.activation.by)))
    end
    if Payroll.suspended then reply(src, ('SUSPENDED: %s'):format(Payroll.suspendReason or '?')) end
    reply(src, ('framework paycheck enabled=%s every %s min (%s)'):format(tostring(fwEnabled), tostring(fwInterval), detail))
    reply(src, ('online=%d running cycles=%d settlements in flight=%d queued ledger writes=%d db=%s'):format(
        online, cycles, Payroll.running, (function() local c = 0 for _ in pairs(Payroll.pendingWrites) do c = c + 1 end return c end)(),
        DB.healthy and 'ok' or 'ERROR'))
    local blocking = Conflicts.Blocking(Conflicts.Check())
    if blocking and Payroll.mode == 'managed' then reply(src, ('blocking conflicts: %s'):format(blocking)) end
end

handlers.conflicts = function(src)
    local list = Conflicts.Check()
    if Payroll.mode == 'managed' then Payroll.conflicts = list end
    printConflicts(src, list)
    local ex = {}
    for job, by in pairs(Conflicts.ExcludedJobs()) do ex[#ex + 1] = ('%s(%s)'):format(job, by) end
    table.sort(ex)
    reply(src, ('excluded from on-duty salary: %s'):format(#ex > 0 and table.concat(ex, ', ') or 'none'))
end

handlers.activate = function(src, args)
    if args[2] ~= 'confirm' then
        handlers.conflicts(src)
        return reply(src, 'managed payroll issues real money. Review the list above, then run: /employment activate confirm')
    end
    local ok, err = Payroll.Activate(Audit.AdminActor(src))
    reply(src, ok and 'managed payroll ACTIVATED' or ('activation refused: %s'):format(err))
end

handlers.deactivate = function(src, args)
    if args[2] ~= 'confirm' then return reply(src, 'usage: /employment deactivate confirm') end
    local ok, err = Payroll.Deactivate(Audit.AdminActor(src))
    reply(src, ok and 'managed payroll deactivated; cycles paused' or ('cannot deactivate: %s'):format(err))
end

handlers.resume = function(src)
    local ok, err = Payroll.Resume(Audit.AdminActor(src))
    reply(src, ok and 'payroll resumed' or ('cannot resume: %s'):format(err))
end

handlers.player = function(src, args)
    local target = tonumber(args[2])
    local st = target and State.GetVerified(target)
    if not st then return reply(src, L('player_not_found')) end
    local job = Bridge.GetPrimaryJob(target)
    local c = st.cycle
    reply(src, ('%s cid=%s job=%s grade=%s onduty=%s session=%s'):format(
        Bridge.GetCharacterName(target), st.cid, job and job.name or '-', job and job.grade or '-',
        tostring(job and job.onduty), st.session and st.session.id or '-'))
    if c then
        reply(src, ('cycle=%s seq=%d due in %ss (at %s) last paid %s paying=%s backoff=%s'):format(
            c.id, c.seq, math.max(0, c.dueAt - os.time()), fmtTime(c.dueAt), fmtTime(c.lastPaidAt),
            tostring(st.paying == true), st.backoffUntil and fmtTime(st.backoffUntil) or '-'))
    else
        reply(src, ('no running cycle (payroll %s)'):format(Payroll.Status()))
    end
end

handlers.ledger = function(src, args)
    local filter = args[2] or 'attention'
    local rows
    if filter == 'unknown' or filter == 'failed' then
        rows = DB.query('SELECT id, citizenid, cycle_id, job, kind, amount, funding, status, failure_reason, society_debited, society_refunded, created_at FROM neon_employment_paychecks WHERE status = ? ORDER BY id DESC LIMIT 20', { filter })
    elseif filter == 'refunds' then
        rows = DB.query("SELECT id, citizenid, cycle_id, job, kind, amount, funding, status, failure_reason, society_debited, society_refunded, created_at FROM neon_employment_paychecks WHERE status = 'failed' AND society_debited = 1 AND society_refunded = 0 ORDER BY id DESC LIMIT 20")
    else
        rows = Ledger.Attention(20)
    end
    if not rows then return reply(src, 'database error') end
    if #rows == 0 then return reply(src, 'nothing needs attention') end
    for _, r in ipairs(rows) do
        reply(src, ('#%s %s cid=%s job=%s %s $%s %s reason=%s society(debited=%s refunded=%s) %s'):format(
            r.id, r.status, r.citizenid, r.job, r.kind, r.amount, r.funding, tostring(r.failure_reason),
            r.society_debited, r.society_refunded, fmtTime(r.created_at)))
    end
end

handlers.inspect = function(src, args)
    local id = tonumber(args[2])
    local r = id and Ledger.Get(id)
    if not r then return reply(src, 'row not found') end
    reply(src, ('#%s ref=%s cid=%s cycle=%s job=%s grade=%s kind=%s engine=%s $%s %s funding=%s'):format(
        r.id, r.idem_key, r.citizenid, tostring(r.cycle_id), r.job, r.grade, r.kind, r.engine, r.amount, r.account, r.funding))
    reply(src, ('status=%s reason=%s duty=%ss society(debited=%s refunded=%s) created=%s settled=%s resolved=%s by %s note=%s'):format(
        r.status, tostring(r.failure_reason), tostring(r.duty_seconds), r.society_debited, r.society_refunded,
        fmtTime(r.created_at), fmtTime(r.settled_at), fmtTime(r.resolved_at), tostring(r.resolved_by), tostring(r.note)))
end

handlers.resolve = function(src, args)
    local id, verdict = tonumber(args[2]), args[3]
    if not id or (verdict ~= 'paid' and verdict ~= 'unpaid') then
        return reply(src, 'usage: /employment resolve <row> <paid|unpaid> [note]  (check the bank logs first; nothing is paid by this command)')
    end
    local note = table.concat(args, ' ', 4):sub(1, 200)
    local actor = Audit.AdminActor(src)
    local now = os.time()
    local fields = { resolved_by = actor, resolved_at = now, note = note ~= '' and note or nil }
    if verdict == 'paid' then
        local row = Ledger.Get(id)
        fields.settled_at = row and tonumber(row.created_at) or now
    else
        fields.failure_reason = 'resolved_unpaid'
    end
    local ok = Ledger.Transition(id, { 'unknown', 'pending' }, verdict == 'paid' and 'settled' or 'failed', fields)
    if not ok then return reply(src, 'no unknown row with that id') end
    local row = Ledger.Get(id)
    if row then
        Summary.Touch(row.citizenid, tonumber(row.settled_at) or now)
    end
    Audit.Log('paycheck_resolved', nil, row and row.citizenid, { id = id, verdict = verdict, note = note }, actor)
    reply(src, ('row #%d resolved as %s'):format(id, verdict))
    if row and verdict == 'unpaid' and tonumber(row.society_debited) == 1 and tonumber(row.society_refunded) == 0 then
        reply(src, ('row #%d had a society debit: run /employment refund %d confirm'):format(id, id))
    end
end

handlers.refund = function(src, args)
    local id = tonumber(args[2])
    if not id or args[3] ~= 'confirm' then return reply(src, 'usage: /employment refund <row> confirm') end
    local r = Ledger.Get(id)
    if not r or r.status ~= 'failed' or tonumber(r.society_debited) ~= 1 or tonumber(r.society_refunded) ~= 0 then
        return reply(src, 'refund only applies to failed rows with a society debit that was not refunded')
    end
    -- Claim the refund first (conditional), so it can never run twice.
    local n = DB.update('UPDATE neon_employment_paychecks SET society_refunded = 1, updated_at = ? WHERE id = ? AND status = ? AND society_debited = 1 AND society_refunded = 0', { os.time(), id, 'failed' })
    if n ~= 1 then return reply(src, 'refund already claimed') end
    local actor = Audit.AdminActor(src)
    if Society.Credit(r.job, tonumber(r.amount), ('Payroll refund #%d'):format(id)) then
        Audit.Log('society_refunded', nil, r.citizenid, { id = id, job = r.job, amount = r.amount }, actor)
        reply(src, ('refunded $%s to %s'):format(r.amount, r.job))
    else
        DB.update('UPDATE neon_employment_paychecks SET society_refunded = 0, updated_at = ? WHERE id = ?', { os.time(), id })
        Audit.Log('society_refund_failed', nil, r.citizenid, { id = id, job = r.job, amount = r.amount }, actor)
        reply(src, 'society adapter refused the refund; nothing changed')
    end
end

handlers.rebuild = function(src, args)
    local target = args[2]
    if not target then return reply(src, 'usage: /employment rebuild <citizenid|all>') end
    local actor = Audit.AdminActor(src)
    if target == 'all' then
        reply(src, 'rebuilding the earnings summary for every character in the background...')
        Summary.RebuildAll(function(count, failed)
            reply(src, ('summary rebuilt: %d character(s), %d failed'):format(count, failed))
        end)
        Audit.Log('summary_rebuild_requested', nil, nil, { scope = 'all' }, actor)
        return
    end
    if not target:match('^[%w_%-]+$') or #target > 50 then return reply(src, 'invalid citizen id') end
    local ok = Summary.RebuildCharacter(target)
    Stats.Invalidate(target)
    Audit.Log('summary_rebuild_requested', nil, target, { scope = 'character', ok = ok }, actor)
    reply(src, ok and ('summary rebuilt for %s'):format(target) or 'rebuild failed (database error)')
end

handlers.clockout = function(src, args)
    local target = tonumber(args[2])
    if not target or not State.Get(target) then return reply(src, L('player_not_found')) end
    local ok, msg = Duty.ClockOut(target, { force = true, reason = 'admin' })
    Audit.Log('admin_clock_out', target, Bridge.GetCitizenId(target), { ok = ok }, Audit.AdminActor(src))
    reply(src, ('%s: %s'):format(ok and 'ok' or 'failed', msg or ''))
end

local USAGE = 'usage: /employment [status|conflicts|activate confirm|deactivate confirm|resume|player <id>|ledger [unknown|failed|refunds]|inspect <row>|resolve <row> <paid|unpaid>|refund <row> confirm|rebuild <cid|all>|clockout <id>]'

RegisterCommand('employment', function(src, args)
    if not allowed(src) then return reply(src, L('no_permission')) end
    local sub = args[1] or 'status'
    local h = handlers[sub]
    if not h then return reply(src, USAGE) end
    if sub ~= 'status' and sub ~= 'conflicts' and sub ~= 'player' and sub ~= 'ledger' and sub ~= 'inspect' and not DB.ready then
        return reply(src, 'database not ready')
    end
    CreateThread(function()
        local ok, err = pcall(h, src, args)
        if not ok then reply(src, ('error: %s'):format(err)) end
    end)
end, true)
