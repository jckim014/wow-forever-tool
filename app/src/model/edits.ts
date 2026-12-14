import type { DeBand, Edits, ImportRow, ImportsInfo, Settings } from './types'

export const EDITS_FORMAT = 'shuffle-edits'
export const EDITS_VERSION = 1
/** Working Overtime's bonus as measured by Josh (2026-11-19, tentative): +12 percentage points on green recipes */
export const OVERTIME_PTS = 12

export function emptyEdits(): Edits {
  return {
    typedPrices: {}, vendorBuyOverrides: {}, settings: {}, allowCrafting: {}, useChainsNo: [], deTable: null, imports: [], importsInfo: null,
    shopping: { recipes: [], ticks: {}, listName: null },
    favorites: { groups: [] },
    leveling: { recipes: [], overtime: { on: false, pts: OVERTIME_PTS } },
  }
}

// Workbook setting names (Settings tab, column A) -> app settings keys
const SETTING_LABELS: Record<string, keyof Settings> = {
  'Use vendor buy price for reagents left blank': 'useVendorBuy',
  'Use imported prices (Imports tab)': 'useImports',
  'Imported price column to use': 'importColumn',
  'AH cut on sales': 'ahCut',
  'AH cut on DE materials sold': 'ahCut', // pre-v2.5 name
  'Use API prices': 'useApiPrices', // app-only settings (not in the workbook)
  'API auction house': 'apiHouse',
}
const CHAINS_PREFIX = 'Chains: craft with '
const BOOL_KEYS = new Set<keyof Settings>(['useVendorBuy', 'useImports', 'useApiPrices'])
// Arcane Salvager removed from the app (Josh, 2026-12-13): its old settings are dropped without a warning
const RETIRED = new Set(['Arcane Salvager in use', 'Salvager: proc chance per disenchant', 'Salvager: extra full disenchants per proc',
  'Salvager: flat yield bonus', 'Effective DE multiplier', 'salvagerOn', 'salvagerProcChance', 'salvagerExtraPerProc', 'salvagerFlatBonus'])

const yesNo = (v: unknown): boolean | undefined =>
  typeof v === 'boolean' ? v : v === 'Yes' ? true : v === 'No' ? false : undefined
const num = (v: unknown): number | null => (typeof v === 'number' && Number.isFinite(v) ? v : null)

function normSettings(raw: Record<string, unknown>, warnings: string[]): Partial<Settings> {
  const out: Partial<Settings> = {}
  const chains: Record<string, boolean> = {}
  const set = (key: keyof Settings, v: unknown, label: string) => {
    if (BOOL_KEYS.has(key)) {
      const b = yesNo(v)
      if (b === undefined) warnings.push(`Setting "${label}": expected Yes/No, got ${JSON.stringify(v)}; ignored`)
      else (out as Record<string, unknown>)[key] = b
    } else if (key === 'importColumn') {
      if (v === 1 || v === 2 || v === 3) out.importColumn = v
      else warnings.push(`Setting "${label}": expected 1, 2 or 3, got ${JSON.stringify(v)}; ignored`)
    } else {
      const n = num(v)
      if (n === null) warnings.push(`Setting "${label}": expected a number, got ${JSON.stringify(v)}; ignored`)
      else (out as Record<string, unknown>)[key] = n
    }
  }
  for (const [label, v] of Object.entries(raw)) {
    if (label === 'chainsByProfession' && v && typeof v === 'object') {
      for (const [p, b] of Object.entries(v)) {
        const yb = yesNo(b)
        if (yb !== undefined) chains[p] = yb
      }
    } else if (label.startsWith(CHAINS_PREFIX)) {
      const b = yesNo(v)
      if (b === undefined) warnings.push(`Setting "${label}": expected Yes/No; ignored`)
      else chains[label.slice(CHAINS_PREFIX.length)] = b
    } else if (label in SETTING_LABELS) {
      set(SETTING_LABELS[label], v, label)
    } else if ((Object.values(SETTING_LABELS) as string[]).includes(label)) {
      set(label as keyof Settings, v, label)
    } else if (RETIRED.has(label)) {
      // retired setting
    } else {
      warnings.push(`Unknown setting "${label}"; ignored`)
    }
  }
  if (Object.keys(chains).length) out.chainsByProfession = chains
  return out
}

