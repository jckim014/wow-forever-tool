// TSM groups and random-suffix counts (Josh, 2026-11-30: resist gear in the Speculation plan, one wallet per TSM
// group, Resist`NR and Resist`SR). Read only, from every account's TradeSkillMaster.lua.
//
// Random-suffix gear ("Mercurial Pauldrons of Nature Protection") shares its item ID with every other suffix of the
// same piece; TSM tells them apart by a bonus ID in the item string ("i:10163::1:12743"), and so does the Blizzard API
// (bonus_lists). TSM keeps the suffix in bags, bank, mailbox, auctions and group definitions, but its record of
// unopened mail between Josh's characters (pendingMail) has the bare item ID only.
import fs from 'node:fs';
import { parseSavedVariables } from '../collector/ledger.mjs';
import { tsmFiles, TSM_REALM } from '../collector/holdings.mjs';

/** Suffix bonus ID -> the words after "of" in the item's name (the mail ledger names pieces in full). Checked
 *  2026-11-30: TSM's Resist`NR group holds 12743, Resist`SR 12744, and every ledger purchase "... of Nature
 *  Protection" / "... of Shadow Protection" of those pieces matches. Add others here when a group needs them. */
export const SUFFIX_NAMES = { 12743: 'Nature Protection', 12744: 'Shadow Protection' };

/** "i:10163" -> { id: 10163, suffix: null }; "i:10163::1:12743" -> { id: 10163, suffix: '12743' } (several bonus
 *  IDs joined by "."); anything else (pets "p:...") -> null. */
export function parseItemString(s) {
  const p = String(s).split(':');
  if (p[0] !== 'i' || !/^\d+$/.test(p[1] ?? '')) return null;
  const n = Number(p[3] ?? 0) || 0;
  const bonuses = p.slice(4, 4 + n).filter((b) => /^\d+$/.test(b));
  return { id: Number(p[1]), suffix: bonuses.length ? bonuses.join('.') : null };
}

/** "Faction:id" or "Faction:id:suffix". */
export const pieceKey = (faction, id, suffix) => (suffix ? `${faction}:${id}:${suffix}` : `${faction}:${id}`);

/**
 * Items in a TSM group (and its subgroups), over every profile of every parsed file:
 * [{ id, suffix }] in first-seen order, each once. groups are paths as TSM stores them ("Resist`NR").
 */
export function groupEntries(dbs, group) {
  const out = new Map();
  for (const db of dbs) {
    for (const [key, table] of Object.entries(db ?? {})) {
      if (!/^p@.+@userData@items$/.test(key) || !table || typeof table !== 'object') continue;
      for (const [s, path] of Object.entries(table)) {
        if (path !== group && !String(path).startsWith(`${group}\``)) continue;
        const it = parseItemString(s);
        if (!it) continue;
        const k = `${it.id}:${it.suffix ?? ''}`;
        if (!out.has(k)) out.set(k, it);
      }
    }
  }
  return [...out.values()];
}

/**
 * Units of suffixed items per "Faction:id:suffix", over the places where TSM keeps the suffix (each character's bags,
 * bank, mailbox, auctions; guild banks; unopened mail too if an entry ever carries one). Characters in notCounted are
 * left out, as in the holdings.
 */
export function suffixCounts(dbs, notCounted = [], realm = TSM_REALM) {
  const skip = new Set(notCounted);
  const out = {};
  const esc = realm.replace(/[.*+?^${}()|[\]\\]/g, '\\$&');
  const charRe = new RegExp(`^s@(.+) - (Alliance|Horde) - ${esc}@internalData@(bag|bank|mail|auction)Quantity$`);
  const facRe = new RegExp(`^f@(Alliance|Horde) - ${esc}@internalData@(pendingMail|guildVaults)$`);
  const fix = (s) => Buffer.from(String(s), 'latin1').toString('utf8');
  const add = (faction, table) => {
    for (const [s, q] of Object.entries(table ?? {})) {
      const it = parseItemString(s);
      const n = Number(q);
      if (!it?.suffix || !(n > 0)) continue;
      const k = pieceKey(faction, it.id, it.suffix);
      out[k] = (out[k] ?? 0) + n;
    }
  };
  for (const db of dbs) {
    for (const [key, v] of Object.entries(db ?? {})) {
      if (!v || typeof v !== 'object') continue;
      let m = charRe.exec(key);
      if (m) { if (!skip.has(fix(m[1]))) add(m[2], v); continue; }
      m = facRe.exec(key);
      if (m) {
        for (const [who, t] of Object.entries(v)) {
          if (m[2] === 'pendingMail' && skip.has(fix(who))) continue;
          if (t && typeof t === 'object') add(m[1], t);
        }
      }
    }
  }
  return out;
}

/** Parsed TradeSkillMasterDB of every account, re-parsed only when a file changes. () -> [db]. */
export function tsmDbReader(wtfAccountDir) {
  const cache = new Map(); // file -> { t, db }
  return function read() {
    const out = [];
    for (const f of tsmFiles(wtfAccountDir)) {
      const c = cache.get(f.file);
      if (c && c.t === f.t) { out.push(c.db); continue; }
      try {
        const db = parseSavedVariables(fs.readFileSync(f.file, 'latin1')).TradeSkillMasterDB ?? {};
        cache.set(f.file, { t: f.t, db });
        out.push(db);
      } catch {
        if (c) out.push(c.db); // being written: the last good read
      }
    }
    return out;
  };
}
