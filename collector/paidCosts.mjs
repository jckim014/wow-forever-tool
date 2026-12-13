// What Josh paid (Josh, 2026-12-11: "use my purchase cost as the crafting cost"; before, BSCost used the market cost
// /bsf showed at craft time, kept as BSCostNow). Replays the mail ledger, one queue per item and faction (every
// character on both accounts pooled), each use taking the cheapest units held (Josh, 2026-12-12; was first in, first
// out: /bsf now chooses the cheaper of stock or buying, so a craft records the cheapest units, and what is held is what
// is left), and writes two files into the BavvbScan addon folder:
// - SharedCrafts.lua (sharedCrafts.mjs): every craft with its paid cost (pc) beside the market cost (c), so BSCost on
//   either account uses what the reagents cost (decision 3: crafts already recorded are recalculated too).
// - PaidCosts.lua: the lots of every item held now, so a new craft in game costs its reagents at what they were paid,
//   cheapest first (Book.lua Core.paidCost).
// Rules agreed with Josh (2026-12-11):
// - The queues start when the crafting book started (its first record; before it, crafts weren't recorded). Stock held
//   then = TSM's counts (the holdings log), covered by the newest purchases before the start; beyond those, no record.
// - A purchase (AH buy, vendor) adds a lot at its price each. A craft takes its reagents from the cheapest lots and adds
//   a lot of its product at that paid cost per unit (decision 2: a reagent he crafted costs its own paid craft cost).
// - A unit with no lot (farmed, older than the records, unrecorded) costs today's price (decision 1): in the replay the
//   market price when it was used (cheapest 15%, that faction's house); in game the reagent price /bsf shows.
// - Items in MARKET_PRICED (Death Lotus) always cost today's price: their purchases count as no record (2026-12-12).
// - TSM's counts are the truth (Josh, 2026-12-11): at the end each queue is matched to the units TSM says are held,
//   dropping the cheapest lots (used without a record) or adding a no-record lot.
// - A sale takes the cheapest units too. A lot with no record ranks at the market price when used (none: last).
// Never imported by the cloud collector (collect.mjs); runs in the PC sync and Forever Market's Crafting Refresh.
import fs from 'node:fs';
import path from 'node:path';
import { ADDON_DIR } from './addonPrices.mjs';
import { readHoldingsLog, tsmFiles, readTsm } from './holdings.mjs';
import { sharedCraftsLua, craftsOf } from './sharedCrafts.mjs';

export const FACTIONS = { Alliance: 111, Horde: 114 };
// Items counted at today's market price, never at what was paid (Josh, 2026-12-12: Death Lotus; he has written off its
// loss and its paid price would hold up the price of everything made from it). Purchases of these add lots with no
// record, so the replay uses the market price when used and the addon today's price (PaidCosts.lua's `market`).
export const MARKET_PRICED = new Set([248822]); // Death Lotus
const BOOK = new Set(['craft', 'post', 'vendor']);

export const craftKey = (e) => `${e.guid ?? ''}|${e.id}`;

/** Takes n units from lots, cheapest first (ties: the older lot); a no-record lot ranks and costs at fallback() each
 *  (null = unknown: ranks last), and so does a shortfall. Returns { cost, unknown } (unknown = units with no price). */
export function takeCheapest(lots, n, fallback) {
  let cost = 0, unknown = 0, fb;
  const fall = () => (fb === undefined ? (fb = fallback() ?? null) : fb);
  const key = (l) => l.unit ?? fall() ?? Infinity;
  const at = (k, unit) => { if (unit == null) unknown += k; else cost += k * unit; };
  while (n > 1e-9 && lots.length) {
    let best = 0;
    for (let i = 1; i < lots.length; i++) if (key(lots[i]) < key(lots[best])) best = i;
    const lot = lots[best];
    const k = Math.min(n, lot.units);
    at(k, lot.unit ?? fall());
    lot.units -= k;
    n -= k;
    if (lot.units <= 1e-9) lots.splice(best, 1);
  }
  if (n > 1e-9) at(n, fall());
  return { cost, unknown };
}

/** TSM's units per itemID on one faction from readings ({ account, t, items: { "Faction:id": { place: n } } }): each
 *  account's newest reading at or before `t` (any time when t is null), summed. */
export function heldAt(readings, faction, t = null) {
  const last = new Map();
  for (const r of readings) {
    if (t != null && r.t > t) continue;
    if (!last.has(r.account) || last.get(r.account).t < r.t) last.set(r.account, r);
  }
  const out = new Map();
  for (const r of last.values()) {
    for (const [k, places] of Object.entries(r.items ?? {})) {
      const [f, id] = k.split(':');
      if (f !== faction || !/^\d+$/.test(id)) continue;
      const n = Object.values(places).reduce((s, x) => s + (Number(x) || 0), 0);
      out.set(Number(id), (out.get(Number(id)) ?? 0) + n);
    }
  }
  return { held: out, accounts: [...last.values()] };
}

/** Stock at `start` (Forever Market's openingStock): each account's last reading before start, moved on to start
 *  through that account's ledger buys (+) and sales (-) in between. */
