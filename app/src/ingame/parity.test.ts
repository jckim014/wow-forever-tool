// The in-game favorites panel (addon/BavvbScan/FavCore.lua) must give the app's numbers. Runs the Lua in fengari on
// Favorites.lua (exportLua), a BavvbScan scan and hourly API prices, and the app's compute() + recipeDetail() on the
// same inputs, and compares every favorite: costs, exits, best exit, profit, and each cost-breakdown line.
// A made-up case always runs; Josh's real save file, scan and ApiPrices.lua are used when present.
import { existsSync, readFileSync } from 'node:fs'
import { resolve } from 'node:path'
import fengari from 'fengari'
import { describe, expect, it } from 'vitest'
import defaults from '../../../data/config/defaults.json'
import deTableJson from '../../../data/config/de-table.json'
import { compute, emptyEdits, makeConfig, normalizeEdits, recipeDetail, type ApiPrices, type DeBand, type Edits, type GameData, type ImportRow, type Settings } from '../model'
import { readBavvbScan } from '../prices/bavvbscan'
import { auctionatorImport, shopLines } from '../shopping/list'
import { buildExport, exportLua } from './export'

const toLuaEntries = (e: { id: number; count: number }[]) => '{' + e.map((x) => `{ id = ${x.id}, count = ${x.count} }`).join(', ') + '}'

const ROOT = resolve(__dirname, '../../..')
const CORE = readFileSync(resolve(ROOT, 'addon/BavvbScan/FavCore.lua'), 'utf8')
const config = makeConfig(defaults as { settings: Settings; cooldownCrafts: { namePrefixes: string[]; names: string[] } }, deTableJson as { bands: DeBand[] })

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

/** Runs the Lua sources in order, then `code` (which must return a table), and gives back that table as JSON. */
function runLua(sources: string[], code: string): any {
  const { lua, lauxlib, lualib, to_luastring } = fengari
  const L = lauxlib.luaL_newstate()
  lualib.luaL_openlibs(L)
  for (const [i, src] of [...sources, JSON_LUA + 'BAVVB_OUT = enc((function() ' + code + ' end)())'].entries()) {
    if (lauxlib.luaL_loadbuffer(L, to_luastring(src), null, to_luastring(`chunk${i}`)) !== 0 || lua.lua_pcall(L, 0, 0, 0) !== 0) {
      throw new Error(lua.lua_tojsstring(L, -1))
    }
  }
  if (lauxlib.luaL_loadbuffer(L, to_luastring('return BAVVB_OUT'), null, to_luastring('out')) !== 0 || lua.lua_pcall(L, 0, 1, 0) !== 0) throw new Error(lua.lua_tojsstring(L, -1))
  return JSON.parse(lua.lua_tojsstring(L, -1))
}

const SRC: Record<string, string> = { Typed: 'custom', 'Vendor buy': 'vendor', Imported: 'scan', API: 'api', Craft: 'craft' }
const same = (a: unknown, b: unknown, what: string) => {
  const x = a ?? null, y = b ?? null
  if (typeof x === 'number' && typeof y === 'number') expect(Math.abs(x - y), `${what}: lua ${x}, app ${y}`).toBeLessThanOrEqual(1e-6 * Math.max(1, Math.abs(y)))
  else expect(x, what).toEqual(y)
}

/** API text (ApiPrices.lua) -> the app's ApiPrices for one faction. */
function apiFromLua(text: string, faction: string, at?: number): ApiPrices | null {
  const head = new RegExp(`\\b${faction} = \\{ house = (\\d+), t = (\\d+), items = \\{([^}]*)\\}`).exec(text)
  if (!head) return null
  const rows: ImportRow[] = []
  for (const m of head[3].matchAll(/\[(\d+)\] = "(\d*):(\d*):(\d*)"/g)) {
    const n = (s: string) => (s === '' ? null : Number(s))
    rows.push({ item: Number(m[1]), p1: n(m[2]), p2: n(m[3]), p3: n(m[4]) })
  }
  const t = at ?? Number(head[2])
  return { house: Number(head[1]), snapshot: '', at: new Date(t * 1000).toISOString(), rows }
}

/**
 * Compares Lua and app for every favorite. `scanLua` defines BavvbScanDB (a SavedVariables file); `apiLua` defines
 * BavvbScanApi. `apiT` overrides the API data's time in both (to test either side of "newer wins").
 */
function compare(game: GameData, base: Edits, scanRaw: Uint8Array, scanLua: string, apiLua: string, apiT?: number) {
  const scan = readBavvbScan(scanRaw)
  const faction = scan.server.split('_').pop()!
  const edits: Edits = {
    ...base, imports: scan.result.rows,
    importsInfo: { source: 'BavvbScan', at: new Date().toISOString(), count: scan.result.rows.length, dataAt: new Date(scan.scanTime * 1000).toISOString() },
  }
  const api = apiFromLua(apiLua, faction, apiT)
  const result = compute(game, config, edits, api)
  const deTable = edits.deTable ?? config.deTable
  const favLua = exportLua(buildExport(game, result, edits, deTable), 0)
  const out = runLua([CORE, favLua, scanLua, apiLua], `
    ${apiT !== undefined ? `BavvbScanApi.${faction}.t = ${apiT}` : ''}
    local res = BavvbScanFavCore.compute(BavvbScanFavorites, BavvbScanDB.scan, BavvbScanApi, "${faction}")
    local rows = {}
    for _, g in ipairs(res.groups) do for _, r in ipairs(g.rows) do rows[#rows + 1] = r end end
    return rows`) as any[]

  const byId = new Map(result.recipes.map((r) => [r.recipe.id, r]))
  const expected = edits.favorites.groups.flatMap((g) => g.recipes).filter((id) => byId.has(id))
  expect(out.map((r) => r.id)).toEqual(expected)
  let lines = 0
  for (const lr of out) {
    const row = byId.get(lr.id)!
    const n = row.recipe.name
    for (const k of ['buyAll', 'cheapest', 'vendorValue', 'deValue', 'ahPrice', 'ahValue', 'bestExitName', 'bestValue', 'profitBest'] as const) same(lr[k], row[k], `${n} ${k}`)
    same(lr.ahSource, row.ahSource && SRC[row.ahSource], `${n} ahSource`)
    expect(lr.unpriced, `${n} unpriced`).toEqual(row.unpricedExits)
    const d = recipeDetail(result, row, game)
    expect(lr.lines.length, `${n} lines`).toBe(d.lines.length)
    d.lines.forEach((l, i) => {
      const x = lr.lines[i]
      same(x.item, l.item, `${n} line ${i} item`)
      same(x.unit, l.unit, `${n} ${l.name} unit`)
      same(x.total, l.total, `${n} ${l.name} total`)
      same(x.buyUnit, l.buyUnit, `${n} ${l.name} buy`)
      same(x.source, l.source && SRC[l.source], `${n} ${l.name} source`)
      same(x.craft?.cost, l.craft?.cost, `${n} ${l.name} craft cost`)
      same(x.craft?.used, l.craft?.used, `${n} ${l.name} craft used`)
      l.craft?.lines.forEach((s, j) => {
        same(x.craft.lines[j].unit, s.unit, `${n} ${l.name} > ${s.name} unit`)
        same(x.craft.lines[j].total, s.total, `${n} ${l.name} > ${s.name} total`)
        same(x.craft.lines[j].source, s.source && SRC[s.source], `${n} ${l.name} > ${s.name} source`)
      })
      lines++
    })
  }

  // the shopping list: every favorite with 1-3 crafts, as the app's Shopping view with its default ticks
  const entries = expected.map((id, i) => ({ id, count: (i % 3) + 1 }))
  const shop = runLua([CORE, favLua, scanLua, apiLua], `
    ${apiT !== undefined ? `BavvbScanApi.${faction}.t = ${apiT}` : ''}
    local res = BavvbScanFavCore.compute(BavvbScanFavorites, BavvbScanDB.scan, BavvbScanApi, "${faction}")
    local list = BavvbScanFavCore.shopping(BavvbScanFavorites, res.inter, ${toLuaEntries(entries)})
    local terms = { "L" }
    for _, l in ipairs(list.buy) do terms[#terms + 1] = BavvbScanFavCore.searchTerm(l.name, l.qty) end
    return { terms = table.concat(terms, "^"), vendor = #list.vendor, unknown = #list.unknown }`)
  const appLines = shopLines(game, result, { recipes: entries, ticks: {}, listName: null })
  expect(shop.terms).toBe(auctionatorImport('L', appLines))
  expect(shop.unknown).toBe(0)
  return { recipes: out.length, lines, out, shop }
}

// ---------- made-up case ----------
const band: DeBand = { band: 'Uncommon 21-25', quality: 'Uncommon', type: 'Any', ilvlMin: 21, ilvlMax: 25, note: '', results: [
  { item: 900, name: 'Dust', chance: 0.75, min: 2, max: 3 },
  { item: 901, name: 'Essence', chance: 0.25, min: 1, max: 2 },
] }
const game: GameData = {
  professions: ['Tailoring', 'Alchemy'],
  items: {
    1: { id: 1, name: 'Bag', sell: 500, quality: 2, class: 4, ilvl: 22, bind: 'equip' },
    2: { id: 2, name: 'Bolt', sell: 40 },
    3: { id: 3, name: 'Cloth', sell: 10 },
    4: { id: 4, name: 'Thread', sell: 25, buy: 100 },
    6: { id: 6, name: 'Robe', sell: 900, quality: 2, class: 4, ilvl: 24, bind: 'pickup' },
    7: { id: 7, name: 'Potion', sell: 30 },
    8: { id: 8, name: 'Herb' },
    900: { id: 900, name: 'Dust' },
    901: { id: 901, name: 'Essence' },
  },
  recipes: [
    { id: 10, name: 'Bag', profession: 'Tailoring', skill: 100, product: 1, qtyMin: 1, qtyMax: 1, reagents: [{ item: 2, qty: 2 }, { item: 4, qty: 1 }] },
    { id: 11, name: 'Bolt', profession: 'Tailoring', skill: 50, product: 2, qtyMin: 1, qtyMax: 1, reagents: [{ item: 3, qty: 3 }] },
    { id: 12, name: 'Robe', profession: 'Tailoring', skill: 120, product: 6, qtyMin: 1, qtyMax: 1, reagents: [{ item: 2, qty: 4 }, { item: 8, qty: 1 }] },
    { id: 13, name: 'Potion', profession: 'Alchemy', skill: 60, product: 7, qtyMin: 1, qtyMax: 3, reagents: [{ item: 8, qty: 2 }] },
  ],
}
const scanLua = `BavvbScanDB = { scan = { format = "bavvbscan", version = 1, realm = "R", faction = "Alliance", time = 2000, auctions = 9, listings = 9, bidOnly = 0, skipped = 0,
  items = { [3] = "20:2000,5:450,1:5000", [2] = "1:3000", [1] = "1:20000,2:42000", [900] = "10:9000", [7] = "5:999" } } }`
const apiLua = `BavvbScanApi = { Alliance = { house = 111, t = 1000, items = { [3] = "80:90:85", [8] = "300:310:305", [901] = ":5000:", [1] = "1:2:3" } } }`

describe('FavCore.lua gives the app\'s numbers', () => {
  const edits: Edits = { ...emptyEdits(), deTable: [band], favorites: { groups: [{ id: 'g', name: 'A', recipes: [10, 12] }, { id: 'h', name: 'B', recipes: [13] }] } }
  const raw = new TextEncoder().encode(scanLua)

  it('scan newer than the API: scan prices, API fills the gaps', () => {
    const r = compare(game, edits, raw, scanLua, apiLua)
    expect(r.recipes).toBe(3)
    const bag = r.out[0]
    expect(bag.lines[0]).toMatchObject({ source: 'craft' }) // Bolt crafted from scan Cloth
    expect(bag.lines[1]).toMatchObject({ source: 'vendor', unit: 100 })
    expect(r.out[1].ahApplies).toBe(false) // Robe binds on pickup
    expect(r.out[1].lines[1].source).toBe('api') // Herb only in the API
  })
  it('API newer than the scan: API wins where it has the item', () => {
    const r = compare(game, edits, raw, scanLua, apiLua, 3000)
    expect(r.out[0].ahSource).toBe('api')
  })
  it('custom prices, Allow crafting off, Use chains off, another column', () => {
    compare(game, { ...edits, typedPrices: { 8: 77 }, allowCrafting: { 2: false }, settings: { importColumn: 1 } }, raw, scanLua, apiLua)
    compare(game, { ...edits, useChainsNo: [10], settings: { importColumn: 2, useVendorBuy: false, ahCut: 0.1 } }, raw, scanLua, apiLua)
  })
  it('scan prices match the app\'s pricesFromUnits, wall cutoff included', () => {
    const lists = ['20:2000,5:450,1:5000', '1:21,1900:311600,5:9999999', '3:300', '1:10,1:10,2:40']
    const got = runLua([CORE], `local o = {} for i, s in ipairs({${lists.map((s) => `"${s}"`).join(',')}}) do o[i] = { BavvbScanFavCore.summarize(s) } end return o`)
    lists.forEach((s, i) => {
      const row = readBavvbScan(new TextEncoder().encode(`BavvbScanDB = { scan = { format = "bavvbscan", version = 1, items = { [5] = "${s}" } } }`)).result.rows[0]
      expect(got[i], s).toEqual([row.p1, row.p2, row.p3])
    })
  })
})

// ---------- the 7-day crafting cost (FavCore.costHistory, Josh 2026-12-11) ----------
describe('FavCore.costHistory: 7-day average and low cost per craft from the hourly table', () => {
  const edits: Edits = { ...emptyEdits(), deTable: [band], favorites: { groups: [{ id: 'g', name: 'A', recipes: [10, 12, 13] }] } }
  const favLuaOf = (e: Edits) => {
    const result = compute(game, config, e, null)
    return exportLua(buildExport(game, result, e, e.deTable ?? config.deTable), 0)
  }
  const rep = (v: number | '', n: number) => Array(n).fill(v).join(',')
  const hoursLua = (n: number) => `"${Array.from({ length: n }, (_, i) => 1000 + i * 3600).join(',')}"`

  it('every hour priced as now: average and low equal today\'s cost, intermediates and the make/buy switch included', () => {
    const api = `BavvbScanApi = { Alliance = { house = 111, t = 1000, items = { [3] = "80:90:85", [2] = "1:1:240", [8] = "300:310:305", [1] = "1:2:3" },
      hours = ${hoursLua(30)}, hourly = { [3] = "${rep(85, 30)}", [2] = "${rep(240, 30)}", [8] = "${rep(305, 30)}", [1] = "${rep(3, 30)}" } } }`
    for (const e of [edits, { ...edits, allowCrafting: { 2: false } }, { ...edits, useChainsNo: [10] }, { ...edits, typedPrices: { 8: 77 } }]) {
      for (const buyMade of [false, true]) {
        const out = runLua([CORE, favLuaOf(e), api], `
          local fav = BavvbScanFavorites
          local book = BavvbScanFavCore.priceBook(fav, nil, BavvbScanApi, "Alliance")
          local inter = BavvbScanFavCore.intermediates(fav, book.price, ${buyMade})
          local o = {}
          for _, rid in ipairs({10, 12, 13}) do
            local h = BavvbScanFavCore.costHistory(fav, BavvbScanApi, "Alliance", rid, ${buyMade})
            o[#o + 1] = { now = BavvbScanFavCore.recipe(fav, book.price, inter, rid).cheapest, avg = h.avg, low = h.low, hours = h.hours, of = h.of }
          end
          return o`) as { now: number; avg: number; low: number; hours: number; of: number }[]
        for (const r of out) {
          expect(r.now).toBeGreaterThan(0)
          expect(r.avg).toBeCloseTo(r.now, 6)
          expect(r.low).toBeCloseTo(r.now, 6)
          expect([r.hours, r.of]).toEqual([30, 30])
        }
      }
    }
  })

  it('average over the priced hours, low = their 10th percentile; hours without a price left out; under 24 priced hours no figures', () => {
    // Potion: 2 Herb per craft. Herb 10, 20, ... 300 over 30 hours, then one hour without a price.
    const herb = Array.from({ length: 30 }, (_, i) => (i + 1) * 10).join(',') + ','
    const api = (n: number, list: string) => `BavvbScanApi = { Alliance = { house = 111, t = 1000, items = {}, hours = ${hoursLua(n)}, hourly = { [8] = "${list}" } } }`
    const run = (a: string) => runLua([CORE, favLuaOf(edits), a], `
      local h = BavvbScanFavCore.costHistory(BavvbScanFavorites, BavvbScanApi, "Alliance", 13, false)
      return h and { avg = h.avg, low = h.low, hours = h.hours, of = h.of } or { none = true }`)
    const full = run(api(31, herb))
    expect(full.hours).toBe(30)
    expect(full.of).toBe(31)
    expect(full.avg).toBeCloseTo(2 * 155, 6) // mean of 10..300 = 155, x2 Herb
    expect(full.low).toBeCloseTo(2 * 39, 6) // 10th percentile of 10..300: (30 - 1) x 0.1 = 2.9 -> 30 + 0.9 x 10
    const thin = run(api(23, rep(50, 23)))
    expect(thin).toEqual({ hours: 23, of: 23 })
    expect(run('BavvbScanApi = { Alliance = { house = 111, t = 1000, items = {} } }')).toEqual({ none: true })
  })
})

// ---------- Josh's real files ----------
const WTF = 'F:/World of Warcraft/_forever_'
const realFiles = {
  save: resolve(ROOT, 'data/private/shuffle-edits.json'),
  scan: `${WTF}/WTF/Account/1120039#2/SavedVariables/BavvbScan.lua`,
  api: `${WTF}/Interface/AddOns/BavvbScan/ApiPrices.lua`,
}
const haveReal = Object.values(realFiles).every((f) => existsSync(f))

describe.skipIf(!haveReal)('FavCore.lua on Josh\'s favorites, scan and API prices', () => {
  if (!haveReal) return
  const realGame: GameData = JSON.parse(readFileSync(resolve(ROOT, 'app/public/game-data.json'), 'utf8'))
  const edits = normalizeEdits(JSON.parse(readFileSync(realFiles.save, 'utf8'))).edits
  const raw = readFileSync(realFiles.scan)
  const scanText = raw.toString('latin1')
  const api = readFileSync(realFiles.api, 'utf8')
  const scanTime = readBavvbScan(raw).scanTime

  it('as the files stand', () => {
    const r = compare(realGame, edits, raw, scanText, api)
    expect(r.recipes).toBeGreaterThan(0)
  }, 30000)
  it('with the scan newer than the API', () => {
    compare(realGame, edits, raw, scanText, api, scanTime - 3600)
  }, 30000)
})

// ---------- the shopping list's profit check and price caps (FavCore.checkList) ----------
describe('FavCore.checkList: % return on cost and max prices', () => {
  const base: Edits = { ...emptyEdits(), deTable: [band], favorites: { groups: [{ id: 'g', name: 'A', recipes: [10, 12, 13] }] }, settings: { importColumn: 2 } }
  const scan = readBavvbScan(new TextEncoder().encode(scanLua))
  const edits: Edits = { ...base, imports: scan.result.rows, importsInfo: { source: 'BavvbScan', at: new Date().toISOString(), count: 1, dataAt: new Date(scan.scanTime * 1000).toISOString() } }
  const result = compute(game, config, edits, apiFromLua(apiLua, 'Alliance'))
  const favLua = exportLua(buildExport(game, result, edits, [band]), 0)
  const entries = [{ id: 10, count: 2 }, { id: 12, count: 1 }, { id: 13, count: 5 }]

  /** The rule written out again from the app's own prices: keep = cost x pct; factor = (exit value / (1 + pct) -
   *  vendor reagents) / AH reagents. `by` = a recipe's own %. */
  function expected(pct: number, by: Record<number, number> = {}) {
    const chained = new Set<number>()
    for (const e of entries) for (const g of game.recipes.find((r) => r.id === e.id)!.reagents) chained.add(g.item)
    const recipes: Record<string, unknown> = {}
    const caps: Record<string, number> = {}
    for (const e of entries) {
      const row = result.recipes.find((r) => r.recipe.id === e.id)!
      const value = row.bestValue
      const profit = row.profitBest
      const qty = new Map<number, number>()
      for (const g of row.recipe.reagents) {
        const inter = result.intermediates.get(g.item)
        if (inter && inter.source === 'Craft' && chained.has(g.item)) {
          for (const s of inter.recipe.reagents) qty.set(s.item, (qty.get(s.item) ?? 0) + (g.qty * s.qty) / inter.qtyMade)
        } else qty.set(g.item, (qty.get(g.item) ?? 0) + g.qty)
      }
      let fixed = 0, ah = 0, priced = value !== null
      for (const [id, q] of qty) {
        const p = result.prices(id)
        if (p.reagent === null) priced = false
        else if (p.vendorBuy !== null) fixed += q * p.reagent
        else ah += q * p.reagent
      }
      const p = (by[e.id] ?? pct) / 100
      const cost = value !== null && profit !== null ? value - profit : null
      const factor = priced && ah > 0 ? (value! / (1 + p) - fixed) / ah : null
      const flagged = profit === null || cost === null || profit < cost * p
      if (factor !== null && factor > 0 && !flagged) {
        for (const [id] of qty) {
          const p = result.prices(id)
          if (p.vendorBuy !== null) continue
          const cap = Math.floor(p.reagent! * factor)
          if (cap >= 1 && (caps[id] === undefined || cap < caps[id])) caps[id] = cap
        }
      }
      recipes[e.id] = { value, profit, flagged, factor }
    }
    return { recipes, caps }
  }

  const cases: [string, number, Record<number, number>][] = [['0%', 0, {}], ['10%', 10, {}], ['40%', 40, {}], ['10%, Robe at 60%', 10, { 12: 60 }]]
  for (const [label, pct, by] of cases) {
    it(`return ${label}`, () => {
      const ret = `{ pct = ${pct}, by = { ${Object.entries(by).map(([k, v]) => `[${k}] = ${v}`).join(', ')} } }`
      const got = runLua([CORE, favLua, scanLua, apiLua], `
        local res = BavvbScanFavCore.compute(BavvbScanFavorites, BavvbScanDB.scan, BavvbScanApi, "Alliance")
        return BavvbScanFavCore.checkList(BavvbScanFavorites, res.book.price, res.inter, ${toLuaEntries(entries)}, ${ret})`)
      const want = expected(pct, by)
      for (const [id, w] of Object.entries(want.recipes) as [string, any][]) {
        const g = got.recipes[id]
        same(g.value, w.value, `${id} value`)
        same(g.profit, w.profit, `${id} profit`)
        same(g.flagged, w.flagged, `${id} flagged`)
        same(g.factor, w.factor, `${id} factor`)
      }
      expect(got.caps).toEqual(want.caps)
      if (process.env.BAVVB_PRINT) console.log(label, JSON.stringify(got))
    })
  }

  it('session: crafts x profit per craft; paying every max price keeps the return on capped recipes', () => {
    const got = runLua([CORE, favLua, scanLua, apiLua], `
      local res = BavvbScanFavCore.compute(BavvbScanFavorites, BavvbScanDB.scan, BavvbScanApi, "Alliance")
      local entries = ${toLuaEntries(entries)}
      local check = BavvbScanFavCore.checkList(BavvbScanFavorites, res.book.price, res.inter, entries, 10)
      return { s = BavvbScanFavCore.session(check, entries), r = check.recipes }`)
    const row = (id: number) => result.recipes.find((r) => r.recipe.id === id)!
    const p10 = row(10).profitBest!, p12 = row(12).profitBest!, p13 = row(13).profitBest!
    same(got.s.expected, 2 * p10 + p12 + 5 * p13, 'expected')
    // a capped recipe keeps value x 10/110 per craft at its caps; one without caps keeps its own profit
    const at = (id: number, p: number) => (got.r[id].factor > 0 && !got.r[id].flagged ? (got.r[id].value * 0.1) / 1.1 : p)
    expect(got.r[10].atCaps ?? null).not.toBeNull()
    same(got.s.floor, 2 * at(10, p10) + at(12, p12) + 5 * at(13, p13), 'floor')
    expect(got.s.unpriced).toBe(0)
  })

  it('a capped search term puts the max price in gold in field 10', () => {
    const got = runLua([CORE], `return { BavvbScanFavCore.searchTermCapped("Rugged Leather", 40, 3250), BavvbScanFavCore.searchTermCapped("Cloth", 5, 12345), BavvbScanFavCore.searchTermCapped("X", 1, nil) }`)
    expect(got).toEqual(['"Rugged Leather";;;;;;;;;0.325;;#;;40', '"Cloth";;;;;;;;;1.2345;;#;;5', '"X";;;;;;;;;;;#;;1'])
    expect(got[0].split(';')[9]).toBe('0.325')
  })
})

describe('FavCore.checkList: the exit picked per recipe', () => {
  const base: Edits = { ...emptyEdits(), deTable: [band], favorites: { groups: [{ id: 'g', name: 'A', recipes: [10, 12, 13] }] }, settings: { importColumn: 2 } }
  const scan = readBavvbScan(new TextEncoder().encode(scanLua))
  const edits: Edits = { ...base, imports: scan.result.rows, importsInfo: { source: 'BavvbScan', at: new Date().toISOString(), count: 1, dataAt: new Date(scan.scanTime * 1000).toISOString() } }
  const result = compute(game, config, edits, apiFromLua(apiLua, 'Alliance'))
  const favLua = exportLua(buildExport(game, result, edits, [band]), 0)
  const row = (id: number) => result.recipes.find((r) => r.recipe.id === id)!

  it('AH for the Bag; AH for the Robe (binds on pickup) falls back to Disenchant; none picked = the best exit (2.43)', () => {
    const got = runLua([CORE, favLua, scanLua, apiLua], `
      local res = BavvbScanFavCore.compute(BavvbScanFavorites, BavvbScanDB.scan, BavvbScanApi, "Alliance")
      local entries = { { id = 10, count = 1 }, { id = 12, count = 1 }, { id = 13, count = 1 } }
      local picked = BavvbScanFavCore.checkList(BavvbScanFavorites, res.book.price, res.inter, entries, 10, { [10] = "AH", [12] = "AH" })
      local plain = BavvbScanFavCore.checkList(BavvbScanFavorites, res.book.price, res.inter, entries, 10, nil)
      return { picked = picked.recipes, plain = plain.recipes }`)
    expect(got.picked['10']).toMatchObject({ exit: 'AH', exits: ['Vendor', 'Disenchant', 'AH'] })
    same(got.picked['10'].value, row(10).ahValue, 'Bag AH value')
    same(got.picked['10'].profit, row(10).profitAH, 'Bag AH profit')
    expect(got.picked['12']).toMatchObject({ exit: 'Disenchant', exits: ['Vendor', 'Disenchant'] })
    same(got.picked['12'].profit, row(12).profitDE, 'Robe DE profit')
    expect(got.plain['10'].exit).toBe('AH') // can be disenchanted, but the AH pays more
    same(got.plain['10'].profit, row(10).profitBest, 'Bag best profit')
    expect(got.plain['12'].exit).toBe(row(12).bestExitName)
    expect(got.plain['13'].exit).toBe(row(13).bestExitName)
  })
})

// ---------- the crafting window BSF (Model.lua, Crafting.lua, Window.lua, MailStock.lua) with stand-ins for WoW's frame API ----------
const MODEL = readFileSync(resolve(ROOT, 'addon/BavvbScan/Model.lua'), 'utf8') // the calculations; loads first (the .toc)
const CRAFTING = readFileSync(resolve(ROOT, 'addon/BavvbScan/Crafting.lua'), 'utf8') // Craft next, the queue's count, BATCH DONE, the dialogs
const WINDOW = readFileSync(resolve(ROOT, 'addon/BavvbScan/Window.lua'), 'utf8') // BSF, after Crafting.lua
const MAIL = readFileSync(resolve(ROOT, 'addon/BavvbScan/MailStock.lua'), 'utf8')
const VENDOR = readFileSync(resolve(ROOT, 'addon/BavvbScan/VendorBuy.lua'), 'utf8')
const PRICESRC = readFileSync(resolve(ROOT, 'addon/BavvbScan/PriceSource.lua'), 'utf8')
const BOOK = readFileSync(resolve(ROOT, 'addon/BavvbScan/Book.lua'), 'utf8')
const SYNC = readFileSync(resolve(ROOT, 'addon/BavvbScan/CraftSync.lua'), 'utf8')
const SALES = readFileSync(resolve(ROOT, 'addon/BavvbScan/Sales.lua'), 'utf8')
export const WOW_STUBS = `
local frames = {}
BAVVB_FRAMES = frames
local function obj(kind)
  local o = { kind = kind, scripts = {}, shown = true, text = "" }
  return setmetatable(o, { __index = function(t, k)
    if k == "Show" then return function(self) self.shown = true end end
    if k == "Hide" then return function(self) self.shown = false; if self.scripts.OnHide then self.scripts.OnHide(self) end end end
    if k == "IsShown" then return function(self) return self.shown end end
    if k == "SetScript" then return function(self, name, fn) self.scripts[name] = fn end end
    if k == "HookScript" then return function(self, name, fn) -- hooks chain, as in the game
      local prev = self.scripts[name]
      self.scripts[name] = prev and function(...) prev(...); fn(...) end or fn
    end end
    if k == "SetText" then return function(self, s) self.text = s end end
    if k == "SetClampedToScreen" then return function(self, v) self.clamped = v end end
    if k == "GetText" then return function(self) return self.text end end
    if k == "GetParent" then return function(self) return self.parent end end
    if k == "Disable" then return function(self) self.disabled = true end end
    if k == "Enable" then return function(self) self.disabled = false end end
    if k == "SetParent" then return function(self, p) self.parent = p end end
    if k == "CreateFontString" or k == "CreateTexture" or k == "CreateLine" then return function(self) local r = obj("region"); r.parent = self; return r end end
    if k == "GetHeight" or k == "GetWidth" then return function() return 500 end end
    if k == "GetLeft" or k == "GetTop" then return function() return 100 end end
    if k:sub(1, 1):match("%l") then return nil end -- a field, not a method
    return function() end
  end })
end
function CreateFrame(kind, name, parent, template)
  local f = obj(kind)
  f.parent = parent
  f.shown = kind ~= "Frame" or name == nil
  frames[#frames + 1] = f
  if name then _G[name] = f end
  return f
end
UIParent = obj("UIParent")
GameTooltip = obj("GameTooltip")
ProfessionsFrame = obj("ProfessionsFrame")
ProfessionsFrame.CraftingPage = { CreateMultipleInputBox = { SetValue = function(_, v) BAVVB_AMOUNT = v end } }
function UnitFactionGroup() return BAVVB_FACTION or "Alliance" end
function UnitGUID() return "Player-1-ABC" end
time = function() return 1795480000 end
date = os.date
C_Timer = { After = function(_, fn) fn() end }
BAVVB_OPENED = {}
BAVVB_LEARNED = {}
C_TradeSkillUI = {
  GetBaseProfessionInfo = function() return { professionName = BAVVB_PROF } end,
  GetAllRecipeIDs = function() local o = {} for id in pairs(BAVVB_LEARNED) do o[#o + 1] = id end o[#o + 1] = 424242 return o end,
  GetRecipeInfo = function(id) return { recipeID = id, learned = BAVVB_LEARNED[id] or false } end,
  OpenRecipe = function(id) BAVVB_OPENED[#BAVVB_OPENED + 1] = id end,
  CraftRecipe = function(id, n) BAVVB_CRAFTS[#BAVVB_CRAFTS + 1] = { id, n } end,
}
BAVVB_CRAFTS = {}
BAVVB_T = 1000
function GetTime() return BAVVB_T end
BAVVB_BAGS = {}
C_Item = { GetItemCount = function(id) return BAVVB_BAGS[id] or 0 end }
-- a mailbox: BAVVB_INBOX = { { {id, count}, ... }, ... } (one table per mail)
BAVVB_INBOX = {}
function GetInboxNumItems() return #BAVVB_INBOX, #BAVVB_INBOX end
function GetInboxHeaderInfo(i) return nil, nil, nil, "s", 0, 0, 30, #BAVVB_INBOX[i] end
function GetInboxItem(i, a) local x = BAVVB_INBOX[i][a] if not x then return nil end return "n", x[1], nil, x[2] end
function BAVVB_EVENT(event, ...) for _, f in ipairs(frames) do if f.scripts.OnEvent then f.scripts.OnEvent(f, event, ...) end end end
local function plain(s) return ((s or ""):gsub("|c%x%x%x%x%x%x%x%x", ""):gsub("|r", "")) end
function BAVVB_PLAIN(s) return plain(s) end
`

