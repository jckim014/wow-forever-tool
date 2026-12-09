// recipe-game.json in the data root: the game's own version of every recipe BavvbScan's recipe check found different
// from the app (addon/BavvbScan/RecipeCheck.lua, BavvbScanDB.recipeCheck.game; Josh, 2026-12-08: Forever pushes silent
// hotfixes). The shuffle app reads it from the linked auction data folder and uses these recipes in place of Wowhead's
// (app/src/gamerecipes/apply.ts). Kept for good: a recipe stays when the app has caught up (else the app would fall back
// to Wowhead's numbers); per recipe the version seen most recently first wins, from any account. Written by the hourly
// sync and Forever Market's Crafting Refresh, through updateLedger (ledger.mjs).
import fs from 'node:fs';
import path from 'node:path';

const list = (x) => (Array.isArray(x) ? x : x && typeof x === 'object' ? Object.values(x) : []);

/** Pure: one parsed BavvbScan.lua -> { recipeId: record } as the addon saved them. */
export function recipeGameFrom(saved, account) {
  const out = {};
  const g = saved?.BavvbScanDB?.recipeCheck?.game;
  if (!g || typeof g !== 'object') return out;
  for (const [k, r] of Object.entries(g)) {
    const id = Number(r?.recipe ?? k);
    if (!Number.isInteger(id) || !r || typeof r.t !== 'number') continue;
    const reagents = list(r.reagents).map((x) => list(x)).filter((x) => Number.isInteger(x[0]) && typeof x[1] === 'number')
      .map(([item, qty, name]) => (typeof name === 'string' ? [item, qty, name] : [item, qty]));
    if (typeof r.qtyMin !== 'number' || typeof r.qtyMax !== 'number') continue;
    out[id] = {
      t: r.t, name: String(r.name ?? ''), profession: String(r.profession ?? ''),
      product: Number.isInteger(r.product) ? r.product : null, qtyMin: r.qtyMin, qtyMax: r.qtyMax, reagents,
      ...(r.char ? { char: String(r.char) } : {}), account,
    };
  }
  return out;
}

/** Pure: the file's recipes merged with new records (a recipe's newer record wins). Returns { recipes, changed }. */
export function mergeRecipeGame(old, records) {
  const recipes = { ...(old || {}) };
  let changed = 0;
  for (const [id, r] of Object.entries(records)) {
    const cur = recipes[id];
    if (cur && cur.t >= r.t) continue;
    recipes[id] = r;
    changed++;
  }
  return { recipes, changed };
}

/** Merges `records` into <file>; writes only when something changed. Returns the number of recipes added or updated. */
export function updateRecipeGame(file, records, now = Date.now()) {
  let old = {};
  if (fs.existsSync(file)) {
    const f = JSON.parse(fs.readFileSync(file, 'utf8'));
    if (f.format !== 'bavvb-recipe-game' || f.version !== 1) throw new Error(`${file}: format ${f.format} v${f.version}, expected bavvb-recipe-game v1`);
    old = f.recipes;
  }
  const { recipes, changed } = mergeRecipeGame(old, records);
  if (!changed) return 0;
  fs.mkdirSync(path.dirname(file), { recursive: true });
  const text = JSON.stringify({ format: 'bavvb-recipe-game', version: 1, written: Math.floor(now / 1000), recipes }, null, 1);
  fs.writeFileSync(file + '.tmp', text);
  fs.renameSync(file + '.tmp', file);
  return changed;
}
