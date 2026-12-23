# Troubleshooting

| Symptom | Cause / fix |
|---|---|
| `No supported framework found` | neon_employment started before qb-core. Put `ensure neon_employment` after `ensure qb-core` (end of `server.cfg` is fine). |
| `neon_employment tables not found` | `AutoMigrate = false` and `sql/install.sql` not imported. |
| App does not appear in the phone | lb-phone not started, or started after a long delay. `restart neon_employment`. Check F8 for `could not add the app`. |
| App shows "Your character is not loaded yet" | The character loaded before neon_employment started and adoption failed. `restart neon_employment` adopts loaded players. |
| `managed payroll is NOT active` | Run `/employment conflicts`, fix the `[BLOCKING]` entries, then `/employment activate confirm`. See PAYROLL.md. Nothing is paid until then. |
| `PAYROLL SUSPENDED: framework paycheck observed` | qb-core paid a paycheck while managed payroll was active. Disable it (convar), then `/employment resume`. |
| Countdown is slightly off | In observe mode it is an estimate until the first qb-core paycheck of this server session. |
| Jobs missing | snipe-multijob not started (only the primary job is shown), the job is in `IgnoredJobs`, or the job no longer exists in qb-core/jobs_creator. |
| "Your grade in that job no longer exists" | The stored grade was removed from the job. Fix the grade in the boss menu. |
| Players are on duty right after login | qb-core `ForceJobDefaultDutyAtLogin` and jobs_creator `DEFAULT_DUTY_STATUS`. See INTEGRATION.md. |
| Clock-in refused at the workplace | Check `coords`/`radius` in `ServerConfig.Restrictions`; OneSync must be enabled. |
| Paychecks marked `unknown` | Server crashed between payment and confirmation. Check the player's bank history, then `/employment resolve <row> <paid\|unpaid>`. |
| Statistics days look shifted | Set `ServerConfig.Reporting.UtcOffsetMinutes` (DST is not automatic). |
| Debug output | `Config.Debug = true`, `ServerConfig.Audit.Console = true`. |
