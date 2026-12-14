# neon_employment: developer and AI handoff

Read this first before changing anything. It explains what the resource is, how it
is built, the rules the owner set, what is verified, what is not, and what is
still to do.

- Resource: `resources/[neon]/neon_employment`, version 1.2.0
- Product: "Employment", subtitle "Los Santos Labor Office", developer Tanvir Anjum Neon
- What it is: an LB Phone custom app for multijob, duty and payroll, with a Lua
  backend, a React/TypeScript/Vite UI and SQL migrations. No escrow.
- Last updated: 2026-12-12 (see CHANGELOG "Unreleased": observe estimate,
  job interval fix, clock-in revert detection; tests 1152/0, UI rebuilt)

---

## 1. Owner rules (do not break these)

1. Do not modify other resources. Framework or third-party changes are delivered
   as separate patch files for approval, never applied automatically. Example:
   `docs/patches/01-qb-core-paycheck-toggle.patch`.
2. Never read, log or expose credentials, database passwords, license keys or
   webhook secrets. `server.cfg` contains secrets: read it only with filtered
   searches (for example only `ensure` lines).
3. No destructive SQL. Migrations are additive only (`CREATE TABLE IF NOT EXISTS`,
   `ADD COLUMN/INDEX`). Never run SQL on the production server without approval.
4. Never trust the client for money, salary, grade, timestamps, citizen ID or
   permissions. The only client input is a job name, validated against real
   memberships.
5. No network event or callback may issue money, grades, jobs or paychecks.
6. Only one payroll engine may pay a player. neon payroll stays `disabled` until
   the owner activates it on purpose.
7. No busy loops, no SQL every second and no per-second network events. The
   countdown runs locally in the UI.
8. The installed resource versions are the final authority, not documentation
   or memory.
9. Do not claim something works unless it was tested. Say what is unverified.
10. Do not deploy to production automatically. Do not issue test money to real
    players.

---

## 2. Server facts (verified from installed files, 2026-12-11)

| Item | Fact |
|---|---|
| Framework | **qb-core 1.3.0 (QBCore)**. There is NO `qbx_core` and NO `qbx:max_jobs_per_player` convar. |
| Membership | **snipe-multijob 1.3.5**. Table `snipe_multijob` (`identifier` = citizenid, `job`, `grade`). Core logic is escrowed (`server/encrypted/*`). The documented export is `RemoveJob(source, identifier, job)`. The job limit lives in escrowed code. |
| Phone | **lb-phone 2.8.1**. Client exports: `AddCustomApp`, `RemoveCustomApp`, `SendCustomAppMessage`. Server export: `SendNotification`. In the app iframe LB Phone injects `fetchNui`, `settings`, `components`, `resourceName` and `data-theme`, and posts `componentsLoaded`. |
| Database | MariaDB 10.4.32 (XAMPP), oxmysql 2.14.1, ox_lib. |
| Boss menu | qb-management 2.1.0 (`sv_boss.lua`). Hire = `SetJob(job, 0)`, promote = `SetJob(job, grade)`, fire = `SetJob('unemployed', '0')`. Offline fire = direct `UPDATE players`. |
| Jobs | qb-core jobs + jobs_creator 8.16.11 (mostly escrowed; injects jobs; `DEFAULT_DUTY_STATUS = true`). |
| Banking | dc_banking 1.0.0 (escrowed). It `provide`s qb-management and qb-banking; society export signatures are undocumented. |
| Payroll systems already running | qb-core `PaycheckInterval` (10 min since 2026-12-12, owner-approved; was 50); nn_policejob and nn_ambulancejob (weekly, supervisor-run); aty_restaurant (every 30 min while on duty); dc_shops (on clock-out). |
| Other job scripts | jg-mechanic 1.9.0, nn_dispatch, jim-jobgarage, ak47_target, ox_inventory. |
| server.cfg | `[neon]` is NOT ensured by a group line. The owner added `ensure neon_employment` manually. |

---

## 3. Architecture

