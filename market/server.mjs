// Forever Market's local server: serves the page (market/public) and a small JSON API over the price database
// (F:\ForeverAuctionData\market.db) and item names (items.json). Listens on 127.0.0.1 only (this PC), and stops by
// itself when no open tab has checked in for 10 minutes, so nothing runs while the app isn't in use.
// Started by launch.mjs (from the Chrome bookmark); can also be run by hand: node market/server.mjs
import http from 'node:http';
import fs from 'node:fs';
import path from 'node:path';
import { fileURLToPath } from 'node:url';
import { DatabaseSync } from 'node:sqlite';
import { searchItems, shouldStop, itemList } from './lib.mjs';
import { parseRegionSale } from './tsm.mjs';
import { runMethodCheck } from './methodCheck.mjs';
import { spearman } from './validate.mjs';
import { trade, steadiness } from './faction.mjs';
import { analyse, median, MIN_DAYS, MIN_DAY_HOURS as DEFAULT_MIN_DAY_HOURS } from './timing.mjs';
import { validPlan, syncTsmLines } from './public/planLib.js';
import { tsmDbReader, groupEntries, SUFFIX_NAMES } from './tsmGroups.mjs';
import { scanReader } from './bscan.mjs';
import { holdingsReader, writeAccepted } from './holdings.mjs';
import { netWorthReader } from './networth.mjs';
import { craftingReader } from './crafting.mjs';
import { updateLedger } from '../collector/ledger.mjs';
import { writePaidFiles } from '../collector/paidCosts.mjs';

// TSM region sale data (TSM desktop app's file), re-read when TSM rewrites it. null when the file is missing.
const tsmFile = process.env.FOREVER_TSM_FILE || 'F:\\World of Warcraft\\_forever_\\Interface\\AddOns\\TradeSkillMaster_AppHelper\\AppData.lua';
let tsm = null, tsmMtime = 0;
function getTsm() {
  try {
    const m = fs.statSync(tsmFile).mtimeMs;
    if (m !== tsmMtime) { tsm = parseRegionSale(fs.readFileSync(tsmFile, 'utf8')); tsmMtime = m; }
  } catch { /* keep what we have (or null) */ }
  return tsm;
}

export const PORT = Number(process.env.FOREVER_MARKET_PORT) || 5310;
const dataRoot = process.env.FOREVER_DATA_ROOT || 'F:\\ForeverAuctionData';
const here = path.dirname(fileURLToPath(import.meta.url));
const publicDir = path.join(here, 'public');
const HOUSES = [111, 114]; // Alliance, Horde (Blackwater prices are not shown)

// ---- data ----
let db = null;
function getDb() {
  if (!db) db = new DatabaseSync(path.join(dataRoot, 'market.db'), { readOnly: true });
  return db;
}

let items = [];
let itemsMtime = 0;
const byId = new Map();
/** items.json, re-read when it changes (the name download may still be filling it). */
function getItems() {
  const file = path.join(dataRoot, 'items.json');
  try {
    const m = fs.statSync(file).mtimeMs;
    if (m !== itemsMtime) {
      items = itemList(JSON.parse(fs.readFileSync(file, 'utf8')));
      byId.clear();
      for (const it of items) byId.set(it.id, it);
      itemsMtime = m;
    }
  } catch { /* keep what we have */ }
  return items;
}

/** Latest figures for an item in each of Josh's houses. */
function latest(item) {
  const q = getDb().prepare('SELECT t, cheapest15, lowest, units FROM prices WHERE item = ? AND house = ? ORDER BY t DESC LIMIT 1');
  const out = {};
  for (const h of HOUSES) {
    const r = q.get(item, h);
    out[h] = r ? { t: r.t, cheapest15: r.cheapest15, lowest: r.lowest, units: r.units } : null;
  }
  return out;
}

/**
 * Reference price per house: the median of the hourly cheapest 15% over the REF_DAYS before the newest snapshot
 * (Josh, 2026-11-25: a stable value measure for Portfolio and the Plan's lists; hourly API data only, never /bscans,
 * so his own buying out a market or one odd hour barely moves it). Null where the item had no price in the window.
 */
