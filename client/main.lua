--[[
    Client: a thin relay between the phone UI and the server. The client never
    decides anything; it forwards the job name the user tapped and renders
    what the server returns.
]]

AppOpen = false

local function call(name, ...)
    local ok, res = pcall(lib.callback.await, name, false, ...)
    if not ok or type(res) ~= 'table' then
        return { ok = false, message = L('duty_failed'), code = 'network' }
    end
    return res
end

local RANGES = { today = true, yesterday = true, week = true, last_week = true, month = true, ['7d'] = true, ['30d'] = true, all = true }
local STATUSES = { all = true, settled = true, failed = true, pending = true }

local function jobArg(data)
    local job = type(data) == 'table' and data.job or nil
    if type(job) ~= 'string' or #job == 0 or #job > 64 then return nil end
    return job
end

RegisterNUICallback('getDashboard', function(_, cb)
    cb(call('neon_employment:getDashboard'))
end)

RegisterNUICallback('clockIn', function(data, cb)
    local job = jobArg(data)
    if not job then return cb({ ok = false, message = L('job_invalid') }) end
    cb(call('neon_employment:clockIn', job))
end)

RegisterNUICallback('clockOut', function(_, cb)
    cb(call('neon_employment:clockOut'))
end)

RegisterNUICallback('setActive', function(data, cb)
    local job = jobArg(data)
    if not job then return cb({ ok = false, message = L('job_invalid') }) end
    cb(call('neon_employment:setActive', job))
end)

RegisterNUICallback('getJob', function(data, cb)
    local job = jobArg(data)
    if not job then return cb({ ok = false, message = L('job_invalid') }) end
    cb(call('neon_employment:getJob', job))
end)

RegisterNUICallback('getEarnings', function(data, cb)
    local range = type(data) == 'table' and data.range or 'all'
    if not RANGES[range] then range = 'all' end
    cb(call('neon_employment:getEarnings', range))
end)

RegisterNUICallback('getHistory', function(data, cb)
    data = type(data) == 'table' and data or {}
    local range = RANGES[data.range] and data.range or 'all'
    local status = STATUSES[data.status] and data.status or 'all'
    local page = math.floor(tonumber(data.page) or 1)
    cb(call('neon_employment:getHistory', { page = page, range = range, status = status }))
end)

RegisterNUICallback('resign', function(data, cb)
    local job = jobArg(data)
    if not job then return cb({ ok = false, message = L('job_invalid') }) end
    cb(call('neon_employment:resign', job))
end)

RegisterNUICallback('appClosed', function(_, cb)
    AppOpen = false
    lib.callback('neon_employment:appState', false, function() end, false)
    cb({ ok = true })
end)

-- Live state pushed by the server (only sent while the app is open).
RegisterNetEvent('neon_employment:client:update', function(payload)
    SendAppMessage('dashboard', payload)
end)

-- The server (re)started: ask an open app to reload its data.
RegisterNetEvent('neon_employment:client:serverReady', function()
    SendAppMessage('reload', true)
end)
