# Server audit and implementation plan

Audit date: 2026-12-11. Read-only: no existing resource, `server.cfg` or the
database was changed. Secrets in `server.cfg` (keys, passwords, connection
strings, webhooks) were filtered out before reading and are not recorded here.

## 1. What is actually installed

| Area | Found | Notes |
|---|---|---|
| Framework | **qb-core 1.3.0 (QBCore)**, `ensure qb-core` | **Not QBox.** No `qbx_core` resource exists. This build fires `QBCore:Server:OnPlayerUpdated` -> `QBCore:Server:OnJobUpdate` on every job *and* duty change. |
| Multijob | **snipe-multijob 1.3.5** (partly escrowed) | Memberships are stored in table `snipe_multijob` (`identifier` = citizenid, `job`, `grade`, `dutyHours`, `sort_order`). Only documented export: `RemoveJob(source, identifier, job)`. It auto-records the job on `QBCore:Server:OnJobUpdate`. It **registers `QBCore:Server:OnJobUpdate` as a net event**. |
| Jobs | qb-core `shared/jobs.lua` + **jobs_creator 8.16.11** | jobs_creator injects jobs at runtime (`jobs_creator:injectJobs`), has duty markers and a boss menu that edits grade salaries. `DEFAULT_DUTY_STATUS = true` (players start on duty). |
| Phone | **lb-phone 2.8.1** | `AddCustomApp`, `RemoveCustomApp`, `SendCustomAppMessage` client exports and `SendNotification` server export verified in the installed code. The UI injects `fetchNui`, `useNuiEvent` (routes `{action, data}`), `settings`, `OnSettingsChange`, and sets `data-theme` on the iframe `<body>`. |
| Library | ox_lib, oxmysql | Present in `[standalone]`. |
| Banking | **DC Banking (dc_banking 1.0.0, escrowed)** | `provide 'qb-banking'`, `provide 'qb-management'`. Exports `GetSocietyBalance`, `AddSocietyMoney`, `RemoveSocietyMoney`, ... (signatures **not documented** in the installed files). |
| Boss menu | qb-management 2.1.0 | Own `management_funds` accounts; exports `GetAccount`, `AddMoney`, `RemoveMoney(account, amount) -> bool`. Hire/fire use `Player.Functions.SetJob`. |
| Police / EMS | **nn_policejob**, **nn_ambulancejob** | Each has its own timeclock and a **supervisor-run weekly payroll** (`Config.Payroll`) paid from department accounts. |
| Other job scripts | jim-payments, aty_restaurant, dc_* jobs, op-courierjob, risk-trainjob, ... | No other periodic paycheck loop found (searched for `paycheck`, `payroll`, `salary`). |

### Framework settings that matter
* `QBCore.Config.Money.PayCheckTimeOut = 50` (minutes), `PayCheckSociety = false`.
* `QBCore.Shared.ForceJobDefaultDutyAtLogin = true`.
* `QBCore:ToggleDuty` is a **client-triggerable net event** (it toggles duty with no checks).
* `exports['qb-core']:GetShared('Jobs', name)` returns the *whole* jobs table when the job is missing (handled by the bridge).

## 2. Conflicts and risks

1. **Spec says QBox, server runs QBCore.** QBCore has no native multijob, so
   "use the framework's native multijob" maps to *snipe-multijob* here. The
   resource reads `snipe_multijob` read-only and keeps no membership table of
   its own. A QBox adapter is included for a future migration (untested here).
2. **Three payroll systems already run:**
   * qb-core `PaycheckInterval` (every 50 min, grade salary when on duty or
     `offDutyPay`). It is a global loop that **cannot be stopped from outside
     qb-core**.
   * nn_policejob payroll (weekly, timeclock based).
   * nn_ambulancejob payroll (weekly, timeclock based).
   Running a second engine for the same players would double-pay.
3. **Duty is changed by many resources:** qb-core `/duty` / `QBCore:ToggleDuty`,
   jobs_creator duty markers, snipe-multijob menu, nn police/EMS. Any duty
   restriction neon_employment enforces can be bypassed through those paths.
4. **Login duty is forced on** by `ForceJobDefaultDutyAtLogin` and jobs_creator
   `DEFAULT_DUTY_STATUS = true`.
5. **Framework server events can be fired by clients** because snipe-multijob
   registers `QBCore:Server:OnJobUpdate` as a net event.
6. Society accounts exist in two places (qb-management `management_funds` and
   DC Banking). The DC Banking export signatures are undocumented.
7. `server.cfg` ensures `[smartphone]`, which does not exist (lb-phone lives in
   `[scripts]/[lb]` and starts via `ensure [scripts]`). Harmless, but noted.

## 3. Decisions (implementation plan)

| Requirement | Decision on this server |
|---|---|
| Membership source | snipe-multijob table, read-only. Fallback: primary job only. QBox: `PlayerData.jobs`. |
| Hiring / grades | Never done by this resource. Boss menus / snipe-multijob / admin commands stay authoritative. |
| Switching | `Player.Functions.SetJob(job, membershipGrade)` with verification and rollback, duty forced off afterwards. |
| Duty | `Player.Functions.SetJobDuty` + the same `QBCore:Server:SetDuty` / `QBCore:Client:SetDuty` events qb-core's own toggle fires, so other scripts stay in sync. |
| Duty sessions | Follow the framework's real duty state whoever changed it. |
| Restrictions | Server-side only, on the app's clock-in path. Bypass via other resources is documented, not hidden. |
| Payroll engine | Ships in **observe mode**: pays nothing, records qb-core's own settled paychecks for statistics. **Neon mode** activates only after patch 01 disables the qb-core loop, and self-suspends if a framework paycheck is ever seen. |
| Police / EMS | `ExcludedJobs = { police, ambulance }`: no on-duty pay from neon_employment (their department payroll pays). |
| Funding | Government by default. Society optional, via qb-management (verified signature), dc_banking (unverified) or a custom adapter. |
| Statistics | Only `status = 'settled'` rows. No reconstruction of history from before installation. |
| Live updates | Event-driven pushes while the app is open; local countdown against server time. |
| Location | `resources/[neon]/neon_employment`. `[neon]` is **not** ensured, so nothing runs until you add `ensure neon_employment`. |

## 4. Unresolved items (need your decision or testing)

* Apply patch 01 to qb-core **only if** you want neon_employment to be the
  payroll engine (7-minute paychecks, $200 off-duty salary). Until then the
  server keeps qb-core's 50-minute payroll and the app shows that.
* Confirm the police/EMS job names used by nn_policejob / nn_ambulancejob if
  they differ from `police` / `ambulance`.
* Decide the login duty policy (and whether to change jobs_creator
  `DEFAULT_DUTY_STATUS` / qb-core `ForceJobDefaultDutyAtLogin`).
* Verify DC Banking society export signatures before using `SocietyAdapter = 'dc_banking'`.
* The reference screenshots mentioned in the brief were not available to the
  build; the UI follows the written element list. Send them to fine-tune.
* Max jobs: snipe-multijob's own job limit is inside its escrowed code. Keep
  `Config.MaxJobs` equal to it.
