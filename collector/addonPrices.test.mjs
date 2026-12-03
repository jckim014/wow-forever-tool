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
