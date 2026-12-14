--[[
    neon_employment - shared configuration
    This file is sent to clients. Keep anything sensitive in config/server.lua.
]]

Config = {}

Config.Debug = false
Config.Locale = 'en'

---------------------------------------------------------------------------
-- Framework
---------------------------------------------------------------------------
-- 'auto' | 'qb' | 'qbx'
--   qb  = QBCore (qb-core). Membership comes from snipe-multijob when it is
--         started, otherwise only the primary job is shown.
--   qbx = QBox (qbx_core) native multijob (PlayerData.jobs).
Config.Framework = 'auto'

-- Resource names, in case they were renamed.
Config.Resources = {
    qb = 'qb-core',
    qbx = 'qbx_core',
    phone = 'lb-phone',
    snipeMultijob = 'snipe-multijob',
}

---------------------------------------------------------------------------
-- Jobs
---------------------------------------------------------------------------
-- Maximum number of jobs shown / counted in the capacity bar.
-- Note: the real hiring limit is enforced by your membership provider
-- (snipe-multijob or qbx:max_jobs_per_player). Keep these equal.
Config.MaxJobs = 10

-- Jobs never shown in the app and never clock-in eligible.
Config.IgnoredJobs = {
    unemployed = true,
}

-- Icon per job name, or per job type (qb-core `type`, e.g. 'leo', 'ems').
-- Built-in icon keys:
--   police (shield), medical (cross), mechanic (wrench), taxi (car),
--   restaurant (utensils), government (building), truck, shop, legal,
--   media, farm, security, briefcase (default for everything else)
-- You may also use an image URL (https://... or https://cfx-nui-<resource>/...).
Config.JobIcons = {
    -- by job type
    leo = 'police',
    ems = 'medical',
    -- by job name
    police = 'police',
    sheriff = 'police',
    bcso = 'police',
    sasp = 'police',
    ambulance = 'medical',
    doctor = 'medical',
    mechanic = 'mechanic',
    tow = 'mechanic',
    bennys = 'mechanic',
    taxi = 'taxi',
    bus = 'taxi',
    trucker = 'truck',
    garbage = 'truck',
    hotdog = 'restaurant',
    burgershot = 'restaurant',
    restaurant = 'restaurant',
    vanillaunicorn = 'restaurant',
    bahamas = 'restaurant',
    government = 'government',
    mayor = 'government',
    judge = 'government',
    lawyer = 'legal',
    reporter = 'media',
    vineyard = 'farm',
}

---------------------------------------------------------------------------
-- Phone app
---------------------------------------------------------------------------
Config.App = {
    identifier = 'neon-employment',
    name = 'Employment',
    subtitle = 'Los Santos Labor Office',
    description = 'Manage your jobs, duty status and paychecks.',
    developer = 'Tanvir Anjum Neon',
    defaultApp = true, -- installed by default (cannot be uninstalled)
    price = 0,         -- free
    size = 4096,       -- kB, shown in the App Store
    fixBlur = true,    -- LB Phone blur fix (the UI uses rem units)
    notifications = true, -- paycheck / duty notifications through LB Phone
}

-- Currency formatting for the UI.
Config.Currency = {
    symbol = '$',
    locale = 'en-US',
}
