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
// Since 2026-12-11 each faction also carries `hours = "t1,t2,..."` (the house's snapshot times over the last 7 days) and
// `hourly = { [id] = "c1,c2,,c4" }`: each reagent's cheapest 15% at those times (blank = none; a price is carried
// forward up to 3 hours), for the reagents of the recipes in Favorites.lua only. The crafting window works out each
// recipe's 7-day average and low crafting cost from it (FavCore.costHistory; Josh: craft ahead when it is cheap now).
// Since 2026-12-12 each faction also carries `ladder = { [id] = "count:buyout,..." }`: every listing of the recipe
// file's reagents in the newest snapshot (same unit price merged; the format of a /bscan), so the crafting window can
// leave out cheap outliers and price the queue's amounts at depth (FavCore.reagentSummary, queuePrices).
// Since 2026-12-13 each faction also carries `histHours = "t1,..."` and `hist = { [id] = "c1,c2,,c4" }`: the same
// hourly cheapest 15% over HISTORY_DAYS (30) for the materials on the Stock tab (stock targets of kind "m" in either
// account's saved BavvbScan data), for the price chart under the Stock tab's materials (Josh: 3d / 7d / 14d / 30d).
import fs from 'node:fs';
import path from 'node:path';
import zlib from 'node:zlib';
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
    if (h.hourly) {
      out.push(`  }, hours = "${h.hourly.times.join(',')}", hourly = {`);
      for (const [item, vals] of Object.entries(h.hourly.items).sort((a, b) => a[0] - b[0])) {
        out.push(`    [${item}] = "${vals.map((c) => (c == null ? '' : String(Math.round(c)))).join(',')}",`);
      }
    }
    if (h.hist) {
      out.push(`  }, histHours = "${h.hist.times.join(',')}", hist = {`);
      for (const [item, vals] of Object.entries(h.hist.items).sort((a, b) => a[0] - b[0])) {
        out.push(`    [${item}] = "${vals.map((c) => (c == null ? '' : String(Math.round(c)))).join(',')}",`);
      }
    }
    if (h.ladder) {
      out.push('  }, ladder = {');
      for (const [item, str] of Object.entries(h.ladder).sort((a, b) => a[0] - b[0])) out.push(`    [${item}] = "${str}",`);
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

export const HOURLY_DAYS = 7, HOURLY_CARRY_HOURS = 3;

/** The house's hourly cheapest15 (> 0) for `items` over the `HOURLY_DAYS` up to `t`, aligned to the house's snapshot
 * times; a missing price takes the last one up to HOURLY_CARRY_HOURS earlier, else null. -> { times, items: { id: [..] } }
 * (items with no price at all left out). */
export function hourlyPrices(db, house, t, items, days = HOURLY_DAYS) {
  const from = t - days * 86400;
  const times = db.prepare('SELECT DISTINCT t FROM snapshot_houses WHERE house = ? AND t > ? AND t <= ? ORDER BY t').all(house, from, t).map((r) => r.t);
  const q = db.prepare('SELECT t, cheapest15 c FROM prices WHERE item = ? AND house = ? AND t > ? AND t <= ? AND cheapest15 > 0');
  const out = {};
  for (const item of items) {
    const at = new Map(q.all(item, house, from, t).map((r) => [r.t, r.c]));
    if (!at.size) continue;
    let last = null, lastT = null;
    out[item] = times.map((tt) => {
      if (at.has(tt)) { last = at.get(tt); lastT = tt; return last; }
      return last != null && tt - lastT <= HOURLY_CARRY_HOURS * 3600 ? last : null;
    });
  }
  return { times, items: out };
}

export const RAW_ROOT = path.join(process.env.FOREVER_DATA_ROOT || 'F:\\ForeverAuctionData', 'raw');

/** Pure: [unitPrice, units][] -> "count:buyout,..." cheapest first, listings at the same unit price merged. */
export function ladderString(xs) {
  const by = new Map();
  for (const [unit, n] of xs) if (unit > 0 && n > 0) by.set(unit, (by.get(unit) ?? 0) + n);
  return [...by].sort((a, b) => a[0] - b[0]).map(([unit, n]) => `${n}:${Math.round(unit * n)}`).join(',');
}

/** Every listing of `items` on `house` in the snapshot taken at `t` (Unix s), from the raw API files
 * (raw/YYYY/MM/DD/<id>/house-<h>-auctions|commodities.json.gz) -> { [item]: "count:buyout,..." }; {} when the files
 * aren't there. Bid-only listings left out, as the summaries. */
export function listingLadders(rawRoot, house, t, items) {
  const want = new Set(items);
  if (!rawRoot || !want.size) return {};
  const id = new Date(t * 1000).toISOString().replace(/[-:]/g, '').replace(/\.\d+Z$/, 'Z');
  const dir = path.join(rawRoot, id.slice(0, 4), id.slice(4, 6), id.slice(6, 8), id);
  const by = new Map();
  const add = (item, unit, n) => {
    if (!want.has(item) || !(unit > 0) || !(n > 0)) return;
    if (!by.has(item)) by.set(item, []);
    by.get(item).push([unit, n]);
  };
  const read = (kind) => {
    const f = path.join(dir, `house-${house}-${kind}.json.gz`);
    if (!fs.existsSync(f)) return null;
    return JSON.parse(zlib.gunzipSync(fs.readFileSync(f)).toString('utf8'));
  };
  for (const a of read('auctions')?.auctions ?? []) if (a.buyout > 0 && a.quantity > 0) add(a.item.id, a.buyout / a.quantity, a.quantity);
  for (const a of read('commodities')?.auctions ?? []) add(a.item.id, a.unit_price, a.quantity);
  const out = {};
  for (const [item, xs] of by) out[item] = ladderString(xs);
  return out;
}

/** Pure: the reagent item IDs of every recipe in Favorites.lua's text (the shuffle app writes `reagents = { {id, qty}, ... }`). */
export function favoriteReagents(text) {
  const ids = new Set();
  for (const m of text.matchAll(/reagents = \{((?:\s*\{\d+, [\d.]+\},)*)\s*\}/g)) {
    for (const r of m[1].matchAll(/\{(\d+), [\d.]+\}/g)) ids.add(Number(r[1]));
  }
  return [...ids].sort((a, b) => a - b);
}

export const HISTORY_DAYS = 30;

/** Pure: the material item IDs on the Stock tab from one saved BavvbScan.lua's text: entries of `["stockTargets"]` with
 * `["k"] = "m"` (own target or from the covers). Removed targets (n = 0 without auto) are left out. */
export function stockMaterials(text) {
  const start = text.indexOf('["stockTargets"] = {');
  if (start < 0) return [];
  let depth = 0, end = -1;
  for (let i = text.indexOf('{', start); i < text.length; i++) {
    if (text[i] === '{') depth++;
    else if (text[i] === '}' && --depth === 0) { end = i; break; }
  }
  if (end < 0) return [];
  const ids = [];
  for (const m of text.slice(start, end).matchAll(/\[(\d+)\] = \{([^{}]*)\}/g)) {
    const body = m[2];
    if (!/\["k"\] = "m"/.test(body)) continue;
    const n = Number(/\["n"\] = (\d+)/.exec(body)?.[1] ?? 0);
    if (n > 0 || /\["auto"\] = true/.test(body)) ids.push(Number(m[1]));
  }
  return ids;
}

/** The Stock tab's materials across every account's saved BavvbScan data (WTF/Account/<acct>/SavedVariables). */
export function stockMaterialsFromWtf(accountDir) {
  const ids = new Set();
  let accts = [];
  try { accts = fs.readdirSync(accountDir); } catch { return []; }
  for (const a of accts) {
    let text;
    try { text = fs.readFileSync(path.join(accountDir, a, 'SavedVariables', 'BavvbScan.lua'), 'latin1'); } catch { continue; }
    for (const id of stockMaterials(text)) ids.add(id);
  }
  return [...ids].sort((a, b) => a - b);
}

/** Newest snapshot's rows per faction from market.db (plus sold/day when a sales doc is given, and the 7-day price). */
export function addonPricesFromDb(db, sales = null, reagents = null, rawRoot = null, materials = null) {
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
    if (materials?.length) {
      try { houses[faction].hist = hourlyPrices(db, house, t, materials, HISTORY_DAYS); } catch { /* no history: the chart says so */ }
    }
    if (reagents?.length) {
      try { houses[faction].hourly = hourlyPrices(db, house, t, reagents); } catch { /* no history: the hover just leaves it out */ }
      try {
        const ladder = listingLadders(rawRoot, house, t, reagents);
        if (Object.keys(ladder).length) houses[faction].ladder = ladder;
      } catch { /* no raw files: the window uses the three figures, no outlier cut or depth for API prices */ }
    }
  }
  return houses;
}

