// Crafting tab (Josh, 2026-12-05): does preparing consumables in advance pay? Follows every crafted product from its
// reagents to its sale, from the ledger (collector/ledger.mjs: AH buys and sales from the mailbox log; crafts, auction
// posts and vendor purchases from BavvbScan's crafting book, addon/BavvbScan/Book.lua).
// Rules agreed with Josh:
// - Costs first-in first-out, one queue per item and faction: every character on both accounts pooled.
// - The queues start when the crafting book started (`start`, its first record). Stock held then = the holdings log
//   (TSM's counts, collector/holdings.mjs): each account's last reading before the start, moved on to the start through
//   the ledger. Those units are priced at the AH price at the start (cheapest 15%, that faction's house; Josh,
//   2026-12-05: stock bought earlier is an investment, its gain or loss isn't crafting profit); with no AH price, at
//   the latest purchases in the ledger that cover them; beyond those, at market when used.
// - Anything used with no lot in the queue (farmed, traded, guild bank) is valued at market on the day it is used:
//   the hourly price (cheapest 15%) on that faction's house at that time. No price = unknown cost (counted, shown).
// - A product sale is costed from the product's own queue. Units that weren't made under recording (older stock)
//   are counted apart and left out of profit.
// - Deposits per item: paid on posts minus returned with sales (listings still up count as paid until they sell).
// - "Same reagents that day": the product's recipe (its latest recorded craft) at the reagents' prices at the sale's
//   time, for comparing with what the units actually cost. Vendor reagents at the last price paid at a vendor.
// - Reposts per sale (Josh, 2026-12-05: how many times an item has to be posted again before it sells): units of the
//   product cancelled or expired since the start ÷ units sold since the start (older stock included on both sides: a
//   property of the item's market). Cancels and expiries from TSM's own records (csvCancelled / csvExpired, realm
//   "Normal"; tsmReturns below), which TSM writes on /reload or logout like BavvbScan.
// - Period (Josh, 2026-12-05: totals since the start go stale as prices move): sales, posts' deposits, cancels and
//   expiries count only from `from` (default: last 7 days on the page); FIFO still runs over everything since the start,
//   so a sale in the period is costed from the batch it came from. Current stock and the "now" figures ignore it.
// - Per unit (Josh, 2026-12-05: is the craft itself profitable?): Revenue = received ÷ crafted units sold, Cost = their
//   FIFO cost ÷ the same, Deposits = deposits lost ÷ all units sold (older stock too: it was posted alongside), Profit =
//   Revenue - Cost - Deposits.
// - "Cost each now" / "Margin now" (Josh, 2026-12-05): the same recipe at the latest prices (`now`), and the product's
//   latest AH price after the AH cut minus that cost minus the period's Deposits each (reposting friction). Beside FIFO, never instead of it.
import fs from 'node:fs';
import path from 'node:path';
import { readHoldingsLog } from '../collector/holdings.mjs';

export const HOUSE_OF = { Alliance: 111, Horde: 114 };
export const AH_CUT = 0.05;
const BOOK = new Set(['craft', 'post', 'vendor']);

/** Lots of one item: [{ units, unit (copper each, or null = value at market when used), src }]. */
function takeFrom(lots, n, valueAt) {
  const r = { cost: 0, unknown: 0, market: 0, marketCost: 0, crafted: 0, craftedCost: 0, other: 0 };
  const use = (k, unit, src) => {
    if (unit == null) { unit = valueAt(); if (unit != null) { r.market += k; r.marketCost += k * unit; } }
    if (unit == null) r.unknown += k; else r.cost += k * unit;
    if (src === 'craft') { r.crafted += k; r.craftedCost += k * (unit ?? 0); } else r.other += k;
  };
  while (n > 1e-9 && lots.length) {
    const lot = lots[0];
    const k = Math.min(n, lot.units);
    use(k, lot.unit, lot.src);
    lot.units -= k;
    n -= k;
    if (lot.units <= 1e-9) lots.shift();
  }
  if (n > 1e-9) use(n, null, 'none'); // nothing left in the queue: valued at market (or unknown)
  return r;
}

/**
 * entries: ledger lines (any faction); opening: Map(itemID -> units held at `start` on this faction) with `boughtBefore`
 * = this faction's ok purchases before start; priceAt(id, t) -> copper or null; now (Unix s).
 * Returns { start, products: [...], counts }.
 */