function openingAt(readings, entries, faction, start) {
  const { accounts } = heldAt(readings, faction, start);
  const out = new Map();
  const add = (id, n) => out.set(id, (out.get(id) ?? 0) + n);
  for (const r of accounts) {
    for (const [k, places] of Object.entries(r.items ?? {})) {
      const [f, id] = k.split(':');
      if (f !== faction || !/^\d+$/.test(id)) continue;
      add(Number(id), Object.values(places).reduce((s, x) => s + (Number(x) || 0), 0));
    }
    for (const e of entries) {
      if (e.account !== r.account || e.faction !== faction || !e.itemID || !(e.t > r.t && e.t < start)) continue;
      if (e.kind === 'buy' && e.status === 'ok') add(Number(e.itemID), e.count);
      else if (e.kind === 'sale' && e.status === 'ok') add(Number(e.itemID), -e.count);
    }
  }
  for (const [id, n] of out) if (n <= 0) out.delete(id);
  return out;
}

/**
 * One faction's replay. entries: ledger lines (any faction); readings: holdings log; heldNow: Map(itemID -> units TSM
 * holds now on this faction); priceAt(id, t) -> copper or null (market price when used).
 * Returns { start, paid: Map(craftKey -> copper per craft, or null when a reagent had no price), lots: Map(itemID ->
 * [{ units, unit }] oldest first; unit null = no record) }.
 */
export function paidReplay({ entries, readings, heldNow, faction, priceAt, marketPriced = MARKET_PRICED }) {
  const book = entries.filter((e) => BOOK.has(e.kind));
  const paid = new Map();
  const lots = new Map();
  if (!book.length) return { start: null, paid, lots };
  const start = Math.min(...book.map((e) => e.t));
  const q = (id) => { if (!lots.has(id)) lots.set(id, []); return lots.get(id); };

  // stock held at the start: the newest purchases before it cover the units, oldest of those first
  const before = new Map();
  for (const e of entries) {
    if (e.kind !== 'buy' || e.status !== 'ok' || e.faction !== faction || !e.itemID || !(e.count > 0) || !(e.t < start)) continue;
    const id = Number(e.itemID);
    if (!before.has(id)) before.set(id, []);
    before.get(id).push(e);
  }
  for (const [id, held] of openingAt(readings, entries, faction, start)) {
    let left = held;
    const list = [];
    for (const b of (before.get(id) ?? []).sort((x, y) => y.t - x.t)) {
      if (left <= 0) break;
      const k = Math.min(left, b.count);
      list.unshift({ units: k, unit: marketPriced.has(id) ? null : b.price / b.count });
      left -= k;
    }
    if (left > 0) list.unshift({ units: left, unit: null });
    lots.set(id, list);
  }

  const lines = entries.filter((e) => e.faction === faction && (e.t ?? 0) >= start).sort((a, b) => a.t - b.t);
  for (const e of lines) {
    if ((e.kind === 'buy' && e.status === 'ok' || e.kind === 'vendor') && e.itemID && e.count > 0) {
      const id = Number(e.itemID);
      q(id).push({ units: e.count, unit: marketPriced.has(id) ? null : e.price / e.count });
    } else if (e.kind === 'craft' && e.product && e.made > 0) {
      const made = Math.max(1, e.made); // every recipe makes at least 1 (BavvbScan 2.4's mid-batch shares, Market's rule)
      let cost = 0, unknown = 0;
      for (const [id, n] of e.reagents ?? []) {
        const r = takeCheapest(q(Number(id)), Number(n), () => priceAt(Number(id), e.t));
        cost += r.cost; unknown += r.unknown;
      }
      paid.set(craftKey(e), unknown > 0 ? null : cost);
      q(Number(e.product)).push({ units: made, unit: unknown > 0 ? null : cost / made });
    } else if (e.kind === 'sale' && e.status === 'ok' && e.itemID && e.count > 0) {
      takeCheapest(q(Number(e.itemID)), e.count, () => priceAt(Number(e.itemID), e.t));
    }
  }

  // TSM's counts are the truth: match every queue to the units held now (units used without a record: the cheapest)
  const end = lines.length ? lines[lines.length - 1].t : start;
  for (const [id, list] of lots) {
    const want = heldNow.get(id) ?? 0;
    const have = list.reduce((s, l) => s + l.units, 0);
    if (have - want > 1e-9) takeCheapest(list, have - want, () => priceAt(id, end));
    if (want - have > 1e-9) list.unshift({ units: want - have, unit: null });
    if (!list.some((l) => l.unit != null)) lots.delete(id); // nothing paid: the same as no entry (today's price)
  }
  return { start, paid, lots };
}

/** The newest acquisition (buy, vendor purchase, craft) in the ledger per character GUID: the addon adds its own
 *  records after these to the file's lots (they reached the ledger only at the next sync). */
export function upToOf(entries) {
  const out = {};
  for (const e of entries) {
    if (!e.guid || !(e.kind === 'buy' || e.kind === 'vendor' || e.kind === 'craft')) continue;
    if (!(out[e.guid] >= e.t)) out[e.guid] = e.t;
  }
  return out;
}