/** Writes <dir>/ApiPrices.lua atomically. Throws if the addon folder is missing (BavvbScan not installed there).
 * `sales` = a salesDoc when the caller has one; left out, it is built here (null = no sold/day in the file). */
export function writeAddonPrices(db, dir = ADDON_DIR, now = Date.now(), sales = undefined, rawRoot = RAW_ROOT) {
  if (!fs.existsSync(path.join(dir, 'BavvbScan.toc'))) throw new Error(`BavvbScan not found in ${dir}`);
  if (sales === undefined) {
    try { sales = salesDoc(db, now); } catch { sales = null; }
  }
  let reagents = null;
  try { reagents = favoriteReagents(fs.readFileSync(path.join(dir, 'Favorites.lua'), 'utf8')); } catch { /* no Favorites.lua yet */ }
  const materials = stockMaterialsFromWtf(process.env.FOREVER_WTF_ACCOUNTS || path.join(dir, '..', '..', '..', 'WTF', 'Account'));
  const houses = addonPricesFromDb(db, sales, reagents, rawRoot, materials);
  const file = path.join(dir, 'ApiPrices.lua');
  fs.writeFileSync(file + '.tmp', addonPricesLua(houses, now));
  fs.renameSync(file + '.tmp', file);
  return Object.fromEntries(Object.entries(houses).map(([f, h]) => [f, h.rows.length]));
}