export function craftingBook({ entries, faction, start, opening = new Map(), boughtBefore = [], returns = [], priceAt, now, from = start }) {
  const queues = new Map();
  const q = (id) => { if (!queues.has(id)) queues.set(id, []); return queues.get(id); };
  // opening stock: the newest purchases cover the units held; the rest is valued at market when used
  const buys = new Map();
  for (const b of boughtBefore) {
    if (!b.itemID || !(b.count > 0)) continue;
    if (!buys.has(b.itemID)) buys.set(b.itemID, []);
    buys.get(b.itemID).push(b);
  }
  for (const [id, held] of opening) {
    const atStart = priceAt(id, start);
    if (atStart != null) { queues.set(id, [{ units: held, unit: atStart, src: 'opening' }]); continue; }
    let left = held;
    const lots = [];
    for (const b of (buys.get(id) ?? []).sort((x, y) => y.t - x.t)) {
      if (left <= 0) break;
      const k = Math.min(left, b.count);
      lots.unshift({ units: k, unit: b.price / b.count, src: 'bought' });
      left -= k;
    }
    if (left > 0) lots.unshift({ units: left, unit: null, src: 'held' });
    queues.set(id, lots);
  }

  const lastVendor = new Map();
  const recipeOf = new Map(); // product -> { reagents, made } (latest craft)
  // one unit of the product from its recipe at the prices at time t (vendor reagents at the last vendor price); null if
  // any reagent has no price
  const recipeCost = (rec, t) => {
    if (!rec) return null;
    let sum = 0;
    for (const [id, n] of rec.reagents) {
      const u = lastVendor.get(id) ?? priceAt(id, t);
      if (u == null) return null;
      sum += n * u;
    }
    return sum / rec.made;
  };
  const products = new Map();
  const product = (id, name) => {
    if (!products.has(id)) products.set(id, { itemID: id, name: name ?? null, profession: null, crafts: 0, made: 0, craftCost: 0,
      craftMarket: 0, craftUnknown: 0, sold: 0, older: 0, cancelled: 0, expired: 0, received: 0, cost: 0, deposits: 0, returned: 0, sales: [] });
    return products.get(id);
  };
  const counts = { crafts: 0, sales: 0, posts: 0, vendor: 0, buys: 0, unknownUnits: 0 };
  const lines = entries.filter((e) => e.faction === faction && (e.t ?? 0) >= start).sort((a, b) => a.t - b.t);
  // a product is anything crafted (so its sales and posts are tracked even before its first craft in the window)
  for (const e of lines) if (e.kind === 'craft' && e.product) product(e.product, null);

  for (const e of lines) {
    const t = e.t;
    if (e.kind === 'buy' && e.status === 'ok' && e.itemID && e.count > 0) {
      q(e.itemID).push({ units: e.count, unit: e.price / e.count, src: 'bought' });
      counts.buys++;
    } else if (e.kind === 'vendor' && e.itemID && e.count > 0) {
      q(e.itemID).push({ units: e.count, unit: e.price / e.count, src: 'vendor' });
      lastVendor.set(e.itemID, e.price / e.count);
      counts.vendor++;
    } else if (e.kind === 'spent' && e.itemID && e.count > 0) {
      takeFrom(q(e.itemID), e.count, () => null); // handed to a merchant as a price (2026-12-23): only the queue moves
    } else if (e.kind === 'craft' && e.product && e.made > 0) {
      // BavvbScan 2.4 read units made from the bags; posting the product mid-batch gave impossible shares (0.1 a craft,
      // 2026-12-05). Every recipe makes at least 1 (fixed in the addon 2.5).
      const made = Math.max(1, e.made);
      let cost = 0, market = 0, unknown = 0;
      for (const [id, n] of e.reagents ?? []) {
        const r = takeFrom(q(id), n, () => priceAt(id, t));
        cost += r.cost; unknown += r.unknown; market += r.marketCost;
      }
      const p = product(e.product, null);
      p.profession = e.profession ?? p.profession;
      p.recipeName = e.name ?? p.recipeName;
      p.crafts++; p.made += made; p.craftCost += cost; p.craftMarket += market; if (unknown) p.craftUnknown++;
      counts.unknownUnits += unknown;
      q(e.product).push({ units: made, unit: cost / made, src: 'craft' }); // an unknown reagent counts 0 (flagged)
      recipeOf.set(e.product, { reagents: e.reagents ?? [], made });
      counts.crafts++;
    } else if (e.kind === 'post' && e.status === 'ok' && e.itemID && products.has(e.itemID)) {
      if (t >= from) products.get(e.itemID).deposits += e.deposit ?? 0;
      counts.posts++;
    } else if (e.kind === 'sale' && e.status === 'ok' && e.itemID && e.count > 0) {
      const lots = q(e.itemID);
      const r = takeFrom(lots, e.count, () => priceAt(e.itemID, t));
      if (!products.has(e.itemID) || t < from) continue; // a reagent sold raw, or a sale before the period: only the queue moves
      const p = products.get(e.itemID);
      p.returned += e.deposit ?? 0;
      counts.sales++;
      const tracked = r.crafted;
      p.older += r.other;
      if (tracked <= 0) continue;
      const share = tracked / e.count;
      const received = (e.received ?? 0) * share;
      const craftedCost = r.craftedCost;
      const rec = recipeOf.get(e.itemID);
      const each = recipeCost(rec, t);
      const sameDay = each == null ? null : each * tracked;
      p.sold += tracked; p.received += received; p.cost += craftedCost;
      p.sales.push({ t, units: tracked, received, cost: craftedCost, profit: received - craftedCost, sameDay, char: e.char });
    }
  }
  const out = [];
  for (const p of products.values()) {
    p.costNow = recipeCost(recipeOf.get(p.itemID), now);
    const sellNow = priceAt(p.itemID, now);
    const lots = queues.get(p.itemID) ?? [];
    const held = lots.filter((l) => l.src === 'craft');
    p.held = held.reduce((s, l) => s + l.units, 0);
    p.heldCost = held.reduce((s, l) => s + l.units * (l.unit ?? 0), 0);
    const nowPrice = priceAt(p.itemID, now);
    p.heldWorth = nowPrice == null ? null : p.held * nowPrice * (1 - AH_CUT); // after the cut, like Received (Josh, 2026-12-05)
    p.depositsNet = p.deposits - p.returned;
    for (const x of returns) {
      if (x.itemID !== p.itemID || x.faction !== faction || !(x.t >= Math.max(start, from))) continue;
      if (x.kind === 'cancel') p.cancelled += x.count; else if (x.kind === 'expired') p.expired += x.count;
    }
    const soldAll = p.sold + p.older;
    p.repostsPerSale = soldAll > 0 ? (p.cancelled + p.expired) / soldAll : null;
    p.revenueEach = p.sold > 0 ? p.received / p.sold : null;
    p.costEach = p.sold > 0 ? p.cost / p.sold : null;
    p.depositsEach = soldAll > 0 ? p.depositsNet / soldAll : null;
    p.profitEach = p.sold > 0 ? p.revenueEach - p.costEach - p.depositsEach : null;
    p.profit = p.sold > 0 ? p.profitEach * p.sold : 0 - p.depositsNet; // the period's total for the crafted units sold
    // like for like with Profit each (Josh, 2026-12-05): the period's deposits per unit sold (reposting friction) come
    // off too; with no sales in the period there is no friction figure and it counts 0 (frictionKnown false)
    p.frictionKnown = p.depositsEach != null;
    p.marginNow = p.costNow == null || sellNow == null ? null : sellNow * (1 - AH_CUT) - p.costNow - (p.depositsEach ?? 0);
    p.sales.sort((a, b) => b.t - a.t);
    out.push(p);
  }
  out.sort((a, b) => b.profit - a.profit || b.made - a.made);
  return { start, from, products: out, counts };
}

