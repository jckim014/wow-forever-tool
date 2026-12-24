import { test } from 'node:test';
import assert from 'node:assert/strict';
import fs from 'node:fs';
import os from 'node:os';
import path from 'node:path';
import { DatabaseSync } from 'node:sqlite';
import { takeCheapest, heldAt, mailedBetween, missingUnits, paidReplay, upToOf, paidCostsLua, writePaidFiles } from './paidCosts.mjs';
import { parseSavedVariables } from './ledger.mjs';

const A = 'Alliance';
const held = (o) => new Map(Object.entries(o).map(([k, v]) => [Number(k), v]));

test('takeCheapest: cheapest lots first, a no-record lot ranked and priced at the fallback, a shortfall at the fallback, unknown when there is none', () => {
  const lots = [{ units: 2, unit: 30 }, { units: 1, unit: null }, { units: 3, unit: 10 }];
  assert.deepEqual(takeCheapest(lots, 4, () => 20), { cost: 3 * 10 + 20, unknown: 0 });
  assert.deepEqual(lots, [{ units: 2, unit: 30 }]);
  assert.deepEqual(takeCheapest(lots, 3, () => null), { cost: 60, unknown: 1 });
  assert.deepEqual(lots, []);
  // no fallback: a no-record lot ranks last; ties take the older lot
  const two = [{ units: 1, unit: null }, { units: 1, unit: 5, tag: 'old' }, { units: 1, unit: 5, tag: 'new' }];
  assert.deepEqual(takeCheapest(two, 1, () => null), { cost: 5, unknown: 0 });
  assert.deepEqual(two.map((l) => l.tag ?? 'none'), ['none', 'new']);
});

test('paidReplay: a craft takes the cheapest units, even when they were bought after dearer ones', () => {
  const entries = [
    { kind: 'vendor', faction: A, itemID: 2, count: 1, price: 5, t: 90, account: 'a', guid: 'G' }, // the crafting book starts
    { kind: 'buy', status: 'ok', faction: A, itemID: 1, count: 2, price: 600, t: 100, account: 'a', guid: 'G' }, // 300 each (stock)
    { kind: 'buy', status: 'ok', faction: A, itemID: 1, count: 2, price: 400, t: 110, account: 'a', guid: 'G' }, // 200 each (fresh)
    { kind: 'craft', faction: A, guid: 'G', id: 'c1', t: 120, product: 3, made: 1, reagents: [[1, 2]], account: 'a' },
  ];
  const r = paidReplay({ entries, readings: [], heldNow: held({ 1: 2, 2: 1, 3: 1 }), faction: A, priceAt: () => 250 });
  assert.equal(r.paid.get('G|c1'), 400);
  assert.deepEqual(r.lots.get(1), [{ units: 2, unit: 300 }]); // the dearer stock is what is held
});

test('heldAt: each account\'s newest reading (at or before t), summed, one faction', () => {
  const readings = [
    { account: 'a', t: 10, items: { 'Alliance:5': { 'X|bag': 4 } } },
    { account: 'a', t: 20, items: { 'Alliance:5': { 'X|bag': 1, 'X|mail': 2 }, 'Horde:5': { 'Y|bag': 9 } } },
    { account: 'b', t: 15, items: { 'Alliance:5': { 'Z|bank': 10 } } },
  ];
  assert.equal(heldAt(readings, A).held.get(5), 13);
  assert.equal(heldAt(readings, A, 16).held.get(5), 14);
  assert.equal(heldAt(readings, 'Horde').held.get(5), 9);
});

