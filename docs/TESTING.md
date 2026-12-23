# Testing

Run these on a staging copy first. Use two characters (A, B) and an admin.
Set `IntervalSeconds` to 60 and `Salary.MinDutySeconds` to 10 while testing.

## Automated checks done during the build

* All Lua files parse (luaparse, Lua 5.3 grammar).
* `npm run build`: TypeScript strict type-check plus Vite production build pass.
* UI rendered in headless Chrome (dark and light) at phone width with mock data.

Not done (needs a running server): everything below.

## 0. Frontend (done during the build, in a browser with mock data)

Captured with headless Chrome against `npm run build:mock`, at phone size
(24 x 52 rem frame), dark and light:
- [x] All scenarios render: multiple jobs, on duty, off duty, no jobs, ten jobs, database unavailable, load failure.
- [x] Countdown reaches zero and shows "Processing". The outcome appears only after the (mock) server reports it: a failed paycheck shows an error toast and earnings stay unchanged.
- [x] Earnings detail, paycheck history (paid, failed and under-review rows), job sheet (eligible and ineligible), clock-in picker.
- [x] Production bundle contains no mock code (searched for mock markers).

In game, additionally check:
- [ ] The app fills the phone screen with no second status bar; content clears LB Phone's status bar and home indicator at your phone scale.
- [ ] Fonts load (Inter) with no network request outside `cfx-nui-neon_employment`.
- [ ] Close the phone and reopen the app: data refreshes, and the countdown is still correct.
- [ ] Tooltips on chart bars, and taps on job cards and sheets, work with the mouse cursor.

## 1. Start-up
- [ ] Console: `started: framework=qb, membership=snipe-multijob, payroll=observe`.
- [ ] Tables `neon_employment_*` exist; `neon_employment_meta.schema_version = 2`.
- [ ] `/employment status` prints framework, membership, mode, db=ok.

## 2. Phone app
- [ ] Employment app is installed by default; icon shows; opens inside LB Phone (no extra frame/status bar).
- [ ] `restart lb-phone`: app comes back. `restart neon_employment`: app disappears and comes back.
- [ ] Switch phone theme dark/light: the app follows live.
- [ ] Character with no jobs: empty state, `0 / 10 jobs`.

## 3. Membership (snipe-multijob)
- [ ] Hire A into two jobs (boss menu / `/setjob` + snipe menu). Both appear with label, grade name, level, salary.
- [ ] Fire A from a non-active job in snipe-multijob, reopen the app: job gone.
- [ ] Jobs in `Config.IgnoredJobs` never appear.

## 4. Duty
- [ ] Clock in to the active job: pill `On duty`, ring turns green, session row opened.
- [ ] Clock in to a *different* job: previous job clocked out, primary job switched (check `/job`), new job on duty, snipe-multijob still lists both.
- [ ] Set active (no clock-in): job switched, duty off.
- [ ] Clock out: duty off, session closed with `end_reason = clock_out`.
- [ ] Tap clock in rapidly: cooldown message, never two sessions (`SELECT * FROM neon_employment_sessions WHERE ended_at IS NULL`).
- [ ] `/duty` (qb-core) or a jobs_creator marker: app updates live, session opens/closes.
- [ ] Restriction `mode = 'locations'`: refused away from the workplace, allowed inside the radius.
- [ ] Dead / handcuffed (with `aliveOnly` / `notHandcuffed`): refused.
- [ ] Disconnect while on duty (`ClockOutOnDisconnect = true`): session closed `logout`/`disconnect`, duty saved off.
- [ ] `restart neon_employment` while on duty: the same session row continues (no new row).
- [ ] Kill the server while on duty, start again: session closed `recovered` at the last paycheck time.

## 5. Payroll - observe mode (default)
- [ ] Wait for qb-core's paycheck: a `framework` row with `status = settled` appears; the earnings card updates live.
- [ ] Countdown shows an estimate until the first framework paycheck of the session, then counts to the next one.
- [ ] `TriggerServerEvent('QBCore:Server:OnJobUpdate', ...)` from a client changes nothing (state re-read).

## 6. Payroll - managed mode (after patch 01)
- [ ] Without the convar: `/employment conflicts` shows a blocking `framework_paycheck` and activation is refused.
- [ ] With `set qb_paycheck_enabled "false"` and `/employment activate confirm`: `status=active`.
- [ ] Off duty: receives $200 every 7 min (bank), notification on the phone.
- [ ] On duty (after `Salary.MinDutySeconds`): receives the grade salary of the active job only.
- [ ] Police/ambulance on duty: no on-duty pay, off-duty salary only.
- [ ] Change the grade salary in jobs_creator: next paycheck uses the new amount.
- [ ] Set the convar back to `"true"` at runtime: at qb-core's next paycheck managed payroll suspends itself; `/employment resume` refuses until it is off again.
- [ ] Society funding with an empty account and `InsufficientFunds = 'skip'`: no pay, notification, audit row.
- [ ] Stop MySQL briefly: no payment, warning in console, paid on the next retry with the same `idem_key`.
- [ ] `SELECT idem_key, COUNT(*) FROM neon_employment_paychecks GROUP BY idem_key HAVING COUNT(*) > 1` returns nothing.

## 7. Statistics
- [ ] Today / week / all-time match `SUM(amount)` of settled rows.
- [ ] Change `UtcOffsetMinutes` and confirm the chart's day boundaries move.
- [ ] Statistics view: yesterday, last week, this month, on/off duty totals, paychecks, duty time, by job, recent list.

## 8. Server events
Use a small test resource with an `AddEventHandler` for each event in EXPORTS.md.
- [ ] Clock in, clock out, switch job: one `clockedIn` / `clockedOut` each, from the app and from `/duty`.
- [ ] `restart neon_employment` while on duty: no new `clockedIn`.
- [ ] Hire, promote and fire (boss menu and snipe-multijob): one matching job event each, and no `employmentRemoved` for a job the player still has.
- [ ] Observe mode paycheck: one `paycheckSettled` with `engine = 'framework'`.

## 9. Performance
- [ ] `resmon 1`: neon_employment ~0.00 ms idle on client and server.
- [ ] No network events while the app is closed and nothing changes.