export const REF_DAYS = 7;
function refPrice(item) {
  const d = getDb();
  const since = d.prepare('SELECT max(t) t FROM snapshots').get().t - REF_DAYS * 86400;
  const q = d.prepare('SELECT cheapest15 c FROM prices WHERE item = ? AND house = ? AND t >= ? AND cheapest15 > 0');
  const out = {};
  for (const h of HOUSES) out[h] = median(q.all(item, h, since).map((r) => r.c));
  return out;
}

/**
 * Our sale-rate estimate (collector/departures.mjs) over the last `days`: per house units per day that left the AH
 * early (certain = partial commodity buys; probable = vanished with 2+ h left, not a likely repost), and the hours of
 * snapshot pairs it rests on. null when the departure tables don't exist yet.
 */
function estimate(item, days) {
  const d = getDb();
  if (!d.prepare("SELECT 1 FROM sqlite_master WHERE name = 'departures'").get()) return null;
  const from = Math.floor(Date.now() / 1000) - days * 86400;
  const out = { days };
  for (const h of HOUSES) {
    const hours = d.prepare('SELECT count(*) n FROM departure_pairs WHERE house = ? AND t >= ? AND skipped = 0').get(h, from).n;
    const s = d.prepare('SELECT sum(certain) c, sum(probable) p, sum(reposted) r FROM departures WHERE item = ? AND house = ? AND t >= ?').get(item, h, from);
    const perDay = (v) => (hours ? ((v ?? 0) / hours) * 24 : null);
    out[h] = { hours, certain: perDay(s.c), probable: perDay(s.p), reposted: perDay(s.r) };
  }
  return out;
}

// ---- Method check (methodCheck.mjs): Josh's TSM records vs our estimate. Cached until new data arrives. ----
const tsmAccountFile = process.env.FOREVER_TSM_ACCOUNT_FILE
  || 'F:\\World of Warcraft\\_forever_\\WTF\\Account\\1120039#2\\SavedVariables\\TradeSkillMaster.lua';
let checkCache = null;
function methodCheck() {
  const latestT = getDb().prepare('SELECT max(t) t FROM snapshots').get().t;
  const key = `${latestT}:${fs.statSync(tsmAccountFile).mtimeMs}`;
  if (checkCache?.key === key) return checkCache.value;
  const r = runMethodCheck(dataRoot, tsmAccountFile);
  getItems();
  for (const x of r.results) x.name = byId.get(x.item)?.name ?? `Item ${x.item}`;
  // sanity: our estimate (both factions, per day, over all data) against TSM's region sold per day, per item
  const d = getDb();
  const hours = Math.max(1, d.prepare('SELECT count(*) n FROM departure_pairs WHERE house = 111 AND skipped = 0').get().n);
  const t = getTsm();
  const points = [];
  for (const row of d.prepare('SELECT item, sum(certain) + sum(probable) u FROM departures GROUP BY item').all()) {
    const tsmDay = t?.items.get(row.item)?.soldPerDay;
    if (tsmDay > 0 && row.u > 0) points.push([row.item, (row.u / hours) * 24, tsmDay, byId.get(row.item)?.name ?? `Item ${row.item}`]);
  }
  const value = {
    ...r, hours, history: JSON.parse(fs.readFileSync(path.join(here, 'method-history.json'), 'utf8')),
    agreement: spearman(points.map((p) => p[1]), points.map((p) => p[2])), points,
  };
  checkCache = { key, value };
  return value;
}

/** Our sale-rate estimate per house since `from`: { 111: Map(item -> units per day), 114: ... } (empty without data). */
function salesPerDay(from) {
  const d = getDb();
  const hasDep = d.prepare("SELECT 1 FROM sqlite_master WHERE name = 'departures'").get();
  const out = {};
  for (const h of HOUSES) {
    out[h] = new Map();
    const hours = hasDep ? d.prepare('SELECT count(*) n FROM departure_pairs WHERE house = ? AND t >= ? AND skipped = 0').get(h, from).n : 0;
    if (!hours) continue;
    // One item at a time by primary key range (item, house, t): going through departures_by_time needs a table lookup
    // per row, ~13 s per house for 14 days (2026-11-29) vs ~2 s this way, same figures.
    const q = d.prepare('SELECT sum(certain) + sum(probable) u FROM departures WHERE item = ? AND house = ? AND t >= ?');
    for (const { item } of d.prepare('SELECT item FROM item_ids').all()) {
      const u = q.get(item, h, from).u;
      if (u !== null) out[h].set(item, (u / hours) * 24);
    }
  }
  return out;
}

