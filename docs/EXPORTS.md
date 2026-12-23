# Server exports

All exports are server-side. Clients cannot call them.

### `GetEmployment(source)`
Returns `{ citizenid, jobs = Job[], primary = JobState }` or `nil` if the character is
not loaded.

`Job = { name, label, type, grade, gradeName, gradeValid, payment, isboss, icon, active, onDuty, excluded, intervalMinutes }`

### `GetDutyState(source)`
`{ job, onDuty, sessionStartedAt, activeSeconds }` or `nil`.

### `ClockIn(source, jobName, opts?) -> ok, message`
Runs the full clock-in flow (membership, grade, restrictions, switch, verify,
rollback). `opts.bypassRestrictions = true` skips clock-in restrictions;
`opts.force = true` skips cooldowns (never the per-player lock). Audited with
the calling resource name.

```lua
local ok, msg = exports.neon_employment:ClockIn(source, 'mechanic', { bypassRestrictions = true })
```

### `ClockOut(source, opts?) -> ok, message`
`opts.force = true` skips the cooldown.

### `GetEarnings(source)`
Settled statistics: `{ today, yesterday, thisWeek, lastWeek, thisMonth, allTime, paychecks, onDuty, offDuty, framework, chart, byJob, recent, timezone }`.

### `GetPayrollState()`
`{ mode, status, paying, activated, suspended, suspendReason, intervalSeconds, conflicts, frameworkPaycheckEnabled, frameworkIntervalMinutes, frameworkDetail }`.

`mode` is `disabled`, `observe` or `managed`. `status` is `disabled`, `observe`,
`awaiting_activation`, `blocked`, `suspended` or `active`.

### `GetPayCycle(source)`
Added in 1.3.0. `{ status, timing, nextPayAt, intervalSeconds, amount, kind }`
or `nil`. `timing` is `exact` (managed), `estimated` (observe) or `unknown`;
`nextPayAt` is a Unix time or `nil`. `amount` is a preview, not a promise.

### `GetReportingDay()`
Added in 1.3.0. `{ date, utcOffsetMinutes, timezone }`: today's date
(`YYYY-MM-DD`) in the reporting time zone, as used in
`neon_employment_daily_earnings`.

### `RefreshPlayer(source)`
Pushes fresh data to the player's app (if open) and checks for job changes, which
may send the job events below. Call it after hiring or firing someone in
another resource.

```lua
-- e.g. in a boss menu after removing a job
exports.neon_employment:RefreshPlayer(targetSource)
```

## Admin commands

| Command | Purpose |
|---|---|
| `/employment status` | Mode, status and health |
| `/employment conflicts` | Everything that blocks managed payroll |
| `/employment activate confirm`, `deactivate confirm`, `resume` | Control managed payroll |
| `/employment player <id>` | One player's duty and pay cycle |
| `/employment ledger [unknown\|failed\|refunds]` | Paychecks that need attention |
| `/employment inspect <row>` | One paycheck record |
| `/employment resolve <row> <paid\|unpaid> [note]` | Close an `unknown` record |
| `/employment refund <row> confirm` | Return a society charge of a failed record |
| `/employment rebuild <citizenid\|all>` | Recompute the earnings summary |
| `/employment clockout <id>` | Clock a player out |

Requires the ACE `neon_employment.admin` (or the server console).

## Server events

Added in 1.3.0. Other server resources can listen to these. The events in this table have one
table argument with `source`, `citizenid` and `at` (Unix time), plus:

| Event | Extra fields |
|---|---|
| `neon_employment:server:clockedIn` | `job, jobLabel, grade, startedAt` |
| `neon_employment:server:clockedOut` | `job, grade, startedAt, duration` (seconds), `reason` |
| `neon_employment:server:paycheckSettled` | `id, engine, status, kind, amount, account, funding, job, jobLabel` |
| `neon_employment:server:paycheckFailed` | same, plus `reason`; `status` is `failed` or `unknown` |
| `neon_employment:server:employmentAdded` | `job, jobLabel, grade` |
| `neon_employment:server:employmentRemoved` | `job, jobLabel, grade` (the last known grade) |
| `neon_employment:server:gradeUpdated` | `job, jobLabel, grade, previousGrade` |
| `neon_employment:server:primaryJobSwitched` | `job, jobLabel, previousJob` |

Two more events are not about one player's session. Their table has `action`,
`actor`, `citizenid` (may be `nil`), `detail` and `at`, but no `source`:

| Event | When |
|---|---|
| `neon_employment:server:adminAction` | A staff command changed something. `actor` is `admin:<name>` |
| `neon_employment:server:payrollSuspended` | Managed payroll stopped itself; `detail.reason` says why |

```lua
AddEventHandler('neon_employment:server:clockedIn', function(data)
    print(('%s clocked in as %s'):format(data.citizenid, data.jobLabel))
end)
```

> [!WARNING]
> Use `AddEventHandler` only. `RegisterNetEvent` on these names would let any
> client send you a fake event.

* `clockedOut.reason` is `clock_out`, `switch`, `logout`, `disconnect` or
  `character_switch`. After the last three, `source` may already be gone, so use
  `citizenid`.
* `engine` is `neon`, or `framework` for paychecks recorded in observe mode,
  which have no `id`. `status = 'unknown'` means the payment could not be proven
  either way: do not pay it again. Skipped paychecks send no event.
* Job events cover online players only and arrive about a second after the
  change. A change made while the player is offline is not reported.
* On QBCore without snipe-multijob only the primary job is known, so switching
  jobs reports the old one as removed and the new one as added.
* On QBCore, removing a job that is not the active one is noticed when the app
  is opened, at the next job or duty change, or after `RefreshPlayer`.

## Network traffic

Client -> server traffic uses ox_lib callbacks only:

| Callback | Argument | Notes |
|---|---|---|
| `neon_employment:getDashboard` | - | Allowed while the database is down (the app shows a banner). |
| `:appState` | boolean | Pushes are sent only while the app is open. |
| `:clockIn` / `:setActive` / `:resign` | job name | Validated against real memberships. |
| `:clockOut` | - | |
| `:getJob` | job name | Read-only detail; eligibility is evaluated server-side. |
| `:getEarnings` | range key | Whitelist: today, yesterday, week, last_week, month, 7d, 30d, all. |
| `:getHistory` | `{ page, range, status }` | Page 1-500, server page size `ServerConfig.History.PageSize` (5-50). |

None accepts amounts, grades, timestamps or identifiers. All are rate
limited (25 per 10 s per player).

The UI contracts (dashboard payload, NUI requests and responses, push
messages) are typed in `web/src/types.ts`.

Server -> client: `neon_employment:client:update` (dashboard payload),
`neon_employment:client:serverReady`.
