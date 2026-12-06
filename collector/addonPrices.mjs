// ApiPrices.lua in the BavvbScan addon folder: the newest hourly API prices on Josh's two factions, for the in-game
// favorites panel (BavvbScan uses them where an item is missing from the character's own /bscan, or where they are
// newer). WoW reads the file at login or /reload. Written by the sync after each new snapshot, and by
// `node collector/write_addon_prices.mjs`.
// Since 2026-12-03 each faction also carries `sold = { [id] = "ours:tsm" }` (units sold per day: our 7-day estimate
// on that faction's house, and TSM's region figure; blank = none), for the in-game crafting window. A separate
// table, so older addon copies (which read items as exactly "a:b:c") keep working.
// Since 2026-12-04 each faction also carries `week = { [id] = copper }`: the 7-day price (middle of the hourly cheapest
// 15% over the last 7 days on that house; items with fewer than 24 hourly prices left out), so the crafting window can
// flag a product whose price now is a spike (Josh: buyouts pushed the cheapest 15% far above normal).
// Since 2026-12-05 each faction also carries `range = { [id] = "low:high" }`: the 14-day low and high (10th and 90th
// percentile of the hourly cheapest 15% over 14 days; items with fewer than 48 hourly prices left out), for the TSM
// price sources BSLow / BSHigh (PriceSource.lua; Josh wants the figures in TSM's tooltip).
import fs from 'node:fs';
import path from 'node:path';
import { salesDoc } from './salesFile.mjs';

/** Josh's PvE realm houses, by the faction name UnitFactionGroup() returns. */
export const ADDON_HOUSES = { Alliance: 111, Horde: 114 };
export const ADDON_DIR = process.env.FOREVER_ADDON_DIR || 'F:\\World of Warcraft\\_forever_\\Interface\\AddOns\\BavvbScan';

/** Pure: { faction: { t, rows: [{ item, lowest, median, cheapest15 }], sold?: { item: [ours, tsm] },
 * week?: { item: copper } } } -> Lua text. Prices are "lowest:median:cheapest15" in copper; sold/day "ours:tsm". */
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
    if (h.week) {
      out.push('  }, week = {');
      for (const [item, c] of Object.entries(h.week).sort((a, b) => a[0] - b[0])) out.push(`    [${item}] = ${Math.round(c)},`);
    }
    if (h.range) {
      out.push('  }, range = {');
      for (const [item, [lo, hi]] of Object.entries(h.range).sort((a, b) => a[0] - b[0])) out.push(`    [${item}] = "${Math.round(lo)}:${Math.round(hi)}",`);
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

export const WEEK_DAYS = 7, WEEK_MIN_HOURS = 24;

/** The 7-day price per item on one house: middle of the hourly cheapest15 (> 0) since `t - 7 days`; items with fewer
 * than WEEK_MIN_HOURS prices left out. One item at a time by primary key range (~1 s per house, 2026-12-04). */
export function weekPrices(db, house, t) {
  const from = t - WEEK_DAYS * 86400;
  const q = db.prepare('SELECT cheapest15 c FROM prices WHERE item = ? AND house = ? AND t > ? AND cheapest15 > 0');
  const out = {};
  for (const { item } of db.prepare('SELECT item FROM item_ids').all()) {
    const v = q.all(item, house, from).map((r) => r.c).sort((a, b) => a - b);
    if (v.length < WEEK_MIN_HOURS) continue;
    const n = v.length;
    out[item] = n % 2 ? v[(n - 1) / 2] : (v[n / 2 - 1] + v[n / 2]) / 2;
  }
  return out;
}

export const RANGE_DAYS = 14, RANGE_MIN_HOURS = 48, RANGE_LOW = 0.1, RANGE_HIGH = 0.9;

/** Percentile of a sorted array, linear between neighbours. */
export function percentile(sorted, p) {
  const x = (sorted.length - 1) * p, i = Math.floor(x), f = x - i;
  return i + 1 < sorted.length ? sorted[i] + f * (sorted[i + 1] - sorted[i]) : sorted[i];
}

/** The 14-day low and high per item on one house: 10th and 90th percentile of the hourly cheapest15 (> 0) since
 * `t - 14 days`; items with fewer than RANGE_MIN_HOURS prices left out. -> { item: [low, high] } */
export function rangePrices(db, house, t) {
  const from = t - RANGE_DAYS * 86400;
  const q = db.prepare('SELECT cheapest15 c FROM prices WHERE item = ? AND house = ? AND t > ? AND cheapest15 > 0');
  const out = {};
  for (const { item } of db.prepare('SELECT item FROM item_ids').all()) {
    const v = q.all(item, house, from).map((r) => r.c).sort((a, b) => a - b);
    if (v.length < RANGE_MIN_HOURS) continue;
    out[item] = [percentile(v, RANGE_LOW), percentile(v, RANGE_HIGH)];
  }
  return out;
}

/** Newest snapshot's rows per faction from market.db (plus sold/day when a sales doc is given, and the 7-day price). */
export function addonPricesFromDb(db, sales = null) {
  const sold = soldByFaction(sales);
  const houses = {};
  for (const [faction, house] of Object.entries(ADDON_HOUSES)) {
    const t = db.prepare('SELECT max(t) t FROM snapshot_houses WHERE house = ?').get(house)?.t;
    if (t == null) continue;
    const rows = db.prepare('SELECT item, lowest, median, cheapest15 FROM prices WHERE house = ? AND t = ? ORDER BY item').all(house, t);
    houses[faction] = { house, t, rows };
    if (sold[faction]) houses[faction].sold = sold[faction];
    try { houses[faction].week = weekPrices(db, house, t); } catch { /* no week table: the window just shows no marks */ }
    try { houses[faction].range = rangePrices(db, house, t); } catch { /* no range: TSM's BSLow / BSHigh stay blank */ }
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
