# Installation

## Requirements

| Dependency | Tested version | Required |
|---|---|---|
| qb-core **or** qbx_core | qb-core 1.3.0 | yes (one of them) |
| snipe-multijob | 1.3.5 | recommended on QBCore (multijob source) |
| lb-phone | 2.8.1 | yes |
| ox_lib | installed | yes |
| oxmysql | installed | yes |
| OneSync | enabled | yes (server-side ped position/health for restrictions and AFK) |

## Steps

1. **Back up** your database (at least so you can drop the new tables again).
2. The resource is already at `resources/[neon]/neon_employment`. If you move
   it, keep the folder name `neon_employment`.
3. Database: either leave `ServerConfig.Database.AutoMigrate = true` (creates
   the tables on first start with `CREATE TABLE IF NOT EXISTS`), or import
   `sql/install.sql` yourself and set `AutoMigrate = false`.
4. Add to `server.cfg` **after** qb-core, ox_lib, oxmysql, lb-phone and
   snipe-multijob have been ensured (for example at the end of the file):

   ```cfg
   ensure neon_employment
   add_ace group.admin neon_employment.admin allow
   ```

   With the current `server.cfg` the right place is after `ensure [scripts]`
   (lb-phone and snipe-multijob start there).
5. Review `config/config.lua` and `config/server.lua` (see below).
6. Restart the server (or `refresh` + `ensure neon_employment`).
7. Check the console for:
   `[neon_employment] started: framework=qb, membership=snipe-multijob, payroll=observe`
8. Open the phone: the **Employment** app is installed by default.

At this point **no money is paid by neon_employment**. It runs in observe
mode next to qb-core's existing payroll. To make neon_employment the payroll
engine (7 minutes, $200 off-duty salary) follow
[INTEGRATION.md -> Activating the payroll engine](INTEGRATION.md#activating-the-payroll-engine).

## Configuration overview

`config/config.lua` (shared, visible to clients)
* `Config.Framework` - `auto`, `qb` or `qbx`
* `Config.MaxJobs` - capacity bar size (keep equal to snipe-multijob's limit)
* `Config.IgnoredJobs` - jobs hidden from the app (`unemployed`)
* `Config.JobIcons` - icon per job name or job type, or an image URL
* `Config.App` - app identifier, name, subtitle, developer, default install, price

`config/server.lua` (server only)
* `ServerConfig.Reporting` - timezone offset and first day of the week
* `ServerConfig.Duty` - cooldowns, login policy, clock-out on disconnect
* `ServerConfig.Restrictions` - per-job clock-in rules
* `ServerConfig.Payroll` - mode, interval, off-duty salary, excluded jobs,
  funding, AFK, notifications
* `ServerConfig.Admin.Ace` - permission for `/employment`

Ready-made variants are in `config/examples/`.

## Rebuilding the UI (only if you change `web/src`)

```powershell
cd resources/[neon]/neon_employment/web
npm ci
npm run build       # type-checks, then writes web/dist (what the game loads)
npm run dev         # browser preview with mock data at http://localhost:5180
npm run build:mock  # static mock preview in web/.mock-dist (never shipped)
npm run icons       # re-render public/icon.png + icon-256.png from icon.svg
```

* `web/dist` is the only UI folder the resource ships (`fxmanifest.lua`
  lists `web/dist/*` and `web/dist/assets/*`). `web/node_modules` and
  `web/.mock-dist` are not needed at runtime and can be deleted.
* Mock data exists only in `npm run dev` / `npm run build:mock` builds. The
  production build compiles the flag to `false`, so the mock module is
  removed from the bundle entirely; it also refuses to run on a `cfx-nui-`
  origin.
* Preview options: `?scenario=multiple|onduty|offduty|none|one|ten|dberror|failed|removed|loaderror`,
  `?theme=light`, `?frame=0` (no phone frame), `?view=earnings|history`,
  `?sheet=picker|<job name>`. A panel in the corner switches scenario and
  theme and can trigger a paycheck in 5 seconds.
* Fonts are bundled locally (Inter, SIL OFL 1.1). No CDN is contacted.

## Expected resmon

* Idle: ~0.00 ms client and server (no per-frame loops, no polling).
* Server: one scheduler thread that sleeps until the next due paycheck
  (max 30 s), only in managed mode.
* Work happens on events (job/duty change, paycheck, app open).
