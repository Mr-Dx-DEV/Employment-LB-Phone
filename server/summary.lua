--[[
    Daily earnings / duty summary (neon_employment_daily_earnings).

    Derived data only. Every write RECOMPUTES a (character, reporting day)
    from the source tables inside one transaction, so running it twice, after
    a restart or after an admin resolution, can never double count:
      pay columns   <- neon_employment_paychecks, status = 'settled',
                       settled_at inside the day
      duty_seconds  <- neon_employment_sessions closed inside the day
                       (a session is attributed to the day it ended)
    Days use ServerConfig.Reporting.UtcOffsetMinutes. After changing the
    offset run `/employment rebuild all`.
]]

Summary = {}

local DAY = 86400

local function offset()
    return math.floor((tonumber(ServerConfig.Reporting.UtcOffsetMinutes) or 0) * 60)
end

---Day number -> 'YYYY-MM-DD' (no host timezone involved).
function Summary.DateOf(day)
    return os.date('!%Y-%m-%d', day * DAY)
end

local PAY_SELECT = [[
    SUM(amount),
    SUM(CASE WHEN kind = 'on_duty' THEN amount ELSE 0 END),
    SUM(CASE WHEN kind = 'off_duty' THEN amount ELSE 0 END),
    SUM(CASE WHEN engine = 'framework' THEN amount ELSE 0 END),
    COUNT(*)
]]

local PAY_UPDATE = [[
    ON DUPLICATE KEY UPDATE job_label = VALUES(job_label), total = VALUES(total), on_duty = VALUES(on_duty),
        off_duty = VALUES(off_duty), framework = VALUES(framework), paychecks = VALUES(paychecks),
        updated_at = VALUES(updated_at)
]]

---Recompute one character-day. Bounded by the (citizenid, ...) indexes.
---@return boolean ok
function Summary.RefreshDay(cid, day)
    if not DB.ready or not cid or not day then return false end
    local date, from = Summary.DateOf(day), Time.DayStart(day)
    local to, now = from + DAY, os.time()
    local ok = DB.transaction({
        { [[UPDATE neon_employment_daily_earnings SET total = 0, on_duty = 0, off_duty = 0, framework = 0,
            paychecks = 0, duty_seconds = 0, updated_at = ? WHERE citizenid = ? AND report_date = ?]], { now, cid, date } },
        { ([[INSERT INTO neon_employment_daily_earnings
                (citizenid, report_date, job, job_label, total, on_duty, off_duty, framework, paychecks, updated_at)
            SELECT citizenid, ?, job, MAX(job_label), %s, ?
            FROM neon_employment_paychecks
            WHERE citizenid = ? AND status = 'settled' AND settled_at >= ? AND settled_at < ?
            GROUP BY citizenid, job %s]]):format(PAY_SELECT, PAY_UPDATE), { date, now, cid, from, to } },
        { [[INSERT INTO neon_employment_daily_earnings (citizenid, report_date, job, duty_seconds, updated_at)
            SELECT citizenid, ?, job, SUM(duration), ?
            FROM neon_employment_sessions
            WHERE citizenid = ? AND ended_at IS NOT NULL AND ended_at >= ? AND ended_at < ?
            GROUP BY citizenid, job
            ON DUPLICATE KEY UPDATE duty_seconds = VALUES(duty_seconds), updated_at = VALUES(updated_at)]], { date, now, cid, from, to } },
    })
    if not ok then Utils.Warn(('summary refresh failed for %s %s (run /employment rebuild %s)'):format(cid, date, cid)) end
    return ok
end

---Recompute the day containing timestamp `ts` (async, never blocks payroll).
function Summary.Touch(cid, ts)
    CreateThread(function()
        Summary.RefreshDay(cid, Time.DayNumber(ts or os.time()))
        -- The cached dashboard must not outlive the recompute.
        Stats.Invalidate(cid)
        for src, st in pairs(State.players) do
            if st.cid == cid then Sync.Push(src) end
        end
    end)
end

---Recompute every day of one character from the full ledger (admin only).
function Summary.RebuildCharacter(cid)
    if not DB.ready then return false end
    local off, now = offset(), os.time()
    local dayExpr = "DATE_ADD('1970-01-01', INTERVAL FLOOR((%s + ?) / 86400) DAY)"
    return DB.transaction({
        { [[UPDATE neon_employment_daily_earnings SET total = 0, on_duty = 0, off_duty = 0, framework = 0,
            paychecks = 0, duty_seconds = 0, updated_at = ? WHERE citizenid = ?]], { now, cid } },
        { ([[INSERT INTO neon_employment_daily_earnings
                (citizenid, report_date, job, job_label, total, on_duty, off_duty, framework, paychecks, updated_at)
            SELECT citizenid, %s AS d, job, MAX(job_label), %s, ?
            FROM neon_employment_paychecks
            WHERE citizenid = ? AND status = 'settled' AND settled_at IS NOT NULL
            GROUP BY citizenid, d, job %s]]):format(dayExpr:format('settled_at'), PAY_SELECT, PAY_UPDATE), { off, now, cid } },
        { ([[INSERT INTO neon_employment_daily_earnings (citizenid, report_date, job, duty_seconds, updated_at)
            SELECT citizenid, %s AS d, job, SUM(duration), ?
            FROM neon_employment_sessions
            WHERE citizenid = ? AND ended_at IS NOT NULL
            GROUP BY citizenid, d, job
            ON DUPLICATE KEY UPDATE duty_seconds = VALUES(duty_seconds), updated_at = VALUES(updated_at)]]):format(dayExpr:format('ended_at')), { off, now, cid } },
    })
end

---Rebuild every character, in batches, without blocking the server.
---@param done fun(count:integer, failed:integer)|nil
function Summary.RebuildAll(done)
    CreateThread(function()
        local count, failed, last = 0, 0, ''
        while true do
            local rows = DB.query([[
                SELECT citizenid FROM (
                    SELECT DISTINCT citizenid FROM neon_employment_paychecks WHERE citizenid > ?
                    UNION SELECT DISTINCT citizenid FROM neon_employment_sessions WHERE citizenid > ?
                ) c ORDER BY citizenid LIMIT 50
            ]], { last, last })
            if not rows or #rows == 0 then break end
            for _, r in ipairs(rows) do
                if Summary.RebuildCharacter(r.citizenid) then count = count + 1 else failed = failed + 1 end
                last = r.citizenid
                Wait(25)
            end
        end
        Stats.cache = {}
        Audit.Log('summary_rebuilt', nil, nil, { characters = count, failed = failed }, 'system')
        if done then done(count, failed) end
    end)
end
