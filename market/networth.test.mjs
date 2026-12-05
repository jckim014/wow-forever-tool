import { test } from 'node:test';
import assert from 'node:assert/strict';
import { goldLogs, goldAt, stepAt, roughSteps, rollingMedian, netWorth, unitsOf } from './networth.mjs';

const G = 10000;

test('goldLogs reads each Normal character, minutes to seconds, money as the last point', () => {
  const db = {
    's@Ann - Alliance - Normal@internalData@goldLog': 'minute,copper\n10,10000\n20,30000',
    's@Ann - Alliance - Normal@internalData@money': 31234,
    's@Bob - Horde - Normal@internalData@goldLog': 'minute,copper\n15,50000',
    's@Pvp - Alliance - PvP@internalData@goldLog': 'minute,copper\n1,990000',
    's@internalData@goldLog': 'minute,copper\n1,1',
  };
  const logs = goldLogs(db, 3000);
  assert.equal(logs.length, 2);
  const ann = logs.find((c) => c.char === 'Ann');
  assert.deepEqual(ann.log, [[600, 10000], [1200, 30000], [3000, 31234]]);
  assert.deepEqual(logs.find((c) => c.char === 'Bob').log, [[900, 50000]]);
});

test('goldAt sums each character as a step, 0 before its first line', () => {
  const logs = [{ log: [[100, 1 * G], [200, 3 * G]] }, { log: [[150, 5 * G]] }];
  assert.deepEqual(goldAt(logs, [50, 100, 160, 250]), [0, 1 * G, 6 * G, 8 * G]);
  assert.equal(stepAt([[10, 1]], 5, null), null);
});

test('roughSteps walks the first reading back: buys taken off, sales added back, crafted sales left out', () => {
  const first = { t: 1000, account: 'A', items: { 'Alliance:1': { 'X|bag': 10 }, 'Alliance:2': { 'X|bank': 3 } } };
  const ledger = [
    { account: 'A', kind: 'visit', t0: 100 },
    { account: 'A', kind: 'buy', status: 'ok', itemID: 1, faction: 'Alliance', count: 4, t: 300 },
    { account: 'A', kind: 'sale', itemID: 2, faction: 'Alliance', count: 5, t: 500 },
    { account: 'A', kind: 'sale', itemID: 9, faction: 'Alliance', count: 2, t: 600 }, // crafted: not added back
    { account: 'A', kind: 'buy', status: 'noitem', itemID: 1, faction: 'Alliance', count: 99, t: 700 }, // not received
    { account: 'B', kind: 'buy', status: 'ok', itemID: 1, faction: 'Alliance', count: 50, t: 400 }, // other account
  ];
  const s = roughSteps(first, ledger, new Set([9]));
  const at = (t) => Object.fromEntries(s[s.findLastIndex((x) => x.t <= t)].units);
  assert.equal(s[0].t, 100);
  assert.deepEqual(at(150), { 'Alliance:1': 6, 'Alliance:2': 8 }); // before the buy and the sale
  assert.deepEqual(at(400), { 'Alliance:1': 10, 'Alliance:2': 8 }); // bought, not yet sold
  assert.deepEqual(at(800), { 'Alliance:1': 10, 'Alliance:2': 3 }); // = first reading
});

test('rollingMedian uses the 7 days up to each time', () => {
  const d = 86400;
  const rows = [[0, 10], [d, 30], [2 * d, 20], [8 * d, 100]];
  assert.deepEqual(rollingMedian(rows).map((r) => r[1]), [10, 20, 20, 60]);
});

test('netWorth: gold all along, rough goods before the first reading, exact after; unpriced counts 0', () => {
  const H = 3600;
  const logs = [{ log: [[0, 100 * G]] }];
  const readings = [
    { t: 5 * H, account: 'A', items: { 'Alliance:1': { 'X|bag': 10 }, 'Horde:7': { 'Y|bag': 1 } } },
    { t: 8 * H, account: 'A', items: { 'Alliance:1': { 'X|bag': 20 } } },
  ];
  const ledger = [{ account: 'A', kind: 'buy', status: 'ok', itemID: 1, faction: 'Alliance', count: 4, t: 3 * H }, { account: 'A', kind: 'visit', t0: 2 * H }];
  const priceOf = (k) => (k === 'Alliance:1' ? [[0, 2 * G]] : []);
  const r = netWorth({ logs, readings, ledger, priceOf, now: 10 * H });
  const byT = new Map(r.points.map((p) => [p[0], p]));
  assert.deepEqual(byT.get(1 * H), [H, 100 * G, null, 0]);        // before the ledger: gold only
  assert.deepEqual(byT.get(2 * H), [2 * H, 100 * G, 12 * G, 1]);   // 10 - 4 bought later = 6 units, rough
  assert.deepEqual(byT.get(4 * H), [4 * H, 100 * G, 20 * G, 1]);
  assert.deepEqual(byT.get(6 * H), [6 * H, 100 * G, 20 * G, 0]);   // exact
  assert.deepEqual(byT.get(9 * H), [9 * H, 100 * G, 40 * G, 0]);
  assert.equal(r.goodsFrom, 5 * H);
  assert.equal(r.roughFrom, 2 * H);
  assert.equal(r.held, 1);
  assert.equal(unitsOf({ k: { a: 2, b: 3 } }).get('k'), 5);
  assert.equal(r.goodsLatest, null); // no latestOf given
  // at the newest snapshot: Alliance:1 listed at 3g (20 units = 60g); Horde:7 isn't held any more
  const r2 = netWorth({ logs, readings, ledger, priceOf, now: 10 * H, latestOf: (k) => (k === 'Alliance:1' ? 3 * G : null) });
  assert.equal(r2.goodsLatest, 60 * G);
  // not listed in the newest snapshot: its 7-day price (2g)
  const r3 = netWorth({ logs, readings, ledger, priceOf, now: 10 * H, latestOf: () => null });
  assert.equal(r3.goodsLatest, 40 * G);
});
