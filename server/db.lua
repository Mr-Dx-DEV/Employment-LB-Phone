--[[
    Database access and versioned, non-destructive migrations.

    All queries are parameterised; every call is wrapped so a database failure
    returns (nil, err) instead of throwing inside game logic.

    Schema versions (neon_employment_meta.schema_version):
      1  initial release (1.0.x / 1.1.x)
      2  payroll engine v2: cycle ids, reconciliation columns, payroll state,
         daily earnings summary, audit actor, session status (1.2.0)

    Migration rules (enforced in code):
      * install.sql: CREATE TABLE IF NOT EXISTS / INSERT ... ON DUPLICATE only.
      * upgrades: ALTER TABLE <own table> ADD COLUMN / ADD [UNIQUE] INDEX only,
        each guarded by an information_schema check, plus explicit data
        back-fills. Nothing is ever dropped, renamed, retyped or deleted.
]]

DB = { ready = false, healthy = true, version = 0 }

local SCHEMA_VERSION = 2

local function wrap(fn, sql, params)
    local ok, res = pcall(fn, sql, params or {})
    if not ok then
        DB.healthy = false
        Utils.Error(('database error: %s'):format(res))
        return nil, res
    end
    DB.healthy = true
    return res
end

function DB.query(sql, params) return wrap(MySQL.query.await, sql, params) end
function DB.single(sql, params) return wrap(MySQL.single.await, sql, params) end
function DB.scalar(sql, params) return wrap(MySQL.scalar.await, sql, params) end
function DB.insert(sql, params) return wrap(MySQL.insert.await, sql, params) end
function DB.update(sql, params) return wrap(MySQL.update.await, sql, params) end

---Run several statements atomically. queries = { { sql, params }, ... }
---@return boolean committed, any err
function DB.transaction(queries)
    local ok, res = pcall(MySQL.transaction.await, queries)
    if not ok then
        DB.healthy = false
        Utils.Error(('database transaction error: %s'):format(res))
        return false, res
    end
    DB.healthy = true
    return res == true, res ~= true and 'rollback' or nil
end

---Lightweight health probe (used before resuming work after an outage).
function DB.Ping()
    local v = DB.scalar('SELECT 1')
    return v ~= nil
end

