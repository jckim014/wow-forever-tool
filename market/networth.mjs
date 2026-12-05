// Net worth tab (Josh, 2026-11-28): gold plus goods over time, every character on both accounts (Simone included),
// both factions together, the PvE ("Normal") realm only.
// - Gold: TSM's own per-character gold history (TradeSkillMasterDB "s@<char> - <faction> - Normal@internalData@goldLog",
//   CSV "minute,copper", written while the character is logged in, rounded by TSM to whole gold), the exact current
//   "money" at the file's time as the last point. A character's gold is 0 before its first log line.
// - Goods, exact: the holdings log (collector/holdings.mjs, from 2026-11-23): each account's latest reading, every
//   place (bags, bank, mailbox, auctions, unopened mail, guild bank), valued at the 7-day price (median of the hourly
//   cheapest 15% over the 7 days up to that hour, the item's faction house), before the AH cut.
// - Goods, rough: before an account's first reading, its units are walked back through the mail ledger (a buy since
//   then is taken off, a sale added back). Crafting, loot and things used up are not seen, so it is marked rough.
// Not seen: sale gold still in a mailbox (it counts once collected), gold in mail between characters.
import fs from 'node:fs';
import path from 'node:path';
import { parseSavedVariables } from '../collector/ledger.mjs';
import { readHoldingsLog, tsmFiles, updateHoldingsLog, TSM_REALM } from '../collector/holdings.mjs';

export const REF_DAYS = 7;
export const HOUSE_OF = { Alliance: 111, Horde: 114 };
const HOUR = 3600;

/** Parsed TradeSkillMasterDB -> [{ char, faction, log: [[t (s), copper], ...] }] (money at fileT as the last point). */
export function goldLogs(db, fileT, realm = TSM_REALM) {
  const esc = realm.replace(/[.*+?^${}()|[\]\\]/g, '\\$&');
  const re = new RegExp(`^s@(.+) - (Alliance|Horde) - ${esc}@internalData@(goldLog|money)$`);
  const chars = new Map();
  for (const [key, v] of Object.entries(db ?? {})) {
    const m = re.exec(key);
    if (!m) continue;
    const id = `${m[1]}|${m[2]}`;
    const c = chars.get(id) ?? { char: Buffer.from(m[1], 'latin1').toString('utf8'), faction: m[2], log: [], money: null };
    if (m[3] === 'money') c.money = Number(v) || 0;
    else {
      for (const line of String(v).split(/\r?\n/).slice(1)) {
        const [min, cu] = line.split(',').map(Number);
        if (Number.isFinite(min) && Number.isFinite(cu)) c.log.push([min * 60, cu]);
      }
      c.log.sort((a, b) => a[0] - b[0]);
    }
    chars.set(id, c);
  }
  return [...chars.values()].map(({ money, ...c }) => {
    if (money !== null && fileT && (!c.log.length || c.log.at(-1)[0] <= fileT)) c.log.push([fileT, money]);
    return c;
  });
}

/** Value of a step series at time t (last point at or before t; `before` when none). Points sorted by time. */
export function stepAt(points, t, before = 0) {
  let lo = 0, hi = points.length - 1, at = -1;
  while (lo <= hi) { const mid = (lo + hi) >> 1; if (points[mid][0] <= t) { at = mid; lo = mid + 1; } else hi = mid - 1; }
  return at < 0 ? before : points[at][1];
}

/** Total gold over every character at each time. */
export const goldAt = (logs, times) => times.map((t) => logs.reduce((s, c) => s + stepAt(c.log, t), 0));

/** { "Faction:id": { place: n } } -> Map(key -> units), every place counted. */
export function unitsOf(items) {
  const out = new Map();
  for (const [k, places] of Object.entries(items ?? {})) {
    const n = Object.values(places).reduce((s, x) => s + (Number(x) || 0), 0);
    if (n > 0) out.set(k, n);
  }
  return out;
}

/**
 * Rough units of one account before its first reading: first reading's units, minus the ledger's buys after t, plus
 * its sales after t (both up to the first reading; sales of items in `crafted` left out). Ledger lines of that account with an itemID; negatives clamp to 0.
 * Returns [{ t, units: Map }] (each from t until the next step; the first from the account's first ledger line).
 */