test('paidReplay: opening stock at the newest earlier purchases, buys and vendor lots, a craft at its reagents\' paid cost, a crafted reagent at its own cost, TSM\'s counts win', () => {
  const entries = [
    // before the crafting book: 3 herbs held at the start (reading at t 50), the newest purchases cover them
    { kind: 'buy', status: 'ok', faction: A, itemID: 1, count: 5, price: 500, t: 10, account: 'a' },  // 100 each
    { kind: 'buy', status: 'ok', faction: A, itemID: 1, count: 2, price: 400, t: 20, account: 'a' },  // 200 each
    // the book starts at 100
    { kind: 'vendor', faction: A, itemID: 2, count: 10, price: 50, t: 100, account: 'a', guid: 'G' }, // vial 5 each
    { kind: 'buy', status: 'ok', faction: A, itemID: 1, count: 4, price: 1200, t: 110, account: 'a', guid: 'G' }, // 300 each
    // elixir 3: 2 herbs + 1 vial -> the 2 oldest opening herbs (100 + 200) + 5
    { kind: 'craft', faction: A, guid: 'G', id: 'c1', t: 120, product: 3, made: 1, reagents: [[1, 2], [2, 1]], account: 'a' },
    // flask 4: 1 elixir (its own paid cost 305) + 2 herbs (opening 200, then a 300 buy) + 1 item 9 with no lot (market 7)
    { kind: 'craft', faction: A, guid: 'G', id: 'c2', t: 130, product: 4, made: 1, reagents: [[3, 1], [1, 2], [9, 1]], account: 'a' },
    // a reagent with no lot and no market price: unknown
    { kind: 'craft', faction: A, guid: 'G', id: 'c3', t: 140, product: 4, made: 1, reagents: [[8, 1]], account: 'a' },
    { kind: 'sale', status: 'ok', faction: A, itemID: 1, count: 1, t: 150, account: 'a' }, // one herb sold raw
    { kind: 'buy', status: 'ok', faction: 'Horde', itemID: 1, count: 9, price: 9, t: 160, account: 'a' }, // other faction
  ];
  const readings = [{ account: 'a', t: 50, items: { 'Alliance:1': { 'X|bag': 3 } } }];
  const priceAt = (id) => (id === 9 ? 7 : null);
  // TSM now: herbs 3 (the replay keeps 2: one unrecorded), vials 5 (replay keeps 9: 4 used unrecorded), flasks 2
  const r = paidReplay({ entries, readings, heldNow: held({ 1: 3, 2: 5, 4: 2 }), faction: A, priceAt });
  assert.equal(r.start, 100);
  assert.equal(r.paid.get('G|c1'), 100 + 200 + 5);
  assert.equal(r.paid.get('G|c2'), 305 + 200 + 300 + 7);
  assert.equal(r.paid.get('G|c3'), null);
  // herbs: opening [100, 200, 200] + 4 x 300; c1 takes 100, 200; c2 takes 200, 300; the sale takes 300; left
  // 2 x 300, and TSM says 3: one no-record unit as the oldest
  assert.deepEqual(r.lots.get(1), [{ units: 1, unit: null }, { units: 2, unit: 300 }]);
  assert.deepEqual(r.lots.get(2), [{ units: 5, unit: 5 }]);
  assert.deepEqual(r.lots.get(4), [{ units: 1, unit: 812 }, { units: 1, unit: null }]);
  assert.equal(r.lots.has(3), false); // elixir used up: TSM holds none
});

test('upToOf: the newest buy, vendor purchase or craft per character', () => {
  assert.deepEqual(upToOf([
    { kind: 'buy', guid: 'G', t: 5 }, { kind: 'craft', guid: 'G', t: 9 }, { kind: 'sale', guid: 'G', t: 99 },
    { kind: 'vendor', guid: 'H', t: 3 }, { kind: 'buy', t: 50 },
  ]), { G: 9, H: 3 });
});

test('paidCostsLua: lots per faction and item, oldest first, no price for a lot with no record', () => {
  const lua = paidCostsLua({ lots: { Alliance: new Map([[7, [{ units: 1, unit: null }, { units: 2, unit: 12.345 }]]]), Horde: new Map() },
    upTo: { 'Player-1-A': 100 }, now: 2_000_000 });
  const v = parseSavedVariables(lua).BavvbScanPaidCosts;
  assert.equal(v.format, 'bavvbpaid');
  assert.equal(v.written, 2000);
  assert.deepEqual(v.upTo, { 'Player-1-A': 100 });
  assert.equal(v.lots.Alliance[7], '1:,2:12.35');
});