const num = (x) => String(Math.round(x * 100) / 100);
const lq = (s) => '"' + String(s).replace(/[\\"]/g, (c) => '\\' + c) + '"';

/** PaidCosts.lua text: lots = { Alliance = Map(id -> lots) , ... }. Each item's lots as "units:each,..." oldest
 *  first, each left out for a lot with no record. */
export function paidCostsLua({ lots, upTo, now = Date.now(), marketPriced = MARKET_PRICED }) {
  const out = [
    '-- Written by collector/paidCosts.mjs (hourly sync, Forever Market Crafting Refresh). Do not edit: it is replaced.',
    '-- What the units you hold were paid, per faction and item: "units:copper each,..." oldest first (no price = no',
    '-- record: today\'s price). upTo = the newest buy, vendor purchase or craft in the ledger per character GUID.',
    'BavvbScanPaidCosts = {',
    '  format = "bavvbpaid", version = 1,',
    `  written = ${Math.floor(now / 1000)},`,
    '  upTo = {',
  ];
  for (const g of Object.keys(upTo).sort()) out.push(`    [${lq(g)}] = ${Math.floor(upTo[g])},`);
  out.push('  },', '  -- counted at today\'s price, whatever was paid (the addon ignores its own purchases of these too)', '  market = {');
  for (const id of [...marketPriced].sort((a, b) => a - b)) out.push(`    [${id}] = true,`);
  out.push('  },', '  lots = {');
  for (const f of Object.keys(lots).sort()) {
    out.push(`    ${f} = {`);
    for (const [id, list] of [...lots[f]].sort((a, b) => a[0] - b[0])) {
      out.push(`      [${id}] = "${list.map((l) => num(l.units) + ':' + (l.unit == null ? '' : num(l.unit))).join(',')}",`);
    }
    out.push('    },');
  }
  out.push('  },', '}', '');
  return out.join('\n');
}

function readJsonl(dir) {
  let files = [];
  try { files = fs.readdirSync(dir).filter((f) => /^\d{4}-\d{2}\.jsonl$/.test(f)).sort(); } catch { return []; }
  const out = [];
  for (const f of files) {
    for (const line of fs.readFileSync(path.join(dir, f), 'utf8').split('\n')) {
      if (!line.trim()) continue;
      try { out.push(JSON.parse(line)); } catch { /* broken line */ }
    }
  }
  return out;
}

const writeAtomic = (file, text) => { fs.writeFileSync(file + '.tmp', text); fs.renameSync(file + '.tmp', file); };

/**
 * Reads the ledger, the holdings log, every account's TradeSkillMaster.lua (newer than the log) and market.db, and
 * writes SharedCrafts.lua and PaidCosts.lua into the addon folder. Returns { crafts, paid, items }. Throws when the
 * addon folder has no BavvbScan.
 */
export function writePaidFiles({ ledgerDir, holdingsDir, wtfAccountDir, getDb, dir = ADDON_DIR, now = Date.now() }) {
  if (!fs.existsSync(path.join(dir, 'BavvbScan.toc'))) throw new Error(`BavvbScan not found in ${dir}`);
  const entries = readJsonl(ledgerDir);
  const readings = readHoldingsLog(holdingsDir);
  // TSM's live files when newer than the log (Forever Market's Refresh doesn't update the log)
  const live = [];
  for (const f of wtfAccountDir ? tsmFiles(wtfAccountDir) : []) {
    const logged = Math.max(-1, ...readings.filter((r) => r.account === f.account).map((r) => r.t));
    if (f.t > logged) { try { live.push(readTsm(f)); } catch { /* the log's reading stands */ } }
  }
  const all = [...readings, ...live];
  const db = getDb();
  const qp = db.prepare('SELECT cheapest15 c FROM prices WHERE item = ? AND house = ? AND t <= ? AND t > ? AND cheapest15 > 0 ORDER BY t DESC LIMIT 1');
  const paid = new Map();
  const lots = {};
  let items = 0;
  for (const [faction, house] of Object.entries(FACTIONS)) {
    const cache = new Map();
    const priceAt = (id, t) => {
      const k = `${id}|${Math.floor(t / 3600)}`;
      if (!cache.has(k)) cache.set(k, qp.get(id, house, t, t - 3 * 86400)?.c ?? null);
      return cache.get(k);
    };
    const r = paidReplay({ entries, readings: all, heldNow: heldAt(all, faction).held, faction, priceAt });
    for (const [k, v] of r.paid) paid.set(k, v);
    lots[faction] = r.lots;
    items += r.lots.size;
  }
  writeAtomic(path.join(dir, 'PaidCosts.lua'), paidCostsLua({ lots, upTo: upToOf(entries), now }));
  writeAtomic(path.join(dir, 'SharedCrafts.lua'), sharedCraftsLua(entries, now, paid));
  return { crafts: craftsOf(entries).length, paid: [...paid.values()].filter((v) => v != null).length, items };
}
