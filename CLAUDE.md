# WoW Forever shuffle app

A web app for finding profitable crafting shuffles in WoW Forever (a Classic-era realm type). For every recipe it
compares the cost of the reagents with three exits for the crafted item: **vendor it**, **disenchant it**, or
**sell it on the auction house**. It replaces a Google Sheets workbook built by `tools/build_forever_shuffle_sheet.py`
(v2.5). The workbook's numbers are the reference: the app must reproduce them (see Parity).

The user is Josh. He uses this for discovery in analysis sessions with freshly pulled prices, not moment-to-moment
trading. He prefers direct, precise communication and honest assessment over validation.

## Hard rules

- **Never use Wowhead auction-house data** (`avgbuyout` or any market field on Wowhead pages). Josh considers it
  unreliable. Wowhead *game* data (names, vendor sell/buy prices, recipes, item level/quality) is fine.
  `tools/parse_pages.py` reads item fields from a whitelist; keep it that way.
- **`data/private/` is never committed.** The repo is public (GitHub Pages). It holds the raw Wowhead pages, the
  workbooks, Josh's exported edits and the parity reference. `.gitignore` covers it; check `git status` before commits.
- **Before changing the economic model or the design, show what will change and get a yes.** Routine UI and bug fixes
  don't need sign-off; changes to how a number is calculated do. When a rule changes, update the Model section here
  in the same commit.
- Josh handles some things manually on purpose. Don't add them unless asked: recipe source (trainer/vendor/drop),
  throughput and liquidity, disenchant edge cases, buy-side vs sell-side price spreads, deposits.

## Layout

```
tools/parse_pages.py            saved Wowhead pages -> app/public/game-data.json + leveling-data.json (committed)
tools/fetch_binding.py          products' bind type from Forever item tooltips -> game-data.json (cache in data/private/)
tools/export_workbook_edits.py  one-time: workbook edits -> data/private/edits-v2.5.json (import in the app)
tools/export_parity.py          calculated workbook -> data/private/parity-v2.5.json (test reference)
tools/auctionator_to_imports.py reference implementation of the Auctionator reader, to port to TypeScript
tools/crafted_check.mjs         "malleable check": prices, sales, cost of the essence pants and shoulders (.claude/skills/malleable-check)
tools/build_forever_shuffle_sheet.py  the spreadsheet builder (v2.5), kept until the app reaches parity
addon/BavvbScan/                Josh's own WoW addon: /bscan full AH scan -> SavedVariables\BavvbScan.lua (the price source);
                                mailbox ledger (Sales.lua); /bsf crafting window BSF (Window.lua; Craft next + notice in Crafting.lua; calculations in Model.lua; MailStock.lua, FavCore.lua);
                                merchant Buy for queue (VendorBuy.lua); skip chosen NPC dialogue (Gossip.lua);
                                prices for TSM incl. BSCost = what you paid for the reagents, BSCostNow = market, BSPaid = your purchase cost (PriceSource.lua + a private TSM patch in data/private/tsm-patch;
                                both accounts' crafts and paid lots via SharedCrafts.lua + PaidCosts.lua, written by collector/paidCosts.mjs,
                                and live between the two clients: crafts, purchases and stock in one common pool, CraftSync.lua);
                                crafting book: crafts, auction posts, vendor buys, own listings at the AH (Book.lua) -> the ledger;
                                recipe check vs the game on window open, big red warning, game's recipes used (RecipeCheck.lua)
addon/BavvbBuffOrder/           your order and rows (raid / self / consumables; tabs Buffs / Consumables) for EllesmereUI's AuraBuff Reminder icons, a
                                target per consumable (buys target - bags - this character's mail), items added by hand (ammo) + Auctionator "Consumables" list (/border, movable button);
                                works through tools/ellesmere-patch (lines of our own in three EllesmereUI files; re-run the
                                "Apply EllesmereUI patch" shortcut after every EllesmereUI update; originals in data/private)
collector/                      auction collector: cloud fetch (GitHub Actions) + PC sync to F:\ForeverAuctionData (see Collector)
.github/workflows/collect.yml   runs collector/collect.mjs, uploads snapshots as artifacts
market/                         Forever Market: local app for price trends and faction arbitrage (see Forever Market)
data/config/de-table.json       default disenchant table (Classic item-level bands), with material item IDs
data/config/defaults.json       default settings and the cooldown-craft rule
data/config/leveling.json       leveling planner: starter recipes per profession, recipe-item name aliases
data/private/                   git-ignored: pages/, workbooks, edits-v2.5.json, parity-v2.5.json
app/                            the web app (to be built: Vite + React + TypeScript + AG Grid Community)
docs/                           detail moved out of this file (read on demand, not imported): bavvbscan.md, collector.md,
                                forever-market.md, trade-tracker.md, session-log.md
```

**Size**: this file loads every session and must stay well under 150k characters (about 57k on 2026-12-03). Put new
detail in the matching `docs/` file and keep only a summary here. Link docs by plain path, never `@docs/...`
(an import loads at startup and counts toward the limit).

## Architecture

- **Game facts** come from `parse_pages.py` as one JSON: recipes (id, name, profession, skill, product, qtyMin,
  qtyMax, reagents[{item, qty}]) and items (id, name, sell, buy, and for crafted items quality, class, ilvl, and for products bind).
  `bind` ("pickup" / "equip" / "use" / "none") comes from `fetch_binding.py`: it reads only the bind line (after the
  `<!--bo-->` marker) of `nether.wowhead.com/forever/tooltip/item/<id>`, caches results in `data/private/binding.json`
  (which `parse_pages.py` also applies), and reports anything it can't read as unknown rather than guessing. Has
  `--selftest` with real tooltip excerpts. First run 2026-11-05: 2,024 products, 0 unknown; Josh spot-checked
  10 items (BoP, BoE, no bind) against the game/Wowhead and confirmed them.
  Everything is keyed by **item ID** (the workbook keyed by name).
- **Economics run in the browser** in one pure TypeScript module (`app/src/model/`): inputs are game data, config
  and the user's edits; output is one row per recipe plus the intermediates. No UI code in the model. It should
  recalculate everything in well under a second on edit.
- **Prices (BavvbScan, the main source since 2026-11-10)**: Josh's own addon (`addon/BavvbScan/`, copied by hand into
  `F:\World of Warcraft\_forever_\Interface\AddOns\`). At the AH, `/bscan` makes one full-scan request
  (`C_AuctionHouse.ReplicateItems`; at most one per 15 min from any addon), waits until the count stops growing and
  saves only complete scans as `BavvbScanDB.scan` (format "bavvbscan" v1, `items = { [id] = "count:buyout,..." }`).
  The app reads it with `app/src/prices/bavvbscan.ts` and the same p1/p2/p3 as Auctioneer (`pricesFromUnits` in
  `auctioneer.ts`): p1 = lowest buyout, p2 = unit-weighted median, p3 = average of the cheapest 15% of units after the
  **wall cutoff** (units over 5x the anchor = price at the cheapest 5% of units left out; Josh, 2026-11-14). Same code
  in `auctioneer.ts` and `collector/syncLib.mjs` (kept equal by `collectorSummary.test.ts`). Import and Link accept
  BavvbScan or Auctioneer files (or a zip), recognised by content. Auctioneer was the source 2026-11-06 to 11-10, now
  uninstalled; its reader stays. **Price history**: File > Keep price history in a folder saves every imported scan
  (zip + per-item json) in `data/private/price-history/` (`app/src/history/`).
  Full details (scan panel, timing, demo, Auctioneer fields and patches, history file format): `docs/bavvbscan.md`.
- **Prices (Auctionator)**: Josh drops `Auctionator.zip` (his SavedVariables, zipped) onto the page. Port
  `tools/auctionator_to_imports.py` to TypeScript (unzip with a small library such as fflate; Lua string unescape;
  minimal CBOR decoder). It yields per item ID: p1 = latest lowest buyout, p2 = median of the last 7 daily lows,
  p3 = lowest of those. Also keep a paste/CSV import with the same columns (item ID, name, p1, p2, p3) for other sources.
  Done in `app/src/prices/` (a bare Auctionator.lua is accepted too: the browser reads it as bytes, so it cannot be
  text-mangled). A price import replaces only `imports` (and `importsInfo`: source, time, count, shown in the toolbar);
  typed prices and other edits are untouched. **Linked file** (Josh, 2026-11-02): File > Link Auctionator.lua keeps
  the file handle in IndexedDB (`app/src/prices/linked.ts`, per browser, read-only access). When the app opens (after
  the edits have loaded) it re-imports the file if its lastModified changed since the last linked import; the toolbar's
  Refresh now also re-imports when the current prices came from elsewhere. No polling (WoW only writes SavedVariables on
  /reload, logout or exit). A realm chosen for a multi-realm file is remembered with the link. The Vitest suite runs the Python reference on the same synthetic zip when
  Python is available and requires identical rows.
- **Edits** (typed prices, vendor-buy curation, settings, Allow crafting, Use chains, DE table, imported prices, shopping list, favorites) are
  one JSON document in the `shuffle-edits` format (`format: "shuffle-edits", version: 1`, what
  `export_workbook_edits.py` writes), with Export/Import of a JSON file.
  Storage (decided with Josh, 2026-10-22): the primary store is a file on Josh's disk that he picks once (e.g.
  `data/private/shuffle-edits.json` or a OneDrive folder), auto-saved on every edit via the File System Access API
  (Chrome/Edge), with a visible save status. `localStorage` (one versioned key) is the fallback and cache, and the
  only store in browsers without that API. All storage goes through one module (load / save / status / choose
  location), so the backend can be swapped later (e.g. a cloud database) without touching the model or UI. Wrap
  storage access in try/catch.
- **Updates**: new Wowhead pages -> run `parse_pages.py`, then `fetch_binding.py` (fetches only new products), review the
  printed changes, commit `game-data.json`. Saved page filenames only need to start with the profession name.
  New prices -> drop the Auctionator zip in the app (no commit). Rule or UI changes -> code.

## Collector (Blizzard API auction history; started 2026-11-12)

Every WoW Forever US auction house's full listings, hourly, stored on Josh's F: drive for trend analysis, and the
background files his other tools read. **Full details: `docs/collector.md`** (read it before touching `collector/`).
- Houses: Josh's realm "CAMWOW US1 Realm 3 PvE" = **111 Alliance, 114 Horde, 117 Blackwater**. All 15 houses are
  collected (110/113 PvP, 119 RP Alliance; others by pattern) as background data only; his apps stay on 111/114.
- Cloud: `collector/collect.mjs` via `.github/workflows/collect.yml`, started every 30 min by a Google Apps Script
  timer (GitHub's cron never fires in this repo); snapshots as artifacts, failures email Josh. **The cloud run checks
  out only `collector/`**: a collector file importing from `market/` or elsewhere fails every run.
- PC: Windows task "Forever auction sync" (`collector/sync.mjs`, hourly at :55 and at logon) downloads snapshots to
  `F:\ForeverAuctionData\raw\`, writes summaries, `market.db` (SQLite), departures (sale estimate), `sales.json`,
  item names (`items.json`), the holdings log, the mail ledger and BavvbScan's `ApiPrices.lua`. Toasts on problems;
  log `F:\ForeverAuctionData\sync.log`. These run unattended; don't stop the background Node processes.
- Secrets: `data/private/blizzard-api.json`, `token-cache-key.txt`, `github-token.txt`; GitHub secrets
  `BLIZZARD_CLIENT_ID`, `BLIZZARD_CLIENT_SECRET`, `TOKEN_CACHE_KEY`.
- To answer questions about past trades, read the ledger (`F:\ForeverAuctionData\ledger\`); for ad-hoc price
  questions, `market.db` (`prices`, cheapest15 per hour).

## Forever Market (local app; steps 1-7 done)

A separate local app on Josh's PC (`market/`, no build step, Node http + node:sqlite, 127.0.0.1:5310) for price
trends, faction arbitrage, plans and holdings. Started from the Chrome bookmark `forever-market://open`, exits 10 min
after the last open tab. Tabs (on screen / code name): Price history / trends, Faction / faction, Cycles / timing,
Method check / check, Plan / plan, Portfolio / portfolio, Net worth / networth, Crafting / crafting. Houses shown: 111 and 114 only.
**Full details: `docs/forever-market.md`** (each tab's rules and Josh's decisions; read it before changing Market).
- Tests: `node --test market/*.test.mjs`. After editing `market/public/*.js`, check each with
  `node --input-type=module --check < file` (tests don't load them). Restart the server after server changes (an old
  server answers "not found" for new APIs).
