--[[
    neon_employment - server-only configuration
    Never sent to clients.
]]

ServerConfig = {}

---------------------------------------------------------------------------
-- Database
---------------------------------------------------------------------------
ServerConfig.Database = {
    -- Create missing tables on start (CREATE TABLE IF NOT EXISTS only;
    -- nothing is ever dropped or altered destructively).
    -- Set to false if you prefer to import sql/install.sql yourself.
    AutoMigrate = true,
    -- Days of paycheck history kept for the "recent paychecks" list.
    -- Settled rows are never deleted automatically; this only limits queries.
    HistoryLimit = 25,
}

---------------------------------------------------------------------------
-- Reporting time (day / week boundaries for statistics)
---------------------------------------------------------------------------
ServerConfig.Reporting = {
    -- Fixed offset from UTC in minutes. Examples: 0 = UTC, -300 = UTC-5,
    -- 360 = UTC+6. Daylight saving time is NOT applied automatically:
    -- change the offset when your clocks change.
    UtcOffsetMinutes = 0,
    -- First day of the week: 1 = Monday ... 7 = Sunday.
    WeekStartsOn = 1,
    -- Label shown in the app, e.g. 'UTC', 'EST', 'BST'.
    TimezoneLabel = 'UTC',
}

---------------------------------------------------------------------------
-- Duty
---------------------------------------------------------------------------
ServerConfig.Duty = {
    -- Seconds a player must wait between two duty/job actions.
    ActionCooldown = 3,
    -- Seconds a player must wait between two job switches.
    SwitchCooldown = 10,

    -- What happens to duty when a character logs in:
    --   'framework' = leave whatever the framework / other scripts decide
    --                 (qb-core ForceJobDefaultDutyAtLogin, jobs_creator
    --                 DEFAULT_DUTY_STATUS, ...). Safest; default.
    --   'off'       = always start off duty.
    --   'restore'   = restore the last active job and duty state when the
    --                 player reconnects within RestoreWindowMinutes.
    LoginPolicy = 'framework',
    RestoreWindowMinutes = 30,

    -- Clock the player out (duty false, saved) when they disconnect or
    -- log out of their character.
    ClockOutOnDisconnect = true,

    -- Duty sessions left open by a crash are closed at the last time the
    -- player was seen (last paycheck / last duty event). Sessions longer
    -- than this are capped (hours).
    MaxSessionHours = 16,
}

---------------------------------------------------------------------------
-- Clock-in restrictions (all optional, all server-side)
---------------------------------------------------------------------------
-- mode: 'anywhere' | 'locations'
-- locations: { { coords = vec3(x, y, z), radius = 25.0, label = 'MRPD' }, ... }
-- minGrade: lowest grade level allowed to clock in
-- grades: optional whitelist of grade levels, e.g. { 2, 3, 4 }
-- aliveOnly: refuse while dead / in last stand
-- notHandcuffed: refuse while handcuffed
-- validator: optional custom check 'resource:exportName'. The export is
--   called as exports[resource][exportName](source, jobName, gradeLevel)
--   and must return true, or false plus a reason string.
ServerConfig.Restrictions = {
    Default = {
        mode = 'anywhere',
        aliveOnly = true,
        notHandcuffed = true,
    },
    Jobs = {
        -- police = {
        --     mode = 'locations',
        --     locations = {
        --         { coords = vec3(441.0, -981.0, 30.7), radius = 40.0, label = 'Mission Row PD' },
        --     },
        --     minGrade = 0,
        --     aliveOnly = true,
        --     notHandcuffed = true,
        -- },
    },
}