test('writePaidFiles: both files from the ledger, holdings and prices; refuses a folder without BavvbScan', () => {
  const root = fs.mkdtempSync(path.join(os.tmpdir(), 'paid-'));
  try {
    const dir = path.join(root, 'addon'), ledger = path.join(root, 'ledger'), hold = path.join(root, 'holdings');
    fs.mkdirSync(dir); fs.mkdirSync(ledger); fs.mkdirSync(hold);
    const db = new DatabaseSync(':memory:');
    db.exec('CREATE TABLE prices (item INTEGER, house INTEGER, t INTEGER, lowest INTEGER, median INTEGER, cheapest15 INTEGER, units INTEGER, listings INTEGER)');
    assert.throws(() => writePaidFiles({ ledgerDir: ledger, holdingsDir: hold, getDb: () => db, dir }), /BavvbScan not found/);
    fs.writeFileSync(path.join(dir, 'BavvbScan.toc'), '');
    const lines = [
      { kind: 'buy', status: 'ok', faction: A, itemID: 1, count: 2, price: 200, t: 90, account: 'a', guid: 'G' },
      { kind: 'craft', faction: A, guid: 'G', id: 'c1', t: 100, product: 4, made: 1, cost: 999, reagents: [[1, 2]], account: 'a' },
    ];
    fs.writeFileSync(path.join(ledger, '2026-12.jsonl'), lines.map((l) => JSON.stringify(l)).join('\n') + '\n');
    fs.writeFileSync(path.join(hold, '2026-12.jsonl'), JSON.stringify({ account: 'a', t: 80, items: { 'Alliance:1': { 'X|bag': 0 } } }) + '\n'
      + JSON.stringify({ account: 'a', t: 120, items: { 'Alliance:4': { 'X|bag': 1 } } }) + '\n');
    const r = writePaidFiles({ ledgerDir: ledger, holdingsDir: hold, getDb: () => db, dir, now: 5_000_000 });
    assert.deepEqual(r, { crafts: 1, paid: 1, items: 1 });
    const shared = parseSavedVariables(fs.readFileSync(path.join(dir, 'SharedCrafts.lua'), 'utf8')).BavvbScanSharedCrafts;
    assert.deepEqual(shared.records, [{ g: 'G', i: 'c1', t: 100, p: 4, m: 1, c: 999, pc: 200, f: A }]);
    const paid = parseSavedVariables(fs.readFileSync(path.join(dir, 'PaidCosts.lua'), 'utf8')).BavvbScanPaidCosts;
    assert.equal(paid.lots.Alliance[4], '1:200');
    assert.deepEqual(paid.upTo, { G: 100 });
  } finally {
    fs.rmSync(root, { recursive: true, force: true });
  }
});

