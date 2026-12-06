import { test } from 'node:test';
import assert from 'node:assert/strict';
import { addonPricesLua, soldByFaction } from './addonPrices.mjs';

test('soldByFaction: ours per house 111/114, TSM region on both, items with only one figure kept', () => {
  const s = soldByFaction({
    houses: { 111: { hours: 100, items: { 13444: 12.5, 2589: 3 } }, 114: { hours: 90, items: { 2589: 1.25 } } },
    tsm: { items: { 13444: 4.2, 9999: 0.5 } },
  });
  assert.deepEqual(s.Alliance, { 13444: [12.5, 4.2], 2589: [3, null], 9999: [null, 0.5] });
  assert.deepEqual(s.Horde, { 2589: [1.25, null], 13444: [null, 4.2], 9999: [null, 0.5] });
  assert.deepEqual(soldByFaction(null), {});
});

test('addonPricesLua: sold/day in its own table after items, "ours:tsm", blanks kept blank', () => {
  const lua = addonPricesLua({
    Alliance: { house: 111, t: 5, rows: [{ item: 2589, lowest: 10, median: 12, cheapest15: 11 }], sold: { 2589: [3, null], 13444: [12.5, 4.2] } },
  }, 1000);
  assert.match(lua, /\[2589\] = "10:12:11",\n  \}, sold = \{\n    \[2589\] = "3:",\n    \[13444\] = "12.5:4.2",\n  \} \},/);
});

test('addonPricesLua: one line per item, prices as lowest:median:cheapest15, blanks kept blank', () => {
  const lua = addonPricesLua({
    Alliance: { house: 111, t: 1795480000, rows: [{ item: 2589, lowest: 10, median: 12.4, cheapest15: 11 }, { item: 14047, lowest: 500, median: null, cheapest15: 520 }] },
    Horde: { house: 114, t: 1795480100, rows: [] },
  }, 1795481000000);
  assert.match(lua, /^-- Written by/);
  assert.match(lua, /written = 1795481000,/);
  assert.match(lua, /Alliance = \{ house = 111, t = 1795480000, items = \{\n    \[2589\] = "10:12:11",\n    \[14047\] = "500::520",\n  \} \},/);
  assert.match(lua, /Horde = \{ house = 114, t = 1795480100, items = \{\n  \} \},/);
  assert.ok(lua.trimEnd().endsWith('}'));
});

test('addonPricesLua: the 7-day price in its own week table after sold, whole copper', () => {
  const lua = addonPricesLua({
    Alliance: { house: 111, t: 5, rows: [{ item: 2589, lowest: 10, median: 12, cheapest15: 11 }], sold: { 2589: [3, null] }, week: { 13444: 15500.5, 2589: 9 } },
  }, 1000);
  assert.match(lua, /\[2589\] = "3:",\n  \}, week = \{\n    \[2589\] = 9,\n    \[13444\] = 15501,\n  \} \},/);
});

test('weekPrices: middle of the hourly cheapest15 over 7 days, 24 prices at least, zeros and older ones left out', async () => {
  const { DatabaseSync } = await import('node:sqlite');
  const { weekPrices } = await import('./addonPrices.mjs');
  const db = new DatabaseSync(':memory:');
  db.exec('CREATE TABLE item_ids (item INTEGER PRIMARY KEY, first_t INTEGER); CREATE TABLE prices (item INTEGER, house INTEGER, t INTEGER, lowest INTEGER, median INTEGER, cheapest15 INTEGER, units INTEGER, listings INTEGER)');
  const ins = db.prepare('INSERT INTO prices (item, house, t, cheapest15) VALUES (?, ?, ?, ?)');
  const T = 10 * 86400;
  db.exec('INSERT INTO item_ids VALUES (1, 0), (2, 0), (3, 0)');
  for (let h = 0; h < 30; h++) ins.run(1, 111, T - h * 3600, 100 + h);  // 30 prices: middle of 100..129 = 114.5
  ins.run(1, 111, T - 8 * 86400, 99999);                                // older than 7 days: left out
  ins.run(1, 111, T - 3600 * 31, 0);                                    // zero: left out
  for (let h = 0; h < 10; h++) ins.run(2, 111, T - h * 3600, 50);       // only 10 prices: left out
  for (let h = 0; h < 30; h++) ins.run(3, 114, T - h * 3600, 7);        // other house
  assert.deepEqual(weekPrices(db, 111, T), { 1: 114.5 });
});

test('rangePrices: 10th and 90th percentile of the hourly cheapest15 over 14 days, 48 prices at least', async () => {
  const { DatabaseSync } = await import('node:sqlite');
  const { rangePrices } = await import('./addonPrices.mjs');
  const db = new DatabaseSync(':memory:');
  db.exec('CREATE TABLE item_ids (item INTEGER PRIMARY KEY, first_t INTEGER); CREATE TABLE prices (item INTEGER, house INTEGER, t INTEGER, lowest INTEGER, median INTEGER, cheapest15 INTEGER, units INTEGER, listings INTEGER)');
  const ins = db.prepare('INSERT INTO prices (item, house, t, cheapest15) VALUES (?, ?, ?, ?)');
  const T = 20 * 86400;
  db.exec('INSERT INTO item_ids VALUES (1, 0), (2, 0)');
  for (let h = 0; h < 101; h++) ins.run(1, 111, T - h * 3600, 1000 + 10 * h); // 1000..2000: p10 = 1100, p90 = 1900
  ins.run(1, 111, T - 15 * 86400, 1);                                         // older than 14 days: left out
  for (let h = 0; h < 47; h++) ins.run(2, 111, T - h * 3600, 50);            // 47 prices: left out
  assert.deepEqual(rangePrices(db, 111, T), { 1: [1100, 1900] });
});

test('addonPricesLua: the 14-day range in its own table after week, "low:high" in whole copper', () => {
  const lua = addonPricesLua({
    Alliance: { house: 111, t: 5, rows: [], week: { 2589: 9 }, range: { 13444: [100.4, 250.6], 2589: [5, 9] } },
  }, 1000);
  assert.match(lua, /\[2589\] = 9,\n  \}, range = \{\n    \[2589\] = "5:9",\n    \[13444\] = "100:251",\n  \} \},/);
});