```
client/app.lua      LB Phone registration (AddCustomApp), onOpen/onClose, SendAppMessage
client/main.lua     NUI callbacks -> ox_lib server callbacks (thin relay, no logic)
config/config.lua   shared config (sent to clients; nothing sensitive)
config/server.lua   server-only config (payroll, duty, restrictions, resignation...)
bridge/server/      framework adapters: init.lua (stubs), qb.lua (used here), qbx.lua (UNTESTED)
server/db.lua       oxmysql wrapper, install/migrations (schema v2), meta table
server/audit.lua    sanitised audit log (blocks secret-like keys)
server/state.lua    per-player state (src, cid, session, cycle, locks)
server/membership.lua  job list from bridge memberships (never its own table)
server/sessions.lua duty sessions (follow real framework duty, from any resource)
server/restrictions.lua clock-in rules (locations, radius, minGrade, alive, cuffs, custom validator)
server/duty.lua     clock in/out, switch, set active, resign (verified + rollback)
server/payroll.lua  payroll engine (modes, plan, 12-step settle, scheduler, observe)
server/cycles.lua   pay cycle persistence (pause/resume/adopt/complete)
server/ledger.lua   paycheck ledger with conditional status transitions
server/society.lua  society adapters (qb-management verified, dc_banking unverified, custom)
server/conflicts.lua payroll conflict detection (blocks managed mode)
server/summary.lua  daily earnings summary (recomputed, never incremented)
server/stats.lua    dashboard statistics from the summary table
server/sync.lua     dashboard payload, debounced pushes, notifications
server/callbacks.lua client API (rate-limited, validated)
server/exports.lua  server exports (docs/EXPORTS.md)
server/commands.lua /employment admin commands (ACE neon_employment.admin)
server/main.lua     startup, framework events, load/unload, restart recovery
web/                React + TS + Vite UI (src/), built to web/dist (committed)
sql/                install.sql (v2), upgrade_v2.sql (manual), uninstall.sql (manual only)
tests/payroll/      fengari (Lua 5.3 in Node) payroll tests with in-memory storage
docs/               INSTALLATION, INTEGRATION, SECURITY, TESTING, EXPORTS, AUDIT, ...
```

### Data flow
- **Open app:** LB Phone loads `web/dist/index.html` in its iframe. The UI calls
  `fetchNui('getDashboard')`, which goes client/main.lua → server callback →
  `Sync.BuildDashboard`.
- **Live updates:** server events (job, duty, paycheck) → `Sync.Push(src)`. It is
  debounced 300 ms and sent only while `st.appOpen`; otherwise `st.dirty = true`.
  Client: `neon_employment:client:update` → `SendCustomAppMessage` → UI `onPush('dashboard')`.
- **Reopen:** `onOpen` (client/app.lua) calls the server callback `appState(true)`;
  the server pushes if dirty. It also sends a `reload` message so the UI re-fetches.

### Payroll (summary; full rules are in the code comments of payroll.lua and cycles.lua)
- Modes: `disabled` (the default; issues nothing), `observe` (records qb-core
  paychecks only) and `managed` (neon pays). Managed pays only when there are no
  blocking conflicts AND an admin ran `/employment activate confirm`.
- Cycle: 420 s. It counts only online, active time. It is paused on logout,
  disconnect, character switch, resource stop or suspension, and resumes with at
  least 60 s left. Paused cycles older than 24 h are abandoned. No catch-up and
  no offline pay.
- Ledger: reserved → paying → settled / failed / unknown (plus skipped). Money
  moves only after `paying` is confirmed. `unknown` rows are never re-paid
  automatically; admins resolve them.
- Duplicate protection: a cycle pre-check, UNIQUE(idem_key) and UNIQUE(citizenid, cycle_id).

---

## 4. How to build and test

| Check | Command |
|---|---|
| UI build (runs `tsc` + vite) | `cd web && npm ci && npm run build`, then delete `web/node_modules` |
| Browser preview with mock data | `cd web && npm run dev` (the mock is compiled out of production builds) |
| Payroll logic tests | `cd tests/payroll && npm i && node run.js ../..`; expected `1152 checks passed, 0 failed, 45 scenarios` |
| Lua syntax | any Lua 5.4 parser (luaparse was used); 35 files must parse |

Windows/PowerShell note: paths contain `[ ]`, so use `-LiteralPath`.

---

## 5. Status

### Done and verified (by test or build)
- Payroll engine v2 + schema v2: 45 scenario tests pass (duplicates, reconnects,
  restarts, DB failures, society funds, identity change, AFK, prorated, caps,
  conflicts, observe mode). 7 deliberate code breakages were all caught by the tests.
- UI builds; the type check passes; the production bundle contains no mock code.
- In game (owner-tested 2026-12-11): the UI shows correctly inside LB Phone.

### Fixed on 2026-12-11 after in-game testing (verify again in game)
1. Full-screen black page / "couldn't load employment" over the game:
   `ui_page` was REMOVED from fxmanifest.lua (LB Phone loads the page itself from
   `files`). The page is also hidden unless rendered (`body.app`). Do not add
   `ui_page` back. The owner confirmed afterwards that the UI works without it.
2. No updates after closing and reopening the app: `onOpen` now calls
   `appState(true)` and sends `reload`.
3. Black app inside the phone after several reopens: the UI always renders
   within 1.5 s, and an error boundary shows a retry screen instead of a blank page.

