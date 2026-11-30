// Random-suffix pieces and TSM-group wallets (Josh, 2026-11-30: resist gear in the Speculation plan).
import test from 'node:test';
import assert from 'node:assert/strict';
import { parseItemString, groupEntries, suffixCounts } from './tsmGroups.mjs';
import { suffixFacts, suffixHoldings, withManual } from './holdings.mjs';
import { syncTsmLines } from './public/planLib.js';
import { portfolioRows } from './public/portfolioLib.js';

test('item strings: plain, one suffix, pets', () => {
  assert.deepEqual(parseItemString('i:20547'), { id: 20547, suffix: null });
  assert.deepEqual(parseItemString('i:10163::1:12743'), { id: 10163, suffix: '12743' });
  assert.deepEqual(parseItemString('i:5::2:1:2'), { id: 5, suffix: '1.2' });
  assert.equal(parseItemString('p:123:1'), null);
});

const db = {
  'p@Default@userData@items': {
    'i:10163::1:12743': 'Resist`NR', 'i:10163::1:12744': 'Resist`SR', 'i:14444': 'Resist`NR',
    'i:20547': 'Resist', 'i:1': 'Other', 'i:2': 'Resist`NR`Sub',
  },
  'p@Other@userData@items': { 'i:10163::1:12743': 'Resist`NR' },
  's@Resist Xria - Alliance - Normal@internalData@bagQuantity': { 'i:10163::1:12743': 1, 'i:14444': 2 },
  's@Simone Sharpe - Alliance - Normal@internalData@bagQuantity': { 'i:10163::1:12743': 5 },
  'f@Alliance - Normal@internalData@pendingMail': { 'Resist Xria': { 'i:10163': 3 } },
};

test('group entries include subgroups, once each, not the parent group', () => {
  assert.deepEqual(groupEntries([db], 'Resist`NR'), [
    { id: 10163, suffix: '12743' }, { id: 14444, suffix: null }, { id: 2, suffix: null },
  ]);
  assert.deepEqual(groupEntries([db], 'Resist`SR'), [{ id: 10163, suffix: '12744' }]);
});

test('suffix counts: only places that carry the suffix; not-counted characters left out', () => {
  assert.deepEqual(suffixCounts([db], ['Simone Sharpe']), { 'Alliance:10163:12743': 1 });
});

const ledger = [
  { kind: 'buy', status: 'ok', faction: 'Alliance', item: 'Mercurial Pauldrons of Nature Protection', itemID: 10163, count: 2, price: 100000 },
  { kind: 'buy', status: 'ok', faction: 'Alliance', item: 'Mercurial Pauldrons of Shadow Protection', itemID: 10163, count: 2, price: 60000 },
  { kind: 'buy', status: 'noitem', faction: 'Alliance', item: 'Mercurial Pauldrons of Shadow Protection', itemID: 10163, count: 9, price: 1 },
  { kind: 'sale', faction: 'Alliance', item: 'Mercurial Pauldrons of Shadow Protection', count: 1 },
  { kind: 'buy', status: 'ok', faction: 'Alliance', item: 'Mercurial Pauldrons of the Monkey', itemID: 10163, count: 1, price: 5 },
];
const idByName = (n) => (n === 'Mercurial Pauldrons' ? 10163 : null);

test('ledger facts per suffix: buys by ID, sales by base name, other suffixes ignored', () => {
  const f = suffixFacts(ledger, idByName);
  assert.deepEqual(Object.fromEntries(f), {
    'Alliance:10163:12743': { bought: 2, paid: 100000, sold: 0 },
    'Alliance:10163:12744': { bought: 2, paid: 60000, sold: 1 },
  });
});

