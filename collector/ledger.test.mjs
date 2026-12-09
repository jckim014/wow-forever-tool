import test from 'node:test';
import assert from 'node:assert/strict';
import fs from 'node:fs';
import os from 'node:os';
import path from 'node:path';
import { parseSavedVariables, entriesFrom, monthOf, uniqueNames, keysIn, updateLedger } from './ledger.mjs';

const T = 1794836000; // 2026-11-16

const file = (records, visits = []) => {
  const lua = (o) => {
    if (Array.isArray(o)) return `{\n${o.map((x, j) => `${lua(x)}, -- [${j + 1}]`).join('\n')}\n}`;
    if (o && typeof o === 'object') return `{\n${Object.entries(o).map(([k, v]) => `["${k}"] = ${lua(v)},`).join('\n')}\n}`;
    if (typeof o === 'string') return `"${o.replace(/\\/g, '\\\\').replace(/"/g, '\\"')}"`;
    return String(o);
  };
  return `\nBavvbScanDB = ${lua({ scan: { items: { 2589: '20:1000,5:300' }, time: T }, sales: { format: 'bavvbsales', version: 1, next: 9, records, visits } })}\n`;
};

test('parseSavedVariables: tables, arrays, escapes, comments, numbers', () => {
  const v = parseSavedVariables('A = {\n["x"] = "a\\"b\\\\c\\n",\n[3] = -1.5,\n{ 1, 2 }, -- [1]\n["e"] = {},\n["t"] = true,\n}\nB = nil\n');
  assert.equal(v.A.x, 'a"b\\c\n');
  assert.equal(v.A[3], -1.5);
  assert.deepEqual(v.A[1], [1, 2]);
  assert.deepEqual(v.A.e, []);
  assert.equal(v.A.t, true);
  assert.equal(v.B, null);
  assert.equal(parseSavedVariables('X = "\\195\\169"').X, 'Ã©'); // bytes as latin1; decoded later
});

test('entriesFrom: sales, purchases (kind), visits; account added', () => {
  const s = parseSavedVariables(file(
    [{ id: 'Xria-1-1', t: T, item: 'Linen Cloth', count: 20, received: 9500, status: 'ok' },
      { id: 'Xria-1-2', kind: 'buy', t: T + 5, item: 'Silk Cloth', itemID: 4306, count: 10, price: 5000, status: 'ok' }],
    [{ id: 'Xria-1-3', t0: T - 10, t1: T + 10, goldIn: 9500 }]));
  const e = entriesFrom(s, 'ACC');
  assert.deepEqual(e.map((x) => [x.kind, x.id, x.account]), [['sale', 'Xria-1-1', 'ACC'], ['buy', 'Xria-1-2', 'ACC'], ['visit', 'Xria-1-3', 'ACC']]);
  assert.deepEqual(entriesFrom({ BavvbScanDB: { scan: {} } }, 'ACC'), []);
  assert.throws(() => entriesFrom({ BavvbScanDB: { sales: { format: 'bavvbsales', version: 2 } } }, 'ACC'), /v2/);
});

test('entriesFrom: the crafting book (craft / post / vendor), with or without a sales log', () => {
  const book = { format: 'bavvbbook', version: 1, next: 4, records: [
    { id: 'b-Xria-1-1', kind: 'craft', t: T, recipe: 17636, product: 13511, made: 1, madeSrc: 'bags', reagents: [[13463, 30], [13467, 10]] },
    { id: 'b-Xria-1-2', kind: 'post', t: T + 1, itemID: 13511, item: 'Flask of Distilled Wisdom', count: 5, unit: 290000, deposit: 1500, status: 'ok' },
    { id: 'b-Xria-1-3', kind: 'vendor', t: T + 2, itemID: 8925, count: 5, unit: 2500, price: 12500 },
    { id: 'b-Xria-1-4', kind: 'other', t: T + 3 },
  ] };
  const lua = (o) => {
    if (Array.isArray(o)) return `{${o.map((x) => lua(x)).join(', ')}}`;
    if (o && typeof o === 'object') return `{${Object.entries(o).map(([k, v]) => `["${k}"] = ${lua(v)}`).join(', ')}}`;
    return typeof o === 'string' ? `"${o}"` : String(o);
  };
  const e = entriesFrom(parseSavedVariables(`BavvbScanDB = ${lua({ book })}`), 'ACC');
  assert.deepEqual(e.map((x) => [x.kind, x.id, x.account]), [['craft', 'b-Xria-1-1', 'ACC'], ['post', 'b-Xria-1-2', 'ACC'], ['vendor', 'b-Xria-1-3', 'ACC']]);
  assert.deepEqual(e[0].reagents, [[13463, 30], [13467, 10]]);
  assert.throws(() => entriesFrom({ BavvbScanDB: { book: { format: 'bavvbbook', version: 2 } } }, 'ACC'), /v2/);
});