- CSS classes start with `m`; new styles need values for both Light and Dark themes.

## Trade tracker (retired in practice 2026-11-16)

`app/trades.html` (code `app/src/trades/`, classes `t-*`), live at
https://jckim014.github.io/wow-forever-tool/trades.html, unused since the mail ledger replaced it; never remove it
unless Josh asks. Its data up to then is in `data/private/trades.json`. Full details: `docs/trade-tracker.md`.

## Model (must match the workbook)

All money is in copper (1g = 10000). "Blank" means unknown/unpriced, never zero.

**Recipes from the game** (Josh, 2026-12-08): for every recipe in `recipe-game.json` (linked auction data folder;
BavvbScan's recipe check via the sync, newest game version per recipe, never removed) the game's reagents, amounts,
qtyMin/qtyMax and product (if the app knows the item) replace Wowhead's before anything is calculated, Leveling
included (`app/src/gamerecipes/apply.ts`; `recipe.fromGame` keeps Wowhead's version for the card). Wowhead still
decides which recipes exist. Parity tests use the frozen data without it.

**Quantity made**: `(qtyMin + qtyMax) / 2` (the parser already maps Wowhead's 0 to 1).

**Price used for reagent cost** (per item): typed price, else vendor buy price if *Use vendor buy price* is on and the
item has a curated vendor buy price, else imported price if *Use imported prices* is on, else blank.
- Vendor buy price = Wowhead `buy`, unless the user's `vendorBuyOverrides` has the item (`null` = no vendor sells it).
  Wowhead lists nominal buy prices for many items nobody sells, so this is curated by hand.
  Wowhead's buy price for a vendor bundle of 5 (vials, drinks: buy exactly 20x sell) is divided by 5 in parse_pages.py
  (Josh, 2026-12-05: Crystal Vial 5s each, not 25s; 16 items).
**Price used for selling** (DE materials and crafted products): typed price, else imported price. Never a vendor price.
**Imported price**: the chosen column (1, 2 or 3; default 3, Josh 2026-11-06, meant for Auctioneer's average of the
cheapest 15%) for the item ID; 0 or blank counts as no price. Two sources (Josh, 2026-11-12, "meaning A"): the price
import (`edits.imports`, if *Use imported prices*) and the **API data** (newest collector summary for *API auction
house*, default 111, if *Use API prices*; same three columns: lowest, median, cheapest 15%). Where both have the item,
the newer wins: the import's scan time (`importsInfo.dataAt`, BavvbScan/Auctioneer) or else its import time, against
the API snapshot's time; a tie goes to the import. Where only one has it, that one. The price's source shows as
"imported" or "API". The API data is read from the linked auction data folder and never stored in the edits.

**Vendor side** (from game data): vendor value per craft = `round(sell x qtyMade)`; blank if the product has no sell
price. Reagents vendor value = sum of `sell x qty` over reagents with a sell price (count the ones without).

**Intermediates** (upstream make-vs-buy): every reagent that some recipe creates.
- Maker: the first recipe (profession order Tailoring, Leatherworking, Blacksmithing, Engineering, Enchanting, Alchemy,
  First Aid, Cooking, Mining; then page order) that is not a cooldown craft; if all makers are cooldown crafts, the
  first one, with Allow crafting defaulting to No. Cooldown crafts: name starts with "Transmute", or "Mooncloth".
- Craft cost (each) = sum of `qty x best cost of the sub-reagent` / qtyMade of the maker. Blank if Allow crafting is
  No, the maker's profession toggle is off, or any sub-reagent is unpriced.
- Buy price = the item's price used for reagent cost. Best cost = lower of buy and craft (ties: Buy).
  Source = Craft if craft < buy (or buy blank), else Buy.
- Loops: depth-first over intermediates in case-insensitive name order; a back edge prices that sub-reagent at its
  buy price (the workbook lists where). Chains of any depth otherwise resolve.

**Recipe costs**: buy all = sum of `qty x price used for reagent cost`; cheapest path = sum of `qty x best price`, where
best price is the intermediate's best cost for craftable reagents unless the recipe's *Use chains?* is No (then the
plain reagent price). Each is blank if any reagent is unpriced. Crafted inputs = the top-level reagents whose source is Craft.

**Disenchant**: a product is disenchantable if quality is 2/3/4 (Uncommon/Rare/Epic) and class is 2 (Weapon) or
4 (Armor). Its band is the first DE-table row with that quality, type (Weapon/Armor, or Any) and ilvl in range.
- Value per disenchant = sum over results of `chance x avg qty x selling price`, where avg qty = (min+max)/2; blank
  unless every result with chance x avg qty > 0 is priced.
- Expected DE value = value per disenchant x qtyMade x (1 - AH cut). (The workbook's Arcane Salvager multiplier was
  removed from the app, Settings and /bsf on 2026-12-13 at Josh's word; he will ask if he needs it back. Old Salvager
  settings in a save file are ignored without a warning.)

**AH exit**: AH value per craft = selling price of the product x qtyMade x (1 - AH cut). One AH cut (default 5%)
applies to DE materials and crafted items. Deposits and liquidity are not modeled. The AH exit does not apply to a
product that binds when picked up (Josh, 2026-11-05): AH value, AH profit and AH beats reagents are blank, it is never
the best exit and never labelled unpriced (like Disenchant for an item with no band). The AH price itself still shows.

**Profits**: profit for an exit = exit value - cheapest path; blank if either is blank.
**Best exit**: among the exits that apply (Vendor if the product has a sell price; Disenchant if it has a band; AH
unless the product is BoP), the priced one with the highest value; ties go Vendor, then Disenchant, then AH. If none is priced:
"No priced exit". Label any applicable exit that is unpriced: e.g. "Vendor (DE, AH unpriced)".
**Profit at best exit** = highest priced exit value - cheapest path.
**Beats reagents?** per exit: exit value > reagents vendor value. "Any exit" = Yes if any is Yes, else "No", or
"No (DE, AH unpriced)" when exits are unpriced.

Known workbook quirks to preserve or consciously change (ask): six same-name recipe pairs exist and are told apart
by recipe ID. Decided: the workbook matched items by name, so two items sharing a name shared one price row; the app
prices every item by its own ID (Josh, 2026-10-22). Parity differences this causes are listed in `parity.test.ts`.

## Leveling planner (started 2026-11-15; agreed with Josh step by step)

Cheapest route to level a profession with the app's prices. Pure code in `app/src/leveling/plan.ts` (tested in
`plan.test.ts` on a made-up profession); data in `app/public/leveling-data.json` from `parse_pages.py`.
- **Data**: every recipe with Wowhead skill colours [orange, yellow, green, grey] (incl. enchants that make no item),
  learnedat, source codes (6 = trainer), trainingcost, specialization, and `recipeItems` = recipe items seen on the
  AH, matched by name ("Pattern:/Plans:/Recipe:/Formula:/Schematic:/Manual: <recipe>", letters only, "the" dropped)
  against the collector's `F:\ForeverAuctionData\items.json` (cache `data/private/recipe-items.json`), plus
  `recipeItemAliases` in data/config/leveling.json for names that differ. Starters (known on learning the profession;
  Josh confirmed the list) are in the same file. 2026-11-15: 2,212 recipes, 466 trainer, 28 starter, 677 with an AH item.
- **Recipes used** (Josh): starters (free), trainer recipes (training cost) and recipes whose recipe item has a price
  (AH; vendor recipes count only this way; unseen = not available). Specialisation recipes and cooldown crafts (the
  model's rule: Transmute..., Mooncloth) are left out, and so are the recipes in leveling.json `excluded` (applied by
  parse_pages.py; 2026-12-06: the six Discolored Healing Potions, which need a quest though Wowhead says trainer).
- **More recipes** (Josh, 2026-11-19: BoP vendor recipes such as the Merchant's Favor ones, rep, drops): every other
  non-spec, non-cooldown recipe of the profession (incl. AH recipes with no price right now) is a candidate. Ticked
  ones (`edits.leveling.recipes`, save file) are used **free** (Josh values the Favor himself). Unticked candidates
  whose skill range can raise a level of the route are listed with "Saves" = gold saved by that one recipe with the
  rest of the route's recipes as chosen (no re-search of AH recipes; approximate), or "reaches N more levels" where
  the route stops; the route is chosen by the choosing score, the saving shown is gold. Candidates never make
  reagents for other recipes. Saves in Recipes to learn is now gold too (was the choosing score with the 1s/craft
  time cost); when removing a recipe leaves a gap, that comparison may use any AH recipe again.
- **Working Overtime** (legacy talent; Josh, 2026-11-19): checkbox + points (default 12, `OVERTIME_PTS`; Josh's
  tentative test result, the talent text says 20%), saved in `edits.leveling.overtime`. Adds flat points to a green
  chance, capped at 100%; orange/yellow stay 100%, grey 0%. Not confirmed how the game codes it (flat vs x1.2).
- **Chance of a point** at skill s: 1 below yellow, (grey - s) / (grey - yellow) up to grey (+ Working Overtime's
  points if on), 0 from grey; 0 before learnedat (starters: from 1). Classic community formula, not confirmed on Forever.
- **Actions**: a recipe, with each same-profession craftable reagent either bought (its reagent price) or crafted
  (one level; its ingredients at the model's best cost); every craft in the action rolls for a point. Other reagents
  at the model's best cost (so Allow crafting applies), no skill credit.
- **Choice per skill level**: lowest (max(0, cost - vendor value of the product) + 1s x crafts) / expected points.
  Profit at the vendor counts as 0 (else low chances look better); 1s per craft is Josh's time cost (2026-11-15:
  Tailoring 1-300 498 -> 370 crafts for +0.45g), only for choosing, never in the totals. Products count at vendor
  value by default (Josh); DE and AH exits are shown, not counted.
- **Recipes to buy**: greedy: add the AH recipe that lowers the total most (its price included), drop a trainer recipe
  that doesn't pay for its training cost, repeat. "Saves" = total without it - total with it.
- **Quantities**: the route is simulated with dice rolls (2,000 runs, seeded): expected crafts and the 90% amount
  (covers 9 runs of 10) per stretch; intermediates kept in stock between crafts. Totals = mean; safe total = 90% of
  whole-route runs. The amount to queue = max(90% amount, mean rounded up) (Josh: one clear number, details in a hover).
- **View** (tab "Leveling", `LevelingView.tsx`, classes `lv-`; leveling-data.json fetched on first open): profession,
  from / to skill, time per craft in silver (per browser, localStorage `wow-forever-shuffle:leveling`). Summary
  (expected, "Bad luck" = 9 in 10, recipes and training, crafts), Recipes to learn (skill, trainer / AH item, cost,
  saves), Route (skill range, recipe + crafted reagents, Craft = amount to queue, Gold = stretch total vendor-only
  (Josh), Cost each; then a grey band "If you sell what one craft makes" (divider before it): Vendor / AH / Disenchant
  (Josh's order) = what one craft brings back that way, plain text, the best of the three green (ties: Vendor, AH;
  Josh chose this over "green when it beats Cost each"), the profit or loss in a hover; Sold / day = our sale estimate for the product on the API house's faction, from sales.json). Money in the
  route without copper once there is gold. **The route on screen stays fixed** (Josh, 2026-11-16: it changed under
  him mid-session when the 10-minute API read brought a new snapshot): new prices replace it only if the route itself
  (stretches + recipes to learn) is unchanged, or within 20 s of planning (start-up loading); otherwise an amber bar
  "Prices have updated… Re-plan" and the old route keeps its old figures. Input changes re-plan at once. Kept in a
  module variable, so it survives tab switches, not a reload. Design history (Josh, 2026-11-15): profit/loss pills with a starred best
  exit, then plain pills, then red/green text were all rejected as hard to read; losses everywhere drowned the signal. Click a stretch: what to craft and buy, with
  amounts for the queued crafts. Shopping list for the whole route: every stretch's amounts summed plus the AH recipe
  items (exact item names), as an Auctionator import (same format as the Shopping view); items a vendor sells (curated
  vendor buy price) listed apart, not on the list.

## UI (what Josh wants)

The core is a clean, fast way to view and filter everything the Recipes tab shows.
- Recipes **List** (the main view; redesigned with Josh on 2026-10-22 after the workbook-style grid proved too
  wide to scan): one compact row per recipe (name with profession · skill · product underneath, best-exit badge,
  amber marker for unpriced exits, profit green/red, cost, return), sortable, with quick filters for search,
  profession, minimum profit at best exit and hiding unpriced rows. Clicking a row expands it in place into a
  two-column card: left = each exit's value and profit with a plain-language line on how it is worked out (best
  starred), plus item info; right = cost breakdown (each reagent's price and source, crafted reagents with one level
  of sub-reagents scaled to the quantity needed and the buy-instead comparison, cheapest path and buy-all totals,
  unpriced reagents; every craftable reagent always shows both Craft and Buy, with the ✓ on the one used, and a craft
  that is switched off still shows what it would cost, marked "off": Josh, 2026-10-23, reversing an earlier choice). This is the recipe drill-down that replaces the Chain view tab; its totals reconcile to the
  cheapest path (`app/src/model/detail.ts`, tested in `detail.test.ts`).
- **Exit switch** (toolbar: All · Vendor · Disenchant · AH, Josh, 2026-11-05; replaced the Vendor only checkbox of
  2026-11-01, `exitFigures` in `recipes/filter.ts`). All = best exit. Each single exit lists only recipes where that
  exit applies (Vendor: product has a vendor price; Disenchant: product has a DE band; AH: product isn't BoP) and judges
  them on that exit alone, as Vendor only did: Vendor lists only recipes whose product has a vendor price and judges
  them on the vendor exit alone. The Best exit column goes; Profit = vendor profit, Return = vendor value per craft;
  Min profit and Hide unpriced use vendor profit. Display and filtering only, no new calculation. Cost is deliberately
  still the cheapest path, so it can include AH-priced reagents (Josh chose this over a vendor-bought-only cost). The
  recipe card still shows all exits, and the Table keeps all its columns (the same row filter applies). Sorting by
  Return in this mode is how Josh browses by raw vendor sell value before he has real prices. Disenchant and AH work
  the same way with DE / AH profit and value.
- **Sale columns on every row** (Josh, 2026-11-23): List and Favorites rows show **<Faction> / day** (our estimate for
  the product on the API house's faction, sales.json; label from Settings' API house) and **TSM / day** (TSM region
  sold/day, sales.json's tsm part), both sortable (`SaleInfo` / `useSaleInfo` in RecipeList.tsx; "—" = no data
  loaded, grey 0 = none seen). Hidden on narrow screens. Our estimate undercounts expensive crafted gear (Josh sold
  ~6 Dawn Armor/day 11-20..23; the column said 2.8).
- **Hide BoP** (toolbar checkbox, Josh, 2026-11-05): hides recipes whose product binds when picked up, in any view
  (the AH view leaves them out anyway). The recipe card's Item line shows the bind type.
- **Recipe card links to Forever Market** (Josh, 2026-11-21): "Market ↗" after the product on the Makes line opens the
  item in Forever Market via `forever-market://item/<id>` (starts Market if needed; works only on Josh's PC; carries
  only the item ID), and a **Sold / day** line shows our sale estimate for the product (sales.json, API house's
  faction, last 7 days, same figure as the Leveling view and Market; "no estimate" without the auction data folder).
  No links on reagents or in the Prices view (Josh decided, 2026-11-23). Chrome asks
  "Open Windows Based Script Host?" on the first click: Josh ticked "Always allow jckim014.github.io..." (2026-11-21),
  which stopped it. Not used: the Chrome policy AutoLaunchProtocolsFromOrigins (needs admin under HKCU\Software\Policies
  and shows "Managed by your organization").
- Recipes **Table** (secondary, toolbar toggle): the full-column AG Grid view with collapsible groups, for sorting or
  filtering on any column. Loaded on demand. Revisit whether to keep it once the List has been used for a while.
- **Shopping** (Josh, 2026-11-10; `app/src/shopping/`, classes `shop-*`): "Add to shopping list" in the recipe card
  brings a recipe into the Shopping view with a number of crafts. Reagents of all chosen recipes are merged by item;
  each craftable reagent (an intermediate) is followed by its maker's ingredients as indented "or" lines, scaled to
  make the whole amount (crafts rounded up), both at full quantity. Ticked lines become an Auctionator shopping-list
  import string (`List^"Name";;;;;;;;;;;#;;qty^...`: 14 `;` fields, tier `#`, quantity last; format from Auctionator
  v345 `Source/Search/Advanced.lua`; importing an existing list name replaces that list), with Copy. Default ticks
  follow the cheapest path (Josh, 2026-11-10): where the model crafts the reagent (intermediate source Craft, and some
  chosen recipe has Use chains on) its ingredients are ticked and it is not; otherwise the reagent is ticked and its
  ingredients not. Items a vendor sells (curated vendor buy price) always start off. Ticks are local to the list and
  deliberately do not write back to Allow crafting (that switch only permits crafting; it can't force it, so a
  two-way link would disagree with the model). An item on several ticked lines is listed once with the total. Stored in `edits.shopping` (recipes + counts,
  ticks that differ from the default, list name); no effect on any calculation.
- **In-game crafting window** (default exit = the most profitable, 2.43; BavvbScan 2.x, Josh, 2026-12-03; was `CraftPanel.lua`, BSF since 2.31: `Window.lua`, `Crafting.lua`, `Model.lua`, `MailStock.lua`,
  `VendorBuy.lua`, pure logic in `FavCore.lua`): `/bsf` or docked beside the profession window. Tabs Crafts / Queue /
  Shopping, Craft next (makes a missing crafted reagent first, 2026-12-05), Buy for queue at merchants, Auctionator
  list with max prices; Shopping's "Crafted reagents: make / buy" switch (buy = no crafting in the whole window's costs). A big BATCH DONE /
  STOPPED notice with its own Craft next button when an order ends. Stock "(n)" after product names, `/bsf tips`
  (item tooltip, default off) and a Compact mode (2026-12-06). Reagent costs leave out cheap outliers (under half the
  price at the cheapest 5% of units) and the Queue/Shopping price the amounts to buy at depth (2.15, 2026-12-12). The margin
  is a % return on cost, with a per-recipe % in the Queue's Keep column (2.16). Crafts names carry cost now vs the 7-day average as a green/red % (2.17). the Stock tab keeps targets for gouge-prone materials and crafted epics across both accounts (2.19), material targets from per-epic covers in crafts, and Make list asks only for units listed under each max price (2.20); crafted names show "(held/target)" (2.21); a Stock on/off switch for Make list (2.22); cost with held units at what you paid beside today's (Crafts hover, Shopping total; 2.23); won mails still in the mailbox count at what was paid (2.24); paid cost cheapest first (2.25); Crafts profit at the cheaper of stock or buying, hover marks stock (2.26); Shopping uses your stock where it isn't dearer than buying, Get column for what to fetch (2.27; since 2026-12-13 units in the bags are always used first); Rune Thread bought on the AH at most 50s, not from a vendor (2.28). **UI overhaul done** (2.29 Model.lua; 2.30 the new window BSF, Window.lua: Crafts + detail panel, Queue, Stock, restyled notices; 2.31 /bsf opens BSF, the old window removed, Craft next/notice/dialogs in Crafting.lua; details in docs/bavvbscan.md). 2026-12-13: held counts green once a stock target is met (Crafts, Stock materials); Stock tab price chart for the clicked material (hourly cheapest 15%, dashed 7-day price, 3d/7d/14d/30d; 30 days from ApiPrices.lua `hist`, written by the sync for the Stock materials read from both accounts' saved targets). **Craft by craft** (2.32, 2026-12-14, Josh's design): Crafts = the next craft at its cheapest (your stock first at what you paid, then the cheapest listings) with Market cost and vs market beside it; Good for N = crafts one by one that keep the Keep %; one max price everywhere = the dearest unit those N crafts buy; the Queue walks its crafts on shared supplies ("At margin" column, click = set to N); stock is always used first wherever it is (the paid-vs-today rule is gone); price-band hovers (FavCore.walk/bands; details docs/bavvbscan.md). **What-if prices** (2.36, 2026-12-17): click a reagent's Each in the recipe panel to type a test unit price; that line, the bill total and the Your cost / Profit cards show it in amber (panel only: list, Queue, Good for, max prices stay real; cleared by Reset what-if or another recipe); the same for the sale (2.42, 2026-12-25): click the Sells for card, type an AH listing price for one before the cut, see it after the cut with the profit. **Queue claims** (2.38, 2026-12-20; Josh: crafting on both accounts at once, one ran short): each client sends what its Queue needs (CraftSync QF/Q); each queue uses its own account's units first and counts the other account's only less what that account's queue needs (Queue Get/Buy, Make list, Good for, Crafts costs; "(n)" and Stock still show the full pool); claims dropped at bye/offline/login; **planned buys** (UF/U): where both queues buy the same reagent, the one that started buying it first (ties: name order) prices at the cheapest listings, the other without that many of them (FavCore.skipCheapest; Queue depth, walk, Make list counts); AH units either account bought after the listings' time (scan or hourly data) come off too (purchase records, made at the mailbox, carry `bt` = won mail expiry - 30 days; Josh chose these records over an AH purchase hook); rollback tag checkpoint-pre-queue-claims. **Restock** (2.45, 2026-12-30): a button on Stock and Queue queues crafted goods up to their targets (shift-click = the full shortfall, else only crafts that keep the Keep %) after asking the other account for fresh counts; **Sync** in the title bar; shift-click Restock also remakes the Auctionator list at full amounts (2.46, 2026-12-31). A craft is never saved as making more than the game says the recipe can (2.39, 2026-12-20: two Stormshroud crafts saved x2 halved BSCost). Priced from the character's own
  /bscan, `ApiPrices.lua` (sync) filling gaps; recipes from `Favorites.lua`, which the app writes
  (`app/src/ingame/`, File > Link game addon folder). Crafting uses Blizzard's own calls (Josh's ToS line).
  Tests: `app/src/ingame/parity.test.ts` runs FavCore/Model/Crafting/Window in fengari against the app's model.
  **Full details: `docs/bavvbscan.md`** (read it before changing the addon).
- **Favorites** (Josh, 2026-11-12; `app/src/favorites/`, classes `fav-*`): a ☆ at the left of every List row stars a
  recipe into the group "Unsorted" (made at the top if missing); a second click unstars it. The recipe card has a
  Favorites picker (Not in Favorites / a group / New group…). The Favorites tab (between List and Table) shows named
  groups as collapsible sections with the List's own rows and cards. One group per recipe (Josh's choice). Groups and
  recipes are in Josh's own order, arranged by dragging the ⠿ grips (a recipe onto a row or another group's header; a
  group onto another group's header). Clicking a column sorts every group by that column and turns recipe dragging off
  until "Your order". Only the search box and the Exit switch apply there (a single exit shows blank figures rather
  than hiding a favorite); Min profit, Hide unpriced, Hide BoP and the profession chips don't, so a favorite never
  disappears because its price moved. Deleting a non-empty group asks first and unstars its recipes. Stored in
  `edits.favorites` (groups: id, name, recipe IDs); collapsed groups are per browser (localStorage). No effect on any
  calculation.
- **API prices** (Josh, 2026-11-12; `app/src/apiprices/`, class `papi`): File > Link auction data folder
  (F:\ForeverAuctionData, read-only handle in IndexedDB key `auctionDataDir`). Read on open, every 10 min while open, on
  Refresh now and when the house changes; walks summary/YYYY/MM/DD newest first (up to 72 files) for the house.
  Toolbar: "API: <data time>, house 111, N items (age)" (amber after 3 h), then "Import: ..." (was "Prices:").
  Settings > Prices: Use API prices, Auction house (list of the 15 with guessed labels; only 111 confirmed).
- Prices, Intermediates, DE table and Settings views (details in Build plan steps 7-10); Auctionator drop zone;
  Export/Import of edits.
- **Fixed top rows** (Josh, 2026-11-12: the bar moved between tabs): row 1 = title, view tabs, save status + File;
  row 2 (`.statusbar`, always present) = messages left, API / Import / Linked / History right. Both identical on every
  tab. Each view's own controls come below: List/Table/Favorites share `.rfilters` (search, Exit; List/Table add Min
  profit, Hide unpriced, Hide BoP, count, then the profession chips); Prices has its own `.pfilters`. Don't put
  per-view controls back into rows 1-2.
