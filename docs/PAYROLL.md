# Payroll

`ServerConfig.Payroll.Mode` in `config/server.lua` decides who pays.

| Mode | Who pays | What Employment does |
|---|---|---|
| `disabled` | your framework | Issues no money and records nothing. |
| `observe` (shipped setting) | your framework | Issues no money. Records verified framework paychecks for the app. |
| `managed` | Employment | Pays every cycle, after an admin activates it and while no blocking conflict exists. |

## Enabling managed mode

1. Switch off the framework paycheck. On qb-core, follow the patch steps in
   [INTEGRATION.md](INTEGRATION.md#activating-the-payroll-engine). On QBox,
   disable it in qbx_core, then set `QbxFrameworkPaycheckDisabledAck = true`.
2. In `KnownPayrollSystems`, review every resource on your server that pays
   wages itself. List the jobs it pays in `jobs` and set `reviewed = true`.
3. Set `Mode = 'managed'` and restart.
4. Run `/employment conflicts` and fix everything marked `[BLOCKING]`.
5. Run `/employment activate confirm`.

`/employment deactivate confirm` stops it again. To go back completely, also set
`Mode = 'observe'` and switch the framework paycheck on.

## What is paid

* **On duty:** the grade salary of the active job, if the player was on duty in
  that job for at least `Salary.MinDutySeconds` of the cycle. `JobOverrides`
  changes salary, duty time or funding per job, or disables a job.
* **Off duty:** `OffDuty.Amount`, for the players in `OffDuty.Eligibility`.
* `Salary.Basis = 'prorated'` pays for the share of the cycle spent on duty.
* Nothing above `Salary.MaxAmount` is ever paid. It is skipped and audited.
* `ExcludedJobs` and the jobs in `KnownPayrollSystems` get no on-duty salary.

## Cycle lifecycle

A cycle lasts `IntervalSeconds` and counts only while the character is online
and payroll is active. Job changes and clocking in or out do not reset it.

* Logout, disconnect, resource stop and suspension pause it.
* It resumes with at least `Resume.MinRemainingSeconds` left, so reconnecting
  never pays at once.
* A cycle paused for longer than `Resume.MaxPausedHours` is dropped unpaid.

## Society funding

`Funding.Default = 'society'`, or `funding = 'society'` for one job in
`JobOverrides`, takes on-duty salary from the job's society account through
`Funding.Adapter`. `Funding.InsufficientFunds` decides what happens when the
account cannot cover it: `skip`, `offduty` or `government`.

Adapters are listed in [INTEGRATION.md](INTEGRATION.md#society-funding).

## Paycheck records

| Status | Meaning |
|---|---|
| `settled` | Paid. |
| `failed` | Not paid. |
| `skipped` | Not paid on purpose, for example no society funds. |
| `unknown` | The outcome cannot be proven, for example after a crash. Never paid again automatically. |

For `unknown`, check the player's bank history, then close the record:

```
/employment ledger unknown
/employment inspect <row>
/employment resolve <row> <paid|unpaid> [note]
```

`resolve` moves no money. If a failed row had already charged a society,
`/employment refund <row> confirm` returns that amount.

## Suspension

If a framework paycheck is seen while managed mode is active, or a new blocking
conflict appears, payroll suspends itself and stays suspended across restarts.
Fix the cause, then run `/employment resume`.
