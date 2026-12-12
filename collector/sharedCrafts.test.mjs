import { test } from 'node:test';
import assert from 'node:assert/strict';
import fs from 'node:fs';
import os from 'node:os';
import path from 'node:path';
import { sharedCraftsLua, writeSharedCrafts } from './sharedCrafts.mjs';
import { parseSavedVariables } from './ledger.mjs';

const entries = [
  { kind: 'craft', account: 'B', guid: 'Player-1-B', id: 'b-B-300-5', t: 300, product: 7, made: 4, cost: 400.4, faction: 'Alliance' },
  { kind: 'craft', account: 'A', guid: 'Player-1-A', id: 'b-A-100-2', t: 100, product: 7, made: 2, faction: 'Horde' }, // no cost
  { kind: 'post', account: 'A', guid: 'Player-1-A', id: 3, t: 200, itemID: 7, count: 2, faction: 'Alliance' },
  { kind: 'sale', account: 'A', id: 9, t: 250, item: 'x' },
  { kind: 'craft', account: 'A', guid: 'Player-1-A', id: 4, t: 150, product: 7, made: 0, faction: 'Alliance' }, // nothing made
];

test('sharedCraftsLua: only crafts that made something, oldest first, cost rounded or left out', () => {
  const lua = sharedCraftsLua(entries, 1_000_000);
  const v = parseSavedVariables(lua).BavvbScanSharedCrafts;
  assert.equal(v.format, 'bavvbshared');
  assert.equal(v.written, 1000);
  assert.deepEqual(v.records, [
    { g: 'Player-1-A', i: 'b-A-100-2', t: 100, p: 7, m: 2, f: 'Horde' },
    { g: 'Player-1-B', i: 'b-B-300-5', t: 300, p: 7, m: 4, c: 400, f: 'Alliance' },
  ]);
});

test('sharedCraftsLua: c = market cost, pc = paid (the PC\'s figure first, else a 2.11 record\'s own)', () => {
  const list = [
    { kind: 'craft', guid: 'G', id: 'old', t: 1, product: 7, made: 1, cost: 500, faction: 'Alliance' },               // before 2.11: cost = market
    { kind: 'craft', guid: 'G', id: 'new', t: 2, product: 7, made: 1, cost: 300, costNow: 450, paid: true, faction: 'Alliance' },
    { kind: 'craft', guid: 'G', id: 'pc', t: 3, product: 7, made: 1, cost: 300, costNow: 450, paid: true, faction: 'Alliance' },
  ];
  const v = parseSavedVariables(sharedCraftsLua(list, 1000, new Map([['G|old', 250], ['G|pc', 280], ['G|new', null]]))).BavvbScanSharedCrafts;
  assert.deepEqual(v.records.map((r) => [r.i, r.c, r.pc]), [['old', 500, 250], ['new', 450, 300], ['pc', 450, 280]]);
});

test('writeSharedCrafts: writes into the addon folder, refuses a folder without BavvbScan', () => {
  const dir = fs.mkdtempSync(path.join(os.tmpdir(), 'shared-crafts-'));
  try {
    assert.throws(() => writeSharedCrafts(entries, dir), /BavvbScan not found/);
    fs.writeFileSync(path.join(dir, 'BavvbScan.toc'), '');
    assert.equal(writeSharedCrafts(entries, dir), 2);
    assert.match(fs.readFileSync(path.join(dir, 'SharedCrafts.lua'), 'utf8'), /BavvbScanSharedCrafts = \{/);
    assert.ok(!fs.existsSync(path.join(dir, 'SharedCrafts.lua.tmp')));
  } finally {
    fs.rmSync(dir, { recursive: true, force: true });
  }
});