test('paidReplay: a market-priced item\'s purchases count as no record, so a craft uses the market price when used', () => {
  const entries = [
    { kind: 'vendor', faction: A, itemID: 2, count: 1, price: 5, t: 100, account: 'a', guid: 'G' },
    { kind: 'buy', status: 'ok', faction: A, itemID: 9, count: 3, price: 3000, t: 110, account: 'a', guid: 'G' }, // 1000 each paid
    { kind: 'craft', faction: A, product: 3, made: 1, reagents: [[9, 1], [2, 1]], t: 120, account: 'a', guid: 'G', id: 'c1' },
  ];
  const r = paidReplay({ entries, readings: [], heldNow: held({ 9: 2, 3: 1 }), faction: A, priceAt: () => 400, marketPriced: new Set([9]) });
  assert.equal(r.paid.get('G|c1'), 400 + 5);
  assert.equal(r.lots.has(9), false); // nothing paid left: the addon uses today's price
  assert.match(paidCostsLua({ lots: { Alliance: r.lots }, upTo: {}, marketPriced: new Set([9]) }), /market = \{\n {4}\[9\] = true,/);
});

// Josh, 2026-12-23: 13 Malleable Essences spent on patterns (no record) stayed as old dear lots after TSM had shown 0
const D = 86400;
const rd = (account, day, n) => ({ account, t: day * D, items: n ? { 'Alliance:1': { 'X|bag': n } } : {} });
const buyOf = (day, count, each, account = 'a') => ({ kind: 'buy', status: 'ok', faction: A, itemID: 1, count, price: count * each, t: day * D, account, guid: account });
const bookStart = { kind: 'vendor', faction: A, itemID: 2, count: 1, price: 5, t: D, account: 'a', guid: 'a' };

test('paidReplay: units TSM shows gone without a record are dropped then, not kept in place of a later purchase', () => {
  const entries = [bookStart, buyOf(2, 13, 100), buyOf(12, 40, 70)];
  const readings = [rd('a', 1.5, 0), rd('b', 1.5, 0), rd('a', 3, 13), rd('a', 4, 0), rd('a', 11, 0), rd('a', 13, 40)];
  const r = paidReplay({ entries, readings, heldNow: held({ 1: 40, 2: 1 }), faction: A, priceAt: () => 80 });
  assert.deepEqual(r.lots.get(1), [{ units: 40, unit: 70 }]);
});

test('paidReplay: units in the mail between the accounts (missing for a few days, then back) keep what was paid', () => {
  const entries = [bookStart, buyOf(2, 10, 100), buyOf(6, 5, 70)];
  const readings = [rd('a', 1.5, 0), rd('b', 1.5, 0), rd('a', 3, 10), rd('a', 4, 0), rd('b', 5, 10), rd('a', 7, 5)];
  const r = paidReplay({ entries, readings, heldNow: held({ 1: 15, 2: 1 }), faction: A, priceAt: () => 80 });
  assert.deepEqual(r.lots.get(1), [{ units: 10, unit: 100 }, { units: 5, unit: 70 }]);
});

test('paidReplay: items handed to a merchant ("spent") leave the lots, cheapest first', () => {
  const entries = [bookStart, buyOf(2, 8, 100), buyOf(3, 8, 70), { kind: 'spent', faction: A, itemID: 1, count: 8, on: 9, t: 4 * D, account: 'a', guid: 'a' }];
  const r = paidReplay({ entries, readings: [], heldNow: held({ 1: 8, 2: 1 }), faction: A, priceAt: () => 80 });
  assert.deepEqual(r.lots.get(1), [{ units: 8, unit: 100 }]);
});

test('missingUnits: nothing is judged until every account has been read', () => {
  const lines = [buyOf(2, 10, 100)];
  const at = (readings) => missingUnits({ lines, readings, faction: A, start: D }).map((p) => p.t / D);
  assert.deepEqual(at([rd('a', 3, 0), rd('b', 5, 10), rd('a', 6, 0)]), [5, 6]);
});

// Josh, 2026-12-23: 40 essences bought on John and mailed to Simone counted on both until John's TSM file was saved again
test('mailedBetween: units mailed to the other account count once while the sender\'s count is old', () => {
  const craft = { kind: 'craft', faction: A, guid: 'b', id: 'c1', t: 13.5 * D, product: 4, made: 1, reagents: [[1, 10]], account: 'b' };
  const lines = [bookStart, buyOf(2, 13, 100), buyOf(12, 40, 70), craft];
  const readings = [rd('a', 1.5, 0), rd('b', 1.5, 0), rd('a', 3, 13), rd('a', 4, 0), rd('b', 11, 0), rd('a', 13, 40), rd('b', 14, 30)];
  assert.equal(mailedBetween({ lines, readings, faction: A }).held.get(1), 30);
  // and the units gone at day 4 stay gone, before and after the sender's file is saved again
  for (const rs of [readings, [...readings, rd('a', 15, 0)]]) {
    assert.deepEqual(paidReplay({ entries: lines, readings: rs, faction: A, priceAt: () => 80 }).lots.get(1), [{ units: 30, unit: 70 }]);
  }
});

test('mailedBetween: a sender already read without the units, or the account\'s own units back from the mail, take nothing off', () => {
  const now = (readings) => mailedBetween({ lines: [], readings, faction: A }).held.get(1);
  assert.equal(now([rd('a', 1, 100), rd('b', 1, 0), rd('a', 2, 80), rd('b', 3, 20)]), 100);
  assert.equal(now([rd('a', 1, 100), rd('b', 1, 20), rd('b', 2, 0), rd('b', 2.5, 20)]), 120);
});

// Josh, 2026-12-24: the next 21 were bought on John and mailed on before John's file was saved at all
test('mailedBetween: units bought after the sender\'s last reading and mailed on count once too', () => {
  const lines = [bookStart, buyOf(2, 13, 100), buyOf(12, 40, 70), buyOf(14.5, 21, 72)];
  const readings = [rd('a', 1.5, 0), rd('b', 1.5, 0), rd('a', 3, 13), rd('a', 10, 0), rd('b', 11, 0), rd('a', 13, 40), rd('b', 14, 40), rd('b', 15, 61)];
  for (const rs of [readings, [...readings, rd('a', 16, 0)]]) {
    assert.equal(mailedBetween({ lines, readings: rs, faction: A }).held.get(1), 61);
    assert.deepEqual(paidReplay({ entries: lines, readings: rs, faction: A, priceAt: () => 80 }).lots.get(1), [{ units: 40, unit: 70 }, { units: 21, unit: 72 }]);
  }
});