describe('Crafting.lua: the queue, Craft next and the batch notice, from BSF (2.31: the old window is gone)', () => {
  const edits: Edits = { ...emptyEdits(), deTable: [band] }
  const result = compute(game, config, edits, null)
  const favLua = exportLua(buildExport(game, result, edits, [band]), 1795480000)
  const load = [WOW_STUBS, CORE, favLua, scanLua, apiLua, MAIL, MODEL, CRAFTING, WINDOW]
  // BSF's Queue tab: Craft next's label, the times under it, on/off; a click on it
  const QUEUE = `
    function BAVVB_QUEUE()
      BavvbScanDB.bsfTab = "queue"; BavvbScanBSFRefresh()
      local v = BavvbScanBSF.window().views.queue
      return { BAVVB_PLAIN(v.craft.label.text), BAVVB_PLAIN(v.craftTimes.text), v.craft.disabled and "off" or "on" }
    end
    function BAVVB_CRAFT() local v = BavvbScanBSF.window().views.queue; v.craft.onClick(v.craft) end`
  const T = (a: string, b: string) => `${a}     ·     ${b}` // BSF's two time lines on one line

  it('Craft next: one press = one order of the first craftable queued recipe; waits for it; moves on', () => {
    const out = runLua([...load, QUEUE], `
      local timers = {}
      C_Timer.After = function(d, fn) if d < 1 then fn() else timers[#timers + 1] = fn end end
      local CAN = { [10] = 0, [12] = 1 }
      C_Spell = { GetSpellInfo = function(id) return { castTime = ({ [10] = 5000, [12] = 3000 })[id] } end }
      local realCanMake = BavvbScanFavCore.canMake
      BavvbScanFavCore.canMake = function(_, rid) return CAN[rid] or 0 end
      BAVVB_PROF = "Tailoring"
      BAVVB_LEARNED = { [10] = true, [11] = true, [12] = true }
      BAVVB_EVENT("ADDON_LOADED", "Blizzard_Professions")
      BAVVB_EVENT("TRADE_SKILL_SHOW")
      BavvbScanShop().recipes = { { id = 10, count = 4 }, { id = 12, count = 2 } }
      local s = {}
      s.window = BavvbScanBSF.window():IsShown()          -- the profession opened BSF
      s.first = BAVVB_QUEUE()                              -- Bag can't be made: Robe, 1 of 2
      BAVVB_CRAFT()
      s.busy = BAVVB_QUEUE()
      BAVVB_CRAFT()                                        -- pressed again while crafting: nothing
      BAVVB_EVENT("UNIT_SPELLCAST_SUCCEEDED", "player", "c", 12)
      CAN[12] = 0
      s.none = BAVVB_QUEUE()
      CAN[10] = 9
      s.bag = BAVVB_QUEUE()
      BAVVB_CRAFT()
      BAVVB_EVENT("UNIT_SPELLCAST_FAILED", "player", "c", 10) -- moved: the order stopped
      s.failed = BAVVB_QUEUE()
      BAVVB_CRAFT()
      BAVVB_T = BAVVB_T + 30
      for _, fn in ipairs(timers) do fn() end             -- no word from the game for 30 s: free again
      s.stale = BAVVB_QUEUE()
      -- bags short, the rest in the mail: Robe x2 needs 8 Bolt + 2 Herb; bags 3 Bolt + 2 Herb, mail 10 Bolt
      BavvbScanFavCore.canMake = realCanMake
      BavvbScanDB.shop.recipes = { { id = 12, count = 2 } }
      BAVVB_BAGS = { [2] = 3, [8] = 2 }
      BAVVB_INBOX = { { {2, 10} } }
      BAVVB_EVENT("MAIL_SHOW"); BAVVB_EVENT("MAIL_INBOX_UPDATE"); BAVVB_EVENT("MAIL_CLOSED")
      BAVVB_BAGS = { [2] = 0, [8] = 2 }
      s.mail = BAVVB_QUEUE()
      BAVVB_PROF = "Alchemy"; BAVVB_EVENT("TRADE_SKILL_SHOW")
      s.other = BAVVB_QUEUE()
      s.crafts = BAVVB_CRAFTS
      s.recipes = BavvbScanDB.shop.recipes
      return s`)
    // cast times: Bag (10) 5 s, Robe (12) 3 s; queue Bag x4 + Robe x2 = 26 s
    expect(out.window).toBe(true)
    expect(out.first).toEqual(['Craft next:  Robe  x1 of 2', T('Next batch: 0:03', 'Whole queue: 0:26 · 2 recipes'), 'on'])
    expect(out.busy).toEqual(['Crafting Robe...  1 left', T('This batch: 0:03 left', 'Whole queue: 0:26 · 2 recipes'), 'off'])
    expect(out.none).toEqual(['Not enough reagents in your bags: see the reagents', 'Whole queue: 0:23 · 2 recipes', 'off'])
    expect(out.mail).toEqual(['Reagents in your mailbox: Bolt x8', 'Whole queue: 0:06 · 1 recipe', 'off'])
    expect(out.bag).toEqual(['Craft next:  Bag  x4', T('Next batch: 0:20', 'Whole queue: 0:23 · 2 recipes'), 'on'])
    expect(out.failed[2]).toBe('on')
    expect(out.stale[2]).toBe('on')
    expect(out.other).toEqual(['Nothing queued for Alchemy', 'Whole queue: 0:06 · 1 recipe', 'off'])
    expect(out.crafts).toEqual([[12, 1], [10, 4], [10, 4]])
    expect(out.recipes).toEqual([{ id: 12, count: 2 }])
  })

  it('Craft next makes a crafted reagent first (not counted off the queue); the queue counts held ones; Buy them switch', () => {
    const out = runLua([...load, QUEUE], `
      local timers = {}
      C_Timer.After = function(d, fn) if d < 1 then fn() else timers[#timers + 1] = fn end end
      BAVVB_PROF = "Tailoring"
      BAVVB_LEARNED = { [10] = true, [11] = true }
      BAVVB_EVENT("ADDON_LOADED", "Blizzard_Professions")
      BAVVB_EVENT("TRADE_SKILL_SHOW")
      -- Bag x2 needs 4 Bolt (crafted: 3 Cloth each) + 2 Thread; bags: 9 Cloth (enough for 3 Bolt), 2 Thread
      BavvbScanShop().recipes = { { id = 10, count = 2 } }
      BAVVB_BAGS = { [3] = 9, [4] = 2 }
      local s = { button = {} }
      local function btn() s.button[#s.button + 1] = BAVVB_QUEUE()[1] end
      local function line(item)
        BavvbScanModel.resetStock()
        for _, l in ipairs(BavvbScanModel.queueTotals(BavvbScanFavorites).need.buy) do if l.item == item then return { l.need, l.held, l.buy } end end
        return "none"
      end
      btn()                                                  -- Bolt x3 of 4, for Bag
      BAVVB_CRAFT()
      for _ = 1, 3 do BAVVB_EVENT("UNIT_SPELLCAST_SUCCEEDED", "player", "c", 11) end
      s.afterSub = BavvbScanDB.shop.recipes[1].count       -- still 2
      BAVVB_BAGS = { [2] = 3, [3] = 0, [4] = 2 }
      btn()                                                  -- Bag x1 of 2 (3 Bolt = one Bag)
      s.bolt, s.cloth = line(2), line(3)                     -- Bolt 3 held, Cloth for the last Bolt
      BavvbScanShop().buyMade = true                         -- Settings: crafted reagents bought
      s.boltBuy, s.clothBuy = line(2), line(3)
      BAVVB_BAGS = { [3] = 9, [4] = 2 }
      btn()                                                  -- nothing to make: Bolt is bought now
      s.crafts = BAVVB_CRAFTS
      return s`)
    expect(out.button[0]).toBe('Craft next:  Bolt  x3 of 4  (for Bag)')
    expect(out.afterSub).toBe(2)
    expect(out.button[1]).toBe('Craft next:  Bag  x1 of 2')
    expect(out.bolt).toEqual([3, 3, 0]) // need, from stock, buy
    expect(out.cloth).toEqual([3, 0, 3])
    expect(out.boltBuy).toEqual([4, 3, 1])
    expect(out.clothBuy).toBe('none')
    expect(out.button[2]).toBe('Not enough reagents in your bags: see the reagents')
    expect(out.crafts).toEqual([[11, 3]])
  })

  it('batch notice: BATCH DONE with the next order on its button after the bags update; BATCH STOPPED; hides on the next order', () => {
    const out = runLua(load, `
      C_Timer.After = function(d, fn) if d < 2 then fn() end end
      BAVVB_PROF = "Tailoring"
      BAVVB_LEARNED = { [10] = true, [11] = true }
      BAVVB_EVENT("ADDON_LOADED", "Blizzard_Professions")
      BAVVB_EVENT("TRADE_SKILL_SHOW")
      BavvbScanShop().recipes = { { id = 10, count = 2 } }
      BAVVB_BAGS = { [3] = 12, [4] = 2 }
      local N
      local function state() N = BavvbScanCraftNotice return { N.shown, BAVVB_PLAIN(N.title.text), BAVVB_PLAIN(N.sub.text), BAVVB_PLAIN(N.go.text), N.go.disabled and "off" or "on", BAVVB_PLAIN(N.line.text) } end
      local s = {}
      BavvbScanCraftNextNow()                               -- Bolt x4 for Bag
      for _ = 1, 4 do BAVVB_EVENT("UNIT_SPELLCAST_SUCCEEDED", "player", "c", 11) end
      s.done = state()                                      -- bags not updated yet: nothing to craft
      BAVVB_BAGS = { [2] = 4, [4] = 2 }
      BAVVB_EVENT("BAG_UPDATE_DELAYED")
      s.bags = state()
      N.go.scripts.OnClick(N.go)                           -- Craft next from the notice: Bag x2, notice hides
      s.hidden = N.shown
      BAVVB_EVENT("UNIT_SPELLCAST_SUCCEEDED", "player", "c", 10)
      BAVVB_EVENT("UNIT_SPELLCAST_INTERRUPTED", "player", "c", 10)
      s.stopped = state()
      BAVVB_EVENT("TRADE_SKILL_CLOSE")                      -- the profession closes: the notice goes too
      s.afterClose = N.shown
      s.crafts = BAVVB_CRAFTS
      return s`)
    expect(out.done.slice(0, 3)).toEqual([true, 'BATCH DONE', '4 x Bolt made for Bag'])
    expect(out.bags).toEqual([true, 'BATCH DONE', '4 x Bolt made for Bag', 'Craft next: Bag x2', 'on', 'Queue: 1 recipe, 2 crafts left'])
    expect(out.hidden).toBe(false)
    expect(out.stopped.slice(0, 3)).toEqual([true, 'BATCH STOPPED', '1 x Bag made of 2'])
    expect(out.afterClose).toBe(false)
    expect(out.crafts).toEqual([[11, 4], [10, 2]])
  })

  it('FavCore: Buy them prices every crafted reagent at its buy price, as Allow crafting off for all', () => {
    const edits: Edits = { ...emptyEdits(), deTable: [band], favorites: { groups: [{ id: 'g', name: 'A', recipes: [10, 12] }] } }
    const scan = readBavvbScan(new TextEncoder().encode(scanLua))
    const e2: Edits = { ...edits, allowCrafting: { 2: false }, imports: scan.result.rows, importsInfo: { source: 'BavvbScan', at: new Date().toISOString(), count: 1, dataAt: new Date(scan.scanTime * 1000).toISOString() } }
    const off = compute(game, config, e2, apiFromLua(apiLua, 'Alliance'))
    const fav = exportLua(buildExport(game, compute(game, config, { ...e2, allowCrafting: {} }, apiFromLua(apiLua, 'Alliance')), { ...e2, allowCrafting: {} }, [band]), 0)
    const got = runLua([CORE, fav, scanLua, apiLua], `
      local book = BavvbScanFavCore.priceBook(BavvbScanFavorites, BavvbScanDB.scan, BavvbScanApi, "Alliance")
      local inter = BavvbScanFavCore.intermediates(BavvbScanFavorites, book.price, true)
      local made = BavvbScanFavCore.intermediates(BavvbScanFavorites, book.price)
      local bag = BavvbScanFavCore.recipe(BavvbScanFavorites, book.price, inter, 10)
      local list = BavvbScanFavCore.shopping(BavvbScanFavorites, inter, { { id = 10, count = 2 } })
      return { cheapest = bag.cheapest, off = bag.lines[1].craft.off, source = inter[2].source, madeSource = made[2].source, first = #BavvbScanFavCore.makeFirst(BavvbScanFavorites, inter, { { id = 10, count = 2 } }, 10, function() return 0 end), list = list.buy }`)
    expect(got.madeSource).toBe('Craft')
    expect(got.source).toBe('Buy')
    expect(got.off).toBe('setting')
    same(got.cheapest, off.recipes.find((r) => r.recipe.id === 10)!.cheapest, 'Bag cheapest with Bolt bought')
    expect(got.first).toBe(0)
    expect(got.list).toEqual([{ item: 2, name: 'Bolt', qty: 4 }])
  })

  it('crafting time: measured gap between crafts replaces the cast time; the batch counts down with the cast', () => {
    const out = runLua(load, `
      C_Timer.After = function(d, fn) if d < 1 then fn() end end
      BavvbScanFavCore.canMake = function() return 9 end
      C_Spell = { GetSpellInfo = function() return { castTime = 3000 } end }
      BAVVB_CAST = nil
      UnitCastingInfo = function() if BAVVB_CAST then return "Robe", "", 0, 0, BAVVB_CAST * 1000, true, 1, 12 end end
      BAVVB_PROF = "Tailoring"
      BAVVB_LEARNED = { [12] = true }
      BAVVB_EVENT("ADDON_LOADED", "Blizzard_Professions")
      BAVVB_EVENT("TRADE_SKILL_SHOW")
      BavvbScanShop().recipes = { { id = 12, count = 5 } }
      local s = {}
      local function info() BavvbScanCraftStatus(); local a, b = BavvbScanCraftTimes(); return (a and (a .. string.char(10)) or "") .. b end
      s.before = info()             -- 5 x 3 s cast time
      BavvbScanCraftNextNow()
      BAVVB_T = BAVVB_T + 3; BAVVB_EVENT("UNIT_SPELLCAST_SUCCEEDED", "player", "c", 12)
      BAVVB_T = BAVVB_T + 4; BAVVB_EVENT("UNIT_SPELLCAST_SUCCEEDED", "player", "c", 12) -- 4 s apart: measured
      BAVVB_CAST = BAVVB_T + 2.5                            -- the third craft: 2.5 s to go
      s.running = info()
      return s`)
    expect(out.before).toBe('Next batch: 0:15\nWhole queue: 0:15 · 1 recipe')
    // 3 left: 2.5 s on this cast + 2 x 4 s measured = 10.5 s
    expect(out.running).toBe('This batch: 0:11 left\nWhole queue: 0:11 · 1 recipe')
  })

  it('the queue: added, counted down by finished crafts (only the player\'s), bags + mail, Make list; a finished recipe leaves', () => {
    const out = runLua(load, `
      local made = {}
      Auctionator = { API = { v1 = { CreateShoppingList = function(caller, name, terms) made[#made + 1] = { caller = caller, name = name, terms = terms } end } } }
      local printed = {}
      print = function(s) printed[#printed + 1] = s end
      C_Timer.After = function(d, fn) if d < 1 then fn() end end -- the 3 s / 5 s "again" resets must not fire at once
      BAVVB_PROF = "Tailoring"
      BAVVB_LEARNED = { [10] = true, [11] = true, [12] = true }
      BAVVB_EVENT("ADDON_LOADED", "Blizzard_Professions")
      BAVVB_EVENT("TRADE_SKILL_SHOW")
      local M = BavvbScanModel
      local o = {}
      BavvbScanShop().exits[10] = "Disenchant" -- under its margin there: no max price, so Make list asks for the full amounts
      o.msgs = { M.queueAdd(10, 4, "Bag"), M.queueAdd(12, 2, "Robe"), M.queueAdd(10, 1, "Bag") }
      BAVVB_EVENT("UNIT_SPELLCAST_SUCCEEDED", "player", "cast-1", 10)
      BAVVB_EVENT("UNIT_SPELLCAST_SUCCEEDED", "target", "cast-2", 10) -- someone else: ignored
      o.bags = BavvbScanShop().recipes[1].count
      -- 7 Cloth in the bags, a mail with 5 Cloth + 1 Herb
      BAVVB_BAGS = { [3] = 7 }
      BAVVB_INBOX = { { {3, 5}, {8, 1} } }
      BAVVB_EVENT("MAIL_SHOW"); BAVVB_EVENT("MAIL_INBOX_UPDATE"); BAVVB_EVENT("MAIL_CLOSED")
      BAVVB_INBOX = {}
      BAVVB_EVENT("MAIL_INBOX_UPDATE") -- after closing: not read (the client may report an empty inbox)
      BavvbScanShop().recipes[1].count = 3
      M.resetStock()
      local q = M.queueTotals(BavvbScanFavorites)
      local function line(item) for _, l in ipairs(q.need.buy) do if l.item == item then return { l.need, l.where.bags, l.where.here, l.buy, l.get } end end end
      o.cloth, o.herb = line(3), line(8)
      local note, asked = M.makeList()
      if asked then note = M.makeList(true) end              -- held back when a recipe is under its margin
      o.note = BAVVB_PLAIN(note)
      -- two crafts of the Robe finish: it leaves the queue
      BAVVB_EVENT("UNIT_SPELLCAST_SUCCEEDED", "player", "c", 12); BAVVB_EVENT("UNIT_SPELLCAST_SUCCEEDED", "player", "c", 12)
      o.made, o.printed, o.recipes, o.mail = made, printed, BavvbScanDB.shop.recipes, BavvbScanDB.mailStock["Player-1-ABC"]
      return o`)
    expect(out.msgs).toEqual(['Queued 4 x Bag.', 'Queued 2 x Robe.', 'Queued 1 more Bag (now 5).'])
    expect(out.bags).toBe(4) // 5 - 1: the player's craft only
    expect(out.mail).toMatchObject({ items: { 3: 5, 8: 1 } })
    // Bag x3 + Robe x2 need Bolt 3x2 + 2x4 = 14 -> crafted from Cloth (14 x 3 = 42 Cloth), Thread 3, Herb 2
    expect(out.cloth).toEqual([42, 7, 5, 30, 5]) // need, bags, mail, buy, get (from the mail)
    expect(out.herb).toEqual([2, 0, 1, 1, 1])
    expect(out.note).toMatch(/^Made "/)
    expect(out.made).toHaveLength(1)
    const terms = out.made[0].terms.map((t: string) => t.split(';'))
    expect(terms.map((t: string[]) => [t[0], t[13]])).toEqual([['"Cloth"', '30'], ['"Herb"', '1']])
    expect(out.recipes).toEqual([{ id: 10, count: 3 }])
    expect(out.printed.some((s: string) => s.includes('Robe: queue done'))).toBe(true)
  })

  it('a vendor item bought on the AH instead (Rune Thread, 2.28): on the reagent lines with its fixed max price, on the list, not a vendor line', () => {
    const out = runLua(load, `
      BavvbScanAHInstead[4] = 50 -- the test's Thread, at most 50c
      C_Timer.After = function(d, fn) if d < 1 then fn() end end
      BAVVB_PROF = "Tailoring"
      BAVVB_LEARNED = { [10] = true, [11] = true, [12] = true }
      BAVVB_EVENT("ADDON_LOADED", "Blizzard_Professions")
      BAVVB_EVENT("TRADE_SKILL_SHOW")
      local made = {}
      Auctionator = { API = { v1 = { CreateShoppingList = function(caller, name, terms) made[#made + 1] = terms end } } }
      BavvbScanShop().recipes = { { id = 10, count = 3 }, { id = 12, count = 2 } }
      local M = BavvbScanModel
      local q = M.queueTotals(BavvbScanFavorites)
      local o = { onBuy = 0, onVendor = 0, cap = q.check.caps[4] }
      for _, l in ipairs(q.need.buy) do if l.item == 4 then o.onBuy = o.onBuy + 1 end end
      for _, l in ipairs(q.need.vendor) do if l.item == 4 then o.onVendor = o.onVendor + 1 end end
      o.vendorLines = #q.need.vendor
      local note, asked = M.makeList()
      if asked then note = M.makeList(true) end
      o.note, o.terms = BAVVB_PLAIN(note), made[1]
      return o`)
    expect(out.onBuy).toBe(1) // once, on the reagent lines
    expect(out.onVendor).toBe(0)
    expect(out.vendorLines).toBe(0) // it was the only vendor item
    expect(out.cap).toBe(50)
    expect(out.note).toMatch(/^Made "/)
    const t = out.terms.map((x: string) => x.split(';')).find((x: string[]) => x[0] === '"Thread"')
    expect(t[9]).toBe('0.005') // 50c in gold
  })

  it('Make list (2.32): shift-click lists every line at its full Buy amount; List all n does one reagent until the next plain Make list', () => {
    const out = runLua(load, `
      C_Timer.After = function(d, fn) if d < 1 then fn() end end
      BAVVB_PROF = "Tailoring"
      BAVVB_LEARNED = { [10] = true, [11] = true, [12] = true }
      BAVVB_EVENT("ADDON_LOADED", "Blizzard_Professions")
      BAVVB_EVENT("TRADE_SKILL_SHOW")
      local made = {}
      Auctionator = { API = { v1 = { CreateShoppingList = function(caller, name, terms) made[#made + 1] = terms end } } }
      BavvbScanShop().recipes = { { id = 10, count = 3 }, { id = 12, count = 2 } }
      BavvbScanDB.listStock = false
      BavvbScanFavCore.unitsUnder = function() return 1 end -- the last prices had 1 unit under every max price
      BavvbScanAHInstead[3], BavvbScanAHInstead[8] = 1000, 1000 -- max prices for Cloth and Herb (the fixture's exits are unpriced)
      local M = BavvbScanModel
      local function qty(name)
        for _, t in ipairs(made[#made]) do
          local f = {}
          for x in (t .. ";"):gmatch("([^;]*);") do f[#f + 1] = x end
          if f[1] == '"' .. name .. '"' then return tonumber(f[#f]) end
        end
      end
      local q = M.queueTotals(BavvbScanFavorites)
      local lines = {}
      for _, l in ipairs(q.need.buy) do if l.buy > 1 and q.check.caps[l.item] then lines[#lines + 1] = l end end
      local a, b = lines[1], lines[2]
      local function mk(full) local n, asked = M.makeList(nil, full); if asked then n = M.makeList(true, full) end; return BAVVB_PLAIN(n) end
      local o = { a = a.buy, b = b and b.buy }
      o.plainNote = mk(); o.plain = { qty(a.name), b and qty(b.name) }
      o.fullNote = mk(true); o.full = { qty(a.name), b and qty(b.name) }
      o.oneNote = mk(a.item); o.one = { qty(a.name), b and qty(b.name) }
      mk(); o.again = { qty(a.name) }
      return o`)
    expect(out.plain[0]).toBe(1) // cut to what the last prices had
    expect(out.plainNote).toMatch(/cut to what's listed under the max price \(shift-click: full amounts\)/)
    expect(out.full[0]).toBe(out.a)
    expect(out.fullNote).toMatch(/Full amounts \(no cut\)/)
    expect(out.one[0]).toBe(out.a)
    if (out.b != null) { expect(out.full[1]).toBe(out.b); expect(out.one[1]).toBe(1) }
    expect(out.oneNote).toMatch(/Full amount: /)
    expect(out.again[0]).toBe(1) // a plain Make list cuts it again
  })

  it('Queue max prices (2.35): the lowest recipe cap, but never under the dearest unit the queued crafts buy', () => {
    const out = runLua(load, `
      C_Timer.After = function(d, fn) if d < 1 then fn() end end
      -- Cloth in 3-unit steps of 1c from 90c: Bolt (3 Cloth) takes the 90c ones, Bag (2 Bolts = 6 Cloth) the 91c and 92c
      BavvbScanDB.scan.items[3] = "3:270,3:273,3:276,3:279,3:282,3:285"
      BAVVB_PROF = "Tailoring"
      BAVVB_LEARNED = { [10] = true, [11] = true, [12] = true }
      BAVVB_EVENT("ADDON_LOADED", "Blizzard_Professions")
      BAVVB_EVENT("TRADE_SKILL_SHOW")
      local M = BavvbScanModel
      local function run(keepBolt)
        local shop = BavvbScanShop()
        shop.recipes = { { id = 11, count = 1 }, { id = 10, count = 1 } }
        shop.retBy = { [11] = keepBolt }
        shop.exits = { [10] = "AH" } -- Bag on its AH price (the fixture's Disenchant is unpriced)
        M.resetStock()
        local q = M.queueTotals(BavvbScanFavorites)
        local wb, wg = q.check.recipes[11].walk, q.check.recipes[10].walk
        local cloth
        for _, l in ipairs(q.need.buy) do if l.item == 3 then cloth = l end end
        return { cap = q.check.caps[3], boltN = wb and wb.n, bolt = wb and wb.caps[3], bag = wg and wg.caps[3], buy = cloth and cloth.buy,
          under = BavvbScanFavCore.unitsUnder(q.res.book.listings(3), q.check.caps[3]) }
      end
      return { tight = run(950), loose = run(10) }`)
    // Bolt's margin ends after its first craft (the 90c Cloth): its own cap is 90c
    expect(out.tight.boltN).toBe(1)
    expect(out.tight.bolt).toBe(90)
    // the list still covers the 91c and 92c Cloth the queued Bag craft buys (2.34 listed 3 of 9: cap 90c)
    expect(out.tight.cap).toBe(92)
    expect(out.tight.buy).toBe(9)
    expect(out.tight.under).toBeGreaterThanOrEqual(out.tight.buy)
    // with room on both recipes the lowest recipe cap stands (it is above what the queue buys)
    expect(out.loose.cap).toBe(Math.min(out.loose.bolt, out.loose.bag))
    expect(out.loose.cap).toBeGreaterThanOrEqual(92)
  })

  it('Raw list (2.34): every Stock material short of its target at the full shortfall, no max price, no queue lines, its own list name', () => {
    const out = runLua(load, `
      local made = {}
      Auctionator = { API = { v1 = { CreateShoppingList = function(caller, name, terms) made[#made + 1] = { name = name, terms = terms } end } } }
      print = function() end
      C_Timer.After = function(d, fn) if d < 1 then fn() end end
      BavvbScanApi.Alliance.week = { [3] = 95, [8] = 300 }
      local F = BavvbScanFavorites
      local robe = F.recipes[12].product
      BavvbScanHeld = function(id) return ({ [3] = 20, [8] = 2, [robe] = 1 })[id] or 0 end
      BavvbScanDB = BavvbScanDB or {}
      BavvbScanDB.stockSeedVersion = 2
      BavvbScanDB.stockTargets = { [3] = { n = 50, k = "m", t = 5 }, [8] = { n = 0, k = "m", t = 5, auto = true },
        [robe] = { n = 3, k = "c", t = 5, cover = 2 } }
      BavvbScanDB.listStock = false -- Make list's switch; the raw list ignores it
      BavvbScanFavCore.unitsUnder = function() return 1 end -- would cut a Make list; the raw list ignores it
      BAVVB_PROF = "Tailoring"
      BAVVB_LEARNED = { [10] = true, [11] = true, [12] = true }
      BAVVB_EVENT("ADDON_LOADED", "Blizzard_Professions")
      BAVVB_EVENT("TRADE_SKILL_SHOW")
      local M = BavvbScanModel
      BavvbScanShop().recipes = { { id = 10, count = 3 } } -- queue lines must not appear
      M.resetStock()
      local want, n = {}, 0
      for _, l in ipairs(M.stockLines(F, M.queueTotals(F).need).m) do if l.short > 0 then want['"' .. l.name .. '"'] = l.short; n = n + 1 end end
      local note = BAVVB_PLAIN(M.rawList())
      local capped, same, count = 0, true, 0
      for _, t in ipairs(made[#made].terms) do
        local f = {}
        for x in (t .. ";"):gmatch("([^;]*);") do f[#f + 1] = x end
        if f[10] ~= "" then capped = capped + 1 end
        if want[f[1]] ~= tonumber(f[#f]) then same = false end
        count = count + 1
      end
      return { note = note, name = made[#made].name, list = BavvbScanShop().name, capped = capped, same = same, count = count, n = n }`)
    expect(out.n).toBeGreaterThan(0)
    expect(out.count).toBe(out.n)
    expect(out.same).toBe(true)
    expect(out.capped).toBe(0)
    expect(out.name).toBe(out.list + ' raw')
    expect(out.note).toMatch(/short of target, full amounts, no max prices/)
  })

  it('Stock (2.19/2.20): covers set material targets; held across both accounts; Make list at the cap; Restock; the target dialog, Add to Stock, Add material', () => {
    const out = runLua(load, `
      local made = {}
      Auctionator = { API = { v1 = { CreateShoppingList = function(caller, name, terms) made[#made + 1] = terms end } } }
      local asked
      StaticPopupDialogs = {}
      StaticPopup_Show = function(which, text, _, data) asked = { which = which, text = text, data = data } end
      print = function() end
      C_Timer.After = function(d, fn) if d < 1 then fn() end end -- Make list's 5 s "again" reset must not fire at once
      BavvbScanApi.Alliance.week = { [3] = 95, [8] = 300 } -- 7-day prices of Cloth and Herb
      local F = BavvbScanFavorites
      local robe, bag = F.recipes[12].product, F.recipes[10].product
      local function per(rid, item) for _, g in ipairs(F.recipes[rid].reagents) do if g[1] == item then return g[2] end end return 0 end
      -- the pool: own counts plus the other account's (CraftSync.lua's BavvbScanHeld)
      BavvbScanHeld = function(id) return ({ [3] = 20, [8] = 2, [robe] = 1 })[id] or 0 end
      BavvbScanDB = BavvbScanDB or {}
      BavvbScanDB.stockSeedVersion = 2
      -- Robe: keep 3, cover 2 crafts; Bag: keep 2, cover 1; Herb from the covers; Cloth its own 50; one removed
      BavvbScanDB.stockTargets = { [3] = { n = 50, k = "m", t = 5 }, [8] = { n = 0, k = "m", t = 5, auto = true },
        [robe] = { n = 3, k = "c", t = 5, cover = 2 }, [bag] = { n = 2, k = "c", t = 5, cover = 1 }, [999999] = { n = 0, k = "m", t = 6 } }
      BAVVB_PROF = "Tailoring"
      BAVVB_LEARNED = { [10] = true, [11] = true, [12] = true }
      BAVVB_EVENT("ADDON_LOADED", "Blizzard_Professions")
      BAVVB_EVENT("TRADE_SKILL_SHOW")
      local M = BavvbScanModel
      local function lines() M.resetStock(); return M.stockLines(F, M.queueTotals(F).need) end
      local function find(ls, id) for _, l in ipairs(ls) do if l.id == id then return l end end end
      local function four(l) return l and { l.target, l.held, l.short, l.cover or -1 } or "none" end
      local o = { herbPer = per(12, 8) * 2 + per(10, 8) * 1 }
      local L = lines()
      o.robe, o.bag, o.cloth = four(find(L.c, robe)), four(find(L.c, bag)), four(find(L.m, 3))
      local herb = find(L.m, 8)
      o.herb = { herb.target, herb.held }
      o.herbParts = {}
      for _, p in ipairs(herb.parts or {}) do o.herbParts[#o.herbParts + 1] = p.name .. " x" .. p.cover end
      o.gone = find(L.m, 999999) == nil
      -- + on the Robe's cover: one craft more; - back
      M.stepCover(robe, 1)
      o.coverUp = BavvbScanDB.stockTargets[robe].cover
      o.herbAfterUp = find(lines().m, 8).target
      M.stepCover(robe, -1)
      o.coverBack = BavvbScanDB.stockTargets[robe].cover
      local note = M.makeList() -- an empty queue: Stock's lines alone
      o.emptyTerms, o.emptyNote = made[1], BAVVB_PLAIN(note)
      -- the units listed under a cap: Cloth is "20:2000,5:450,1:5000" (20 at 1s, 5 at 90c, 1 at 50s)
      local U = BavvbScanFavCore.unitsUnder
      o.under = { U("20:2000,5:450,1:5000", 95), U("20:2000,5:450,1:5000", 100), U("20:2000,5:450,1:5000", 80), tostring(U(nil, 95)) }
      -- the queue needs 1 Robe: its Cloth doesn't count as stock; the Robe it makes counts toward the target
      BavvbScanShop().recipes = { { id = 12, count = 1 } }
      for _, l in ipairs(M.queueTotals(F).need.buy) do if l.item == 3 then o.clothNeed = l.need end end
      L = lines()
      o.qCloth, o.qRobe = four(find(L.m, 3)), four(find(L.c, robe))
      made = {}
      local _, asked2 = M.makeList()
      if asked2 then M.makeList(true) end
      o.terms = made[1]
      -- Stock off (Settings): the list has only the queue's reagents
      BavvbScanDB.listStock = false
      made = {}
      local _, asked3 = M.makeList()
      if asked3 then M.makeList(true) end
      o.termsNoStock = made[1]
      BavvbScanDB.listStock = nil
      o.queueMsg = BAVVB_PLAIN((M.restock(true)))              -- Restock, the full shortfall
      o.recipes = BavvbScanShop().recipes
      -- a target: Cloth to 12, then blank = from the covers; 0 removes
      BavvbScanAskTarget(3, "m", "Cloth")
      o.which, o.text = asked.which, asked.text
      asked.data.set("12")
      o.clothT = BavvbScanDB.stockTargets[3].n
      BavvbScanAskTarget(3, "m", "Cloth"); asked.data.set("")
      o.clothAuto = BavvbScanDB.stockTargets[3].auto == true
      BavvbScanAskTarget(3, "m", "Cloth"); asked.data.set("0")
      o.clothGone = find(lines().m, 3) == nil
      -- a crafted target keeps its cover
      BavvbScanAskTarget(robe, "c", "Robe"); asked.data.set("4")
      o.robeT = BavvbScanDB.stockTargets[robe].n .. "/" .. BavvbScanDB.stockTargets[robe].cover
      -- Add to Stock (Crafts right-click / the panel's button): in at 5, cover 0; already in: its target asked
      BavvbScanDB.stockTargets[bag] = nil
      asked = nil
      BavvbScanAddToStock(bag, "c", "Bag")
      o.bagT = BavvbScanDB.stockTargets[bag]
      o.bagAsked = asked ~= nil
      BavvbScanAddToStock(bag, "c", "Bag")
      o.bagAgain = asked and asked.text
      -- Add material: a shift-clicked link or a typed name, then the target
      asked = nil
      BavvbScanStockPick("|cffffffff|Hitem:3::::::::|h[Cloth]|h|r")
      o.pickLink = asked and asked.text
      asked.data.set("7")
      o.clothBack = BavvbScanDB.stockTargets[3].n .. BavvbScanDB.stockTargets[3].k
      asked = nil
      BavvbScanStockPick("no such thing")
      o.pickNone = asked == nil
      return o`)
    // crafted: Robe 3 / held 1 / 2 to craft / cover 2; Bag 2 / 0 / 2 / cover 1
    expect(out.robe).toEqual([3, 1, 2, 2])
    expect(out.bag).toEqual([2, 0, 2, 1])
    // materials: Cloth its own 50, 20 held, 30 to buy; Herb from the covers (Robe 2 crafts + Bag 1), 2 held
    expect(out.cloth).toEqual([50, 20, 30, -1])
    expect(out.herbPer).toBeGreaterThan(0)
    expect(out.herb).toEqual([out.herbPer, 2])
    expect(out.herbParts).toContain('Robe x2')
    expect(out.gone).toBe(true)
    expect(out.coverUp).toBe(3)
    expect(out.herbAfterUp).toBeGreaterThan(out.herbPer)
    expect(out.coverBack).toBe(2)
    // Make list asks only for what is listed under the cap: 30 short, but only 5 Cloth at 95c or less
    expect(out.under).toEqual([5, 25, 0, 'nil'])
    expect(out.emptyTerms.map((t: string) => t.split(';')).filter((t: string[]) => t[0] === '"Cloth"').map((t: string[]) => [t[9], t[13]])).toEqual([['0.0095', '5']])
    expect(out.emptyNote).toMatch(/1 cut to what's listed under the max price/)
    // with the Robe queued: the queue's Cloth use is not stock; the Robe it makes counts (1 held + 1 queued)
    expect(out.qCloth).toEqual([50, 20, 30 + out.clothNeed, -1])
    expect(out.qRobe).toEqual([3, 1, 1, 2])
    // the queue's Cloth line comes first; Stock's gets what is left of the 5 under 95c (never more in total)
    expect(out.termsNoStock.length).toBeLessThan(out.terms.length)
    for (const t of out.termsNoStock) expect(out.terms).toContain(t) // the queue's lines, unchanged; Stock's lines gone
    const clothUnits = out.terms.map((t: string) => t.split(';')).filter((t: string[]) => t[0] === '"Cloth"' && t[9] === '0.0095').map((t: string[]) => Number(t[13]))
    expect(clothUnits.reduce((a: number, b: number) => a + b, 0)).toBeLessThanOrEqual(5)
    expect(out.recipes).toEqual([{ id: 12, count: 2 }, { id: 10, count: 2 }])
    expect(out.which).toBe('BAVVBSCAN_TARGET')
    expect(out.text).toMatch(/Stock target for Cloth.*blank = from the covers/s)
    expect(out.clothT).toBe(12)
    expect(out.clothAuto).toBe(true)
    expect(out.clothGone).toBe(true)
    expect(out.robeT).toBe('4/2')
    expect(out.bagT).toMatchObject({ n: 5, k: 'c', cover: 0 })
    expect(out.bagAsked).toBe(false)
    expect(out.bagAgain).toMatch(/Stock target for Bag/)
    expect(out.pickLink).toMatch(/Stock target for Cloth/)
    expect(out.clothBack).toBe('7m')
    expect(out.pickNone).toBe(true)
  })
})

describe('VendorBuy.lua: Buy for queue at a merchant', () => {
  const merchant = `
    MerchantFrame = CreateFrame("Frame", "MerchantFrame")
    MerchantFrame.shown = true
    BAVVB_STOCK = {
      { id = 3, name = "Cloth", price = 10, stack = 1, avail = -1, max = 20 },
      { id = 4, name = "Vial", price = 20, stack = 5, avail = -1, max = 1 },  -- 5 per purchase
      { id = 5, name = "Rare Ink", price = 100, stack = 1, avail = 2, max = 20 }, -- only 2 left
      { id = 6, name = "Token Thing", price = 50, stack = 1, avail = -1, max = 20, ext = true }, -- costs a currency
    }
    function GetMerchantNumItems() return #BAVVB_STOCK end
    function GetMerchantItemID(i) return BAVVB_STOCK[i].id end
    function GetMerchantItemInfo(i) local s = BAVVB_STOCK[i] return s.name, nil, s.price, s.stack, s.avail, true, true, s.ext end
    function GetMerchantItemMaxStack(i) return BAVVB_STOCK[i].max end
    BAVVB_BOUGHT = {}
    function BuyMerchantItem(i, q) BAVVB_BOUGHT[#BAVVB_BOUGHT + 1] = { i, q or 0 } end
    BAVVB_GOLD = 100000
    function GetMoney() return BAVVB_GOLD end
  `
  it('buys exactly the need: chunks for single items, whole bundles one purchase at a time, limited stock, gold check', () => {
    const out = runLua([WOW_STUBS, VENDOR], merchant + `
      local printed = {}
      print = function(s) printed[#printed + 1] = BAVVB_PLAIN(s) end
      local timers = {}
      C_Timer.After = function(d, fn) if d < 1 then fn() else timers[#timers + 1] = fn end end
      BavvbScanVendorNeeds = function() return {
        { item = 3, name = "Cloth", buy = 45 }, { item = 4, name = "Vial", buy = 12 },
        { item = 5, name = "Rare Ink", buy = 3 }, { item = 6, name = "Token Thing", buy = 1 }, { item = 9, name = "Elsewhere", buy = 1 } } end
      BAVVB_EVENT("MERCHANT_SHOW")
      local P = nil
      for _, f in ipairs(BAVVB_FRAMES) do if f.scripts.OnClick and f.parent == MerchantFrame then P = f end end
      local shown = { BAVVB_PLAIN(P.text), P.shown, P.plan.elsewhere }
      BAVVB_GOLD = 500
      P.scripts.OnClick(P)                                   -- 1,310c needed, 500c held: nothing bought
      local poor = #BAVVB_BOUGHT
      BAVVB_GOLD = 100000
      P.scripts.OnClick(P)
      local busyText = BAVVB_PLAIN(P.text)
      P.scripts.OnClick(P)                                   -- pressed again at once: nothing more
      BavvbScanVendorNeeds = function() return {} end         -- the bags now hold it all
      for _, fn in ipairs(timers) do fn() end
      return { shown = shown, poor = poor, bought = BAVVB_BOUGHT, busyText = busyText, after = P.shown, printed = printed }`)
    // Cloth 45 x 10 + Vial 3 bundles x 20 + Rare Ink 2 x 100 = 450 + 60 + 200 = 710c
    expect(out.shown).toEqual(['Buy for queue: 7s 10c', true, 2])
    expect(out.poor).toBe(0)
    expect(out.bought).toEqual([[1, 20], [1, 20], [1, 5], [2, 0], [2, 0], [2, 0], [3, 2]])
    expect(out.busyText).toBe('Buying...')
    expect(out.after).toBe(false)
    expect(out.printed[0]).toMatch(/not enough gold/)
    expect(out.printed[1]).toBe('BavvbScan: bought 45 Cloth, 15 Vial, 2 Rare Ink (all there was; needed 3) for 7s 10c.')
  })

  it('the queue vendor lines (Model.lua): need less bags', () => {
    const edits: Edits = { ...emptyEdits(), deTable: [band] }
    const result = compute(game, config, edits, null)
    const favLua = exportLua(buildExport(game, result, edits, [band]), 1795480000)
    const out = runLua([WOW_STUBS, CORE, favLua, scanLua, apiLua, MAIL, MODEL, CRAFTING], `
      BavvbScanDB = BavvbScanDB or {}
      local empty = BavvbScanVendorNeeds()
      BavvbScanShop().recipes = { { id = 10, count = 3 }, { id = 12, count = 2 } }
      local full = BavvbScanVendorNeeds()
      BavvbScanDB.shop.recipes = {}
      return { empty = #empty, full = full }`)
    expect(out.empty).toBe(0)
    if (process.env.BAVVB_PRINT) console.log(JSON.stringify(out.full))
    for (const l of out.full) expect(l.buy).toBeGreaterThan(0)
  })
})

describe('Gossip.lua: skip a chosen NPC dialogue window', () => {
  it('remembers the ticked option, picks it next time, not with Shift or a quest, forgets on untick', () => {
    const GOSSIP = readFileSync(resolve(ROOT, 'addon/BavvbScan/Gossip.lua'), 'utf8')
    const out = runLua([WOW_STUBS, `
      BavvbScanDB = {}
      local printed = {}
      print = function(s) printed[#printed + 1] = BAVVB_PLAIN(s) end
      BAVVB_PRINTED = printed
      function strsplit(sep, s) local o = {} for p in (s .. sep):gmatch("(.-)%" .. sep) do o[#o + 1] = p end return table.unpack(o) end
      function hooksecurefunc(t, k, fn) local orig = t[k] t[k] = function(...) local r = orig(...) fn(...) return r end end
      BAVVB_NPC = "Creature-0-1-2-3-4401-99"
      UnitGUID = function(u) if u == "npc" then return BAVVB_NPC end return "Player-1-ABC" end
      UnitName = function() return "Vial Seller" end
      IsShiftKeyDown = function() return BAVVB_SHIFT end
      BAVVB_PICKED = {}
      BAVVB_QUESTS = 0
      C_GossipInfo = {
        GetOptions = function() return { { gossipOptionID = 77, name = "Let me browse your goods.", orderIndex = 0 }, { gossipOptionID = 78, name = "Train me.", orderIndex = 1 } } end,
        SelectOption = function(id) BAVVB_PICKED[#BAVVB_PICKED + 1] = id end,
        SelectOptionByIndex = function(i) BAVVB_PICKED[#BAVVB_PICKED + 1] = "index " .. i end,
        GetNumAvailableQuests = function() return BAVVB_QUESTS end,
        GetActiveQuests = function() return {} end,
      }
      GossipFrame = CreateFrame("Frame", "GossipFrame")
      local cf = CreateFrame
      CreateFrame = function(kind, ...)
        local f = cf(kind, ...)
        if kind == "CheckButton" then rawset(f, "SetChecked", function(self, v) self.checked = v and true or false end); rawset(f, "GetChecked", function(self) return self.checked end) end
        if kind == "CheckButton" then BAVVB_BOX = f end
        return f
      end
    `, GOSSIP], `
      local r = {}
      BAVVB_EVENT("GOSSIP_SHOW")                       -- first visit: window shows, nothing picked
      r.first = { #BAVVB_PICKED, BAVVB_BOX.checked }
      BAVVB_BOX.checked = true                          -- tick, then click "browse" (Blizzard's window: by position)
      C_GossipInfo.SelectOptionByIndex(0)
      BAVVB_EVENT("GOSSIP_CLOSED")
      r.saved = BavvbScanDB.gossip[4401]
      BAVVB_T = BAVVB_T + 10
      BAVVB_PICKED = {}
      BAVVB_EVENT("GOSSIP_SHOW")                       -- next visit: picked at once
      r.auto = BAVVB_PICKED[1]
      BAVVB_EVENT("GOSSIP_SHOW")                       -- same conversation again within 3 s: not again
      r.again = #BAVVB_PICKED
      BAVVB_EVENT("MERCHANT_SHOW")                     -- the shop opened; close it and talk again at once: picked
      BAVVB_EVENT("GOSSIP_SHOW")
      r.quick = #BAVVB_PICKED
      BAVVB_PICKED = { 77 }
      BAVVB_T = BAVVB_T + 10
      BAVVB_SHIFT = true
      BAVVB_EVENT("GOSSIP_SHOW")                       -- Shift: window shows, box ticked
      r.shift = { #BAVVB_PICKED, BAVVB_BOX.checked }
      BAVVB_SHIFT = false
      BAVVB_T = BAVVB_T + 10
      BAVVB_QUESTS = 1
      BAVVB_EVENT("GOSSIP_SHOW")                       -- a quest to pick up: window shows
      r.quest = #BAVVB_PICKED
      BAVVB_QUESTS = 0
      BAVVB_BOX.checked = false                         -- untick
      BAVVB_BOX.scripts.OnClick(BAVVB_BOX)
      r.after = BavvbScanDB.gossip[4401] == nil
      BAVVB_NPC = "Player-1-XYZ"                        -- a player: never
      BAVVB_EVENT("GOSSIP_SHOW")
      r.player = BAVVB_BOX.checked
      BavvbScanGossipList()
      r.printed = BAVVB_PRINTED
      return r`)
    expect(out.first).toEqual([0, false])
    expect(out.saved).toEqual({ npc: 'Vial Seller', option: 'Let me browse your goods.', id: 77 })
    expect(out.auto).toBe(77)
    expect(out.again).toBe(1)
    expect(out.quick).toBe(2)
    expect(out.shift).toEqual([1, true])
    expect(out.quest).toBe(1)
    expect(out.after).toBe(true)
    expect(out.player).toBe(false)
    expect(out.printed[0]).toMatch(/Vial Seller: next time, straight to "Let me browse your goods\."/)
    expect(out.printed[1]).toMatch(/Vial Seller: the window shows again/)
    expect(out.printed[2]).toMatch(/no NPCs skip/)
  })
})

describe('FavCore: spike check against the 7-day price', () => {
  it('flags a product price 1.5x its 7-day price or more, with the AH profit at the 7-day price; never a custom price', () => {
    const got = runLua([CORE], `
      local C = BavvbScanFavCore
      local api = { Alliance = { week = { [7] = 10000, [8] = 0 } } }
      local row = { ahPrice = 20000, ahSource = "scan", ahValue = 19000, cheapest = 12000 } -- AH value 2g x 0.95
      local a = C.spike(row, C.week(api, "Alliance", 7))
      local b = C.spike({ ahPrice = 14900, ahSource = "api" }, 10000)    -- 1.49x: not a spike
      local c = C.spike({ ahPrice = 30000, ahSource = "custom" }, 10000) -- custom: never
      local d = C.spike(row, C.week(api, "Alliance", 8))                 -- no 7-day price
      local e = C.spike({ ahPrice = 15000, ahSource = "api" }, 10000)    -- 1.5x exactly; no AH value: profit nil
      return { a = a, b = b == nil, c = c == nil, d = d == nil, e = e, w = C.week(api, "Horde", 7) == nil }`)
    expect(got.a).toEqual({ ratio: 2, week: 10000, profit: 9500 - 12000 })
    expect(got.b && got.c && got.d && got.w).toBe(true)
    expect(got.e).toEqual({ ratio: 1.5, week: 10000 })
  })
})

// ---------- reagent prices without cheap outliers, the queue at depth (Josh, 2026-12-12) ----------
describe('FavCore: cheap outliers left out of reagent prices; the queue priced at depth', () => {
  // 2 bait units at 50c, 100 at 10s, 100 at 11s: the anchor (cheapest 5% of 202 units) is 10s, so the bait (< 5s) goes
  const lad = '2:100,100:100000,100:110000'
  const fav = `BavvbScanFavorites = { settings = { useImports = true, useApi = true, column = 3, useVendorBuy = true }, items = {} }`

  it('reagentSummary leaves out the bait; summarize (sale prices, the app) keeps it', () => {
    const got = runLua([CORE], `local C = BavvbScanFavCore
      return { cut = { C.reagentSummary("${lad}") }, plain = { C.summarize("${lad}") } }`)
    expect(got.cut).toEqual([1000, 1000, 1000])
    expect(got.plain).toEqual([50, 1000, Math.round((2 * 50 + 28.3 * 1000) / 30.3)])
  })

  it('depth: the cheapest n units between the cuts; beyond what is listed, the dearest listing', () => {
    const got = runLua([CORE], `local C = BavvbScanFavCore
      return { a = C.depth("${lad}", 150), b = C.depth("${lad}", 250), c = C.depth("${lad}", 20), none = C.depth("", 5) == nil }`)
    same(got.a.each, (100 * 1000 + 50 * 1100) / 150, 'each 150')
    expect(got.a).toMatchObject({ last: 1100, listed: 200, short: 0 })
    same(got.b.each, (100 * 1000 + 150 * 1100) / 250, 'each 250')
    expect(got.b).toMatchObject({ last: 1100, short: 50 })
    expect(got.c).toMatchObject({ each: 1000, last: 1000 })
    expect(got.none).toBe(true)
  })

  it('priceBook: the reagent price comes from the listings (scan or ApiPrices.lua ladder), the selling price does not', () => {
    const got = runLua([CORE, fav], `local C = BavvbScanFavCore
      local scan = { faction = "Alliance", time = 100, items = { [8] = "${lad}" } }
      local api = { Alliance = { t = 200, items = { [9] = "50:1000:937", [7] = "50:1000:937" }, ladder = { [9] = "${lad}" } } }
      local b = C.priceBook(BavvbScanFavorites, scan, api, "Alliance")
      local p8, p9, p7 = b.price(8), b.price(9), b.price(7)
      return { r8 = p8.reagent, s8 = p8.selling, src8 = p8.reagentSource, l8 = b.listings(8),
        r9 = p9.reagent, s9 = p9.selling, src9 = p9.reagentSource, r7 = p7.reagent, l7 = b.listings(7) == nil }`)
    expect(got).toMatchObject({ r8: 1000, s8: Math.round((2 * 50 + 28.3 * 1000) / 30.3), src8: 'scan', l8: lad })
    expect(got).toMatchObject({ r9: 1000, s9: 937, src9: 'api', r7: 937, l7: true })
  })

  it('queuePrices: held units at today\'s price, units to buy at depth; checkList takes the difference off the profit', () => {
    const got = runLua([CORE, fav], `local C = BavvbScanFavCore
      local b = C.priceBook(BavvbScanFavorites, { faction = "Alliance", time = 1, items = { [8] = "${lad}" } }, nil, "Alliance")
      local q, info = C.queuePrices(b, { buy = { { item = 8, need = 200, held = 50, buy = 150 } } })
      return { q = q(8).reagent, now = b.price(8).reagent, info = info[8] }`)
    same(got.q, (50 * 1000 + 150 * ((100 * 1000 + 50 * 1100) / 150)) / 200, 'queue price')
    expect(got.info).toMatchObject({ now: 1000, buy: 150, short: 0, last: 1100 })
  })
})

describe('FavCore.checkList with the queue\'s prices', () => {
  const base: Edits = { ...emptyEdits(), deTable: [band], favorites: { groups: [{ id: 'g', name: 'A', recipes: [10, 12, 13] }] }, settings: { importColumn: 2 } }
  const scan = readBavvbScan(new TextEncoder().encode(scanLua))
  const edits: Edits = { ...base, imports: scan.result.rows, importsInfo: { source: 'BavvbScan', at: new Date().toISOString(), count: 1, dataAt: new Date(scan.scanTime * 1000).toISOString() } }
  const result = compute(game, config, edits, apiFromLua(apiLua, 'Alliance'))
  const favLua = exportLua(buildExport(game, result, edits, [band]), 0)
  it('every AH reagent 10c dearer: profit falls by 10c x its AH units per craft; no qprice = today\'s prices', () => {
    const got = runLua([CORE, favLua, scanLua, apiLua], `
      local C = BavvbScanFavCore
      local res = C.compute(BavvbScanFavorites, BavvbScanDB.scan, BavvbScanApi, "Alliance")
      local entries = ${toLuaEntries([{ id: 10, count: 2 }, { id: 12, count: 1 }, { id: 13, count: 5 }])}
      local function q(id)
        local p = res.book.price(id)
        if p.reagent == nil or (BavvbScanFavorites.items[id] or {}).vendor then return p end
        local o = {} for k, v in pairs(p) do o[k] = v end
        o.reagent = p.reagent + 10
        return o
      end
      return { plain = C.checkList(BavvbScanFavorites, res.book.price, res.inter, entries, 0).recipes,
        same = C.checkList(BavvbScanFavorites, res.book.price, res.inter, entries, 0, nil, res.book.price).recipes,
        dear = C.checkList(BavvbScanFavorites, res.book.price, res.inter, entries, 0, nil, q).recipes }`)
    for (const id of ['10', '12', '13']) {
      same(got.same[id].profit, got.plain[id].profit, `${id} unchanged`)
      expect(got.dear[id].extra, id).toBeGreaterThan(0)
      expect(got.dear[id].extra % 10, id).toBeCloseTo(0, 6)
      same(got.dear[id].profit, got.plain[id].profit - got.dear[id].extra, `${id} profit`)
    }
  })
})

describe('FavCore: sold/day, can make, to buy', () => {
  it('reads sold/day, counts crafts in hand, takes what is held off the list', () => {
    const got = runLua([CORE, favLua0()], `
      local C = BavvbScanFavCore
      local api = { Alliance = { house = 111, t = 1, items = {}, sold = { [7] = "12.5:4.2", [1] = ":0.5" } } }
      local a1, b1 = C.sold(api, "Alliance", 7)
      local a2, b2 = C.sold(api, "Alliance", 1)
      local a3 = C.sold(api, "Horde", 7)
      local have = { [8] = 5 }
      local can = C.canMake(BavvbScanFavorites, 13, function(id) return have[id] end)
      local tb = C.toBuy({ buy = { { item = 8, name = "Herb", qty = 6.5 }, { item = 3, name = "Cloth", qty = 2 } }, vendor = {} }, function(id) return have[id] end)
      return { a1 = a1, b1 = b1, a2 = a2, b2 = b2, a3 = a3, can = can, tb = tb.buy }`)
    expect(got).toMatchObject({ a1: 12.5, b1: 4.2, b2: 0.5, can: 2 })
    expect(got.a2 ?? null).toBeNull()
    expect(got.a3 ?? null).toBeNull()
    expect(got.tb).toEqual([{ item: 8, name: 'Herb', need: 7, held: 5, buy: 2 }, { item: 3, name: 'Cloth', need: 2, held: 0, buy: 2 }])
  })
})

function favLua0() {
  const edits: Edits = { ...emptyEdits(), deTable: [band] }
  return exportLua(buildExport(game, compute(game, config, edits, null), edits, [band]), 0)
}

describe.skipIf(!haveReal)('BSF on Josh\'s real files', () => {
  if (!haveReal) return
  it('every profession opens in BSF, sorts, queues and builds the queue and stock without errors', () => {
    const realGame: GameData = JSON.parse(readFileSync(resolve(ROOT, 'app/public/game-data.json'), 'utf8'))
    const edits = normalizeEdits(JSON.parse(readFileSync(realFiles.save, 'utf8'))).edits
    const favLua = exportLua(buildExport(realGame, compute(realGame, config, edits), edits, edits.deTable ?? config.deTable), 1795480000)
    const scanText = readFileSync(realFiles.scan).toString('latin1')
    const api = readFileSync(realFiles.api, 'utf8')
    const profs = [...new Set(realGame.recipes.map((r) => r.profession))]
    const out = runLua([WOW_STUBS, CORE, favLua, scanText, api, MAIL, MODEL, CRAFTING, WINDOW], `
      local res = {}
      if BavvbScanDB.bsfWin then BavvbScanDB.bsfWin.min = nil end -- the real save may have BSF minimized (nothing drawn)
      BavvbScanDB.bsfHideBlizz = nil -- BSF takes the profession (the real save may have Blizzard's window chosen)
      BAVVB_EVENT("ADDON_LOADED", "Blizzard_Professions")
      for _, prof in ipairs({ ${profs.map((p) => `"${p}"`).join(', ')} }) do
        BAVVB_PROF = prof
        BAVVB_LEARNED = {}
        for id, r in pairs(BavvbScanFavorites.recipes) do if r.profession == prof then BAVVB_LEARNED[id] = true end end
        BavvbScanDB.bsfTab = "crafts" -- the real save may have been left on another tab
        local t0 = os.clock()
        BAVVB_EVENT("TRADE_SKILL_SHOW")
        local w = BavvbScanBSF.window()
        local t = w.views.crafts.table
        local secs = os.clock() - t0
        local top = {}
        for i = 1, 3 do top[i] = t.items[i] and t.items[i].name or "" end
        -- queue the top three, then the Queue and Stock tabs
        BavvbScanDB.shop = nil
        for i = 1, 3 do local x = t.items[i]; if x then BavvbScanModel.queueAdd(x.rid, 20, x.name) end end
        BavvbScanDB.bsfTab = "queue"; BavvbScanBSFRefresh()
        local q = BavvbScanModel.queueTotals(BavvbScanFavorites)
        BavvbScanDB.bsfTab = "stock"; BavvbScanBSFRefresh()
        local L = BavvbScanModel.stockLines(BavvbScanFavorites, q.need)
        local names = {}
        for _, part in ipairs({ L.c, L.m }) do for _, l in ipairs(part) do names[#names + 1] = l.name end end
        -- Restock with the real targets and prices (2.45), from an empty queue
        BavvbScanDB.shop = nil
        local t1 = os.clock()
        local head, rl = BavvbScanModel.restock()
        local restock = { BAVVB_PLAIN(head), secs = nil }
        for _, x in ipairs(rl) do restock[#restock + 1] = BAVVB_PLAIN(x) end
        restock[#restock + 1] = string.format("%.2f s", os.clock() - t1)
        BavvbScanDB.bsfTab = "crafts"
        BAVVB_EVENT("TRADE_SKILL_CLOSE")
        res[#res + 1] = { prof = prof, secs = secs, shown = w:IsShown(), rows = #t.items, top = top,
          reagents = #q.need.buy + #q.need.vendor, crafted = #L.c, materials = #L.m, stock = names, restock = restock }
      end
      return res`)
    for (const r of out) {
      expect(r.rows, r.prof).toBeGreaterThan(0)
      expect(r.reagents, r.prof).toBeGreaterThan(0)
      expect(r.shown, r.prof).toBe(false) // closed with the profession
      expect(r.restock[0], r.prof).toMatch(/^Restock: /)
    }
    // Stock (2.19): the starting list shows with real names (none left as "item <id>")
    const lw = out.find((r: { prof: string }) => r.prof === 'Leatherworking')
    expect(lw.materials).toBeGreaterThan(0)
    expect(lw.stock.filter((l: string) => /^item \d+/.test(l))).toEqual([])
    const alchemy = out.find((r: { prof: string }) => r.prof === 'Alchemy')
    for (const l of alchemy.top) expect(l).not.toMatch(/^Transmute/) // transmutes left out of the list
    if (process.env.BAVVB_PRINT) console.log(JSON.stringify(out, null, 1))
  }, 120000)
})

// ---------- figures for other addons (PriceSource.lua: TSM's BS price sources) ----------
describe('PriceSource.lua: BavvbScanPrice', () => {
  const api = `BavvbScanApi = { Alliance = { house = 111, t = 1000, items = { [3] = "80:90:85", [8] = "300:310:305", [1] = "0:2:0" },
    sold = { [3] = "12.5:4", [8] = "2.46:1" }, week = { [3] = 77 }, range = { [3] = "60:120" } } }`
  const run = (code: string) => runLua([WOW_STUBS, CORE, scanLua, api, PRICESRC], code)
  it('now / lowest: the newer of scan and API per item, else whichever has it; week, 14-day range, sold', () => {
    const got = run(`
      local function P(id, k) local v = BavvbScanPrice(id, k) if v == nil then return "nil" end return v end
      local a = { P(3, "now"), P(3, "lowest"), P(8, "now"), P(8, "lowest"), P(1, "now"), P(999, "now"), P(3, "week"), P(3, "low14"), P(3, "high14"), P(3, "sold"), P(8, "week"), P("x", "now"), P(8, "sold") }
      BavvbScanApi.Alliance.t = 3000 -- API newer than the scan (2000) now
      BavvbScanPriceChanged()
      local b = { P(3, "now"), P(3, "lowest") }
      BAVVB_FACTION = "Horde"
      local c = { P(3, "now") }
      return { a = a, b = b, c = c }`)
    // Cloth (3) from the scan ("20:2000,5:450,1:5000": lowest 90, cheapest 15% of units 95.2...), Herb (8) only in the API
    const scanRow = readBavvbScan(new TextEncoder().encode(scanLua)).result.rows.find((r) => r.item === 3)!
    expect(got.a.slice(0, 2)).toEqual([scanRow.p3, scanRow.p1])
    expect(got.a.slice(2, 4)).toEqual([305, 300])
    // Bag (1): scan has it; API "0:2:0" would be blank anyway
    const bag = readBavvbScan(new TextEncoder().encode(scanLua)).result.rows.find((r) => r.item === 1)!
    expect(got.a[4]).toBe(bag.p3)
    expect(got.a.slice(5)).toEqual(['nil', 77, 60, 120, 13, 'nil', 'nil', 2.5])
    expect(got.b).toEqual([85, 80])
    expect(got.c).toEqual(['nil'])
  })
  it('listeners run when the figures change', () => {
    const got = run(`local n = 0; BavvbScanPriceListen(function() n = n + 1 end); BavvbScanPriceChanged(); BavvbScanPriceChanged(); return { n }`)
    expect(got).toEqual([2])
  })
})

// ---------- the crafting book (Book.lua): crafts, auction posts, vendor purchases ----------
describe('Book.lua records crafts, posts and vendor purchases', () => {
  const edits: Edits = { ...emptyEdits(), deTable: [band] }
  const result = compute(game, config, edits, null)
  const favLua = exportLua(buildExport(game, result, edits, [band]), 1795480000)
  const HOOKS = `
    function hooksecurefunc(t, name, fn)
      if type(t) == "string" then local old = _G[t]; _G[t] = function(...) local r = old(...); name(...); return r end
      else local old = t[name]; t[name] = function(...) local r = old(...); fn(...); return r end end
    end
    function UnitName() return "Xria" end
    function GetRealmName() return "R" end
    C_Item.GetItemID = function(loc) return loc.id end
    C_AuctionHouse = { PostCommodity = function() end, PostItem = function() end,
      CalculateCommodityDeposit = function(id, d, q) return 15 * q * d end, CalculateItemDeposit = function(loc, d, q) return 99 end }
    BAVVB_MERCHANT = { [1] = { id = 4, price = 100, stack = 1 }, [2] = { id = 3, price = 50, stack = 5 } }
    function GetMerchantItemID(i) return BAVVB_MERCHANT[i].id end
    C_MerchantFrame = { GetItemInfo = function(i) local m = BAVVB_MERCHANT[i] return { price = m.price, stackCount = m.stack } end }
    BAVVB_ARRIVING = {} -- purchases reach the bags later, as in the game
    function BuyMerchantItem(i, q) local m = BAVVB_MERCHANT[i]; BAVVB_ARRIVING[#BAVVB_ARRIVING + 1] = { m.id, (q or 1) * m.stack } end
    function BAVVB_ARRIVE() for _, a in ipairs(BAVVB_ARRIVING) do BAVVB_BAGS[a[1]] = (BAVVB_BAGS[a[1]] or 0) + a[2] end BAVVB_ARRIVING = {} end
  `
  it('craft: units made from the bags (shared when crafts overlap), else the recipe amount; reagents per craft', () => {
    const out = runLua([WOW_STUBS, HOOKS, CORE, favLua, BOOK], `
      local E = BAVVB_EVENT
      BAVVB_BAGS = { [7] = 0 }
      -- Potion (13) makes 1-3 (recipe amount 2): first craft makes 3
      E("UNIT_SPELLCAST_START", "player", "c1", 13)
      E("UNIT_SPELLCAST_SUCCEEDED", "player", "c1", 13)
      E("BAG_UPDATE_DELAYED")                       -- reagents taken, product not yet there: keeps waiting
      BAVVB_BAGS[7] = 3; E("BAG_UPDATE_DELAYED")
      -- two crafts before the bags catch up: 1 + 3 = 4 units -> 2 each
      E("UNIT_SPELLCAST_START", "player", "c2", 13); E("UNIT_SPELLCAST_SUCCEEDED", "player", "c2", 13)
      E("UNIT_SPELLCAST_START", "player", "c3", 13); E("UNIT_SPELLCAST_SUCCEEDED", "player", "c3", 13)
      BAVVB_BAGS[7] = 7; E("BAG_UPDATE_DELAYED")
      -- a craft whose product never shows up (bags moved): recipe amount at logout
      E("UNIT_SPELLCAST_START", "player", "c4", 11); E("UNIT_SPELLCAST_SUCCEEDED", "player", "c4", 11)
      E("UNIT_SPELLCAST_SUCCEEDED", "player", "x", 99999) -- not a recipe: ignored
      E("UNIT_SPELLCAST_SUCCEEDED", "target", "y", 13)    -- someone else: ignored
      E("PLAYER_LOGOUT")
      local o = {}
      for _, r in ipairs(BavvbScanDB.book.records) do o[#o + 1] = { r.kind, r.recipe, r.product, r.made, r.madeSrc, r.reagents, r.char, r.faction, r.id:sub(1, 7) } end
      return o`)
    expect(out).toEqual([
      ['craft', 13, 7, 3, 'bags', [[8, 2]], 'Xria', 'Alliance', 'b-Xria-'],
      ['craft', 13, 7, 2, 'bags', [[8, 2]], 'Xria', 'Alliance', 'b-Xria-'],
      ['craft', 13, 7, 2, 'bags', [[8, 2]], 'Xria', 'Alliance', 'b-Xria-'],
      ['craft', 11, 2, 1, 'recipe', [[3, 3]], 'Xria', 'Alliance', 'b-Xria-'],
    ])
  })
  it('craft: posting the product while crafts wait for the bags does not shrink the units made (2026-12-05: 0.1 a craft)', () => {
    const out = runLua([WOW_STUBS, HOOKS, CORE, favLua, BOOK], `
      local E = BAVVB_EVENT
      BAVVB_BAGS = { [2] = 9 }
      -- 10 crafts of recipe 11 (makes 1), 9 of the product posted before the bags catch up: 9 + 10 - 9 = 10 in the bags
      for i = 1, 10 do E("UNIT_SPELLCAST_START", "player", "c" .. i, 11); E("UNIT_SPELLCAST_SUCCEEDED", "player", "c" .. i, 11) end
      C_AuctionHouse.PostCommodity({ id = 2 }, 2, 9, 1000)
      BAVVB_BAGS[2] = 10; E("BAG_UPDATE_DELAYED")
      -- a share under 1 with no post seen (units left some other way): the recipe's amount
      E("UNIT_SPELLCAST_START", "player", "d1", 11); E("UNIT_SPELLCAST_SUCCEEDED", "player", "d1", 11)
      E("UNIT_SPELLCAST_START", "player", "d2", 11); E("UNIT_SPELLCAST_SUCCEEDED", "player", "d2", 11)
      BAVVB_BAGS[2] = 11; E("BAG_UPDATE_DELAYED")
      E("PLAYER_LOGOUT")
      local o = {}
      for _, r in ipairs(BavvbScanDB.book.records) do if r.kind == "craft" then o[#o + 1] = { r.made, r.madeSrc } end end
      return o`)
    expect(out).toEqual([...Array(10).fill([1, 'bags']), [1, 'recipe'], [1, 'recipe']])
  })
  it("craft: never more than the game's most for the recipe; old records over it corrected at login (2.39)", () => {
    const out = runLua([WOW_STUBS, HOOKS, CORE, favLua, BOOK], `
      local E = BAVVB_EVENT
      BAVVB_SCHEM = true
      C_TradeSkillUI.GetRecipeSchematic = function(id)
        if not BAVVB_SCHEM then return nil end
        if id == 11 then return { outputItemID = 2, quantityMin = 1, quantityMax = 1 } end
        if id == 13 then return { outputItemID = 7, quantityMin = 1, quantityMax = 3 } end
      end
      BAVVB_BAGS = { [2] = 5, [7] = 0 }
      -- Stormshroud's case: the product posted in the moment the craft finished, still in the bags: 6 - (5 - 1) = 2
      E("UNIT_SPELLCAST_START", "player", "c1", 11); E("UNIT_SPELLCAST_SUCCEEDED", "player", "c1", 11)
      C_AuctionHouse.PostItem({ id = 2 }, 1, 1, nil, 50000)
      BAVVB_BAGS[2] = 6; E("BAG_UPDATE_DELAYED")
      -- a recipe making up to 3: 3 is kept
      E("UNIT_SPELLCAST_START", "player", "c2", 13); E("UNIT_SPELLCAST_SUCCEEDED", "player", "c2", 13)
      BAVVB_BAGS[7] = 3; E("BAG_UPDATE_DELAYED")
      -- old records saved before 2.39 (one of another product with the same recipe id is left alone)
      local b = BavvbScanDB.book.records
      b[#b + 1] = { kind = "craft", recipe = 11, product = 2, made = 2, madeSrc = "bags", cost = 200, name = "Shoulders" }
      b[#b + 1] = { kind = "craft", recipe = 13, product = 7, made = 3, madeSrc = "bags" }
      b[#b + 1] = { kind = "craft", recipe = 99, product = 5, made = 4, madeSrc = "bags" } -- never read: unknown
      BAVVB_SCHEM = false -- at login the game may not answer: the most read before is kept
      E("PLAYER_LOGIN")
      local o = {}
      for _, r in ipairs(b) do if r.kind == "craft" then o[#o + 1] = { r.made, r.madeSrc, r.madeBags or "-", r.cost or "-" } end end
      return o`)
    expect(out).toEqual([[1, 'capped', 2, '-'], [3, 'bags', '-', '-'], [1, 'capped', 2, 200], [3, 'bags', '-', '-'], [4, 'bags', '-', '-']])
  })
  it('post: deposit from the game, "ok" on auction created, "unconfirmed" without; vendor: units that arrived x unit price', () => {
    const out = runLua([WOW_STUBS, HOOKS, CORE, favLua, BOOK], `
      local E = BAVVB_EVENT
      C_AuctionHouse.PostCommodity({ id = 13510 }, 2, 5, 290000)
      E("AUCTION_HOUSE_AUCTION_CREATED", 1)
      C_AuctionHouse.PostItem({ id = 4444 }, 1, 1, nil, 50000)
      BAVVB_T = BAVVB_T + 31
      BAVVB_BAGS = {}
      BuyMerchantItem(1, 3)    -- 3 Thread at 1s
      BuyMerchantItem(2)       -- 5 Cloth for 50c
      BAVVB_ARRIVE(); E("BAG_UPDATE_DELAYED")
      E("PLAYER_LOGOUT")
      local o = {}
      local function z(x) if x == nil then return "-" end return x end
      for _, r in ipairs(BavvbScanDB.book.records) do o[#o + 1] = { r.kind, r.itemID, r.count, r.unit, z(r.deposit), z(r.status), z(r.price), z(r.duration) } end
      return o`)
    expect(out).toEqual([
      ['post', 13510, 5, 290000, 150, 'ok', '-', 2],
      ['vendor', 4, 3, 100, '-', '-', 300, '-'],
      ['vendor', 3, 5, 10, '-', '-', 50, '-'],
      ['post', 4444, 1, 50000, 99, 'unconfirmed', '-', 1],
    ])
  })
  it('spent: items paid to a merchant recorded once they left the bags; a refused purchase and currencies are not (2.41)', () => {
    const out = runLua([WOW_STUBS, HOOKS, CORE, favLua, BOOK], `
      local E = BAVVB_EVENT
      BAVVB_MERCHANT[3] = BAVVB_MERCHANT[1]
      GetMerchantItemID = function(i) return 100 + i end
      C_MerchantFrame = { GetItemInfo = function() return { price = 0, stackCount = 1, hasExtendedCost = true } end }
      GetMerchantItemCostInfo = function(i) return i == 3 and 2 or 1 end
      GetMerchantItemCostItem = function(i, k)
        if i == 3 and k == 2 then return 1, 50, nil, "Favor" end
        return 1, i == 2 and 6 or 8, "|cffa335ee|Hitem:274030::::|h[Essence]|h|r"
      end
      BAVVB_BAGS = { [274030] = 30 }
      BuyMerchantItem(1); BuyMerchantItem(2)                    -- 8 and 6, one after the other
      BAVVB_BAGS[274030] = 22; E("BAG_UPDATE_DELAYED")
      BAVVB_BAGS[274030] = 16; E("BAG_UPDATE_DELAYED")
      BuyMerchantItem(1); E("BAG_UPDATE_DELAYED")               -- refused: nothing leaves
      BAVVB_T = BAVVB_T + 31; E("BAG_UPDATE_DELAYED")
      BAVVB_BAGS[274030] = 8; E("BAG_UPDATE_DELAYED")           -- used later some other way: not this purchase
      BuyMerchantItem(3); BAVVB_BAGS[274030] = 0; E("PLAYER_LOGOUT")
      local o = {}
      for _, r in ipairs(BavvbScanDB.book.records) do o[#o + 1] = { r.kind, r.itemID, r.count, r.on } end
      return o`)
    expect(out).toEqual([['spent', 274030, 8, 101], ['spent', 274030, 6, 102], ['spent', 274030, 8, 103]])
  })
  it("heldCost: newest crafts cover the units held, the rest at today's cost; other faction and other items ignored", () => {
    const out = runLua([WOW_STUBS, HOOKS, CORE, favLua, BOOK], `
      local H = BavvbScanBookCore.heldCost
      local R = {
        { kind = "craft", product = 7, faction = "Alliance", made = 2, cost = 100 },  -- 50 each (oldest)
        { kind = "craft", product = 7, faction = "Alliance", made = 2, cost = 200 },  -- 100 each
        { kind = "craft", product = 7, faction = "Horde", made = 2, cost = 900 },
        { kind = "craft", product = 9, faction = "Alliance", made = 1, cost = 5 },
        { kind = "post", itemID = 7, faction = "Alliance", count = 4 },
      }
      local noCost = { { kind = "craft", product = 7, faction = "Alliance", made = 2, cost = 100 }, { kind = "craft", product = 7, faction = "Alliance", made = 1 } }
      local function z(x) if x == nil then return "nil" end return x end
      return { z(H(R, 7, "Alliance", 3, 70)), z(H(R, 7, "Alliance", 5, 70)), z(H(R, 7, "Alliance", 5, nil)), z(H(R, 7, "Alliance", 0, 70)),
        z(H(R, 7, "Alliance", 2, nil)), z(H(R, 7, "Horde", 1, nil)), z(H({}, 7, "Alliance", 4, nil)), z(H(noCost, 7, "Alliance", 2, 80)) }`)
    expect(out[0]).toBeCloseTo(250 / 3, 6)       // 2 x 100 + 1 x 50
    expect(out[1]).toBeCloseTo(370 / 5, 6)       // 2 x 100 + 2 x 50 + 1 x 70 (no craft for it)
    expect(out[2]).toBeCloseTo(75, 6)            // no cost today: the 4 recorded units only
    expect(out.slice(3)).toEqual([70, 100, 450, 'nil', 65]) // nothing held = today's cost; a craft with no cost counts at today's (80 + 50) / 2
  })
  it("mergeCrafts: own crafts plus the shared file, own copy wins but the PC's paid cost replaces its own, oldest first; BSCost uses the other account's crafts", () => {
    const out = runLua([WOW_STUBS, HOOKS, CORE, favLua, scanLua, apiLua, MAIL, MODEL, CRAFTING, PRICESRC, BOOK], `
      local M = BavvbScanBookCore.mergeCrafts
      local own = {
        { kind = "craft", guid = "A1", id = "b-A-100-1", t = 100, product = 7, faction = "Alliance", made = 2, cost = 100 }, -- before 2.11: cost = market
        { kind = "post", guid = "A1", id = "b-A-150-2", t = 150, itemID = 7, faction = "Alliance", count = 2 },
      }
      local shared = {
        { g = "A1", i = "b-A-100-1", t = 100, p = 7, m = 2, c = 999, pc = 60, f = "Alliance" }, -- own record: own copy wins, the PC's paid cost too
        { g = "B1", i = "b-B-200-1", t = 200, p = 7, m = 4, c = 400, pc = 320, f = "Alliance" }, -- the other account, newer
        { g = "B1", i = "b-B-50-2", t = 50, p = 7, m = 1, f = "Alliance" },                     -- older, no cost
      }
      local m = M(own, shared)
      local order = {}
      for _, r in ipairs(m) do order[#order + 1] = r.guid .. ":" .. r.id .. ":" .. tostring(r.cost) .. ":" .. tostring(r.costNow) end
      -- through BavvbScanPrice: 6 held = 4 from the other account + 2 own
      BavvbScanDB = BavvbScanDB or {}
      BavvbScanDB.book = { format = "bavvbbook", version = 1, next = 3, records = own }
      BavvbScanSharedCrafts = { format = "bavvbshared", version = 1, records = shared }
      TSM_API = { GetPlayerTotals = function(s) return 6, 0, 0, 0 end }
      local both, bothNow = BavvbScanPrice(7, "cost"), BavvbScanPrice(7, "costnow")
      BavvbScanSharedCrafts = nil
      TSM_API = { GetPlayerTotals = function(s) return 2, 0, 0, 0 end }
      BAVVB_EVENT("BAG_UPDATE_DELAYED") -- stock changes come with an event (the counts are kept until one)
      local ownOnly, ownOnlyNow = BavvbScanPrice(7, "cost"), BavvbScanPrice(7, "costnow")
      return { n = #m, order = table.concat(order, " "), both = both, bothNow = bothNow, ownOnly = ownOnly, ownOnlyNow = ownOnlyNow,
        nowEach = BavvbScanCostEachNow(7) }`)
    expect(out.n).toBe(3)
    expect(out.order).toBe('B1:b-B-50-2:nil:nil A1:b-A-100-1:60:100 B1:b-B-200-1:320:400')
    expect(out.both).toBe(Math.round((320 + 60) / 6))
    expect(out.bothNow).toBe(Math.round((400 + 100) / 6))
    expect(out.ownOnly).toBe(Math.round(out.nowEach)) // an old record with no paid cost: today's cost to craft one
    expect(out.ownOnlyNow).toBe(50)
  })
  it("paidCost: the craft takes the cheapest of the units held (the cheapest used before are gone); no record, too few lots or too few held at the fallback", () => {
    const out = runLua([WOW_STUBS, HOOKS, CORE, favLua, BOOK], `
      local P, L = BavvbScanBookCore.paidCost, BavvbScanBookCore.parseLots
      local lots = L("2:10,1:,3:30")
      local function z(x) if x == nil then return "nil" end return x end
      local parsed = L("1:,2:12.5")
      return { P(lots, 6, 2, 20), P(lots, 4, 2, 20), P(lots, 8, 3, 20), P(lots, 1, 2, 20), z(P(lots, 4, 2, nil)), P(lots, 6, 2, nil),
        P(lots, 3, 0, nil), P({}, 5, 2, 7), z(parsed[1].unit), parsed[2].units, parsed[2].unit }`)
    expect(out).toEqual([
      20,          // all 6 held: the 2 cheapest at 10
      50,          // 4 held (the 2 at 10 used before): the no-record unit at 20 + one at 30
      40,          // 8 held, 2 beyond every lot (no record, 20): the 2 at 10 + one at 20
      50,          // 1 held: it at 30, the other needed unit isn't held (20)
      60, 20, 0, 14, // no fallback: the no-record unit ranks last, so the craft takes two at 30
      'nil', 2, 12.5,
    ])
  })
  it("ownLots: this account's buys, vendor purchases and crafts newer than the PC's file, oldest first", () => {
    const out = runLua([WOW_STUBS, HOOKS, CORE, favLua, BOOK], `
      local book = {
        { kind = "vendor", guid = "G", t = 5, itemID = 2, count = 4, price = 40, faction = "Alliance" },       -- in the file already
        { kind = "vendor", guid = "G", t = 15, itemID = 2, count = 2, price = 30, faction = "Alliance" },
        { kind = "craft", guid = "G", t = 20, product = 2, made = 2, cost = 50, paid = true, faction = "Alliance" },
        { kind = "craft", guid = "G", t = 21, product = 2, made = 1, cost = 50, faction = "Alliance" },            -- old record: no paid cost
        { kind = "vendor", guid = "G", t = 16, itemID = 2, count = 1, price = 1, faction = "Horde" },
      }
      local sales = { { kind = "buy", status = "ok", guid = "H", t = 12, itemID = 2, count = 1, price = 9, faction = "Alliance" },
        { kind = "buy", status = "noitem", guid = "H", t = 13, itemID = 2, count = 1, price = 9, faction = "Alliance" } }
      local o = {}
      for _, l in ipairs(BavvbScanBookCore.ownLots(book, sales, 2, "Alliance", { G = 10 })) do o[#o + 1] = l.t .. ":" .. l.units .. ":" .. (l.unit and string.format("%g", l.unit) or "nil") end
      return o`)
    expect(out).toEqual(['12:1:9', '15:2:15', '20:2:25', '21:1:nil'])
  })
  it("a craft records its paid cost and today's cost as /bsf shows it, and BavvbScanPrice(id, 'cost') averages over TSM's stock", () => {
    const out = runLua([WOW_STUBS, HOOKS, CORE, favLua, scanLua, apiLua, MAIL, MODEL, CRAFTING, PRICESRC, BOOK], `
      local E = BAVVB_EVENT
      BAVVB_HELD = 0
      TSM_API = { GetPlayerTotals = function(s) return BAVVB_HELD, 0, 0, 0 end }
      local heard = {}
      BavvbScanPriceListen(function(which) heard[#heard + 1] = which or "all" end)
      local before = BavvbScanCraftCost(13)
      BAVVB_BAGS = { [7] = 0 }
      E("UNIT_SPELLCAST_START", "player", "c1", 13); E("UNIT_SPELLCAST_SUCCEEDED", "player", "c1", 13)
      BAVVB_BAGS[7] = 2; E("BAG_UPDATE_DELAYED")
      local rec = BavvbScanDB.book.records[#BavvbScanDB.book.records]
      BAVVB_HELD = 2
      local held2 = BavvbScanPrice(7, "cost")
      BAVVB_HELD = 0
      local none = BavvbScanPrice(7, "cost")
      return { before = before, cost = rec.cost, costNow = rec.costNow, paid = rec.paid, made = rec.made, held2 = held2, none = none,
        nowEach = BavvbScanCostEachNow(7), heard = heard[1] }`)
    expect(typeof out.before).toBe('number')
    expect(out.costNow).toBe(Math.round(out.before))
    expect(out.cost).toBe(Math.round(out.before)) // nothing recorded as bought: every reagent at today's price
    expect(out.paid).toBe(true)
    expect(out.made).toBe(2)
    expect(out.held2).toBe(Math.round(out.cost / 2))
    expect(out.none).toBe(Math.round(out.nowEach))
    expect(out.heard).toBe('cost')
  })
  it("paid cost in a batch: each craft takes the next oldest lots, even when TSM hasn't counted the last craft yet", () => {
    const out = runLua([WOW_STUBS, HOOKS, CORE, favLua, scanLua, apiLua, MAIL, MODEL, CRAFTING, PRICESRC, BOOK], `
      local E = BAVVB_EVENT
      local r = BavvbScanFavorites.recipes[13]
      local lots, held, perUnit1, perUnit2 = {}, {}, 0, 0
      for _, g in ipairs(r.reagents) do
        lots[g[1]] = g[2] .. ":1," .. g[2] .. ":2"   -- one craft's worth at 1c each (oldest), then at 2c each
        held[g[1]] = 2 * g[2]
        perUnit1, perUnit2 = perUnit1 + g[2], perUnit2 + 2 * g[2]
      end
      BavvbScanPaidCosts = { format = "bavvbpaid", version = 1, written = 1, upTo = {}, lots = { Alliance = lots } }
      -- TSM's count never moves (it hasn't caught up with the batch)
      TSM_API = { GetPlayerTotals = function(s) return held[tonumber(s:match("%d+"))] or 0, 0, 0, 0 end }
      BAVVB_BAGS = { [7] = 0 }
      E("UNIT_SPELLCAST_START", "player", "c1", 13); E("UNIT_SPELLCAST_SUCCEEDED", "player", "c1", 13)
      local first = BavvbScanDB.book.records[#BavvbScanDB.book.records]
      E("UNIT_SPELLCAST_START", "player", "c2", 13); E("UNIT_SPELLCAST_SUCCEEDED", "player", "c2", 13)
      local second = BavvbScanDB.book.records[#BavvbScanDB.book.records]
      return { first = first.cost, second = second.cost, want1 = perUnit1, want2 = perUnit2 }`)
    expect(out.first).toBe(out.want1)
    expect(out.second).toBe(out.want2)
  })
  it('Crafts: the next craft at its cheapest, your stock first at what you paid (2.32); the queue walks its crafts one by one', () => {
    const out = runLua([WOW_STUBS, HOOKS, CORE, favLua, scanLua, apiLua, MAIL, MODEL, CRAFTING, PRICESRC, BOOK], `
      TSM_API = { GetPlayerTotals = function(s) return s == "i:8" and 2 or 0, 0, 0, 0 end } -- 2 Herb held (one craft's worth)
      BAVVB_PROF = "Alchemy"
      BAVVB_LEARNED = { [13] = true }
      BAVVB_EVENT("ADDON_LOADED", "Blizzard_Professions")
      BAVVB_EVENT("TRADE_SKILL_SHOW")
      local M = BavvbScanModel
      local function r(x) return x and math.floor(x + 0.5) end
      local function potion()
        M.resetStock()
        for _, x in ipairs(M.craftRows(BavvbScanFavorites, "Alchemy", { unknown = true })) do
          if x.rid == 13 then
            local stock = 0
            for _, pt in pairs(x.rw.walk.crafts[1].parts) do stock = stock + (pt.s or 0) end
            return { cost = r(x.cost), today = r(x.row.cheapest), profit = r(x.profit), profitToday = r(x.used.profit), stock = stock, market = r(x.mktCost) }
          end
        end
      end
      local o = {}
      o.before = potion()
      o.herbNow = BavvbScanReagentNow(8)
      do
        local res = M.prices(BavvbScanFavorites)
        local lad = BavvbScanFavCore.ladder(res.book.listings(8))
        o.herbLow = lad and lad[1][1] or o.herbNow
      end
      -- bought dearer than today: still used, at what was paid (2.32: stock is a cost base)
      BavvbScanPaidCosts = { format = "bavvbpaid", version = 1, written = 1, upTo = {}, lots = { Alliance = { [8] = "2:99999" } } }
      o.dear = potion()
      -- the 2 held were bought at 1s each: they are used
      BavvbScanPaidCosts = { format = "bavvbpaid", version = 1, written = 1, upTo = {}, lots = { Alliance = { [8] = "2:100" } } }
      o.cheap = potion()
      -- one bought at 1s, one dearer: both used, cheapest first
      BavvbScanPaidCosts = { format = "bavvbpaid", version = 1, written = 1, upTo = {}, lots = { Alliance = { [8] = "1:100,1:99999" } } }
      o.mixed = potion()
      -- the queue: 2 Potions need 4 Herb: 2 held at 1s, 2 at the queue's price
      BavvbScanPaidCosts = { format = "bavvbpaid", version = 1, written = 1, upTo = {}, lots = { Alliance = { [8] = "2:100" } } }
      BavvbScanShop().recipes = { { id = 13, count = 2 } }
      M.resetStock()
      local q = M.queueTotals(BavvbScanFavorites)
      o.market, o.saved, o.cost = q.market, q.saved, q.cost
      o.savedBy = q.savedBy[13]
      local w = q.check.recipes[13].walk
      o.qwalk = { c1 = r(w.crafts[1].cost), c2 = r(w.crafts[2].cost), cost = r(w.cost) }
      -- the Crafts row of a queued recipe: the next craft (no batch average since 2.32)
      for _, x in ipairs(M.craftRows(BavvbScanFavorites, "Alchemy", { unknown = true })) do
        if x.rid == 13 then o.avg = { n = x.avg, cost = r(x.cost) } end
      end
      -- a second recipe that doesn't use Herb gets none of the saving
      BavvbScanShop().recipes = { { id = 13, count = 2 }, { id = 10, count = 1 } }
      M.resetStock()
      q = M.queueTotals(BavvbScanFavorites)
      o.split = { potion = q.savedBy[13], bag = q.savedBy[10], saved = q.saved }
      -- the Keep % judged with inventory (2.31): a return the market figures miss passes once stock's saving counts;
      -- the caps leave room for it
      do
        local F, res = BavvbScanFavorites, M.prices(BavvbScanFavorites)
        local E = { { id = 13, count = 2 } }
        local base = BavvbScanFavCore.checkList(F, res.book.price, res.inter, E, { pct = 1000 }, {}, nil)
        local c = base.recipes[13]
        local inv = BavvbScanFavCore.checkList(F, res.book.price, res.inter, E, { pct = 1000 }, {}, nil, { [13] = c.cost * 0.95 })
        local small = BavvbScanFavCore.checkList(F, res.book.price, res.inter, E, { pct = 10 }, {}, nil, { [13] = 300 })
        local smallInv = BavvbScanFavCore.checkList(F, res.book.price, res.inter, E, { pct = 10 }, {}, nil, { [13] = 400 })
        o.keep = { base = c.flagged, inv = inv.recipes[13].flagged, invCap = inv.caps[8] ~= nil,
          capUp = (smallInv.caps[8] or 0) - (small.caps[8] or 0), sess = BavvbScanFavCore.session(inv, E).floor, atCaps = inv.recipes[13].atCaps }
      end
      return o`)
    const now2 = Math.round(2 * out.herbNow)
    // no purchase record: the 2 held at today's price; the market cost buys at the cheapest listing
    expect(out.before.cost).toBe(now2)
    expect(out.before.stock).toBe(2)
    expect(out.before.market).toBe(Math.round(2 * out.herbLow))
    expect(out.before.profit).toBe(out.before.profitToday)
    // bought dearer than today: used anyway, at what was paid
    expect(out.dear.cost).toBe(2 * 99999)
    expect(out.dear.stock).toBe(2)
    // from stock at 1s each: cost 2s, profit up by the difference
    expect(out.cheap.cost).toBe(200)
    expect(out.cheap.today).toBe(now2)
    expect(out.cheap.profitToday).toBe(out.before.profit)
    expect(out.cheap.profit).toBe(out.before.profit + now2 - 200)
    expect(out.mixed.cost).toBe(100 + 99999)
    // the queue: the first craft from stock, the second bought at the cheapest listings; the card = the crafts' sum
    expect(out.qwalk.c1).toBe(200)
    expect(out.qwalk.c2).toBe(Math.round(2 * out.herbLow))
    expect(out.qwalk.cost).toBe(out.qwalk.c1 + out.qwalk.c2)
    expect(Math.round(out.cost)).toBe(out.qwalk.cost)
    // a queued recipe's Crafts row: the next craft, no average
    expect(out.avg.n).toBeUndefined()
    expect(out.avg.cost).toBe(200)
    expect(Math.abs(out.savedBy - out.saved)).toBeLessThan(1e-6)
    expect(out.split.bag).toBe(0)
    expect(out.keep.base).toBe(true)      // 1000% at market: under it
    expect(out.keep.inv).toBe(false)      // with stock's saving: kept
    expect(out.keep.invCap).toBe(true)    // so it sets max prices again
    expect(out.keep.capUp).toBeGreaterThan(0) // a bigger saving, higher caps
    expect(Math.abs(out.keep.sess - 2 * out.keep.atCaps)).toBeLessThan(1e-6)
    expect(Math.abs(out.split.potion - out.split.saved)).toBeLessThan(1e-6)
  })
  it('unitsAtOrBelow (2.27): the held units (the cheapest used ones gone) paid at most the price; no record counts as at the price', () => {
    const out = runLua([WOW_STUBS, CORE, favLua, BOOK], `
      local U, L = BavvbScanBookCore.unitsAtOrBelow, BavvbScanBookCore.parseLots
      local lots = L("2:10,1:,3:30")
      return { U(lots, 6, 20), U(lots, 4, 20), U(lots, 1, 20), U(lots, 8, 20), U(lots, 6, 40), U({}, 5, 1) }`)
    expect(out).toEqual([
      3, // all held: 2 at 10 + the no-record one
      1, // the 2 at 10 used before: the no-record one left (30s are dearer)
      0, // one held, a 30
      5, // 2 beyond every lot count as at the price
      6, 5,
    ])
  })
  it('the queue from your stock (2.32): Get and Buy: every unit you hold is used, whatever it was paid; Get = what the bags lack', () => {
    const out = runLua([WOW_STUBS, HOOKS, CORE, favLua, scanLua, apiLua, MAIL, MODEL, CRAFTING, PRICESRC, BOOK], `
      -- Herb: 1 in the bags, 1 more on this character (bank), 3 on another character, 1 on the other account
      BAVVB_BAGS[8] = 1
      TSM_API = { GetPlayerTotals = function(s) if s == "i:8" then return 2, 3, 0, 0 end return 0, 0, 0, 0 end }
      BavvbScanPartnerStock = function(id) return id == 8 and 1 or 0 end
      BAVVB_PROF = "Alchemy"
      BAVVB_LEARNED = { [13] = true }
      BAVVB_EVENT("ADDON_LOADED", "Blizzard_Professions")
      BAVVB_EVENT("TRADE_SKILL_SHOW")
      BavvbScanShop().recipes = { { id = 13, count = 2 } } -- 4 Herb
      local M = BavvbScanModel
      local function herb()
        M.resetStock()
        for _, l in ipairs(M.queueTotals(BavvbScanFavorites).need.buy) do if l.item == 8 then return l end end
      end
      local o = {}
      -- 4 paid 1s, 2 paid far more: the 4 cheap ones cover the queue
      BavvbScanPaidCosts = { format = "bavvbpaid", version = 1, written = 1, upTo = {}, lots = { Alliance = { [8] = "4:100,2:99999" } } }
      local l = herb()
      o.cheap = { l.need, l.where.bags, l.get, l.buy }
      -- only 2 paid 1s: the dearer ones are used too (2.27-2.31 bought instead)
      BavvbScanPaidCosts = { format = "bavvbpaid", version = 1, written = 1, upTo = {}, lots = { Alliance = { [8] = "2:100,4:99999" } } }
      l = herb()
      o.dear = { l.need, l.where.bags, l.get, l.buy }
      o.where = { held = l.held, bags = l.where.bags, here = l.where.here, alts = l.where.alts, partner = l.where.partner, dearer = l.dearer }
      -- every unit paid more than today: all used
      BavvbScanPaidCosts = { format = "bavvbpaid", version = 1, written = 1, upTo = {}, lots = { Alliance = { [8] = "6:99999" } } }
      l = herb()
      o.allDear = { l.need, l.where.bags, l.get, l.buy }
      -- the bags hold the whole need, all paid more than today: nothing to buy
      BAVVB_BAGS[8] = 4
      l = herb()
      o.bagsCover = { l.need, l.where.bags, l.get, l.buy }
      -- 2.38 queue claims: the other account holds 5 and its own queue needs 3 of them: 2 are left for this queue
      BAVVB_BAGS[8] = 1
      BavvbScanPartnerStock = function(id) return id == 8 and 5 or 0 end
      BavvbScanPartnerReserved = function(id) return id == 8 and 3 or 0 end
      l = herb()
      o.claimed = { l.need, l.where.bags, l.get, l.buy, l.where.partner, l.where.reserved }
      -- its queue needs all 5 and this character holds only 1 in the bags + 1 bank + 3 alts: still covered here
      BavvbScanPartnerReserved = function(id) return id == 8 and 5 or 0 end
      l = herb()
      o.allClaimed = { l.need, l.where.bags, l.get, l.buy, l.where.partner, l.where.reserved }
      -- the alts hold none now: this queue buys what the other account's queue keeps
      TSM_API = { GetPlayerTotals = function(s) if s == "i:8" then return 2, 0, 0, 0 end return 0, 0, 0, 0 end }
      l = herb()
      o.short = { l.need, l.where.bags, l.get, l.buy, l.where.partner, l.where.reserved }
      -- the walk (Good for, Crafts costs) counts the pool less the claim too
      o.free = M.reserved(8)
      return o`)
    // need, bags, get, buy
    expect(out.cheap).toEqual([4, 1, 3, 0])
    expect(out.dear).toEqual([4, 1, 3, 0])
    expect(out.allDear).toEqual([4, 1, 3, 0])
    expect(out.bagsCover).toEqual([4, 4, 0, 0])
    expect(out.where).toEqual({ held: 4, bags: 1, here: 1, alts: 3, partner: 1, dearer: 0 })
    // need, bags, get, buy, partner (free), reserved
    expect(out.claimed).toEqual([4, 1, 3, 0, 2, 3])
    expect(out.allClaimed).toEqual([4, 1, 3, 0, 0, 5])
    expect(out.short).toEqual([4, 1, 1, 2, 0, 5])
    expect(out.free).toBe(5)
  })
})

describe('Window.lua: the new BSF window (UI overhaul step 2)', () => {
  const edits: Edits = { ...emptyEdits(), deTable: [band] }
  const favLua = exportLua(buildExport(game, compute(game, config, edits, null), edits, [band]), 1795480000)
  it('Queue: the crafts count is a box: a typed number sets it; under 1, text and Escape leave it', () => {
    const out = runLua([WOW_STUBS, CORE, favLua, scanLua, apiLua, MAIL, MODEL, CRAFTING, WINDOW], `
      BAVVB_PROF = "Tailoring"
      BAVVB_LEARNED = { [10] = true, [11] = true, [12] = true }
      BAVVB_EVENT("ADDON_LOADED", "Blizzard_Professions")
      BavvbScanBSFToggle()
      BavvbScanModel.queueAdd(10, 2, "x")
      BavvbScanDB.bsfTab = "queue"; BavvbScanBSFRefresh()
      local box = BavvbScanBSF.window().views.queue.rRows[1].count
      local function count() return BavvbScanShop().recipes[1].count end
      local function type(t, esc) box:SetText(t); if esc then box.scripts.OnEscapePressed(box) end; box.scripts.OnEditFocusLost(box) end
      local o = { shown = box.text }
      type("7"); o.typed = count(); o.text = box.text
      type("0"); o.zero = count()
      type("abc"); o.junk = count()
      type("40", true); o.esc = count(); o.escText = box.text
      return o`)
    expect(out).toEqual({ shown: '2', typed: 7, text: '7', zero: 7, junk: 7, esc: 7, escText: '7' })
  })
  it('2.32: minimize folds to the title bar; a Queue row hovers its missing reagents and a click crafts it; Craft next shows the batch as a bar', () => {
    const out = runLua([WOW_STUBS, CORE, favLua, scanLua, apiLua, MAIL, MODEL, CRAFTING, WINDOW], `
      BAVVB_PROF = "Tailoring"
      BAVVB_LEARNED = { [10] = true, [11] = true, [12] = true }
      BAVVB_EVENT("ADDON_LOADED", "Blizzard_Professions")
      BavvbScanBSFToggle()
      BavvbScanModel.queueAdd(10, 2, "x")
      BavvbScanModel.queueAdd(12, 1, "y")
      BavvbScanDB.bsfTab = "queue"; BavvbScanBSFRefresh()
      local w = BavvbScanBSF.window()
      local o = {}
      -- one queued recipe for Craft next's path: the second one, not the first
      local nx = BavvbScanModel.nextCraft(BavvbScanFavorites, "Tailoring", 12)
      local first = BavvbScanModel.nextCraft(BavvbScanFavorites, "Tailoring")
      BAVVB_BAGS = BAVVB_BAGS or {}
      for _, g in ipairs(BavvbScanFavorites.recipes[12].reagents) do BAVVB_BAGS[g[1]] = 999 end
      for _, g in ipairs(BavvbScanFavorites.recipes[10].reagents) do BAVVB_BAGS[g[1]] = 999 end
      nx = BavvbScanModel.nextCraft(BavvbScanFavorites, "Tailoring", 12)
      first = BavvbScanModel.nextCraft(BavvbScanFavorites, "Tailoring")
      o.only = (nx and nx.rid == 12 and first and first.rid == 10) or tostring(nx and nx.rid) .. "/" .. tostring(first and first.rid)
      o.onlyWhy = select(2, BavvbScanModel.nextCraft(BavvbScanFavorites, "Tailoring", 999))
      -- the row's hover and click
      local r = w.views.queue.rRows[2]
      local tip = {}
      for _, l in ipairs(r.tip) do tip[#tip + 1] = BAVVB_PLAIN(type(l) == "table" and (l[1] or "") or l) end
      o.tip = table.concat(tip, " | ")
      local clicked
      BavvbScanCraftRecipeNow = function(rid) clicked = rid end
      r.scripts.OnClick(r)
      o.clicked = clicked
      -- Details: the recipe's card beside the queue, the Queue tab stays; again = hidden
      r.card.onClick(r.card)
      local card = w.views.queue.card
      o.card = { tab = BavvbScanDB.bsfTab, shown = card:IsShown(), name = BAVVB_PLAIN(card.name.text), label = BAVVB_PLAIN(r.card.label.text),
        cost = BAVVB_PLAIN(card.stats[1].k.text) }
      r.card.onClick(r.card)
      o.cardHidden = card:IsShown()
      -- minimize and restore
      w:SetMinimized(true)
      o.min = { BavvbScanDB.bsfWin.min, w.tabsFrame:IsShown(), w.body:IsShown() }
      BavvbScanBSFRefresh()
      w:SetMinimized(false)
      o.restored = { BavvbScanDB.bsfWin.min == nil, w.tabsFrame:IsShown(), w.body:IsShown() }
      -- the progress bar: a batch of 4, one made, half way through the second cast
      local busy = { rid = 10, name = "x", left = 3, total = 4 }
      BavvbScanCraftBusy = function() return busy end
      GetTime = function() return 10 end
      UnitCastingInfo = function() return "x", "", "", 9000, 11000 end
      local c = w.views.queue.craft
      c.GetWidth = function() return 402 end
      local fw, sw
      c.fill.SetWidth = function(_, x) fw = x end
      c.strip.SetWidth = function(_, x) sw = x end
      c:progress()
      o.bar = { fw, sw }
      busy = nil
      c:progress()
      o.barGone = c.fill.shown
      return o`)
    expect(out.only).toBe(true)
    expect(out.onlyWhy).toBe("that recipe isn't queued")
    expect(out.tip).toMatch(/Can craft now/)
    expect(out.tip).toMatch(/MISSING FROM YOUR BAGS|Your bags hold every reagent/)
    expect(out.clicked).toBe(12)
    expect(out.card.tab).toBe('queue')
    expect(out.card.shown).toBe(true)
    expect(out.card.label).toBe('Hide')
    expect(out.card.cost).toBe('Your cost (next craft)')
    expect(out.cardHidden).toBe(false)
    expect(out.min).toEqual([true, false, false])
    expect(out.restored).toEqual([true, true, true])
    expect(out.bar).toEqual([200, 150]) // this cast half done (400 x 0.5); the batch 400 x (1 + 0.5) / 4
    expect(out.barGone).toBe(false)
  })
  it('2.44: the Rarity filter: only that rarity; unseen items are asked for once and appear when loaded; the selected recipe stays', () => {
    const out = runLua([WOW_STUBS, CORE, favLua, scanLua, apiLua, MAIL, MODEL, CRAFTING, WINDOW], `
      BAVVB_PROF = "Tailoring"
      BAVVB_LEARNED = { [10] = true, [11] = true, [12] = true }
      local product = {}
      for rid, r in pairs(BavvbScanFavorites.recipes) do product[rid] = r.product end
      local quality, asked = { [product[10]] = 2 }, {} -- the Bag is uncommon; the Robe not seen yet; others common
      for rid, id in pairs(product) do if rid ~= 10 and rid ~= 12 then quality[id] = 1 end end
      C_Item.GetItemQualityByID = function(id) return quality[id] end
      C_Item.RequestLoadItemDataByID = function(id) asked[#asked + 1] = id end
      BAVVB_EVENT("ADDON_LOADED", "Blizzard_Professions")
      BavvbScanBSFToggle()
      local v = BavvbScanBSF.window().views.crafts
      local function rows() local o = {} for _, x in ipairs(v.table.items) do o[#o + 1] = x.rid end table.sort(o) return o end
      local function pick(label)
        v.fRarity.onClick(v.fRarity)
        for _, b in ipairs(BavvbScanBSFMenu.buttons) do if b.shown and BAVVB_PLAIN(b.label.text) == label then b.scripts.OnClick(b) return end end
      end
      local o = { all = rows(), askedBefore = #asked }
      pick("Uncommon")
      o.uncommon, o.label, o.count = rows(), v.fRarity.label.text, v.count.text
      BavvbScanBSFRefresh()
      o.asked, o.robe = asked, product[12]
      quality[product[12]] = 2
      BAVVB_EVENT("ITEM_DATA_LOAD_RESULT", product[12], true)
      o.loaded, o.countLoaded = rows(), v.count.text
      pick("Epic"); o.epic = rows()
      BavvbScanBSF.state.sel = 10; BavvbScanBSFRefresh(); o.kept = rows()
      BavvbScanBSF.state.sel = nil
      pick("All rarities"); o.back, o.saved = rows(), BavvbScanDB.craftFilter.quality == nil
      return o`)
    expect(out.all).toEqual(expect.arrayContaining([10, 12]))
    expect(out.askedBefore).toBe(0) // nothing is asked for until the filter is used
    expect(out.uncommon).toEqual([10])
    expect(out.label).toBe('Uncommon')
    expect(out.count).toBe('1 recipe · 1 loading')
    expect(out.asked).toEqual([out.robe]) // once, however often the list is redrawn
    expect(out.loaded).toEqual([10, 12])
    expect(out.countLoaded).toBe('2 recipes')
    expect(Object.keys(out.epic)).toHaveLength(0)
    expect(out.kept).toEqual([10])
    expect(out.back).toEqual(out.all)
    expect(out.saved).toBe(true)
  })
  it('2.42: a typed listing price: Sells for after the cut, Profit follows; with a reagent what-if; Reset, Escape, BoP, another recipe', () => {
    const out = runLua([WOW_STUBS, CORE, favLua, scanLua, apiLua, MAIL, MODEL, CRAFTING, WINDOW], `
      BAVVB_PROF = "Tailoring"
      BAVVB_LEARNED = { [10] = true, [11] = true, [12] = true }
      BAVVB_EVENT("ADDON_LOADED", "Blizzard_Professions")
      BavvbScanBSFToggle()
      local d = BavvbScanBSF.window().views.crafts.detail
      -- the game drops the focus when told to; the stand-in frames don't
      d.saleEdit.ClearFocus = function(self) self.scripts.OnEditFocusLost(self) end
      local M, m, p = BavvbScanModel, BavvbScanBSF.money, BavvbScanBSF.profit
      local function item(rid) return M.craftItem(BavvbScanFavorites, rid) end
      local function open(rid) d:Set(item(rid)) end
      local function type(t, esc)
        d.saleBtn.scripts.OnClick(d.saleBtn)
        d.saleEdit:SetText(t)
        d.saleEdit.scripts[esc and "OnEscapePressed" or "OnEnterPressed"](d.saleEdit)
        d:Set(d.item)
      end
      local function cards() return { BAVVB_PLAIN(d.stats[1].v.text), BAVVB_PLAIN(d.stats[2].v.text), BAVVB_PLAIN(d.stats[3].v.text) } end
      local o = {}
      open(10)
      local x = d.item
      o.real = cards()
      type("10g")
      o.typed, o.label, o.meta = cards(), BAVVB_PLAIN(d.stats[2].k.text), BAVVB_PLAIN(d.meta.text)
      o.wantTyped = { BAVVB_PLAIN(m(x.cost)), BAVVB_PLAIN(m(95000)), BAVVB_PLAIN(p(95000 - x.cost)) }
      type("20g", true); o.escape = cards()
      type("abc"); o.junk = cards()
      -- together with a reagent what-if: 2 Bolts at 1g, the rest as it was
      d.wi.items[2] = 10000; d:Set(d.item)
      o.both = cards()
      d.wi.items = {}
      d.wiReset.onClick(d.wiReset); d:Set(d.item)
      o.reset, o.resetShown = cards(), d.wiReset:IsShown()
      type("10g"); type(""); o.empty = cards()
      d.saleBtn.scripts.OnClick(d.saleBtn); d.saleEdit:ClearFocus(); o.untouched = d.wi.sale == nil
      -- half-typed when another recipe opens: not carried over; the Robe binds on pickup, so no box there
      d.saleBtn.scripts.OnClick(d.saleBtn); d.saleEdit:SetText("77g")
      open(12)
      o.other, o.bop, o.editShown = d.wi.sale == nil, d.saleBtn:IsShown(), d.saleEdit:IsShown()
      -- two made on average: the price is for one
      open(13); type("1g")
      o.two = BAVVB_PLAIN(d.stats[2].v.text)
      return o`)
    expect(out.typed).toEqual(out.wantTyped)
    expect(out.typed[1]).toBe('9g 50s')
    expect(out.label).toBe('After 5% cut')
    expect(out.meta).toMatch(/listed at 10g 00s each/)
    expect(out.escape).toEqual(out.typed)
    expect(out.junk).toEqual(out.typed)
    expect(out.both).toEqual(['2g 01s', '9g 50s', '+7g 49s'])
    expect(out.reset).toEqual(out.real)
    expect(out.resetShown).toBe(false)
    expect(out.empty).toEqual(out.real)
    expect(out.untouched).toBe(true)
    expect([out.other, out.bop, out.editShown]).toEqual([true, false, false])
    expect(out.two).toBe('1g 90s')
  })
  it('price chart (Stock tab): FavCore.history from hist (30 days) or hourly (7), a range, gaps kept; the chart draws the selected material', () => {
    const out = runLua([WOW_STUBS, CORE, favLua, scanLua, apiLua, MAIL, MODEL, CRAFTING, WINDOW], `
      local o = {}
      local H, T = 3600, 1796000000
      local hours, vals = {}, {}
      for i = 0, 30 * 24 - 1 do hours[#hours + 1] = T + i * H; vals[#vals + 1] = (i % 50 == 7) and "" or tostring(1000 + i) end
      BavvbScanApi.Alliance.histHours, BavvbScanApi.Alliance.hist = table.concat(hours, ","), { [3] = table.concat(vals, ",") }
      BavvbScanApi.Alliance.hours, BavvbScanApi.Alliance.hourly = (T + 10 * H) .. "," .. (T + 11 * H), { [8] = "5,6" }
      local h30 = BavvbScanFavCore.history(BavvbScanApi, "Alliance", 3, 30)
      local h3 = BavvbScanFavCore.history(BavvbScanApi, "Alliance", 3, 3)
      local h7 = BavvbScanFavCore.history(BavvbScanApi, "Alliance", 8, 7)
      o.n30, o.n3, o.days30, o.days7 = #h30.points, #h3.points, h30.days, h7.days
      o.gap = h30.points[8][2] == false
      o.last = h3.points[#h3.points][2]
      o.h7 = { h7.points[1][2], h7.points[2][2] }
      o.none = BavvbScanFavCore.history(BavvbScanApi, "Alliance", 999, 7) == nil
      -- the Stock tab: material 3 (Cloth) with a target is selected and charted
      BavvbScanDB.stockTargets = { [3] = { n = 50, k = "m", t = 5 } }
      BAVVB_PROF = "Tailoring"
      BAVVB_LEARNED = { [10] = true, [11] = true, [12] = true }
      BAVVB_EVENT("ADDON_LOADED", "Blizzard_Professions")
      BavvbScanBSFToggle()
      BavvbScanDB.bsfTab = "stock"; BavvbScanDB.bsfChartDays = 3; BavvbScanBSFRefresh()
      local v = BavvbScanBSF.window().views.stock
      local ch = v.chart
      local shown = 0
      for _, l in ipairs(ch.lines) do if l.shown then shown = shown + 1 end end
      o.chartShown, o.empty, o.lines = ch:IsShown(), ch.empty.shown, shown
      o.sel = v.mRows[1].isSel
      return o`)
    expect(out.n30).toBe(720)
    expect(out.n3).toBe(73) // the last 3 days' hours, both ends included
    expect([out.days30, out.days7]).toEqual([30, 7])
    expect(out.gap).toBe(true) // a blank hour breaks the line
    expect(out.last).toBe(1719)
    expect(out.h7).toEqual([5, 6]) // not in hist: the 7-day hourly table
    expect(out.none).toBe(true)
    expect(out.chartShown).toBe(true)
    expect(out.empty).toBe(false)
    expect(out.lines).toBeGreaterThan(60) // price segments (72 hours, one gap) plus the dashed 7-day line when priced
    expect(out.sel).toBe(true)
  })
  it('money: whole gold from 100g, gold + silver, silver + copper; sign; a dash for none', () => {
    const out = runLua([WOW_STUBS, CORE, favLua, MAIL, MODEL, CRAFTING, WINDOW], `
      local m, p = BavvbScanBSF.money, BavvbScanBSF.profit
      return { BAVVB_PLAIN(m(12345678)), BAVVB_PLAIN(m(414500)), BAVVB_PLAIN(m(3412)), BAVVB_PLAIN(m(12)), BAVVB_PLAIN(m(nil)),
        BAVVB_PLAIN(p(69927)), BAVVB_PLAIN(p(-4521)), BAVVB_PLAIN(m(12345678901)) }`)
    expect(out).toEqual(['1,235g', '41g 45s', '34s 12c', '12c', '—', '+6g 99s', '-45s 21c', '1,234,568g']) // Arial Narrow: a plain minus
  })
  it('/bsf opens it on Crafts; a profession opening shows it; rows = the model; sort, star, filter; a second /bsf closes it', () => {
    const out = runLua([WOW_STUBS, CORE, favLua, scanLua, apiLua, MAIL, MODEL, CRAFTING, WINDOW], `
      local o = {}
      BAVVB_PROF = "Tailoring"
      BAVVB_LEARNED = { [10] = true, [11] = true, [12] = true }
      BAVVB_EVENT("ADDON_LOADED", "Blizzard_Professions")
      SlashCmdList = SlashCmdList or {}
      BavvbScanBSFToggle()
      local w = BavvbScanBSF.window()
      o.shown = w:IsShown()
      -- a profession opens: BSF shows
      w:Hide()
      BAVVB_EVENT("TRADE_SKILL_SHOW")
      o.newShown = w:IsShown()
      -- it closes with the profession; and its × closes the profession
      BAVVB_EVENT("TRADE_SKILL_CLOSE")
      o.closedWith = not w:IsShown()
      BAVVB_EVENT("TRADE_SKILL_SHOW")
      local closedProf = false
      C_TradeSkillUI.CloseTradeSkill = function() closedProf = true end
      w.close.onClick(w.close)
      o.xClosesProf = closedProf
      BAVVB_EVENT("TRADE_SKILL_SHOW")
      o.reopened = w:IsShown()
      -- at once: Blizzard's window showing hands over in the same frame, before TRADE_SKILL_SHOW
      w.close.onClick(w.close)
      ProfessionsFrame.scripts.OnShow(ProfessionsFrame)
      o.instant = w:IsShown()
      local t = w.views.crafts.table
      local function rowsText()
        local r = {}
        for _, row in ipairs(t.rows) do
          if row.item then
            local cells = {}
            for c = 2, #row.cells do cells[#cells + 1] = BAVVB_PLAIN(row.cells[c].text) end
            r[#r + 1] = table.concat(cells, " | ")
          end
        end
        return r
      end
      o.rows = rowsText()
      -- the hover: a small statement, drawn as BSF's own card
      t.rows[1].scripts.OnEnter(t.rows[1])
      o.card = BavvbScanBSFCard ~= nil and BavvbScanBSFCard:IsShown()
      o.tip = {}
      for _, l in ipairs(t.opts.tip(t.items[1])) do
        if type(l) == "table" and l[1] and not l.rule and not l.gap then o.tip[#o.tip + 1] = BAVVB_PLAIN(l[1]) .. (l.total and " [total]" or "") end
      end
      o.items = {}
      for _, x in ipairs(t.items) do o.items[#o.items + 1] = { name = x.name, profit = x.profit, cost = x.cost, revenue = x.revenue } end
      -- the detail panel (step 3): a click selects; figures, one line per reagent; Add to queue; a second click closes it
      local first = t.items[1]
      t.opts.onClick(first, "LeftButton")
      local d = w.views.crafts.detail
      o.detail = { shown = d:IsShown(), name = BAVVB_PLAIN(d.name.text), cost = BAVVB_PLAIN(d.stats[1].v.text),
        sells = BAVVB_PLAIN(d.stats[2].v.text), profit = BAVVB_PLAIN(d.stats[3].v.text), costLabel = BAVVB_PLAIN(d.stats[1].k.text) }
      o.want = { name = first.name, cost = BAVVB_PLAIN(BavvbScanBSF.money(first.cost)), sells = BAVVB_PLAIN(BavvbScanBSF.money(first.revenue)),
        profit = BAVVB_PLAIN(BavvbScanBSF.profit(first.profit)) }
      local shownLines = 0
      for _, r in ipairs(d.lines) do if r.shown then shownLines = shownLines + 1 end end
      o.lines, o.wantLines = shownLines, #first.row.lines
      -- the row's own count box and Add (the old window's inline way): 3 typed, then Add; Enter with a blank box adds 1
      do
        local ac
        for c, col in ipairs(t.cols) do if col.key == "add" then ac = c end end
        o.addLast = ac == #t.cols
        local row = t.rows[1]
        local a = row.cells[ac]
        local b0 = BavvbScanModel.countOf(row.item.rid) or 0
        a.box:SetText("3"); a.box.scripts.OnEditFocusLost(a.box) -- typed, then the click on Add takes the focus
        a.btn.onClick(a.btn)
        local b1 = BavvbScanModel.countOf(row.item.rid) or 0
        a.box.scripts.OnEnterPressed(a.box)
        o.rowAdd = { b1 - b0, (BavvbScanModel.countOf(row.item.rid) or 0) - b1, a.box:GetText() }
        BavvbScanModel.queueRemove(row.item.rid)
      end
      local before = BavvbScanModel.countOf(first.rid) or 0
      state = BavvbScanBSF.state
      state.addQty = 3
      d.add.onClick(d.add)
      o.queuedMore = (BavvbScanModel.countOf(first.rid) or 0) - before
      o.queuedNote = BAVVB_PLAIN(d.queued.text)
      -- the queue strip along the bottom of Crafts, and the Open queue link
      o.strip = BAVVB_PLAIN(w.views.crafts.strip.t.text)
      o.openShown = d.open:IsShown()
      d.open.onClick(d.open)
      o.tabAfterOpen = BavvbScanDB.bsfTab
      local qv = w.views.queue
      qv.back.onClick(qv.back)
      o.tabAfterBack = BavvbScanDB.bsfTab
      -- right-click adds the product to Stock; the panel's button then shows held / target
      BavvbScanDB.stockSeedVersion = 99
      BavvbScanDB.stockTargets = {}
      t.opts.onClick(first, "RightButton")
      o.stockAdded = BavvbScanDB.stockTargets[first.product] and BavvbScanDB.stockTargets[first.product].n
      state.sel = first.rid
      BavvbScanBSFRefresh()
      o.stockBtn = BAVVB_PLAIN(d.stock.label.text)
      BavvbScanDB.bsfTab = "crafts"
      BavvbScanBSFRefresh()
      -- switching the exit keeps it listed and its panel open, even under Profitable (it vanished, Josh 2026-12-13)
      local _, filt = BavvbScanModel.settings()
      filt.profitable = true
      BavvbScanShop().exits[first.rid] = "Vendor"
      BavvbScanBSFRefresh()
      local still = false
      for _, x in ipairs(t.items) do if x.rid == first.rid then still = true end end
      o.keptAfterExit = still and d:IsShown()
      -- the Exit filter: only recipes on that exit (the selected one stays)
      local _, filt2 = BavvbScanModel.settings()
      filt2.exit = "AH"
      state.sel = nil
      BavvbScanBSFRefresh()
      local allAH = true
      for _, x in ipairs(t.items) do if not (x.used and x.used.name == "AH") then allAH = false end end
      o.exitFiltered = allAH
      filt2.exit = nil
      state.sel = first.rid
      filt.profitable = false
      BavvbScanShop().exits[first.rid] = nil
      BavvbScanBSFRefresh()
      -- the stepper
      d.plus.onClick(d.plus); d.plus.onClick(d.plus); d.minus.onClick(d.minus)
      o.stepped = BavvbScanBSF.state.addQty
      for _, x in ipairs(t.items) do if x.rid == first.rid then t.opts.onClick(x, "LeftButton") end end
      o.closedAgain = not d:IsShown()
      -- sort by name, then star the last one: starred first
      t.headCells[2].scripts.OnClick(t.headCells[2])
      o.byName = {}
      for _, x in ipairs(t.items) do o.byName[#o.byName + 1] = x.name end
      t.opts.onStar(t.items[#t.items])
      o.starredFirst = t.items[1].name
      o.tab = w.views.crafts:IsShown()
      o.queueHidden = not w.views.queue:IsShown()
      -- column widths: a saved width moves the columns after it; double-clicking the grip resets it
      local before = t:Positions()[5].x -- the column after Cost (star, Recipe, Exit, Cost, ...)
      BavvbScanDB.bsfCols.crafts.cost = 150
      t:Layout()
      o.moved = t:Positions()[5].x - before
      t.grips.cost.scripts.OnDoubleClick(t.grips.cost)
      o.reset = t:Positions()[5].x - before
      -- reorder: Cost moved to the end, saved; the star stays first
      local costAt
      for i, c in ipairs(t.cols) do if c.key == "cost" then costAt = i end end
      t:Move(costAt, #t.cols)
      o.lastCol = t.cols[#t.cols].key
      o.savedOrder = BavvbScanDB.bsfColOrder.crafts[#BavvbScanDB.bsfColOrder.crafts]
      o.firstCol = t.cols[1].key
      o.cellsFollow = t.rows[1].cells[#t.cols] ~= nil and BAVVB_PLAIN(t.rows[1].cells[#t.cols].text) ~= ""
      t:Move(#t.cols, costAt)
      -- the profession dropdown: the professions this character has opened; picking one shows it
      BavvbScanDB.known["Player-1-ABC"].Alchemy = { at = 1, learned = 1, matched = 0, ids = {} } -- Alchemy opened once before
      -- the game's list wins: this character knows Alchemy and Tailoring now (and Cooking, not in the recipe file)
      GetProfessions = function() return 1, 2, nil, nil, 3 end
      GetProfessionInfo = function(i) return ({ "Alchemy", "Tailoring", "Cooking" })[i] end
      w.prof.onClick(w.prof)
      local menu = BavvbScanBSFMenu
      o.menu = {}
      for _, b in ipairs(menu.buttons) do if b.shown then o.menu[#o.menu + 1] = BAVVB_PLAIN(b.label.text) end end
      for _, b in ipairs(menu.buttons) do if BAVVB_PLAIN(b.label.text) == "Alchemy" then b.scripts.OnClick(b) end end
      o.picked = BAVVB_PLAIN(w.prof.label.text)
      o.pickedRows = #t.items
      -- Alchemy dropped since: the game no longer lists it, so neither does the dropdown
      GetProfessions = function() return 2 end
      w.prof.onClick(w.prof)
      o.menuNow = {}
      for _, b in ipairs(menu.buttons) do if b.shown then o.menuNow[#o.menuNow + 1] = BAVVB_PLAIN(b.label.text) end end
      -- the swap (like TSM): Blizzard window switches to Blizzard's and is remembered; its BSF button switches back
      w.blizz.onClick(w.blizz)
      o.swap = { mode = tostring(BavvbScanDB.bsfHideBlizz), bsf = w:IsShown() }
      BAVVB_EVENT("TRADE_SKILL_SHOW")
      o.swapReopen = { bsf = w:IsShown(), button = ProfessionsFrame.bsfButton ~= nil and ProfessionsFrame.bsfButton:IsShown() }
      ProfessionsFrame.bsfButton.onClick(ProfessionsFrame.bsfButton)
      o.swapBack = { mode = tostring(BavvbScanDB.bsfHideBlizz), bsf = w:IsShown() }
      -- the font picker: switching applies to every font string at once
      BavvbScanDB.bsfFont = "friz"
      o.fontOk = pcall(function() BavvbScanBSFRefresh() end)
      BavvbScanBSFToggle()
      o.afterToggle = w:IsShown()
      return o`)
    expect(out.shown).toBe(true)
    expect(out.newShown).toBe(true)
    expect(out.closedWith).toBe(true)
    expect(out.xClosesProf).toBe(true)
    expect(out.reopened).toBe(true)
    expect(out.instant).toBe(true)
    expect(out.detail.shown).toBe(true)
    expect(out.addLast).toBe(true)
    expect(out.rowAdd).toEqual([3, 1, ''])
    expect(out.detail).toMatchObject({ name: out.want.name, cost: out.want.cost, sells: out.want.sells, profit: out.want.profit })
    expect(out.detail.costLabel).toBe('Your cost (next craft)')
    expect(out.lines).toBe(out.wantLines)
    expect(out.queuedMore).toBe(3)
    expect(out.queuedNote).toMatch(/^Queued 3/)
    expect(out.strip).toMatch(/^\d+ recipes? · \d+ crafts?.*Profit [+−-]/)
    expect(out.openShown).toBe(true)
    expect(out.tabAfterOpen).toBe('queue')
    expect(out.tabAfterBack).toBe('crafts')
    expect(out.stockAdded).toBe(5)
    expect(out.stockBtn).toMatch(/^Stock \d+ \/ 5$/)
    expect(out.closedAgain).toBe(true)
    expect(out.keptAfterExit).toBe(true)
    expect(out.exitFiltered).toBe(true)
    expect(out.stepped).toBe(2)
    expect(out.rows.length).toBeGreaterThan(0)
    expect(out.rows.length).toBe(out.items.length)
    expect(out.card).toBe(true)
    expect(out.tip[1]).toMatch(/^Sells for/)
    expect(out.tip[2]).toBe('Your cost (next craft)') // 2.32: the next craft at its cheapest
    expect(out.tip[3]).toMatch(/^Profit.* \[total\]$/)
    expect(out.tip).toContain('Market cost (buy all now)') // the market cost beside it
    // each row's profit = Sells for - Cost (the model's figures)
    for (const x of out.items) if (x.profit != null && x.cost != null && x.revenue != null) expect(Math.abs(x.revenue - x.cost - x.profit)).toBeLessThan(1)
    expect([...out.byName]).toEqual([...out.byName].sort((a: string, b: string) => a.localeCompare(b))) // a first click on Recipe: A to Z
    expect(out.starredFirst).toBe(out.byName[out.byName.length - 1])
    expect(out.tab).toBe(true)
    expect(out.queueHidden).toBe(true)
    expect(out.afterToggle).toBe(false)
    expect(out.swap).toEqual({ mode: 'false', bsf: false })
    expect(out.swapReopen).toEqual({ bsf: false, button: true })
    expect(out.swapBack).toEqual({ mode: 'nil', bsf: true })
    expect(out.fontOk).toBe(true)
    expect(out.moved).toBeGreaterThan(0) // the columns share the table's width: Cost's bigger share moves the rest right
    expect(out.reset).toBe(0)
    expect(out.lastCol).toBe('cost')
    expect(out.savedOrder).toBe('cost')
    expect(out.firstCol).toBe('star')
    expect(out.cellsFollow).toBe(true)
    expect(out.menu).toEqual(['Alchemy', 'Tailoring'])
    expect(out.picked).toMatch(/^Alchemy/)
    expect(out.menuNow).toEqual(['Tailoring'])
    expect(out.pickedRows).toBeGreaterThan(0)
  })
})

describe('Window.lua: the new Queue tab (UI overhaul step 4)', () => {
  const edits: Edits = { ...emptyEdits(), deTable: [band] }
  const favLua = exportLua(buildExport(game, compute(game, config, edits, null), edits, [band]), 1795480000)
  it("heldPaid ('Yours'): the units held (the cheapest used ones gone) with a purchase record, their cost", () => {
    const out = runLua([WOW_STUBS, CORE, favLua, BOOK], `
      local P, L = BavvbScanBookCore.heldPaid, BavvbScanBookCore.parseLots
      local lots = L("2:10,1:,3:30")
      local function f(h, p) local r = P(lots, h, p) return r.units .. ":" .. r.cost end
      return { f(6, 20), f(4, 20), f(1, 20), f(0, 20) }`)
    expect(out).toEqual(['5:110', '3:90', '1:30', '0:0']) // 4 held: the 10s used, the no-record one held but not counted
  })
  it('figures = the model; a row per recipe and reagent; stepper, remove; Make list; Craft next; Clear twice', () => {
    const out = runLua([WOW_STUBS, CORE, favLua, scanLua, apiLua, MAIL, MODEL, CRAFTING, WINDOW], `
      local o = {}
      C_Timer.After = function(d, fn) if d < 1 then fn() end end -- the 3 s / 5 s "again" resets must not fire at once
      local made = {}
      Auctionator = { API = { v1 = { CreateShoppingList = function(caller, name, terms) made[#made + 1] = terms end } } }
      BAVVB_PROF = "Tailoring"
      BAVVB_LEARNED = { [10] = true, [11] = true, [12] = true }
      BAVVB_EVENT("ADDON_LOADED", "Blizzard_Professions")
      BavvbScanShop().recipes = { { id = 10, count = 2 }, { id = 12, count = 1 } }
      BavvbScanBSFToggle("new")
      BAVVB_EVENT("TRADE_SKILL_SHOW")
      BavvbScanDB.bsfTab = "queue"
      BavvbScanBSFRefresh()
      local w = BavvbScanBSF.window()
      local v = w.views.queue
      local q = BavvbScanModel.queueTotals(BavvbScanFavorites)
      o.cards = { BAVVB_PLAIN(v.cards[1].v.text), BAVVB_PLAIN(v.cards[2].v.text), BAVVB_PLAIN(v.cards[3].v.text) }
      o.want = { BAVVB_PLAIN(BavvbScanBSF.money(q.revenue)), BAVVB_PLAIN(BavvbScanBSF.money(q.cost)), BAVVB_PLAIN(BavvbScanBSF.profit(q.profit)) }
      o.sum = q.revenue - q.cost - q.profit
      local function shown(list) local n = 0 for _, r in ipairs(list) do if r.shown then n = n + 1 end end return n end
      o.recipeRows, o.reagentRows, o.wantReagents = shown(v.rRows), shown(v.gRows), #q.need.buy + #q.need.vendor
      -- the reagents: list + detail; the detail's sum adds up and matches the row; a click switches it
      local function detail()
        local o2 = {}
        for i, f in ipairs(v.gDet.L) do if f.shown then o2[BAVVB_PLAIN(f.text)] = BAVVB_PLAIN(v.gDet.R[i].text) end end
        return o2
      end
      local function selRow() for _, r in ipairs(v.gRows) do if r.shown and r.isSel then return r end end end
      local det = detail()
      local row = selRow()
      o.dsum = { need = tonumber(det["Need"]), bags = tonumber(det["− In your bags"]), get = tonumber(det["− Get"]),
        buy = tonumber(det["= Buy"] or det["= Buy (vendor)"]), rowBuy = tonumber(BAVVB_PLAIN(row.buy.text)) or 0,
        rowGet = tonumber(BAVVB_PLAIN(row.get.text)) or 0 }
      local second
      for _, r in ipairs(v.gRows) do if r.shown and not r.isSel then second = r break end end
      second.scripts.OnClick(second)
      o.switched = BavvbScanBSF.state.gsel == second.item and BAVVB_PLAIN(v.gDet.name.text) ~= ""
      -- stepper and remove
      v.rRows[1].plus.onClick(v.rRows[1].plus)
      o.afterPlus = BavvbScanShop().recipes[1].count
      v.rRows[2].del.onClick(v.rRows[2].del)
      o.afterDel = #BavvbScanShop().recipes
      -- Make list (asks first when a recipe is under its Keep %, then makes it)
      v.make.onClick(v.make)
      if #made == 0 then v.make.onClick(v.make) end
      o.listMade = #made
      o.note = BAVVB_PLAIN(v.note.text)
      o.craft = BAVVB_PLAIN(v.craft.label.text)
      -- Clear: twice
      v.clear.onClick(v.clear)
      o.afterOneClear = #BavvbScanShop().recipes
      v.clear.onClick(v.clear)
      o.afterClear = #BavvbScanShop().recipes
      o.empty = v.empty:IsShown()
      return o`)
    expect(out.cards).toEqual(out.want)
    expect(Math.abs(out.sum)).toBeLessThan(1)
    expect(out.recipeRows).toBe(2)
    expect(out.reagentRows).toBe(out.wantReagents)
    expect(out.dsum.need - out.dsum.bags - out.dsum.get).toBe(out.dsum.buy)
    expect(out.dsum.buy).toBe(out.dsum.rowBuy)
    expect(out.dsum.get).toBe(out.dsum.rowGet)
    expect(out.switched).toBe(true)
    expect(out.afterPlus).toBe(3)
    expect(out.afterDel).toBe(1)
    expect(out.listMade).toBe(1)
    expect(out.note).toMatch(/^Made "|Nothing/)
    expect(out.craft.length).toBeGreaterThan(0)
    expect(out.afterOneClear).toBe(1)
    expect(out.afterClear).toBe(0)
    expect(out.empty).toBe(true)
  })
})

describe('Window.lua: the new Stock tab (UI overhaul step 5)', () => {
  const edits: Edits = { ...emptyEdits(), deTable: [band] }
  const favLua = exportLua(buildExport(game, compute(game, config, edits, null), edits, [band]), 1795480000)
  it('crafted goods and materials as rows; cover − / +; Restock; a total', () => {
    const out = runLua([WOW_STUBS, CORE, favLua, scanLua, apiLua, MAIL, MODEL, CRAFTING, WINDOW], `
      local o = {}
      BAVVB_PROF = "Tailoring"
      BAVVB_LEARNED = { [10] = true, [11] = true, [12] = true }
      BAVVB_EVENT("ADDON_LOADED", "Blizzard_Professions")
      local robe = BavvbScanFavorites.recipes[12].product
      BavvbScanDB.stockSeedVersion = 99
      BavvbScanDB.stockTargets = { [3] = { n = 50, k = "m", t = 5 }, [8] = { n = 0, k = "m", t = 5, auto = true },
        [robe] = { n = 2, k = "c", t = 5, cover = 1 } }
      BavvbScanBSFToggle("new")
      BAVVB_EVENT("TRADE_SKILL_SHOW")
      BavvbScanDB.bsfTab = "stock"
      BavvbScanBSFRefresh()
      local v = BavvbScanBSF.window().views.stock
      local function shown(list) local n = 0 for _, r in ipairs(list) do if r.shown then n = n + 1 end end return n end
      o.crafted, o.materials = shown(v.cRows), shown(v.mRows)
      o.robeTarget = BAVVB_PLAIN(v.cRows[1].target.label.text)
      v.cRows[1].plus.onClick(v.cRows[1].plus)
      o.coverUp = BavvbScanDB.stockTargets[robe].cover
      v.cRows[1].minus.onClick(v.cRows[1].minus)
      o.coverBack = BavvbScanDB.stockTargets[robe].cover
      -- plain Restock leaves the Auctionator list alone; shift-click remakes it (2.46)
      local lists = {}
      Auctionator = { API = { v1 = { CreateShoppingList = function(_, name, terms) lists[#lists + 1] = { name, #terms } end,
        ConvertToSearchString = function(_, t) return t.searchString end } } }
      v.queueBtn.onClick(v.queueBtn)
      o.plainLists = #lists
      BavvbScanShop().recipes = {}
      IsShiftKeyDown = function() return true end -- the full shortfall; no CraftSync here, so no question first
      v.queueBtn.onClick(v.queueBtn)
      o.queued = #BavvbScanShop().recipes
      o.note = BAVVB_PLAIN(v.note.text)
      o.lists, o.listed = #lists, lists[1] and lists[1][2]
      Auctionator = nil
      BavvbScanShop().recipes = {}
      v.queueBtn.onClick(v.queueBtn)
      o.noAuctionator = BAVVB_PLAIN(v.note.text)
      o.total = v.total:IsShown()
      return o`)
    expect(out.crafted).toBe(1)
    expect(out.materials).toBeGreaterThanOrEqual(1)
    expect(out.robeTarget).toBe('2')
    expect(out.coverUp).toBe(2)
    expect(out.coverBack).toBe(1)
    expect(out.queued).toBe(1)
    expect(out.plainLists).toBe(0)
    expect(out.lists).toBe(1)
    expect(out.listed).toBeGreaterThan(0)
    expect(out.note).toMatch(new RegExp(`^Restock: queued 2 crafts \\(1 recipe\\)\\. List updated: ${out.listed} items?\\.$`))
    expect(out.noAuctionator).toMatch(/^Restock: queued 2 crafts.*Auctionator isn't loaded/)
    expect(out.total).toBe(true)
  })
})

describe('PriceSource.lua login check for the TSM patch', () => {
  it('stays quiet when TSM lists the sources (TSM keeps their capitals), warns when one is missing', () => {
    const run = (keys: string) => runLua([WOW_STUBS, CORE, PRICESRC], `
      local said = {}
      print = function(s) said[#said + 1] = s end
      TSM_API = { GetPriceSourceKeys = function(t) for _, k in ipairs({ ${keys} }) do t[#t + 1] = k end return t end }
      BAVVB_EVENT("PLAYER_LOGIN")
      return said`)
    expect(run('"DBMarket", "BSNow", "BSCost", "BSCostNow", "BSPaid"')).toEqual([])
    expect(run('"BSNow", "BSCost"')[0]).toMatch(/before BSCostNow/)
    expect(run('"BSNow", "BSCost", "BSCostNow"')[0]).toMatch(/before BSPaid/)
    expect(run('"DBMarket"')[0]).toMatch(/no BavvbScan price sources/)
  })
})

describe('CraftSync.lua shares crafts with the other account\'s client', () => {
  const edits: Edits = { ...emptyEdits(), deTable: [band] }
  const favLua = exportLua(buildExport(game, compute(game, config, edits, null), edits, [band]), 1795480000)
  const STUBS = `
    function hooksecurefunc(t, name, fn)
      if type(t) == "string" then local old = _G[t]; _G[t] = function(...) local r = old(...); name(...); return r end end
    end
    function Logout() BAVVB_LOGGED_OUT = true end
    function UnitName() return "Simone" end
    function UnitFullName() return "Simone", "Sharpe" end
    function GetRealmName() return "R" end
    ERR_CHAT_PLAYER_NOT_FOUND_S = "No player named '%s' is currently playing."
    BAVVB_SENT = {}
    C_ChatInfo = { RegisterAddonMessagePrefix = function() return true end,
      SendAddonMessage = function(prefix, msg, kind, target) BAVVB_SENT[#BAVVB_SENT + 1] = target .. " " .. msg end }
    function BAVVB_TAKE() local o = BAVVB_SENT; BAVVB_SENT = {}; return o end
    -- bag 0's slots: BAVVB_SLOTS = { { itemID, count }, ... }
    BAVVB_SLOTS = {}
    C_Container = { GetContainerNumSlots = function(b) return b == 0 and #BAVVB_SLOTS or 0 end,
      GetContainerItemInfo = function(b, s) local x = BAVVB_SLOTS[s] if x then return { itemID = x[1], stackCount = x[2] } end end }
  `
  it('encodes and decodes a craft, rejects junk, and works out what the other side already has', () => {
    const out = runLua([WOW_STUBS, STUBS, CORE, favLua, BOOK, SYNC], `
      local C = BavvbScanSyncCore
      local r = { g = "Player-1-B", i = "b-John-5-1", t = 500, p = 7, m = 2, pc = 300, c = 450, f = "Alliance" }
      local back = C.decode(C.encode(r))
      local noCost = C.decode(C.encode({ g = "G", i = "x", t = 1, p = 7, m = 1 }))
      local shared = { { g = "OWN", t = 900 }, { g = "Player-1-B", t = 400 }, { g = "Player-1-B", t = 450 } }
      local book = { { kind = "craft", t = 10, made = 1, product = 7, guid = "OWN", id = "a", cost = 5 },
        { kind = "craft", t = 30, made = 2, product = 7, guid = "OWN", id = "b", cost = 8, costNow = 9, paid = true },
        { kind = "post", t = 40 }, { kind = "craft", t = 50, made = 0, product = 7 } }
      local newer = C.newer(book, nil, 20)
      return { enc = C.encode(r), same = back.g == r.g and back.i == r.i and back.t == 500 and back.p == 7 and back.m == 2 and back.pc == 300 and back.c == 450 and back.f == "Alliance",
        noCost = tostring(noCost.pc) .. tostring(noCost.c), junk = tostring(C.decode("C~~x~1~7~1~~~")) .. tostring(C.decode("hello")),
        sinceFile = C.since({}, "John-Johnson", shared, { OWN = true }), sinceGot = C.since({ newest = { ["John-Johnson"] = 600 } }, "John-Johnson", shared, { OWN = true }),
        newer = #newer, nb = newer[1],
        old = C.fromBook(book[1]).c .. ":" .. tostring(C.fromBook(book[1]).pc), norm = C.norm("John-Johnson") == C.norm("john johnson") }`)
    expect(out.enc).toBe('C~Player-1-B~b-John-5-1~500~7~2~300~450~Alliance')
    expect(out.same).toBe(true)
    expect(out.noCost).toBe('nilnil')
    expect(out.junk).toBe('nilnil')
    expect(out.sinceFile).toBe(450) // the other account's newest craft in SharedCrafts.lua (own account's ignored)
    expect(out.sinceGot).toBe(600)
    expect(out.newer).toBe(1)
    expect(out.nb).toBe('C~OWN~b~30~7~2~8~9~')
    expect(out.old).toBe('5:nil')    // a pre-2.11 record: its cost is the market figure, no paid cost
    expect(out.norm).toBe(true)
  })
  it('says hello at login, stops after "no player named", catches up and sends new crafts once the partner says hello, counts received crafts in BSCost', () => {
    const out = runLua([WOW_STUBS, STUBS, CORE, favLua, scanLua, apiLua, MAIL, MODEL, CRAFTING, PRICESRC, BOOK, SYNC], `
      local E = BAVVB_EVENT
      BAVVB_HELD = 0
      TSM_API = { GetPlayerTotals = function(s) return BAVVB_HELD, 0, 0, 0 end }
      BavvbScanDB = { book = { format = "bavvbbook", version = 1, next = 2, records = {
        { kind = "craft", guid = "Player-1-ABC", id = "b-Simone-100-1", t = 100, product = 7, made = 1, cost = 40, costNow = 50, paid = true, faction = "Alliance" } } } }
      local o = {}
      E("PLAYER_LOGIN")
      o.login = BAVVB_TAKE()
      -- John is offline: the game says so (left in chat); a craft then goes nowhere
      E("CHAT_MSG_SYSTEM", "No player named 'John-Johnson' is currently playing.")
      BAVVB_BAGS = { [7] = 0 }
      E("UNIT_SPELLCAST_START", "player", "c1", 13); E("UNIT_SPELLCAST_SUCCEEDED", "player", "c1", 13)
      BAVVB_BAGS[7] = 2; E("BAG_UPDATE_DELAYED")
      o.offline = BAVVB_TAKE()
      -- John logs in and says hello: he has nothing from Simone after t 100
      E("CHAT_MSG_ADDON", "BavvbSync", "H~100", "WHISPER", "John-Johnson")
      o.hello = BAVVB_TAKE()
      -- a new craft goes to him as soon as its units made settle
      BAVVB_BAGS[7] = 2
      E("UNIT_SPELLCAST_START", "player", "c2", 13); E("UNIT_SPELLCAST_SUCCEEDED", "player", "c2", 13)
      o.beforeSettle = #BAVVB_SENT
      BAVVB_BAGS[7] = 4; E("BAG_UPDATE_DELAYED")
      o.live = BAVVB_TAKE()
      -- John's craft arrives: 3 units at a paid cost of 300 (100 each); BSCost here counts it at once
      BAVVB_HELD = 3
      o.costBefore = BavvbScanPrice(8, "cost")
      E("CHAT_MSG_ADDON", "BavvbSync", "C~Player-1-B~b-John-500-1~2000000000~8~3~300~450~Alliance", "WHISPER", "John-Johnson")
      o.costAfter = BavvbScanPrice(8, "cost")
      o.costNowAfter = BavvbScanPrice(8, "costnow")
      -- the same craft again (and later in SharedCrafts.lua) counts once; a stranger's message is ignored
      E("CHAT_MSG_ADDON", "BavvbSync", "C~Player-1-B~b-John-500-1~2000000000~8~3~300~450~Alliance", "WHISPER", "John-Johnson")
      E("CHAT_MSG_ADDON", "BavvbSync", "C~Player-9-Z~z~2000000001~8~1~1~1~Alliance", "WHISPER", "Someone-Else")
      local n = 0
      for _ in pairs(BavvbScanDB.sync.crafts) do n = n + 1 end
      o.kept = n
      o.newest = BavvbScanDB.sync.newest["John-Johnson"]
      -- he logs out
      E("CHAT_MSG_ADDON", "BavvbSync", "B", "WHISPER", "John-Johnson")
      BAVVB_BAGS[7] = 4
      E("UNIT_SPELLCAST_START", "player", "c3", 13); E("UNIT_SPELLCAST_SUCCEEDED", "player", "c3", 13)
      BAVVB_BAGS[7] = 6; E("BAG_UPDATE_DELAYED")
      o.afterBye = BAVVB_TAKE()
      return o`)
    expect(out.login).toEqual(['John-Johnson H~0'])
    expect(out.offline).toEqual([])
    // reply first, then the crafts he is missing (only after t 100: the craft made while he was offline), then the
    // won mails in the mailbox per faction (none: empty lists, which clear the partner's copy), full stock (none held)
    expect(out.hello[0]).toBe('John-Johnson W~0')
    expect(out.hello.length).toBe(8) // 2.45: + the queued goods (GF)
    expect(out.hello.slice(2, 4).map((m: string) => m.replace(/~\d+~/, '~t~')).sort()).toEqual(['John-Johnson MF~t~Alliance~', 'John-Johnson MF~t~Horde~'])
    expect(out.hello[4]).toMatch(/^John-Johnson QF~\d+~$/) // 2.38: this queue's claims (none)
    expect(out.hello[5]).toMatch(/^John-Johnson UF~\d+~$/) // 2.38: this queue's planned buys (none)
    expect(out.hello[6]).toMatch(/^John-Johnson GF~\d+~$/)
    expect(out.hello[7]).toMatch(/^John-Johnson SF~\d+~$/)
    expect(out.hello[1]).toMatch(/^John-Johnson C~Player-1-ABC~b-Xria-|^John-Johnson C~Player-1-ABC~b-Simone-/)
    expect(out.beforeSettle).toBe(0)
    expect(out.live.length).toBe(1)
    expect(out.live[0]).toMatch(/^John-Johnson C~Player-1-ABC~.*~7~2~/)
    expect(out.costAfter).toBe(100)
    expect(out.costNowAfter).toBe(150)
    expect(out.costAfter).not.toBe(out.costBefore)
    expect(out.kept).toBe(1)
    expect(out.newest).toBe(2000000000)
    expect(out.afterBye).toEqual([])
  })
  it('queue claims (2.38): sent once per change and with the hello; the partner keeps min(claim, its stock); dropped at its bye and at login', () => {
    const out = runLua([WOW_STUBS, STUBS, CORE, favLua, scanLua, apiLua, MAIL, MODEL, CRAFTING, PRICESRC, BOOK, SYNC], `
      local E = BAVVB_EVENT
      local o = {}
      E("PLAYER_LOGIN"); BAVVB_TAKE()
      -- offline partner: the claims are kept for the hello, nothing sent
      BavvbScanQueueClaims({ [8] = 4, [9] = 2.5 })
      o.offline = BAVVB_TAKE()
      E("CHAT_MSG_ADDON", "BavvbSync", "H~0", "WHISPER", "John-Johnson")
      local hello = BAVVB_TAKE()
      for _, m in ipairs(hello) do if m:find(" QF~") then o.helloQ = m:gsub("~%d+~", "~t~", 1) end end
      -- the same needs again: nothing; a change: the whole set
      BavvbScanQueueClaims({ [8] = 4, [9] = 3 })
      o.same = BAVVB_TAKE()
      BavvbScanQueueClaims({ [8] = 1 })
      o.changed = BAVVB_TAKE()
      BavvbScanQueueClaims({})
      o.empty = BAVVB_TAKE()
      -- John: holds 5 of item 8, 1 of item 9; his queue needs 3 of 8 and 4 of 9
      E("CHAT_MSG_ADDON", "BavvbSync", "SF~1~8:5,9:1", "WHISPER", "John-Johnson")
      E("CHAT_MSG_ADDON", "BavvbSync", "QF~1~8:3,9:4", "WHISPER", "John-Johnson")
      o.r8, o.r9, o.r10 = BavvbScanPartnerReserved(8), BavvbScanPartnerReserved(9), BavvbScanPartnerReserved(10)
      -- more claims (Q adds), then a new full set (QF replaces)
      E("CHAT_MSG_ADDON", "BavvbSync", "Q~1~10:2", "WHISPER", "John-Johnson")
      o.added = BavvbScanPartnerReserved(10)
      E("CHAT_MSG_ADDON", "BavvbSync", "QF~1~9:1", "WHISPER", "John-Johnson")
      o.replaced = { BavvbScanPartnerReserved(8), BavvbScanPartnerReserved(9) }
      -- his bye drops them; his stock stays (last known)
      E("CHAT_MSG_ADDON", "BavvbSync", "B", "WHISPER", "John-Johnson")
      o.bye = { BavvbScanPartnerReserved(9), BavvbScanPartnerStock(9) }
      -- claims kept from before a /reload don't count until he sends them again
      E("CHAT_MSG_ADDON", "BavvbSync", "QF~1~9:1", "WHISPER", "John-Johnson")
      E("PLAYER_LOGIN"); BAVVB_TAKE()
      o.login = BavvbScanPartnerReserved(9)
      return o`)
    expect(out.offline).toEqual([])
    expect(out.helloQ).toBe('John-Johnson QF~t~8:4,9:3')
    expect(out.same).toEqual([])
    expect(out.changed.map((m: string) => m.replace(/~\d+~/, '~t~'))).toEqual(['John-Johnson QF~t~8:1'])
    expect(out.empty.map((m: string) => m.replace(/~\d+~/, '~t~'))).toEqual(['John-Johnson QF~t~'])
    expect([out.r8, out.r9, out.r10]).toEqual([3, 1, 0])
    expect(out.added).toBe(0) // he holds none of item 10: nothing of the pool is his queue's
    expect(out.replaced).toEqual([0, 1])
    expect(out.bye).toEqual([0, 1])
    expect(out.login).toBe(0)
  })
  it('planned buys (2.38): sent with since; the queue that started buying first goes first (same second: name order); dropped at bye', () => {
    const out = runLua([WOW_STUBS, STUBS, CORE, favLua, scanLua, apiLua, MAIL, MODEL, CRAFTING, PRICESRC, BOOK, SYNC], `
      local E = BAVVB_EVENT
      local o = {}
      E("PLAYER_LOGIN"); BAVVB_TAKE()
      E("CHAT_MSG_ADDON", "BavvbSync", "H~0", "WHISPER", "John-Johnson"); BAVVB_TAKE()
      -- Simone's queue starts buying item 8 (since = now) and item 9
      BavvbScanQueueBuys({ [8] = 10, [9] = 4 })
      local sent = BAVVB_TAKE()
      local mySince = BavvbScanDB.myBuys[8].since
      o.sent = sent[1] and sent[1]:gsub("~%d+~", "~t~", 1):gsub(":" .. mySince, ":S")
      -- a new amount keeps the since; the same set sends nothing
      BavvbScanQueueBuys({ [8] = 12, [9] = 4 })
      BAVVB_TAKE()
      o.keptSince = BavvbScanDB.myBuys[8].since == mySince
      BavvbScanQueueBuys({ [8] = 12, [9] = 4 })
      o.same = #BAVVB_TAKE()
      -- John: started buying 8 later (his goes second), 9 earlier (his goes first), 10 (Simone buys none: his goes first)
      E("CHAT_MSG_ADDON", "BavvbSync", "UF~1~8:6:" .. (mySince + 50) .. ",9:3:" .. (mySince - 50) .. ",10:7:" .. (mySince + 50), "WHISPER", "John-Johnson")
      o.a8, o.a9, o.a10 = BavvbScanPartnerBuysAhead(8), BavvbScanPartnerBuysAhead(9), BavvbScanPartnerBuysAhead(10)
      -- the same second: "johnjohnson" sorts before "simonesharpe", so his goes first
      E("CHAT_MSG_ADDON", "BavvbSync", "UF~1~8:6:" .. mySince, "WHISPER", "John-Johnson")
      o.tie = BavvbScanPartnerBuysAhead(8)
      E("CHAT_MSG_ADDON", "BavvbSync", "B", "WHISPER", "John-Johnson")
      o.bye = BavvbScanPartnerBuysAhead(8)
      return o`)
    expect(out.sent).toBe('John-Johnson UF~t~8:10:S,9:4:S')
    expect(out.keptSince).toBe(true)
    expect(out.same).toBe(0)
    expect([out.a8, out.a9, out.a10]).toEqual([0, 3, 7])
    expect(out.tie).toBe(6)
    expect(out.bye).toBe(0)
  })
  it('planned buys (2.38): skipCheapest leaves out the cheapest units between the cuts; the Queue prices its buys without them', () => {
    const out = runLua([WOW_STUBS, STUBS, CORE, favLua, scanLua, apiLua, MAIL, MODEL, CRAFTING, PRICESRC, BOOK], `
      local C = BavvbScanFavCore
      local o = {}
      -- 1 cheap outlier at 10, 5 at 90, 20 at 100: skipping 7 takes the 5 at 90 and 2 at 100, the outlier stays
      o.skip = C.skipCheapest("1:10,5:450,20:2000", 7)
      o.none = C.skipCheapest("5:450", 0)
      o.all = C.skipCheapest("5:450", 9)
      -- Bolt x2 = 6 of item 3 (scan: 5 at 90, 20 at 100, 1 at 5000 over the wall), nothing held
      TSM_API = { GetPlayerTotals = function() return 0, 0, 0, 0 end }
      BavvbScanShop().recipes = { { id = 11, count = 2 } }
      local M = BavvbScanModel
      local function each()
        M.resetStock()
        local _, _, _, _, depth = M.shopping(BavvbScanFavorites, M.prices(BavvbScanFavorites))
        return depth[3] and depth[3].each
      end
      o.alone = each()
      BavvbScanPartnerBuysAhead = function(id) return id == 3 and 5 or 0 end
      o.second = each()
      return o`)
    expect(out.skip).toBe('1:10,18:1800')
    expect(out.none).toBe('5:450')
    expect(out.all).toBe('')
    expect(out.alone).toBeCloseTo((5 * 90 + 100) / 6, 6)
    expect(out.second).toBeCloseTo(100, 6)
  })
  it('bought since the listings (2.38): both accounts\' AH buys after the scan time come off the listings; older ones, vendor buys and the other faction don\'t', () => {
    const out = runLua([WOW_STUBS, STUBS, CORE, favLua, scanLua, apiLua, MAIL, MODEL, CRAFTING, PRICESRC, BOOK, SYNC], `
      local E = BAVVB_EVENT
      local o = {}
      E("PLAYER_LOGIN"); BAVVB_TAKE()
      local C = BavvbScanSyncCore
      -- the purchase time travels with the record (10th field)
      local back = C.decodePurchase(C.encodePurchase({ g = "G", i = "x", t = 5000, id = 3, n = 2, price = 200, f = "Alliance", k = "b", bt = 4500 }))
      o.bt = back.bt
      o.noBt = tostring(C.decodePurchase("P~G~x~5000~3~2~200~Alliance~b").bt)
      -- scan time 2000 (scanLua). This account: 2 bought at 2500 (collected later), 4 bought before the scan, 9 on Horde
      BavvbScanDB.sales = { records = {
        { kind = "buy", status = "ok", itemID = 3, count = 2, price = 200, t = 9000, bt = 2500, faction = "Alliance" },
        { kind = "buy", status = "ok", itemID = 3, count = 4, price = 400, t = 9000, bt = 1500, faction = "Alliance" },
        { kind = "buy", status = "ok", itemID = 3, count = 9, price = 900, t = 9000, bt = 2500, faction = "Horde" },
        { kind = "buy", status = "noitem", itemID = 3, count = 5, price = 500, t = 9000, bt = 2500, faction = "Alliance" } } }
      o.own = BavvbScanBoughtSince(3, 2000, "Alliance")
      -- John's: 3 bought after the scan (a record without bt counts at its visit time), and a vendor buy
      E("CHAT_MSG_ADDON", "BavvbSync", "P~Player-1-B~j1~3000~3~3~300~Alliance~b", "WHISPER", "John-Johnson")
      E("CHAT_MSG_ADDON", "BavvbSync", "P~Player-1-B~j2~3000~3~7~300~Alliance~v", "WHISPER", "John-Johnson")
      o.both = BavvbScanBoughtSince(3, 2000, "Alliance")
      -- Bolt x2 = 6 of item 3 (5 at 90, 20 at 100): the 5 bought units take the 90s, so the Queue pays 100 each
      TSM_API = { GetPlayerTotals = function() return 0, 0, 0, 0 end }
      BavvbScanShop().recipes = { { id = 11, count = 2 } }
      local M = BavvbScanModel
      M.resetStock()
      local _, _, _, _, depth = M.shopping(BavvbScanFavorites, M.prices(BavvbScanFavorites))
      o.each = depth[3] and depth[3].each
      return o`)
    expect(out.bt).toBe(4500)
    expect(out.noBt).toBe('nil')
    expect(out.own).toBe(2)
    expect(out.both).toBe(5)
    expect(out.each).toBeCloseTo(100, 6)
  })
  it('purchases: encoded and decoded; the newer records include AH buys and vendor purchases; one received counts in the paid lots', () => {
    const out = runLua([WOW_STUBS, STUBS, CORE, favLua, scanLua, apiLua, MAIL, MODEL, CRAFTING, PRICESRC, BOOK, SYNC], `
      local C = BavvbScanSyncCore
      local p = { g = "Player-1-B", i = "John-500-9", t = 500, id = 13463, n = 20, price = 9000, f = "Alliance", k = "b" }
      local back = C.decodePurchase(C.encodePurchase(p))
      local book = { { kind = "vendor", guid = "OWN", id = "v1", t = 40, itemID = 2, count = 5, price = 50, faction = "Alliance" } }
      local sales = { { kind = "buy", status = "ok", guid = "OWN", id = "s1", t = 30, itemID = 3, count = 2, price = 80, faction = "Alliance" },
        { kind = "buy", status = "noitem", guid = "OWN", id = "s2", t = 35, itemID = 3, count = 1, price = 40, faction = "Alliance" },
        { kind = "sale", guid = "OWN", id = "s3", t = 36, item = "x" } }
      local newer = C.newer(book, sales, 0)
      -- John's AH buy arrives on Simone's client: her lots of that item include it
      BAVVB_EVENT("PLAYER_LOGIN"); BAVVB_TAKE()
      BAVVB_EVENT("CHAT_MSG_ADDON", "BavvbSync", C.encodePurchase(p), "WHISPER", "John-Johnson")
      local lots = BavvbScanLots(13463, "Alliance")
      local last = lots[#lots]
      -- her own new purchase goes to him once he is online
      BAVVB_EVENT("CHAT_MSG_ADDON", "BavvbSync", "W~0", "WHISPER", "John-Johnson"); BAVVB_TAKE()
      BavvbScanPurchasesRecorded({ { kind = "buy", status = "ok", guid = "Player-1-ABC", id = "Simone-600-1", t = 600, itemID = 13463, count = 4, price = 2000, faction = "Alliance" },
        { kind = "sale", guid = "Player-1-ABC", id = "Simone-600-2", t = 600 } })
      return { same = back.g == p.g and back.i == p.i and back.t == 500 and back.id == 13463 and back.n == 20 and back.price == 9000 and back.k == "b",
        junk = tostring(C.decodePurchase("P~G~i~1~5~0~10~Alliance~b")), newer = newer,
        lot = last.units .. ":" .. string.format("%g", last.unit), sent = BAVVB_TAKE() }`)
    expect(out.same).toBe(true)
    expect(out.junk).toBe('nil') // no units
    expect(out.newer).toEqual(['P~OWN~s1~30~3~2~80~Alliance~b~', 'P~OWN~v1~40~2~5~50~Alliance~v~']) // 2.38: + bought time (none here)
    expect(out.lot).toBe('20:450')
    expect(out.sent).toEqual(['John-Johnson P~Player-1-ABC~Simone-600-1~600~13463~4~2000~Alliance~b~'])
  })
  it('won mails still in the mailbox (2.24): priced at what was paid, oldest first; in the paid lots; to and from the partner', () => {
    const out = runLua([WOW_STUBS, STUBS, CORE, favLua, scanLua, apiLua, MAIL, MODEL, CRAFTING, PRICESRC, BOOK, SYNC, "GetMoney = GetMoney or function() return 0 end; DEFAULT_CHAT_FRAME = DEFAULT_CHAT_FRAME or { AddMessage = function() end }", SALES], `
      local S, C = BavvbScanSalesCore, BavvbScanSyncCore
      local o = {}
      -- units still attached, at the mail's price per unit, soonest expiry first; emptied mails and unknown items left out
      o.pend = S.pendingLots({
        { sig = "b", itemID = 8, count = 4, price = 1000, remaining = 4, expiry = 200 },
        { sig = "a", itemID = 8, count = 3, price = 100, remaining = 2, expiry = 100 },
        { sig = "c", itemID = 9, count = 2, price = 50, remaining = 0, expiry = 50 },
        { sig = "d", count = 1, price = 5, remaining = 1, expiry = 10 } })
      o.round = C.parsePending(table.concat(C.pendingChunks({ [8] = "2:33.3333,4:250", [9] = "1:5" }), ";"))
      -- this account's characters: same faction only, the newest lots
      BavvbScanDB = BavvbScanDB or {}
      BavvbScanDB.wonPending = { G1 = { f = "Alliance", lots = { [8] = "2:100" } }, G2 = { f = "Horde", lots = { [8] = "5:1" } } }
      local lots = BavvbScanLots(8, "Alliance")
      o.own = lots[#lots].units .. ":" .. string.format("%g", lots[#lots].unit) .. "/" .. #lots
      -- the partner's arrive and replace its earlier list; ours go out when they change
      BAVVB_EVENT("PLAYER_LOGIN"); BAVVB_TAKE()
      BAVVB_EVENT("CHAT_MSG_ADDON", "BavvbSync", "MF~5~Alliance~8=3:70;9=1:5", "WHISPER", "John-Johnson")
      o.partner = BavvbScanSyncPending(8, "Alliance")
      lots = BavvbScanLots(8, "Alliance")
      o.withPartner = lots[#lots].units .. ":" .. string.format("%g", lots[#lots].unit)
      BAVVB_EVENT("CHAT_MSG_ADDON", "BavvbSync", "MF~6~Alliance~", "WHISPER", "John-Johnson")
      o.cleared = #BavvbScanSyncPending(8, "Alliance")
      BAVVB_EVENT("CHAT_MSG_ADDON", "BavvbSync", "W~0", "WHISPER", "John-Johnson"); BAVVB_TAKE()
      BavvbScanPendingChanged()
      o.sent = BAVVB_TAKE()
      -- a mailbox visit: a won mail of 3 Herb for 3s is priced on the first look; taken, it becomes a purchase record
      BavvbScanDB.wonPending = nil
      GetInboxInvoiceInfo = function(i) if BAVVB_INBOX[i] then return "buyer", "Herb", nil, 300, 3, 0, 0, 0, 0, 0, 3 end end
      BAVVB_INBOX = { { { 8, 3 } } }
      BAVVB_EVENT("MAIL_SHOW"); BAVVB_EVENT("MAIL_INBOX_UPDATE")
      local guid = UnitGUID("player")
      o.inMail = BavvbScanDB.wonPending[guid].lots[8]
      BAVVB_INBOX = {}; BAVVB_BAGS[8] = 3
      BAVVB_EVENT("BAG_UPDATE_DELAYED"); BAVVB_EVENT("MAIL_INBOX_UPDATE")
      o.stillPending = BavvbScanDB.wonPending[guid].lots[8] -- taken, not yet recorded: still priced from the mail
      BAVVB_EVENT("MAIL_CLOSED"); BAVVB_EVENT("PLAYER_LOGOUT")
      o.afterClose = tostring(BavvbScanDB.wonPending[guid].lots[8])
      local recs = BavvbScanDB.sales.records
      local r = recs[#recs]
      o.record = r.kind .. ":" .. r.itemID .. ":" .. r.count .. ":" .. r.price
      o.sentAfter = BAVVB_TAKE()
      return o`)
    expect(out.pend).toEqual({ 8: '2:33.3333,4:250' })
    expect(out.round).toEqual({ 8: '2:33.3333,4:250', 9: '1:5' })
    expect(out.own).toMatch(/^2:100\//)
    expect(out.partner).toEqual(['3:70'])
    expect(out.withPartner).toBe('3:70')
    expect(out.cleared).toBe(0)
    expect(out.sent.map((m: string) => m.replace(/~\d+~/, '~t~')).sort()).toEqual(['John-Johnson MF~t~Alliance~8=2:100', 'John-Johnson MF~t~Horde~8=5:1'])
    expect(out.inMail).toBe('3:100')
    expect(out.stillPending).toBe('3:100')
    expect(out.afterClose).toBe('nil')
    expect(out.record).toBe('buy:8:3:300')
    expect(out.sentAfter.some((m: string) => /MF~\d+~Alliance~$/.test(m))).toBe(true) // the partner's copy is cleared
  })
  it('stock targets (2.19): starting list on first use; an edit goes to the partner at once; edited ones at hello; the newer wins; removals travel', () => {
    const out = runLua([WOW_STUBS, STUBS, CORE, favLua, scanLua, apiLua, MAIL, MODEL, CRAFTING, PRICESRC, BOOK, SYNC], `
      local E = BAVVB_EVENT
      local C = BavvbScanSyncCore
      local o = {}
      o.round = C.encodeTarget(C.decodeTarget("T~15416~538~m~1796000000"))
      o.junk = tostring(C.decodeTarget("T~15416~538~x~5")) .. tostring(C.decodeTarget("T~~1~m~5")) .. tostring(C.decodeTarget("T~1~-2~m~5"))
      -- 2.20: covers and "from the covers" travel; a 2.19 list is upgraded, edited entries kept
      o.coverRound = C.encodeTarget(C.decodeTarget("T~252485~5~c~9~15~"))
      o.autoRound = C.decodeTarget("T~15416~0~m~9~~1").auto == true
      BavvbScanDB = { stockTargets = { [15416] = { n = 538, k = "m", t = 1 }, [1529] = { n = 99, k = "m", t = 50 }, [252485] = { n = 5, k = "c", t = 1 } } }
      local up = BavvbScanStockTargets()
      o.upgraded = { auto = up[15416].auto == true, kept = up[1529].n .. tostring(up[1529].auto), cover = up[252485].cover, version = BavvbScanDB.stockSeedVersion }
      BavvbScanDB = {}
      local t = BavvbScanStockTargets()
      local n = 0
      for _ in pairs(t) do n = n + 1 end
      o.seeded, o.seedHelm = n, t[252485].n .. t[252485].k .. t[252485].t
      E("PLAYER_LOGIN"); BAVVB_TAKE()
      -- John says hello: nothing edited yet, so no targets go (the starting list is the same on both)
      E("CHAT_MSG_ADDON", "BavvbSync", "H~0", "WHISPER", "John-Johnson")
      local hello = BAVVB_TAKE()
      o.helloTargets = 0
      for _, m in ipairs(hello) do if m:find(" T~") then o.helloTargets = o.helloTargets + 1 end end
      -- an edit here goes to him at once
      BavvbScanTargetSet(15416, 600, "m")
      o.sent = BAVVB_TAKE()
      -- his newer edit wins; an older one is ignored; his removal travels
      E("CHAT_MSG_ADDON", "BavvbSync", "T~15416~700~m~" .. (time() + 10), "WHISPER", "John-Johnson")
      o.newer = BavvbScanStockTargets()[15416].n
      E("CHAT_MSG_ADDON", "BavvbSync", "T~15416~1~m~5", "WHISPER", "John-Johnson")
      o.older = BavvbScanStockTargets()[15416].n
      E("CHAT_MSG_ADDON", "BavvbSync", "T~1529~0~m~" .. (time() + 20), "WHISPER", "John-Johnson")
      o.removed = BavvbScanStockTargets()[1529].n
      -- a stock item outside the recipe file is pooled too: his count of it adds to hers
      E("CHAT_MSG_ADDON", "BavvbSync", "T~777777~3~m~" .. (time() + 30), "WHISPER", "John-Johnson")
      E("CHAT_MSG_ADDON", "BavvbSync", "S~1~777777:9", "WHISPER", "John-Johnson")
      o.pooled = BavvbScanHeld(777777)
      -- the next hello carries every edited target
      BAVVB_TAKE()
      E("CHAT_MSG_ADDON", "BavvbSync", "H~0", "WHISPER", "John-Johnson")
      local again = BAVVB_TAKE()
      o.again = {}
      for _, m in ipairs(again) do if m:find(" T~") then o.again[#o.again + 1] = m:match(" (T~%d+~%d+~%a)") end end
      table.sort(o.again)
      return o`)
    expect(out.round).toBe('T~15416~538~m~1796000000~~')
    expect(out.junk).toBe('nilnilnil')
    expect(out.seeded).toBe(17)
    expect(out.seedHelm).toBe('5c1')
    expect(out.coverRound).toBe('T~252485~5~c~9~15~')
    expect(out.autoRound).toBe(true)
    expect(out.upgraded).toEqual({ auto: true, kept: '99nil', cover: 15, version: 2 })
    expect(out.helloTargets).toBe(0)
    expect(out.sent).toHaveLength(1)
    expect(out.sent[0]).toMatch(/^John-Johnson T~15416~600~m~\d+~~$/)
    expect(out.newer).toBe(700)
    expect(out.older).toBe(700)
    expect(out.removed).toBe(0)
    expect(out.pooled).toBe(9)
    expect(out.again).toEqual(['T~1529~0~m', 'T~15416~700~m', 'T~777777~3~m'])
  })
  it('stock: a full list on hello, changes a few seconds after the bags change, only a bye at logout; the pool adds the other account (kept while it is offline)', () => {
    const out = runLua([WOW_STUBS, STUBS, CORE, favLua, scanLua, apiLua, MAIL, MODEL, CRAFTING, PRICESRC, BOOK, SYNC], `
      local E = BAVVB_EVENT
      local item = BavvbScanFavorites.recipes[13].reagents[1][1]
      local product = BavvbScanFavorites.recipes[13].product
      BAVVB_OWN = { [item] = 7 }
      BAVVB_SLOTS = { { item, 7 } }
      TSM_API = { GetPlayerTotals = function(s) return BAVVB_OWN[tonumber(s:match("%d+"))] or 0, 0, 0, 0 end }
      local o = { item = item }
      E("PLAYER_LOGIN"); BAVVB_TAKE()
      E("CHAT_MSG_ADDON", "BavvbSync", "H~0", "WHISPER", "John-Johnson")
      local hello = BAVVB_TAKE()
      o.full = hello[#hello]
      -- her bags change: the changed counts go out (found from her bag slots; TSM asked about those only)
      BAVVB_OWN = { [item] = 5, [product] = 2 }
      BAVVB_SLOTS = { { item, 5 }, { product, 2 } }
      E("BAG_UPDATE_DELAYED")
      o.delta = BAVVB_TAKE()
      E("BAG_UPDATE_DELAYED")
      o.none = #BAVVB_TAKE()
      -- John's stock arrives: full list, then a change; the pool adds it
      E("CHAT_MSG_ADDON", "BavvbSync", "SF~1000~" .. item .. ":10," .. product .. ":4", "WHISPER", "John-Johnson")
      o.pooled = BavvbScanHeld(item)
      o.own = BavvbScanOwnHeld(item)
      E("CHAT_MSG_ADDON", "BavvbSync", "S~1001~" .. product .. ":0", "WHISPER", "John-Johnson")
      o.productPooled = BavvbScanHeld(product)
      -- he logs out: bye, then his final counts; his last known stock stays, and he stays offline
      E("CHAT_MSG_ADDON", "BavvbSync", "B", "WHISPER", "John-Johnson")
      E("CHAT_MSG_ADDON", "BavvbSync", "S~1002~" .. item .. ":10", "WHISPER", "John-Johnson")
      o.afterBye = BavvbScanHeld(item)
      BAVVB_TAKE()
      BAVVB_SLOTS = { { item, 4 }, { product, 2 } }; BAVVB_OWN = { [item] = 4, [product] = 2 }
      E("BAG_UPDATE_DELAYED")
      o.sentAfterBye = #BAVVB_TAKE()
      -- she logs out while he is online: final changes, then bye
      E("CHAT_MSG_ADDON", "BavvbSync", "W~0", "WHISPER", "John-Johnson"); BAVVB_TAKE()
      BAVVB_OWN = { [item] = 1, [product] = 2 }
      BAVVB_SLOTS = { { item, 1 }, { product, 2 } }
      E("PLAYER_LOGOUT")
      o.logout = BAVVB_TAKE()
      return o`)
    const item = out.item
    expect(out.full).toBe(`John-Johnson SF~1795480000~${item}:7`)
    expect(out.delta.length).toBe(1)
    expect(out.delta[0]).toMatch(new RegExp(`^John-Johnson S~1795480000~`))
    expect(out.delta[0]).toContain(`${item}:5`)
    expect(out.none).toBe(0)
    expect(out.pooled).toBe(15)  // her 5 (live, after the bag change) + his 10
    expect(out.own).toBe(5)
    expect(out.productPooled).toBe(2)
    expect(out.afterBye).toBe(15)
    expect(out.sentAfterBye).toBe(0) // offline after the bye, even though stock came after it
    expect(out.logout).toEqual(['John-Johnson B']) // no counts at logout: TSM has let go of the mailbox by then
  })
  it('a craft while the full count runs still reaches the partner (checked again when the count ends)', () => {
    const out = runLua([WOW_STUBS, STUBS, CORE, favLua, scanLua, apiLua, MAIL, MODEL, CRAFTING, PRICESRC, BOOK, SYNC], `
      local E = BAVVB_EVENT
      local item = BavvbScanFavorites.recipes[13].reagents[1][1]
      BAVVB_OWN = { [item] = 7 }
      BAVVB_SLOTS = { { item, 7 } }
      TSM_API = { GetPlayerTotals = function(s) return BAVVB_OWN[tonumber(s:match("%d+"))] or 0, 0, 0, 0 end }
      E("PLAYER_LOGIN"); BAVVB_TAKE()
      -- timers wait from here (as in the game)
      local waiting = {}
      C_Timer.After = function(_, fn) waiting[#waiting + 1] = fn end
      E("CHAT_MSG_ADDON", "BavvbSync", "H~0", "WHISPER", "John-Johnson")
      local function run(n) for i = 1, n do local fn = table.remove(waiting, 1); if not fn then return end; fn() end end
      run(3) -- the count has started
      BAVVB_OWN = { [item] = 8 }; BAVVB_SLOTS = { { item, 8 } } -- a craft mid-count
      E("BAG_UPDATE_DELAYED")
      run(100000)
      -- what John ends up with for the item: the last value sent
      local last
      for _, m in ipairs(BAVVB_TAKE()) do
        for id, n in m:gmatch("(%d+):(%d+)") do if tonumber(id) == item then last = tonumber(n) end end
      end
      return { last = last }`)
    expect(out.last).toBe(8)
  })
  it('a posted item TSM has not counted yet is corrected: by the owned-auctions change, or by the look 10 s later', () => {
    const run = (ownedEvent: boolean) => runLua([WOW_STUBS, STUBS, CORE, favLua, scanLua, apiLua, MAIL, MODEL, CRAFTING, PRICESRC, BOOK, SYNC], `
      local E = BAVVB_EVENT
      local item = BavvbScanFavorites.recipes[13].product
      BAVVB_OWN = { [item] = 1 }
      BAVVB_SLOTS = { { item, 1 } }
      TSM_API = { GetPlayerTotals = function(s) return BAVVB_OWN[tonumber(s:match("%d+"))] or 0, 0, 0, 0 end }
      local owned = {}
      C_AuctionHouse = { GetNumOwnedAuctions = function() return #owned end, GetOwnedAuctionInfo = function(i) return owned[i] end }
      E("PLAYER_LOGIN")
      E("CHAT_MSG_ADDON", "BavvbSync", "H~0", "WHISPER", "John-Johnson")
      E("AUCTION_HOUSE_SHOW"); BAVVB_TAKE()
      local later = {}
      C_Timer.After = function(d, fn) if d < 10 then fn() elseif d == 10 then later[#later + 1] = fn end end
      BAVVB_SLOTS = {}; BAVVB_OWN = {} -- posted: out of the bags, TSM has not looked at the auctions yet
      E("BAG_UPDATE_DELAYED")
      local o = { item = item, first = BAVVB_TAKE() }
      BAVVB_OWN = { [item] = 1 } -- now it has
      if ${ownedEvent} then
        owned = { { itemKey = { itemID = item }, quantity = 1, status = 0 } }
        E("OWNED_AUCTIONS_UPDATED")
        o.fixed = BAVVB_TAKE()
      end
      local looks = 0
      local asked = false -- the harness sends every event to every file, so other files' 10 s timers are here too
      local totals = TSM_API.GetPlayerTotals
      TSM_API.GetPlayerTotals = function(s) asked = true; return totals(s) end
      while #later > 0 do asked = false; table.remove(later, 1)(); if asked then looks = looks + 1 end end
      o.looks, o.after = looks, BAVVB_TAKE()
      return o`)
    const a = run(true)
    expect(a.first).toEqual([`John-Johnson S~1795480000~${a.item}:0`])
    expect(a.fixed).toEqual([`John-Johnson S~1795480000~${a.item}:1`])
    expect(a.after).toEqual([])
    expect(a.looks).toBe(2)
    const b = run(false)
    expect(b.after).toEqual([`John-Johnson S~1795480000~${b.item}:1`])
    expect(b.looks).toBe(2) // then it stops
  })
  it('a message the game refuses for going out too fast is sent again, in order', () => {
    const out = runLua([WOW_STUBS, STUBS, CORE, favLua, scanLua, apiLua, MAIL, MODEL, CRAFTING, PRICESRC, BOOK, SYNC], `
      local E = BAVVB_EVENT
      TSM_API = { GetPlayerTotals = function(s) return s == "i:8" and 4 or 0, 0, 0, 0 end }
      E("PLAYER_LOGIN"); BAVVB_TAKE()
      E("CHAT_MSG_ADDON", "BavvbSync", "H~0", "WHISPER", "John-Johnson")
      local plain = BAVVB_TAKE()
      local ok, tries = C_ChatInfo.SendAddonMessage, 0
      C_ChatInfo.SendAddonMessage = function(...) tries = tries + 1; if tries % 3 ~= 0 then return 3 end ok(...); return 0 end
      E("CHAT_MSG_ADDON", "BavvbSync", "H~0", "WHISPER", "John-Johnson")
      return { plain = plain, throttled = BAVVB_TAKE(), tries = tries }`)
    expect(out.throttled).toEqual(out.plain)
    expect(out.tries).toBe(out.plain.length * 3)
  })
  it('a hello during the 5-minute count still gets the full list', () => {
    const out = runLua([WOW_STUBS, STUBS, CORE, favLua, scanLua, apiLua, MAIL, MODEL, CRAFTING, PRICESRC, BOOK, SYNC], `
      local E = BAVVB_EVENT
      TSM_API = { GetPlayerTotals = function(s) return s == "i:8" and 4 or 0, 0, 0, 0 end }
      local tick
      C_Timer.NewTicker = function(_, fn) tick = fn end
      E("PLAYER_LOGIN")
      E("CHAT_MSG_ADDON", "BavvbSync", "H~0", "WHISPER", "John-Johnson"); BAVVB_TAKE()
      local waiting = {}
      C_Timer.After = function(_, fn) waiting[#waiting + 1] = fn end
      tick()
      E("CHAT_MSG_ADDON", "BavvbSync", "H~0", "WHISPER", "John-Johnson")
      while #waiting > 0 do table.remove(waiting, 1)() end
      local full = 0
      for _, m in ipairs(BAVVB_TAKE()) do if m:find("SF~", 1, true) then full = full + 1 end end
      return { full = full }`)
    expect(out.full).toBe(1)
  })
  it('when TSM does not answer, nothing is sent (no bags-only guess that would empty the mail items)', () => {
    const out = runLua([WOW_STUBS, STUBS, CORE, favLua, scanLua, apiLua, MAIL, MODEL, CRAFTING, PRICESRC, BOOK, SYNC], `
      local E = BAVVB_EVENT
      local item = BavvbScanFavorites.recipes[13].reagents[1][1]
      BAVVB_SLOTS = { { item, 2 } }
      TSM_API = { GetPlayerTotals = function(s) return tonumber(s:match("%d+")) == item and 9 or 0, 0, 0, 0 end } -- 2 in bags, 7 in mail
      E("PLAYER_LOGIN"); BAVVB_TAKE()
      E("CHAT_MSG_ADDON", "BavvbSync", "H~0", "WHISPER", "John-Johnson")
      local full = BAVVB_TAKE()
      TSM_API.GetPlayerTotals = function() error("TSM is shutting down") end
      BAVVB_SLOTS = { { item, 1 } }
      E("BAG_UPDATE_DELAYED")
      return { full = full[#full], after = BAVVB_TAKE() }`)
    expect(out.full).toMatch(/~\d+:9$/)
    expect(out.after).toEqual([])
  })
  it('says bye when Logout is pressed (still connected), hello again if the logout is cancelled, no second bye at the end', () => {
    const out = runLua([WOW_STUBS, STUBS, CORE, favLua, scanLua, apiLua, MAIL, MODEL, CRAFTING, PRICESRC, BOOK, SYNC], `
      local E = BAVVB_EVENT
      TSM_API = { GetPlayerTotals = function() return 0, 0, 0, 0 end }
      E("PLAYER_LOGIN")
      E("CHAT_MSG_ADDON", "BavvbSync", "W~0", "WHISPER", "John-Johnson"); BAVVB_TAKE()
      Logout()
      local pressed = BAVVB_TAKE()
      E("LOGOUT_CANCEL")
      local cancelled = BAVVB_TAKE()
      E("CHAT_MSG_ADDON", "BavvbSync", "W~0", "WHISPER", "John-Johnson"); BAVVB_TAKE()
      Logout()
      local again = BAVVB_TAKE()
      E("PLAYER_LOGOUT")
      return { pressed = pressed, cancelled = cancelled, again = again, atEnd = BAVVB_TAKE(), done = BAVVB_LOGGED_OUT }`)
    expect(out.done).toBe(true)
    expect(out.pressed).toEqual(['John-Johnson B'])
    expect(out.cancelled).toEqual(['John-Johnson H~0'])
    expect(out.again).toEqual(['John-Johnson B'])
    expect(out.atEnd).toEqual([])
  })
  it("the character's own mail counts from the last look at its mailbox until the mailbox is opened (TSM counts it only then)", () => {
    const out = runLua([WOW_STUBS, STUBS, CORE, favLua, scanLua, apiLua, MAIL, MODEL, CRAFTING, PRICESRC, BOOK, SYNC], `
      local E = BAVVB_EVENT
      BavvbScanDB = { mailStock = { ["Player-1-ABC"] = { at = 1, items = { [8] = 22 } } } }
      BAVVB_TSM_MAIL = 0 -- TSM: 3 in bags, its mail scanner still empty
      TSM_API = { GetPlayerTotals = function(s) if tonumber(s:match("%d+")) == 8 then return 3 + BAVVB_TSM_MAIL, 0, 0, 0 end return 0, 0, 0, 0 end }
      local before = BavvbScanHeld(8)
      E("MAIL_SHOW"); BAVVB_TSM_MAIL = 22; E("MAIL_INBOX_UPDATE")
      local after = BavvbScanHeld(8)
      return { before = before, after = after }`)
    expect(out.before).toBe(25)
    expect(out.after).toBe(25) // TSM counts the mail itself now; the saved look isn't added twice
  })
  it("BSPaid: the average paid over the units held (the cheapest were used first: the dearer are held), no-record units at today's reagent price, none when nothing is held", () => {
    const out = runLua([WOW_STUBS, STUBS, CORE, favLua, scanLua, apiLua, MAIL, MODEL, CRAFTING, PRICESRC, BOOK, SYNC], `
      local E = BAVVB_EVENT
      local id = BavvbScanFavorites.recipes[13].reagents[1][1]
      BavvbScanPaidCosts = { format = "bavvbpaid", version = 1, written = 1, upTo = {}, lots = { Alliance = { [id] = "2:,3:100" } } }
      BAVVB_N = 5
      TSM_API = { GetPlayerTotals = function(s) return tonumber(s:match("%d+")) == id and BAVVB_N or 0, 0, 0, 0 end }
      local o = { now = BavvbScanReagentNow(id) }
      o.five = BavvbScanPrice(id, "paid")
      BAVVB_N = 3; E("BAG_UPDATE_DELAYED")
      o.three = BavvbScanPrice(id, "paid")
      BAVVB_N = 7; E("BAG_UPDATE_DELAYED")
      o.seven = BavvbScanPrice(id, "paid")
      BAVVB_N = 0; E("BAG_UPDATE_DELAYED")
      o.none = tostring(BavvbScanPrice(id, "paid"))
      return o`)
    expect(typeof out.now).toBe('number')
    expect(out.five).toBe(Math.round((2 * out.now + 300) / 5))
    expect(out.three).toBe(Math.round((100 + 2 * out.now) / 3)) // 2 of the 100s used (cheapest first): one at 100 + the 2 no-record
    expect(out.seven).toBe(Math.round((4 * out.now + 300) / 7)) // 2 beyond every lot + the 2 with no record
    expect(out.none).toBe('nil')
  })
})


// ---------- craft by craft (2.32, Josh 2026-12-14) ----------
describe('FavCore.walk: craft by craft, stock first, good for N, max prices', () => {
  const run = (code: string) => runLua([WOW_STUBS, CORE, BOOK], `local C = BavvbScanFavCore\n${code}`)
  it('each craft on its own cost: stock first, then the listings; N = crafts in a row that keep the margin', () => {
    const out = run(`
      local parts = { { id = 1, qty = 2 }, { id = 2, qty = 1 } }
      local sup = { [1] = C.supply({ { units = 4, unit = 10 } }, { { 20, 4 }, { 30, 10 } }), [2] = C.supply(nil, nil, 5) }
      -- sells for 66 after the cut, keep 10%: a craft may cost 60
      local w = C.walk(parts, sup, { value = 66, pct = 10, count = 2, extend = true })
      local costs = {}
      for i, c in ipairs(w.crafts) do costs[i] = c.cost end
      local steps = {}
      for _, g in ipairs(C.steps(w, parts)) do steps[#steps + 1] = { g.from, g.to, g.key, g.fail } end
      return { costs = costs, n = w.n, ender = w.ender, reason = w.reason, cost = w.cost, next = w.next, cap1 = w.caps[1],
        limit = w.limit, worst = w.worst, back = { sup[1].i, sup[1].off }, steps = steps }`)
    expect(out.costs).toEqual([25, 25, 45, 45, 65]) // 2 x 10 (stock) + 5, ..., 2 x 30 + 5 = over 60
    expect(out.n).toBe(4)
    expect(out.ender).toBe(1)
    expect(out.reason).toBe('margin')
    expect(out.next).toBe(25)
    expect(out.cost).toBe(50) // the 2 counted crafts
    expect(out.limit).toBeCloseTo(60, 6)
    expect(out.cap1).toBe(20) // the dearest unit the 4 crafts buy
    expect(out.back).toEqual([2, 0]) // supplies put back after the walk past the count
    expect(out.worst).toBe(52) // stock at what was paid, the bought vial at its max price (5 x 60/45 -> 6)
    expect(out.steps).toEqual([[1, 2, 'sb', false], [3, 4, 'bb', false], [5, 5, 'bb', true]])
  })
  it('listings running out end it; a crafted reagent uses your units first, then is made from its reagents', () => {
    const out = run(`
      local w = C.walk({ { id = 1, qty = 2 } }, { [1] = C.supply(nil, { { 20, 3 } }) }, { value = 1000, count = 1, extend = true })
      local sup = { [3] = C.supply({ { units = 1, unit = 50 } }, { { 1, 5 } }), [4] = C.supply(nil, { { 10, 100 } }) }
      local c = C.walk({ { id = 3, qty = 2, craft = { subs = { { id = 4, qty = 3 } } } } }, sup, { count = 1 })
      return { n = w.n, reason = w.reason, ender = w.ender, crafted = c.next, part = c.crafts[1].parts[1] }`)
    expect(out.n).toBe(1)
    expect(out.reason).toBe('listings')
    expect(out.ender).toBe(1)
    expect(out.crafted).toBe(80) // 1 of yours at 50 + 1 made from 3 x 10 (the cheap listing of the crafted reagent unused)
    expect(out.part).toEqual({ c: 80, s: 1, b: 3 })
  })
  it('the queue walks on one set of supplies: a recipe further down gets what the ones above leave', () => {
    const out = run(`
      local sup = { [1] = C.supply({ { units = 2, unit = 10 } }, { { 20, 10 } }) }
      local a = C.walk({ { id = 1, qty = 1 } }, sup, { value = 100, count = 2, extend = true })
      local b = C.walk({ { id = 1, qty = 1 } }, sup, { value = 100, count = 1 })
      return { a = a.cost, b = b.next }`)
    expect(out.a).toBe(20)
    expect(out.b).toBe(20) // the stock went to the first recipe
  })
  it('heldLots: the units held, cheapest first, the cheapest used ones gone; no record at today\'s price', () => {
    const out = run(`return BavvbScanBookCore.heldLots({ { units = 3, unit = 100 }, { units = 2 } }, 4, 50)`)
    expect(out).toEqual([{ units: 1, unit: 50 }, { units: 3, unit: 100 }])
  })
  it('bands: your units, then the listings grouped within 6%, marked against the max price', () => {
    const out = run(`
      local s = C.supply({ { units = 2, unit = 10 }, { units = 2, unit = 10.3 } }, { { 20, 5 }, { 20.5, 5 }, { 24, 5 }, { 30, 10 } })
      local o = {}
      for _, b in ipairs(C.bands(s, 25)) do o[#o + 1] = { b.units, b.lo, b.hi, b.stock, b.cut or false, b.over or false } end
      return o`)
    expect(out).toEqual([[4, 10, 10.3, true, false, false], [10, 20, 20.5, false, false, false], [5, 24, 24, false, false, false], [10, 30, 30, false, false, true]])
  })
})

describe('Book.lua: own listings (2.33)', () => {
  it('listedString: active auctions per item, sold ones left out, sorted; nothing listed = ""', () => {
    const out = runLua([WOW_STUBS, CORE, BOOK], `
      local S = BavvbScanBookCore.listedString
      return { S({ { itemKey = { itemID = 20 }, quantity = 2, status = 0 }, { itemKey = { itemID = 5 }, quantity = 1, status = 0 },
        { itemKey = { itemID = 20 }, quantity = 3, status = 0 }, { itemKey = { itemID = 7 }, quantity = 4, status = 1 } }), S({}) }`)
    expect(out).toEqual(['5:1,20:5', ''])
  })
})

// ---------- Restock and sync on request (2.45) ----------
describe('Model.lua: Restock (2.45)', () => {
  const g: GameData = {
    professions: ['Tailoring'],
    items: {
      1: { id: 1, name: 'Hat', sell: 1, quality: 2, class: 4, ilvl: 5, bind: 'equip' }, 2: { id: 2, name: 'Cape', sell: 1, quality: 2, class: 4, ilvl: 5, bind: 'equip' },
      3: { id: 3, name: 'Cloth', sell: 1 }, 4: { id: 4, name: 'Belt', sell: 1, quality: 2, class: 4, ilvl: 5, bind: 'equip' }, 5: { id: 5, name: 'Glove', sell: 1, quality: 2, class: 4, ilvl: 5, bind: 'equip' },
    },
    recipes: [
      { id: 21, name: 'Hat', profession: 'Tailoring', skill: 1, product: 1, qtyMin: 1, qtyMax: 1, reagents: [{ item: 3, qty: 1 }] },
      { id: 22, name: 'Cape', profession: 'Tailoring', skill: 1, product: 2, qtyMin: 1, qtyMax: 1, reagents: [{ item: 3, qty: 1 }] },
      { id: 24, name: 'Belt', profession: 'Tailoring', skill: 1, product: 4, qtyMin: 1, qtyMax: 1, reagents: [{ item: 3, qty: 1 }] },
      { id: 25, name: 'Glove', profession: 'Tailoring', skill: 1, product: 5, qtyMin: 1, qtyMax: 1, reagents: [{ item: 3, qty: 1 }] },
    ],
  }
  const edits: Edits = { ...emptyEdits(), deTable: [] }
  const favLua = exportLua(buildExport(g, compute(g, config, edits, null), edits, []), 1795480000)
  // Cloth: 3 at 10s, 3 at 15s, 20 at 30s. After the 5% cut Hat sells for 38s, Cape for 19s; Belt isn't listed
  const scan = `BavvbScanDB = { scan = { format = "bavvbscan", version = 1, realm = "R", faction = "Alliance", time = 2000, auctions = 9, listings = 9, bidOnly = 0, skipped = 0,
    items = { [3] = "3:3000,3:4500,20:60000", [1] = "1:4000", [2] = "1:2000", [5] = "1:9000" } } }`
  const setup = `
    local M = BavvbScanModel
    BAVVB_POOL = { [1] = 1 }
    BavvbScanHeld = function(id) return BAVVB_POOL[id] or 0 end
    BavvbScanDB.stockSeedVersion = 99
    BavvbScanDB.stockTargets = { [1] = { n = 3, k = "c", t = 5 }, [2] = { n = 5, k = "c", t = 5 }, [4] = { n = 2, k = "c", t = 5 }, [5] = { n = 1, k = "c", t = 5 } }
    BAVVB_PROF = "Tailoring"
    BAVVB_LEARNED = { [21] = true, [22] = true, [24] = true }
    BAVVB_EVENT("ADDON_LOADED", "Blizzard_Professions"); BAVVB_EVENT("TRADE_SKILL_SHOW")
    BavvbScanShop().ret = 10
    local function press(full) local h, l = M.restock(full); local o = { head = BAVVB_PLAIN(h), lines = {}, queue = {} }
      for i, x in ipairs(l) do o.lines[i] = BAVVB_PLAIN(x) end
      for i, e in ipairs(BavvbScanShop().recipes) do o.queue[i] = { e.id, e.count } end
      return o end
  `
  const load = [WOW_STUBS, CORE, favLua, scan, 'BavvbScanApi = nil', MAIL, MODEL, CRAFTING, WINDOW]
  it('most profitable first on shared supplies, stops at the Keep %, names what is left out; a second press adds nothing', () => {
    const out = runLua(load, setup + 'return { a = press(), b = press() }')
    // Hat needs 2 (3 - 1 held): the two cheapest Cloth. Cape: the third at 10s, then 3 at 15s (19s / 1.1 = 17.3s); the 5th at 30s doesn't pay
    expect(out.a.queue).toEqual([[21, 2], [22, 4]])
    expect(out.a.head).toMatch(/^Restock: queued 6 crafts \(2 recipes\)\. 3 held back/)
    expect(out.a.lines).toEqual(['Queued Hat x2, Cape x4.', 'Cape: 4 of 5, the 5th is under your Keep 10%.', 'Belt: 0 of 2, no AH price.',
      expect.stringMatching(/^Not known by this character, left out: Glove\./)])
    expect(out.b.queue).toEqual(out.a.queue)
    expect(out.b.head).toMatch(/^Restock: nothing queued/)
    expect(out.b.lines[0]).toBe('Cape: 0 of 1, even the next one is under your Keep 10%.')
  })
  it('the other account\'s queue counts; shift-click queues the full shortfall; at target: nothing to do', () => {
    const out = runLua(load, setup + `
      BavvbScanPartnerQueued = function(id) return ({ [1] = 2, [2] = 3 })[id] or 0 end
      local o = { a = press() }
      BavvbScanShop().recipes = {}
      o.full = press(true)
      BAVVB_POOL = { [1] = 9, [2] = 9, [4] = 9, [5] = 9 }
      o.met = press()
      return o`)
    expect(out.a.queue).toEqual([[22, 2]])
    expect(out.full.queue).toEqual([[22, 2], [24, 2]])
    expect(out.met.head).toMatch(/nothing to do/)
  })
})

describe('CraftSync.lua: two clients (2.45): Sync, Restock\'s quick sync, failures', () => {
  const edits: Edits = { ...emptyEdits(), deTable: [band] }
  const favLua = exportLua(buildExport(game, compute(game, config, edits, null), edits, [band]), 1795480000)
  /** One running client: its own Lua state, a clock moved by hand, messages collected in BAVVB_SENT. */
  function client(first: string, last: string) {
    const { lua, lauxlib, lualib, to_luastring } = fengari
    const L = lauxlib.luaL_newstate()
    lualib.luaL_openlibs(L)
    const run = (src: string) => {
      if (lauxlib.luaL_loadbuffer(L, to_luastring(src), null, to_luastring('c')) !== 0 || lua.lua_pcall(L, 0, 0, 0) !== 0) throw new Error(lua.lua_tojsstring(L, -1))
    }
    const get = (code: string) => {
      run(JSON_LUA + 'BAVVB_OUT = enc((function() ' + code + ' end)())')
      lauxlib.luaL_loadbuffer(L, to_luastring('return BAVVB_OUT'), null, to_luastring('o')); lua.lua_pcall(L, 0, 1, 0)
      const v = JSON.parse(lua.lua_tojsstring(L, -1)); lua.lua_pop(L, 1)
      return v
    }
    const stubs = `
      local timers = {}
      function GetTime() return BAVVB_T end
      time = function() return 1795480000 + math.floor(BAVVB_T) end
      C_Timer = { After = function(d, fn) timers[#timers + 1] = { BAVVB_T + math.max(d, 0.02), fn } end,
        NewTicker = function(d, fn) local t = { Cancel = function(self) self.off = true end }
          local function go() if not t.off then fn(); C_Timer.After(d, go) end end
          C_Timer.After(d, go); return t end }
      function BAVVB_STEP(dt) BAVVB_T = BAVVB_T + dt
        local due, rest = {}, {}
        for _, t in ipairs(timers) do if t[1] <= BAVVB_T then due[#due + 1] = t else rest[#rest + 1] = t end end
        timers = rest
        for _, t in ipairs(due) do t[2]() end end
      function UnitName() return "${first}" end
      function UnitFullName() return "${first}", "${last}" end
      function UnitGUID() return "Player-${first}" end
      ERR_CHAT_PLAYER_NOT_FOUND_S = "No player named '%s' is currently playing."
      BAVVB_SENT = {}
      C_ChatInfo = { RegisterAddonMessagePrefix = function() return true end, SendAddonMessage = function(_, msg, _, to) BAVVB_SENT[#BAVVB_SENT + 1] = { to, msg } return 0 end }
      BAVVB_OWN = {}
      TSM_API = { GetPlayerTotals = function(s) if BAVVB_TSM_DOWN then error("x") end return BAVVB_OWN[tonumber(s:match("%d+"))] or 0, 0, 0, 0 end }
      BAVVB_CHAT = {}
      print = function(s) BAVVB_CHAT[#BAVVB_CHAT + 1] = s end`
    for (const s of [WOW_STUBS, stubs, CORE, favLua, scanLua, apiLua, PRICESRC, BOOK, SYNC, MAIL, MODEL, CRAFTING, WINDOW]) run(s)
    run(`BavvbScanDB.stockSeedVersion = 99; BavvbScanDB.stockTargets = { [7] = { n = 10, k = "c", t = 5 } }
      BAVVB_LEARNED = { [13] = true }; BAVVB_PROF = "Alchemy"
      BAVVB_EVENT("ADDON_LOADED", "Blizzard_Professions"); BavvbScanModel.readKnown()`)
    return { run, get, name: `${first}-${last}` }
  }
  type Client = ReturnType<typeof client>
  /** Runs both for `secs` seconds; `drop` = messages lost on the way; a client in `off` isn't logged in. */
  function play(a: Client, b: Client, secs: number, o: { drop?: (m: string) => boolean; off?: Client } = {}) {
    for (let t = 0; t < secs; t += 0.1) {
      for (const c of [a, b]) {
        if (c === o.off) continue
        c.run('BAVVB_STEP(0.1)')
        const other = c === a ? b : a
        for (const [to, m] of c.get('local s = BAVVB_SENT; BAVVB_SENT = {}; return s') as [string, string][]) {
          if (other === o.off) c.run(`BAVVB_EVENT("CHAT_MSG_SYSTEM", "No player named '${to}' is currently playing.")`)
          else if (!o.drop?.(m)) other.run(`BAVVB_EVENT("CHAT_MSG_ADDON", "BavvbSync", "${m}", "WHISPER", "${c.name}")`)
        }
      }
    }
  }
  const pair = () => {
    const a = client('Simone', 'Sharpe'), b = client('John', 'Johnson')
    a.run('BAVVB_OWN = { [7] = 1, [8] = 40 }'); b.run('BAVVB_OWN = { [7] = 3 }')
    for (const c of [a, b]) c.run('BAVVB_EVENT("PLAYER_LOGIN")')
    play(a, b, 15)
    return { a, b }
  }
  const SYNCNOW = 'BAVVB_R = nil; BavvbScanSyncNow(function(ok, why) BAVVB_R = { ok, why or "" } end)'
  const QUICK = 'BAVVB_R = nil; BavvbScanQuickSync(function(ok, why) BAVVB_R = { ok, why or "" } end)'
  const res = (c: Client) => c.get('return BAVVB_R or { "none" }')

  it('Sync puts wrong counts right in both directions; a lost message is noticed', () => {
    const { a, b } = pair()
    expect([a.get('return BavvbScanPartnerStock(7)'), b.get('return BavvbScanPartnerStock(7)')]).toEqual([3, 1])
    // stock changes neither client saw (a sale while away), and a stale item
    b.run('BAVVB_OWN = { [7] = 2 }'); a.run('BAVVB_OWN = { [7] = 5 }')
    a.run(SYNCNOW)
    play(a, b, 15)
    expect(res(a)).toEqual([true, ''])
    expect([a.get('return BavvbScanPartnerStock(7)'), b.get('return BavvbScanPartnerStock(7)'), b.get('return BavvbScanPartnerStock(8)')]).toEqual([2, 5, 0])
    // his list lost on the way: the old one, as long as the new, must not pass for it
    b.run('BAVVB_OWN = { [7] = 6 }')
    a.run(SYNCNOW)
    play(a, b, 15, { drop: (m) => m.startsWith('SF~') && m.includes('7:6') })
    expect(res(a)).toEqual([false, 'lost'])
  }, 60000)

  it('Restock asks first: fresh counts and the other queue are used; no answer, offline, TSM down', () => {
    const { a, b } = pair()
    b.run('BAVVB_OWN = { [7] = 2 }; BavvbScanShop().recipes = { { id = 13, count = 1 } }') // sold one; queued one craft = 2 potions
    a.run('BavvbScanBSFToggle(); BavvbScanDB.bsfTab = "stock"; BavvbScanBSFRefresh(); IsShiftKeyDown = function() return true end')
    a.run('local v = BavvbScanBSF.window().views.stock; v.queueBtn.onClick(v.queueBtn)')
    expect(a.get('return #BavvbScanShop().recipes')).toBe(0) // still asking
    play(a, b, 5)
    // target 10 - (1 + 2 held) - 2 queued there = 5 potions = 3 crafts of 2
    expect(a.get('return BavvbScanShop().recipes')).toEqual([{ id: 13, count: 3 }])
    expect(b.get('return BavvbScanPartnerQueued(7)')).toBe(6) // and the other account hears of it
    a.run(QUICK); play(a, b, 14, { drop: () => true })
    expect(res(a)).toEqual([false, 'silent'])
    b.run('BAVVB_TSM_DOWN = true'); a.run(QUICK); play(a, b, 5)
    expect(res(a)).toEqual([false, 'tsm'])
    a.run(SYNCNOW); play(a, b, 5, { off: b })
    expect(res(a)).toEqual([false, 'offline'])
    // offline: the first press says how old the counts are, the second goes by them
    a.run('BavvbScanShop().recipes = {}; local v = BavvbScanBSF.window().views.stock; v.queueBtn.onClick(v.queueBtn)')
    expect(a.get('return { BAVVB_PLAIN(BavvbScanBSF.state.snote), #BavvbScanShop().recipes }')).toEqual([expect.stringMatching(/isn't online.*its counts are from .*Shift-click Restock again/), 0])
    a.run('local v = BavvbScanBSF.window().views.stock; v.queueBtn.onClick(v.queueBtn)')
    // the other queue no longer counts: 10 - 3 held = 7 potions = 4 crafts
    expect(a.get('return BavvbScanShop().recipes')).toEqual([{ id: 13, count: 4 }])
  }, 60000)

  it('a change while the 5-minute recount runs is not overwritten by the older number', () => {
    const { a, b } = pair()
    a.run('BAVVB_ASKED = nil; local t = TSM_API.GetPlayerTotals; TSM_API.GetPlayerTotals = function(s) if s == "i:7" then BAVVB_ASKED = true end return t(s) end')
    a.run('GetFramerate = function() return 60 end')
    // more items than one step takes, so the count is spread out; changed the moment it has passed the potion
    a.run('for id = 1000, 1400 do BavvbScanDB.stockTargets[id] = { n = 0, k = "m", t = 1 } end; BavvbScanTargetsVersion = BavvbScanTargetsVersion + 1')
    let changed = false
    for (let i = 0; i < 3200 && !changed; i++) {
      play(a, b, 0.1)
      if (a.get('return { BAVVB_ASKED or false }')[0]) {
        a.run('BAVVB_OWN = { [7] = 9, [8] = 40 }; C_Container = { GetContainerNumSlots = function(b) return b == 0 and 1 or 0 end, GetContainerItemInfo = function() return { itemID = 7, stackCount = 9 } end }; BAVVB_EVENT("BAG_UPDATE_DELAYED")')
        changed = true
      }
    }
    expect(changed).toBe(true)
    play(a, b, 20)
    expect(b.get('return BavvbScanPartnerStock(7)')).toBe(9)
  }, 60000)
})
