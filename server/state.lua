--[[
    Runtime state per online player (keyed by server id) plus the persisted
    per-character row in neon_employment_state.

    The citizen id captured at load time is the identity of the record: every
    operation re-checks that the source still maps to the same citizen id, so a
    character switch on the same server id can never receive another
    character's paycheck or duty session.
]]

State = { players = {} }

---@class PlayerState
---@field src number
---@field cid string
---@field loadedAt number
---@field cycle table|nil payroll cycle (managed mode), see server/cycles.lua
---@field lock boolean
---@field lastAction number
---@field lastSwitch number
---@field session table|nil
---@field job table|nil

function State.Get(src)
    return State.players[src]
end

---Returns the state only if the source still belongs to the same character.
function State.GetVerified(src)
    local st = State.players[src]
    if not st then return nil end
    local cid = Bridge.GetCitizenId(src)
    if not cid or cid ~= st.cid then return nil end
    return st
end

---Create the runtime record. The payroll cycle (st.cycle) is attached
---separately by Payroll.OnLoaded / Cycles.Load.
function State.Create(src, cid)
    local now = os.time()
    local row = DB.ready and DB.single('SELECT * FROM neon_employment_state WHERE citizenid = ?', { cid }) or nil
    local job = Bridge.GetPrimaryJob(src)

    local st = {
        src = src,
        cid = cid,
        loadedAt = now,
        cycle = nil,
        lock = false,
        lastAction = 0,
        lastSwitch = 0,
        session = nil,
        job = job,
        persisted = row,
    }
    State.players[src] = st
    return st
end

function State.Remove(src)
    State.players[src] = nil
end

---Persist the login / duty-restore row (event driven, never per tick).
---Payroll cycles live in neon_employment_payroll_state (server/cycles.lua).
function State.Save(st, extra)
    if not DB.ready or not st then return end
    local job = st.job or {}
    local logoutAt = extra and extra.logoutAt or (st.persisted and tonumber(st.persisted.last_logout_at)) or 0
    MySQL.query([[
        INSERT INTO neon_employment_state (citizenid, last_job, last_grade, last_onduty, last_logout_at, updated_at)
        VALUES (?, ?, ?, ?, ?, ?)
        ON DUPLICATE KEY UPDATE last_job = VALUES(last_job), last_grade = VALUES(last_grade),
            last_onduty = VALUES(last_onduty), last_logout_at = VALUES(last_logout_at), updated_at = VALUES(updated_at)
    ]], {
        st.cid, job.name, job.grade or 0, job.onduty and 1 or 0, logoutAt, os.time(),
    }, function() end)
end

---Per-player operation lock + cooldown. Returns true and acquires the lock,
---or false plus a localized error.
function State.Acquire(st, kind)
    local now = os.time()
    if st.lock then return false, L('busy') end
    local cooldown = kind == 'switch' and ServerConfig.Duty.SwitchCooldown or ServerConfig.Duty.ActionCooldown
    local last = kind == 'switch' and st.lastSwitch or st.lastAction
    local wait = (last + cooldown) - now
    if wait > 0 then return false, L('cooldown', wait) end
    st.lock = true
    st.lastAction = now
    if kind == 'switch' then st.lastSwitch = now end
    return true
end

function State.Release(st)
    if st then st.lock = false end
end
