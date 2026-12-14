-- neon_employment - FULL REMOVAL (DESTRUCTIVE)
-- Deletes all paycheck history, duty sessions, state and the audit log.
-- Never executed by the resource. Back up first, run manually.

DROP TABLE IF EXISTS `neon_employment_daily_earnings`;
DROP TABLE IF EXISTS `neon_employment_payroll_state`;
DROP TABLE IF EXISTS `neon_employment_audit`;
DROP TABLE IF EXISTS `neon_employment_state`;
DROP TABLE IF EXISTS `neon_employment_sessions`;
DROP TABLE IF EXISTS `neon_employment_paychecks`;
DROP TABLE IF EXISTS `neon_employment_meta`;