- **File menu** (Josh, 2026-11-24, 88e1fcc: "so I know what's what"): three headed sections, Prices (Link scan file,
  auction data folder, Import a scan file once, Paste prices), Archive and game (price history folder, game addon
  folder), Your edits (save file, import/export). Each link item shows "Pick: <what to choose>" and "Now: <name>" /
  "Not linked" (Chrome gives only the name, not the path or account). No Auctionator wording anywhere in the UI;
  the readers still accept Auctionator/Auctioneer files dropped on the page.
- Money displayed as `1g 23s 45c`.
- User-entered prices are called **custom** in the UI (the model and the edits file keep the name `typed`/`typedPrices`).
  Cost lines in the detail card use dot leaders from the reagent name to its price; amounts in the card's columns are
  padded (`2s 04c`) so they line up; only top-level reagents have amounts in the price columns (they sum to the
  cheapest path), and each craftable reagent's ingredients are indented text with Craft/Buy badges (totals for the
  quantity needed; the Intermediates view also shows a switched-off craft cost, in grey; `potentialCraft` in `detail.ts`). The List has a sortable Skill column (hidden on phones); its columns form two groups, name + skill on the
  left and best exit + money on the right, with the spare width between them.

## Parity

`app` tests (Vitest) load `data/private/game-data-v2.5.json` (a frozen copy of the game data as of 9e862ab, so new
Wowhead pages don't break the test: it guards the calculations, not the data), `data/config/*`,
`data/private/edits-v2.5.json` and compare
against `data/private/parity-v2.5.json` (per recipe: buyAll, cheapest, vendorValue, deValue, ahPrice, ahValue,
profits, bestExit, craftedInputs; per intermediate: buy, craft, best, source). Tolerance 0.5 copper. Skip with a clear
message when the private files are missing. Every difference must be explained (e.g. name vs ID matching) before the
app is called done; report them to Josh rather than adjusting the reference.

## Build plan and status

Josh's way of working: one step at a time, stop after each for him to check, one commit per approved step.
He will view and test the app himself after the first pass (step 5); until then Claude verifies each step in a
headless Chrome (playwright-core with the installed Chrome, scripts kept out of the repo).
1. Model + Vitest parity tests: **done** (293337f). Known differences are listed in `parity.test.ts`.
2. Recipes grid: **done**. Result group (best exit, profit) sits right after Skill; money filters are in gold; groups start collapsed.
3. Edits storage: **done**. `app/src/storage/`: File menu (Import, Export, Create/Open save file, Stop saving), save
   status in the toolbar, newest `savedAt` wins between file and browser, an unreadable save file is never overwritten.
4. Auctionator import: **done**. Drop a file anywhere on the page (.zip/.lua prices, .csv prices, .json edits), or use
   File > Import Auctionator.zip / Paste prices; a realm picker appears when the file has several realms.
5. GitHub Pages workflow: **done** (`.github/workflows/deploy.yml`). First pass complete once pushed and live.
Next phase, in this order (same way of working: one step, stop, one commit):
6. Recipes List redesign with expanding detail cards (includes the drill-down): **done**, see UI section.
7. Settings view: **done**. Toolbar List · Table · Settings; `app/src/settings/`. Groups: Prices (vendor buy, imports,
   import column), Selling (AH cut), Crafting chains per profession.
   `edits.settings` keeps only values that differ from the defaults; each changed value shows its default and a reset.
   The cooldown-craft rule stays in `defaults.json`, not the UI.
8. Prices view: **done**. `app/src/itemprices/` (named so it isn't confused with the importer in `app/src/prices/`).
   One row per reagent, product and DE material (~2,400), all shown at first; usage tags; custom price in three
   g/s/c boxes; vendor-buy curation per reagent (Wowhead price / No vendor sells it / Other price); imported price;
   one "Price used" column (cost for a reagent, sale price otherwise, with a "sells for" line and a "Vendor ≠ AH" filter
   for the rare items where the two differ, i.e. vendor flips). Filters: search, usage chips, custom only, vendor buy
   edited, unpriced (for the item's use). Opening the view takes about a second (all rows have inputs).
9. Intermediates view: **done**. `app/src/intermediates/`. One row per intermediate (163): maker recipe (cooldown tag),
   level (crafting depth), Allow crafting switch (greyed when the profession's chain is off in Settings; an edit equal
   to the default is not marked, and switching back to the default removes the edit), buy / craft / best; click a row for its ingredients, loop and also-made-by
   notes. Filters: search, profession, Craft / Buy / Unpriced, crafting off. The per-recipe Use chains switch is in the
   recipe card's Cost section ("Craft reagents for this recipe when cheaper").
10. DE table editor: **done**. `app/src/detable/`. Bands grouped by item-level range; per band: results (material from
   the 24 known materials, chance %, min-max quantity, add/remove up to 3), note, value per disenchant at current sale
   prices (before the AH cut), recipes in the band; warnings when chances don't add to 100% or min > max.
   No structure editing (ranges, adding/removing bands), by Josh's choice. `edits.deTable` is the whole table while
   any band differs from the default, else null; a band shows "changed" by comparison, so the workbook's identical copy
   counts as unedited. Filters: only bands with recipes, changed only. Reset per band and for the table.

All ten steps are done and live (last: 7b3bbc4, 2026-10-23). Since then Josh uses the app and comes back with bugs
and iterations. Same way of working: show what will change (screenshots for UI), one change set, his check, one
commit; push only when he says. **The dated session log is in `docs/session-log.md`** (append a dated entry there at
sign off; read it when an old decision or finding matters).

**Where we left off** (2026-12-30): **BavvbScan 2.45: Restock + Sync** (pushed; copied to the WoW folder; Josh:
"i think its working correctly"; docs/bavvbscan.md "Restock and Sync"): Restock (Stock and Queue tabs, replaces Queue shortfall) tops crafted goods
up to their targets, counting both accounts' stock and queues, only the crafts that keep the Keep %; it asks the other
account for fresh counts first. Sync button in the title bar. Fixed: the 5-minute recount could overwrite a newer count.
Rollback: tag checkpoint-pre-2.45 + data/private/addon-backups/BavvbScan-pre-2.45.
Before that (2026-12-27, afternoon): **"crafted check"** built (project skill + tools/crafted_check.mjs; Open items):
price, sales and cost of the Leatherworking essence pants and shoulders. First run: shoulders and the essence both down on
the day; figures in docs/session-log.md.
Earlier the same day: talk only, no code changes. Josh still saw DE as the default exit on some recipes in BSF:
mostly BoE gear with no AH price right now (Open items, "No AH price -> DE"). He chose to leave it alone for now.
Before that (2026-12-26, end of day): a sale-rate comparison of the Leatherworking epic shoulders that need
Malleable Essence (talk only; figures in docs/session-log.md): Grimstitch and Wildstalker's Spaulders lead on both measures.
Earlier the same day: **BavvbScan 2.44** (pushed; copied to the WoW folder; not yet confirmed in game):
Rarity filter on BSF's Crafts tab, beside the Exit filter (one rarity at a time, read from the game).
Earlier the same day: **BavvbScan 2.43** (pushed; copied to the WoW folder; not yet confirmed in game): a
recipe with no exit picked is now judged on its most profitable exit (was Disenchant first); his own picks are kept.
Asked: sharing scans between all characters. Same account already shares (one scan kept, same faction only); between the
two accounts it isn't. Offered through the PC (Market's Crafting Refresh + hourly sync); Josh: "nevermind".
Before that (2026-12-25, afternoon): **BavvbScan 2.42** (5bd780c, pushed; copied to the WoW folder; Josh: "it
works"): click Sells for in the BSF recipe panel, type an AH listing price before the cut, see it after the cut with the
profit (UI section). Rollback: tag checkpoint-pre-2.42 + data/private/addon-backups/BavvbScan-pre-2.42.
Earlier the same day: talk only. Flask planning over the Christmas lull:
judge stock at today's cost, not what was paid; lean toward Natural Aggression, material price decides (details in
docs/session-log.md).
Before that (2026-12-24, just after midnight): **second hole in the mailed-units fix closed** (`mailedBetween`,
pushed; no addon change; 72.57g not yet confirmed in game). The essence read ~86g: 21 bought on John after John's last TSM
save and mailed on were still counted twice, which brought the 13 old lots back. Now 28 @ 72.57g, checked by hand; 419
crafts' paid costs changed (+142g in all).
Before that (2026-12-23, evening): **mailed units counted twice, fixed** (collector/paidCosts.mjs `mailedBetween`,
pushed; no addon change; Josh: "looks fixed"). The essence read ~89g on Simone: John's TSM file was from before 40 were
mailed, so both accounts counted them. Units that turn up on one account now come off the other's older count. Known gap:
sender saved first, receiver not yet = missing until the receiver's /reload and the next sync. Also explained: TSM's Smart
Avg Buy uses only that account's newest purchases; BSPaid pools both accounts and uses up the cheapest first.
Earlier the same day: **purchase cost fix + BavvbScan 2.41** (8e89133, pushed; copied to the WoW folder; "spent" records
not yet seen in game). TSM tooltip showed 80.11g for 40 Malleable Essences bought at 70.02g: 16 paid to Aisarra for patterns had
no record, and the PC dropped 13 of the new ones instead of the old. Now units missing from TSM for 7 days are dropped when
they left (paidCosts.mjs), and items handed to a merchant are recorded ("spent"). BSCost up ~32g each on the held
Grovekeeper Legguards and Outlaw's Collar. Offered, not taken: the addon tracking used lots live between PC writes. Rollback:
tag checkpoint-pre-2.41 + data/private/addon-backups/BavvbScan-pre-2.41. Details: docs/bavvbscan.md.
Before that (2026-12-22, afternoon): **BavvbScan 2.40** (e38e83a, pushed; copied to the WoW folder; not yet
confirmed in game): legs posted on John were missing from Simone's held counts. Fixed in CraftSync.lua: owned-auction
changes trigger a recount (plus rechecks at 10 s and 20 s while the AH is open), messages the game refuses are sent again, a
hello during the 5-minute count still gets the full list. Which fault hit him isn't proven. Rollback: tag
checkpoint-pre-2.40 + data/private/addon-backups/BavvbScan-pre-2.40. Same day TSM updated itself to 4.15.15: larger
text and taller rows in all its tables (his "mailbox font too big"; no setting; Shift-drag the window's resize handle
scales it), and it wiped the TSM patch, since re-applied (seen in the files at sign off).
Before that (2026-12-21, night): one collector run failed on a Blizzard 403; every run since succeeded.
Before that (2026-12-21, late): the Well Fed (food) icon was out of place because EllesmereUI 10.2.2
(auto-updated 12-20) had dropped the patch; re-applied with apply.mjs (hooks unchanged; originals *.v10.2.2.orig in
data/private/ellesmere-patch). Not yet confirmed in game after /reload (expected: food between Rumsey Rum and Greater
Mageblood, rows back). Swiftstrike Steak (food) and Swiftstrike Shot (ammo row) are separate keys, no mix-up.
Earlier the same day: **BavvbBuffOrder 1.2** (182d6ce, 1dcee0f, pushed; copied to the WoW folder):
/border window has tabs Buffs / Consumables and columns Bags · Mail · Buy · Target; the Shopping list buys target -
bags - this character's mail (TSM mail count or BavvbScan's mailbox look, the larger). Josh saw the first layout in
game and asked for the column order and spacing; the fixed layout is not yet seen. Rollback: tag
checkpoint-pre-border-1.2 + data/private/addon-backups/BavvbBuffOrder-pre-1.2.
Before that (2026-12-20, late): **BavvbScan 2.39** (fc36461, pushed; copied to the WoW folder; not yet seen
in game): Josh saw Stormshroud Shoulders at ~9g cost; two of John's crafts (18:00, 18:09) were saved as x2 (a product
posted in the moment the craft finished counted twice; the 18:09 cause not found), halving BSCost. Now a craft is never
saved over the game's most for the recipe (Book.lua, GetRecipeSchematic; built in the addon only, Josh's choice over the
web app); old records corrected at login / profession open; the two ledger lines on F: fixed by hand (backup beside
them). Rollback: tag checkpoint-pre-2.39 + data/private/addon-backups/BavvbScan-pre-2.39.
Earlier the same day: **BavvbScan 2.38, queue claims + planned buys** (87cbd7b, aeb3e09, 1f05c47,
b881acb, pushed; copied to the WoW folder; not yet seen in game). Josh crafts and buys on both accounts at once from
the shared pool and one ran short. Now each Queue uses its own account's units first and counts the other's only less
what that queue needs; where both buy a reagent, the one that started first prices at the cheapest listings and the
other skips them; units bought since the scan (purchase records, made at the mailbox) come off the listings (UI
section). Test steps given (Queue hover "Kept for other account's queue", /bsf sync lines). Rollback: local tag
`checkpoint-pre-queue-claims` + data/private/addon-backups/BavvbScan-pre-2.38 (say "roll back"). Josh regenerated the
push token "wow-forever-tool-push" (git saved it on his own push; the sync and timer tokens are separate and fine).
Before that (2026-12-19): 2.37, characters outside the sync pair greet nobody.