// ---- Timing tab (timing.mjs): time-of-day patterns per item and faction over the last N days ----
const TIMING_DAYS = 14;
const TIMING_WIDTHS = [2, 3, 4, 6];
// FOREVER_TIMING_MIN_DAY_HOURS: lower the hours a day needs (for trying the tab out before there is enough data)
const MIN_DAY_HOURS = Number(process.env.FOREVER_TIMING_MIN_DAY_HOURS) || undefined;
const timingCache = new Map(); // `${days}:${width}` -> { key, value }
function timing(daysParam, widthParam) {
  const days = Math.min(365, Math.max(1, Math.round(Number(daysParam)) || TIMING_DAYS));
  const width = TIMING_WIDTHS.includes(Number(widthParam)) ? Number(widthParam) : 4;
  const d = getDb();
  const latestT = d.prepare('SELECT max(t) t FROM snapshots').get().t;
  const t = getTsm();
  const key = `${latestT}:${tsmMtime}`;
  const ck = `${days}:${width}`;
  if (timingCache.get(ck)?.key === key) return timingCache.get(ck).value;
  const started = Date.now();
  const from = latestT - days * 86400;
  const ours = salesPerDay(from);
  getItems();
  const rows = [];
  let bestDays = 0;
  for (const h of HOUSES) {
    // One item at a time: the table is stored in (item, house, t) order, so each read is one contiguous range
    // (about 7x faster than going through the time index, which needs a lookup per row).
    const q = d.prepare('SELECT t, cheapest15, units FROM prices WHERE item = ? AND house = ? AND t >= ?');
    q.setReturnArrays(true);
    for (const { item } of d.prepare('SELECT item FROM item_ids').all()) {
      const raw = q.all(item, h, from);
      if (raw.length < 2) continue;
      const s = { pts: raw.map((r) => [r[0], r[1]]), units: raw.map((r) => r[2]) };
      const a = analyse(s.pts, { width, minDayHours: MIN_DAY_HOURS });
      bestDays = Math.max(bestDays, a.days);
      if (a.swing === undefined || !(a.profit > 0)) continue;
      const it = byId.get(item);
      const perDay = ours[h].get(item) ?? null;
      rows.push({
        item, name: it?.name ?? `Item ${item}`, quality: it?.quality ?? null, icon: it?.icon ?? null, house: h,
        days: a.days, cheapStart: a.cheapStart, expStart: a.expStart, width,
        cheapPrice: a.cheapPrice, expPrice: a.expPrice, swing: a.swing, profit: a.profit, held: a.held, tested: a.tested,
        units: median(s.units), oursPerDay: perDay, tsmPerDay: t?.items.get(item)?.soldPerDay ?? null,
        goldPerDay: perDay === null ? null : a.profit * perDay,
      });
    }
  }
  const snapshots = d.prepare('SELECT count(*) n FROM snapshots WHERE t > ?').get(from).n;
  const value = {
    latest: latestT, days, width, snapshots, rows, bestDays, minDays: MIN_DAYS,
    minDayHours: MIN_DAY_HOURS ?? DEFAULT_MIN_DAY_HOURS, ms: Date.now() - started,
  };
  timingCache.set(ck, { key, value });
  return value;
}

