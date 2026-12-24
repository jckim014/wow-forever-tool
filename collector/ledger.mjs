// Mail ledger: a permanent copy of BavvbScan's mailbox log (every auction sale and purchase, on every character), for
// bookkeeping and looking back (Josh, 2026-11-16). The addon keeps only 60 days (KEEP_DAYS in Sales.lua) and WoW can
// only write SavedVariables, so the hourly sync copies new records from every account's BavvbScan.lua into
// <data root>\ledger\YYYY-MM.jsonl (local month of the record's time; one JSON object per line; lines are only ever
// added). The SavedVariables files are only read.
//
// Each line is an addon record or visit as saved (see the top of addon/BavvbScan/Sales.lua), plus:
//   kind: "sale" | "buy" | "visit", account: the WoW account folder, itemID: for sales, looked up by name in items.json
//   when exactly one item has that name (purchases carry it from the addon).
// A line is identified by account + id; one already in its month file is never written again.
import fs from 'node:fs';
import path from 'node:path';
import { recipeGameFrom, updateRecipeGame } from './recipeGame.mjs';

// ---- a small reader for WoW SavedVariables (Lua tables of strings, numbers, booleans) ----

/** Lua source -> { name: value } for its top-level assignments. Tables become arrays when their keys are 1..n. */
export function parseSavedVariables(text) {
  let i = 0;
  const n = text.length;
  const fail = (msg) => { throw new Error(`SavedVariables: ${msg} at offset ${i}`); };
  function ws() {
    for (;;) {
      while (i < n && /\s/.test(text[i])) i++;
      if (text.startsWith('--', i)) { while (i < n && text[i] !== '\n') i++; } else return;
    }
  }
  function str() {
    const q = text[i++];
    let out = '';
    while (i < n && text[i] !== q) {
      let c = text[i++];
      if (c === '\\') {
        c = text[i++];
        if (c === 'n') out += '\n';
        else if (c === 't') out += '\t';
        else if (c === 'r') out += '\r';
        else if (c === '\n') out += '\n';
        else if (/\d/.test(c)) {
          let d = c;
          while (d.length < 3 && /\d/.test(text[i])) d += text[i++];
          out += String.fromCharCode(Number(d));
        } else out += c;
      } else out += c;
    }
    if (i >= n) fail('unterminated string');
    i++;
    return out;
  }
  function value() {
    ws();
    const c = text[i];
    if (c === '{') return table();
    if (c === '"' || c === "'") return str();
    const m = /^(-?(?:0x[0-9a-fA-F]+|\d+(?:\.\d*)?(?:[eE][-+]?\d+)?|\.\d+)|true|false|nil|-?inf|-?nan)/.exec(text.slice(i, i + 40));
    if (!m) fail(`unexpected ${JSON.stringify(text.slice(i, i + 20))}`);
    i += m[0].length;
    if (m[0] === 'true') return true;
    if (m[0] === 'false') return false;
    if (m[0] === 'nil') return null;
    return Number(m[0].replace(/inf$/, 'Infinity'));
  }
  function table() {
    i++; // {
    const obj = {};
    let pos = 1;
    for (;;) {
      ws();
      if (text[i] === '}') { i++; break; }
      let key;
      if (text[i] === '[') {
        i++;
        key = value();
        ws();
        if (text[i] !== ']') fail('expected ]');
        i++;
        ws();
        if (text[i] !== '=') fail('expected =');
        i++;
      } else {
        const m = /^[A-Za-z_]\w*\s*=(?!=)/.exec(text.slice(i, i + 200));
        if (m) { key = m[0].replace(/\s*=$/, ''); i += m[0].length; } else key = pos++;
      }
      obj[key] = value();
      ws();
      if (text[i] === ',' || text[i] === ';') i++;
    }
    const keys = Object.keys(obj);
    if (keys.length && keys.every((k, j) => k === String(j + 1))) return keys.map((k) => obj[k]);
    return keys.length ? obj : [];
  }
  const out = {};
  for (;;) {
    ws();
    if (i >= n) break;
    const m = /^([A-Za-z_]\w*)\s*=/.exec(text.slice(i, i + 200));
    if (!m) fail('expected an assignment');
    i += m[0].length;
    out[m[1]] = value();
  }
  return out;
}

// ---- pure parts ----