Before that (2026-12-17, evening): BavvbBuffOrder 1.1 (18b6f96, pushed, works in game): /border "Add item"
box for items EllesmereUI can't remind about (Swiftstrike Shot is ammo, no buff): a list-only row with a target for the
Shopping list. Offered, not taken: a low-ammo icon.

Before that (2026-12-17): **BavvbScan 2.36** (what-if unit prices in the BSF recipe panel; UI section)
built, copied to the WoW folder, pushed; not yet seen in game (test steps given: Flask of Natural Precision, Marefoil
at 1g -> 6g less). Choices to confirm when he reports: panel only, and cleared when another recipe opens (alternative
offered: keep a test price across recipes). Also a desktop shortcut "Claude - Forever" (PowerShell in the repo running
claude; he pins it to the taskbar himself). Asset clean-up resumed briefly (tally rebuilt 12-17, see Open items),
then paused again for the addon work. Later the same day (talk, no code): tier-piece sale check on 111 (only legs
ever listed, ~3 sales/day for the whole set; Wildstalker's departures half his own cancels, his 3 unsold; details in
docs/session-log.md) and TSM operations lost after updates (Open items).

Before that (2026-12-16): talk only. Tier slots at Aisarra Nightmeadow (saved Wowhead page): legs at Friendly + quest "Friendly Advice"; gloves / shoulders / boots need "further" Guardians of Hyjal rep and a chosen specialization, level not stated (offered: read the quest page if he saves it).

