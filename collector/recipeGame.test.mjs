import test from 'node:test';
import assert from 'node:assert/strict';
import fs from 'node:fs';
import os from 'node:os';
import path from 'node:path';
import { mergeRecipeGame, recipeGameFrom, updateRecipeGame } from './recipeGame.mjs';
import { parseSavedVariables, updateLedger } from './ledger.mjs';

const rec = (t, water) => `{ recipe = 10, sig = "s", t = ${t}, name = "Skycaller's Boots", profession = "Leatherworking", char = "Xria", product = 1, qtyMin = 1, qtyMax = 1, reagents = { { 2, ${water}, "Elemental Water" }, { 3, 4 } } }`;

test('recipeGameFrom reads the addon records', () => {
  const r = recipeGameFrom(parseSavedVariables(`BavvbScanDB = { recipeCheck = { game = { [10] = ${rec(100, 2)} } } }`), 'A1');
  assert.deepEqual(r, { 10: { t: 100, name: "Skycaller's Boots", profession: 'Leatherworking', product: 1, qtyMin: 1, qtyMax: 1, reagents: [[2, 2, 'Elemental Water'], [3, 4]], char: 'Xria', account: 'A1' } });
  assert.deepEqual(recipeGameFrom({ BavvbScanDB: {} }, 'A1'), {});
});

test('mergeRecipeGame: newer wins, kept otherwise', () => {
  const { recipes, changed } = mergeRecipeGame({ 10: { t: 200 }, 11: { t: 50 } }, { 10: { t: 100 }, 11: { t: 60 }, 12: { t: 1 } });
  assert.equal(changed, 2);
  assert.deepEqual(recipes, { 10: { t: 200 }, 11: { t: 60 }, 12: { t: 1 } });
});

test('updateLedger writes recipe-game.json from every account, newest version per recipe, only when changed', () => {
  const root = fs.mkdtempSync(path.join(os.tmpdir(), 'rg-'));
  const put = (acct, text) => {
    fs.mkdirSync(path.join(root, 'Account', acct, 'SavedVariables'), { recursive: true });
    fs.writeFileSync(path.join(root, 'Account', acct, 'SavedVariables', 'BavvbScan.lua'), text);
  };
  put('A1', `BavvbScanDB = { recipeCheck = { game = { [10] = ${rec(100, 2)} } } }`);
  put('A2', `BavvbScanDB = { recipeCheck = { game = { [10] = ${rec(200, 3)} } } }`);
  const file = path.join(root, 'recipe-game.json');
  const args = { wtfAccountDir: path.join(root, 'Account'), ledgerDir: path.join(root, 'ledger'), itemsFile: path.join(root, 'x.json'), recipeGameFile: file };
  assert.equal(updateLedger(args).recipeGame, 1);
  const f = JSON.parse(fs.readFileSync(file, 'utf8'));
  assert.equal(f.format, 'bavvb-recipe-game');
  assert.deepEqual(f.recipes[10].reagents, [[2, 3, 'Elemental Water'], [3, 4]]);
  assert.equal(f.recipes[10].account, 'A2');
  assert.equal(updateLedger(args).recipeGame, 0);
  // the account with the old version goes away from the addon: the file keeps the recipe
  put('A2', 'BavvbScanDB = {}');
  assert.equal(updateRecipeGame(file, {}), 0);
  assert.equal(JSON.parse(fs.readFileSync(file, 'utf8')).recipes[10].t, 200);
  fs.rmSync(root, { recursive: true, force: true });
});