// ---- Faction tab (faction.mjs): every item, both directions, from the latest snapshot; steadiness over 3 days ----
const STEADY_DAYS = 3; // default window; the tab can ask for 1-365 days
const factionCache = new Map(); // days -> { key, value }
function faction(daysParam) {
  const days = Math.min(365, Math.max(1, Math.round(Number(daysParam)) || STEADY_DAYS));
  const d = getDb();
  const lastT = (h) => d.prepare('SELECT max(t) t FROM snapshot_houses WHERE house = ?').get(h).t;
  const latestA = lastT(111), latestH = lastT(114);
  const t = getTsm();
  // Per faction, Josh's newest /bscan replaces the latest hourly snapshot when it is newer (Josh, 2026-12-04). A full
  // scan without an item means nothing listed: that side has no row (unlike the Plan, which keeps the hourly price).
  const scans = readScans();
  const src = priceSources(scans);
  const scanT = (h) => (src[h].used === 'scan' ? scans[h].t : '');
  const key = `${latestA}:${latestH}:${tsmMtime}:${scanT(111)}:${scanT(114)}`;
  if (factionCache.get(days)?.key === key) return factionCache.get(days).value;
  const from = Math.max(latestA, latestH) - days * 86400;
  const q = d.prepare('SELECT item, t, lowest, cheapest15, units, listings FROM prices WHERE house = ? AND t >= ?');
  const series = new Map(); // item -> Map(t -> { 111: row, 114: row })
  const latest = { 111: new Map(), 114: new Map() };
  for (const [h, lt] of [[111, latestA], [114, latestH]]) {
    for (const r of q.all(h, from)) {
      let m = series.get(r.item);
      if (!m) series.set(r.item, (m = new Map()));
      let s = m.get(r.t);
      if (!s) m.set(r.t, (s = {}));
      s[h] = r;
      if (r.t === lt) latest[h].set(r.item, r);
    }
  }
  for (const h of HOUSES) {
    if (src[h].used !== 'scan') continue;
    latest[h] = new Map();
    for (const [item, v] of scans[h].items) latest[h].set(item, { lowest: v[0], cheapest15: v[2], units: v[3], listings: v[4] });
  }
  // our estimate on the dear side, per day over the same window
  const ours = salesPerDay(from);
  getItems();
  const rows = [];
  const items = new Set([...latest[111].keys(), ...latest[114].keys()]);
  for (const item of items) {
    for (const [cheapH, dearH] of [[111, 114], [114, 111]]) {
      const cheap = latest[cheapH].get(item), dear = latest[dearH].get(item);
      const r = trade(cheap, dear);
      if (!r || r.profit <= 0) continue;
      const hist = new Map();
      for (const [ts, s] of series.get(item) ?? []) hist.set(ts, { cheap: s[cheapH], dear: s[dearH] });
      const it = byId.get(item);
      const steady = steadiness(hist);
      rows.push({
        item, name: it?.name ?? `Item ${item}`, quality: it?.quality ?? null, icon: it?.icon ?? null, from: cheapH, to: dearH,
        buy: r.buy, sell: r.sell, profit: r.profit, margin: r.margin, protectedProfit: r.protectedProfit, protectedMargin: r.protectedMargin, outlier: r.outlier, thin: r.thin,
        cheapUnits: cheap.units, dearListings: dear.listings, dearUnits: dear.units,
        oursPerDay: ours[dearH].get(item) ?? null, tsmPerDay: t?.items.get(item)?.soldPerDay ?? null,
        steady,
      });
    }
  }
  const snapsInWindow = d.prepare('SELECT count(*) n FROM snapshots WHERE t >= ?').get(from).n;
  const value = { latest: Math.max(latestA, latestH), days, snapshots: snapsInWindow, sources: src, rows };
  factionCache.set(days, { key, value });
  return value;
}

// ---- Plan tab: Josh's budget weights, saved as one JSON file on F: (format forever-plan v1) ----
const planFile = process.env.FOREVER_PLAN_FILE || path.join(dataRoot, 'plan.json');
const readTsmDbs = tsmDbReader(process.env.FOREVER_WTF_ACCOUNTS || 'F:\\World of Warcraft\\_forever_\\WTF\\Account');
/** A TSM group's items as plan lines (syncTsmLines): full name with the suffix, base name for the price lookup. */
function tsmGroupLines(group) {
  getItems();
  let dbs;
  try { dbs = readTsmDbs(); } catch { return null; }
  if (!dbs.length) return null;
  return groupEntries(dbs, group).map(({ id, suffix }) => {
    const base = byId.get(id)?.name ?? `Item ${id}`;
    const name = suffix ? `${base} of ${SUFFIX_NAMES[suffix] ?? `suffix ${suffix}`}` : base;
    return { key: `${id}:${suffix ?? ''}`, name, item: base, suffix };
  });
}
/** plan.json; wallets linked to a TSM group are brought up to date with it first (saved when that changed them). */
function readPlan() {
  let doc;
  try { doc = JSON.parse(fs.readFileSync(planFile, 'utf8')); } catch (e) { if (e.code === 'ENOENT') return null; throw e; }
  if (validPlan(doc) && doc.version === 2) {
    let changed = false;
    for (const p of doc.plans) if (syncTsmLines(p.tree, tsmGroupLines)) changed = true;
    if (changed) writePlan(doc);
  }
  return doc;
}
function writePlan(doc) {
  if (!validPlan(doc)) throw new Error('not a forever-plan v1 document');
  doc.savedAt = new Date().toISOString();
  const tmp = planFile + '.tmp';
  fs.writeFileSync(tmp, JSON.stringify(doc, null, 1));
  fs.renameSync(tmp, planFile); // whole file or nothing
  return { savedAt: doc.savedAt };
}
// Josh's own /bscan scans (bscan.mjs), for the Plan tab's prices: per faction, the newer of his latest scan and the
// latest hourly snapshot wins (as in the shuffle app). An item missing from a newer scan keeps its hourly price.
const readScans = scanReader(process.env.FOREVER_WTF_ACCOUNTS || 'F:\\World of Warcraft\\_forever_\\WTF\\Account');
/** Per house: the latest hourly snapshot's time, the newest scan's time (or null), and which one the Plan uses. */
function priceSources(scans = readScans()) {
  const out = {};
  for (const h of HOUSES) {
    const api = getDb().prepare('SELECT max(t) t FROM snapshot_houses WHERE house = ?').get(h)?.t ?? null;
    const sc = scans[h];
    out[h] = { api, scan: sc ? sc.t : null, used: sc && (api === null || sc.t > api) ? 'scan' : 'api' };
  }
  return out;
}

