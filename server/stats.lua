--[[
    Earnings statistics.

    Dashboard totals, chart, per-job earnings and duty time come from the
    daily summary (neon_employment_daily_earnings): a few rows per character
    and day, never the full ledger. The summary itself is recomputed from
    settled ledger rows only (server/summary.lua), so restarts or retries
    cannot double count.

    The ledger (neon_employment_paychecks) is read only for bounded lists:
    the latest N settled paychecks and the paged history screen.

    Results are cached per character for CACHE_TTL seconds and dropped when
    a paycheck settles or the reporting day changes.
]]

Stats = { cache = {} }

local CACHE_TTL = 120
local DAY = 86400

function Stats.Invalidate(cid)
    Stats.cache[cid] = nil
end

local function n(v) return math.floor(tonumber(v) or 0) end
local date = function(day) return Summary.DateOf(day) end

local function compute(cid)
    local b = Time.Boundaries()
    local today, weekStart, lastWeekStart = b.today, Time.DayNumber(b.weekStart), Time.DayNumber(b.lastWeekStart)
    local monthStart = Time.DayNumber(b.monthStart)

    local agg = DB.single([[
        SELECT
            COALESCE(SUM(total), 0) AS all_time,
            COALESCE(SUM(paychecks), 0) AS paychecks,
            COALESCE(SUM(CASE WHEN report_date = ? THEN total END), 0) AS today,
            COALESCE(SUM(CASE WHEN report_date = ? THEN total END), 0) AS yesterday,
            COALESCE(SUM(CASE WHEN report_date >= ? THEN total END), 0) AS this_week,
            COALESCE(SUM(CASE WHEN report_date >= ? AND report_date < ? THEN total END), 0) AS last_week,
            COALESCE(SUM(CASE WHEN report_date >= ? THEN total END), 0) AS this_month,
            COALESCE(SUM(on_duty), 0) AS on_duty,
            COALESCE(SUM(off_duty), 0) AS off_duty,
            COALESCE(SUM(framework), 0) AS framework,
            COALESCE(SUM(duty_seconds), 0) AS duty_seconds
        FROM neon_employment_daily_earnings
        WHERE citizenid = ?
    ]], {
        date(today), date(today - 1), date(weekStart), date(lastWeekStart), date(weekStart), date(monthStart), cid,
    })
    if not agg then return nil end

    local dayRows = DB.query([[
        SELECT DATEDIFF(report_date, '1970-01-01') AS d, SUM(total) AS total
        FROM neon_employment_daily_earnings
        WHERE citizenid = ? AND report_date >= ?
        GROUP BY report_date
    ]], { cid, date(b.chartStartDay) }) or {}

    local perDay = {}
    for _, r in ipairs(dayRows) do perDay[n(r.d)] = n(r.total) end

    local ui = Utils.UiLocale()
    local chart = {}
    for day = b.chartStartDay, today do
        chart[#chart + 1] = {
            day = day,
            label = ui.days[Time.Weekday(day)] or '',
            amount = perDay[day] or 0,
            today = day == today,
        }
    end

    local jobRows = DB.query([[
        SELECT job, MAX(job_label) AS label, SUM(total) AS total, SUM(paychecks) AS cnt, SUM(duty_seconds) AS duty
        FROM neon_employment_daily_earnings
        WHERE citizenid = ?
        GROUP BY job ORDER BY total DESC LIMIT 30
    ]], { cid }) or {}

    local byJob, dutyByJob = {}, {}
    for _, r in ipairs(jobRows) do
        if n(r.total) > 0 or n(r.cnt) > 0 then
            byJob[#byJob + 1] = { job = r.job, label = r.label or r.job, total = n(r.total), count = n(r.cnt) }
        end
        dutyByJob[r.job] = n(r.duty)
    end

    local recentRows = DB.query([[
        SELECT id, job, job_label, kind, amount, settled_at
        FROM neon_employment_paychecks
        WHERE citizenid = ? AND status = 'settled'
        ORDER BY settled_at DESC, id DESC LIMIT ?
    ]], { cid, math.max(5, math.min(50, tonumber(ServerConfig.Database.HistoryLimit) or 25)) }) or {}

    local recent = {}
    for _, r in ipairs(recentRows) do
        recent[#recent + 1] = {
            id = n(r.id), job = r.job, label = r.job_label or r.job,
            kind = r.kind, amount = n(r.amount), at = n(r.settled_at),
        }
    end

    return {
        today = n(agg.today),
        yesterday = n(agg.yesterday),
        thisWeek = n(agg.this_week),
        lastWeek = n(agg.last_week),
        thisMonth = n(agg.this_month),
        allTime = n(agg.all_time),
        paychecks = n(agg.paychecks),
        onDuty = n(agg.on_duty),
        offDuty = n(agg.off_duty),
        framework = n(agg.framework),
        dutySeconds = n(agg.duty_seconds),
        chart = chart,
        byJob = byJob,
        dutyByJob = dutyByJob,
        recent = recent,
        timezone = ServerConfig.Reporting.TimezoneLabel,
    }
end

---------------------------------------------------------------------------
-- On-demand queries for the earnings and history screens. Range keys are a
-- fixed whitelist; the client never sends timestamps.
---------------------------------------------------------------------------
Stats.Ranges = {
    today = true, yesterday = true, week = true, last_week = true,
    month = true, ['7d'] = true, ['30d'] = true, all = true,
}

---@return integer|nil fromDay, integer|nil toDay (day numbers, to exclusive)
local function rangeDays(range)
    local b = Time.Boundaries()
    local today = b.today
    if range == 'today' then return today, nil
    elseif range == 'yesterday' then return today - 1, today
    elseif range == 'week' then return Time.DayNumber(b.weekStart), nil
    elseif range == 'last_week' then return Time.DayNumber(b.lastWeekStart), Time.DayNumber(b.weekStart)
    elseif range == 'month' then return Time.DayNumber(b.monthStart), nil
    elseif range == '7d' then return today - 6, nil
    elseif range == '30d' then return today - 29, nil
    end
    return nil, nil -- all
end

---Settled totals for one range (from the summary).
function Stats.Range(cid, range)
    if not Stats.Ranges[range] then range = 'all' end
    local fromDay, toDay = rangeDays(range)
    local args = { cid, fromDay and date(fromDay) or '1970-01-01', toDay and date(toDay) or '9999-12-31' }
    local where = 'citizenid = ? AND report_date >= ? AND report_date < ?'

    local agg = DB.single(([[
        SELECT COALESCE(SUM(total), 0) AS total, COALESCE(SUM(paychecks), 0) AS cnt,
            COALESCE(SUM(on_duty), 0) AS on_duty, COALESCE(SUM(off_duty), 0) AS off_duty,
            COALESCE(SUM(framework), 0) AS framework
        FROM neon_employment_daily_earnings WHERE %s
    ]]):format(where), args)
    if not agg then return nil end

    local rows = DB.query(([[
        SELECT job, MAX(job_label) AS label, SUM(total) AS total, SUM(paychecks) AS cnt
        FROM neon_employment_daily_earnings WHERE %s
        GROUP BY job HAVING SUM(paychecks) > 0 ORDER BY total DESC LIMIT 20
    ]]):format(where), args) or {}

    local byJob = {}
    for _, r in ipairs(rows) do
        byJob[#byJob + 1] = { job = r.job, label = r.label or r.job, total = n(r.total), count = n(r.cnt) }
    end

    return {
        range = range,
        total = n(agg.total),
        count = n(agg.cnt),
        onDuty = n(agg.on_duty),
        offDuty = n(agg.off_duty),
        framework = n(agg.framework),
        byJob = byJob,
    }
end

Stats.HistoryStatus = { all = true, settled = true, failed = true, pending = true }

---Paged paycheck history from the ledger (all statuses, so failed, skipped
---and unresolved payments are visible to the player too). Bounded: one
---index-only COUNT plus LIMIT/OFFSET on (citizenid, created_at).
function Stats.History(cid, page, range, status)
    page = math.max(1, math.min(500, math.floor(tonumber(page) or 1)))
    if not Stats.Ranges[range] then range = 'all' end
    if not Stats.HistoryStatus[status] then status = 'all' end
    local size = math.max(5, math.min(50, tonumber(ServerConfig.History and ServerConfig.History.PageSize) or 20))
    local fromDay, toDay = rangeDays(range)

    local where = 'citizenid = ? AND created_at >= ? AND created_at < ?'
    local args = { cid, fromDay and Time.DayStart(fromDay) or 0, toDay and Time.DayStart(toDay) or 4294967295 }
    if status == 'settled' then
        where = where .. " AND status = 'settled'"
    elseif status == 'failed' then
        where = where .. " AND status IN ('failed', 'skipped')"
    elseif status == 'pending' then
        where = where .. " AND status IN ('pending', 'reserved', 'paying', 'unknown')"
    end

    local total = DB.scalar(('SELECT COUNT(*) FROM neon_employment_paychecks WHERE %s'):format(where), args)
    if total == nil then return nil end

    local qArgs = { table.unpack(args) }
    qArgs[#qArgs + 1] = size
    qArgs[#qArgs + 1] = (page - 1) * size
    local rows = DB.query(([[
        SELECT id, job, job_label, grade, kind, engine, amount, account, funding, status, failure_reason, created_at, settled_at
        FROM neon_employment_paychecks WHERE %s
        ORDER BY created_at DESC, id DESC LIMIT ? OFFSET ?
    ]]):format(where), qArgs) or {}

    local items = {}
    for _, r in ipairs(rows) do
        items[#items + 1] = {
            id = n(r.id), job = r.job, label = r.job_label or r.job, grade = n(r.grade),
            kind = r.kind, engine = r.engine, amount = n(r.amount), account = r.account,
            funding = r.funding, status = r.status, reason = r.failure_reason,
            at = n(r.settled_at) > 0 and n(r.settled_at) or n(r.created_at),
        }
    end

    total = n(total)
    return {
        items = items, page = page, pageSize = size, total = total,
        hasMore = page * size < total, range = range, status = status,
    }
end

---Settled earnings from one job (summary) plus its last payment (ledger,
---single indexed row).
function Stats.Job(cid, job)
    local row = DB.single([[
        SELECT COALESCE(SUM(total), 0) AS total, COALESCE(SUM(paychecks), 0) AS cnt
        FROM neon_employment_daily_earnings WHERE citizenid = ? AND job = ?
    ]], { cid, job })
    if not row then return nil end
    local lastAt = DB.scalar([[
        SELECT settled_at FROM neon_employment_paychecks
        WHERE citizenid = ? AND status = 'settled' AND job = ?
        ORDER BY settled_at DESC LIMIT 1
    ]], { cid, job })
    return { total = n(row.total), count = n(row.cnt), lastAt = n(lastAt) }
end

---@return table|nil
function Stats.Get(cid)
    local c = Stats.cache[cid]
    local now = os.time()
    if c and now - c.at < CACHE_TTL and Time.DayNumber(c.at) == Time.DayNumber(now) then
        return c.data
    end
    local data = compute(cid)
    if data then Stats.cache[cid] = { at = now, data = data } end
    return data
end

Stats.DAY = DAY
