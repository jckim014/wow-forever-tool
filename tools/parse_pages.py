"""
Parse saved Wowhead Forever profession pages into app/public/game-data.json.

Game facts only: recipes (profession, skill, product, quantity made, reagents) and the items they touch
(name, vendor sell price, vendor buy price, and for crafted items quality, class and item level).
No economics, no prices from any market, and never Wowhead auction-house data: item fields are read
from a whitelist, so avgbuyout and similar fields on the page are never copied.

Input:  data/private/pages/*.html, one per profession, saved with Ctrl+S -> "Webpage, HTML only".
        Filenames are matched loosely: anything whose name starts with the profession name.
Output: app/public/game-data.json (committed; this is what the site serves)
Bind:   crafted products get items[id].bind from data/private/binding.json, written by tools/fetch_binding.py.
        New products missing from it are counted in a warning; run fetch_binding.py after this script.
Leveling: also writes app/public/leveling-data.json for the leveling planner: every recipe with skill colours
        (including enchants that create no item), its trainer cost, Wowhead source codes (6 = trainer), specialization,
        starter flag (data/config/leveling.json) and the recipe items that teach it. Recipe items are matched by name
        ("Pattern: <recipe>", "Plans: ...") against the auction collector's item names
        (F:/ForeverAuctionData/items.json, game data from Wowhead tooltips; --items to change), cached in
        data/private/recipe-items.json so a run without F: keeps the last match. Only items seen on the AH match,
        which is the point: the planner only buys recipes from the AH.

Run:
  python3 tools/parse_pages.py
  python3 tools/parse_pages.py --pages DIR --out PATH
Prints a summary and, when an older game-data.json exists, what changed (recipes added, removed, changed).

Parsing rules match build_forever_shuffle_sheet.py v2.5:
  * only recipes that create an item; a recipe whose product has no item data at all is skipped (warned)
  * creates = [item, min, max]; Wowhead writes 0 for single-item crafts on some recipes, so min/max of 0 means 1
  * crafted-item quality, class and level come from the page's crafted-items list (needed for disenchant bands)
"""
import argparse, glob, json, os, re, sys

ROOT = os.path.dirname(os.path.dirname(os.path.abspath(__file__)))
ap = argparse.ArgumentParser()
ap.add_argument('--pages', default=os.path.join(ROOT, 'data', 'private', 'pages'))
ap.add_argument('--out', default=os.path.join(ROOT, 'app', 'public', 'game-data.json'))
ap.add_argument('--items', default='F:/ForeverAuctionData/items.json')
ap.add_argument('--leveling-out', default=os.path.join(ROOT, 'app', 'public', 'leveling-data.json'))
args = ap.parse_args()

PROFS = ['Tailoring', 'Leatherworking', 'Blacksmithing', 'Engineering', 'Enchanting', 'Alchemy', 'First Aid', 'Cooking', 'Mining']
dec = json.JSONDecoder(); norm = lambda s: re.sub(r'[^a-z]', '', s.lower()); warnings = []

def find_page(prof):
    c = [f for f in glob.glob(os.path.join(args.pages, '*')) if f.lower().endswith(('.html', '.htm'))
         and norm(os.path.basename(f)).startswith(norm(prof))]
    c.sort(key=os.path.getmtime, reverse=True)
    if len(c) > 1: warnings.append(f'{prof}: {len(c)} matching files, used newest ({os.path.basename(c[0])})')
    return c[0] if c else None
pages = {p: find_page(p) for p in PROFS}
if any(v is None for v in pages.values()):
    sys.exit(f'Missing saved page(s) for: {", ".join(p for p, v in pages.items() if v is None)} in {args.pages}')

def listview(s, lid):
    for q in ('"', "'"):
        i = s.find(f'id: {q}{lid}{q}')
        if i >= 0: return dec.raw_decode(s, s.find('data: ', i) + 6)[0]
    return None

raw_items, crafted, recipes, all_recipes = {}, {}, [], []
for prof, path in pages.items():
    s = open(path, encoding='utf8', errors='replace').read()
    for m in re.finditer(r'WH\.Gatherer\.addData\(3, 16, ', s):
        for k, v in dec.raw_decode(s, m.end())[0].items(): raw_items.setdefault(int(k), v)
    R = listview(s, 'recipes')
    if R is None: sys.exit(f'{os.path.basename(path)}: no recipe data. Was it saved as "Webpage, HTML only" after the page fully loaded?')
    ci = listview(s, 'crafted-items')
    if ci is None: warnings.append(f'{prof}: no crafted-items list; nothing from it will be disenchantable')
    for c in ci or []: crafted.setdefault(c['id'], c)
    for r in R:
        if r.get('creates'): recipes.append((prof, r))
        all_recipes.append((prof, r))