/** Latest price per house for items given by name (exact, ignoring case), plus `ref` = the reference price per house
 *  (refPrice). Of items sharing a name, the one listed most at the latest snapshot. Unknown names come back as null. */
function pricesByName(names) {
  getItems();
  const byName = new Map();
  for (const it of items) {
    const k = it.name.toLowerCase();
    if (!byName.has(k)) byName.set(k, []);
    byName.get(k).push(it);
  }
  const scans = readScans();
  const src = priceSources(scans);
  const latestFor = (id) => {
    const l = latest(id);
    for (const h of HOUSES) {
      if (l[h]) l[h].src = 'api';
      const v = src[h].used === 'scan' ? scans[h].items.get(id) : null;
      if (v) l[h] = { t: scans[h].t, cheapest15: v[2], lowest: v[0], units: v[3], src: 'scan' };
    }
    return l;
  };
  const out = {};
  for (const n of names) {
    const cands = byName.get(String(n).toLowerCase()) ?? [];
    let best = null;
    for (const it of cands) {
      const l = latestFor(it.id);
      const units = (l[111]?.units ?? 0) + (l[114]?.units ?? 0);
      if (!best || units > best.units) best = { units, value: { id: it.id, icon: it.icon ?? null, quality: it.quality ?? null, latest: l } };
    }
    if (best) best.value.ref = refPrice(best.value.id);
    out[n] = best?.value ?? null;
  }
  return out;
}

// ---- Portfolio tab: holdings from TSM (holdings.mjs), what was paid from the mail ledger ----
const wtfAccounts = process.env.FOREVER_WTF_ACCOUNTS || 'F:\\World of Warcraft\\_forever_\\WTF\\Account';
const acceptedFile = process.env.FOREVER_PORTFOLIO_FILE || path.join(dataRoot, 'portfolio.json');
const readHoldings = holdingsReader({
  wtfAccountDir: wtfAccounts,
  logDir: process.env.FOREVER_HOLDINGS_DIR || path.join(dataRoot, 'holdings'),
  ledgerDir: process.env.FOREVER_LEDGER_DIR || path.join(dataRoot, 'ledger'),
  portfolioFile: acceptedFile,
  readTsmDbs,
  idByName: (name) => {
    getItems();
    const hits = items.filter((it) => it.name === name);
    return hits.length === 1 ? hits[0].id : null;
  },
});

// ---- Net worth tab: gold from TSM's gold log, goods from the holdings log (networth.mjs) ----
const readNetWorth = netWorthReader({
  wtfAccountDir: wtfAccounts,
  logDir: process.env.FOREVER_HOLDINGS_DIR || path.join(dataRoot, 'holdings'),
  ledgerDir: process.env.FOREVER_LEDGER_DIR || path.join(dataRoot, 'ledger'),
  gameDataFile: path.join(here, '..', 'app', 'public', 'game-data.json'),
  getDb,
});

// ---- Crafting tab: products from reagents to sale, from the ledger and the crafting book (crafting.mjs) ----
const readCrafting = craftingReader({
  ledgerDir: process.env.FOREVER_LEDGER_DIR || path.join(dataRoot, 'ledger'),
  logDir: process.env.FOREVER_HOLDINGS_DIR || path.join(dataRoot, 'holdings'),
  getDb,
  getTsmDbs: readTsmDbs,
});

