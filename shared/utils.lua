Utils = {}

local resourceName = GetCurrentResourceName()

---Translate a locale key.
---@param key string
---@param ... any
---@return string
function L(key, ...)
    local lang = Locales[Config.Locale] or Locales['en']
    local str = lang[key] or (Locales['en'] and Locales['en'][key]) or key
    if select('#', ...) > 0 then
        local ok, res = pcall(string.format, str, ...)
        if ok then return res end
    end
    return str
end

---UI locale table.
function Utils.UiLocale()
    local lang = Locales[Config.Locale] or Locales['en']
    return lang.ui or Locales['en'].ui
end

function Utils.Debug(...)
    if not Config.Debug then return end
    local parts = {}
    for i = 1, select('#', ...) do
        local v = select(i, ...)
        parts[#parts + 1] = type(v) == 'table' and json.encode(v) or tostring(v)
    end
    print(('^5[%s]^7 %s'):format(resourceName, table.concat(parts, ' ')))
end

function Utils.Warn(msg)
    print(('^3[%s] WARNING:^7 %s'):format(resourceName, msg))
end

function Utils.Error(msg)
    print(('^1[%s] ERROR:^7 %s'):format(resourceName, msg))
end

function Utils.Info(msg)
    print(('^2[%s]^7 %s'):format(resourceName, msg))
end

---Format whole dollars for notifications.
function Utils.Money(amount)
    local n = math.floor(tonumber(amount) or 0)
    local s = tostring(math.abs(n)):reverse():gsub('(%d%d%d)', '%1,'):reverse():gsub('^,', '')
    return (n < 0 and '-' or '') .. Config.Currency.symbol .. s
end

---Strict job name validator (prevents garbage / injection-shaped input).
function Utils.IsValidJobName(name)
    return type(name) == 'string' and #name > 0 and #name <= 64 and name:match('^[%w_%-%.]+$') ~= nil
end

---Resolve the icon key for a job.
function Utils.JobIcon(name, jobType)
    return Config.JobIcons[name] or (jobType and Config.JobIcons[jobType]) or 'briefcase'
end
