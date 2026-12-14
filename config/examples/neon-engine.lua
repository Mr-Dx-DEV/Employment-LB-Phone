--[[
    EXAMPLE (not loaded). Copy the values you need into config/server.lua.

    neon_employment as the single payroll engine (managed mode):
    7-minute cycles, $200 off-duty salary for everyone, grade salary on duty.

    Required before activation (docs/PAYROLL.md "Enabling managed mode"):
      1. qb-core patch 01 applied + `set qb_paycheck_enabled "false"`
      2. every running resource in KnownPayrollSystems reviewed
      3. restart, check `/employment conflicts`, then `/employment activate confirm`
]]

ServerConfig.Payroll.Mode = 'managed'
ServerConfig.Payroll.IntervalSeconds = 420
ServerConfig.Payroll.Account = 'bank'
ServerConfig.Payroll.OffDuty = { Enabled = true, Amount = 200, Eligibility = 'everyone' }
ServerConfig.Payroll.Salary = { Basis = 'settlement', MinDutySeconds = 120, MaxAmount = 25000 }
ServerConfig.Payroll.Afk = { Enabled = true, MinDistance = 5.0, Behaviour = 'offduty' }
ServerConfig.Payroll.Notify = true