// ---- API ----
const api = {
  '/api/status': () => {
    const d = getDb();
    const one = (sql) => d.prepare(sql).get();
    const ids = one('SELECT count(*) n FROM item_ids').n;
    return {
      snapshots: one('SELECT count(*) n FROM snapshots').n,
      first: one('SELECT min(t) t FROM snapshots').t,
      latest: one('SELECT max(t) t FROM snapshots').t,
      itemIds: ids,
      named: getItems().length,
    };
  },
  '/api/search': (params) => {
    getItems();
    const q = (params.get('q') ?? '').trim();
    const found = searchItems(items, q, 50);
    // An item number always finds its item, even before it has a name (if it has ever been on the AH).
    if (/^\d+$/.test(q) && !found.some((it) => it.id === Number(q))
      && getDb().prepare('SELECT 1 FROM item_ids WHERE item = ?').get(Number(q))) {
      found.unshift({ id: Number(q), name: `Item ${q}`, quality: null, icon: null });
    }
    return found.map((it) => ({ ...it, latest: latest(it.id) }));
  },
  /**
   * Price history of one item in Alliance and Horde: per house [[t, lowest, median, cheapest15, units, listings], ...].
   * Range: days=N (last N days; 0 = all), or from= / to= in Unix seconds (a custom range).
   */
  '/api/history': (params) => {
    const id = Number(params.get('id'));
    const days = Number(params.get('days')) || 0;
    const from = params.has('from') ? Number(params.get('from')) : days ? Math.floor(Date.now() / 1000) - days * 86400 : 0;
    const to = params.has('to') ? Number(params.get('to')) : 4e9;
    const q = getDb().prepare('SELECT t, lowest, median, cheapest15, units, listings FROM prices WHERE item = ? AND house = ? AND t >= ? AND t <= ? ORDER BY t');
    const houses = {};
    for (const h of HOUSES) houses[h] = q.all(id, h, from, to).map((r) => [r.t, r.lowest, r.median, r.cheapest15, r.units, r.listings]);
    // Snapshot times in range (so a gap in an item's line means "not listed", not "no data")
    const snaps = getDb().prepare('SELECT t FROM snapshots WHERE t >= ? AND t <= ? ORDER BY t').all(from, to).map((r) => r.t);
    return { id, from, to, snapshots: snaps, houses };
  },
  '/api/method-check': () => methodCheck(),
  '/api/plan': () => ({ plan: readPlan(), file: planFile }),
  '/api/holdings': () => readHoldings(),
  '/api/networth': () => readNetWorth(),
  '/api/crafting': (params) => {
    // Refresh (Josh, 2026-12-05): copy new records from every account's BavvbScan.lua into the ledger first, as the
    // hourly sync does (collector/ledger.mjs; lines are never written twice), so a /reload shows up at once.
    // It also writes SharedCrafts.lua and PaidCosts.lua (collector/paidCosts.mjs; Josh, 2026-12-07 and 12-11): every
    // account's crafts and what the units held were paid, so BSCost on either account is current after a /reload there.
    let copied = null, copyError = null, sharedCrafts = null, sharedError = null;
    if (params.get('refresh') === '1') {
      let r = null;
      try {
        r = updateLedger({ wtfAccountDir: wtfAccounts, ledgerDir: process.env.FOREVER_LEDGER_DIR || path.join(dataRoot, 'ledger'),
          itemsFile: path.join(dataRoot, 'items.json'), recipeChangesFile: path.join(dataRoot, 'recipe-changes.jsonl'),
          recipeGameFile: path.join(dataRoot, 'recipe-game.json') }); // the recipe check's records too (RecipeCheck.lua)
        copied = r.added;
      } catch (e) { copyError = e.message; }
      if (r) {
        try {
          sharedCrafts = writePaidFiles({ ledgerDir: process.env.FOREVER_LEDGER_DIR || path.join(dataRoot, 'ledger'),
            holdingsDir: process.env.FOREVER_HOLDINGS_DIR || path.join(dataRoot, 'holdings'), wtfAccountDir: wtfAccounts, getDb }).crafts;
        } catch (e) { sharedError = e.message; }
      }
    }
    const days = Number(params.get('days'));
    const r = readCrafting(params.get('faction') || 'Alliance', days > 0 ? days : null);
    r.copied = copied;
    r.copyError = copyError;
    r.sharedCrafts = sharedCrafts;
    r.sharedError = sharedError;
    getItems();
    const byId = new Map(items.map((it) => [it.id, it]));
    for (const p of r.products) { const it = byId.get(p.itemID); p.name = it?.name ?? null; p.quality = it?.quality ?? null; }
    return r;
  },
  '/api/price-sources': () => priceSources(),
  '/api/prices': (params) => pricesByName((params.get('names') ?? '').split('|').filter(Boolean).slice(0, 500)),
  '/api/faction': (params) => faction(params.get('days')),
  '/api/timing': (params) => timing(params.get('days'), params.get('width')),
  '/api/item': (params) => {
    getItems();
    const id = Number(params.get('id'));
    const t = getTsm();
    return {
      ...(byId.get(id) ?? { id, name: `Item ${id}`, quality: null, icon: null }), latest: latest(id), estimate: estimate(id, 7),
      tsm: t ? { ...(t.items.get(id) ?? { saleAvg: null, soldPerDay: null, saleRate: null }), region: t.region, downloadTime: t.downloadTime } : null,
    };
  },
};

