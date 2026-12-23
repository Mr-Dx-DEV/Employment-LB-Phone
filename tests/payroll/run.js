// Runs the real neon_employment payroll code under fengari (Lua 5.3 VM in JS).
// Usage: node run.js <resource dir>
process.env.TZ = 'UTC'
const fs = require('fs')
const path = require('path')
const { lua, lauxlib, lualib, to_luastring } = require('fengari')

const res = process.argv[2]
if (!res) { console.error('usage: node run.js <resource dir>'); process.exit(2) }
const here = __dirname

const files = [
  [here, 'prelude.lua'],
  [res, 'config/config.lua'],
  [res, 'locales/en.lua'],
  [res, 'shared/utils.lua'],
  [res, 'config/server.lua'],
  [res, 'bridge/server/init.lua'],
  [res, 'bridge/server/qb.lua'],
  [res, 'server/time.lua'],
  [res, 'server/audit.lua'],
  [res, 'server/state.lua'],
  [res, 'server/events.lua'],
  [res, 'server/membership.lua'],
  [res, 'server/sessions.lua'],
  [res, 'server/conflicts.lua'],
  [res, 'server/society.lua'],
  [res, 'server/cycles.lua'],
  [res, 'server/payroll.lua'],
  [res, 'server/summary.lua'],
  [res, 'server/exports.lua'],
  [here, 'fakes.lua'],
  [here, 'tests.lua'],
]

const L = lauxlib.luaL_newstate()
lualib.luaL_openlibs(L)

for (const [dir, rel] of files) {
  const file = path.join(dir, rel)
  const code = fs.readFileSync(file)
  if (lauxlib.luaL_loadbuffer(L, code, null, to_luastring('@' + rel)) !== lua.LUA_OK) {
    console.error('load error:', lua.lua_tojsstring(L, -1)); process.exit(1)
  }
  if (lua.lua_pcall(L, 0, 0, 0) !== lua.LUA_OK) {
    console.error(`runtime error in ${rel}:`, lua.lua_tojsstring(L, -1)); process.exit(1)
  }
}
