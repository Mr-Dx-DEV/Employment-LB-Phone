<div align="center">

<img src="docs/images/banner.png" alt="Employment: free FiveM LB Phone app for multijob, duty and payroll on QBCore and QBox" width="100%">

# Employment: free LB Phone multijob, duty and payroll app for FiveM

**Your players see every job, clock in and out, and track every paycheck from their phone.**<br>
A free, open-source LB Phone app for **QBCore** and **QBox** servers.

[![FiveM](https://img.shields.io/badge/FiveM-resource-F40552?style=for-the-badge&logo=fivem&logoColor=white)](#-installation)
[![LB Phone](https://img.shields.io/badge/LB%20Phone-custom%20app-111111?style=for-the-badge)](#-requirements)
[![QBCore](https://img.shields.io/badge/QBCore-supported-2ea44f?style=for-the-badge)](#-requirements)
[![QBox](https://img.shields.io/badge/QBox-supported-2ea44f?style=for-the-badge)](#-requirements)
<br>
[![Version](https://img.shields.io/badge/version-1.3.0-60D89D?style=flat-square)](CHANGELOG.md)
[![License: MIT](https://img.shields.io/badge/license-MIT-blue?style=flat-square)](LICENSE)
[![Price](https://img.shields.io/badge/price-free-F3BC5C?style=flat-square)](#-installation)
[![No escrow](https://img.shields.io/badge/escrow-none-lightgrey?style=flat-square)](#-why-employment)

[**Download**](../../releases/latest) ·
[**Installation**](#-installation) ·
[**Features**](#-features) ·
[**Screenshots**](#-screenshots) ·
[**Docs**](#-documentation) ·
[**Report a bug**](../../issues)

</div>

---

## ✨ Why Employment?

Most multijob scripts give players a menu. **Employment** gives them a native
phone app inside LB Phone. It looks like a real app and is safe for your
server's economy.

- 📱 **A real phone app.** It runs inside LB Phone, follows the phone's dark
  and light theme and ships its own font, with no CDN.
- 💼 **Multijob that uses what you already have.** It reads snipe-multijob on
  QBCore and the native `PlayerData.jobs` on QBox. No second membership table.
- ⏱️ **Safe duty switching.** Clock out, switch, clock in and verify. If a step
  fails, it rolls back.
- 💵 **A payroll engine that is hard to exploit.** The server decides every
  payment, so the client never sends money, grades or timestamps. Payments are
  idempotent and survive a crash.
- 🛡️ **Safe by default.** It starts in **observe mode** and pays nothing until
  you switch it on, so it never double-pays next to your current payroll.
- 🔓 **Free and fully editable.** No escrow, no license keys, MIT licensed.

<div align="center">
<img src="docs/images/in-game.jpg" alt="Employment app open on LB Phone in-game on a FiveM QBCore server" width="100%">
</div>

## 📸 Screenshots

<div align="center">

| Dashboard | Job details | Earnings | Paycheck history |
|:---:|:---:|:---:|:---:|
| <img src="docs/images/dashboard.png" alt="Employment dashboard with duty status, paycheck countdown and job list" width="210"> | <img src="docs/images/job-sheet.png" alt="Job detail sheet with salary, time on duty and clock-in eligibility" width="210"> | <img src="docs/images/earnings.png" alt="Earnings screen with today, week, month and on-duty or off-duty split" width="210"> | <img src="docs/images/history.png" alt="Paycheck history with status and date filters" width="210"> |
| Duty status, live payday countdown, 7-day chart | Salary, total earned, eligibility, clock in/out | Date filters, on/off-duty split, earnings by job | Paged list, filter by status and date |

</div>

## 🚀 Features

### 📱 Phone app (LB Phone)
- **Dashboard:** a 10-slot job capacity bar, a duty status card with an
  animated paycheck countdown ring, salary and pay interval, one-tap clock in
  or out, and an earnings summary with a 7-day chart.
- **Earnings:** today, yesterday, this week, last week, this month and all
  time, an on-duty/off-duty split, earnings by job and recent paychecks.
- **Paycheck history:** grouped by day and filterable by status (paid,
  failed, pending) and date.
- **Job detail sheet:** grade, salary, total earned, time on duty, live
  clock-in eligibility checked by the server, and optional resignation.
- Toasts, confirmation dialogs, loading skeletons, and empty and error states.
- Installed by default and free in the App Store. Built with React,
  TypeScript and Vite.

### 💼 Multijob and duty
- Up to 10 jobs per character, read from your framework's membership
  source.
- One active on-duty job at a time, with a verified switch and rollback on
  failure.
- Cooldowns, per-player locks and optional clock-in restrictions: location,
  grade, alive, not cuffed, or your own export.
- Duty session tracking, total time per job, a login duty policy, clock-out on
  disconnect, and recovery after a restart or crash.
- Players **cannot** hire or promote themselves.

### 💵 Payroll
- **Observe mode** (default) records the framework's own paychecks and shows
  them in the app.
- **Managed mode** is a full payroll engine: a configurable interval, an
  off-duty salary (default $200), the grade salary on duty, rules per job,
  government or society funding, an AFK rule and notifications.
- It detects a running framework payroll and refuses to pay alongside it.
- Statistics come from settled transactions only, in a reporting timezone you
  set.

### 🛡️ Security
- The client never sends money, grades, IDs or timestamps.
- Rate limits and an audit log. Secret-looking keys are
  stripped from it.
- Additive SQL migrations only. See [docs/SECURITY.md](docs/SECURITY.md).

## 📋 Requirements

| Dependency | Required | Notes |
|---|:---:|---|
| [qb-core](https://github.com/qbcore-framework/qb-core) **or** [qbx_core](https://github.com/Qbox-project/qbx_core) | ✅ | Tested on qb-core 1.3.0. QBox support is written against the documented API. |
| [lb-phone](https://lbscripts.com) | ✅ | Tested on 2.8.1 |
| [ox_lib](https://github.com/overextended/ox_lib) | ✅ | |
| [oxmysql](https://github.com/overextended/oxmysql) | ✅ | |
| OneSync | ✅ | Used for server-side position and health checks |
| snipe-multijob | ⭐ Recommended on QBCore | Without it, only the primary job is shown |

## 📦 Installation

1. **Download** the latest release from [Releases](../../releases/latest),
   or clone the repo into a folder named `neon_employment`:
   ```bash
   git clone https://github.com/Mr-Dx-DEV/Employment-LB-Phone.git neon_employment
   ```
2. Put the `neon_employment` folder in your `resources` folder.

   > [!WARNING]
   > The folder **must** be named `neon_employment`. Exports, ACE permissions
   > and `ensure` use this name. If you used **Code → Download ZIP**, rename
   > `Employment-LB-Phone-main` to `neon_employment`.
3. Add it to `server.cfg` **after** your framework, ox_lib, oxmysql and
   lb-phone:
   ```cfg
   ensure neon_employment
   add_ace group.admin neon_employment.admin allow
   ```
4. Start the server. The database tables are created automatically
   (`CREATE TABLE IF NOT EXISTS`), or you can import `sql/install.sql` yourself.
5. Look for this line in the console:
   ```
   [neon_employment] started: framework=qb, membership=snipe-multijob, payroll=observe
   ```
6. Open the phone. The **Employment** app is already installed.

> [!NOTE]
> The compiled UI (`web/dist`) is included, so you do **not** need Node.js
> unless you want to change the UI. See
> [docs/INSTALLATION.md](docs/INSTALLATION.md#rebuilding-the-ui-only-if-you-change-websrc).

> [!IMPORTANT]
> Employment ships in **observe mode** and pays nothing on its own. To make it
> your payroll engine, follow
> [Activating the payroll engine](docs/INTEGRATION.md#activating-the-payroll-engine).

## ⚙️ Configuration

| File | What you set there |
|---|---|
| `config/config.lua` | Framework (`auto`, `qb`, `qbx`), max jobs, hidden jobs, job icons, app name, currency |
| `config/server.lua` | Duty rules, clock-in restrictions, payroll mode, interval and salaries, society funding, reporting timezone, admin ACE |
| `config/examples/` | Ready-made variants (neon payroll engine, restrictions and society) |

## 📚 Documentation

| Document | Contents |
|---|---|
| [INSTALLATION.md](docs/INSTALLATION.md) | Requirements, install, configuration, UI build |
| [INTEGRATION.md](docs/INTEGRATION.md) | Payroll activation, snipe-multijob, jobs_creator, police/EMS, society, LB Phone, QBox |
| [PAYROLL.md](docs/PAYROLL.md) | Payroll modes, activation, pay rules, records |
| [EXPORTS.md](docs/EXPORTS.md) | Server exports, admin commands, server events |
| [SECURITY.md](docs/SECURITY.md) | Security model |
| [TESTING.md](docs/TESTING.md) | Test checklist |
| [TROUBLESHOOTING.md](docs/TROUBLESHOOTING.md) | Common problems |
| [UPGRADE_ROLLBACK.md](docs/UPGRADE_ROLLBACK.md) | Upgrade, disable, rollback, removal |
| [CHANGELOG.md](CHANGELOG.md) | Version history |

## 🧩 For developers

Other resources can read and control duty through server exports:

```lua
local employment = exports.neon_employment:GetEmployment(source)
local ok, message = exports.neon_employment:ClockIn(source, 'police')
exports.neon_employment:ClockOut(source)
```

They can also listen to server events for duty, paychecks and job changes:

```lua
AddEventHandler('neon_employment:server:clockedIn', function(data)
    print(data.citizenid, data.job)
end)
```

See [docs/EXPORTS.md](docs/EXPORTS.md) for the full list.

<details>
<summary><b>Project layout</b></summary>

```
neon_employment/
  fxmanifest.lua
  config/            config.lua (shared), server.lua (server only), examples/
  shared/            utils (locale, formatting, validation)
  locales/           en.lua (server + UI strings)
  bridge/server/     init.lua (interface), qb.lua, qbx.lua
  server/            db, audit, time, state, membership, sessions,
                     restrictions, stats, payroll, duty, sync,
                     callbacks, exports, commands, main
  client/            app.lua (LB Phone registration), main.lua (NUI relay)
  sql/               install.sql, uninstall.sql (manual, destructive)
  web/               React + TypeScript + Vite source, dist/ = compiled UI
  tests/             payroll test suite
  docs/              documentation, patches/, images/
```
</details>

## ❓ FAQ

<details>
<summary><b>Will it pay players twice next to my current payroll?</b></summary>

No. It starts in observe mode and pays nothing. In managed mode it detects the
framework's paycheck and suspends itself instead of paying twice.
</details>

<details>
<summary><b>Does it work without snipe-multijob?</b></summary>

Yes. On QBCore without snipe-multijob the app shows the character's primary
job. On QBox it uses the built-in multijob.
</details>

<details>
<summary><b>Can I change the app name, icons or currency?</b></summary>

Yes. Everything is in `config/config.lua`, and the full UI source is in
`web/src`.
</details>

<details>
<summary><b>Is it really free?</b></summary>

Yes. It is free and open source under the MIT license, with no escrow and no license
key.
</details>

## 🤝 Contributing

Bug reports, ideas and pull requests are welcome. Please open an
[issue](../../issues) first for bigger changes.

If Employment helps your server, **give the repo a ⭐**. It helps other server
owners find it.

## 📄 License

Released under the [MIT License](LICENSE). You may use, change and share it,
including on commercial servers, as long as you keep the copyright notice.
React and the Inter font have their own licenses, see
[THIRD-PARTY-NOTICES.md](THIRD-PARTY-NOTICES.md).

<div align="center">

Made by **Tanvir Anjum Neon**

<sub>Keywords: FiveM multijob script, LB Phone app, QBCore job app, QBox multijob, FiveM payroll script, FiveM duty system, clock in clock out, paycheck, FiveM phone app, free FiveM script</sub>

</div>