const TYPES = { '.html': 'text/html; charset=utf-8', '.js': 'text/javascript; charset=utf-8', '.css': 'text/css; charset=utf-8', '.svg': 'image/svg+xml' };

let lastSeen = Date.now();

const server = http.createServer((req, res) => {
  const url = new URL(req.url, `http://localhost:${PORT}`);
  const send = (code, body, type = 'application/json; charset=utf-8') => {
    res.writeHead(code, { 'Content-Type': type, 'Cache-Control': 'no-store' });
    res.end(body);
  };
  try {
    if (url.pathname === '/api/heartbeat') {
      lastSeen = Date.now();
      return send(204, '');
    }
    if (url.pathname === '/api/plan' && req.method === 'POST') {
      lastSeen = Date.now();
      let body = '';
      req.on('data', (c) => { body += c; if (body.length > 2e6) req.destroy(); });
      req.on('end', () => {
        try { send(200, JSON.stringify(writePlan(JSON.parse(body)))); } catch (e) { send(400, JSON.stringify({ error: e.message })); }
      });
      return;
    }
    if (url.pathname === '/api/portfolio/accept' && req.method === 'POST') {
      lastSeen = Date.now();
      let body = '';
      req.on('data', (c) => { body += c; if (body.length > 1e4) req.destroy(); });
      req.on('end', () => {
        try {
          const { key, tsm } = JSON.parse(body);
          if (!/^(Alliance|Horde):\d+$/.test(key) || !(tsm === null || (Number.isInteger(tsm) && tsm >= 0))) throw new Error('bad request');
          writeAccepted(acceptedFile, key, tsm);
          send(200, JSON.stringify({ ok: true }));
        } catch (e) { send(400, JSON.stringify({ error: e.message })); }
      });
      return;
    }
    if (api[url.pathname]) {
      lastSeen = Date.now();
      return send(200, JSON.stringify(api[url.pathname](url.searchParams)));
    }
    const rel = url.pathname === '/' ? 'index.html' : url.pathname.slice(1);
    const file = path.resolve(publicDir, rel);
    if (!file.startsWith(publicDir + path.sep) || !fs.existsSync(file)) return send(404, 'not found', 'text/plain');
    return send(200, fs.readFileSync(file), TYPES[path.extname(file)] ?? 'application/octet-stream');
  } catch (e) {
    return send(500, JSON.stringify({ error: e.message }));
  }
});

server.on('error', (e) => {
  console.error(e.code === 'EADDRINUSE' ? `port ${PORT} is in use (Forever Market already running?)` : e.message);
  process.exit(1);
});
server.listen(PORT, '127.0.0.1', () => console.log(`Forever Market on http://localhost:${PORT}/`));

setInterval(() => {
  if (shouldStop(lastSeen, Date.now(), Number(process.env.FOREVER_MARKET_IDLE_MS) || undefined)) {
    console.log('no open tab for 10 minutes: stopping');
    try { db?.close(); } catch { /* ignore */ }
    process.exit(0);
  }
}, Math.min(30 * 1000, Number(process.env.FOREVER_MARKET_IDLE_MS) || 30 * 1000)).unref?.();
