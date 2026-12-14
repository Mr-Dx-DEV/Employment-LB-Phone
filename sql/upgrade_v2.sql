-- neon_employment - manual upgrade from schema 1 to schema 2.
-- Only needed when ServerConfig.Database.AutoMigrate = false; otherwise the
-- resource performs exactly these steps itself on start.
--
-- Additive only: new tables, new nullable/defaulted columns, new indexes.
-- Nothing is dropped, renamed, retyped or deleted.
-- Syntax: MariaDB 10.0.2+ (ADD COLUMN/INDEX IF NOT EXISTS). The installed
-- server runs MariaDB 10.4.32. On MySQL 8 let the resource migrate instead
-- (it checks information_schema before every ALTER).
--
-- 1. Take a backup first:  mysqldump <db> neon_employment_paychecks neon_employment_sessions neon_employment_audit neon_employment_state neon_employment_meta > neon_employment_v1.sql
-- 2. Import sql/install.sql (creates the two new tables).
-- 3. Import this file.

ALTER TABLE `neon_employment_paychecks`
    ADD COLUMN IF NOT EXISTS `cycle_id` VARCHAR(40) NULL AFTER `citizenid`,
    ADD COLUMN IF NOT EXISTS `failure_reason` VARCHAR(64) NULL AFTER `status`,
    ADD COLUMN IF NOT EXISTS `duty_seconds` INT UNSIGNED NULL AFTER `failure_reason`,
    ADD COLUMN IF NOT EXISTS `society_debited` TINYINT(1) NOT NULL DEFAULT 0 AFTER `duty_seconds`,
    ADD COLUMN IF NOT EXISTS `society_refunded` TINYINT(1) NOT NULL DEFAULT 0 AFTER `society_debited`,
    ADD COLUMN IF NOT EXISTS `updated_at` INT UNSIGNED NULL AFTER `settled_at`,
    ADD COLUMN IF NOT EXISTS `resolved_by` VARCHAR(64) NULL AFTER `updated_at`,
    ADD COLUMN IF NOT EXISTS `resolved_at` INT UNSIGNED NULL AFTER `resolved_by`;

ALTER TABLE `neon_employment_paychecks`
    ADD UNIQUE INDEX IF NOT EXISTS `uq_cid_cycle` (`citizenid`, `cycle_id`),
    ADD INDEX IF NOT EXISTS `idx_cid_created` (`citizenid`, `created_at`),
    ADD INDEX IF NOT EXISTS `idx_settled` (`settled_at`);

ALTER TABLE `neon_employment_sessions`
    ADD COLUMN IF NOT EXISTS `status` VARCHAR(12) NOT NULL DEFAULT 'open' AFTER `duration`;

ALTER TABLE `neon_employment_sessions`
    ADD INDEX IF NOT EXISTS `idx_cid_job_start` (`citizenid`, `job`, `started_at`),
    ADD INDEX IF NOT EXISTS `idx_cid_ended` (`citizenid`, `ended_at`);

ALTER TABLE `neon_employment_audit`
    ADD COLUMN IF NOT EXISTS `actor` VARCHAR(64) NULL AFTER `source`;

ALTER TABLE `neon_employment_audit`
    ADD INDEX IF NOT EXISTS `idx_time` (`created_at`);

-- Session status for existing rows (open rows keep the default 'open').
UPDATE `neon_employment_sessions` SET `status` = 'closed' WHERE `ended_at` IS NOT NULL AND `status` = 'open';

-- schema 1 'pending' rows can never be proven paid or unpaid.
UPDATE `neon_employment_paychecks` SET `status` = 'unknown', `failure_reason` = 'legacy_pending'
    WHERE `status` = 'pending';

UPDATE `neon_employment_meta` SET `v` = '2' WHERE `k` = 'schema_version' AND `v` = '1';

-- 4. Rebuild the earnings summary from the ledger: run `employment rebuild all`
--    in the server console once the resource has started.