/** Reads a shuffle-edits v1 file (as written by tools/export_workbook_edits.py or the app's Export). */
export function normalizeEdits(raw: unknown): { edits: Edits; warnings: string[] } {
  const warnings: string[] = []
  if (!raw || typeof raw !== 'object') throw new Error('Not an edits file (expected a JSON object).')
  const r = raw as Record<string, unknown>
  if (r.format !== EDITS_FORMAT) throw new Error(`Not an edits file (format is ${JSON.stringify(r.format)}, expected "${EDITS_FORMAT}").`)
  if (r.version !== EDITS_VERSION) throw new Error(`Unsupported edits version ${JSON.stringify(r.version)} (this app reads version ${EDITS_VERSION}).`)
  const e = emptyEdits()

  for (const [k, v] of Object.entries((r.typedPrices ?? {}) as Record<string, unknown>)) {
    const n = num(v)
    if (n === null) warnings.push(`Typed price for item ${k} is not a number; ignored`)
    else e.typedPrices[k] = n
  }
  for (const [k, v] of Object.entries((r.vendorBuyOverrides ?? {}) as Record<string, unknown>)) {
    if (v === null || num(v) !== null) e.vendorBuyOverrides[k] = v as number | null
    else warnings.push(`Vendor buy override for item ${k} is not a number or null; ignored`)
  }
  e.settings = normSettings((r.settings ?? {}) as Record<string, unknown>, warnings)
  for (const [k, v] of Object.entries((r.allowCrafting ?? {}) as Record<string, unknown>)) {
    const b = yesNo(v)
    if (b === undefined || !/^\d+$/.test(k)) warnings.push(`Allow crafting for "${k}" ignored (needs an item ID and Yes/No)`)
    else e.allowCrafting[k] = b
  }
  e.useChainsNo = ((r.useChainsNo ?? []) as unknown[]).filter((x): x is number => typeof x === 'number')
  if (Array.isArray(r.deTable) && r.deTable.length) e.deTable = r.deTable as DeBand[]
  for (const row of (r.imports ?? []) as Record<string, unknown>[]) {
    const item = typeof row.item === 'string' ? Number(row.item) : row.item
    if (typeof item !== 'number' || !Number.isInteger(item)) {
      warnings.push(`Import row without an item ID ignored (${JSON.stringify(row.name ?? null)})`)
      continue
    }
    e.imports.push({ item, name: (row.name as string) ?? null, p1: num(row.p1), p2: num(row.p2), p3: num(row.p3) } as ImportRow)
  }
  const info = r.importsInfo as Partial<ImportsInfo> | null | undefined
  if (info && typeof info.source === 'string' && typeof info.at === 'string' && typeof info.count === 'number') {
    e.importsInfo = { source: info.source, at: info.at, count: info.count }
    if (typeof info.dataAt === 'string') e.importsInfo.dataAt = info.dataAt
  }
  const shop = r.shopping as Record<string, unknown> | null | undefined
  if (shop && typeof shop === 'object') {
    for (const x of (Array.isArray(shop.recipes) ? shop.recipes : []) as Record<string, unknown>[]) {
      if (x && Number.isInteger(x.id) && Number.isInteger(x.count) && (x.count as number) >= 0) e.shopping.recipes.push({ id: x.id as number, count: x.count as number })
      else warnings.push(`Shopping list entry ${JSON.stringify(x)} ignored`)
    }
    for (const [k, v] of Object.entries((shop.ticks ?? {}) as Record<string, unknown>)) if (typeof v === 'boolean') e.shopping.ticks[k] = v
    if (typeof shop.listName === 'string') e.shopping.listName = shop.listName
  }
  const fav = r.favorites as Record<string, unknown> | null | undefined
  if (fav && typeof fav === 'object') {
    const seenGroups = new Set<string>()
    const seenRecipes = new Set<number>()
    for (const g of (Array.isArray(fav.groups) ? fav.groups : []) as Record<string, unknown>[]) {
      if (!g || typeof g.id !== 'string' || typeof g.name !== 'string' || seenGroups.has(g.id)) {
        warnings.push(`Favorites group ${JSON.stringify(g)} ignored`)
        continue
      }
      seenGroups.add(g.id)
      const recipes: number[] = []
      for (const id of (Array.isArray(g.recipes) ? g.recipes : []) as unknown[]) {
        if (Number.isInteger(id) && !seenRecipes.has(id as number)) {
          seenRecipes.add(id as number)
          recipes.push(id as number)
        }
      }
      e.favorites.groups.push({ id: g.id, name: g.name, recipes })
    }
  }
  const lv = r.leveling as Record<string, unknown> | null | undefined
  if (lv && typeof lv === 'object') {
    const seen = new Set<number>()
    for (const id of (Array.isArray(lv.recipes) ? lv.recipes : []) as unknown[]) {
      if (Number.isInteger(id) && !seen.has(id as number)) { seen.add(id as number); e.leveling.recipes.push(id as number) }
    }
    const ot = lv.overtime as Record<string, unknown> | null | undefined
    if (ot && typeof ot === 'object') {
      if (typeof ot.on === 'boolean') e.leveling.overtime.on = ot.on
      if (typeof ot.pts === 'number' && Number.isFinite(ot.pts) && ot.pts >= 0 && ot.pts <= 100) e.leveling.overtime.pts = ot.pts
    }
  }
  return { edits: e, warnings }
}