export function roughSteps(first, ledger, crafted = new Set()) {
  const own = ledger.filter((e) => e.account === first.account && Number.isFinite(e.t ?? e.t0));
  if (!own.length) return [];
  const ledgerStart = Math.min(...own.map((e) => e.t ?? e.t0));
  if (ledgerStart >= first.t) return [];
  const lines = own.filter((e) => e.itemID && e.faction && Number(e.count) > 0 && e.t <= first.t
    && ((e.kind === 'buy' && e.status === 'ok') || (e.kind === 'sale' && !crafted.has(Number(e.itemID))))).sort((a, b) => a.t - b.t);
  const now = new Map(unitsOf(first.items));
  const snap = () => { const s = new Map(); for (const [k, u] of now) if (u > 0) s.set(k, u); return s; };
  const out = [{ t: lines.length ? lines.at(-1).t : ledgerStart, units: snap() }];
  // walk back from the first reading: before entry e, a buy hadn't arrived yet (fewer), a sale hadn't left (more)
  for (let i = lines.length - 1; i >= 0; i--) {
    const e = lines[i], n = Number(e.count), k = `${e.faction}:${e.itemID}`;
    now.set(k, (now.get(k) ?? 0) + (e.kind === 'buy' ? -n : n));
    out.push({ t: i ? lines[i - 1].t : ledgerStart, units: snap() });
  }
  return out.reverse();
}

/**
 * Rolling price per snapshot: for each snapshot time, the median of the item's cheapest15 over (t - days, t].
 * rows: [[t, cheapest15], ...] sorted by t. Returns [[t, median], ...] (only where the window has a price).
 */
export function rollingMedian(rows, days = REF_DAYS) {
  const win = [], out = [];
  const ins = (v) => { let lo = 0, hi = win.length; while (lo < hi) { const m = (lo + hi) >> 1; if (win[m] < v) lo = m + 1; else hi = m; } win.splice(lo, 0, v); };
  const del = (v) => { let lo = 0, hi = win.length; while (lo < hi) { const m = (lo + hi) >> 1; if (win[m] < v) lo = m + 1; else hi = m; } win.splice(lo, 1); };
  let j = 0;
  for (const [t, v] of rows) {
    ins(v);
    while (rows[j][0] <= t - days * 86400) del(rows[j++][1]);
    const n = win.length;
    out.push([t, n % 2 ? win[(n - 1) / 2] : (win[n / 2 - 1] + win[n / 2]) / 2]);
  }
  return out;
}

/**
 * The whole series. logs: goldLogs of every account; readings: holdings log (oldest first); ledger: ledger lines;
 * crafted: Set of item IDs Josh can craft; priceOf(key) -> rolling [[t, price]] for that key's house; now: Unix s.
 * latestOf(key) -> the item's cheapest15 in the newest hourly snapshot, or null when not listed then (optional).
 * Returns { points: [[t, gold, goods|null, rough(0/1)]], goodsFrom, roughFrom, unpriced, held, goodsLatest }:
 * goodsLatest = the goods now at the newest snapshot's prices, an item not listed then at its 7-day price (Josh,
 * 2026-12-04: the 7-day price lags a rising week).
 */
export function netWorth({ logs, readings, ledger, priceOf, now, crafted, latestOf = null }) {
  const starts = logs.flatMap((c) => (c.log.length ? [c.log[0][0]] : []));
  if (!starts.length) return { points: [], goodsFrom: null, roughFrom: null, unpriced: 0, held: 0 };
  const t0 = Math.ceil(Math.min(...starts) / HOUR) * HOUR;
  const times = [];
  for (let t = t0; t < now; t += HOUR) times.push(t);
  times.push(now);

  // per account: rough steps then exact readings, as one step list of unit maps
  const accounts = [...new Set(readings.map((r) => r.account))];
  const steps = new Map();
  let goodsFrom = null, roughFrom = null;
  for (const a of accounts) {
    const rs = readings.filter((r) => r.account === a);
    const rough = roughSteps(rs[0], ledger, crafted);
    if (rough.length) roughFrom = Math.min(roughFrom ?? Infinity, rough[0].t);
    goodsFrom = Math.min(goodsFrom ?? Infinity, rs[0].t);
    steps.set(a, { rough, exact: rs.map((r) => ({ t: r.t, units: unitsOf(r.items) })), firstExact: rs[0].t });
  }
  const start = roughFrom ?? goodsFrom;

  const prices = new Map();
  const price = (k, t) => {
    if (!prices.has(k)) prices.set(k, priceOf(k));
    const p = prices.get(k);
    return p.length ? stepAt(p, t, null) : null;
  };
  const unpricedKeys = new Set(), heldKeys = new Set();
  const gold = goldAt(logs, times);
  const points = times.map((t, i) => {
    if (start === null || t < start) return [t, gold[i], null, 0];
    let goods = 0, rough = 0, any = false;
    for (const s of steps.values()) {
      let units = null;
      if (t >= s.firstExact) units = s.exact[Math.max(0, s.exact.findLastIndex((x) => x.t <= t))].units;
      else {
        const k = s.rough.findLastIndex((x) => x.t <= t);
        if (k < 0) continue;
        units = s.rough[k].units; rough = 1;
      }
      any = true;
      for (const [key, n] of units) {
        const p = price(key, t);
        if (i === times.length - 1) heldKeys.add(key);
        if (p === null) { if (i === times.length - 1) unpricedKeys.add(key); continue; }
        goods += n * p;
      }
    }
    return [t, gold[i], any ? Math.round(goods) : null, rough];
  });
  let goodsLatest = null;
  if (latestOf) {
    goodsLatest = 0;
    for (const s of steps.values()) {
      for (const [key, n] of s.exact.at(-1).units) {
        const p = latestOf(key) ?? price(key, now);
        if (p !== null) goodsLatest += n * p;
      }
    }
    goodsLatest = Math.round(goodsLatest);
  }
  return { points, goodsFrom, roughFrom, unpriced: unpricedKeys.size, held: heldKeys.size, goodsLatest };
}

