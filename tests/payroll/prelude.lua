-- FiveM / framework stubs for running the real neon_employment payroll code
-- under fengari (Lua 5.3). Nothing here talks to a server or a database.

NOW = 1765400000 -- fixed test clock (UTC seconds)
local realTime = os.time
os.time = function(t) if t then return realTime(t) end return NOW end
-- fengari prints the leading '!' (UTC) of a format string instead of using it.
-- run.js sets TZ=UTC, so dropping it gives the right date.
local realDate = os.date
os.date = function(fmt, t)
    if fmt and fmt:sub(1, 1) == '!' and fmt ~= '!*t' then fmt = fmt:sub(2) end
    return realDate(fmt, t or NOW)
end

LOG = { errors = {}, warns = {}, audit = {} }
function GetCurrentResourceName() return 'neon_employment' end
function GetGameTimer() return 0 end
function Wait(_) end
function SetTimeout(_, fn) fn() end
IsDuplicityVersion = function() return true end

-- Threads: run as coroutines so tests can interleave them.
THREADS = {}
function CreateThread(fn)
    local co = coroutine.create(fn)
    local ok, err = coroutine.resume(co)
    if not ok then error(err, 0) end
    if coroutine.status(co) ~= 'dead' then THREADS[#THREADS + 1] = co end
end
function RUN_THREADS()
    local guard = 0
    while #THREADS > 0 and guard < 1000 do
        guard = guard + 1
        local co = table.remove(THREADS, 1)
        local ok, err = coroutine.resume(co)
        if not ok then error(err, 0) end
        if coroutine.status(co) ~= 'dead' then THREADS[#THREADS + 1] = co end
    end
end

-- Minimal JSON encoder (audit only).
json = {}
function json.encode(v)
    local t = type(v)
    if t == 'table' then
        local parts = {}
        for k, val in pairs(v) do parts[#parts + 1] = ('"%s":%s'):format(tostring(k), json.encode(val)) end
        table.sort(parts)
        return '{' .. table.concat(parts, ',') .. '}'
    elseif t == 'string' then return '"' .. v .. '"'
    else return tostring(v) end
end
function json.decode(s)
    local at = s:match('"at":(%d+)')
    return { at = tonumber(at), by = s:match('"by":"([^"]*)"') }
end

-- vector3 with subtraction and length.
local vmt = {}
vmt.__sub = function(a, b) return setmetatable({ x = a.x - b.x, y = a.y - b.y, z = a.z - b.z }, vmt) end
vmt.__len = function(a) return math.sqrt(a.x * a.x + a.y * a.y + a.z * a.z) end
function vec3(x, y, z) return setmetatable({ x = x, y = y, z = z }, vmt) end
vector3 = vec3

-- Resources
RESOURCES = { ['qb-core'] = 'started', ['lb-phone'] = 'started' }
function GetResourceState(name) return RESOURCES[name] or 'missing' end

-- Players / framework (qb-core 1.3.0 shaped; exports return COPIES like FiveM)
PLAYERS = {}   -- [src] = { citizenid, job = {...}, money = { bank, cash }, pos, addMode }
JOBS = {
    unemployed = { label = 'Civilian', grades = { ['0'] = { name = 'Freelancer', payment = 10 } } },
    mechanic = { label = 'Mechanic', grades = { ['0'] = { name = 'Trainee', payment = 150 }, ['1'] = { name = 'Mechanic', payment = 260 }, ['2'] = { name = 'Lead', payment = 400 } } },
    taxi = { label = 'Taxi', grades = { ['0'] = { name = 'Driver', payment = 120 } } },
    police = { label = 'LSPD', grades = { ['0'] = { name = 'Cadet', payment = 300 } } },
    banker = { label = 'Banker', grades = { ['0'] = { name = 'Teller', payment = 99999 } } },
}
QB_CONFIG = { Money = { PayCheckTimeOut = 50, PayCheckEnabled = false } }

local function copy(t)
    if type(t) ~= 'table' then return t end
    local o = {}
    for k, v in pairs(t) do o[k] = copy(v) end
    return o
end

local function playerObject(src)
    local real = PLAYERS[src]
    if not real then return nil end
    local data = copy(real) -- serialized snapshot, like a cross-resource export
    data.source = src
    data.job.grade = { level = real.job.grade, name = JOBS[real.job.name].grades[tostring(real.job.grade)].name,
        payment = JOBS[real.job.name].grades[tostring(real.job.grade)].payment }
    data.job.label = JOBS[real.job.name].label
    data.charinfo = { firstname = 'Test', lastname = tostring(src) }
    return {
        PlayerData = data,
        Functions = {
            AddMoney = function(acc, amount, reason)
                local p = PLAYERS[src]
                local mode = p.addMode or 'ok'
                if mode == 'reject' then return false end
                if mode == 'throw_before' then error('framework exploded before credit') end
                p.money[acc] = p.money[acc] + amount
                p.deposits = (p.deposits or 0) + 1
                if mode == 'throw_after' then error('framework exploded after credit') end
                if mode == 'nil_after' then return nil end
                return true
            end,
            SetJob = function(name, grade) real.job.name = name; real.job.grade = grade; return true end,
            SetJobDuty = function(v) real.job.onduty = v end,
            Save = function() end,
        },
    }
end

local core = {
    Functions = { GetPlayer = function(src) return playerObject(src) end },
    Config = QB_CONFIG,
}
FAKE_EXPORTS = {
    ['qb-core'] = {
        GetCoreObject = function(_, _) return core end,
        GetShared = function(_, ns, name) return copy(JOBS[name]) end,
    },
}
OWN_EXPORTS = {} -- exports('Name', fn) of this resource
exports = setmetatable({}, {
    __index = function(_, res)
        return FAKE_EXPORTS[res] or setmetatable({}, { __index = function(_, fn) return function() error(('no export %s.%s'):format(res, fn)) end end })
    end,
    __call = function(_, name, fn) if type(name) == 'string' then OWN_EXPORTS[name] = fn end end,
})

function GetPlayers()
    local out = {}
    for src in pairs(PLAYERS) do out[#out + 1] = tostring(src) end
    return out
end
function GetPlayerName(src) return 'player' .. tostring(src) end
function GetPlayerPed(src) return PLAYERS[src] and src or 0 end
function GetEntityCoords(ped) return PLAYERS[ped].pos end
EMITTED = {} -- neon_employment:server:* events
function TriggerEvent(name, data)
    local short = name:match('^neon_employment:server:(.+)$')
    if short then EMITTED[#EMITTED + 1] = { name = short, data = data } end
end
function TriggerClientEvent() end
function AddEventHandler() end
function RegisterNetEvent() end
function RegisterCommand() end
function IsPlayerAceAllowed() return false end

-- oxmysql stub (async fire-and-forget calls only; awaited calls go through DB)
MySQL = setmetatable({}, { __index = function() return setmetatable({ await = function() return nil end }, { __call = function() end }) end })

-- DB facade with an in-memory meta table (the payroll ledger / cycle store
-- are replaced by in-memory fakes in fakes.lua).
META = {}
DB = { ready = true, healthy = true, version = 2 }
function DB.GetMeta(k) return META[k] end
function DB.SetMeta(k, v) META[k] = tostring(v); return true end
function DB.DeleteMeta(k) META[k] = nil; return 1 end
function DB.single() return nil end
function DB.query() return {} end
function DB.scalar() return nil end
function DB.update() return 0 end
function DB.insert() return nil end
function DB.transaction() return true end
lib = { callback = { register = function() end } }
