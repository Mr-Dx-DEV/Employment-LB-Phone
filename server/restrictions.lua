--[[
    Clock-in restrictions. Evaluated on the server only (OneSync ped state +
    framework metadata); the client is never asked whether it is allowed.
]]

Restrictions = {}

local function rulesFor(jobName)
    local default = ServerConfig.Restrictions.Default or {}
    local job = ServerConfig.Restrictions.Jobs[jobName]
    if not job then return default end
    local merged = {}
    for k, v in pairs(default) do merged[k] = v end
    for k, v in pairs(job) do merged[k] = v end
    return merged
end

local function inAnyLocation(src, locations)
    local ped = GetPlayerPed(src)
    if not ped or ped == 0 or not DoesEntityExist(ped) then return false end
    local pos = GetEntityCoords(ped)
    for _, loc in ipairs(locations or {}) do
        local c = loc.coords
        if c and #(pos - vector3(c.x, c.y, c.z)) <= (tonumber(loc.radius) or 25.0) then
            return true
        end
    end
    return false
end

---@return boolean ok, string|nil reason
function Restrictions.CanClockIn(src, jobName, grade)
    local r = rulesFor(jobName)

    if r.minGrade and grade < r.minGrade then
        return false, L('restricted_grade')
    end
    if type(r.grades) == 'table' and #r.grades > 0 then
        local allowed = false
        for _, g in ipairs(r.grades) do
            if tonumber(g) == grade then allowed = true break end
        end
        if not allowed then return false, L('restricted_grade') end
    end

    if r.aliveOnly then
        local ped = GetPlayerPed(src)
        local dead = Bridge.GetMetadata(src, 'isdead') or Bridge.GetMetadata(src, 'inlaststand')
        if dead or (ped and ped ~= 0 and GetEntityHealth(ped) <= 0) then
            return false, L('restricted_dead')
        end
    end

    if r.notHandcuffed and Bridge.GetMetadata(src, 'ishandcuffed') then
        return false, L('restricted_cuffed')
    end

    if r.mode == 'locations' then
        if not inAnyLocation(src, r.locations) then
            local first = r.locations and r.locations[1]
            if first and first.label and #r.locations == 1 then
                return false, L('restricted_location_named', first.label)
            end
            return false, L('restricted_location')
        end
    end

    if type(r.validator) == 'string' then
        local res, exp = r.validator:match('^([^:]+):(.+)$')
        if res and exp and GetResourceState(res) == 'started' then
            local ok, allowed, reason = pcall(function() return exports[res][exp](src, jobName, grade) end)
            if not ok then
                Utils.Error(('clock-in validator %s failed: %s'):format(r.validator, allowed))
                return false, L('restricted_custom')
            end
            if allowed ~= true then
                return false, type(reason) == 'string' and reason or L('restricted_custom')
            end
        else
            -- A configured validator that is missing fails closed.
            Utils.Warn(('clock-in validator %s is not available'):format(r.validator))
            return false, L('restricted_custom')
        end
    end

    return true
end