### Not verified (needs a live server or a staging DB)
- SQL install/upgrade against the real MariaDB (never executed by an AI).
- Managed payroll in game (requires patch 01 + approvals; see below).
- The QBox adapter (qbx_core is not installed). Do NOT claim QBox support.
- The dc_banking society adapter (undocumented, escrowed exports).

### Known issues and risks
- **Fired player may keep the membership:** qb-management fires with
  `SetJob('unemployed')`. Whether snipe-multijob deletes the old `snipe_multijob`
  row is in escrowed code. If it stays, the player can switch back to the job
  (via the snipe menu or this app). Owner decision needed; consider the
  documented snipe `RemoveJob`, or a check on the qb-management fire event as a hint.
- jobs_creator boss menu events are escrowed: hire/fire refresh relies on the
  framework `OnJobUpdate` event plus re-reading memberships on app open.
- `QBCore:ToggleDuty` and other duty toggles bypass this app's clock-in
  restrictions (by design of those resources; payroll still follows real duty).
- Phone clock-in vs job scripts (2026-12-12): nn_ambulancejob `DutyAtPointOnly`
  set to false (owner-approved) so phone duty sticks. aty_restaurant uses its own
  escrowed terminal clock-in with no export; the phone cannot clock into it.
  nn_policejob duty follow is per department in its in-game Department Creator.
- The server keeps a file cache at `[files]/cache/files/neon_employment`; clear
  it if clients keep old UI files.

### Owner approvals still required
1. Apply qb-core patch 01 (disables qb-core paycheck via convar) before managed payroll.
2. Review aty_restaurant and dc_shops (set `jobs` + `reviewed = true` in
   `KnownPayrollSystems`) before managed payroll.
3. Run `/employment activate confirm` only after 1 and 2.
4. Decide the fired-player membership question above.

---

## 6. Pending work (requested by the owner, not done yet)

Ordered by priority:
1. **Docs cleanup:** write `docs/PAYROLL.md`; fix stale names in INTEGRATION,
   SECURITY, TESTING and TROUBLESHOOTING (old: Engine 'neon', IntervalMinutes,
   JobFunding, MinActiveDutySeconds, `/employment unknown`; new: `Mode`,
   `IntervalSeconds`, `JobOverrides`, `Salary.MinDutySeconds`, `/employment ledger`).
2. **Integration:**
   - Internal server-only events `neon_employment:server:*`: employmentAdded,
     employmentRemoved, gradeUpdated, primaryJobSwitched, clockedIn, clockedOut,
     paycheckSettled, paycheckFailed. Use `TriggerEvent`, never net events.
     Detect membership changes by diffing a per-player snapshot on job events and on app open.
   - Export API: GetPlayerJobs, GetActiveEmployment, GetDutyStatus,
     GetNextPaycheck, GetEarnings(cid, period), GetPaycheckHistory(cid, filters),
     GetDutyHours(cid, job), CanClockIn, ClockIn, ClockOut, GetPayrollStatus.
     Mutation exports need a documented trusted-resource list.
   - Refresh the target player on qb-management hire/fire/promote (listen to its
     net events as hints only; always re-read state).
   - Admin subcommands: sessions, history, compat, debug on/off (audited).
   - `docs/COMPATIBILITY.md` matrix (resource, version, status, APIs, conflicts,
     required changes, tested?).
3. **Optional modules (all behind config switches; keep the dashboard unchanged):**
   job favorites (new table), Discord logging (webhooks from server-only convars,
   never in files sent to clients), notifications (paycheck reminder, hired,
   promoted, fired), feature flags, branding colours, startup config validation
   (invalid financial config fails safe).
4. **Release:** README, INSTALLATION, CONFIGURATION, API, COMPATIBILITY,
   SECURITY, TESTING, TROUBLESHOOTING, CHANGELOG (1.3.0), UPGRADE, ROLLBACK,
   third-party licences (React MIT, Inter OFL 1.1); a clean ZIP without
   node_modules; a final report.

---

## 7. Conventions
- Lua 5.4 (`lua54 'yes'`), globals per module (`Payroll`, `Sync`, ...), load order in fxmanifest.lua.
- All DB access goes through `DB.*` (pcall-wrapped, parameterised). Never concatenate SQL.
- All user-facing text goes through `locales/en.lua` (`L('key')`) and UI `i18n.ts` (`t('key')`).
- Money is integers only. Re-read framework state before acting (exports return copies).
- Audit every admin action and every payroll decision with `Audit.Log`.
- After UI changes: rebuild `web/dist` and delete `web/node_modules`.
- Update this file when you finish a task.
