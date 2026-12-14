--[[
    LB Phone custom app registration (official AddCustomApp API).
    Re-registers when lb-phone restarts; lb-phone removes the app by itself
    when this resource stops.
]]

local resource = GetCurrentResourceName()
local phone = Config.Resources.phone
local added = false

-- The app page is served from `files` and loaded only inside LB Phone
-- (no ui_page, so FiveM never shows it full screen).
local function uiPath()
    return resource .. '/web/dist/index.html'
end

local function iconUrl()
    -- 512x512 PNG (SVG source in web/public/icon.svg).
    return ('https://cfx-nui-%s/web/dist/icon.png'):format(resource)
end

local function addApp()
    if GetResourceState(phone) ~= 'started' then return false end
    local ok, success, err = pcall(function()
        return exports[phone]:AddCustomApp({
            identifier = Config.App.identifier,
            name = Config.App.name,
            description = Config.App.description,
            developer = Config.App.developer,
            defaultApp = Config.App.defaultApp,
            price = Config.App.price > 0 and Config.App.price or nil,
            size = Config.App.size,
            ui = uiPath(),
            icon = iconUrl(),
            fixBlur = Config.App.fixBlur,
            onOpen = function()
                AppOpen = true
                -- LB Phone keeps the app iframe between opens: tell the server
                -- the app is visible again (re-enables live pushes) and ask
                -- the UI to reload. If the iframe is still loading, the
                -- message is ignored and the UI fetches on mount instead.
                lib.callback('neon_employment:appState', false, function() end, true)
                SetTimeout(250, function() SendAppMessage('reload', true) end)
            end,
            onClose = function()
                AppOpen = false
                lib.callback('neon_employment:appState', false, function() end, false)
            end,
        })
    end)
    if not ok then
        print(('[neon_employment] AddCustomApp threw: %s'):format(success))
        return false
    end
    if not success and err ~= 'App already exists' then
        print(('[neon_employment] could not add the app: %s'):format(err))
        return false
    end
    added = true
    return true
end

CreateThread(function()
    while GetResourceState(phone) ~= 'started' do Wait(500) end
    Wait(1000) -- the export is registered shortly after lb-phone starts
    for _ = 1, 10 do
        if addApp() then break end
        Wait(2000)
    end
end)

AddEventHandler('onResourceStart', function(name)
    if name ~= phone then return end
    added = false
    CreateThread(function()
        Wait(1000)
        for _ = 1, 10 do
            if addApp() then break end
            Wait(2000)
        end
    end)
end)

AddEventHandler('onResourceStop', function(name)
    if name == phone then added = false end
    if name == resource and added and GetResourceState(phone) == 'started' then
        pcall(function() exports[phone]:RemoveCustomApp(Config.App.identifier) end)
    end
end)

---Send a message to the app UI (delivered only while the app is open).
function SendAppMessage(action, data)
    if not added then return end
    pcall(function()
        exports[phone]:SendCustomAppMessage(Config.App.identifier, { action = action, data = data })
    end)
end
