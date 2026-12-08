# Forever Market

Moved out of CLAUDE.md on 2026-12-03 to keep it under the size limit. Summary stays in CLAUDE.md.

A separate local app on Josh's PC for **price trends** (any AH item's history, charts, pattern finding) and **faction
arbitrage** (Alliance vs Horde gaps after moving goods through Blackwater). Reads the price database and item names
on F: (see Collector). Plan steps: 1 houses (done), 2 names (done), 3 database (done), 4 app shell + launcher (done),
5 Trends charts (done), 5a TSM region sale data (done), 5b our own sale-rate estimate + Method check page (done), 6 Faction
(filters on both sale figures) (done), 7 Cycles tab (time-of-day patterns; done 2026-11-13, results from ~2 days of data;
weekday patterns not built, need ~3 weeks of data). All revisable (Josh).
- **Tabs** (renamed by Josh 2026-11-13; on screen / code name): **Price history** / trends (step 5; older notes here say
  "Trends"), **Faction** / faction, **Cycles** / timing (step 7), **Method check** / check, **Plan** / plan (2026-11-20),
  **Portfolio** / portfolio (2026-11-23), **Net worth** / networth (2026-11-28).
  The code keeps the old names.
- **No build step, no packages**: `market/server.mjs` (Node http + node:sqlite, read-only DB) serves
  `market/public/` (index.html, app.js, style.css, shared.js: plain ES modules) and a JSON API: `/api/status`,
  `/api/search?q=` (items.json in memory, re-read when it changes; ranking in `market/lib.mjs`), `/api/item?id=`
  (latest figures per house), `/api/heartbeat`. A typed item number always finds the item if it was ever on the AH
  (shown as "Item 12345" until named). Listens on 127.0.0.1:5310 only. Tests: `node --test market/*.test.mjs`.
- **Starts from Chrome, stops by itself**: Chrome bookmark `forever-market://open` -> per-user link registered by
  `market/install.ps1` (HKCU\Software\Classes\forever-market; re-run if the repo moves or Node's path changes) ->
  `launch-hidden.vbs` -> `launch.mjs`: starts the server hidden and detached if it isn't answering, then opens
  http://localhost:5310/. `forever-market://item/<id>` (the shuffle app's recipe card, 2026-11-21) opens
  `#item=<id>`, which always shows Price history on that item (the vbs passes the link on; the registry command already
  had "%1", so no re-install was needed). Open tabs check in every minute; the server exits 10 min after the last check-in
  (`FOREVER_MARKET_IDLE_MS` / `FOREVER_MARKET_PORT` override for tests). A tab whose server stopped shows a banner.
- Houses shown: Alliance 111 and Horde 114 only (`market/public/shared.js` HOUSES). Blackwater 117 is only the
  transfer route; its prices are never shown (Josh, 2026-11-13). Its cut is 15% (Josh confirmed), `BLACKWATER` in shared.js.
  Price shown by default: cheapest15 (average of the cheapest 15% of units), as in the shuffle app's column 3.
- **Trends** (step 5): picking an item shows latest figures per house, then charts from `/api/history?id=&days=`
  (per house [t, lowest, median, cheapest15, units, listings] + all snapshot times): price per unit (Cheapest 15% /
  Lowest / Median) and units listed as two separate line charts (one y-axis each), Show Both / Alliance / Horde,
  ranges 24 h / 7 d / 30 d / All / Custom (from-to date-times; also drives the heat maps and table);
  weekday x hour and per-day heat maps (median, local time, quantile colour bins) for a chosen house; table view.
  Plain SVG in `market/public/charts.js`, calculations in `stats.js` (tested). Per the dataviz guidance: lines are
  Alliance blue #3d8af0 / Horde red #e0533f (validated on white and dark: CVD ΔE 26, >= 3:1; lines carry direct end
  labels and a table view exists), crosshair readout lists every house, a line breaks where a snapshot passed without
  the item listed, money axes use whole-copper ticks and compact labels ("40g"); heat maps use a gold ramp.
