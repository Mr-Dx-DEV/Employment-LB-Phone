--[[
    Structured audit log. Writes are fire-and-forget (async) so they never
    block game logic.

    Metadata is sanitized before it is stored or printed:
      * only string / number / boolean values (nested tables up to depth 2)
      * keys that look like secrets are dropped (password, token, secret,
        webhook, license, key, ip, discord, steam, credential, auth, ...)
      * strings are truncated to 200 characters, the whole record to 4000
    This resource never puts credentials into audit records in the first
    place; the filter is defence in depth.
]]

Audit = {}

local BLOCKED = {
    'pass', 'token', 'secret', 'webhook', 'license', 'apikey', 'api_key', 'key',
    'credential', 'auth', 'cookie', 'session_id', 'ip', 'discord', 'steam', 'fivem', 'xbl', 'live',
}

local function blockedKey(k)
    k = tostring(k):lower()
    for _, b in ipairs(BLOCKED) do
        if k == b or k:find(b, 1, true) == 1 or k:sub(-#b - 1) == '_' .. b then return true end
    end
    return false
end

local function sanitize(v, depth)
    local t = type(v)
    if t == 'number' or t == 'boolean' then return v end
    if t == 'string' then return #v > 200 and v:sub(1, 200) or v end
    if t == 'table' and depth < 2 then
        local out, n = {}, 0
        for k, val in pairs(v) do
            if (type(k) == 'string' or type(k) == 'number') and not blockedKey(k) then
                local s = sanitize(val, depth + 1)
                if s ~= nil then
                    out[k] = s
                    n = n + 1
                    if n >= 40 then break end
                end
            end
        end
        return out
    end
    return nil
end

Audit.Sanitize = function(detail) return sanitize(detail, 0) end

---@param action string
---@param src number|nil
---@param citizenid string|nil
---@param detail table|nil
---@param actor string|nil system | player | admin:<name> | resource:<name>
function Audit.Log(action, src, citizenid, detail, actor)
    actor = actor or (src and 'player' or 'system')
    local clean = detail and sanitize(detail, 0) or nil
    Events.Audit(action, citizenid, clean, actor)
    if not ServerConfig.Audit.Enabled then return end
    local encoded = clean and json.encode(clean) or nil
    if encoded and #encoded > 4000 then encoded = encoded:sub(1, 4000) end

    if ServerConfig.Audit.Console then
        print(('[neon_employment:audit] %s actor=%s src=%s cid=%s %s'):format(
            action, actor, tostring(src), tostring(citizenid), encoded or ''))
    end

    if not DB.ready then return end
    MySQL.insert('INSERT INTO neon_employment_audit (created_at, citizenid, source, actor, action, detail) VALUES (?, ?, ?, ?, ?, ?)', {
        os.time(), citizenid, src, actor:sub(1, 64), action, encoded,
    }, function() end)
end

---Actor label for an admin command source (console = 0).
function Audit.AdminActor(src)
    if src == 0 then return 'admin:console' end
    return ('admin:%s'):format((GetPlayerName(src) or tostring(src)):sub(1, 50))
end

---Log a rejected / suspicious client request.
function Audit.Suspicious(src, reason, detail)
    local cid = Bridge.GetCitizenId(src)
    detail = detail or {}
    detail.reason = reason
    Audit.Log('suspicious', src, cid, detail, 'player')
end
