// SharedCrafts.lua in the BavvbScan addon folder: the crafts recorded on every account (their crafting books), so
// BSCost on one account knows what the units crafted on the other cost (Josh, 2026-12-07: he crafts on one account and
// mails the goods to the other to post). WoW keeps each account's saved data apart and addons can't write files, so
// the PC copies them: Forever Market's Crafting Refresh and the hourly sync, right after the ledger copy (same parsed
// books). The AddOns folder is shared by both accounts; WoW reads the file at login or /reload.
// The addon merges it with its own book (Book.lua Core.mergeCrafts; a record = character GUID + record id).
import fs from 'node:fs';
import path from 'node:path';
import { ADDON_DIR } from './addonPrices.mjs';

/** A Lua string literal (GUIDs and faction names are plain ASCII; escaped anyway). */
const lq = (s) => '"' + String(s).replace(/[\\"]/g, (c) => '\\' + c).replace(/[\x00-\x1f]/g, (c) => '\\' + c.charCodeAt(0)) + '"';

/** Pure: ledger entries (any kinds) -> Lua text with the craft records, oldest first. */
export const craftsOf = (entries) => entries
  .filter((e) => e.kind === 'craft' && e.product != null && e.made > 0 && typeof e.t === 'number' && e.id != null)
  .sort((a, b) => a.t - b.t);

/** paid (paidCosts.mjs, Josh 2026-12-11): Map(craftKey -> what the craft's reagents were paid, null = unknown). Each
 *  record: c = the market cost /bsf showed at craft time (BSCostNow), pc = the paid cost (BSCost). A craft recorded by
 *  BavvbScan 2.11+ carries both (cost = paid, costNow = market, paid = true); older ones only the market cost. */
export function sharedCraftsLua(entries, now = Date.now(), paid = null) {
  const crafts = craftsOf(entries);
  const out = [
    '-- Written by collector/sharedCrafts.mjs (Forever Market Crafting Refresh, hourly sync). Do not edit: it is replaced.',
    '-- Every account\'s crafts, for BSCost: g = character GUID, i = record id (text), t = time, p = product, m = units made,',
    '-- c = market cost of the craft at craft time, pc = what its reagents were paid (copper; none when unknown), f = faction.',
    'BavvbScanSharedCrafts = {',
    '  format = "bavvbshared", version = 1,',
    `  written = ${Math.floor(now / 1000)},`,
    '  records = {',
  ];
  for (const e of crafts) {
    const market = e.paid ? e.costNow : e.cost;
    const fromPc = paid?.get(`${e.guid ?? ''}|${e.id}`);
    const pcost = typeof fromPc === 'number' ? fromPc : e.paid ? e.cost : undefined;
    const c = typeof market === 'number' ? `, c = ${Math.round(market)}` : '';
    const pc = typeof pcost === 'number' ? `, pc = ${Math.round(pcost)}` : '';
    out.push(`    { g = ${lq(e.guid ?? '')}, i = ${lq(e.id)}, t = ${Math.floor(e.t)}, p = ${Number(e.product)}, m = ${Number(e.made)}${c}${pc}, f = ${lq(e.faction ?? '')} },`);
  }
  out.push('  },', '}', '');
  return out.join('\n');
}

/** Writes <dir>/SharedCrafts.lua atomically; returns the number of crafts. Throws if BavvbScan isn't in dir. */
export function writeSharedCrafts(entries, dir = ADDON_DIR, now = Date.now()) {
  if (!fs.existsSync(path.join(dir, 'BavvbScan.toc'))) throw new Error(`BavvbScan not found in ${dir}`);
  const text = sharedCraftsLua(entries, now);
  const file = path.join(dir, 'SharedCrafts.lua');
  fs.writeFileSync(file + '.tmp', text);
  fs.renameSync(file + '.tmp', file);
  return craftsOf(entries).length;
}