BIND_CACHE = os.path.join(ROOT, 'data', 'private', 'binding.json')
binding = json.load(open(BIND_CACHE, encoding='utf8')) if os.path.exists(BIND_CACHE) else {}

def item_fields(i):  # whitelist: never copy avgbuyout or any other market field
    v = raw_items.get(i, {}); je = v.get('jsonequip') or {}
    d = {'id': i, 'name': v.get('name_enus') or f'Item {i}'}
    if je.get('sellprice') is not None: d['sell'] = je['sellprice']
    if je.get('buyprice') is not None: d['buy'] = je['buyprice']
    # Wowhead gives the price of a vendor's bundle of 5 (vials, drinks): its buy price is then exactly 20x the sell price
    # (a vendor buys back at a quarter of the unit price). Per unit = a fifth (Josh, 2026-12-05: Crystal Vial is 5s, not 25s).
    if d.get('buy') and d.get('sell') and d['buy'] == 20 * d['sell']: d['buy'] = d['buy'] // 5
    c = crafted.get(i)
    if c:
        for src, dst in (('quality', 'quality'), ('classs', 'class'), ('level', 'ilvl')):
            if c.get(src) is not None: d[dst] = c[src]
    return d

out_recipes, used = [], set()
for prof, r in recipes:
    cr = r['creates']; pid = cr[0]
    if pid not in raw_items and pid not in crafted:
        warnings.append(f'{prof}: {r.get("name")} creates item {pid}, which has no item data on the page; skipped'); continue
    lo = cr[1] if len(cr) > 1 and cr[1] else 1
    hi = max(cr[2] if len(cr) > 2 and cr[2] else lo, lo)
    reag = [{'item': i, 'qty': n} for i, n in r.get('reagents', [])]
    out_recipes.append({'id': r['id'], 'name': r['name'], 'profession': prof, 'skill': r.get('learnedat'),
                        'product': pid, 'qtyMin': lo, 'qtyMax': hi, 'reagents': reag})
    used.add(pid); used.update(x['item'] for x in reag)
# reagents of reagents are covered because every recipe's reagents are listed; DE materials come from config
items = {str(i): item_fields(i) for i in sorted(used)}
products = {r['product'] for r in out_recipes}
for i in products:
    if str(i) in binding: items[str(i)]['bind'] = binding[str(i)]
no_bind = sorted(i for i in products if str(i) not in binding)
if no_bind: warnings.append(f'{len(no_bind)} products have no bind type yet; run tools/fetch_binding.py')
data = {'source': 'Wowhead Forever profession pages (game data only)', 'professions': PROFS,
        'recipes': sorted(out_recipes, key=lambda x: (x['profession'], x['name'], x['id'])), 'items': items}

old = None
if os.path.exists(args.out):
    try: old = json.load(open(args.out))
    except ValueError: pass
os.makedirs(os.path.dirname(args.out), exist_ok=True)
json.dump(data, open(args.out, 'w'), separators=(',', ':'), sort_keys=True)
print(f'{len(out_recipes)} recipes, {len(items)} items -> {os.path.relpath(args.out, ROOT)} ({os.path.getsize(args.out) // 1024} KB)')
if old:
    O = {r['id']: r for r in old['recipes']}; N = {r['id']: r for r in data['recipes']}
    nm = lambda d, r: f'{r["profession"]}: {r["name"]}'
    for k in sorted(N.keys() - O.keys()): print('  +', nm(data, N[k]))
    for k in sorted(O.keys() - N.keys()): print('  -', nm(old, O[k]))
    for k in sorted(N.keys() & O.keys()):
        if N[k] != O[k]: print('  ~', nm(data, N[k]), '|', ', '.join(f for f in N[k] if N[k][f] != O[k].get(f)))
    oi, ni = old['items'], data['items']
    ch = [ni[k]['name'] for k in ni.keys() & oi.keys() if ni[k] != oi[k]]
    if ch: print(f'  items changed ({len(ch)}): {", ".join(sorted(ch)[:30])}{" ..." if len(ch) > 30 else ""}')

# ---------- leveling data ----------
PREFIX = {'Tailoring': 'Pattern', 'Leatherworking': 'Pattern', 'Blacksmithing': 'Plans', 'Engineering': 'Schematic',
          'Enchanting': 'Formula', 'Alchemy': 'Recipe', 'Cooking': 'Recipe', 'First Aid': 'Manual', 'Mining': 'Plans'}