/** Units per itemID on one faction at `start`: each account's last holdings reading before start, moved on to start
 *  through that account's ledger buys (+) and sales (-) in between. */
export function openingStock(readings, ledger, faction, start) {
  const last = new Map();
  for (const r of readings) if (r.t <= start && (!last.has(r.account) || last.get(r.account).t < r.t)) last.set(r.account, r);
  const out = new Map();
  const add = (id, n) => out.set(id, (out.get(id) ?? 0) + n);
  for (const r of last.values()) {
    for (const [k, places] of Object.entries(r.items ?? {})) {
      const [f, id] = k.split(':');
      if (f !== faction || !/^\d+$/.test(id)) continue;
      add(Number(id), Object.values(places).reduce((s, x) => s + (Number(x) || 0), 0));
    }
    for (const e of ledger) {
      if (e.account !== r.account || e.faction !== faction || !e.itemID || !(e.t > r.t && e.t < start)) continue;
      if (e.kind === 'buy' && e.status === 'ok') add(Number(e.itemID), e.count);
      else if (e.kind === 'sale' && e.status === 'ok') add(Number(e.itemID), -e.count);
    }
  }
  for (const [id, n] of out) if (n <= 0) out.delete(id);
  return out;
}

// ---- files ----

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

/** Reader for the server: ledger + holdings log + market.db prices -> craftingBook per faction. */
/** TSM's cancel and expiry records (every account's TradeSkillMasterDB, one realm) -> [{ kind: 'cancel' | 'expired',
 *  itemID, count, t, char, faction }]. The faction comes from TSM's own per-character keys ("s@Name - Faction - Realm@..."). */
