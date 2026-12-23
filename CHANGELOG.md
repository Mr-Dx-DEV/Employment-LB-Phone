# Changelog

## 1.3.0 - Unreleased

* Server events for other resources: clock in and out, paychecks, hired, fired,
  promoted and active job changed (docs/EXPORTS.md). No client can trigger them
  through this resource.
* Server events for staff commands and for payroll suspending itself.
* New exports `GetPayCycle` and `GetReportingDay`.
* `GetEmployment` also returns the citizen ID.
* `/employment clockout` is written to the audit log.
* `RefreshPlayer` also checks the player's jobs for changes.
* New docs/PAYROLL.md. Guides now use the current setting and command names.
* Release ZIP includes LICENSE and THIRD-PARTY-NOTICES.md
  (`scripts/package.sh`).
* No database, config or UI changes.

## 1.2.0 - 2026-12-14

* Observe mode: the payday countdown shows an estimate from server start
  (qb-core starts its paycheck timer at boot) instead of "Not known"; the
  first observed paycheck re-anchors it. The estimate rolls over by itself
  when no paycheck push arrives (player off duty).
* Job details showed neon's unused 7-min cycle; they now show the interval of
  whoever actually pays (qb-core PayCheckTimeOut in observe/disabled mode).
* Phone clock-in re-checks duty 1 s later; if a job script (duty point only,
  grade permission, suspension) undid it, the player is told instead of a
  false "Clocked in".
* Server config: qb-core PayCheckTimeOut 50 -> 10 (owner-approved),
  Observe.FallbackIntervalMinutes 50 -> 10; nn_ambulancejob
  DutyAtPointOnly -> false (owner-approved).

## 1.1.0 - 2026-12-11

Frontend rebuilt for a premium native-app look (design tokens: #101012 /
#19191B / #212124 / #2C2C30, amber #F3BC5C off duty, green #60D89D on duty).

* Dashboard: header with 10-slot capacity bar, duty status card (badge,
  title, active employment, SVG countdown ring with MM:SS, salary and pay
  interval tiles, contextual helper text, clock-in picker for multiple jobs,
  disabled "No jobs to clock into" state).
* Countdown uses server `nextPayAt`, `cycleStartedAt` and `serverNow`; ticks
  locally; shows "Processing" at zero and only reports a paycheck once the
  server confirms the outcome (`payroll.lastResult`: settled, failed,
  skipped).
* Earnings: today, this week, all time and an animated 7-day bar chart (today
  highlighted, tap tooltips, zero handling). Detail screen with today,
  yesterday, this week, last week, this month, all time, on/off-duty split,
  earnings by job, recent paychecks and date filters (today, 7 days, 30 days,
  month, all).
* Paycheck history: paged list grouped by day, with filters for status (paid,
  failed, pending/under review) and date; empty, error and retry states.
* Job detail sheet: salary, total earned, time on duty, live clock-in
  eligibility (server-evaluated restrictions), clock in/out, set active,
  optional resignation. Switching jobs asks for confirmation.
* Toasts, confirmation dialogs, loading skeletons, pending button states,
  database-unavailable banner, "job removed" handling, reload on reopen.
* Typed NUI request/response and push contracts (`web/src/types.ts`).
* Local Inter variable font (Latin subsets), no CDN.
* New icon: dark rounded square, white briefcase, green progress ring.
  SVG source plus 512 and 256 px PNGs; LB Phone uses the 512 px PNG.
* Browser preview with mock scenarios (`npm run dev`), compiled out of
  production builds by a build-time flag.

Server:
* New callbacks: `getJob`, `getEarnings`, `getHistory`, `resign`.
* Optional resignation (`ServerConfig.Resignation`, disabled by default),
  via snipe-multijob `RemoveJob` / qbx `RemovePlayerFromJob`, verified and
  audited.
* Dashboard now carries `reporting` (timezone), `payroll.cycleStartedAt`,
  `payroll.lastResult` and per-job `earned`, `paychecks`, `canResign`.
* Observe mode keeps a just-passed due time for 90 s so the app shows
  "Processing" until the framework paycheck is observed.
* `Config.JobIcons` gains restaurant and government mappings and job-type keys.
* `fxmanifest.lua` lists `web/dist/*` and `web/dist/assets/*` explicitly.

## 1.0.0 - 2026-12-11

Initial release.

* LB Phone custom app `neon-employment` (React + TypeScript + Vite).
* Framework bridge: QBCore (qb-core 1.3.0, snipe-multijob 1.3.5 membership)
  and QBox (qbx_core, written against the documented API, untested on this
  server).
* Duty management with verified switching, rollback, restrictions, sessions,
  login policy, disconnect clock-out, restart and crash recovery.
* Payroll engine with observe / neon / off modes, idempotent settlement,
  framework-paycheck detection and self-suspension, society adapters, AFK rule.
* Settled-only statistics with a configurable reporting timezone.
* Audit log, admin commands, server exports.
* Schema v1 (`sql/install.sql`).
* qb-core patch 01 (paycheck toggle), provided separately for approval.