RI_CACHE = os.path.join(ROOT, 'data', 'private', 'recipe-items.json')
lv_conf = json.load(open(os.path.join(ROOT, 'data', 'config', 'leveling.json'), encoding='utf8'))
starters = {i for ids in lv_conf['starter'].values() for i in ids}
excluded = {int(i) for i in lv_conf.get('excluded', {})}  # never used for leveling (e.g. quest recipes)
lv = [(p, r) for p, r in all_recipes if r.get('colors') and r['id'] not in excluded]
recipe_items = json.load(open(RI_CACHE, encoding='utf8')) if os.path.exists(RI_CACHE) else {}
if os.path.exists(args.items):
    ah = json.load(open(args.items, encoding='utf8')); by_name = {}
    key = lambda n: re.sub(r'[^a-z0-9]', '', re.sub(r'the', '', n.lower()))  # "Transmute: Arcanite", "Elixir of the Giants"
    for k, v in ah.items():
        m = re.match(r'^(Pattern|Plans|Recipe|Formula|Schematic|Manual): (.+)$', v.get('name') or '')
        if m: by_name.setdefault((m.group(1), key(m.group(2))), []).append({'id': int(k), 'name': v['name']})
    recipe_items, matched = {}, set()
    for p, r in lv:
        hits = by_name.get((PREFIX[p], key(r['name'])), [])
        if hits: recipe_items[str(r['id'])] = sorted(hits, key=lambda h: h['id']); matched.update(h['id'] for h in hits)
    for iid, sid in lv_conf.get('recipeItemAliases', {}).items():
        v = ah.get(iid)
        if v and v.get('name'):
            recipe_items.setdefault(str(sid), []).append({'id': int(iid), 'name': v['name']}); matched.add(int(iid))
    json.dump(recipe_items, open(RI_CACHE, 'w', encoding='utf8'), indent=0, sort_keys=True)
    left = sorted((h['name'], h['id']) for hs in by_name.values() for h in hs if h['id'] not in matched)
    print(f'Recipe items: {len(matched)} of {sum(len(h) for h in by_name.values())} AH recipe items matched to a recipe'
          f'{"; unmatched: " + ", ".join(f"{n} ({i})" for n, i in left) if left else ""}')
else:
    warnings.append(f'{args.items} not found; recipe items from the cache ({len(recipe_items)} recipes)')
lv_recipes, lv_items = [], set()
for p, r in lv:
    d = {'id': r['id'], 'name': r['name'], 'profession': p, 'colors': r['colors'], 'learnedat': r.get('learnedat'),
         'source': r.get('source') or [], 'reagents': [{'item': i, 'qty': n} for i, n in r.get('reagents', [])]}
    if r.get('trainingcost') is not None: d['trainer'] = r['trainingcost']
    if r.get('specialization'): d['spec'] = r['specialization']
    if r['id'] in starters: d['starter'] = True
    cr = r.get('creates')
    if cr:
        d['product'] = cr[0]; d['qtyMin'] = cr[1] if len(cr) > 1 and cr[1] else 1
        d['qtyMax'] = max(cr[2] if len(cr) > 2 and cr[2] else d['qtyMin'], d['qtyMin']); lv_items.add(cr[0])
    if str(r['id']) in recipe_items: d['recipeItems'] = recipe_items[str(r['id'])]
    lv_items.update(x['item'] for x in d['reagents']); lv_recipes.append(d)
missing_st = sorted(starters - {r['id'] for _, r in lv})
if missing_st: warnings.append(f'data/config/leveling.json starters not on the pages: {missing_st}')
extra = {str(i): item_fields(i) for i in sorted(lv_items) if str(i) not in items}
lv_data = {'source': 'Wowhead Forever profession pages (game data only)',
           'recipes': sorted(lv_recipes, key=lambda x: (x['profession'], x['name'], x['id'])), 'items': extra}
json.dump(lv_data, open(args.leveling_out, 'w'), separators=(',', ':'), sort_keys=True)
print(f'{len(lv_recipes)} leveling recipes ({sum("trainer" in r for r in lv_recipes)} trainer, {sum(r.get("starter", False) for r in lv_recipes)} starter, '
      f'{sum("recipeItems" in r for r in lv_recipes)} with a recipe item seen on the AH), {len(extra)} extra items -> '
      f'{os.path.relpath(args.leveling_out, ROOT)} ({os.path.getsize(args.leveling_out) // 1024} KB)')
for w in warnings: print('WARNING:', w)
