// Malleable check (Josh, 2026-12-27; called "crafted check" until 2027-01-01): price, sales and cost of the Leatherworking epic pants and shoulders that need
// Malleable Essence of Nature. Alliance house 111. Read only, apart from its own reports in data/private/crafted-check/.
//  - Lowest = cheapest listing in the newest hourly snapshot; day ago = the snapshot nearest 24 h earlier (within 3 h);
//    7-day = median of the hourly lowest prices over the last 7 days (hours with none listed left out).
//  - Sales per day: TSM (TSM users, all US realms), Est. (our estimate for house 111, 7 days), You (ledger, Alliance,
//    by sale time, 7 days / 7). Your avg = your average sale price before the cut.
//  - Cost = reagents at today's cheapest-15% prices, all bought. Profit = lowest price less the 5% cut, less that cost.
// Run: node --disable-warning=ExperimentalWarning tools/crafted_check.mjs [--no-save]
import fs from 'node:fs';
import path from 'node:path';
import { fileURLToPath } from 'node:url';
import { DatabaseSync } from 'node:sqlite';

const DATA = process.env.FOREVER_DATA_ROOT || 'F:/ForeverAuctionData';
const ROOT = path.resolve(path.dirname(fileURLToPath(import.meta.url)), '..');
const HOUSE = 111, FACTION = 'Alliance', ESSENCE = 274030, CUT = 0.05, DAY = 86400;
const SLOTS = { 7: 'Pants', 3: 'Shoulders' };
const json = (f) => JSON.parse(fs.readFileSync(f, 'utf8'));
const warnings = [];

// recipes: Wowhead's, replaced by the game's own version where BavvbScan found a difference (recipe-game.json)
const game = json(path.join(ROOT, 'app/public/game-data.json'));
const fromGame = json(path.join(DATA, 'recipe-game.json')).recipes;
const pagesDir = path.join(ROOT, 'data/private/pages');
const page = fs.readdirSync(pagesDir).filter((f) => /^leatherworking.*\.html$/i.test(f)).map((f) => fs.readFileSync(path.join(pagesDir, f), 'utf8')).join('\n');
const slotOf = (id) => { const i = page.indexOf(`"${id}":{"name_enus"`); return i < 0 ? null : Number(page.slice(i, i + 1500).match(/"slotbak":(\d+)/)?.[1]) || null; };
const recipes = [];
for (const r of game.recipes) {
  if (r.profession !== 'Leatherworking' || !r.product) continue;
  const g = fromGame[r.id];
  const reagents = g ? g.reagents.map(([item, qty]) => ({ item, qty })) : r.reagents;
  if (!reagents.some((x) => x.item === ESSENCE)) continue;
  const slot = slotOf(r.product);
  if (slot == null) warnings.push(`No slot found for ${r.name}: left out`);
  if (SLOTS[slot]) recipes.push({ id: r.product, name: game.items[r.product].name, group: SLOTS[slot], reagents });
}

const db = new DatabaseSync(path.join(DATA, 'market.db'), { readOnly: true });
const now = db.prepare('SELECT MAX(t) t FROM snapshot_houses WHERE house = ?').get(HOUSE).t;
const history = db.prepare('SELECT t, lowest, cheapest15, listings, units FROM prices WHERE item = ? AND house = ? AND t >= ? ORDER BY t');
const last = db.prepare('SELECT t, lowest FROM prices WHERE item = ? AND house = ? ORDER BY t DESC LIMIT 1');
const median = (a) => { if (!a.length) return null; const s = [...a].sort((x, y) => x - y), m = s.length >> 1; return s.length % 2 ? s[m] : (s[m - 1] + s[m]) / 2; };
const dayAgoT = db.prepare('SELECT t FROM snapshot_houses WHERE house = ? AND ABS(t - ?) <= 10800 ORDER BY ABS(t - ?) LIMIT 1').get(HOUSE, now - DAY, now - DAY)?.t;
const look = (id, field = 'lowest') => {
  const h = history.all(id, HOUSE, now - 7 * DAY);
  const cur = h.find((x) => x.t === now);
  return { now: cur?.[field] ?? null, listed: cur?.listings ?? 0, units: cur?.units ?? 0, dayAgo: h.find((x) => x.t === dayAgoT)?.[field] ?? null,
    week: median(h.map((x) => x[field])), last: last.get(id, HOUSE) ?? null };
};

const sales = json(path.join(DATA, 'sales.json'));
const ledger = fs.readdirSync(path.join(DATA, 'ledger')).filter((f) => /^\d{4}-\d{2}\.jsonl$/.test(f)).sort().slice(-2)
  .flatMap((f) => fs.readFileSync(path.join(DATA, 'ledger', f), 'utf8').split('\n').filter((l) => l.trim()).map((l) => JSON.parse(l)));
const wall = Math.floor(Date.now() / 1000);
const saleTime = (e) => (e.mailDaysLeft != null ? e.t - (30 - e.mailDaysLeft) * DAY : e.t);
const ledgerTo = ledger.reduce((m, e) => Math.max(m, e.t ?? e.t1 ?? 0), 0);