Before that (2026-12-15, late): BavvbScan 2.35 (Queue max price never under the dearest unit the queued crafts
buy; fixed Make list asking 11 of 30 Cured Rugged Hide; copied to the WoW folder, not yet seen in game: ask whether the
hide list now covers the Buy amount). New game data parsed and pushed (Blessed Moonwell Water, Drums of Glory). TSM min
price: his rule is a gold profit (9g at 100g+ cost, 5g under), given as `(bscost * 1.007 + ifgte(bscost, 100g, 9g, 5g))
/ 0.95`, not yet confirmed working in TSM. BavvbBuffOrder fully confirmed in game.

Before that (same day): Leatherworking tier legs, BavvbScan 2.34, BavvbBuffOrder (all pushed; details in
docs/session-log.md). Aisarra Nightmeadow sells 72 tier-set patterns (essence or Seal of Armorcrafting); Josh has the
9 LW leg patterns and starts crafting them (all same reagents, ~553g; only Wildstalker's Legguards seen selling on 111).
They are in Favorites.lua as group "LW tier legs", **edited by hand** in the WoW folder: the web app overwrites it if
he changes favorites or settings there. Josh wants to stop relying on the web app for this; BSF still gets its recipes
from the app's Favorites.lua (offered: build the list from known recipes in game, when he asks). BavvbScan 2.34: Stock
tab Raw list. BavvbBuffOrder (new addon + EllesmereUI patch, his choice over building a consumables addon): order and
rows confirmed in game, then names, targets and the shopping list too.

Before that (2026-12-14, late night): a Marefoil check, no code changes. Josh saw ~1,000 Marefoil "in stock" at
~1.78g (today's spiked price) in the BSF reagent hover and Queue cost. Ledger and CraftSync were fine (John's 9:16 PM
1,280 @ 1.225g reached Simone); a double count (TSM mail + saved mailbox look) was ruled out by his /run (TSM 87, mail
look 480, pool 567). Not reproducible after he crafted; his hover was correct afterwards. If it recurs: screenshot the
hover and run `/run local id=248823 local a,b,c,d=TSM_API.GetPlayerTotals("i:"..id) print("TSM",a,b,c,d,"mail look",(BavvbScanMailHeld(id)),"pool",BavvbScanHeld(id))`
at once. Crafts' costs need no fix: the PC recomputes pc hourly (the 2-5 PM Precision batch: 19.50g). TSM min for a
10% return after cut and deposits: `bscost * 1.17` (1.18 covers Ironfeather's 1.5% deposits). Before that, same night:
pricing and stock talk for Leatherworking (7-day data). Findings, all from
private scripts in data/private/raid-cycles/ (margins.mjs, gap24.mjs, reach.mjs, stockrate.mjs; reports/ there):
deposits are ~0.7% of cost even with ~3.5 cancels per sale, so "10% + deposits" = about `bscost * 1.17` as a TSM min;
cost + 11% is reached daily on most LW epics, short windows on Black Dragonscale Helm / Timbermaw, only 2 of 5 days on
Dawn Armor. Stock targets: Josh wants them on sales while listed, not total sales (biased by run-outs); cancels per
sale is a speed signal, not a volume one (my view, he accepted). Listed time couldn't be measured (TSM on-AH counts and
a post/cancel rebuild both unreliable), so **BavvbScan 2.33** records his own listings at the AH (Book.lua kind
"listed", copied to the WoW folder, not yet seen in game). **In about a week (~2026-12-21)**: switch stockrate.mjs to
the listed records and give him sold/day while listed and hours on the AH per sale per epic, vs his targets (5 each now;
7-day sales say Gauntlets / Warbear / Black Dragonscale / Devilsaur Leggings are under 2 days' cover). Before that
(same day, earlier): a personal sounding-board talk. Before that:
(2026-12-14, evening): **BavvbScan 2.32 built, copied to the WoW folder, awaiting Josh's in-game
report** (he will test and report later). Built from the cost redesign agreed with him today (mock-up
data/private/ui-mock/flask-cost.html; details docs/bavvbscan.md "Craft by craft"):
- Craft by craft (FavCore.walk): Crafts tab = the next craft at its cheapest (stock first at paid, then the cheapest
  listings) with Market cost / vs mkt / Good for columns; detail panel: next-craft cards, Keep % button, Market line
  (hover: from your stock yours vs market, then "Bought (you hold none)"), Good for line (hover: steps), reagents as a
  small bill (EACH / COST columns, have / need · max in the grey line, Next craft total), price-band hover per reagent.
- One max price everywhere = the dearest unit bought within the N crafts that keep the margin (Josh agreed over
  next-craft shared caps). Queue: crafts walked on shared supplies (cards and rows = walked cost at depth), "At margin"
  column (click = set to N), flagged only when not even the next craft keeps the Keep %.
- Stock always used first wherever it is (the paid-vs-today rule for stock outside the bags is gone; Josh: stock is a
  cost base). He reconfirmed paid cost, not today's price, for the margin test (don't raise that again).
- Make list: shift-click = full Buy amounts; the Queue reagent detail's "List all n" (Josh hit the 2.20 cut on old
  prices: Cured Rugged Hide 50 of 65 listed while 95 were under the max price).
- Window: minimize to the title bar, bottom-left resize grip, Craft next as a progress bar (cast fill + batch strip),
  Queue row hover = missing reagents for the queued count (old money hover behind QUEUE_ROW_TIP = "money"), click a
  Queue row to craft that recipe (missing crafted reagent first). Then a Details button on each Queue row: the recipe's card beside the queue, in the Queue tab (click again or × to hide).
Josh confirmed in game (before the later changes): Crafts columns, hovers, Good for, Keep %, Queue good-for/Set, Make
list caps; timing 176 ms first build after /reload, ~5 ms after. Not yet seen in game: the bill layout, List all /
shift-click, the five window changes. Explained (no change): BSCost uses the same paid-cost rules per craft, so it
reflects what he spent (estimates only for pre-12-05 products and no-record reagents); the Queue's profit includes
depth but not sell-side depth or deposits.
Also today: talk about his stockpile experiment (~4,000g of Leatherworking + Alchemy mats; session log).

Before that (2026-12-13, very last): talk only, a personal sounding-board talk; no code or data changes.

Before that (2026-12-13 late night): talk only, no code or data changes. Malleable Essence (5 per new raid BoE epic; ~20-30 listed): Josh decided not to speculate or hold stock ahead; he buys as needed and earns through crafting. His thesis (his value judgment, not re-argued): early high-value BoE crafts carry wide margins because capital requirements keep competition out, so the scarce input is gold, not essence. Sign the thesis is breaking: essence rising faster than the epic sale prices (= essence became the limited input; rethink crafting volume and expected margin, since a stockpile would have been only ~5 crafts anyway).

Before that (2026-12-13 night): **Arcane Salvager removed** (Josh: "completely remove", he'll ask
if needed): DE value no longer has a multiplier (his save file had it on, 1.1, so DE values drop ~9%); Settings group,
card mention and Favorites.lua `deMult` gone; FavCore.lua copied. Josh confirmed Craft next / BATCH DONE, the recipe
warning and the Stock tab work in play. Same evening, all pushed: Stock tab price chart, green held counts, Queue
crafts count box (b306c82, 6eae8a5).

Before that (2026-12-13 evening): Queue fixes from Josh's crafting session (ed09014, pushed at sign
off; both copied to the WoW folder; Josh: "works now"): units in the bags are always used, then stock elsewhere only
where paid at most today's price, then buy (Living Essence / Enchanted Leather had been listed to buy because they
were bought above today's price); BSF redraws again 1.2 s after a bag change (counts read before TSM caught up).
**Gold-leak audit** (Josh asked; no code changes): code read (FavCore, Model, Book lots) with no arithmetic bug found;
real results from the ledger via Market's Crafting code, Alliance since 12-05: 53,096g sales, 46,272g cost, 242g
deposits = +6,583g (12%), only Elixir of the Whale lost (-11.74g over 20); vendor-priced reagents genuine; units made
match 2,000+ crafts (Greater Arcane Elixir really 1.15, BSF assumes 1: conservative). Asked about the Arcane
Salvager (deMult 1.1 in his settings): he had it removed (above). Then the Dreamfoil
case: paused at his request (Open items). Audit scripts were in the session scratchpad only (fengari runner loading
FavCore.lua with the real Favorites.lua / ApiPrices.lua / SavedVariables; easy to rebuild).

