--[[
    Employment memberships, always read from the framework / membership
    provider (never from a table owned by this resource).
]]

Membership = {}

---Build the employment list for a player.
---@return table[] list, table|nil primary
function Membership.Get(src)
    local primary = Bridge.GetPrimaryJob(src)
    local raw = Bridge.GetMemberships(src)
    local list = {}
    local excludedJobs = Conflicts.ExcludedJobs()
    -- The interval of whoever actually pays: neon's cycle in managed mode,
    -- the framework paycheck (qb-core PayCheckTimeOut) otherwise.
    local intervalMinutes = Payroll.mode == 'managed' and math.floor(Cycles.Interval() / 60)
        or math.floor(tonumber(Payroll.fwInterval) or ServerConfig.Observe.FallbackIntervalMinutes)

    for _, m in ipairs(raw) do
        if not Config.IgnoredJobs[m.name] then
            local def = Bridge.GetJobDef(m.name)
            if def then
                local isActive = primary ~= nil and primary.name == m.name
                local level = isActive and primary.grade or m.grade
                local gradeDef = def.grades[level]
                list[#list + 1] = {
                    name = m.name,
                    label = def.label,
                    type = def.type,
                    grade = level,
                    gradeName = gradeDef and gradeDef.name or (isActive and primary.gradeName) or tostring(level),
                    gradeValid = gradeDef ~= nil,
                    -- Shown salary: managed mode applies JobOverrides.
                    payment = Payroll.mode == 'managed' and Payroll.SalaryFor(m.name, level, def)
                        or (gradeDef and gradeDef.payment or 0),
                    isboss = gradeDef and gradeDef.isboss or false,
                    icon = Utils.JobIcon(m.name, def.type),
                    active = isActive,
                    onDuty = isActive and primary.onduty or false,
                    excluded = excludedJobs[m.name] ~= nil,
                    intervalMinutes = intervalMinutes,
                }
            end
        end
    end

    table.sort(list, function(a, b)
        if a.active ~= b.active then return a.active end
        return (a.label or a.name) < (b.label or b.name)
    end)

    -- Display cap; the hiring limit itself belongs to the membership provider.
    while #list > Config.MaxJobs do table.remove(list) end

    return list, primary
end

---Authoritative lookup of one membership for an action.
function Membership.Find(src, jobName)
    if not Utils.IsValidJobName(jobName) then return nil end
    if Config.IgnoredJobs[jobName] then return nil end
    for _, m in ipairs(Bridge.GetMemberships(src)) do
        if m.name == jobName then
            local def = Bridge.GetJobDef(jobName)
            if not def then return nil end
            local primary = Bridge.GetPrimaryJob(src)
            local level = (primary and primary.name == jobName) and primary.grade or m.grade
            return { name = jobName, grade = level, def = def, gradeDef = def.grades[level] }
        end
    end
    return nil
end

---True if the character has at least one real (non-ignored) job.
function Membership.IsEmployed(src)
    for _, m in ipairs(Bridge.GetMemberships(src)) do
        if not Config.IgnoredJobs[m.name] then return true end
    end
    return false
end
