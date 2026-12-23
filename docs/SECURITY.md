# Security model

## Trust boundaries

| Input | Trusted? | Handling |
|---|---|---|
| Job name from the app | no | `^[%w_%-%.]+$`, max 64 chars, then must match a real membership read from the framework/membership provider. Invalid shapes are logged as `suspicious`. |
| Money, salary, grade, timestamps, citizen id, permissions | never accepted from clients | All read server-side (framework player object, job definitions, `os.time()`). |
| Position / health / cuffs (restrictions, AFK) | server-side | OneSync `GetEntityCoords` / `GetEntityHealth` on the server, framework metadata. |
| Framework events (`QBCore:Server:OnJobUpdate`, `OnMoneyChange`, ...) | hints only | Some resources make them net events. The payload is never used; state is re-read. Observe-mode money hints must match the expected framework paycheck exactly and are rate-limited per player. |

## Controls

* **Server authority**: every action (clock in/out, switch) and every payment
  is computed on the server.
* **No money events**: there is no network event or callback that issues
  money, grades, jobs or paychecks. The only membership-changing callback
  is `resign`. It is disabled by default, only removes the caller's own
  membership, and is authorised and verified on the server.
* **Server events** (`neon_employment:server:*`) are sent locally and never
  registered as net events. Nothing in this resource listens to them. Listeners
  must use `AddEventHandler`, never `RegisterNetEvent`.
* **Read-only queries**: `getEarnings` and `getHistory` accept only
  whitelisted range and status keys and a bounded page number. They only
  ever read the caller's own citizen id, which the server takes from its
  verified state and never from the client.
* **No mock in production**: the browser mock is compiled out of
  `npm run build` and refuses to run on a FiveM NUI origin.
* **Per-player lock**: one action at a time; the payroll scheduler also skips
  a player while an action holds the lock.
* **Cooldowns**: `ActionCooldown` and `SwitchCooldown`.
* **Rate limit**: 25 callbacks per 10 s per player; the excess is rejected and
  audited once per window.
* **Character identity**: the citizen id captured at load is re-checked on
  every action and payment (`State.GetVerified`), so a character switch on the
  same server id can never inherit another character's state or pay.
* **Replay / duplicate protection**: one paycheck per `(citizenid, scheduled
  due time)`, enforced by an explicit check and a UNIQUE index. Retries reuse
  the same key.
* **Crash safety**: pending row -> money -> settled. Rows left pending are set
  to `unknown` at start and never re-paid automatically
  (`/employment ledger unknown`, `/employment resolve`).
* **Database failure**: no row = no payment. The same due time is retried
  every 30 s. Callbacks refuse actions while the database is unavailable.
* **Single payroll engine**: managed mode refuses to pay while the framework
  paycheck is enabled and suspends itself (persistently) if one is observed.
* **SQL**: parameterised queries only. The migration runner refuses
  `DROP`/`TRUNCATE`/`DELETE`/`ALTER`.
* **Audit log**: `neon_employment_audit` records clock in/out, switches,
  denials, paychecks (settled, failed, duplicate blocked, skipped), payroll
  suspension/resume, export calls with the calling resource, and suspicious
  requests.
* **No secrets**: the resource reads no credentials, keys or webhooks and logs
  only citizen ids, server ids and its own data.

## Known limitations (by design of other resources)

* `QBCore:ToggleDuty` (qb-core) and other duty toggles bypass this app's
  clock-in restrictions. Payroll still follows the real duty state and
  requires `Salary.MinDutySeconds` on duty in the job during the cycle.
* In observe mode the amounts are paid by qb-core; neon_employment only records
  them.
* DC Banking society exports are unverified (see INTEGRATION.md).
