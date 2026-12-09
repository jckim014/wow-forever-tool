// The addon's recipe check (addon/BavvbScan/RecipeCheck.lua): its pure part, run in fengari.
import { readFileSync } from 'node:fs'
import { resolve } from 'node:path'
import fengari from 'fengari'
import { describe, expect, it } from 'vitest'

const SRC = readFileSync(resolve(__dirname, '../../../addon/BavvbScan/RecipeCheck.lua'), 'utf8')

const JSON_LUA = `
local function enc(v)
  local t = type(v)
  if t == "nil" then return "null" end
  if t == "boolean" then return tostring(v) end
  if t == "number" then return string.format("%.17g", v) end
  if t == "string" then return '"' .. (v:gsub('[%c"\\\\]', function(c) return string.format("\\\\u%04x", c:byte()) end)) .. '"' end
  local out = {}
  if v[1] ~= nil or next(v) == nil then
    for i = 1, #v do out[i] = enc(v[i]) end
    return "[" .. table.concat(out, ",") .. "]"
  end
  for k, x in pairs(v) do out[#out + 1] = enc(tostring(k)) .. ":" .. enc(x) end
  return "{" .. table.concat(out, ",") .. "}"
end
`

function run(code: string): any {
  const { lua, lauxlib, lualib, to_luastring } = fengari
  const L = lauxlib.luaL_newstate()
  lualib.luaL_openlibs(L)
  for (const [i, src] of [SRC, JSON_LUA + 'BAVVB_OUT = enc((function() ' + code + ' end)())', 'return BAVVB_OUT'].entries()) {
    const n = i === 2 ? 1 : 0
    if (lauxlib.luaL_loadbuffer(L, to_luastring(src), null, to_luastring(`chunk${i}`)) !== 0 || lua.lua_pcall(L, 0, n, 0) !== 0) throw new Error(lua.lua_tojsstring(L, -1))
  }
  return JSON.parse(lua.lua_tojsstring(L, -1))
}

const NAMES = `local N = { [1] = "Flask", [2] = "Dreamfoil", [3] = "Vial", [4] = "Lotus", [9] = "Other" }
local function nameOf(id) return N[id] or ("item " .. id) end
local app = { product = 1, made = 1, reagents = { {2, 7}, {3, 1}, {4, 1} } }`

describe('RecipeCheck.lua', () => {
  it('maps quantities made as parse_pages.py does', () => {
    expect(run('return { BavvbScanRecipeCheck.made(1, 1), BavvbScanRecipeCheck.made(0, 0), BavvbScanRecipeCheck.made(2, 4), BavvbScanRecipeCheck.made(3, 0), BavvbScanRecipeCheck.made(nil, nil) }'))
      .toEqual([1, 1, 3, 3, 1])
  })

  it('finds no difference when the game agrees, whatever the reagent order', () => {
    expect(run(`${NAMES} local d, sig = BavvbScanRecipeCheck.compare(app, { product = 1, made = 1, reagents = { [4] = 1, [3] = 1, [2] = 7 } }, nameOf) return { n = #d, sig = sig }`))
      .toEqual({ n: 0, sig: '' })
  })

  it('names every kind of difference', () => {
    const r = run(`${NAMES} local d, sig = BavvbScanRecipeCheck.compare(app, { product = 9, made = 2, reagents = { [2] = 30, [3] = 1, [5] = 2 } }, nameOf)
      local t = {} for i, x in ipairs(d) do t[i] = x.text end return { t = t, sig = sig }`)
    expect(r.t).toEqual(['makes 2 (app has 1)', 'makes Other (app has Flask)', 'Dreamfoil 30 (app has 7)', 'no Lotus (app has 1)', 'item 5 2 (app has none)'])
    expect(r.sig).toBe('m:2,p:9,r:2:30,r:4:-,r:5:2')
  })

  it('skips the product when the game gives none', () => {
    expect(run(`${NAMES} local d = BavvbScanRecipeCheck.compare(app, { made = 1, reagents = { [2] = 7, [3] = 1, [4] = 1 } }, nameOf) return { n = #d }`)).toEqual({ n: 0 })
  })

  it('shows a difference once, again only when it changes, and logs changes and fixes', () => {
    const r = run(`
      local RC = BavvbScanRecipeCheck
      local st = {}
      local listed = { [10] = true, [11] = true }
      local diff = function(s) return { { key = s, text = s } } end
      local a = RC.apply(st, "Alchemy", { { rid = 10, name = "Flask", diffs = diff("x"), sig = "x" }, { rid = 11, name = "Oil", diffs = {}, sig = "" } }, listed, 100, "Xria")
      local again = RC.apply(st, "Alchemy", { { rid = 10, name = "Flask", diffs = diff("x"), sig = "x" } }, listed, 200, "Xria")
      st.open[10].ack = true
      local acked = RC.apply(st, "Alchemy", { { rid = 10, name = "Flask", diffs = diff("x"), sig = "x" } }, listed, 300, "Xria")
      local changed = RC.apply(st, "Alchemy", { { rid = 10, name = "Flask", diffs = diff("y"), sig = "y" } }, listed, 400, "Xria")
      local count = RC.openCount(st)
      local fixed = RC.apply(st, "Alchemy", { { rid = 10, name = "Flask", diffs = {}, sig = "" } }, listed, 500, "Xria")
      local kinds = {} for i, l in ipairs(st.log) do kinds[i] = l.kind .. "@" .. l.t end
      return { a = a.new, again = again.new, acked = #acked.new, changed = changed.new, count = count, fixed = fixed.fixed, left = RC.openCount(st), kinds = kinds, first = st.log[1] }
    `)
    expect(r.a).toEqual([10])
    expect(r.again).toEqual([10]) // not yet acknowledged: shown again
    expect(r.acked).toBe(0)
    expect(r.changed).toEqual([10])
    expect(r.count).toBe(1)
    expect(r.fixed).toEqual(['Flask'])
    expect(r.left).toBe(0)
    expect(r.kinds).toEqual(['changed@100', 'changed@400', 'fixed@500'])
    expect(r.first).toMatchObject({ kind: 'changed', recipe: 10, name: 'Flask', profession: 'Alchemy', char: 'Xria', lines: ['x'] })
  })

  it('drops an open difference for a recipe the app no longer has', () => {
    const r = run(`
      local RC = BavvbScanRecipeCheck
      local st = { open = { [12] = { sig = "x", name = "Gone", profession = "Alchemy" }, [13] = { sig = "x", name = "Elsewhere", profession = "Tailoring" } } }
      RC.apply(st, "Alchemy", { { rid = 10, name = "Flask", diffs = {}, sig = "" } }, { [10] = true, [12] = true }, 100, "Xria")
      return { n = RC.openCount(st), log = #st.log }
    `)
    expect(r).toEqual({ n: 1, log: 0 })
  })
})