const materials = [...new Set(recipes.flatMap((r) => r.reagents.map((x) => x.item)))].map((id) => ({ id, name: game.items[id].name, ...look(id, 'cheapest15') }));
const mat = new Map(materials.map((m) => [m.id, m]));
const rows = recipes.map((r) => {
  const p = look(r.id);
  const mine = ledger.filter((e) => e.kind === 'sale' && e.itemID === r.id && e.faction === FACTION && saleTime(e) >= wall - 7 * DAY);
  const n = mine.reduce((s, e) => s + e.count, 0);
  const cost = r.reagents.every((x) => mat.get(x.item).now != null) ? r.reagents.reduce((s, x) => s + x.qty * mat.get(x.item).now, 0) : null;
  return { ...r, ...p, cost, profit: p.now != null && cost != null ? p.now * (1 - CUT) - cost : null,
    tsm: sales.tsm?.items?.[r.id] ?? null, est: sales.houses[HOUSE].items[r.id] ?? null,
    sold: n, avg: n ? mine.reduce((s, e) => s + e.price, 0) / n : null };
});

const g = (v) => (v == null ? '-' : `${Math.round(v / 10000)}g`);
const gs = (v) => (v == null ? '-' : `${(v / 10000).toFixed(2)}g`);
const f2 = (v) => (v == null ? '-' : v.toFixed(2));
const when = (t) => new Date(t * 1000).toLocaleString('en-US', { timeZone: 'America/Los_Angeles', month: 'short', day: 'numeric', hour: 'numeric', minute: '2-digit' });
const age = (t) => `${((wall - t) / 3600).toFixed(1)} h old`;
const table = (head, body) => {
  const w = head.map((h, i) => Math.max(h.length, ...body.map((b) => String(b[i]).length)));
  return [head, ...body].map((r) => r.map((c, i) => (i ? String(c).padStart(w[i]) : String(c).padEnd(w[i]))).join('  '));
};

const out = [`MALLEABLE CHECK  Leatherworking pants and shoulders with Malleable Essence of Nature, Alliance`,
  `Prices ${when(now)} PT (${age(now)}); sale estimate ${when(Date.parse(sales.at) / 1000)}; TSM ${when(sales.tsm.downloadTime)}; your records to ${when(ledgerTo)} (${age(ledgerTo)})`];
if (wall - now > 3 * 3600) warnings.push('Prices are over 3 hours old');
if (dayAgoT == null) warnings.push('No snapshot near 24 h ago');
const dir = path.join(ROOT, 'data/private/crafted-check');
const prevFile = fs.existsSync(dir) ? fs.readdirSync(dir).filter((f) => f.endsWith('.json')).sort().at(-1) : null;
const prev = prevFile ? json(path.join(dir, prevFile)) : null;
for (const group of Object.values(SLOTS)) {
  const list = rows.filter((r) => r.group === group).sort((a, b) => (b.tsm ?? -1) - (a.tsm ?? -1) || (b.est ?? -1) - (a.est ?? -1) || a.name.localeCompare(b.name));
  out.push('', group.toUpperCase(), ...table(['Item', 'Lowest', 'Day ago', '7-day', 'Listed', 'Cost', 'Profit', 'TSM/day', 'Est/day', 'You/day', 'Your avg', 'Last seen'],
    list.map((r) => [r.name, g(r.now), g(r.dayAgo), g(r.week), r.listed, g(r.cost), g(r.profit), f2(r.tsm), f2(r.est), r.sold ? f2(r.sold / 7) : '-', g(r.avg),
      r.now != null ? 'now' : r.last ? `${g(r.last.lowest)} ${when(r.last.t)}` : 'never'])));
}
out.push('', 'MATERIALS (cheapest 15%)', ...table(['Item', 'Now', 'Day ago', '7-day', 'Units'], materials.map((m) => [m.name, gs(m.now), gs(m.dayAgo), gs(m.week), m.units])));
if (prev) {
  const old = new Map(prev.rows.map((r) => [r.id, r]));
  const ch = rows.filter((r) => old.has(r.id) && (old.get(r.id).now !== r.now || old.get(r.id).listed !== r.listed));
  out.push('', `SINCE THE LAST CHECK (prices of ${when(prev.now)})`, ...(ch.length ? table(['Item', 'Lowest then', 'Now', 'Listed then', 'Now'], ch.map((r) => [r.name, g(old.get(r.id).now), g(r.now), old.get(r.id).listed, r.listed])) : ['No change']));
} else out.push('', 'First saved check: nothing to compare with yet.');
if (warnings.length) out.push('', ...warnings.map((x) => `WARNING: ${x}`));
console.log(out.join('\n'));
if (!process.argv.includes('--no-save') && prev?.now !== now) {
  fs.mkdirSync(dir, { recursive: true });
  const stamp = new Date(now * 1000).toISOString().slice(0, 16).replace(/[-:]/g, '').replace('T', '_');
  fs.writeFileSync(path.join(dir, `${stamp}.json`), JSON.stringify({ now, rows, materials }));
  fs.writeFileSync(path.join(dir, `${stamp}.txt`), out.join('\n') + '\n');
}
