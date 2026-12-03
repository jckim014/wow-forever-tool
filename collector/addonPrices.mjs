// ApiPrices.lua in the BavvbScan addon folder: the newest hourly API prices on Josh's two factions, for the in-game
// favorites panel (BavvbScan uses them where an item is missing from the character's own /bscan, or where they are
// newer). WoW reads the file at login or /reload. Written by the sync after each new snapshot, and by
// `node collector/write_addon_prices.mjs`.
// Since 2026-12-03 each faction also carries `sold = { [id] = "ours:tsm" }` (units sold per day: our 7-day estimate
// on that faction's house, and TSM's region figure; blank = none), for the in-game crafting window. A separate
// table, so older addon copies (which read items as exactly "a:b:c") keep working.
import fs from 'node:fs';
import path from 'node:path';
import { salesDoc } from './salesFile.mjs';

/** Josh's PvE realm houses, by the faction name UnitFactionGroup() returns. */
export const ADDON_HOUSES = { Alliance: 111, Horde: 114 };
export const ADDON_DIR = process.env.FOREVER_ADDON_DIR || 'F:\\World of Warcraft\\_forever_\\Interface\\AddOns\\BavvbScan';

/** Pure: { faction: { t, rows: [{ item, lowest, median, cheapest15 }], sold?: { item: [ours, tsm] } } } -> Lua text.
 * Prices are "lowest:median:cheapest15" in copper; sold/day "ours:tsm". */
export function addonPricesLua(houses, now = Date.now()) {
  const out = [
    '-- Written by the Forever auction sync (collector/addonPrices.mjs). Do not edit: it is replaced every hour.',
    'BavvbScanApi = {',
    '  format = "bavvbapi", version = 1,',
    `  written = ${Math.floor(now / 1000)},`,
  ];
  for (const [faction, h] of Object.entries(houses)) {
    out.push(`  ${faction} = { house = ${h.house}, t = ${h.t}, items = {`);
    for (const r of h.rows) {
      const v = (x) => (x == null ? '' : String(Math.round(x)));
      out.push(`    [${r.item}] = "${v(r.lowest)}:${v(r.median)}:${v(r.cheapest15)}",`);
    }
    if (h.sold) {
      out.push('  }, sold = {');
      const v = (x) => (x == null ? '' : String(x));
      for (const [item, [ours, tsm]] of Object.entries(h.sold).sort((a, b) => a[0] - b[0])) {
        out.push(`    [${item}] = "${v(ours)}:${v(tsm)}",`);
      }
    }
    out.push('  } },');
  }
  out.push('}', '');
  return out.join('\n');
}

/** Pure: a salesDoc (sales.json shape) -> { faction: { item: [ours, tsm] } } for ADDON_HOUSES. */
export function soldByFaction(sales) {
  const out = {};
  if (!sales) return out;
  const tsm = sales.tsm?.items ?? {};
  for (const [faction, house] of Object.entries(ADDON_HOUSES)) {
    const ours = sales.houses?.[house]?.items ?? {};
    const m = {};
    for (const [id, v] of Object.entries(ours)) m[id] = [v, tsm[id] ?? null];
    for (const [id, v] of Object.entries(tsm)) if (!m[id]) m[id] = [null, v];
    out[faction] = m;
  }
  return out;
}

/** Newest snapshot's rows per faction from market.db (plus sold/day when a sales doc is given). */
export function addonPricesFromDb(db, sales = null) {
  const sold = soldByFaction(sales);
  const houses = {};
  for (const [faction, house] of Object.entries(ADDON_HOUSES)) {
    const t = db.prepare('SELECT max(t) t FROM snapshot_houses WHERE house = ?').get(house)?.t;
    if (t == null) continue;
    const rows = db.prepare('SELECT item, lowest, median, cheapest15 FROM prices WHERE house = ? AND t = ? ORDER BY item').all(house, t);
    houses[faction] = { house, t, rows };
    if (sold[faction]) houses[faction].sold = sold[faction];
  }
  return houses;
}

/** Writes <dir>/ApiPrices.lua atomically. Throws if the addon folder is missing (BavvbScan not installed there).
 * `sales` = a salesDoc when the caller has one; left out, it is built here (null = no sold/day in the file). */
export function writeAddonPrices(db, dir = ADDON_DIR, now = Date.now(), sales = undefined) {
  if (!fs.existsSync(path.join(dir, 'BavvbScan.toc'))) throw new Error(`BavvbScan not found in ${dir}`);
  if (sales === undefined) {
    try { sales = salesDoc(db, now); } catch { sales = null; }
  }
  const houses = addonPricesFromDb(db, sales);
  const file = path.join(dir, 'ApiPrices.lua');
  fs.writeFileSync(file + '.tmp', addonPricesLua(houses, now));
  fs.renameSync(file + '.tmp', file);
  return Object.fromEntries(Object.entries(houses).map(([f, h]) => [f, h.rows.length]));
}