export function tsmReturns(dbs, realm = 'Normal') {
  const out = [];
  for (const db of dbs) {
    const factionOf = new Map();
    for (const k of Object.keys(db)) {
      const m = /^s@(.+) - (Alliance|Horde) - (.+?)@/.exec(k);
      if (m && m[3] === realm) factionOf.set(Buffer.from(m[1], 'latin1').toString('utf8'), m[2]);
    }
    for (const [kind, field] of [['cancel', 'csvCancelled'], ['expired', 'csvExpired']]) {
      const csv = db[`r@${realm}@internalData@${field}`];
      if (typeof csv !== 'string') continue;
      const [head, ...lines] = csv.split(/\r?\n/);
      const cols = head.split(',');
      const at = (name) => cols.indexOf(name);
      const [iItem, iQty, iPlayer, iTime] = [at('itemString'), at('quantity'), at('player'), at('time')];
      for (const line of lines) {
        const f = line.split(',');
        const id = /^i:(\d+)/.exec(f[iItem] ?? '')?.[1];
        const count = Number(f[iQty]), t = Number(f[iTime]);
        if (!id || !(count > 0) || !(t > 0)) continue;
        const char = Buffer.from(f[iPlayer] ?? '', 'latin1').toString('utf8');
        out.push({ kind, itemID: Number(id), count, t, char, faction: factionOf.get(char) ?? null });
      }
    }
  }
  return out;
}

export function craftingReader({ ledgerDir, logDir, getDb, getTsmDbs = () => [] }) {
  return (faction = 'Alliance', days = null) => {
    if (!HOUSE_OF[faction]) throw new Error(`unknown faction ${faction}`);
    const ledger = readJsonl(ledgerDir);
    const bookLines = ledger.filter((e) => BOOK.has(e.kind));
    if (!bookLines.length) return { start: null, products: [], counts: {}, faction };
    const start = Math.min(...bookLines.map((e) => e.t));
    const db = getDb();
    const house = HOUSE_OF[faction];
    const qp = db.prepare('SELECT cheapest15 c FROM prices WHERE item = ? AND house = ? AND t <= ? AND t > ? AND cheapest15 > 0 ORDER BY t DESC LIMIT 1');
    const cache = new Map();
    const priceAt = (id, t) => {
      const k = `${id}|${Math.floor(t / 3600)}`;
      if (!cache.has(k)) cache.set(k, qp.get(id, house, t, t - 3 * 86400)?.c ?? null);
      return cache.get(k);
    };
    const readings = readHoldingsLog(logDir);
    const opening = openingStock(readings, ledger, faction, start);
    const boughtBefore = ledger.filter((e) => e.kind === 'buy' && e.status === 'ok' && e.faction === faction && e.t < start)
      .map((e) => ({ itemID: Number(e.itemID), count: e.count, price: e.price, t: e.t }));
    const now = Math.floor(Date.now() / 1000);
    const from = days > 0 ? Math.max(start, now - days * 86400) : start;
    const res = craftingBook({ entries: ledger, faction, start, opening: new Map([...opening].map(([k, v]) => [Number(k), v])), boughtBefore, returns: tsmReturns(getTsmDbs()), priceAt, now, from });
    const latestLedger = Math.max(...ledger.map((e) => e.t ?? e.t1 ?? 0));
    const lastReading = readings.filter((r) => r.t <= start).at(-1)?.t ?? null;
    return { ...res, faction, latestLedger, openingAt: lastReading };
  };
}
