--[[
    EXAMPLE (not loaded). Copy the values you need into config/server.lua.
    Coordinates below are placeholders: use your own workplaces.
]]

-- Clock-in only at the workplace for some jobs.
ServerConfig.Restrictions.Jobs = {
    mechanic = {
        mode = 'locations',
        locations = {
            { coords = vec3(-211.5, -1324.0, 30.9), radius = 35.0, label = "Benny's" },
            { coords = vec3(731.0, -1088.0, 22.2), radius = 35.0, label = 'La Mesa garage' },
        },
    },
    taxi = {
        mode = 'anywhere',
        minGrade = 0,
    },
    lawyer = {
        mode = 'anywhere',
        grades = { 1, 2, 3 }, -- trainees (grade 0) cannot clock in
        -- Custom check: exports['my_licenses']:CanWork(source, job, grade)
        -- validator = 'my_licenses:CanWork',
    },
}

-- Pay mechanics from their society account; fall back to the off-duty
-- salary when the business cannot afford it.
ServerConfig.Payroll.JobOverrides = { mechanic = { funding = 'society' } }
ServerConfig.Payroll.Funding.Adapter = 'qb-management'
ServerConfig.Payroll.Funding.InsufficientFunds = 'offduty'

-- Start everyone off duty at login (see INTEGRATION.md about jobs_creator
-- DEFAULT_DUTY_STATUS and qb-core ForceJobDefaultDutyAtLogin).
ServerConfig.Duty.LoginPolicy = 'off'