// ---- files ----

const stamp = (dir) => {
  try { return fs.readdirSync(dir).map((f) => { try { return `${f}:${fs.statSync(path.join(dir, f)).mtimeMs}`; } catch { return f; } }).join('|'); } catch { return ''; }
};

function readJsonl(dir) {
  let files = [];
  try { files = fs.readdirSync(dir).filter((f) => /^\d{4}-\d{2}\.jsonl$/.test(f)).sort(); } catch { return []; }
  const out = [];
  for (const f of files) for (const line of fs.readFileSync(path.join(dir, f), 'utf8').split('\n')) {
    if (!line.trim()) continue;
    try { out.push(JSON.parse(line)); } catch { /* broken line */ }
  }
  return out;
}

/**
 * Reader for the server: getDb() (market.db, read only). Logs any changed TradeSkillMaster.lua first (as Portfolio's
 * Refresh does), then recomputes only when a TSM file, the holdings log, the ledger or the newest snapshot changed.
 */
export function netWorthReader({ wtfAccountDir, logDir, ledgerDir, getDb, gameDataFile }) {
  let crafted = null;
  const getCrafted = () => {
    if (!crafted) {
      try { crafted = new Set(JSON.parse(fs.readFileSync(gameDataFile, 'utf8')).recipes.map((r) => r.product).filter(Boolean)); } catch { crafted = new Set(); }
    }
    return crafted;
  };
  let cache = { key: null, value: null };
  const goldCache = new Map(); // file -> { t, logs }
  return function read() {
    let logError = null;
    try { updateHoldingsLog({ wtfAccountDir, dir: logDir }); } catch (e) { logError = e.message; }
    const files = tsmFiles(wtfAccountDir);
    const db = getDb();
    const latest = db.prepare('SELECT max(t) t FROM snapshots').get().t;
    const key = [files.map((f) => `${f.account}:${f.t}`).join(','), stamp(logDir), stamp(ledgerDir), latest].join('#');
    if (key === cache.key) return cache.value;
    const logs = [];
    for (const f of files) {
      let g = goldCache.get(f.file);
      if (!g || g.t !== f.t) {
        const saved = parseSavedVariables(fs.readFileSync(f.file, 'latin1'));
        g = { t: f.t, logs: goldLogs(saved.TradeSkillMasterDB, f.t) };
        goldCache.set(f.file, g);
      }
      logs.push(...g.logs.map((c) => ({ ...c, account: f.account })));
    }
    const readings = readHoldingsLog(logDir);
    const ledger = readJsonl(ledgerDir);
    const since = (readings.length ? Math.min(...readings.map((r) => r.t)) : latest) - 40 * 86400;
    const q = db.prepare('SELECT t, cheapest15 c FROM prices WHERE item = ? AND house = ? AND t >= ? AND cheapest15 > 0 ORDER BY t');
    const priceOf = (k) => {
      const [faction, id] = k.split(':');
      const house = HOUSE_OF[faction];
      return house ? rollingMedian(q.all(Number(id), house, since).map((r) => [r.t, r.c])) : [];
    };
    const qLatest = db.prepare('SELECT cheapest15 c FROM prices WHERE item = ? AND house = ? AND t = ? AND cheapest15 > 0');
    const latestT = {};
    for (const [faction, house] of Object.entries(HOUSE_OF)) latestT[faction] = db.prepare('SELECT max(t) t FROM prices WHERE house = ?').get(house).t;
    const latestOf = (k) => {
      const [faction, id] = k.split(':');
      const house = HOUSE_OF[faction];
      return house && latestT[faction] ? (qLatest.get(Number(id), house, latestT[faction])?.c ?? null) : null;
    };
    const r = netWorth({ logs, readings, ledger, priceOf, latestOf, crafted: getCrafted(), now: Math.floor(Date.now() / 1000) });
    const value = {
      ...r, logError, latestSnapshot: latest, pricesAt: latestT.Alliance ?? null,
      files: files.map((f) => ({ account: f.account, t: f.t })),
      characters: logs.filter((c) => c.log.length).length,
    };
    cache = { key, value };
    return value;
  };
}