test('monthOf, uniqueNames, keysIn', () => {
  assert.match(monthOf(T), /^2026-11$/);
  const m = uniqueNames({ 1: { name: 'Linen Cloth' }, 2: { name: 'Twin' }, 3: { name: 'twin' }, 4: { missing: true } });
  assert.equal(m.get('linen cloth'), 1);
  assert.equal(m.get('twin'), null);
  assert.deepEqual([...keysIn('{"account":"A","id":"x"}\n{"acc\n')], ['A|x']);
});

test('updateLedger: copies new entries once, per month, from every account; item IDs by name', () => {
  const root = fs.mkdtempSync(path.join(os.tmpdir(), 'ledger-'));
  const wtf = path.join(root, 'Account');
  const put = (acct, text) => {
    fs.mkdirSync(path.join(wtf, acct, 'SavedVariables'), { recursive: true });
    fs.writeFileSync(path.join(wtf, acct, 'SavedVariables', 'BavvbScan.lua'), text);
  };
  fs.mkdirSync(path.join(wtf, 'NoAddon'), { recursive: true });
  const old = T - 40 * 86400; // October
  put('A1', file([{ id: 'X-1-1', t: old, item: 'Linen Cloth', count: 1, status: 'ok' }, { id: 'X-1-2', t: T, item: 'Twé', count: 1, status: 'ok' }]));
  put('A2', file([{ id: 'X-1-1', t: T, item: 'Linen Cloth', count: 2, status: 'ok' }])); // same id, other account
  const items = path.join(root, 'items.json');
  fs.writeFileSync(items, JSON.stringify({ 2996: { name: 'Linen Cloth' } }));
  const ledgerDir = path.join(root, 'ledger');
  const args = { wtfAccountDir: wtf, ledgerDir, itemsFile: items };
  const r1 = updateLedger(args);
  assert.equal(r1.added, 3);
  assert.equal(r1.accounts, 2);
  assert.ok(fs.existsSync(path.join(ledgerDir, 'README.txt')));
  const read = (m) => fs.readFileSync(path.join(ledgerDir, `${m}.jsonl`), 'utf8').trim().split('\n').map((l) => JSON.parse(l));
  const nov = read(monthOf(T));
  assert.deepEqual(nov.map((e) => [e.account, e.item, e.itemID]), [['A1', 'Twé', undefined], ['A2', 'Linen Cloth', 2996]]);
  assert.equal(read(monthOf(old))[0].itemID, 2996);
  // Again: nothing new. Then a new record and a pruned old one (gone from the addon, kept in the ledger).
  assert.equal(updateLedger(args).added, 0);
  put('A1', file([{ id: 'X-1-2', t: T, item: 'Twé', count: 1, status: 'ok' }, { id: 'X-1-9', t: T + 60, item: 'Linen Cloth', count: 3, status: 'ok' }]));
  assert.equal(updateLedger(args).added, 1);
  assert.equal(read(monthOf(T)).length, 3);
  assert.equal(read(monthOf(old)).length, 1);
  fs.rmSync(root, { recursive: true, force: true });
});

test('updateLedger: copies the recipe check log once to recipe-changes.jsonl', () => {
  const root = fs.mkdtempSync(path.join(os.tmpdir(), 'ledger-rc-'));
  const sv = path.join(root, 'Account', 'A1', 'SavedVariables');
  fs.mkdirSync(sv, { recursive: true });
  const put = (log) => fs.writeFileSync(path.join(sv, 'BavvbScan.lua'), `BavvbScanDB = { recipeCheck = { log = { ${log.join(', ')} } } }`);
  const rec = (id, t, kind) => `{ id = "${id}", t = ${t}, kind = "${kind}", recipe = 17635, name = "Flask of Supreme Power", profession = "Alchemy", char = "Xria", lines = { "Dreamfoil 30 (app has 7)" } }`;
  put([rec('100-1', 100, 'changed')]);
  const file = path.join(root, 'recipe-changes.jsonl');
  const args = { wtfAccountDir: path.join(root, 'Account'), ledgerDir: path.join(root, 'ledger'), itemsFile: path.join(root, 'none.json'), recipeChangesFile: file };
  assert.equal(updateLedger(args).recipeChanges, 1);
  assert.equal(updateLedger(args).recipeChanges, 0);
  put([rec('100-1', 100, 'changed'), rec('200-2', 200, 'fixed')]);
  assert.equal(updateLedger(args).recipeChanges, 1);
  const lines = fs.readFileSync(file, 'utf8').trim().split('\n').map((l) => JSON.parse(l));
  assert.deepEqual(lines.map((e) => [e.account, e.kind, e.t]), [['A1', 'changed', 100], ['A1', 'fixed', 200]]);
  assert.deepEqual(lines[0].lines, ['Dreamfoil 30 (app has 7)']);
  fs.rmSync(root, { recursive: true, force: true });
});