---------------------------------------------------------------------------
-- Payroll
---------------------------------------------------------------------------
ServerConfig.Payroll = {
    --[[
        Mode - who owns payroll. See docs/PAYROLL.md before changing it.

          'disabled' (default) - neon_employment issues NO money and records
                     nothing. The existing framework payroll is untouched.
          'observe'  - the existing payroll stays authoritative. neon_employment
                     issues NO money; it records verified framework paychecks
                     (qb-core reason 'paycheck', server-side event only) for
                     statistics. The countdown is shown as an ESTIMATE, and
                     only after a paycheck was observed this server session.
          'managed'  - neon_employment is the ONLY payroll engine. It pays
                     nothing until ALL of these hold:
                       1. Mode = 'managed' here,
                       2. no conflict is detected (framework paycheck disabled
                          with patch 01, known payroll resources reviewed -
                          see KnownPayrollSystems below),
                       3. an admin ran `/employment activate confirm`.
                     It suspends itself (persistently) when a conflict appears
                     later or a framework paycheck is observed.
    ]]
    Mode = 'observe',

    -- QBox only: qbx_core's paycheck state cannot be verified automatically.
    -- Set to true ONLY after you disabled qbx_core's paycheck yourself.
    QbxFrameworkPaycheckDisabledAck = false,

    -- Length of one pay cycle in seconds (420 = 7 minutes, minimum 60).
    -- A cycle only counts time while the character is online and payroll is
    -- active. It is NOT reset by job switches, clock in/out, opening the app
    -- or reconnecting. Changing it affects new cycles only.
    IntervalSeconds = 420,

    -- Account credited. 'bank' or 'cash'.
    Account = 'bank',

    -- Money reason passed to the framework (tells our payments apart from
    -- framework paychecks in logs and in observe mode).
    MoneyReason = 'neon_paycheck',

    -- Off-duty salary (government funded).
    OffDuty = {
        Enabled = true,
        Amount = 200,
        -- 'everyone'   - any loaded character, including unemployed
        -- 'employed'   - only characters with at least one real job
        -- 'unemployed' - only characters without a real job
        Eligibility = 'everyone',
    },

    -- On-duty salary = the verified grade payment of the ACTIVE job (only one
    -- job is ever paid), unless overridden in JobOverrides.
    Salary = {
        --   'settlement' (default) - full salary of the job the character is
        --                 on duty in when the cycle settles, provided they
        --                 were on duty in THAT job for at least MinDutySeconds
        --                 during this cycle. Otherwise the off-duty rules apply.
        --   'prorated'  - salary x (seconds on duty in that job during the
        --                 cycle / cycle length), never less than the off-duty
        --                 salary when the character is eligible for it.
        Basis = 'settlement',
        -- Anti-manipulation: seconds on duty in the paying job within the
        -- current cycle before on-duty salary is paid. Switching to a
        -- better-paid job seconds before payday does not pay its salary.
        MinDutySeconds = 120,
        -- Hard ceiling for any single paycheck. Larger amounts are refused
        -- and audited (protects against a broken job definition).
        MaxAmount = 25000,
    },

    -- Per-job rules (all optional):
    --   salary         = number (all grades) or { [grade] = number }
    --   minDutySeconds = overrides Salary.MinDutySeconds
    --   funding        = 'government' | 'society'
    --   disabled       = true -> never pays on-duty salary for this job
    JobOverrides = {
        -- mechanic = { funding = 'society', minDutySeconds = 180 },
        -- taxi     = { salary = { [0] = 120, [1] = 150, [2] = 180 } },
    },

    -- Jobs that never receive on-duty salary from neon_employment (they are
    -- paid elsewhere). The player still gets the off-duty salary if eligible.
    -- Jobs listed in KnownPayrollSystems are added automatically.
    ExcludedJobs = {},

    -- Other resources on THIS server that pay wages themselves. Managed mode
    -- refuses to activate while one of them is started and `reviewed` is not
    -- true. Review the resource, list the framework jobs it pays in `jobs`
    -- (they are then excluded from on-duty salary here), set reviewed = true.
    -- Found by the installation audit (docs/AUDIT.md):
    KnownPayrollSystems = {
        { resource = 'nn_policejob', jobs = { 'police', 'sheriff' }, reviewed = true,
          note = 'Supervisor-run weekly timeclock payroll' },
        { resource = 'nn_ambulancejob', jobs = { 'ambulance', 'ems', 'doctor', 'medic' }, reviewed = true,
          note = 'Supervisor-run weekly timeclock payroll' },
        { resource = 'aty_restaurant', jobs = {}, reviewed = false,
          note = 'Pays on-duty restaurant employees every 30 min (Config.SalaryInterval). List the framework jobs it pays.' },
        { resource = 'dc_shops', jobs = {}, reviewed = false,
          note = 'Pays shop employees on clock-out (Config.Payroll). List the framework jobs it pays, if any.' },
    },

    -- Funding of on-duty salary. Off-duty salary is always government funded.
    Funding = {
        -- 'government' (default; money is issued by the framework) or
        -- 'society' (taken from the job's society account first).
        Default = 'government',
        -- Society adapter: 'qb-management' | 'dc_banking' | 'custom'.
        -- Read docs/PAYROLL.md "Society funding" before enabling.
        Adapter = 'qb-management',
        -- When the society cannot cover the paycheck:
        --   'skip'       - no salary this cycle (recorded as skipped)
        --   'offduty'    - pay the off-duty salary instead (government)
        --   'government' - pay the full salary from government funds
        InsufficientFunds = 'skip',
        -- Used when Adapter = 'custom'. All must be synchronous.
        -- remove must return true ONLY if the money was actually taken and
        -- must never take a society below zero.
        Custom = {
            balance = function(jobName) return nil end,
            remove = function(jobName, amount, reason) return false end,
            add = function(jobName, amount, reason) return false end,
        },
    },

    -- AFK restriction (server-side ped position at cycle start vs settlement).
    Afk = {
        Enabled = false,
        MinDistance = 5.0,
        -- 'skip' = no pay this cycle, 'offduty' = off-duty salary only
        Behaviour = 'offduty',
    },

    -- Reconnects and restarts (see docs/PAYROLL.md "Cycle lifecycle").
    Resume = {
        -- A paused cycle resumes with at least this many seconds left, so a
        -- reconnect can never trigger an immediate payment.
        MinRemainingSeconds = 60,
        -- Paused cycles older than this are abandoned (no payment) and a
        -- fresh cycle starts.
        MaxPausedHours = 24,
    },

    -- Scheduler batching.
    Scheduler = {
        -- Maximum settlements started per scheduler pass (1 s apart).
        BatchSize = 20,
        -- Maximum settlements running at the same time.
        Concurrency = 4,
        -- Seconds between automatic conflict re-checks while managed.
        ConflictCheckSeconds = 60,
    },

    -- Phone notifications for paychecks.
    Notify = true,
}

---------------------------------------------------------------------------
-- Observe mode
---------------------------------------------------------------------------
ServerConfig.Observe = {
    -- Money reasons recorded as framework paychecks.
    Reasons = { paycheck = true },
    -- Framework paycheck interval in minutes (qb-core PayCheckTimeOut).
    -- Read automatically from qb-core when possible; this is the fallback.
    FallbackIntervalMinutes = 10,
}

---------------------------------------------------------------------------
-- Resignation (players leaving a job from the app)
---------------------------------------------------------------------------
-- Disabled by default. Removal goes through the membership provider
-- (snipe-multijob RemoveJob / qbx RemovePlayerFromJob) and is verified.
ServerConfig.Resignation = {
    Enabled = false,
    -- Jobs that may be resigned from. ['*'] = true allows every job.
    Jobs = {
        -- taxi = true,
        -- ['*'] = true,
    },
    -- Bosses cannot resign (they would orphan the business).
    BlockBoss = true,
    -- The player must be clocked out of the job first.
    RequireOffDuty = true,
}

---------------------------------------------------------------------------
-- Paycheck history (app)
---------------------------------------------------------------------------
ServerConfig.History = {
    PageSize = 20,
}

---------------------------------------------------------------------------
-- Administration
---------------------------------------------------------------------------
ServerConfig.Admin = {
    -- ACE permission for /employment commands.
    Ace = 'neon_employment.admin',
}

---------------------------------------------------------------------------
-- Audit
---------------------------------------------------------------------------
ServerConfig.Audit = {
    Enabled = true,
    -- Also print audit lines to the server console.
    Console = false,
}