---------------------------------------------------------------------------
-- install.sql
---------------------------------------------------------------------------
local function statements(file)
    local cleaned = {}
    for line in file:gmatch('[^\r\n]+') do
        if not line:match('^%s*%-%-') then cleaned[#cleaned + 1] = line end
    end
    local out = {}
    for stmt in table.concat(cleaned, '\n'):gmatch('([^;]+);') do
        if stmt:match('%S') then out[#out + 1] = stmt end
    end
    return out
end

local function runInstall()
    local file = LoadResourceFile(GetCurrentResourceName(), 'sql/install.sql')
    if not file then
        Utils.Error('sql/install.sql is missing; cannot migrate.')
        return false
    end
    for _, stmt in ipairs(statements(file)) do
        local upper = stmt:upper():gsub('%s+', ' '):gsub('^ ', '')
        local allowed = upper:find('^CREATE TABLE IF NOT EXISTS ')
            or upper:find('^INSERT INTO `NEON_EMPLOYMENT_META`')
        if not allowed or upper:find('DROP ') or upper:find('TRUNCATE') or upper:find('DELETE ') or upper:find('ALTER ') then
            Utils.Error('refusing to run a non-additive statement from install.sql')
            return false
        end
        local _, err = DB.query(stmt)
        if err then return false end
    end
    return true
end

---------------------------------------------------------------------------
-- Guarded additive ALTERs
---------------------------------------------------------------------------
local function columnExists(tbl, col)
    local n = DB.scalar([[
        SELECT COUNT(*) FROM information_schema.COLUMNS
        WHERE TABLE_SCHEMA = DATABASE() AND TABLE_NAME = ? AND COLUMN_NAME = ?
    ]], { tbl, col })
    return n and tonumber(n) > 0, n == nil
end

local function indexExists(tbl, idx)
    local n = DB.scalar([[
        SELECT COUNT(*) FROM information_schema.STATISTICS
        WHERE TABLE_SCHEMA = DATABASE() AND TABLE_NAME = ? AND INDEX_NAME = ?
    ]], { tbl, idx })
    return n and tonumber(n) > 0, n == nil
end

local function safeAlter(sql)
    -- Only additive ALTERs on this resource's own tables.
    local upper = sql:upper():gsub('%s+', ' ')
    if not upper:find('^ALTER TABLE `NEON_EMPLOYMENT_[A-Z_]+` ADD ')
        or upper:find('DROP') or upper:find('MODIFY') or upper:find('CHANGE ') or upper:find('RENAME') then
        Utils.Error(('refusing migration statement: %s'):format(sql))
        return false
    end
    local _, err = DB.query(sql)
    return err == nil
end

local function addColumn(tbl, col, ddl)
    local exists, failed = columnExists(tbl, col)
    if failed then return false end
    if exists then return true end
    Utils.Info(('migration: adding %s.%s'):format(tbl, col))
    return safeAlter(('ALTER TABLE `%s` ADD COLUMN `%s` %s'):format(tbl, col, ddl))
end

local function addIndex(tbl, idx, ddl)
    local exists, failed = indexExists(tbl, idx)
    if failed then return false end
    if exists then return true end
    Utils.Info(('migration: adding index %s.%s'):format(tbl, idx))
    return safeAlter(('ALTER TABLE `%s` ADD %s'):format(tbl, ddl))
end

---------------------------------------------------------------------------
-- Versioned migrations (index = target version)
---------------------------------------------------------------------------
local migrations = {}

migrations[2] = function()
    local P, S, A = 'neon_employment_paychecks', 'neon_employment_sessions', 'neon_employment_audit'
    local steps = {
        function() return addColumn(P, 'cycle_id', 'VARCHAR(40) NULL AFTER `citizenid`') end,
        function() return addColumn(P, 'failure_reason', 'VARCHAR(64) NULL AFTER `status`') end,
        function() return addColumn(P, 'duty_seconds', 'INT UNSIGNED NULL AFTER `failure_reason`') end,
        function() return addColumn(P, 'society_debited', 'TINYINT(1) NOT NULL DEFAULT 0 AFTER `duty_seconds`') end,
        function() return addColumn(P, 'society_refunded', 'TINYINT(1) NOT NULL DEFAULT 0 AFTER `society_debited`') end,
        function() return addColumn(P, 'updated_at', 'INT UNSIGNED NULL AFTER `settled_at`') end,
        function() return addColumn(P, 'resolved_by', 'VARCHAR(64) NULL AFTER `updated_at`') end,
        function() return addColumn(P, 'resolved_at', 'INT UNSIGNED NULL AFTER `resolved_by`') end,
        function() return addIndex(P, 'uq_cid_cycle', 'UNIQUE INDEX `uq_cid_cycle` (`citizenid`, `cycle_id`)') end,
        function() return addIndex(P, 'idx_cid_created', 'INDEX `idx_cid_created` (`citizenid`, `created_at`)') end,
        function() return addIndex(P, 'idx_settled', 'INDEX `idx_settled` (`settled_at`)') end,
        function() return addColumn(S, 'status', "VARCHAR(12) NOT NULL DEFAULT 'open' AFTER `duration`") end,
        function() return addIndex(S, 'idx_cid_job_start', 'INDEX `idx_cid_job_start` (`citizenid`, `job`, `started_at`)') end,
        function() return addIndex(S, 'idx_cid_ended', 'INDEX `idx_cid_ended` (`citizenid`, `ended_at`)') end,
        function() return addColumn(A, 'actor', 'VARCHAR(64) NULL AFTER `source`') end,
        function() return addIndex(A, 'idx_time', 'INDEX `idx_time` (`created_at`)') end,
        -- Data back-fills (idempotent, no deletes).
        function()
            local _, err = DB.update("UPDATE neon_employment_sessions SET status = 'closed' WHERE ended_at IS NOT NULL AND status = 'open'")
            return err == nil
        end,
        function()
            local _, err = DB.update("UPDATE neon_employment_paychecks SET status = 'unknown', failure_reason = 'legacy_pending' WHERE status = 'pending'")
            return err == nil
        end,
    }
    for i, step in ipairs(steps) do
        if not step() then
            Utils.Error(('migration to schema 2 failed at step %d; nothing was removed. Fix the database error and restart.'):format(i))
            return false
        end
    end
    -- Signals main.lua to rebuild the summary once the engine is up.
    DB.SetMeta('summary_rebuild_needed', '1')
    return true
end

local function migrate()
    if not runInstall() then return false end
    local current = tonumber(DB.scalar("SELECT v FROM neon_employment_meta WHERE k = 'schema_version'")) or 0
    if current == 0 then
        Utils.Error('schema_version missing after install.sql')
        return false
    end
    for target = current + 1, SCHEMA_VERSION do
        local step = migrations[target]
        if not step then
            Utils.Error(('no migration for schema %d'):format(target))
            return false
        end
        Utils.Info(('migrating database schema %d -> %d'):format(target - 1, target))
        if not step() then return false end
        local _, err = DB.update("UPDATE neon_employment_meta SET v = ? WHERE k = 'schema_version'", { tostring(target) })
        if err then return false end
        Audit.Log('schema_migrated', nil, nil, { from = target - 1, to = target }, 'system')
    end
    return true
end

---Called once at start. Returns true when the schema is usable.
function DB.Init()
    if ServerConfig.Database.AutoMigrate then
        if not migrate() then return false end
    end
    local version = tonumber(DB.scalar("SELECT v FROM neon_employment_meta WHERE k = 'schema_version'"))
    if not version then
        Utils.Error('neon_employment tables not found. Import sql/install.sql or enable AutoMigrate.')
        return false
    end
    if version < SCHEMA_VERSION then
        Utils.Error(('database schema is %d, this version needs %d. Import sql/upgrade_v2.sql or enable AutoMigrate.'):format(version, SCHEMA_VERSION))
        return false
    end
    DB.version = version
    DB.ready = true
    return true
end

function DB.GetMeta(key)
    return DB.scalar('SELECT v FROM neon_employment_meta WHERE k = ?', { key })
end

function DB.SetMeta(key, value)
    return DB.query('INSERT INTO neon_employment_meta (k, v) VALUES (?, ?) ON DUPLICATE KEY UPDATE v = VALUES(v)', { key, tostring(value) })
end

function DB.DeleteMeta(key)
    return DB.update('DELETE FROM neon_employment_meta WHERE k = ?', { key })
end
