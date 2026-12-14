# Server exports

All exports are server-side. Clients cannot call them.

### `GetEmployment(source)`
Returns `{ jobs = Job[], primary = JobState }` or `nil` if the character is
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
`{ engine, configuredEngine, paying, suspended, suspendReason, frameworkPaycheckEnabled, frameworkIntervalMinutes, frameworkDetail }`.

### `RefreshPlayer(source)`
Pushes fresh data to the player's app (if open). Call it after hiring or
firing someone in another resource.

```lua
-- e.g. in a boss menu after removing a job
exports.neon_employment:RefreshPlayer(targetSource)
```

## Admin commands

`/employment status | player <id> | unknown | resolve <id> <settled|failed> | resume | clockout <id>`

Requires the ACE `neon_employment.admin` (or the server console).

## Events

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
