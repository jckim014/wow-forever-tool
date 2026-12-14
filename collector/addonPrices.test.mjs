import { test } from 'node:test';
import assert from 'node:assert/strict';
import fs from 'node:fs';
import os from 'node:os';
import path from 'node:path';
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

test('hourlyPrices: cheapest15 per snapshot time over 7 days, carried forward up to 3 hours, items without any price left out', async () => {
  const { DatabaseSync } = await import('node:sqlite');
  const { hourlyPrices } = await import('./addonPrices.mjs');
  const db = new DatabaseSync(':memory:');
  db.exec('CREATE TABLE snapshot_houses (t INTEGER, house INTEGER); CREATE TABLE prices (item INTEGER, house INTEGER, t INTEGER, lowest INTEGER, median INTEGER, cheapest15 REAL)');
  const now = 100 * 86400, H = 3600;
  const times = [now - 8 * 86400, now - 6 * H, now - 5 * H, now - 4 * H, now - 3 * H, now - 2 * H, now - H, now];
  for (const t of times) db.prepare('INSERT INTO snapshot_houses VALUES (?, 111)').run(t);
  db.prepare('INSERT INTO snapshot_houses VALUES (?, 114)').run(now - 30 * 60);
  const add = (item, t, c, house = 111) => db.prepare('INSERT INTO prices VALUES (?, ?, ?, 0, 0, ?)').run(item, house, t, c);
  add(5, now - 8 * 86400, 1); // older than 7 days
  add(5, now - 6 * H, 100); add(5, now - 5 * H, 0); // 0 = no price
  add(5, now, 140.6);
  add(6, now - 2 * H, 7, 114); // other house only
  const h = hourlyPrices(db, 111, now, [5, 6]);
  assert.deepEqual(h.times, times.slice(1));
  // 100 carried 3 hours (to now - 3 h), then blank until now
  assert.deepEqual(h.items, { 5: [100, 100, 100, 100, null, null, 140.6] });
});

test('addonPricesLua: hours and hourly after range, blanks kept blank, whole copper', () => {
  const lua = addonPricesLua({ Alliance: { house: 111, t: 9, rows: [], hourly: { times: [7, 8, 9], items: { 5: [100, null, 140.6] } } } }, 0);
  assert.match(lua, /\}, hours = "7,8,9", hourly = \{\n {4}\[5\] = "100,,141",\n {2}\} \},/);
});

test('favoriteReagents: the reagent IDs of every recipe in Favorites.lua, once each', async () => {
  const { favoriteReagents } = await import('./addonPrices.mjs');
  const text = `recipes = {\n    [1] = {\n      reagents = {\n        {2318, 2},\n        {2320, 1},\n      },\n    },\n    [2] = {\n      reagents = {\n        {2318, 1},\n      },\n    },\n  },\n  bands = { results = { {20725, 1, 1} } }`;
  assert.deepEqual(favoriteReagents(text), [2318, 2320]);
});

test('ladderString merges listings at one unit price, cheapest first; listingLadders reads the raw snapshot files', async () => {
  const { ladderString, listingLadders } = await import('./addonPrices.mjs');
  assert.equal(ladderString([[110, 2], [100, 3], [110, 1], [0, 5]]), '3:300,3:330');
  const zlib = await import('node:zlib');
  const root = fs.mkdtempSync(path.join(os.tmpdir(), 'raw-'));
  const t = Date.UTC(2026, 11, 12, 19, 30, 1) / 1000;
  const dir = path.join(root, '2026', '12', '12', '20261212T193001Z');
  fs.mkdirSync(dir, { recursive: true });
  const gz = (o) => zlib.gzipSync(Buffer.from(JSON.stringify(o)));
  fs.writeFileSync(path.join(dir, 'house-111-commodities.json.gz'), gz({ auctions: [
    { item: { id: 5 }, unit_price: 100, quantity: 4 }, { item: { id: 5 }, unit_price: 90, quantity: 1 }, { item: { id: 6 }, unit_price: 7, quantity: 9 } ] }));
  fs.writeFileSync(path.join(dir, 'house-111-auctions.json.gz'), gz({ auctions: [
    { item: { id: 5 }, buyout: 300, quantity: 3 }, { item: { id: 5 }, bid: 10, quantity: 1 } ] }));
  assert.deepEqual(listingLadders(root, 111, t, [5]), { 5: '1:90,7:700' });
  assert.deepEqual(listingLadders(root, 114, t, [5]), {});
  fs.rmSync(root, { recursive: true, force: true });
});

test('addonPricesLua writes the ladder table', () => {
  const lua = addonPricesLua({ Alliance: { house: 111, t: 5, rows: [{ item: 5, lowest: 1, median: 2, cheapest15: 3 }], ladder: { 5: '1:90,7:700' } } }, 0);
  assert.match(lua, /\}, ladder = \{\n {4}\[5\] = "1:90,7:700",\n {2}\} \},/);
});

test('addonPricesLua: histHours and hist after hourly (Stock tab chart), blanks kept blank, whole copper', () => {
  const lua = addonPricesLua({ Alliance: { house: 111, t: 9, rows: [], hourly: { times: [8, 9], items: { 5: [1, 2] } }, hist: { times: [1, 8, 9], items: { 7: [300.4, null, 320] } } } }, 0);
  assert.match(lua, /\[5\] = "1,2",\n {2}\}, histHours = "1,8,9", hist = \{\n {4}\[7\] = "300,,320",\n {2}\} \},/);
});

test('stockMaterials: kind "m" targets (own or from the covers) from a saved BavvbScan.lua; crafted and removed ones left out', async () => {
  const { stockMaterials } = await import('./addonPrices.mjs');
  const text = `BavvbScanDB = {
["stockTargets"] = {
[12803] = {
["k"] = "m",
["t"] = 1,
["auto"] = true,
["n"] = 0,
},
[1529] = {
["k"] = "m",
["n"] = 48,
},
[15407] = {
["k"] = "m",
["n"] = 0,
},
[252486] = {
["n"] = 5,
["k"] = "c",
["cover"] = 12,
},
},
["other"] = { [99] = { ["k"] = "m", ["n"] = 3 } },
}`;
  assert.deepEqual(stockMaterials(text), [12803, 1529]);
  assert.deepEqual(stockMaterials('BavvbScanDB = {}'), []);
});

test('hourlyPrices: a longer window when asked (30 days for the Stock chart)', async () => {
  const { DatabaseSync } = await import('node:sqlite');
  const { hourlyPrices, HISTORY_DAYS } = await import('./addonPrices.mjs');
  const db = new DatabaseSync(':memory:');
  db.exec('CREATE TABLE snapshot_houses (t INTEGER, house INTEGER); CREATE TABLE prices (item INTEGER, house INTEGER, t INTEGER, lowest INTEGER, median INTEGER, cheapest15 INTEGER, units INTEGER, listings INTEGER)');
  const now = 100 * 86400, old = now - 20 * 86400;
  for (const t of [old, now]) { db.prepare('INSERT INTO snapshot_houses VALUES (?, 111)').run(t); db.prepare('INSERT INTO prices VALUES (5, 111, ?, 1, 1, 50, 1, 1)').run(t); }
  assert.deepEqual(hourlyPrices(db, 111, now, [5]).times, [now]);
  assert.deepEqual(hourlyPrices(db, 111, now, [5], HISTORY_DAYS), { times: [old, now], items: { 5: [50, 50] } });
});