- **TSM region sale data** (5a, 2026-11-13): `collector/tsmRegion.mjs` (re-exported by `market/tsm.mjs`) parses AUCTIONDB_REGION_SALE (Forever-US) from
  `F:\World of Warcraft\_forever_\Interface\AddOns\TradeSkillMaster_AppHelper\AppData.lua` (env FOREVER_TSM_FILE), re-read when it
  changes; base 32; regionSale copper; regionSoldPerDay and regionSalePercent x1000 (Josh confirmed against TSM's
  tooltip: Linen Cloth 15,998/day, 95.4%; Runecloth 1,846, 61.5%; Arcanite Bar 2.96, 22.8%). Shown on the item page as
  the third sales tile, "All realms sold / day (TSM) ⓘ" (~sold/day; sale rate and average sale price; download date;
  the explanation is the ⓘ hover tip): pooled TSM users' sales,
  region-wide, updated about daily. Josh's own TSM sale records are NOT a data source (too limited/biased); planned
  only as ground truth for checking our estimate (5b): TradeSkillMaster.lua csvSales/csvBuys/csvCancelled/csvExpired
  (account 1120039#2; 2026-11-13: 1,209 auction sales, 643 buys, 156 cancels, 432 expiries). Those rows hold other
  players' names: never store or show them.
- **Our sale-rate estimate** (5b, 2026-11-13; `collector/departures.mjs`, method version in `METHOD_VERSION`, history in
  `market/method-history.json`): per house (111, 114 only) and consecutive snapshot pair (<= 90 min apart), from the
  raw listings: certain = commodity listing still there with lower quantity; probable = vanished with LONG/VERY_LONG
  left (can't expire within the hour) and not a repost; reposted = a new cheaper listing of the same item and size
  appeared (v2: each new listing explains at most one vanished one); unclear = vanished with SHORT/MEDIUM left (may
  have expired). Stored in market.db `departures(item, house, t, certain, probable, reposted, unclear)` and
  `departure_pairs(house, t, prev_t, skipped, method)`; filled by `collector/build_departures.mjs` (after a method
  change: drop both tables and rerun, ~6 s per 10 h of data) and by the sync after each new snapshot
  (`departuresUpdate.mjs`). A snapshot stored late (download failed, retried after later ones; first seen 2026-11-17
  after the PC was off overnight) makes the next update delete and redo the pairs from the one spanning it
  (`lateRedoFrom`; sync log "N redone for a late snapshot"). Item page (Josh asked for plain sales wording, 2026-11-13; tiles,
  2026-11-13: the old text bands were "clunky"): three tiles under the price table (`salesTiles` in app.js), "Alliance
  sold / day ⓘ" and "Horde sold / day ⓘ" with ~N (= certain + probable over the last 7 days, scaled to 24 h by the
  hour pairs present), then "N confirmed sales · estimated" (certain; "none confirmed" when ~0) and "last 7 days". The
  hours-of-data count was dropped (Josh knows when collection started). The ⓘ hover tip holds the explanation
  (estimated from hourly listings, includes some cancellations, misses items bought within the hour). In code and the Method check the rule names stay certain/probable. First data: ranks items like TSM's region sold/day (Spearman 0.82 over 4,631
  items) at ~11x TSM's level (TSM only sees TSM users' sales).
  **Blind spot: 2-hour listings** (2026-11-29): sales on listings that vanish with SHORT/MEDIUM left are "unclear" and
  not counted, so items mostly posted at 2 h (Josh's LW gear: ~65-70% of new listings) are undercounted: his own Dawn
  Armor / Hide of the Wild sales were caught ~1 in 4 (Hide: estimate 5.2/day, Josh alone 6.9/day). Clean test: a
  listing first seen as MEDIUM (new since the last snapshot, gaps <= 70 min) can't expire before the next snapshot,
  so gone by then = bought or cancelled (minus cheaper reposts); it matched Josh's sales. Josh knows how to read the
  figures and declined a method change (2026-11-29); don't offer it again.
- **Method check** tab (`market/validate.mjs` pure + `methodCheck.mjs`, `/api/method-check`, `public/check.js`): Josh's
  TSM records (`TradeSkillMaster.lua`, account 1120039#2, env FOREVER_TSM_ACCOUNT_FILE) as ground truth, never as a data
  source; names dropped on parsing. Only the "r@Normal@..." section is read (TSM keeps records per realm, Alliance
  and Horde together; Josh's account also has an empty "r@PvP@" section since 2026-11-13, which would be matched
  against the wrong houses; `TSM_REALM` in validate.mjs). Matching rules learned the hard way: TSM records a sale at the money received
  (listed price x 0.95); a commodity buy takes units from several stacks (any listing at or below the price);
  cancels/expiries have no price (narrowed to Josh's own listing prices from his sales within 2 days); sales are
  searched up to 2 h before the record (mail delay), other records only in the pair around their time (a missing
  snapshot = not checkable, never an earlier pair). v2 on 140 records: 88% of sales+buys detected (82/93), 0/15 cancels
  and 1/14 expiries counted as sales; the misses are mostly sales near the end of a listing (vanish with < 2 h left,
  indistinguishable from expiry: an hourly-snapshot limit). Tune only with ~100+ more records; record each version.
  Speed (2026-11-17): reading every raw snapshot took 82 s / 1.6 GB at 5 days of data and grew with it, so each
  snapshot pair is classified once into `F:\ForeverAuctionData\cache\method-check\<house>-<prevT>-<t>.json.gz` (only
  listings of items whose records fall in that pair; ~3 MB; redone for a new method version, a new item, or a late
  snapshot; unneeded files pruned). Warm check 0.5 s, first build 59 s; output identical to the old code on Josh's
  2,892 records. Deleting the folder is safe (rebuilt on the next check).
- **Faction tab** (step 6, 2026-11-13; calculation `market/faction.mjs`, tested; `/api/faction`; `public/faction.js`).
  Agreed with Josh: buy = cheap side's cheapest15; sell = dear side's lowest, unless it is under 80% of the dear side's
  cheapest15 (lone outlier / bait: then cheapest15, row flagged "outlier ignored"); transfer listed on Blackwater at
  the buy price (15% cut, Josh: just use the buy price, no Blackwater-price trick); final 5% AH cut; deposits left out.
  **Profit/unit = sell x 0.95 - buy / 0.85, both directions** (Josh, 2026-11-15; replaced buy x 1.15 and the two
  checkboxes "Send the gold back to Alliance" (2026-11-14) and "Horde's gold comes from Alliance"): each faction keeps a
  fixed pool of gold; the transfer listing returns 85% of the buy price to the buying side, and the 15% it loses is
  refilled from the selling side with a Skinning Knife (another 15%), so the buy costs 1 + 0.15 + 0.026 = 1 / 0.85.
  Break-even: sell ~24% above buy (Margin = profit / buy, so ~0% at break-even). Profit stays on the faction sold on;
  moving it elsewhere costs another 15% (not included; the trade tracker counts each real knife send). Josh was walked
  through it with "100g on Horde, buy 10g, sell 15g -> 2.49g" (in faction.test.mjs). **Protected** checkbox (Josh, 2026-11-16, remembered):
  snipe-proof transfer listed on Blackwater at sell x 0.95 (a sniper reselling it gets nothing), the selling side
  breaks even and the buying side's gain is knifed back: protected profit = 0.85 x (0.85 x 0.95 x sell - buy) =
  0.7225 x profit (example: buy 10g, sell 20g -> 7.24g, protected 5.23g). Ticked, Profit / unit, Margin, Min profit,
  Min margin and sorting use it; the rows listed don't change otherwise (same sign), nor does Steady. Blackwater deposits go by vendor price, not listing price (Josh, 2026-11-16), so the high
  listing adds no deposit. Rows: every item and direction with
  profit > 0 at the latest snapshot; thin = cheap side <= 2 units or dear side <= 2 listings (hidden by default);
  "Steady" = share of snapshots in the window where the trade was profitable (information + optional filter, it
  doesn't change the profit). Window switch 3 / 7 / 30 days / Custom (1-365; default 3, remembered; `/api/faction?days=`,
  cached per window); it also sets the period of "Sales / day*" (dear side = the faction sold on, our estimate) next to "TSM sales / day".
  That header names the faction from the Direction filter (Josh, 2026-11-14): "Horde sales / day*" for Alliance -> Horde,
  "Alliance sales / day*" for Horde -> Alliance, "Sales / day* (where sold)" for Both. Filters remembered per browser; a
  row opens the item in Trends (both factions). First run: 2,716 profitable rows, ~0.9 s, cached per snapshot.
  **Prices from /bscan** (Josh, 2026-12-04, no switch): per faction the newer of his newest /bscan (same reader and
  `priceSources` as the Plan) and the latest hourly snapshot gives buy/sell/units/listings; an item missing from a newer
  scan counts as not listed on that side (no row; the Plan keeps the hourly price instead). Steady stays hourly-only.
  The hint line names each side's source and age ("Alliance: your scan … · Horde: hourly data …"). The tab checks
  `/api/price-sources` every minute while open and visible and reloads only when a source changed (scroll and search
  cursor kept); a Refresh button checks at once. Cache key includes the scan times. Josh lists his transfers at the
  Horde buy price (2026-12-04); the listing price never changes the cost (always buy / 0.85), only snipe exposure and
  how much gold rides back; he declined a "Transfer at" (buy / 0.85) column.
- **Cycles tab** (step 7, 2026-11-13; code name "timing" in files, ids and API; calculation `market/timing.mjs`, tested on synthetic series; `/api/timing?days=&width=`;
  `public/timing.js`). Named "Cycles" (Josh, after "Patterns" (sounds like crafting recipes), "Timing" and "Flips"). Per item and faction (111, 114),
  cheapest15 over the window (7 / 14 / 30 / custom days, default 14): local calendar days with the item priced in 12+
  hours; each hourly price / that day's median (so a drift over the week isn't a time-of-day pattern); hour profile =
  median ratio per hour across days; cheap and expensive windows = the lowest / highest `width` consecutive hours
  (2 / 3 / 4 / 6, default 4, wrapping midnight, not overlapping). Swing = expensive / cheap - 1; buy around / sell
  around = median day price x window ratio; profit/unit = sell x 0.95 - buy (break-even swing 5.3%; deposits left out).
  "Held on N of M days" is leave-one-out: each day is checked against windows picked from the other days, and counts
  when buying in that day's cheap window and selling in the next expensive window after it (the next day's when it is
  earlier on the clock) made money after the cut, at the actual hourly prices (`tradeWorked`). Fixed 2026-11-20 with
  Josh's yes: it used to compare the two windows' ratios within one calendar day, so a price falling all week passed as
  "cheap 20-24, expensive 0-4" (each day's midnight is its high; 354 of 655 sensible rows were that, 6 real). Swing,
  prices and the row rule (profit > 0) are unchanged; such rows now show low Held on, so use the Held filter. Rows: profit > 0.
  Columns (all sortable, Josh wants the raw numbers whatever the ranking): hours, prices, swing, profit, held, days
  (amber under 7: "rough"), median units listed, Sales/day* (ours, that faction), TSM, Max gold/day* = profit x our
  sales/day (a ceiling; default sort). Filters: search, faction, min swing / profit / sales/day, held share, hide thin
  (median units <= 2). Results show from 2 qualifying days (Josh: rough early results with a warning, not a 7-day wait).
  A row opens the item in Trends with that faction's heat map. Speed (synthetic 30-day DB, ~6,000 items): 7 d 2.6 s,
  14 d 3.6 s, 30 d 6.5 s, cached per snapshot; prices are read one item at a time (PK range) because the time index
  needs a table lookup per row (~7x slower). Real data 2026-11-29 (14 days): 40-60 s, of which ~27 s was the sales lookup through departures_by_time; `salesPerDay` now reads per item by PK range too (same figures, ~5 s at 14 days, ~3 s at 7; Faction still ~11 s). Clicking Window / Hours lights the button at once and shows an amber "Working out ..." line; only the newest request draws. `FOREVER_TIMING_MIN_DAY_HOURS` lowers the 12-hour rule for trying it out.
  UI wording: "expensive", never "dear" (Josh didn't know the word; Faction tooltips and heat-map legends changed too).
- **Plan tab** (Josh, 2026-11-20; `public/plan.js`, pure logic `public/planLib.js` tested in `planLib.test.mjs`, classes
  `pl-*`): **several plans on one page** (2026-11-21, Josh chose this over a plan picker): each a foldable section with
  its own name, budget, faction, tree, bands, starting weights and shopping lists (named "<plan>: <group>"); New plan at
  the top with "All plans" = the sum of the budgets; Rename / Delete per plan; plans reordered by dragging the ⠿ grip in a plan's header onto another plan (top half = before, bottom half = after; Josh, 2026-11-21; `movePlan` in planLib.js, the order is the file's `plans` order); wallets, groups and items move the same way by the ⠿ that shows when hovering a row, but only among the lines of their own group, and only the order changes (no % moves; `moveLine`; Josh, 2026-11-22); "more than listed" is checked per plan
  (Josh). File format `forever-plan` v2 `{ plans: [{ id, name, budget, house, tree, initial }] }`; a v1 file (one
  plan) is read as v2 with the plan named "Raid consumables" (`toV2`). Each plan is a speculation budget as a tree
  of wallets > groups > items, each with a weight = % of its parent
  (siblings always sum to 100). Editing **% of parent** makes the siblings make room in proportion (nothing outside the
  group moves). The % of whole column was removed (Josh, 2026-11-22: gold covers it; `setWhole` stays in planLib for
  the gold edit). Gold = budget x share; typing a line's gold sizes it like a sub-budget: every other line keeps its gold and the plan's budget grows or shrinks by the difference, the inside keeps its split (Josh, 2026-11-22; `setGoldKeepRest`).
  **Click-in editing** (Josh, 2026-11-22: a box on every row was distracting): % of parent, Gold (coin colours) and Band
  show as plain text; a click opens a box (Band: the list, opened) with the value selected; Enter, Tab (next line's
  same column; Shift+Tab back) or leaving applies, Escape or leaving unchanged cancels (`openEditor` / `openBand` in
  plan.js). The Budget box stays a box.
  **Bands** (Josh, 2026-11-20: rough inputs, so a few sizes instead of precise %s): per row Exact / Large 4 / Medium 2 /
  Small 1 / Token ½ (`BANDS`, fixed: Josh decided against editable band weights and custom bands for now; add four
  boxes only if a whole level feels wrong in use). In a group, exact rows keep their %, banded rows share the rest by
  band weight (`rebalance`); a band change moves weight only inside its group; typing a % (or a gold amount, on its path)
  makes that row exact; a new line in an all-banded group comes in as Small. **Rows already set stay put** (Josh, 2026-11-20): a typed % of parent comes out of the siblings not yet typed since the page loaded (`setRows` in plan.js, `keep` in `setLocal`), so a group's numbers can be typed one after another; when all are set, or the set ones plus the new value pass 100, every sibling moves in proportion. A reload starts fresh (Josh: fine). A save still pending when the page closes goes out by sendBeacon. Josh's plan uses bands for items and for
  the groups inside Core; his own decisions (wallets, 80/20, 65/35, E'ko 50/50) stay exact. Pre-band file kept as
  `F:\ForeverAuctionData\plan.before-bands.json`; Reset goes back to the original precise weights (no bands).
  Prices: cheapest15, per faction from the newer of the latest hourly snapshot and Josh's newest /bscan of that faction
  (Josh, 2026-11-21, "newer wins" as in the shuffle app; `market/bscan.mjs` reads every account's BavvbScan.lua under
  WTF\Account, env FOREVER_WTF_ACCOUNTS, re-parsed only when a file changes (~0.8 s), same summarizeUnits as the
  summaries; an item missing from a newer scan keeps its hourly price; `/api/price-sources`). **Refresh prices** button
  re-reads every line (before it, prices loaded once per page open); the line beside it names each faction's source
  and a price's hover says which it came from. Only the Plan tab uses scans. Alliance/Horde switch, item looked up by exact name (`item` overrides the
  name, e.g. "Lesser Nature Protection" -> Nature Protection Potion; `/api/prices?names=a|b`); "~ units" the gold buys (the "~" tells it apart from Listed: Josh tried without, 2026-11-22),
  Listed, and "more than listed" when an item's gold across all its lines buys more than is listed. Add (+) / remove (x)
  / rename (✎ button or double-click the name) lines, a "for" label per line (the "for" button or double-click the label: free text Josh types, e.g. "Natural flasks", shown in grey after the name, display only, kept by Reset; field `uses`; 2026-11-22), Add wallet, Reset to starting weights (`initial` in the file; budget kept). **List**
  per group and **Shopping list (all)**: Auctionator import string (same format as the shuffle app's Shopping view;
  quantity = units the gold buys at the 7-day price, merged per item; max price (Auctionator's 10th field) = 7-day price x 1.5
  (`MAX_ABOVE`; Josh, 2026-11-25: his tolerance was ~50% above today's price across cheap and dear items)), copied to the clipboard; Josh tested the import
  in game. Saved by the server (`POST /api/plan`, whole-file replace) to `F:\ForeverAuctionData\plan.json` (format
  `forever-plan`, see above; env FOREVER_PLAN_FILE); never in the repo (personal plan). Starting
  weights came from Josh's consumables analysis (`data/private/consumables-plan.md`, calculator
  `data/private/consumables-calc.mjs`).
- **Portfolio tab** (Josh, 2026-11-23; `public/portfolio.js`, pure `public/portfolioLib.js` tested in
  `portfolioLib.test.mjs`, server side `market/holdings.mjs` tested in `holdings.test.mjs`, classes `pf-*` plus the
  Plan's `pl-*` tree look): what Josh owns, laid out exactly like his plans (same plans, wallets, groups, items, order;
  an item added to or removed from a plan shows up or goes here). Built descriptive only (2026-11-23: "the plans are
  administrative tools ..., not targets"); on 2026-11-25 Josh chose to balance his holdings to his weights and asked
  for the drift marker below. Still no advice or automatic actions. Read-only.
  Columns: **Held** (TSM, the plan's faction), **Avg paid** (mail ledger: paid / units over buys with status ok; hover
  "bought N of the M held" when held > bought, no ⓘ so the column stays aligned: units from before 2026-11-16, crafted, looted or farmed), **Value** (held
  x the **7-day price** on the plan's faction, before the AH cut; **7-day price** (Josh, 2026-11-25, a stable value
  measure after his own buying cleared markets and a /bscan valued Blindweed at 0.86g vs ~0.15g) = median of the hourly
  cheapest 15% over the 7 days before the newest snapshot, hourly API data only, never /bscans (`refPrice` in server.mjs,
  `ref` in `/api/prices`, `refPriceOf` in portfolioLib.js; falls back to the latest cheapest 15% when the item had no
  hourly price that week). The Plan table's own price column still shows today's (newer of scan and hourly); group and plan
  lines sum distinct items), **% of group** (Josh, 2026-11-25; `shareOfParent` / `drift` in portfolioLib.js, tested):
  each line's value as a % of the line above it (item of its group, group of its wallet or plan), then the difference
  from the plan weight in points, green when over and red when under once 5+ points off (`DRIFT_POINTS`) or under half
  / over double the weight (so small lines are caught), grey otherwise; no bold. Lines with weight 0 (one-offs kept
  outside the weights, e.g. Firefin Snapper, Writs, the Leveling recipes) show "–" and are left out of their group's
  base, so weighted neighbours compare with their weights directly (their gold still counts in Value). Hover: the
  weight and the ratio. Layout (Josh, 2026-11-23): one grey bar per plan (name, faction, small Held / Avg paid / Value
  labels over their columns, total value), no separate column-header row; groups without grey bands, indented under
  the plan, items one step further. Refresh button; the TSM file times are shown (TSM writes at logout or /reload; a
  character's counts are as of its last login). Fold state per browser (`forever-market:portfolio-closed`,
  `-sections-closed`). `GET /api/holdings` (per "Faction:itemID": tsm, shown, bought, paid, flag; plus the TSM files'
  times), `POST /api/portfolio/accept`.
  **Random-suffix gear and TSM-group wallets** (Josh, 2026-11-30, for his resist gear): a plan node with `tsmGroup`
  (TSM group path, e.g. "Resist`NR") gets one line per item of that group and its subgroups, over every TSM profile
  and account (`syncTsmLines` in planLib.js, run by the server's readPlan, which saves plan.json when it changed; new
  lines Small, lines whose item left the group go, hand-added lines stay). Speculation has wallets NR (Resist`NR) and
  SR (Resist`SR), added at 0% for Josh to weight. Suffixed pieces share the item ID of every other suffix; TSM keeps
  the suffix as a bonus ID (`i:10163::1:12743`; 12743 = Nature Protection, 12744 = Shadow Protection, `SUFFIX_NAMES`
  in `market/tsmGroups.mjs`; the API has the same IDs in bonus_lists) everywhere but pendingMail. Such lines carry
  `suffix` and `item` (base name). Held per piece (`suffixHoldings` in holdings.mjs): TSM's suffixed counts, plus the
  unsuffixed rest of the base item given to the suffixes his ledger still accounts for (bought - sold, matched by full
  name "... of Nature Protection"); more recorded than held = split in proportion, flagged guess; unexplained units =
  `unattributed` (hover). **Value = held x his average paid for that exact piece, "at cost"** (Josh chose cost: on
  2026-11-30, 36 of his 78 pieces had been listed < 24 h in 7 days, prices 1.75-15g for one piece). Non-suffixed items
  in those wallets keep the 7-day price. The Plan shows no price for suffix lines and leaves them off lists.
  `portfolio.json` `manual` = purchases typed by hand for pieces the ledger never saw (Ornate Circlet of Nature
  Protection, 2 Venomshroud Leggings, 2g each); they count as bought. First check: 114 suffix pieces, all matched, 270g.
  **TSM holdings** (checked 2026-11-23): `TradeSkillMasterDB` in each account's TradeSkillMaster.lua holds per character
  `s@<char> - <faction> - Normal@internalData@{bag,bank,mail,auction}Quantity`, plus per faction
  `f@<faction> - Normal@internalData@pendingMail` (mail sent between own characters, not opened yet; recipient ->
  items) and `...@guildVaults` (guild -> items). **Don't miss pendingMail**: Josh's 3,141 Pyrite sat there (unopened
  mail to Scarce Bavvb); without it TSM looked like it was missing most of his stock. With it, TSM matched the ledger
  exactly (Pyrite 3,141, Bauxite 851, Elemental Earth 1,281, Lich's Index Finger 60). Only the "Normal" realm counts.
  **TSM's known bug (Josh)**: a mailbox shows at most 100 mails. Opening a mailbox with more than that makes TSM clear
  the recipient's pendingMail while its mail count only sees the first 100, so the rest drop out. Josh knows how to
  avoid it. **Drops are TSM's to make** (Josh, 2026-11-23: crafting, sending to Simone, selling all lower the count,
  correctly), so the only fallback is for that bug: per reading and character (`itemSteps` / `checkItem`), units that
  left the character's `|pending` without turning up in its own bag/bank/mail/auction are "lost", added back to Held
  (amber, hover names the characters and "most likely the 100-mail limit") until they turn up on that character later
  or Josh clicks **TSM is right** (`F:\ForeverAuctionData\portfolio.json`, format `forever-portfolio` v1,
  `accepted["Faction:itemID"] = { tsm, at }`, holds while TSM shows that count). Flagged from 5 units. No ledger
  baseline (an earlier version compared TSM with bought - sold and flagged 51 used-up items; dropped at Josh's word).
  **Not counted: Simone Sharpe** (Josh's crafter, THOROCKTHEBOLD; `notCounted` in portfolio.json, default
  `NOT_COUNTED`): her bags/bank/mail/auctions and mail pending to her are left out, so what goes to her leaves the
  portfolio and what comes back counts again. **Refresh = manual sync**: each /api/holdings call first logs any changed
  TradeSkillMaster.lua (`updateHoldingsLog`, same as the hourly sync; readings deduped by account + file time), so
  every file version is in the log for the check. In game: log out or /reload (TSM writes then), then Refresh.
- **Net worth tab** (Josh, 2026-11-28; `market/networth.mjs` pure + reader, tested in `networth.test.mjs`;
  `/api/networth`; `public/networth.js`, `stackChart` in charts.js, classes `nw-*`): gold + goods over time as a
  stacked area (gold below, goods on top, top edge = net worth), hourly grid, tiles (now, gold, goods, last 24 h / 7 d)
  and a by-day table. Josh's choices: its own tab, no faction switch (both factions and accounts together), Simone
  included, the rough stretch shown. **Gold** = TSM's per-character `goldLog` (`s@<char> - <faction> - Normal@internalData@goldLog`,
  CSV minute,copper, whole gold; from 2026-11-04) plus the exact `money` at the file time; found 2026-11-28, nothing
  else read it before. **Goods** = holdings log (every place, incl. Simone and guild banks) at the rolling 7-day price
  (median hourly cheapest15 over the 7 days up to each hour, the item's faction house), before the AH cut; items
  with no AH price count 0 (121 of 429 on 2026-11-28). **Rough** (dashed, faint) before each account's first holdings
  reading (2026-11-23): walked back through the mail ledger (later ok buys off, later sales back) from the ledger's
  first line (11-14); sales of crafted products (game-data.json recipe products) are not added back, since they were
  made from materials the ledger can't see (first try without that rule showed ~41k g of sold Dawn Armor/Devilsaur
  gear). Not seen: sale gold still in a mailbox, gold in mail between characters. One-off items (patterns, BoE gear)
  are valued at whatever is listed (Pattern: Runed Stygian Belt 690g on 11-26): thin-market optimism, told to Josh.
  ~1 s first read, cached until a TSM file, the holdings log, the ledger or the newest snapshot changes.
  **Goods at latest prices** tile (Josh, 2026-12-04, after asking why net worth looked low: the 7-day price lagged a
  rising week by ~2,000g, 12%): `goodsLatest` = each account's latest holdings at the newest hourly snapshot's
  cheapest15 (`latestOf`, per faction house), an item not listed then at its 7-day price; label "Goods at <time>
  prices (+/- difference)". Display only: the chart, table and Net worth tile stay on the 7-day price.
- **Sale estimate checked again** (2026-12-04): a brief claim that our sold/day runs 4-10x too high for stackable
  goods (from the ratio to TSM's region figure) was tested with the Method check on Josh's TSM records (both accounts,
  ~9,700 records, 11-12..12-04) and not supported: 13% of his visible cancels counted as sales, 79% of his buys and 33%
  of his own sales detected (most of his sold listings had under 2 h left = 'unclear'), so on his data it runs low.
  The TSM gap is likely TSM's scale (per realm, TSM users only). The warnings and a TSM-based Faction filter added in
  47a8077 were reverted the same day. Limit: his cancels are mostly late; instant cancel-on-undercut sellers may leak
  more.
- CSS classes for its own views start with `m` (as the shuffle app's prefixes).
- **Look** (Josh, 2026-11-13, "fine for now"): light theme with WoW touches. Money in coin colours (`moneyHtml` in
  shared.js: gold/silver/copper parts, padded `5g 04s 00c`), faction names in Alliance blue / Horde red (`factionHtml`),
  item names in quality colours, item icons from Wowhead's image server (`iconHtml`; icon names from items.json, carried
  in the search, item, Faction and Cycles responses), Open Sans from Google Fonts, a grey bar under the selected tab or
  toggle (red looked "Horde"; red stays on the selected search row and buttons). All colours are tokens in style.css.
  **Theme switch** (kept, Josh 2026-11-13): Light | Dark at the right of the toolbar, per browser
  (localStorage `forever-market:theme`, applied by a script in index.html's head before drawing; heat maps redraw).
  Light is the default; Dark = Wowhead's exact colours from its stylesheets (#101010 / #202020 / #303030, text #bbb,
  links #ffd100, red #a71a19), the `:root` tokens. New styles need values for both themes.
  Light coin colours #a87b00 / #6c7079 / #a8561e: Josh first found them hard to see, tried a darker set (#8a6200 /
  #5b5f68 / #93461a, semibold money), went back, and settled: "coin colors are fine now" (2026-11-13).

## Crafting tab (2026-12-05)
Refresh also writes BavvbScan's SharedCrafts.lua (2026-12-07; every account's crafts for BSCost on the other account,
see docs/bavvbscan.md) and says how many crafts it shared next to the button.

Code name "crafting" (`market/crafting.mjs`, tested in crafting.test.mjs; `/api/crafting?faction=`; `public/crafting.js`,
classes `mcr-`). Josh's question: does preparing consumables in advance pay? Every crafted product from reagents to
sale, per faction (Alliance / Horde switch). Sources: the ledger (AH buys and sales from the mail log; crafts, posts and
vendor purchases from BavvbScan's crafting book, docs/bavvbscan.md) and the holdings log. Rules (agreed with Josh):
costs first-in first-out per item and faction, all characters on both accounts pooled; queues start at the crafting
book's first record; stock held then = each account's last TSM reading before it, moved on through the ledger, priced
at that hour's AH price (cheapest 15%; Josh, 2026-12-05: stock bought earlier is an investment, its gain or loss isn't
crafting profit; before, it was costed at the newest purchases covering it, which priced the kits' Major Mana Potions
from a 550-potion stockpile at November prices: 5g 59s a kit instead of ~7g), with no AH price at the newest purchases
covering it, the rest at market when used; reagents with no recorded purchase (farmed,
traded, guild bank) at that hour's cheapest 15% when used (no price = 0, flagged); product units sold from older stock
counted apart, out of the figures; deposits lost = paid on posts - returned with sales (listings still up count);
"Same reagents that day" = the latest craft's recipe at the sale hour's prices (vendor reagents at the last price paid
at a vendor), and "Crafting that day would make" = received - that. Descriptive only. First data 2026-12-05: 5 Greater
Mageblood Elixirs (87.9s each) and 10 Mystic Rugged Armor Kits (Simone).
Refresh (Josh, 2026-12-05) first runs collector/ledger.mjs updateLedger (as the hourly sync; never writes a line twice), so
/reload in game + Refresh shows new records at once; the header says how many were copied.
Reposts per sale (Josh, 2026-12-05): units cancelled or expired ÷ units sold since the start (older stock on both
sides), from TSM's own csvCancelled / csvExpired (realm "Normal", faction from TSM's per-character keys; `tsmReturns`),
read straight from TradeSkillMaster.lua (updated on /reload or logout); the detail line projects it onto units held.
Not copied into the ledger and not recorded by BavvbScan (offered as a safety copy, Josh declined: TSM's records do it).
Columns (Josh, 2026-12-05, after "a little unwieldy"): Product | Current stock (units crafted, not sold: bags, bank,
mail, listed) | Revenue each | (Cost each) | (Deposits each) | Profit each | Reposts per sale | divider | Cost each now |
Margin now | Worth now. Per unit sold in the period: Revenue = received ÷ crafted units sold; Cost = their FIFO cost ÷
the same; Deposits = deposits lost (paid on posts - returned with sales, so cancels and expiries lose theirs) ÷ all units
sold (older stock too); Profit each = Revenue - Cost - Deposits. Costs in accounting parentheses: (7g 06s). Made, Sold,
Received, Cost of sold and Held at cost were removed (Josh: he wants whether the craft pays, not his overall profit;
units sold are in each row's detail line). Margin now = latest price x 0.95 - Cost each now - the period's Deposits
each (like for like with Profit each; no sales in the period = no friction figure, marked *). Worth now = current
stock x latest price x 0.95.
Period switch Last 7 days (default) / Last 30 days / All (per browser): sales, deposits, cancels and expiries from the
period only; FIFO still runs from the start, so a sale is costed from its own batch. Josh's concern: totals since the
start go stale as prices move. Offered for later: a per-raid-week view (one line per week in the detail).
Profession switch and column sort (Josh, 2026-12-06): All / one button per profession with crafts on the faction (filters
rows and tiles); under All, one section per profession with its profit and stock at cost. Clicking a column sorts
(money largest first, Product A-Z; again reverses; blanks last) inside each section; while sorted, dragging is off and
"↺ Your order" brings the dragged order back (like the shuffle app's Favorites). Dragging only moves a row within its
profession. Clicking a profession header closes or opens its section (▸/▾; tiles and the header totals still count it). Profession, sort and closed sections are remembered per browser. Display only.
Rows: drag by the ⠿ grip to reorder, ✕ hides a row (records stay; "Hidden:" list under the table brings it back;
hidden rows are left out of the tiles); order and hidden rows per browser (localStorage). Checked in headless Chrome.
Every character on both accounts is pooled per faction (Simone's crafts included); records reach the tab after a
/reload or logout and then Refresh or the hourly sync.
Cost each now / Margin now (Josh, 2026-12-05, beside FIFO, never instead): the latest craft's recipe at the latest hourly
prices (vendor reagents at the last vendor price), and the product's latest AH price x 0.95 minus that. Units made under 1
(BavvbScan 2.4 records from posting mid-batch, 0.1 a craft) count as 1. Refresh needs a server started after b778797:
an older one ignores refresh=1 (Josh's first "Refresh does nothing", 2026-12-05).
