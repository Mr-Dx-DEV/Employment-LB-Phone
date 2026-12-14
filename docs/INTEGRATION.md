# Integration guide

## Activating the payroll engine

neon_employment never runs next to another payroll for the same players.
On this server qb-core's `PaycheckInterval` cannot be switched off from
outside, so activation needs one small, reviewed change to qb-core.

1. Back up `resources/[qb]/qb-core`.
2. Apply `docs/patches/01-qb-core-paycheck-toggle.patch` (two additions:
   one line in `config.lua`, six lines at the top of `PaycheckInterval` in
   `server/functions.lua`). With the convar unset, qb-core behaves exactly as
   before.
3. In `server.cfg`, **above** `ensure qb-core`:
   ```cfg
   set qb_paycheck_enabled "false"
   ```
4. In `config/server.lua`: `ServerConfig.Payroll.Engine = 'neon'`.
5. Restart the server. The console must show
   `Payroll engine active (framework paycheck: disabled by patch 01 ...)`.
   If it prints `Payroll engine "neon" REFUSED`, the patch or convar is
   missing and the resource stays in observe mode (nothing is paid twice).
6. `/employment status` shows the engine, the framework paycheck state and
   whether payroll is suspended.

**Self-protection:** while the neon engine is active, any money added with
the reason `paycheck` (qb-core's own payroll) immediately suspends the
neon engine, persistently, until an admin runs `/employment resume` (which
re-checks that the framework paycheck is off).

**Rollback:** set `Engine = 'observe'` (or `'off'`), remove the convar or
set it to `"true"`, restart. qb-core's payroll resumes. Patch 01 can stay
in place; it changes nothing while the convar is `"true"`.

### What the engines pay

| | qb-core (current) | neon_employment `observe` | neon_employment `neon` |
|---|---|---|---|
| Who pays | qb-core | qb-core | neon_employment |
| Interval | 50 min (`PayCheckTimeOut`) | same, shown in app | 7 min (configurable, per-job overrides) |
| On duty | grade payment | recorded | grade payment of the **active** job only |
| Off duty | grade payment only if job has `offDutyPay` | recorded | flat `OffDuty.Amount` ($200), eligibility configurable |
| Police / EMS | grade payment | recorded | excluded (nn department payroll pays); off-duty salary still applies |
| Statistics | - | settled framework paychecks | settled neon paychecks |

## snipe-multijob (membership)

* neon_employment reads `snipe_multijob` (`SELECT job, MAX(grade) ... WHERE identifier = ? GROUP BY job`). It never writes to it.
* Hiring, firing and grade changes stay in snipe-multijob, qb-management,
  jobs_creator and admin commands. When those call `SetJob`, snipe-multijob
  records the job, and neon_employment sees the change through
  `QBCore:Server:OnJobUpdate`.
* Removing a *non-active* job in snipe-multijob fires no framework event; the
  app shows the change the next time it is opened, or immediately if that
  resource calls `exports.neon_employment:RefreshPlayer(source)`.
* Both menus can switch jobs. They stay consistent because both use
  `SetJob` with the stored grade.
* Keep `Config.MaxJobs` equal to the job limit configured in snipe-multijob.

## Resignation from the app (optional, off by default)

`ServerConfig.Resignation = { Enabled = false, Jobs = {}, BlockBoss = true, RequireOffDuty = true }`.

* Only jobs listed in `Jobs` (or `['*'] = true`) can be resigned from.
* The server checks membership, boss grade and duty, then calls the
  membership provider: snipe-multijob `RemoveJob(source, citizenid, job)`
  (its documented export), or qbx_core `RemovePlayerFromJob`. If the job was
  the primary job on QBCore, the character becomes `unemployed`, grade 0.
* The result is verified by re-reading the memberships. It is audited as
  `resign` / `resign_denied`.
* It never bypasses employment restrictions: hiring is still done only by
  employers.
* snipe-multijob's `RemoveJob` behaviour is escrowed. Test resignation on
  staging before enabling it.

## jobs_creator

* Jobs created in jobs_creator are injected into qb-core and are read through
  `exports['qb-core']:GetShared('Jobs', name)`, so salary edits from its boss
  menu apply to the next neon paycheck automatically.
* `DEFAULT_DUTY_STATUS = true` (integrations/sv_integrations.lua) puts players
  on duty at join. Combined with qb-core `ForceJobDefaultDutyAtLogin = true`,
  this decides login duty. If you want `ServerConfig.Duty.LoginPolicy = 'off'`
  or `'restore'` to be reliable, set `DEFAULT_DUTY_STATUS = nil` (use the
  qb-core default) and review `ForceJobDefaultDutyAtLogin`.
* jobs_creator duty markers still work. Duty sessions and payroll follow them,
  but the app's clock-in restrictions do not apply to them.

## Duty changed by other resources

`QBCore:ToggleDuty` (qb-core), jobs_creator markers, snipe-multijob's duty
button and nn police/EMS timeclocks can all change duty. neon_employment:
* tracks sessions and pays based on the real framework duty state,
* enforces restrictions only on its own clock-in path,
* requires `MinActiveDutySeconds` of continuous duty before a paycheck counts
  as on-duty (blocks toggling duty just before payday).

If you need restrictions enforced everywhere, disable the other duty toggles
or route them through `exports.neon_employment:ClockIn(source, job)`.

## nn_policejob / nn_ambulancejob

Both run their own timeclock and weekly payroll. `ExcludedJobs` defaults to
`police` and `ambulance`, so neon_employment never pays them on-duty salary.
If your department job names differ, update `ExcludedJobs`.

## Society funding

`ServerConfig.Payroll.Funding = 'society'` (or per job in `JobFunding`) takes
on-duty pay from the job's society account. Adapters:

| Adapter | Calls | Status |
|---|---|---|
| `qb-management` | `exports['qb-management']:RemoveMoney(job, amount)` -> bool, `AddMoney(job, amount)` for refunds | verified in installed qb-management 2.1.0 (its own `management_funds`) |
| `dc_banking` | `exports.dc_banking:RemoveSocietyMoney(job, amount, reason)`, `AddSocietyMoney(...)` | **signature unverified** (escrowed, undocumented). Test before use. |
| `custom` | `ServerConfig.Payroll.CustomSociety.remove/add` | your code |

The society is charged only after the idempotency check, and refunded if the
player credit fails.

## LB Phone

* Registered with `exports['lb-phone']:AddCustomApp` (identifier
  `neon-employment`, default app, free). Re-registered when lb-phone restarts;
  removed automatically when neon_employment stops.
* Initial data: the UI calls `fetchNui('getDashboard')` after LB Phone's
  `componentsLoaded`. Live data: `SendCustomAppMessage(id, { action = 'dashboard', data })`.
* Notifications: `exports['lb-phone']:SendNotification(source, { app = 'neon-employment', ... })`.
* Theme: follows the phone (`data-theme` on the iframe body and `settingsUpdated` messages).

## Migrating to QBox later

Set `Config.Framework = 'auto'` (or `'qbx'`). The QBox adapter
(`bridge/server/qbx.lua`) uses `GetPlayer`, `PlayerData.jobs`,
`SetPlayerPrimaryJob`, `SetJobDuty`, `AddMoney`, `GetJob/GetJobs` and the
documented events. It was written against the qbx_core documentation and has
**not** been run on this server; test it on a staging server. qbx_core's
paycheck cannot be verified automatically: disable it in qbx_core, then set
`ServerConfig.Payroll.QbxFrameworkPaycheckDisabledAck = true`.