test('held per suffix: TSM suffix counts first, unopened mail split by purchase records', () => {
  const facts = suffixFacts(ledger, idByName);
  // 3 held in all: 1 NR in a bag (known), 2 in unopened mail: 1 NR left by the records, 1 SR (2 bought - 1 sold)
  const r = suffixHoldings({ 'Alliance:10163': 3 }, { 'Alliance:10163:12743': 1 }, facts);
  assert.deepEqual(r.pieces['Alliance:10163:12743'], { held: 2, known: 1, bought: 2, paid: 100000, guess: false });
  assert.deepEqual(r.pieces['Alliance:10163:12744'], { held: 1, known: 0, bought: 2, paid: 60000, guess: false });
  assert.deepEqual(r.unattributed, {});
  // 5 held: 2 more than the records explain
  assert.deepEqual(suffixHoldings({ 'Alliance:10163': 5 }, { 'Alliance:10163:12743': 1 }, facts).unattributed, { 'Alliance:10163': 2 });
  // 1 held, records account for 2 without a suffix: split in proportion, marked as a guess
  const g = suffixHoldings({ 'Alliance:10163': 2 }, { 'Alliance:10163:12743': 1 }, facts);
  assert.equal(g.pieces['Alliance:10163:12743'].held + g.pieces['Alliance:10163:12744'].held, 2);
  assert.ok(g.pieces['Alliance:10163:12744'].guess);
});

test('manual purchases count as bought', () => {
  const f = withManual(new Map(), { 'Alliance:10123:12743': { units: 1, paid: 20000 } });
  const r = suffixHoldings({ 'Alliance:10123': 1 }, {}, f);
  assert.deepEqual(r.pieces['Alliance:10123:12743'], { held: 1, known: 0, bought: 1, paid: 20000, guess: false });
});

test('TSM-group wallet: lines added as Small, removed when they leave, hand-added lines kept', () => {
  const tree = { children: [{ id: 'a', name: 'BOE', w: 100 }, { id: 'nr', name: 'NR', w: 0, tsmGroup: 'Resist`NR' }] };
  let entries = [
    { key: '10163:12743', name: 'Mercurial Pauldrons of Nature Protection', item: 'Mercurial Pauldrons', suffix: '12743' },
    { key: '14444:', name: 'Venomshroud Leggings', item: 'Venomshroud Leggings', suffix: null },
  ];
  assert.equal(syncTsmLines(tree, () => entries), true);
  const nr = tree.children[1];
  assert.deepEqual(nr.children.map((k) => [k.name, k.item, k.suffix, k.band, Math.round(k.w)]), [
    ['Mercurial Pauldrons of Nature Protection', 'Mercurial Pauldrons', '12743', 'S', 50],
    ['Venomshroud Leggings', undefined, undefined, 'S', 50],
  ]);
  assert.equal(syncTsmLines(tree, () => entries), false);
  nr.children.push({ id: 'h', name: 'By hand', w: 0, band: 'S' });
  entries = entries.slice(1);
  assert.equal(syncTsmLines(tree, () => entries), true);
  assert.deepEqual(nr.children.map((k) => k.name), ['Venomshroud Leggings', 'By hand']);
  assert.equal(syncTsmLines(tree, () => null), false); // unreadable group: nothing changes
  assert.equal(tree.children[0].w, 100);
});

test('Portfolio: a suffix line is valued at what was paid for that piece', () => {
  const plan = { house: 111, tree: { children: [{ id: 'w', name: 'NR', w: 100, children: [
    { id: 'x', name: 'Mercurial Pauldrons of Nature Protection', item: 'Mercurial Pauldrons', suffix: '12743', tsmKey: '10163:12743', w: 100 },
  ] }] } };
  const prices = { 'Mercurial Pauldrons': { id: 10163, latest: { 111: { cheapest15: 999999 } }, ref: { 111: 999999 } } };
  const pieces = { 'Alliance:10163:12743': { held: 2, known: 0, bought: 2, paid: 100000, guess: false } };
  const { rows, total } = portfolioRows(plan, {}, prices, pieces);
  const r = rows.find((x) => x.node.id === 'x');
  assert.equal(r.held, 2);
  assert.equal(r.avgPaid, 50000);
  assert.equal(r.value, 100000);
  assert.ok(r.atCost);
  assert.equal(total.value, 100000);
});
