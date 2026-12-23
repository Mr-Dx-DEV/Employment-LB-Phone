fx_version 'cerulean'
game 'gta5'
lua54 'yes'

name 'neon_employment'
author 'Tanvir Anjum Neon'
description 'Employment - Los Santos Labor Office: multijob, duty management and payroll for LB Phone'
version '1.3.0'

shared_scripts {
    '@ox_lib/init.lua',
    'config/config.lua',
    'locales/*.lua',
    'shared/utils.lua',
}

server_scripts {
    '@oxmysql/lib/MySQL.lua',
    'config/server.lua',
    'bridge/server/init.lua',
    'bridge/server/qb.lua',
    'bridge/server/qbx.lua',
    'server/db.lua',
    'server/audit.lua',
    'server/time.lua',
    'server/state.lua',
    'server/events.lua',
    'server/membership.lua',
    'server/summary.lua',
    'server/sessions.lua',
    'server/restrictions.lua',
    'server/stats.lua',
    'server/society.lua',
    'server/conflicts.lua',
    'server/ledger.lua',
    'server/cycles.lua',
    'server/payroll.lua',
    'server/duty.lua',
    'server/sync.lua',
    'server/callbacks.lua',
    'server/exports.lua',
    'server/commands.lua',
    'server/main.lua',
}

client_scripts {
    'client/main.lua',
    'client/app.lua',
}

-- No ui_page on purpose: this is an LB Phone app. LB Phone loads
-- web/dist/index.html in its own iframe (AddCustomApp `ui`). A ui_page would
-- make FiveM also load the page as a full-screen frame over the game.
--
-- Compiled UI (npm run build). Root files: index.html, icon.png,
-- icon-256.png, icon.svg; assets/: hashed JS, CSS and the bundled fonts.
files {
    'web/dist/*',
    'web/dist/assets/*',
}

dependencies {
    'oxmysql',
    'ox_lib',
    'lb-phone',
}