/** The sales log and the crafting book in one parsed BavvbScan.lua -> ledger entries (without itemID lookups). */
export function entriesFrom(saved, account) {
  const list = (x) => (Array.isArray(x) ? x : x && typeof x === 'object' ? Object.values(x) : []);
  const out = [];
  // crafting book (addon/BavvbScan/Book.lua, 2026-12-05): kind craft / post / vendor as recorded
  const b = saved?.BavvbScanDB?.book;
  if (b && typeof b === 'object') {
    if (b.format !== 'bavvbbook' || b.version !== 1) throw new Error(`${account}: crafting book format ${b.format} v${b.version}, expected bavvbbook v1`);
    for (const r of list(b.records)) {
      if (!r || !r.id || typeof r.t !== 'number' || !BOOK_KINDS.has(r.kind)) continue;
      out.push({ ...r, reagents: list(r.reagents).map((g) => list(g)), account });
    }
  }
  const s = saved?.BavvbScanDB?.sales;
  if (!s || typeof s !== 'object') return out;
  if (s.format !== 'bavvbsales' || s.version !== 1) throw new Error(`${account}: sales log format ${s.format} v${s.version}, expected bavvbsales v1`);
  for (const r of list(s.records)) {
    if (!r || !r.id || typeof r.t !== 'number') continue;
    out.push({ ...r, kind: r.kind === 'buy' ? 'buy' : 'sale', account });
  }
  for (const v of list(s.visits)) {
    if (!v || !v.id || typeof v.t0 !== 'number') continue;
    out.push({ ...v, kind: 'visit', account });
  }
  return out;
}

export const BOOK_KINDS = new Set(['craft', 'post', 'vendor', 'spent', 'listed']);

/** The recipe check's log (addon/BavvbScan/RecipeCheck.lua, 2026-12-08): recipes the game says differ from the app. */
export function recipeChangesFrom(saved, account) {
  const list = (x) => (Array.isArray(x) ? x : x && typeof x === 'object' ? Object.values(x) : []);
  return list(saved?.BavvbScanDB?.recipeCheck?.log)
    .filter((r) => r && r.id && typeof r.t === 'number')
    .map((r) => ({ ...r, lines: list(r.lines), account }));
}

/** Appends recipe-check records not yet in `file` (JSON lines, one per change or fix; identified by account + id). */
export function appendRecipeChanges(file, records) {
  const old = fs.existsSync(file) ? fs.readFileSync(file, 'utf8') : '';
  const have = keysIn(old);
  const fresh = records.filter((e) => !have.has(entryKey(e)) && (have.add(entryKey(e)), true)).sort((a, b) => a.t - b.t);
  if (!fresh.length) return 0;
  fs.mkdirSync(path.dirname(file), { recursive: true });
  const lead = old && !old.endsWith('\n') ? '\n' : '';
  fs.appendFileSync(file, lead + fresh.map((e) => JSON.stringify(e)).join('\n') + '\n');
  return fresh.length;
}

export const entryTime = (e) => (e.kind === 'visit' ? e.t0 : e.t);
export const entryKey = (e) => `${e.account}|${e.id}`;

/** Local calendar month of a Unix time, "YYYY-MM". */
export function monthOf(t) {
  const d = new Date(t * 1000);
  return `${d.getFullYear()}-${String(d.getMonth() + 1).padStart(2, '0')}`;
}

/** items.json ({ id: { name } }) -> name (lower case) -> id, only for names that belong to exactly one item. */
export function uniqueNames(items) {
  const m = new Map();
  for (const [id, x] of Object.entries(items || {})) {
    if (!x?.name) continue;
    const k = x.name.toLowerCase();
    m.set(k, m.has(k) ? null : Number(id));
  }
  return m;
}

/** Keys already in a month file's text (a broken line, e.g. from a crash mid-write, is skipped). */
export function keysIn(text) {
  const keys = new Set();
  for (const line of text.split('\n')) {
    if (!line.trim()) continue;
    try { keys.add(entryKey(JSON.parse(line))); } catch { /* broken line */ }
  }
  return keys;
}

// ---- files ----

const README = `Mail ledger: every auction sale and purchase collected from a mailbox, on every character, as recorded by the
BavvbScan addon (addon/BavvbScan/Sales.lua in the wow-forever-tool repo) and copied here by the hourly auction sync
(collector/ledger.mjs). Started 2026-11-16.

One file per month (local time of the entry), one JSON object per line, lines only ever added.
kind "sale": an auction sold. t = when its gold reached the character (Unix seconds); item, count; price = sale price of
  the whole stack; cut = AH cut; deposit = listing deposit returned; money = gold in the mail; received = money - deposit
  (= price - cut); status "ok" (gold seen) or "nogold"; mailDaysLeft = days the mail had left (sale mails last 30 days,
  so the sale was about 30 - mailDaysLeft days before t).
kind "buy": an auction won. t = when its items reached the bags; item, itemID, count, price = paid for those units;
  status "ok" or "noitem"; mailCount / mailPrice = the whole won mail (one mail can be emptied over several visits).
kind "visit": one mailbox opening: t0 / t1, goldIn, sales, received, buys, spent and checks.
Since 2026-12-05 also the crafting book (addon/BavvbScan/Book.lua), on every character with BavvbScan enabled:
kind "craft": t = finished; recipe (spell ID), name, profession, product (item ID), made (units: from the bags when
  madeSrc "bags", else the recipe's amount, madeSrc "recipe"), reagents = [[itemID, units], ...] used by this craft.
  From 2.6 (2026-12-06) also cost = that craft's cost in copper as /bsf showed it then (none when unpriced).
kind "post": an auction posted (any addon or Blizzard's window); itemID, item, count, unit (price per unit, or per
  item for gear), duration (1/2/3), deposit (the game's figure), status "ok" (auction created) or "unconfirmed".
  Deposits come back with a sale (the sale's deposit field), so lost deposits = posted - returned.
kind "vendor": a merchant purchase; itemID, item, count (units that reached the bags), unit, price (paid).
kind "spent" (2026-12-23): items handed to a merchant as a price; itemID, item, count, on / onName = what was bought.
kind "listed" (2026-12-14): one character's active auctions while at the AH; items = "itemID:units,..." ("" = none);
written when the list changes (at most every 2 minutes) and every 2 minutes while the AH stays open.
All entries: char (first word of the name), full (name as shown), guid, faction, realm, account (WoW account folder).
Money is in copper (1g = 10000). Buyer and seller names are never recorded.
`;

