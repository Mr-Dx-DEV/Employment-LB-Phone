--[[
    Reporting time helpers.

    All timestamps are stored as UTC unix seconds. Day and week boundaries
    are computed in the reporting timezone:
        local = utc + UtcOffsetMinutes * 60
        a "day"  = [00:00, 24:00) local time
        a "week" = 7 days starting at 00:00 local on WeekStartsOn
        a "month"= from 00:00 local on the 1st of the calendar month
]]

Time = {}

local DAY = 86400

local function offset()
    return math.floor((tonumber(ServerConfig.Reporting.UtcOffsetMinutes) or 0) * 60)
end

function Time.Now()
    return os.time()
end

---Local day number (days since 1970-01-01 local).
function Time.DayNumber(ts)
    return math.floor(((ts or os.time()) + offset()) / DAY)
end

---UTC timestamp of local midnight for a day number.
function Time.DayStart(dayNumber)
    return dayNumber * DAY - offset()
end

---Weekday of a day number, 1 = Monday ... 7 = Sunday.
---1970-01-01 was a Thursday (4).
function Time.Weekday(dayNumber)
    return ((dayNumber + 3) % 7) + 1
end

---Start (UTC ts) of the week containing ts.
function Time.WeekStart(ts)
    local day = Time.DayNumber(ts)
    local first = tonumber(ServerConfig.Reporting.WeekStartsOn) or 1
    local back = (Time.Weekday(day) - first) % 7
    return Time.DayStart(day - back)
end

---Start (UTC ts) of the calendar month containing ts, in local time.
function Time.MonthStart(ts)
    -- Shift into reporting time, read the calendar fields with the UTC
    -- formatter (no host timezone involved), then walk back to the 1st.
    local localTs = (ts or os.time()) + offset()
    local d = os.date('!*t', localTs)
    local sinceMonthStart = (d.day - 1) * DAY + d.hour * 3600 + d.min * 60 + d.sec
    return (localTs - sinceMonthStart) - offset()
end

---Boundaries used by the statistics module.
function Time.Boundaries(now)
    now = now or os.time()
    local today = Time.DayNumber(now)
    local todayStart = Time.DayStart(today)
    local weekStart = Time.WeekStart(now)
    return {
        now = now,
        today = today,
        todayStart = todayStart,
        yesterdayStart = todayStart - DAY,
        weekStart = weekStart,
        lastWeekStart = weekStart - 7 * DAY,
        monthStart = Time.MonthStart(now),
        chartStartDay = today - 6,
        chartStart = Time.DayStart(today - 6),
    }
end
