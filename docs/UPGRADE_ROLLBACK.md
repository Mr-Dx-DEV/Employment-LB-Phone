# Upgrade and rollback

## Upgrading neon_employment

1. Back up the resource folder and the `neon_employment_*` tables.
2. Read CHANGELOG.md for config or schema changes.
3. Replace the files, keep your `config/` folder (compare with the new
   defaults for added keys).
4. Schema changes ship as new `sql/` migrations and are applied with
   `CREATE TABLE IF NOT EXISTS` / additive statements only; the version is
   kept in `neon_employment_meta.schema_version`.
5. `restart neon_employment`.

## Disabling (keep data)

1. Remove `ensure neon_employment` from `server.cfg` (or `stop neon_employment`).
2. If the payroll engine was active: set `qb_paycheck_enabled` back to `"true"`
   (or remove the line) so qb-core pays again, and restart.

Nothing else on the server depends on this resource. snipe-multijob, qb-core
jobs and duty state are untouched.

## Rolling back patch 01 (qb-core)

Remove the added line from `qb-core/config.lua` and the six added lines at
the top of `PaycheckInterval` in `qb-core/server/functions.lua`, or restore
your qb-core backup. Remove `set qb_paycheck_enabled` from `server.cfg`.

## Removing all data (destructive)

`sql/uninstall.sql` drops every `neon_employment_*` table, including paycheck
history and the audit log. Export them first if you may need them. Run it
manually; the resource never runs it.