/**
 * Copies new entries from every account's BavvbScan.lua under wtfAccountDir into ledgerDir. Returns
 * { added, accounts, files, entries } (files: months written; entries: everything read, for SharedCrafts.lua). Throws on an unreadable file or a write failure.
 */
export function updateLedger({ wtfAccountDir, ledgerDir, itemsFile, recipeChangesFile, recipeGameFile }) {
  const accounts = fs.readdirSync(wtfAccountDir, { withFileTypes: true }).filter((d) => d.isDirectory()).map((d) => d.name);
  const all = [];
  const changes = [];
  const gameRecipes = {};
  let read = 0;
  for (const a of accounts) {
    const f = path.join(wtfAccountDir, a, 'SavedVariables', 'BavvbScan.lua');
    if (!fs.existsSync(f)) continue;
    read++;
    let saved;
    try { saved = parseSavedVariables(fs.readFileSync(f, 'latin1').toString()); } catch (e) { throw new Error(`${a}: ${e.message}`); }
    all.push(...entriesFrom(saved, a));
    changes.push(...recipeChangesFrom(saved, a));
    for (const [id, r] of Object.entries(recipeGameFrom(saved, a))) if (!gameRecipes[id] || gameRecipes[id].t < r.t) gameRecipes[id] = r;
  }
  const utf8 = (x) => (typeof x === 'string' ? Buffer.from(x, 'latin1').toString('utf8') : x);
  for (const e of changes) {
    for (const k of ['name', 'profession', 'char']) e[k] = utf8(e[k]);
    e.lines = e.lines.map(utf8);
  }
  const recipeChanges = recipeChangesFile ? appendRecipeChanges(recipeChangesFile, changes) : 0;
  for (const r of Object.values(gameRecipes)) {
    for (const k of ['name', 'profession', 'char']) r[k] = utf8(r[k]);
    r.reagents = r.reagents.map((x) => (x.length > 2 ? [x[0], x[1], utf8(x[2])] : x));
  }
  const recipeGame = recipeGameFile ? updateRecipeGame(recipeGameFile, gameRecipes) : 0;
  // latin1 kept every byte; item names are UTF-8 in the file: decode them back.
  for (const e of all) for (const k of ['item', 'char', 'full', 'realm']) {
    if (typeof e[k] === 'string') e[k] = Buffer.from(e[k], 'latin1').toString('utf8');
  }
  if (!all.length) return { added: 0, accounts: read, files: [], entries: all, recipeChanges, recipeGame };
  let names = null;
  const byMonth = new Map();
  for (const e of all) {
    const m = monthOf(entryTime(e));
    if (!byMonth.has(m)) byMonth.set(m, []);
    byMonth.get(m).push(e);
  }
  fs.mkdirSync(ledgerDir, { recursive: true });
  const readme = path.join(ledgerDir, 'README.txt');
  if (!fs.existsSync(readme)) fs.writeFileSync(readme, README);
  let added = 0;
  const files = [];
  for (const [m, list] of [...byMonth].sort()) {
    const file = path.join(ledgerDir, `${m}.jsonl`);
    const old = fs.existsSync(file) ? fs.readFileSync(file, 'utf8') : '';
    const have = keysIn(old);
    const fresh = list.filter((e) => !have.has(entryKey(e)) && (have.add(entryKey(e)), true))
      .sort((x, y) => entryTime(x) - entryTime(y));
    if (!fresh.length) continue;
    for (const e of fresh) {
      if (e.kind === 'sale' && e.itemID == null && e.item) {
        if (!names) {
          try { names = uniqueNames(JSON.parse(fs.readFileSync(itemsFile, 'utf8'))); } catch { names = new Map(); }
        }
        const id = names.get(e.item.toLowerCase());
        if (id) e.itemID = id;
      }
    }
    const lead = old && !old.endsWith('\n') ? '\n' : '';
    fs.appendFileSync(file, lead + fresh.map((e) => JSON.stringify(e)).join('\n') + '\n');
    added += fresh.length;
    files.push(m);
  }
  return { added, accounts: read, files, entries: all, recipeChanges, recipeGame };
}
