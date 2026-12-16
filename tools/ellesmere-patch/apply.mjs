// Puts the BavvbBuffOrder hooks into the installed EllesmereUI AuraBuff Reminders (personal use; Josh, 2026-12-15).
// Lines of our own only, each ending in "-- BavvbBuffOrder patch":
//  - EUI_AuraBuffReminders_Refresh.lua: a marker at the top, and BavvbBuffOrderSort(missing) before the icons are
//    drawn (your order).
//  - EUI_AuraBuffReminders_Collect.lua: a marker, and BavvbBuffOrderRows(...) at the end of the out-of-combat layout
//    (raid buffs / self buffs / consumables rows).
//  - EUI_AuraBuffReminders_Icons.lua: a marker, and BavvbBuffOrderRows(...) at the end of the combat icons' layout.
// Also copies addon/BavvbBuffOrder into the AddOns folder. Run after every EllesmereUI update, then /reload. Safe to
// run twice. Checks every hook point first and stops with an error, changing nothing, if EllesmereUI changed one.
import fs from 'node:fs'
import path from 'node:path'
import { fileURLToPath } from 'node:url'
const here = path.dirname(fileURLToPath(import.meta.url))
const ADDONS = process.env.WOW_ADDONS || 'F:/World of Warcraft/_forever_/Interface/AddOns'
const DIR = path.join(ADDONS, 'EllesmereUIAuraBuffReminders')
if (!fs.existsSync(DIR)) throw new Error(`EllesmereUI AuraBuff Reminders not found: ${DIR}`)
const MARK = '-- BavvbBuffOrder patch'

// file, its top marker, and its hooks: the call goes on the line after `after` (found exactly once) unless `id` is
// already in the file
const PATCHES = [
  {
    file: 'EUI_AuraBuffReminders_Refresh.lua',
    top: 'BavvbBuffOrderPatched = true',
    hooks: [{
      id: 'BavvbBuffOrderSort(missing)',
      after: '    EABR.HandleAppearSounds(missing)',
      line: '    if BavvbBuffOrderSort then BavvbBuffOrderSort(missing) end',
    }],
  },
  {
    file: 'EUI_AuraBuffReminders_Collect.lua',
    top: 'BavvbBuffOrderRowsPatched = (BavvbBuffOrderRowsPatched or 0) + 1',
    hooks: [{
      id: 'BavvbBuffOrderRows(allIcons',
      after: '    ResizeAnchorCentered(totalW, iconH + textH)',
      line: '    if BavvbBuffOrderRows then BavvbBuffOrderRows(allIcons, iconAnchor, p, sz, iconH, EABR._providerCastVisible and EABR._providerCastBtn, false, false) end',
    }],
  },
  {
    file: 'EUI_AuraBuffReminders_Icons.lua',
    top: 'BavvbBuffOrderRowsPatched = (BavvbBuffOrderRowsPatched or 0) + 1',
    hooks: [{
      id: 'BavvbBuffOrderRows(combatActiveIcons',
      after: '        if f._hunterTracking then PaintHunterTargetIcon(f, f._hunterTracking) end\n    end',
      line: '    if BavvbBuffOrderRows then BavvbBuffOrderRows(combatActiveIcons, combatAnchor, p, sz, iconH, EABR._providerCastBtn, true, reserveSlot) end',
    }],
  },
]

// check everything before writing anything
const plans = []
for (const p of PATCHES) {
  const file = path.join(DIR, p.file)
  if (!fs.existsSync(file)) throw new Error(`${p.file} not found: EllesmereUI changed its files, the patch needs a look (nothing changed)`)
  const raw = fs.readFileSync(file, 'utf8')
  const nl = raw.includes('\r\n') ? '\r\n' : '\n'
  let lua = raw.split('\r\n').join('\n')
  const todo = []
  for (const h of p.hooks) {
    if (lua.includes(h.id)) continue
    const n = lua.split(h.after).length - 1
    if (n !== 1) throw new Error(`${p.file}: the line it hooks was found ${n} times, expected 1: EllesmereUI changed this file, the patch needs a look (nothing changed)`)
    todo.push(h)
  }
  plans.push({ p, file, nl, lua, todo, top: !lua.includes(p.top) })
}

// our addon, kept in step with the repo
const src = path.join(here, '..', '..', 'addon', 'BavvbBuffOrder')
const dst = path.join(ADDONS, 'BavvbBuffOrder')
fs.mkdirSync(dst, { recursive: true })
for (const f of fs.readdirSync(src)) fs.copyFileSync(path.join(src, f), path.join(dst, f))
console.log('Copied BavvbBuffOrder to the AddOns folder.')

for (const { p, file, nl, todo, top } of plans) {
  let { lua } = plans.find(x => x.p === p)
  if (!todo.length && !top) { console.log(`${p.file} is already patched.`); continue }
  for (const h of todo) lua = lua.replace(h.after, h.after + '\n' + h.line + ' ' + MARK)
  if (top) {
    const lines = lua.split('\n')
    const first = lines[0].startsWith('if EUI_CLIENT_BLOCKED') ? 1 : 0
    lines.splice(first, 0, p.top + ' ' + MARK)
    lua = lines.join('\n')
  }
  fs.writeFileSync(file + '.tmp', lua.split('\n').join(nl))
  fs.renameSync(file + '.tmp', file)
  console.log(`Patched ${p.file}.`)
}
const ver = (fs.readFileSync(path.join(DIR, 'EllesmereUIAuraBuffReminders.toc'), 'utf8').match(/## Version: (\S+)/) || [])[1]
console.log(`EllesmereUI ${ver}. Now /reload in game.`)