Before that (2026-12-12 to 12-13): **/bsf UI overhaul done** (BavvbScan 2.21-2.31, 8b4d439 ..
f87065b, all pushed; every change copied to the WoW folder, copy log in docs/bavvbscan.md). Before it, 2.21-2.28:
"(held/target)" names, Stock on/off for Make list, paid cost beside today's, won mails at what was paid, paid cost
cheapest first, Crafts profit at the cheaper of stock or buying, Get column, Rune Thread on the AH at most 50s.
Overhaul (plan + mock-up data/private/ui-mock): 2.29 Model.lua (calculations); 2.30 BSF = Window.lua, one
movable/resizable window that takes Blizzard's profession window's place (TSM-style; BSF button on Blizzard's window;
opens/closes with the profession), tabs Crafts (search, chips, exit filter, resizable/reorderable columns, detail
panel, spike icon, queue strip) · Queue (Queue + Shopping merged: Revenue / Your cost / Profit cards, recipe rows,
reagents list + detail statement, big Craft next) · Stock; Arial Narrow; notices restyled; 2.31 /bsf opens BSF, old
window (CraftPanel.lua) removed, Craft next / BATCH DONE / dialogs in Crafting.lua. Same day after the switch (Josh's
decisions): "inventory" basis everywhere (stock at what you paid): Queue recipe rows (each reagent's saving split by
units used, rows add up to the cards), queued Crafts rows show the **average over the queued crafts** (I suggested the
next craft's cost; Josh: that would read as the current price and stop him crafting from his stock), and the Keep %
and max prices judged with inventory (market test offered, declined); a count box + Add on every Crafts row (the old
inline way); the Auctionator list in the Queue's reagent order (by name). Craft next / BATCH DONE, the recipe
warning and Stock confirmed working in play (12-13 night); more UI edits likely later.

Before that (2026-12-11 to 12-12): **paid cost + live common pool between the two clients**
(BavvbScan 2.11-2.14; 35d8f11, 7ba17ff, 3136a1e, 616a4b8, 50b8740, e82045c, all pushed; copied to the WoW folder;
TSM patch re-applied with BSCostNow and BSPaid). BSCost = what he paid (lots from the mail ledger, cheapest first since 2.25 (was FIFO),
`collector/paidCosts.mjs` -> PaidCosts.lua + SharedCrafts.lua `pc`; no-record units at today's price; his crafted
reagents at their own paid craft cost), BSCostNow = market, BSPaid = his purchase cost per unit held (TSM tooltip).
CraftSync.lua: Simone-Sharpe and John-Johnson share crafts, purchases and stock (recipe-file items) live by addon
whispers (no TSM sync, friends list or guild; nothing hidden from chat; no ping safety net, Josh's choices); /bsf shows
the pooled count; offline partner = last known stock; `/bsf sync` for status. Fixes from his tests: login check case,
a 3 s freeze per bag change (now slot/mail change detection + batched recount, measured 0.5-1 ms per 100 lookups),
bye sent on Logout press, TSM's unopened-mail gap filled from the saved mailbox look, hourly sync "database is not
open" (own handle; 00:56 run wrote 2224 crafts / 205 items). Explained: Flask cost climbing in a 64 batch (FIFO uses
the 12-10 expensive lots), 1c BSPaid gap between accounts (each uses its own today's price), simultaneous logout
(self-correcting at the next hello). Josh clears the stale Tailoring recipe flags himself (/run line given).
Details: docs/bavvbscan.md.

Before that (2026-12-10 evening): talk only, no code or data changes. Reversal of the earlier
debrief: the flask recipes turned out to be open to everyone, and Josh is the main crafter posting flasks, with
nobody undercutting him. He was happy and a little guilty: about his outburst earlier that day, and about not
deserving the luck. Then economics: derived demand, Ricardian rent and fixed proportions (when one reagent gets
cheaper, the limited reagent absorbs the gap and the product price holds); Marshall's scissors (cost sets price only
when supply can grow); "limited input" depends on the side (holder vs crafter). Still let him bring up investment
scoring, warning checks and the gaps rerun himself.

Earlier 2026-12-10: talk only. After raid launch Josh judged his moonshot bets failed (safe ones paid); the end-game
patterns moved into the new raids as random drops. He was discouraged (memory; now superseded by the flask news).

Before that (2026-12-08 night): **recipe check + auto-update** (50883a4, 5f1749f, pushed; BavvbScan
2.9 in the WoW folder). Josh: Forever pushes silent hotfixes often. Each profession window open compares the app's
recipes with the game (GetRecipeSchematic); a new difference = full-screen red notice + raid warning until OK (Josh:
"can't miss"; window open only, no re-checks while open). The game's version is used at once in /bsf, recorded, merged
by the sync/Crafting Refresh into F:\ForeverAuctionData\recipe-game.json, and used by the app in place of Wowhead's
(Model section). First run: 35 Leatherworking set recipes need less of one reagent than the 11-15 Wowhead pages; the
loop closed in game the same night ("now match"). Checked so far: Leatherworking (Simone's account), Alchemy (other
account); other professions get checked when first opened. Also explained: BSCost differs per character by design
(Dawn Armor: John holds 2 = their craft cost; Simone holds 0 = today's cost to make one). Details: docs/bavvbscan.md.

Before that (2026-12-08, day before raid launch): talk only. Recorded Josh's gut reads in
data/private/investment-calls.md (Revisions, 12-08, with house-111 prices as baseline): raid-recipe materials (Heavy
Thorium, Death Lotus, Marefoil, Demonsage) spike once the raid recipes are accessible; a temporary panic-sell dip at
launch if the recipes are rep-gated, recovering within the week; herbs now "fairly" valued (inflation from here, maybe a
last launch peak, small dump risk); decision: slow new investments, hold gold for opportunities. Unasked: which Heavy
Thorium (ore/bar; both recorded). Josh: "don't worry about it for now" on the clash between "fairly valued" and his
12-04 herb good prices (left standing); don't raise it again unless scoring needs it.

Before that (2026-12-07 evening): **BSCost across both accounts** (a6c1188, pushed; BavvbScan 2.7
copied to the WoW folder). Josh crafts on one account and mails the goods to the other to post; BSCost there fell back
to today's cost. Now Forever Market's Crafting Refresh (and the hourly sync) writes `SharedCrafts.lua` into the addon
folder with every account's craft records (`collector/sharedCrafts.mjs`); the addon merges it with its own book
(GUID + record id, own copy wins). Routine: /reload the crafting account, Refresh, /reload the posting account (mail
timing doesn't matter). Josh: "looks like its working". He weighed carrying the cost in the mail (all in game) and
chose to keep it out of game. Details: docs/bavvbscan.md. Also reran the price-gap chart (still pre-raid data).

Before that (2026-12-07): **price-gap chart** for Josh's alchemy "collect cheap, sell at a short peak"
pattern, private (`data/private/raid-cycles/`, README.txt there; not in the repo). `gaps.mjs` writes and opens
`gaps.html`: per alchemy product in his crafting book, hourly cost to make one vs sale price after cut (Alliance 111),
cost dips (one dot per dip; solid = a profitable 6-hour sell window came within 7 days), sell moments shaded (6-hour
median 10%+ above +-3.5 days), "listed near this cost" in crafts. Settings in config.json "gaps" (Josh agreed 6 h /
7 days / 10%, "may be modified"). Josh: "this is what I wanted". He wants a picture of the gaps, not a verdict: the
noise is the opportunity; dip length hardly matters (quantity does); sell side needs ~4-8 h around raid day.
`cycles.mjs` (verdict-style weekly report) is superseded, kept. Pre-raid data only so far; rerun after raid weeks.
Also: /bsf max prices explained (a flagged recipe under the margin, or with an unpriced reagent, sets no caps; the
THOROCKTHEBOLD account's /bsf margin is 10g per craft, the other account 10s).

Before that (2026-12-06 night): Forever Market's Crafting tab got a profession switch, collapsible
profession sections (header = profit and stock at cost) and click-to-sort columns with "↺ Your order" (4ae2eb3, pushed;
display only, details in docs/forever-market.md).

Before that (2026-12-06 evening): selling logic for crafted batches. Josh sells in batches and wants
TSM to hold a batch rather than post at a 10-20% loss in a severe drop (he waits out drops; floor near breakeven).
Built BavvbScan 2.6 (fd172b8, pushed): each craft records its cost as /bsf showed it; TSM price source **BSCost** =
average craft cost of the units held (newest crafts cover TSM's stock count; uncovered / pre-2.6 units at today's cost to
make one; Josh chose craft-time cost over FIFO paid cost). Suggested operation: min `bscost * 1.06` (breakeven after
the cut), below min "Don't post", normal `max(bsnow, bscost * 1.06)`, max `bshigh`. TSM patch extended: BSCost, and
TSM's tooltip Crafting Cost line replaced by "Your crafting cost" (BSCost, profit = BSNow x 0.95 - cost). Josh: works on
both characters. Found: TSM's own crafting list for John has 56 Alchemy recipes and no flasks, so TSM's line never
showed (cause unknown; not needed now). TSM deletes custom sources only for invalid names (not formulas), so a custom
source must not be named like a source (e.g. not `bscost`). Also: /bsf batch notice now 96% x 94% of the screen
(2c1b036, pushed). Later: Leveling planner leaves out the six Discolored Healing Potions (need a quest; `excluded` in
data/config/leveling.json, d6aae90, pushed). Talk: Alliance sales by hour (14 days) are a broad plateau 4-10 PM PT
(top 8 PM, low 3 AM); departures are filed at the later snapshot, so true timing is ~1 h earlier; peak = US time zones
overlapping.

Before that (2026-12-06): /bsf made smaller for Josh's crowded screen (4515b5b, pushed): "(n)" stock
after product names (TSM totals), one Profit line in the hover, `/bsf tips` item-tooltip switch (default off), Compact
button (moves the profession window off screen; /bsf draggable). Josh checked compact and dragging (compact mode removed with the old window in 2.31). Analysis talks (Alliance): raid-goods prices accelerated 11-30 to 12-02 (basket
~+10%/day) then stalled; Thanksgiving did not cut supply (fresh supply rose, demand rose faster; only Elemental Earth's
supply dipped); biggest winners Blindweed, Elemental Earth, Small Flame Sac; held Dreamfoil 1,290 at avg 20s 31c
(John's 2,335 at 37s 27c became ~610 Greater Arcane Elixirs sold). Crafts before the crafting book started (12-05
18:21 PT) count as opening stock; Josh declined back-filling estimated GAE crafts.

Before that (2026-12-05 late): Forever Market's Crafting tab reworked with Josh and pushed (ec2ffae);
he checked every step. Refresh works (his server had predated it). BavvbScan 2.5 (in the WoW folder): crafts no longer
recorded as 0.1 when the product is posted mid-batch. Crafting tab now: per unit sold in a period (Last 7 days default /
30 days / All): Current stock | Revenue each | (Cost each) | (Deposits each) | Profit each | Reposts per sale (TSM's
cancels + expiries ÷ units sold) | Cost each now | Margin now (minus Deposits each, like for like) | Worth now (after
the cut); FIFO kept, stock held when recording started priced at that hour's AH price (his 550-potion stockpile had
made kits look 1.5g cheaper); rows drag to reorder and hide. Full rules: docs/forever-market.md. Declined: a ledger
copy of TSM's cancel/expiry records (Market reads TSM's file directly). Market restarts: I stop the server myself
after server-side changes and tell him; he restarts it (memory).

Before that (2026-12-05 evening): tools for Josh's alchemy "prepare ahead, sell into raid night" plan: /bsf Craft next
makes a missing crafted reagent first (not yet confirmed in game), make/buy switch, BATCH notice; BavvbScan 2.3 prices
in TSM (private patch in data/private/tsm-patch); 2.4 crafting book into the ledger; vendor bundle-of-5 prices / 5;
warning-signs check (baseline before raids). Talks: no weekday cycle before launch; flask margins thin (1-3g) and track
herb cost; thesis = alchemy changes the buyer to raiders, edge = herb-price gap vs day-of crafters; his answers in
data/private/warning-signs/README.txt. **After 12-09**: warning checks; PvE vs PvP test (rerun
data/private/pvp-comparison: if PvE raid goods rise toward PvP, the gap was raid prep); offer to score his investment
calls (data/private/investment-calls.md) and a crate report; around mid-December offer the Crafting tab's per-raid-week
view (one line per week in a row's detail; noted, not built).

Shuffle app: Favorites and API prices shipped and live. Josh uses them with real scans and comes back with
iterations. BavvbScan is the price source for up-to-the-minute prices; its scan panel is in use
("looks good for now"; size/colours may be revisited). The in-game companion is parked (Open items). Still not
reported back: a paste of the Shopping view's string into Auctionator's in-game Import. If the list misbehaves in
game, check the term format in `app/src/shopping/list.ts` against `Auctionator/Source/Search/Advanced.lua` first.
- The app is used on desktop only (Josh, 2026-11-10): phone layout is not a concern (the view-switcher row is wider
  than a phone screen; leave it).
- Josh's setup (Chrome, live site): save file `data/private/shuffle-edits.json`; history folder
  `data/private/price-history/` (Auctioneer scans 2026-11-06 00:25 to 18:27 and 11-10 14:10, BavvbScan 11-10 14:55);
  linked file `F:\World of Warcraft\_forever_\WTF\Account\1120039#2\SavedVariables\BavvbScan.lua`.
- Scan routine (in game, on Xria, account 1120039#2): open the AH, `/bscan`, wait for the green "SCAN SAVED" panel and the ready-check
  sound (~2 min), click its Reload button (= `/reload`), then Refresh now in the app. Refresh is always safe (unchanged file = no-op; WoW rewrites the file on
  every /reload, which re-imports the same scan and history skips it). "Allow saving" in the toolbar = Chrome wants
  the history folder's OK again. At most one full-scan request per 15 minutes, from any addon, failed ones included;
  a request inside the window gets no answer. Diagnose with `/run print(C_AuctionHouse.GetNumReplicateItems())`
  (0 = the server sent nothing; Josh's `/dump` attempt gave a parse error, `/run print(...)` worked).
- Addon upkeep: the copy in `F:\World of Warcraft\_forever_\Interface\AddOns\BavvbScan\` is refreshed by hand after
  any change to `addon/BavvbScan/` (a `/reload` loads it, even new files and .toc changes). Record each copy in
  `docs/bavvbscan.md` (copy log, test harness notes). `.gitignore` ignores `*.lua` with an exception `!addon/**/*.lua`.
- History file names: Auctioneer scans use the server key `CAMWOWUS1Realm3PvE_Alliance`, BavvbScan uses the game's
  realm name `CAMWOW US1 Realm 3 PvE` (-> `CAMWOW_US1_Realm_3_PvE_Alliance`). Same realm; a future per-item price
  history view must treat them as one series. Not changed.
- Settings caveat from 2026-11-06: Josh's save file had import column 1 (stored before the default became 3) and
  Mining chains off; he was asked to pick column 3 and check Mining. If prices look like lowest buyouts, check this.
- Josh wants exact recent-scan prices, robust beyond the minimum: column 3 (average of the cheapest 15%). On his first
  scan, TSM's per-scan method was within a few % of it, so not worth switching. Offered, not taken: show units listed
  next to a price as a thin-market marker (27 of 490 app items on the AH had 1-3 units).

Open items to raise when relevant:
- **Sold away from the AH** (2026-12-30; Josh: "those cases are fine", don't raise it): TSM's listed counts change only while
  that account's AH is open, so a sale made away from it counts as held until then and Restock / Sync read it as in stock.
  Offered, declined: BavvbScan taking the item off at "A buyer has been found", and an "auctions last checked" time.
  Goods in the mail between the accounts count on neither (offered to count them, not taken).
- **2.44 check** (2026-12-26): ask whether the Rarity filter works and whether the buttons and count fit in a narrow window.
- **No AH price -> DE** (2026-12-27; Josh: "leave it alone for now, but remember this"): 2.43 works as built (installed copy
  matches), but the default exit is the most profitable *priced* one, so BoE gear nobody is listing shows DE (e.g. Grovekeeper
  Legguards: DE 42.75g, cost ~442g). It recalculates by itself once a scan or the hourly prices (after /reload) have an AH
  price; exits he clicked stay. Offered fix, not built: in `Core.exitOf`, an item that can go on the AH but has no AH price
  defaults to AH with the profit unknown (side effects: hidden by the Profitable filter unless starred; no profit or max
  prices in the Queue). Build only when he asks.
- **Half-typed reagent what-if** (2026-12-25, read in the code, not seen in game or told to Josh): a reagent's Each box
  still open when another recipe is clicked, or when the window redraws, may save its text by itself, onto the new
  recipe's reagent. The listing-price box (2.42) guards against this; give the reagent box the same guard with the next
  Window.lua change.
- **2.41 check** (2026-12-23, BSPaid fix; docs/bavvbscan.md "Units that left without a record"): ask whether the essence
  reads ~72.57g on Simone (28 held, 12-24; went wrong twice after mailing between accounts: if again, compare paidCosts.mjs
  `mailedBetween` / `missingUnits` with a hand count first), and whether his next pattern bought with essences shows in `/bscan book` ("spent").
- **2.40 check** (2026-12-22): ask whether Simone shows items posted on John (test: cancel, collect, repost with the AH
  open ~30 s). If one stays missing, compare TSM's own tooltip on John, then `/bsf sync` on both. Known TSM limits: posting
  and closing the AH at once, and cancelled auctions until the mailbox is opened.
- **TSM table text** (2026-12-22): offered, not taken yet: smaller table text as part of the private TSM patch.
- **Collector 403** (2026-12-21): a single failure; runs were clean through 12-22 22:10 UTC. Only if it recurs: one
  retry after a pause on a 403 (offered, not built).
- **EllesmereUI patch re-applied** (2026-12-21): ask whether the food icon and rows are right after /reload; if
  not, ask for a screenshot of the icons and /border.
- **BavvbBuffOrder 1.2** (2026-12-21): ask whether the new spacing looks right and the Mail / Buy numbers match his
  mailbox (amber Bags = the mail covers it).
- **2.39 check** (2026-12-20): ask whether John's /reload printed "2 crafts corrected ... Stormshroud Shoulders x2 -> x1"
  and the shoulders' BSCost reads ~19.7g. If "capped" crafts keep appearing, find the second cause (the 18:09 one).
- **2.38 in-game report** (2026-12-20): ask how crafting on both accounts went (Buy counts, "Kept for other account's
  queue", Planned buys in /bsf sync). Known limits: claims update when the Queue is worked out (stale = buys a bit
  more); this account's own purchases count off the listings only after the mailbox; purchase time assumes won mails
  last 30 days. If buggy: roll back to the checkpoint tag. Offered, not built: an AH purchase hook (Josh chose the
  mailbox records).
- **TSM operations unassigned after TSM updates** (2026-12-17): Josh works around it by hand and will say if it
  continues; don't raise it before. Cause not found (TSM keeps bad strings; it drops a group's operation only when the
  operation is gone; "500+" was gone on both accounts). If he asks: patch re-apply task and/or a groups/operations
  snapshot with check/restore (details in docs/session-log.md 12-17).
- **EllesmereUI patch** (2026-12-15): after an EllesmereUI update BavvbBuffOrder prints a red line at login; the fix is
  the "Apply EllesmereUI patch" shortcut (tools/ellesmere-patch/apply.mjs; stops with FAILED, changing nothing, if a hook
  line moved: then look at the new EllesmereUI file). Offered, not taken: full names under the on-screen icons (he doesn't show that text).
- **Price-gap chart** (2026-12-07): after 2-3 raid weeks (from 12-09), offer a rerun of
  `data/private/raid-cycles/gaps.mjs` with fresh data. Possible next steps, not offered as a push: move it into Forever
  Market as a tab; a better quantity measure than the cheapest 15% of listings (Supreme Power showed ~8 crafts).
- **Malleable check** (Josh, 2026-12-27; renamed from "crafted check" 2027-01-01): "malleable check" or `/malleable-check` = the project skill in `.claude/skills/malleable-check/`:
  price, sales (TSM / our estimate / his) and cost of the Leatherworking pants and shoulders that need Malleable Essence,
  Alliance. Script `tools/crafted_check.mjs`; reports in `data/private/crafted-check/` (each run compares with the last).
- **Warning-signs check** (Josh, 2026-12-05): when he says "warning check" (or "check for warning signs" and the like),
  run `data/private/warning-signs/check.mjs` (README.txt there: method, reading guide, his points-of-failure answers),
  after copying new ledger records (Market's Crafting Refresh or collector/ledger.mjs updateLedger). Lead with what
  changed since the previous report (reports/, baseline 2026-12-05 before raids), Alliance only; figures first, then
  discuss. His primary risk: raider demand falling off slowly and unseen.
- **Craft sync** (2026-12-12): more partner characters later (Josh: "add characters at a later time"; PARTNERS in
  CraftSync.lua). Known small gap: a purchase saved with a time older than an already-sent craft can be skipped in
  catch-up after a logout (the hourly PC sync fills it); possible fix = a separate "since" for purchases, only if he
  asks. Offered, unanswered: rename the "at today's prices" label; delete the leftover FavPanel.lua in the WoW folder.
- **TSM patch** (2026-12-05; 12-06 adds BSCost and the tooltip's crafting cost line; 12-11/12 BSCostNow, BSPaid): a TSM update replaces it; BavvbScan prints a red line at login (price sources only; the
  tooltip labels aren't checked). Fix: Josh's "Apply TSM patch" shortcut (Desktop and Documents\Forever Web App; also
  runs the 11-18 Dashboard Activity Log fix, F:\World of Warcraft\TSM-DisableActivityLog.ps1), or
  `node data/private/tsm-patch/apply.mjs` + /reload (stops with an error if TSM
  changed the lines it edits). Never commit or share it (TSM licence: personal-use changes only).
- **Tears watch** (2026-12-04, Josh: time-sensitive, report quickly): Windows task "Tears supply watch" runs
  `data/private/tears-watch/watch.mjs` (v2) every 2 h at :10 until 12-12 (then deletes itself); report.txt there, toast
  on a signal and a morning summary. v2 uses only price and units listed (3 full Pacific days vs the 3 before): Tears
  price beating the flask-herb control (no recipe in game) by 15+ points, listed -20% with price +10%, Tears/Blindweed
  price ratio +15%. v1's sales/"new supply" signals were dropped (trading volume, not consumption). 12-04: no signal. Josh re-set his
  calls in prices that day (investment-calls.md Revisions) and is weighing Tears vs Dreamfoil before 12-09.
- **BSF** (2026-12-13): Craft next / BATCH DONE, recipe warning and Stock confirmed working (Josh). Known small
  gaps: the batch time updates after each craft, not every second (old window ticked; offered); each character must
  open a profession once before its known recipes are read (Josh: "at some point"); a greyed "next craft" hover line
  only if queuing past cheap stock ever misleads him (talked through, not wanted now).
- **Asset clean-up** ("liquidation"; 2026-12-13, resumed 12-17 and paused again for the addon work): everything in
  `data/private/asset-cleanup/` (README.txt = findings, agreed approach, progress per character; tally + rebuild
  script; ledger-vs-TSM sales check). 12-17 tally: Xria Blacksmith done (Heavy Thorium sold; 1,200 bars left on Xria
  Forever); next decision = Misc Bavvb's tail (Venom Sacs, Magic Dust, Blue Pearl, Spine, Wildvine: post all or
  vendor), then Fused Wiring / Azerothian Diamond there; then Xria Forever, Recipe Bavvb, Egg Xria. He does his own
  pricing. Rebuild the tally before resuming.
- **2.32 in-game report** (2026-12-14): Josh will report on the reagent bill layout, Make list shift-click / List all,
  minimize, left grip, progress bar, missing-reagents hover, row click and the Queue's Details card. The Dreamfoil "cost more than buying" case
  is settled by 2.32 (stock always used first). Offered, not taken: Make list cuts only when prices are under 30 min old.
- Live-files parity test failed for a while on 2026-12-14 (Bolt of Runecloth 60c, lua vs app; also on the committed
  code) and passed again at 20:03 with newer files: data timing, not code. Look into it only if it recurs.
- /bsf spike marker step 2, offered not built (2026-12-04): value products at the lower of today's and the 7-day price
  (a calculation change; the web app would need it too for parity). Only if the marker alone isn't enough.
- **Sale estimate** (2026-12-04): an overcount claim (4-10x TSM for herbs) was tested on Josh's TSM records and not
  supported (cancels 13% leak; it undercounts real sales); the warnings/Faction change were reverted. Still: it counts
  speculators' trades, so it is trading volume, not consumption. Details in docs/forever-market.md.
- **First /bscan of the day gets no answer** (2026-11-24, Josh): "server sent no auctions" on the first login only;
  the addon then blocks a retry for 15 min. Test given to him for the next time: `/run C_AuctionHouse.ReplicateItems()`
  a minute after the failure, then `/run print(C_AuctionHouse.GetNumReplicateItems())` 2 min later (big number =
  first request was sent too early -> fix: wait for the AH to be ready / one automatic retry; 0 = something else
  requested a scan first). Awaiting his result; no change until then.
- Scans on two accounts (2026-11-24): the app links one BavvbScan.lua; Josh scans on both accounts and will switch
  the link himself (declined linking both). Both files now save `realm = ""` (GetRealmName blank?), so imports show
  "(_Alliance)" and history names lost the realm; noted, not raised again unless it matters.
- Net worth (2026-11-28): one-off items (patterns, BoE gear) are valued at whatever is listed (Runed Stygian Belt
  pattern 690g). Offered: cap or leave out items with very thin listings (a calculation change, needs his yes).
  Not taken yet; raise only if he finds the goods figure too optimistic.
- **Stuck Chrome permission check** (2026-11-24, offered three times that day, Josh hasn't said yes; it hit a third
  time that evening: Favorites.lua and the save file stopped being written; it hit again in the
  afternoon and made the app silently use API prices only): a ~10 s timeout around
  `queryPermission` in `apiprices/folder.ts` (`canRead`), `storage/fileStore.ts` (`hasPermission`) and the linked
  price file (`prices/linked.ts`), showing "Chrome isn't answering about <name>: link it again" instead of hanging on
  "reading…" / "Loading your edits…". Display only. If the hang recurs: re-pick the handle from the File menu.
- Shuffle scan (2026-11-21): settled 2026-11-22: Frilled Lichen, Stranglevine and Major Mana Potion are not sold by a
  vendor on Forever; Josh doesn't want the scan followed up. Don't raise it.
- **Crate status reports** (2026-11-22, Josh: keep checking over time): Damaged Undermine Supply Crate vs his herb
  positions. Everything is in `data/private/crate-analysis/` (README.txt = why, how to rerun, fixed method, the facts
  Josh gave, findings so far; analyse.mjs; reports/). On "crate report"/"status report": Josh re-saves the Wowhead
  crate page, run the script, lead with the verdict and what changed. The method is fixed (he guards against
  confirmation bias): change it only on purpose and say so. Additions made on purpose so far (README): PRELIMINARY
  line and calibration 2b (2026-11-22). Only full Pacific days count and the yields come from the saved page, so a
  rerun without a new page or a new full day repeats the last report (delete such duplicates: they would count twice
  for the "rising" rule). Josh's own openings (2026-11-23): when he pastes crate results, append one entry per crate to
  own-openings.json (items by ID; poor crates too; items not on Wowhead's table are listed, not counted) and rerun.
  Other houses (2026-11-23, information only): `build_other_houses.mjs` then `other_houses.mjs` (reports/other-houses/).
  Report focus (Josh, 2026-11-24): Alliance only (Horde stays computed; mention it only when it bears on the
  reliability of the crate data); herbs first, then other crate items only where the effect is strong (section 5,
  "Notable"). A saved Wowhead page can be a stale cached copy: if Josh says the count is higher, type the table from
  his screenshot into `wowhead-table.json` (used while it has more openings than the page). His openings are separate
  from Wowhead's (no Wowhead client). Preliminary view at 172 openings: crates shape supply of the goods they drop;
  share size still uncertain; growth not shown.
- Exit for the consumables speculation: settled in talk (2026-11-22, Josh raised it): his thesis is a lasting demand
  shift plus gold inflation over the phase, not a launch spike; exit = selling regularly to fund his daily buying
  (income drip). Steering agreed in talk: sell what has done its job, judge against what the gold would buy next (not
  entry price), speed up at the next content-patch announcement. No formal exit rules wanted; don't push them.
  Offered, not taken: a days-to-sell figure per Plan line (units held / sold per day from sales.json).
  Josh declined (2026-11-22): a "Bought so far" column. (A max price on the Plan's lists was declined then, built 2026-11-25.)
  Don't raise the mail ledger's missing core-herb buys or Guardian Stones (Josh, 2026-11-23).
- Plan tab: Parked: research for the non-alchemy placeholder (food, scrolls, stones).
  Only if they come up: editable band weights; redo the Blasted Lands split if a material's price jumps (it is a
  snapshot of 2026-11-20 Alliance prices). Settled, don't reopen: flask split, potions per night, Elixir of Sages,
  new-herb supply risk.
- Working Overtime (2026-11-19): +12 flat points is Josh's tentative test result (talent text: 20%); if green recipes
  level noticeably differently than planned, it may be x1.2 instead (a small change in `chance()`). More recipes'
  Saves is approximate (other recipes kept as chosen: Turban showed ~48g, saved ~42g when ticked).
- Leveling planner (2026-11-15): the skill-up chance is the Classic community formula, not confirmed on Forever (if
  a green recipe levels noticeably faster or slower than planned, check it). Sold / day overstates cheap, heavily
  relisted items (Linen Bag ~425/day, Red Linen Bag ~900/day). Offered, not decided: Sold / day next to AH (it now sits
  after Disenchant since Josh reordered Vendor / AH / Disenchant). Known simplifications: only one level of
  same-profession crafting earns skill points; AH recipes chosen greedily one at a time (no pairs); trainer rank
  purchases (75/150/225) not modelled; recipes whose yellow is 0 on Wowhead use a pessimistic chance. A new
  profession page re-parse needs `F:\ForeverAuctionData\items.json` for the recipe-item match (else the cache in
  data/private/recipe-items.json is used), and new name mismatches go in `recipeItemAliases`.
- Mail ledger / mailbox log (every character since 2026-11-16, 069b9f6): BavvbScan must be enabled per character in
  WoW's AddOns list or that character records nothing (Xfaction Two started disabled): check
  `WTF/Account/<acct>/91/<First-Last>/AddOns.txt`. If records look wrong: read both accounts' SavedVariables
  (records, visits, `sales.events`, 1000 kept) and the ledger files; the sync.log "ledger:" lines show each run.
  Records match gold to mails (1.2 fixes); a record with status nogold/noitem is kept as is (no tracker to fix it).
  When Josh can't paste from the game, ask for a screenshot (Print Screen) and read the newest file in
  F:\World of Warcraft\_forever_\Screenshots. Not yet seen for real: partial won mails across visits.
- Trade tracker: retired in practice 2026-11-16 (page live, unused, never removed unless Josh asks). Its data up to
  then is in data/private/trades.json and the copy in the ledger folder.
- Wall cutoff (2026-11-14): Josh hasn't yet looked at the new figures in the apps (check steps given: Mud Snapper Horde
  ~10c, Stonescale Eel Horde ~1s 64c). If a price looks wrong, print the item's listing ladder from the raw snapshot
  first (that is how the wall was found). A cheap cluster holding over 5% of units would still set the anchor low.
- Method check review (Josh, 2026-11-23: "worry about this later"): don't raise it until he does.
- Forever Market: weekday patterns in Cycles (not built; need ~3 weeks of data, ~2026-12-03). Sale-rate method:
  re-run the Method check and consider tuning only once ~100+ more of Josh's TSM records exist; record any new method
  version in `market/method-history.json`. 110/113 are PvP (2026-11-13), 119 is RP Alliance (2026-11-29); 120/121
  and 123/124/125 are unconfirmed (collected anyway). Josh doesn't need them now and will ask (method: add the realms in
  the TSM app and match its AppData.lua against the houses, as for PvP). These need no input from Josh: raise them
  when due (Cycles review: Josh said later, 2026-11-22: wait for him; weekday patterns ~12-03; method review at ~100+ more records).
- Parked 2026-11-11 (Josh: not now): in-game companion in BavvbScan. The app would write
  `Interface\AddOns\BavvbScan\AppData.lua` (TSM-style; the AddOns folder is shared by all accounts) with per-recipe
  cost, exits, profit and the Shopping list; the addon would show a panel beside the profession window and create
  the Auctionator list on /reload via `Auctionator.API.v1.CreateShoppingList(callerID, name, searchStrings)` (exists
  in v345, replaces a same-name list). Costs a second /reload after Refresh. Open questions were: auto-create vs
  button, list name, Enchanting (CraftFrame) left out, which characters. Josh wanted ToS-clean: paste or
  file-write only, no automation.
- Wowhead vendor buy prices removed by hand from `game-data.json` (2026-11-11; Josh: incorrect, ignore for now):
  Black Lotus 13468 (40s), Pyrite 249391 (4s), Pristine Leather 249427 (5s), Pristine Hide 249428 (10s), Pristine
  Scale 249429 (15s). The new Tailoring page lists them; `parse_pages.py` puts them back on every run (last removed
  again 2026-11-15 after the re-parse). Remove them again after a parse (or have Josh mark them "No vendor sells it" in the Prices view, which survives re-parses).
- Auctionator is no longer the main source. Old notes: Desktop WTF backups (Benediction, 2023) use price database
  v6, which the reader rejects; the readers handle v8 only. The beta file
  `F:\World of Warcraft\_classic_beta_\WTF\Account\1120039#1\SavedVariables\Auctionator.lua` was the 2026-10-22 import.
  Parked ideas: an item check panel (per-item price history: now possible from the price history summaries).
- Not exercised for real yet: Chrome's file-picker and permission prompts for the save file (Josh has since created
  his save file, so they work at least for creation).
- Revisit whether to keep the Table view (and AG Grid) once the List has been used for a while.
- Offered, not taken: size the List's name column to the longest visible name (Skill would sit closer to the names);
  in the Prices view, show the g/s/c boxes only on the clicked row if the ~1 s open time bothers him; a vendor-flip
  analysis (only the "Vendor ≠ AH" filter exists; flips are outside the app's job).
- Shopping view limits, by design for now: "or" lines go one level deep (an ingredient that is itself craftable is
  not expanded); vendor-sold ingredients of a crafted reagent (e.g. vials for dyes) start unticked, so the list doesn't
  remind him to buy them from a vendor. Raise if he asks for a vendor shopping note or deeper chains.
- Favorites, offered, not taken (2026-11-12): an "add this group to the shopping list" button on each group header.
  Not built: a move dropdown on the row itself (the card's Favorites picker and dragging onto a header cover it).
  Group open/closed state is per browser, not in the save file.
- Possibly stale Wowhead vendor prices seen in the Vendor ≠ AH filter (Major Mana Potion 60s, Tinkerbox 1g, Lesser
  Mana Potion, Mote of Magic): Josh may want to check them in game and curate.
- Test data caveat: `data/private/edits-v2.5.json` (the workbook export) has "Chains: craft with Mining" = No, so
  headless checks seeded from it show Mining off. His save file is the truth (Mining was off there too on
  2026-11-06; asked him to check whether that is intended).

## Sign off

When Josh says **"sign off"** (older wording: "save everything"), the session is ending. Run all of this:
1. `git status`: commit finished, approved work; name anything unfinished or unapproved to Josh instead of committing it.
2. This file: rewrite "Where we left off" and "Open items" for the current state (drop stale lines, fold dated notes),
   and update Architecture / Model / UI for anything that changed. Append a dated entry to `docs/session-log.md`, and
   put detail for BavvbScan, the collector, Forever Market or the trade tracker in its `docs/` file (summary only here).
   Check the size: `wc -c CLAUDE.md` well under 150k.
3. Record what lives outside the repo: changes in the WoW folder (addon copies, patches: copy log in `docs/bavvbscan.md`), paths, in-game routines, findings.
4. Memory: save new preferences or corrections Josh gave this session.
5. Stop background processes (dev servers).
6. Commit. Push only if Josh says so, but say whether unpushed commits remain (check `git status -sb` for "ahead";
   a fix "pushed at sign off" once wasn't, and the cloud collector failed for two hours).
7. Reply with a short summary: what was recorded, the commit hash, push status.

Working notes:
- `app/src/App.css` is one global stylesheet. Two bugs came from generic class names colliding across views (`.num`,
  `.sub`). Give new view-specific classes a prefix (the views use `s*`, `p*`, `i*`, `d*`, `r*`) and grep before adding.
- **Kept-alive views** (2026-11-12, tab-switch lag): List and Prices stay mounted once opened and are hidden
  (`.vkeep.off`, display none) when another view shows; `useResetOnShow` (`app/src/keepAlive.ts`) resets their sort,
  open cards, filters and scroll on return, as the old rebuild did (Josh: keep behaviour as close to today as
  reasonable). Their rows are memoised apart (`ListBody`, `PriceRows`) and App's card props are stable, so a switch
  doesn't re-render 2,000 rows; rows use `content-visibility: auto`. Production build: arriving at List 230-300 ms ->
  ~25-30 ms, Prices 580-650 -> ~45-55; screenshots pixel-identical. Keep new props to these views stable (useCallback/useMemo).
- Views: List · Favorites (`favorites/`) · Table · Prices (`itemprices/`) · Intermediates (`intermediates/`) · DE table (`detable/`) · Settings
  (`settings/`) · Shopping (`shopping/`) · Leveling (`leveling/`). Pure logic sits next to each view with a `.test.ts`; the model stays in `model/`.
- Verification setup: headless Chrome via playwright-core (installed in the session scratchpad, which is temporary;
  reinstall with `npm install playwright-core` in a scratch folder and launch with `channel: 'chrome'`). Seed it by
  writing a shuffle-edits doc to localStorage key `wow-forever-shuffle:edits:v1` before load; the dev server runs
  with `npx vite --port 5199` in `app/` (URL http://localhost:5199/wow-forever-tool/).
- Don't edit repo files with PowerShell `Get-Content`/`Set-Content` (5.1 reads ANSI and writes a BOM: it garbled the
  ° and · in CraftPanel.lua, 2026-12-03). Use the Edit tool or sed in Bash.
- Deploy status without `gh` (not installed): `curl https://api.github.com/repos/jckim014/wow-forever-tool/actions/runs?per_page=1`.

## Deploy

GitHub Pages via GitHub Actions on push to `main` (`.github/workflows/deploy.yml`: `npm ci`, tests, build `app/`,
upload `app/dist`). Vite `base` must be `/<repo-name>/`: the repo is `jckim014/wow-forever-tool`, so the base is
`/wow-forever-tool/` and the site is https://jckim014.github.io/wow-forever-tool/ (local folder name differs).
The site is public; it contains only game data and code.