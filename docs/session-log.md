# Session log

Moved out of CLAUDE.md on 2026-12-03 to keep it under the size limit. Dated entries, oldest first; CLAUDE.md keeps "Where we left off".

All ten steps are done and live (last: 7b3bbc4, 2026-10-23). Next phase: Josh uses the app and comes back with bugs
and iterations. Same way of working: show what will change (screenshots for UI), one change set, his check, one
commit; push only when he says.

2026-11-05: new Wowhead pages parsed (First Aid page left at 2026-10-22 on purpose), exit switch and BoP shipped and
live (2e081d8).
2026-11-06: Auctioneer import with default column 3 (122f61b) and price history (4768e3a), live.
2026-11-11: BavvbScan scan panel + `/bscan demo` (8e94b11); Tailoring page re-saved ("Tailoring - Skill - WoW
  Forever.html"): 13 recipes changed (lower skill, bags need one more bolt), 36 items' vendor sell price about halved
  (Filigreed set, Slippers/Cord/Gloves sets), 12eae5d, live.
2026-11-12: Favorites view (see UI), 571aae3, live. Josh checked screenshots and the design ("looks good") before
  the commit; not yet used on the live site with his own save file.
2026-11-12/13: Collector (Blizzard API auction history, cloud + PC sync, price database on F:), API prices in the
  shuffle app, and Forever Market steps 1-6 (names, Trends, TSM region sales, our sale-rate estimate + Method check,
  Faction tab), last 428747b, all pushed. Market is local only (not on GitHub Pages).

2026-11-10: Auctioneer 4.0.3 stopped loading (new hard dependency on LoadOnDemand Enchantrix); Josh uninstalled it
and BavvbScan replaced it (see Prices; 40e29a5, c1323de, live). "Sign off" phrase and checklist added.
Same evening: Shopping view (Auctionator shopping-list import for chosen recipes; see UI), f82eec8, live; Josh
checked it on the live site ("looks good").

2026-11-13 (evening session): NA PvP houses identified (110/113, see Collector > Houses; background data only, Josh's
  apps stay on PvE). Method check reads only the "r@Normal@" TSM section (a116e34). Forever Market redesign: light
  theme with coin / faction / quality colours, Wowhead item icons, Open Sans, a kept Light | Dark (Wowhead) switch,
  grey tab underline, sales as three tiles (f7bd332, b79dd57; see Forever Market > Look). Josh: "this looks perfect".
  All pushed except the final CLAUDE.md commits.
2026-11-14 (short session): Faction tab's sales header now names the destination faction (see Faction tab). Josh had
  asked for destination-side sales; it already was, the old "Sales / day*" header just didn't say so.
  Then the p3 / cheapest15 wall cutoff (see Prices > Auctioneer; 9772f07, pushed and live); all summaries on F: and
  market.db recomputed. Josh's saved imports keep the old p3 until his next Refresh / import. Older files in
  data/private/price-history/ keep the old p3 (archive only).
  Then the Trade tracker (see its section): discussed Google Sheet vs Market tab vs claude.ai page vs GitHub; Josh
  chose a separate GitHub page saving to a file. Built, demoed locally, pushed and live.
  Later the same day (after real use): batches dropped for per-item stock pools with average cost (sales were too
  scattered to match to purchases), purchase cards + "Transfer to ..." kept at Josh's request, item Edit panel for
  typos (8948234, pushed and live).
  Then (same day): transfer prices typed per unit, and partial transfers from a purchase card (the rest stays on the
  card) (b2f9f9d, pushed and live; checked in headless Chrome, not yet by Josh). Josh asked how often Market updates:
  one snapshot an hour (Blizzard ~:22, in Market after the :55 sync, only while the PC is on).
  Then (same day): Avg buy / Avg sell columns in both item tables, for restock prices (9dfa364), and price each on
  purchase cards (4d364fe); both pushed and live, checked in headless Chrome, not yet by Josh.
2026-11-14 (evening, long session): mailbox log for the trade tracker (see Trade tracker > Sales from the mailbox).
  Josh found typing scattered sales tedious and doesn't trust TSM's records, so BavvbScan 1.1 records auction sales
  (gold-checked) and purchases (bag-checked) from the mailbox, with a chat report the moment the mailbox
  closes; the trades page applies them by itself from character roles: purchases -> cards, a Blackwater won mail ->
  transfer at once, seller's gold matched later, sales while in stock. Commits b05e67d .. f6c2cae, all pushed and
  live. Found on the way: this client never sends MAIL_CLOSED (interaction events used); short names collide ("Xria" x3;
  GUIDs used). Verified for real: sales and gold checks on Xria Two and Xfaction, and a full Horde -> Alliance
  Pristine Leather transfer (Jeder's won mail -> transfer on the card, instant). Josh: "leave alone" the ~25c price
  differences on his three hand-typed transfers of earlier that day.

2026-11-14/15 (late session): BavvbScan's mailbox popup dropped, chat line kept (6a5543d; Josh logs off instead of
  /reload; copied to the WoW AddOns folder). Josh struggled to find Horde -> Alliance return trades, so: Forever Market
  Faction tab switch "Send the gold back to Alliance" (ab4c32b) and "Gold sent" with a Skinning Knife in the trade
  tracker, both directions (e0776ac). All pushed; the trades page is live.

2026-11-15 (short session, talk + one model change): Josh decided to fund Horde with Skinning Knife gold sends
  (Horde -> Alliance has far more trades; he can't keep Horde stocked from sales). Worked through the cost with him
  ("100g on Horde, buy 10g, sell 15g -> 2.49g"): only the 15% Blackwater cut leaves the buying side's pool (the
  transfer listing returns 85%), and refilling it costs 17.6% of the cut. Faction profit is now sell x 0.95 - buy / 0.85
  in both directions; both gold checkboxes removed (d49517c, b5b004b, pushed). Magnitude on one snapshot: 143 of 2,982
  rows dropped (all < 2.6% above old break-even, 1.8g total), top 50 by profit 49/50 the same. Considered and not built
  (Josh agreed it would double up): a per-item "gold cost" share in the trade tracker.
2026-11-15 (morning session, mailbox fixes): a big mailbox gave ~100 "no gold" warnings. Two addon bugs (see Sales
  from the mailbox > Matching fixes): gold lumps over the 12-mail window blocked the queue (Xfaction 9:05, 58 mails;
  Horde Xria 9:13, 29; Jeder 9:14, 10, all old addon), and mails read before their subject loaded waited twice (Xria
  Two 9:10, 4 sales). BavvbScan 1.2 (d71e0cb) + "Gold arrived: add N sales" on the trades page; Josh used it on all
  three visits (39 Blackwater sales paired with existing overnight transfers, cuts OK) and added the 4 by hand. Visit
  lines now go once their records are handled (87653b4). New traders: Xfaction Two (Alliance, account 1120039#2,
  7aa2c00) and Xfaction Horde (Horde, account THOROCKTHEBOLD, 8a3c5d5); both in TRADERS and the page's KNOWN_ROLES.
  Xfaction Two had BavvbScan disabled in its AddOns list (found from 91/Xfaction-Two/AddOns.txt; Josh enabled it,
  nothing was collected before). All pushed and live.
2026-11-15 (evening session): profession leveling planner (see Leveling planner), built step by step with Josh:
  data (1248844; Josh re-saved eight profession pages first, Mining left at 11-05; the five hand-removed vendor prices
  removed again), planner + tests, the Leveling tab with whole-route Auctionator list, sales.json from the sync for
  Sold / day (93b9b98), then several design rounds on the exit columns (736885d, cdf67f3). All pushed and live.
  Josh confirmed: starter recipes, vendor value only in Gold, AH recipes only when seen on the AH, no specialisations,
  1s per craft, crafting intermediates per stretch. Josh's live-site menu was checked by screenshot: BavvbScan.lua
  linked, auction data folder linked, save file and price history on (an older screenshot with Auc-ScanData.lua
  linked came from another browser/site).

2026-11-16 (afternoon): Josh retired the trade tracker in practice (cumbersome with several characters; trades
clearly profitable, no interest in its stats). Replaced by the mail ledger (see Collector): every character records,
archived hourly on F:. The trades page stays live, unused. Confirmed 2026-11-17: the sync writes "ledger: N new
entries from 2 account(s)" each run (e.g. 202, 93). Not yet seen for real: the short chat line on a new character.

Where we left off (2026-11-15 evening, signed off): the Leveling tab is live and Josh will use it when he levels a
profession, coming back with specific questions (he prefers that to working through check lists; see memory).
2026-11-16 just after midnight: Josh is levelling Leatherworking 85 -> 243 on the route saved in
`data/private/leveling-route-leatherworking-85-243.md` (rebuilt at the 06:17 UTC snapshot after the live route changed
under him; he confirmed it). Since 787fc85 the page keeps a route fixed until Re-plan. Nothing
was checked by him in game yet: the whole-route Auctionator import, Sold / day in his browser (headless Chrome can't
open F:). The sync writes sales.json by itself every run (confirmed 2026-11-17, ~6,700 items per faction).
2026-11-16 (short session, talk + one change): snipe protection for cross-faction transfers. Josh is about to move
well-known high-value items, which bots on Blackwater will snipe at the buy-price listing (he can't beat them on
speed). Worked out with him: listing the transfer at sell x 0.95 leaves a sniper nothing; the cost is a fixed
share of profit (keep 85% if the gain stays on the buying faction, 72.25% if knifed back, whatever the gap); a
listing above 95% adds cut, not protection; a high listing is the same as a cheap one plus a knife send of the
difference. Built the Faction tab's **Protected** checkbox (72.25%, Josh's choice since he knifes profit back;
4002f76, pushed; Josh checked it: "everything looks good"). Blackwater deposits go by vendor price (Josh).
Not built, could matter once he uses it: the trade tracker records the higher transfer price as typed (its totals
stay right); nothing flags which items bots watch, Josh decides per item.
2026-11-17 (morning session, fixes): Market looked stale because the PC was off ~2:55-9:30 local; the logon sync
caught up (one download "terminated" mid-way on a slow just-logged-on network, stored by the next hourly retry).
Blizzard skipped the 15:17 UTC update (data jumped 14:17 -> 16:25; unrecoverable). Two fixes, both pushed: a snapshot
stored late now has its sale-estimate pairs redone (ed50683), and the Method check caches each pair on F: (82 s ->
0.5 s, 2e85119). Josh hasn't yet reported back on the Method check figures themselves (2,892 records now: sales+buys
detected 60% (867 of 1,435 judged; 803 sales "invisible"), well below the 88% of the 140-record v2 check; the
~100+ records for a method review now exist: raise it when he next looks at Market).
2026-11-18 (short session): "snapshot could not be stored" toast after the PC was off ~3:55 am-2:05 pm local; the
logon sync's first download hit "fetch failed" (10 others stored). Stored by a manual sync, late-snapshot redo
recalculated 20 pairs, no data lost. Fix: one retry 30 s later before alerting (see Collector > PC side); not yet
exercised for real (watch for "retrying in 30 s" in sync.log after the next morning backlog).
2026-11-19 (short session): Leveling planner gained More recipes (opt-in, free) and Working Overtime (+12 points on
green), see Leveling planner; 431e5a9, pushed and live. Josh is levelling Tailoring and checked it on localhost ("looks
great as a first pass"). Found on his prices (Alliance, 200-300): the Merchant's Favor sandals/waistcords don't pay
(14 Golden Pearls at ~1.44g); Wizardweave Robe/Turban save ~30-40g each by replacing Runecloth Shoulders (284-300,
~139g), but their patterns were only on the Horde AH that day.
2026-11-20 (short session): Josh started using Cycles and asked how to approach it. Found that most top rows were a
trend artifact (see Cycles tab: "Held on" fixed to trade in time order, 388cd20). Suggested use: Hide thin + Held on
75%+, Max gold/day as a ceiling, confirm a row on the Price history heat map (a band at the same hours on most days),
try one or two items small. Survivors were mostly gathered goods (Vulture Gizzard, Enchanted Leather, cloth, leather,
Waylaid Crates), bought in the evening and sold the next morning. A broken page script followed (an unescaped
apostrophe in the new tooltip stopped every tab; 9f68c12): after editing `market/public/*.js`, check each with
`node --input-type=module --check < file`. Both pushed. Josh hasn't reported back on the fixed list yet.
2026-11-20 (evening, long session): Josh's raid-consumables speculation (12-09 raid launch: Mount Hyjal, Hyjal Summit,
Barrow Deeps). Built with him step by step: a demand model (per-raider kits: flasks, elixirs, potions, oils; reagent
units from the recipes; gold at market.db prices) in `data/private/consumables-calc.mjs`, with all assumptions,
Forever tooltip facts (durations, Natural flasks only work in those 3 zones, Blasted Lands turn-in recipes) and his
decisions in `data/private/consumables-plan.md`. Then the Forever Market **Plan tab** (see Forever Market): wallets
55 / 20 / 15 / 10 (core alchemy, Nature Protection, misc buffs, non-alchemy placeholder), bands, "rows already set
stay put", Auctionator lists per group (Josh tested the import in game). Commits 8ee6826, 2f3b45b, 7ee7a7c, pushed.
Baseline to return to: Reset in the Plan tab, `F:\ForeverAuctionData\plan.baseline-2026-11-20.json`, and the
readable `data/private/plan-baseline-2026-11-20.md`. Josh's budget: 500g = about his daily income, invested daily.
Also answered: gold to Horde + a pattern back costs ~176.5g for a 150g pattern with a cheap (snipeable) listing,
~199g listed safely at 150g (15% Blackwater cut each way).
2026-11-21 (session): several plans on one Plan page (ab3ea6f), and the shuffle app's recipe card links to Forever
Market (Market ↗ + Sold / day, db9fe0f; Chrome's "Always allow" tick box stopped the script-host prompt). All pushed and
live; Josh checked both ("works as expected"). Josh said the Plan tab solved his three burdens: tracking, the split
math and the shopping. He asked for a portfolio view later (see Open items).
2026-11-21 (evening, analysis only, no code changes): Josh asked for every shuffle on current data (he'd seen "50 gph"
  claims; his DE tests sold slowly). Scan of all recipes, multi-step and cross-profession, vendor / DE / AH exits, 111 and
  114, at the 22:25 UTC snapshot. Findings told to Josh: nothing sustains 50 g/h. Craft -> DE pays 0.2-0.5g/craft only
  in Rare 26-30 and 41-50 bands and loses from ilvl 51 up. DE mat volume is large (strict count: Strange Dust >= 17k/day,
  Vision 5.4k, Dream 3.4k, Illusion 1.9k; ~6.3k-7.3k g/day of mats per faction; < ~1.5 days of stock), so his slow
  sales were most likely priced above the floor. The wand loop (2 LME + Simple Wood -> Greater Magic Wand -> DE) is
  ~+4s/wand, capped ~10g/day/faction by Lesser Astral Essence demand. Buying AH greens/blues under DE value: ~37g/day
  (A), ~28g (H) of margin in total. Best earners: cooldowns (Mooncloth +46g A / +69g H, Arcanite +28/+31g, Legionite
  +26/+20g per cooldown); repeatable crafts cap at ~20-185 g/day each (Devilsaur Leggings, Warbear Woolies, Robe of
  Winter Night, Greater Arcane Elixir (Alliance only), Greater Shadow Protection Potion, reagent bags, Mystic Rugged
  Armor Kit on Horde). Method notes worth reusing: (1) strict commodity sales bracket from hourly listings (lower = partial
  stack buys + vanished listings at or below the highest partly-bought price; upper = vanished at or below the cheapest
  untouched listing; reposts of the same size removed); sales.json's "probable" counts walls being cancelled (one hour
  showed 4,629 Strange Dust). (2) Wowhead vendor buy prices are wrong for Arcane Crystal (80s) and Fel Crystal (1.2g),
  both 11-16g on the AH; the scan ignored any vendor price under 1/3 of the AH price. (3) Blizzard's item API has
  pre-Forever vendor sell prices (Forever lowered crafted gear, e.g. Nightscape Headband 29s vs 45s): use game-data.json
  for vendor prices; Blizzard static-classic1x-us gives ilvl/class for non-crafted items (static-forever-us only has
  Forever-only items, IDs > 200000). Scripts, the item ilvl/class cache (4,809 listed greens/blues/epics) and results
  are in `data/private/shuffle-scan-2026-11-21/` (run with node from that folder after fixing paths: they were written
  for the scratchpad; common.mjs reads F: and the repo by absolute path). Josh hasn't said whether he wants it as a
  tool or page.
2026-11-21/22 (long session): Plan tab gained drag to reorder plans and a ✎ rename button (e9bb28a), Refresh prices
  from Josh's /bscan when newer than the hourly data (39b1429), then drag for every line within its group and "for"
  labels (7731ff9). All pushed; Josh used each on localhost (labels: alignment bug found by him and fixed). Talk: his
  herb positions vs Damaged Undermine Supply Crate drops; he asked for a neutral, repeatable test (confirmation-bias
  worry), now the crate status report (see Open items; README in data/private/crate-analysis/). Josh's view after it:
  crate herbs (Icecap, Black Lotus most) likely already pressured; Natural flask herbs (not in crates) favoured. No plan
  changes made by Claude. Gave him the non-crate herb -> consumables list (from game-data.json recipes).
2026-11-22 (evening session): Plan tab: a line's gold is typed as a sub-budget, the budget follows (011f285); % of
  whole column removed, "~" kept in Buys (Josh tried without: it sets Buys apart from Listed), click-in editing for
  % of parent, Gold and Band (971ce0e). All pushed; Josh checked the gold edit ("works"), click-in checked in headless
  Chrome on a copy of plan.json, not yet by him. Crate report: rerun gave the same figures (crate page not re-saved,
  no new full day); added a PRELIMINARY line (main-source test with the 200-opening rule waived) and calibration 2b at
  Josh's request (he wants results to look at now, not to bend the method). Correction told to him: agreement means
  a SIMILAR crate share, not necessarily a big one (README "CORRECTION"). Calibration: unrelated items pass <= 2 only
  3% of the time; the crate items with shuffled yields agree as well as the real ones in 7% (A) / 0% (H) of draws, so
  supply follows crate drop rates. Current call: crates are a substantial driver (big minority or more), size capped
  by the ceiling, growth not shown. Josh may open crates and report results by hand (not built yet; README).
  Later that evening (talk only): Josh's gut-feel allocation reviewed (sound for rough inputs; 1/N research; the
  splits matter little, correlation and selling speed more; he concentrates on raid demand on purpose, "like an index
  fund") and his exit approach (see Open items: income drip).
2026-11-22/23 (late session, analysis and talk; no app code): crate tests run on 6 more houses (110/113 PvP,
  119/120, 123/124; sale estimate rebuilt from raw into a side file, identical to market.db on 111): the drop-rate
  fingerprint shows on most houses, Large Brilliant Shard is the ceiling item on 7 of 8 (systematic, so the ceiling
  understates crates), herb order the same everywhere, no cross-realm growth signal. Josh's own crate openings now
  counted (7 crates; report 20261123_0828, 68 openings): one extra Essence of Air drop loosened the Alliance fit
  (shuffled-as-good 2% -> 16%), showing how fragile 2-3-drop yields are. Details in the crate README. Talk: crafting
  with a material he also speculates on (Guardian Stones): one stone = one decision; when gold, not stones, is the
  limit, gold wallets are capital budgeting (sized by returns, not labels); physical separation + a target + top-up
  rule. Josh closed it ("don't worry about guardian stones"). Recipe card Market link: no reagent / Prices-view links.
2026-11-23 (long session): Forever Market **Portfolio tab** + holdings log (be668b7; Josh: "looks good for now").
  Lessons: TSM's pendingMail holds unopened mail between his characters (missing it made TSM look incomplete); views
  on his Plans are descriptive only. A Market server started before new code returns 404 for new APIs (restart it).
  Then **BavvbScan 1.3 in-game favorites panel** (ffb962c; Josh checked in game: "looks great"), and **sold/day
  columns** (ours + TSM) on every recipe row (a5b08db; "working now"). All pushed. Analysis for Josh (no code): his 4
  Leatherworking gear sales Nov 20-23 (mail ledger): 47 sales, 11,424g received, ~2,020g profit vs replacement mat
  cost at the hour of each sale (~675g/day, 28g/h over the window; sales 4 PM-3 AM, none 8 AM-1 PM; Cured Rugged
  Hide ~24g each is the big cost). He said that answered it. Sale time = t - (30 - mailDaysLeft) days.
  Outside the repo: the WoW BavvbScan folder now holds 1.3 plus Favorites.lua (copied by hand from his 4:35 PM save
  file; the live app's File > Link game addon folder takes over once he links it there) and ApiPrices.lua (sync).
  Josh has since linked the addon folder on the live site (confirmed 2026-11-23 late); the sync writes ApiPrices.lua
  on its own (sync.log 02:56 UTC "ApiPrices.lua: Alliance 7035, Horde 6884 items"). Cloud collector runs failed from
  03:40 to 05:10 UTC (a5b08db; see Collector > cloud run checks out only collector/): the fix 8d9f9a2 was committed at
  sign off but NOT pushed (the summary wrongly said pushed), so four runs failed and those hours are lost. Pushed
  05:24 UTC. Lesson: at sign off, check `git status -sb` for "ahead" before saying something is pushed.
2026-11-23 (late session): Portfolio layout (fa4f2cb, pushed; Josh: "looking really good"): one grey bar per plan
  with the column labels in it, groups unbanded and indented, no ⓘ marks in the columns (hover instead). Talk: Josh
  defaults to an even split when topping up; told him even is fine inside the plan weights' error, the case for the
  weights is that they encode his index-like thesis (even weights add an unchosen bet on small items), close only
  gaps under half / over double the target, with new gold, never by selling. He's thinking it over. Selling speed is
  not a concern for him (don't factor it in). Stranglekelp Avg paid: the ledger copies BavvbScan records only at the
  hourly sync (:55), Portfolio Refresh doesn't; a manual `collector/sync.mjs` run fills it.
  Checked 2026-11-24 05:42 UTC (Josh got the failure emails): the 05:40 run succeeded and stored
  snapshot-20261124T052520Z; the 03:40-05:10 failures were all a5b08db. Lost: Blizzard updates ~03:20 and ~04:20 UTC.
  If a failure email names a run after 05:40 UTC 2026-11-24, it is a new problem.
2026-11-24 (short session, no code): PC off ~3 AM-1:30 PM local; the logon sync stored the 9 waiting snapshots at
  1:34 PM, 0 problems (Blizzard's ~15:25 UTC update is missing, refresh moved :25 -> :26 again: a skipped update).
  The shuffle app then sat on "API: reading…": Chrome's `queryPermission` on the stored auction-folder handle never
  returned (found with a console step-through; no error, the promise just hung). The saved save-file and linked
  BavvbScan.lua handles hung the same way ("Loading your edits…" stuck, no "Linked:"; edits fell back to the browser
  copy, which is safe: newer savedAt wins on reconnect). Fix: File > Change auction data folder (worked); for the
  others chrome://restart or re-pick (Open save file / Link price file). Josh's outcome on those two not reported.
2026-11-24 (afternoon session): "the app reads no BavvbScan data, only API". Cause: nothing imported since 00:03
  (price history and the save file untouched since then) while both accounts' BavvbScan.lua held complete 2:01 / 2:12 PM
  scans; the stale import loses to newer API data per item, so every price showed API. Same Chrome permission hang as
  the morning (linked file and save file never re-picked). Told Josh to re-pick both. Then the File menu clean-up (see
  UI), pushed and live. Josh hasn't reported whether re-linking fixed it.
2026-11-24 (evening, advice + analysis, no code): Josh is weighing dropping Tailoring (Mooncloth ~12g/day; kept for a
  vendor-shuffle recipe that may come with the 12-09 raid; ~300g to re-level) for Enchanting to disenchant BoP
  Leatherworking crafts. Facts from Josh: on Forever disenchanting needs only Enchanting skill 1; he has the BoP LW
  rare patterns (Skycaller/Defender's/Prowler's/Mender's... lines). BoP = only the crafter can DE, so Enchanting must be
  on the leatherworker. Priced all 132 BoP LW DE-able recipes with the app's model (his save file, API 22:26 UTC
  snapshot, col 3; script scratchpad only): profitable only at ilvl 45 -> Small Radiant (+0.27-0.30g A, +0.23 H),
  ilvl 47 shoulders -> Large Radiant (+0.31-0.34 A, ~0 H), ilvl 30 helms -> Large Glimmering (+0.15-0.21 A, +0.04-0.12
  H); everything else loses (ilvl 52-55 -1 to -4g). Time isn't the limit; shard demand is (~100-200g/day A, less H,
  rough). Break-even to switch now vs after the raid: 14 x daily profit > 168 + 300 x p(recipe) (~23g/day at 50%):
  advised switching if Tailoring is on the leatherworker; watch Radiant shard prices. My 2026-11-21 shuffle scan had
  missed these recipes. Josh's decision not reported.
2026-11-24 (late evening session): BavvbScan in-game shopping list, built with Josh step by step (see UI > In-game
  favorites panel): 1.4 shopping list made in Auctionator directly (e6ea92d, pushed and live: Favorites.lua now always
  carries vendor buy prices + settings.useVendorBuy), then 1.5 for his crafting-to-disenchant shuffles: margin per
  craft (10s, his choice of a fixed amount over a %), exit per recipe with a click switch, max prices in Auctionator,
  warnings, and `/bsf` (0ad9170, committed, NOT pushed). Josh checked both in game ("working great", "everything looks
  like it's working well"). Then the **Session** line in the list view (expected profit = crafts x profit per craft;
  "At least" = paying every max price; `Core.session`, tested): built 11-24; Josh checked it in game and it was
  committed 2026-11-25. Explained to him: caps give every AH reagent the same % headroom
  (paying every cap keeps the margin; doesn't move room between reagents; scaled from today's cheapest-15% prices, so
  a reagent oddly cheap/dear in the scan gets a tight/loose cap); the scan and the list are per account, a scan counts
  only on its own faction, Favorites.lua and ApiPrices.lua are shared. Offered, not taken: actual (after-the-fact)
  session profit from the mail ledger (needs session start/stop; shards sell over days): Josh chose the expected
  version. His favorites weren't reaching the game: the Chrome permission hang again (Favorites.lua last written
  11-23 19:49, save file 11-24 00:04); he re-linked the game addon folder (Favorites.lua rewritten 18:06); the save
  file was still dated 00:04 at 18:07, re-pick asked, outcome not confirmed (check its date next time).
2026-11-24 (night session, crate analysis only; files in data/private/crate-analysis, nothing committed there):
  Josh's 49 more crate openings added (56 of his own; not via the Wowhead client, separate data). His saved Wowhead
  page was a stale cached copy twice (61 openings); the live page had 116, typed from his screenshots into
  wowhead-table.json. Report 20261125_0249 (172 openings): agreement 1.38 A, 2b 4%; ceiling 11.6k/day A; growth
  passes on Alliance but not Horde, so "not shown". Preliminary view told to Josh: crates shape the supply of their
  goods (high confidence), share size uncertain, crates one strong factor in price falls but not the whole story
  (Gromsblood flat, Plaguebloom -47%). Notable non-herbs: Devilsaur Leather (-29%, Josh: normally 10g+ at this
  phase), Winterfall Firewater, Righteous Orb, Essence of Air. Report now has herb price changes and a Notable
  section; Josh wants Alliance only and minor discrepancies skipped (memory).
2026-11-25 (long session, talk + Market changes): money psychology (Josh holds ~2,000g liquid, needs 1,000g: a
  full recraft of his items ties up ~1,000g, and he wants room for snap opportunities; settled on a ~1,000g floor
  and sweeping the excess into the plans by a standing rule, not daily decisions). Then a portfolio review and his
  raid-consumables weights, worked out with him: herbs (Blindweed ~50%, Dreamfoil 20, Plaguebloom 15, Wintersbite and
  Arthas' Tears 7.5 each; Silversage, Gromsblood, Icecap out by his crate/supply rule), flasks (discussed Death Lotus
  30 / Demonsage 52 / Marefoil 18 given Death Lotus's 40g vendor cap; his plan still showed 25/50/25 at the end, his
  call). His reasoning, kept in memory (josh-supply-crunch-view): a spike needs demand shock against limited supply,
  bots favour instances so open-world herbs are supply-limited, crate items need a very strong use; Frenzy vs Major
  Mana share the potion cooldown on mana-using physical DPS (warriors/rogues a minority), so Dreamfoil + Major Mana
  hedge Frenzy; low potion use overall is a "disaster case" he doesn't plan for. He bought catch-up lists I built by
  hand (Auctionator strings with +50% caps) and cleared Alliance Blindweed/Demonsage on the way (don't comment on his
  market impact: memory). Market changes, all pushed: max price on the Plan's lists (+50%) and the 7-day price for
  Portfolio Value and list amounts (652cb73); BavvbScan Session line committed after his in-game check (2b86c75);
  Portfolio % of group with green/red drift (see Portfolio). Rebalancing rule told to him: act only when a line is
  under half / over double (now coloured); new gold fills gaps, overweights from gains are where to sell first.
2026-11-26 (short session): /bsf favorites rows now show the product's AH listing price (per unit, before the cut)
  with the best-exit profit in brackets (f5b6fbe, pushed; FavPanel.lua copied to the WoW folder; Josh: "this is good").
  First try put it on the breakdown's exits line: "summary line" meant the unopened row. Restate such requests first.
  Later (same day): /bsf rows now show and switch the exit each recipe is judged on, shared with the shopping list
  (4e825b2, pushed; FavCore.lua + FavPanel.lua copied to the WoW folder; Josh: "looks good"). He kept the short exit
  words (DE / AH / Vendor) rather than full names; the best exit, when different, is in the exit word's hover.
2026-11-28 (short session): Forever Market **Net worth** tab (see Forever Market), built on Josh's choices (own tab,
  no faction switch, Simone included, rough stretch shown); Josh: "it looks good". First figures: 13,700g now (2,207g
  gold, 11,493g goods), 8,611g on 11-23. The old Market server returned "not found" for the new API until it was
  stopped (restart Market after server changes, as noted for Portfolio).
2026-11-29 (analysis only, no code): house 119 = NA RP Alliance (see Collector > Houses; doc note from earlier that
  day). Josh asked for a neutral check of sold/day for EZ-Thro Field Transporter: Gadgetzan (260819) and SAF-T
  Emergency Ripper: Everlook (260820) before levelling an engineer for them. Found the 2-hour-listing blind spot (see
  Our sale-rate estimate) using his LW sales as benchmark; the transporters are mostly posted 8/24 h, so their figures
  hold: ~19-26/day Gadgetzan, ~16-19 Everlook (Alliance). Profit/craft at the day's prices: Gadgetzan ~7.5g if Gnomish
  (crafting the Ultrasafe Transporter, Gnomish-only) or ~4.3g buying it (6-10 listed, ~3/day); Everlook ~0 buying the
  Dimensional Ripper (Goblin-only), ~2.9g crafting it. Whole-market ceiling ~190g/day vs ~470g/day from his Dawn
  Armor + Hide of the Wild over the same week; prices sliding (new recipes). Josh: "now I can rest easy" (not going
  for it). Scripts were in the scratchpad only.
2026-11-29 (evening, short session): Cycles review on 14 days of data (Alliance, Hide thin, Held on 75%+: 67 rows,
  mostly evening buy -> morning sell: Vulture Gizzard, Waylaid Crates, Superior/Greater Mana Potion, Thick Leather;
  Max gold/day sums to ~1,300g but is a ceiling, realistic tens of g/day). Josh found Window / Hours buttons did nothing:
  each click took 40-60 s server-side with no feedback; fixed (f35d367, pushed; Josh: "seems to have worked").
  Faction tab still ~11 s after a new snapshot (not looked into; raise only if he notices).
  Then explained the Price history heat maps (vertical bands = daily cycle; the hour map colours raw prices, unlike
  Cycles' per-day ratios, so a trend over the range can fake or hide bands: check By day first, compare within a row,
  use 7 d when trending). Josh: "understood". No code changes.
2026-11-30 (long session): resist gear in the Plan/Portfolio (TSM-group wallets NR/SR in Speculation, random-suffix
  pieces held per suffix and valued at cost; see Portfolio tab; 9f02e89, pushed; Josh: "this looks good"). Outside the
  repo: plan.json got the NR/SR wallets (0%, lines Small; Josh to weight them), portfolio.json `manual` (2 items at 2g);
  backups `plan.before-resist-2026-11-30.json`, `portfolio.before-manual-2026-11-30.json` on F:. Market server
  restarted on the new code. Then talk (no code): Josh dropped cross-wallet target weights for an expected-value frame
  (per bet: chance x win + downside; new gold to the best bets, holdings stay; cheap long shots every session; binaries
  bought before the raids reveal needs; Hunter book sized by what he'd accept losing). His rules: market absorption is
  never a constraint; raid consumables don't move in lockstep (supply side per item); protection potions are binary
  (10x or flat). His dated calls (revisable with dated lines until each bet resolves, then scored) are in
  `data/private/investment-calls.md`; the one-page shopping sheet is `data/private/shopping-plan.html` (keep its
  order in step with the calls). Hunter-book loss limit is a blank for him to fill. **After 12-09: offer to score the
  calls** (calibration of his 60-70% and long-shot calls; inflation ~2x check against items he holds no position in).
2026-11-30 (late session, talk + analysis, no code): Josh's Greater Mageblood thesis (recipe 3 Blindweed + 2 Arthas'
  Tears + vial, vendor recipe; every mana user incl. physical DPS, no shared slot, stacks with Greater Cleric's = 3
  Tears; buyers have paid up to 20g/elixir). New call recorded: Arthas' Tears 90% x 10x, floor 1-2x; Frenzy bear call
  60-75%. Plan: bring Tears up to equal his Blindweed (2,662 vs 619 held), keep Dreamfoil but add no more; he adjusts
  the Plan himself. He heard my concern (10x needs ~2g Tears; farm supply response) and disagreed: don't re-raise it.
  Confirmed (same day, short session): `shopping-plan.html` now has step 2 "Greater Mageblood" (buy Tears up to his
  Blindweed count; Blindweed listed as the held other half), Dreamfoil stays in Hold with no new buys; the split, Hunter
  book, Hold and sell-first steps moved to 3-6 (Tears put ahead of the split as his strongest call; offered to move it
  into the split instead). Undermine Satchel checked (weekly quest, 1,297 openings): < ~4% of Alliance
  Tears supply, < ~2% Blindweed, worst case (crate README, `crate-analysis/satchel.mjs`).
2026-12-01 (talk only, no code): 8 days before launch Josh debriefed regret about not having done more (triggered by
  Discord chatter and consumable prices rising a week early). Recorded in `investment-calls.md` under a new "Hindsight
  check" section: his all-in pick (flasks), a category ranking with his reasons (1 flasks, 2 Greater Mageblood (he
  noted the 5-herb recipe compresses how far Tears can rise), 3 mana consumables, 4 protection, 5 cheap misc as regret
  insurance; Hunter book, E'kos, resist gear unplaced) and his holdings that day (flasks largest, ~1,715g). Prices at
  the 20:04 UTC snapshot, vs 7 days: Elemental Earth / Fire / Dreamfoil ~+75%, Tears and Black Lotus +30%, flask herbs
  flat. At the 12-09 scoring, read the ranking back against outcomes. Ad-hoc scripts (holdings by bet, price changes)
  were in the scratchpad only.
2026-12-02 (short session, calls only, no code): two revisions in `investment-calls.md`. Flasks: far fewer classes
  use them than Josh realised; no longer his #1 category (new rank not set), odds not re-set, **no more buying** (holds
  what he has, not selling). `shopping-plan.html`: step 3 is now protection + E'kos only; flasks moved to Hold. Dark
  Rune: may rank higher on its own (players run the weekly quest, not Scholomance; that quest should hit Scholomance
  ~1 week in 4 unless bugged: in game files, not yet seen in game); odds not set, sheet unchanged. When he re-calls
  flasks or Dark Rune, add dated lines and update the sheet.
2026-12-03 (late session): the /bsf revamp into a crafting window (see UI > In-game crafting window): 852ae9a (sold/day
  in ApiPrices.lua, all recipes in Favorites.lua), d90d73a + 6f052c5 (the window; transmutes left out of Crafts).
2026-12-03 (day session; **where we left off**): BavvbScan 2.1 (456af5e, pushed): Craft next, Buy for queue
  (VendorBuy.lua), mailbox reminder on the Craft next button. Josh checked in game: docking, hover, click opens the
  recipe, queue, Craft next (count-down, interrupt), mailbox reminder, Shopping tab and Make list: all working.
  Later the same day: Buy for queue checked (single items), button moved below the merchant tabs, Total expected cost
  on Shopping (checked). Evening: queue order arrows, Bags/Mail green/red on Shopping, AH column (Cost moved to the
  hover) on Crafts, all checked in game and pushed (7f1a318). Late evening: the window docks 52 px right of the
  profession window (was 4; it covered the profession tabs on the window's right edge), checked in game (f495b53).
  Still open: the first bundled vendor item (whole bundles, not 5x too many). Josh reports
  issues as he finds them. WoW folder holds 2.1 (toc, CraftPanel.lua, VendorBuy.lua copied 2026-12-03); FavPanel.lua is still
  there but not in the toc (harmless; delete when convenient). He has no Alchemy character yet.
Unconfirmed from the 11-17 morning (raise only if relevant to what he is doing): a big sales mailbox through BavvbScan 1.2,
Xfaction Bavvb / Jeder on 1.2, Xfaction Two's and Xfaction Horde's first records, a Skinning Knife gold send end to
end ("1 gold sent", History row, no knife in stock, seller's gold matched later), the Faction tab without the two
checkboxes (Market restart), a seller's Blackwater gold matched to an item transfer, a wrong-cut flag, a won mail
emptied across two visits. Josh funds Horde with Skinning Knife sends (Horde Xria lists, Jeder buys). If he later
wants per-item gold cost in the tracker, the design is: 17.6% of the net gold an item took from the buying side's
pool (credit for gold it brought), leftover = 17.6% of the float.
Earlier state (2026-11-13 evening): Forever Market steps 1-7 done; its new look and sales tiles are
done and checked by Josh. Cycles waits for data (shows "Still collecting" until items have 2 days with 12+ priced
hours that share hours: first rough results around midday 2026-11-14; amber "rough" until 7 days, ~2026-11-20);
Faction works now, with Steady and Sales/day firming up as data grows. Next: Josh uses Price history, Faction and
Cycles on live data and comes back with iterations; he wants to discuss adjusting the Cycles conditions (window,
stretch length, 12-hour day rule, 2-day minimum, a held-on threshold above break-even) once he has seen results.
Josh asks ad-hoc price questions about any house (e.g. Swiftthistle 2452 on PvP 2026-11-13: ~9s 40c Alliance 110,
~8s 30c Horde 113 vs ~2s 50c-3s on his PvE); answer from market.db (`prices`, cheapest15 per hour, local days).
The sales estimate's confidence was explained to him (Method check: ~96% of his buys, ~half of his sales caught,
misses = sales near listing end; leans low); rules change only with his yes after ~100+ more records.
Collection check 2026-11-13: every hourly snapshot stored since the Google timer took over (2026-11-12 17:40 PT);
one hour lost before it (2026-11-12 15:22 PT, manual-run period); the one failed run was the deliberate test; Google
skipped one timer start (09:40 PT) at no cost. Check 2026-11-17 (Josh asked): 107 snapshots 11-12 20:22 to 11-17
08:17 UTC, all 15 houses each hour, every run successful, sync "0 problem(s)", F: 857 GB free. One more hour missing:
2026-11-13 19:22 UTC; right after it Blizzard's refresh moved from :22 to :17, so likely a skipped Blizzard update
(unproven, run logs gone); no gaps since. The collector and PC sync run unattended (scheduled sync + name fetch
are normal background Node processes; don't stop them).
2026-12-03 (short session, docs only): CLAUDE.md passed the 150k-character limit (175k). Split: core rules, model, UI,
  leveling, open items and sign off stay in CLAUDE.md (~57k); BavvbScan, collector, Forever Market, trade tracker and
  this session log moved to `docs/` (1bca943). Sign off now appends here and checks the size.
2026-12-03 evening (talk only, no code): Josh asked about AH posting/cancelling in BavvbScan because TSM's cancel
  sometimes bugs out (he closes the AH, waits, retries). TSM SavedVariables are small (1.4 MB + 2.0 MB AppHelper on
  1120039#2, ~0.65 MB each on THOROCKTHEBOLD), so stored-data bloat is ruled out. Agreed: try Auctionator's Cancelling
  tab, keep TSM for posting, build nothing yet. A Post tab (one click per post, floor = craft cost + margin from FavCore,
  confirm when far under the 7-day price) is the option if posting potions in bulk becomes a chore; if Auctionator's
  cancel also hangs, suspect the AH server. He posts single epic crafted gear, and potions in bulk soon. The old
  background session that did the docs split was stopped on his request.
2026-12-03 late / 12-04 (short): BavvbScan Shopping tab's Total expected cost now sums Need (the whole queue's
  reagents, whatever is held) instead of Buy (still to buy); the max-price hover figure follows. Josh checked it in game
  (b0986a4); CraftPanel.lua copied to the WoW folder.
2026-12-04 (talk only, no code): Josh's addendum to the mana/crate thesis: earlier versions let Reals buy tier gear
  (lasting Real farming); Forever doesn't, so crate flow may fall after launch and every crate item may be less
  suppressed. Then: the weekly quest (random dungeon) is a partial replacement; a crate costs 5 Reals, a run's bosses
  give ~15 (3 crates), ~30,000 Alliance 60s (replaces ~6,000). Sum: ~12.9k crates/day if all do the weekly (~9k at
  70%) vs the 11-29 report's ~15k/day ceiling, so likely a dip, not a collapse; Dark Rune (Scholomance only) is the
  exposed item. Recorded in data/private/investment-calls.md (Revisions) and crate-analysis/README.txt (facts). Odds
  not re-set. After 12-09: look for crate-item new supply falling vs the controls.
2026-12-04 (Faction tab): Josh is flipping Horde -> Alliance (knifed 200g to Horde, items back via Blackwater listed
  at the Horde buy price). Explained Profit / unit (sell x 0.95 - buy / 0.85): the 15% Blackwater cut is refilled per
  unit; the first knife (the Horde float, ~30g on 200g) is a one-off, not in the figure. Shown: the transfer listing
  price never changes the cost (always buy / 0.85); it only sets how much gold returns with the item and what a sniper
  could make (buy / 0.85 = the item refills the float, no knife; 1c only pays on a final round when no gold is wanted
  on the far side). Josh stays with the buy price (declined a "Transfer at" column). Built (his yes, no switch): Faction
  prices from the newer of /bscan and the hourly snapshot per faction; items missing from a newer scan drop out; source
  line with ages; checks every minute while open (~1 ms a check) + Refresh button. Server restarted for him.
2026-12-04 (crafting window): Josh asked for all recipes in /bsf, not only learned (Alchemy first). Already there: the
  "Known recipes" button toggles to "Known + unknown" (it reads like a label); Josh: "perfect, it works". Fixed: the
  Add box's border art clipped the TSM column (Crafts right margin 92 -> 104, 302c4b9, copied to WoW, checked by Josh).
  Rosecap showed Wowhead's 3s 80c vendor price in Magenta Dye: pointed him to Prices > Vendor buy > "No vendor sells it"
  (the app rewrites Favorites.lua; /reload).
2026-12-04 (long session): Fixes and features, all checked in game or by Josh and pushed: Buy for queue re-checks
  after the merchant opens (C_MerchantFrame.GetItemInfo is nil until item data loads; a45b9f7; 20 Crystal Vials exact);
  BavvbScan 2.2 NPC dialogue skip (Gossip.lua; Blizzard's window selects via SelectOptionByIndex; per-conversation
  lock; f8a8915); /bsf crafting time (two font strings; efa71ba); Net worth tile for goods at the newest snapshot's
  prices (7-day price lagged ~2,000g; 5a216ca); /bsf spike marker at 1.5x the 7-day price (ApiPrices.lua week table;
  47a8077). A test-only fix (in-game test opened on Josh's saved Shopping tab; 040841c).
  Mistake and correction: I claimed our sold/day ran 4-10x too high for herbs (ratio to TSM, plus partial buys flat)
  and pushed warnings + a TSM-based Faction filter; the Method check on Josh's TSM records (both accounts, ~9,700
  records) showed 13% of his visible cancels leak and the estimate undercounts real sales, so it was reverted
  (8254bac). The Tears watch (data/private/tears-watch, Windows task to 12-12) was rebuilt on price and stock only.
  Analysis (data/private; details in investment-calls.md): calls re-stated in prices, herb splits within products,
  flask herbs as a speculation control, an ordinary-goods basket as inflation control (+5-12% in two weeks), the crate
  report rerun (ceiling ~29k/day Alliance, growth not shown), herb vs product growth (Dreamfoil furthest ahead on PvE;
  Josh: product margins race to the bottom, so margin level is no signal, growth lag is), NA PvP 110/113 comparison
  (departures rebuilt for 110/113 into crate-analysis/departures-pvp.db by build_pvp.mjs). Decisions recorded there.
  Josh asked for independent judgment, not agreement (memory saved).
2026-12-05 (analysis, no code): PvE 111/114 vs NA PvP 110/113 on raid consumables and reagents (~230 items: alchemy,
  cooking, enchanting, engineering, first aid products skill >= 240, their reagents, Josh's bet items). Scripts in
  data/private/pvp-comparison (README). Baseline +4% over 4,274 items; tiers: PvP-fight consumables 2-3x, raid goods
  ~1.2x (rising), bulk ~1.0x, mining cheaper on PvP. Major Mana 1.27x both factions vs Dark Rune 1.57x/1.37x, explained
  by supply elasticity (craftable from crate herbs vs Scholomance-only). All-15-house check: small houses noisy; Dark Rune
  doesn't follow the PvP fingerprint. Follow-up test after 12-09 recorded in CLAUDE.md.
2026-12-05 (evening, long build session for the alchemy plan): /bsf Craft next makes a missing crafted reagent first
  (FavCore.makeFirst; still one order per press; that order doesn't count the queue down), Shopping's
  "Crafted reagents: make / buy" switch (a calculation change Josh approved; buy = no crafting in the window's costs),
  held crafted reagents listed as covered (5e1d3ce); BATCH DONE / STOPPED notice with a Craft next button (Josh: works).
  BavvbScan 2.3 (fb24ae5): BavvbScanPrice for TSM + 14-day range (10th/90th percentile) in ApiPrices.lua; TSM patch kept
  private (licence) in data/private/tsm-patch (sources renamed to letters only after Josh found digits invalid;
  tooltip labels patched too; sold/day rounded). 2.4 (aedf976): crafting book (crafts, posts, vendor buys) into the
  ledger, checked in game. Vendor bundle-of-5 rule (17d0d1e; Crystal Vial 5s; my claim that /bsf used 25s was wrong:
  his save file already had 5s). Forever Market Crafting tab (b778797): FIFO per item and faction, opening stock from
  the holdings log, Refresh copies the ledger first. Analysis: no weekday cycle before launch; flask margins 1-3g
  tracking herb cost; thesis = alchemy changes the buyer to raiders, edge = herb-price gap vs day-of crafters;
  points of failure talked through, his answers recorded; warning-signs check (data/private/warning-signs, phrase
  "warning check", baseline 2026-12-05_1859). Commit/push blocked twice by the auto-mode permission check when Josh
  hadn't asked for that commit; done once he said so.
2026-12-05 (late, Crafting tab with Josh): "Refresh does nothing" = his Market server started 3 min before Refresh was
  added (restarted). "Not recording correctly": BavvbScan 2.4 shared the bag increase over waiting crafts, and elixirs
  posted mid-batch gave 0.1 a craft (41 of 50 made); 2.5 lowers the start count by posts and refuses shares under 1;
  Market counts old < 1 records as 1 (4f88c47; copied to the WoW folder, cf42d71). Kit cost looked low: FIFO took Major
  Mana Potions from his 550-unit stockpile at November prices (5g 59s vs ~6g 89s paid that batch); Josh kept FIFO and
  chose opening stock at the AH price at the start + Cost each now / Margin now. Cancels/expiries: TSM's csvCancelled /
  csvExpired already hold them back to 11-04 (checked against tonight's 21 cancels), so Market reads them; a BavvbScan
  recorder and a ledger copy were not built (Josh declined). Columns reworked to per unit sold with a period switch
  (Josh: totals since the start go stale as prices move; he wants whether the craft pays, not overall profit),
  accounting parentheses, Margin now minus Deposits each, drag/hide rows (checked in headless Chrome on a test port).
  "Epics excluded?": no, Simone's crafts were saved 3 min after the hourly sync; Refresh copies them. Pushed ec2ffae.
2026-12-06 (/bsf screen space + analysis talks): Josh's screen was crowded (AH + profession window + /bsf) and he used
  the Blizzard window only for stock. Built (4515b5b): "(n)" stock after Crafts/Queue product names from
  TSM_API.GetPlayerTotals (cached; sold auctions drop on the "buyer found" message), hover breakdown with only the chosen
  exit as "Profit", the game item tooltip behind `/bsf tips` (he tried it, preferred the old tooltip: default off),
  Compact mode. First compact shrank the profession window with SetScale and broke its bottom bar; now it moves the
  window off screen (anchors restored) and /bsf drags (compactPos). Josh: compact and dragging work; Craft next from
  compact untested. Analysis (Alliance, house 111): raid-goods basket fell to ~11-20 (new flask herbs settling), flat to
  11-24, +3%/day to 11-30, +10%/day 11-30..12-02, then stalled; Fire, Earth, Flame Sac, Dark Rune slipping by 12-05.
  Thanksgiving did not reduce supply (fresh units posted and AH listings rose; sales rose faster; Elemental Earth the
  exception). Winners on current holdings: Blindweed +427g, Earth +412g, Flame Sac +313g; losers Marefoil, Shardtooth.
  Dreamfoil held 1,290 at 20s 31c; John's 2,335 (37s 27c, in TSM's own buy log) went into ~610 Greater Arcane Elixirs
  made before the crafting book started, so they are opening stock in the Crafting tab; Josh declined an estimated
  back-fill.
2026-12-06 evening (batch selling floor): /bsf batch notice enlarged to 96% x 94% (2c1b036; Chrome was only partly
  covering WoW). Josh asked how to pin a TSM Auctioning floor to a batch's crafting cost. I first argued for a
  replacement-cost floor (TSM `crafting`); he corrected me: a floor only binds on drops (my "herbs dearer" case was
  wrong), he holds through drops, sells in batches and wants no 10-20% loss without checking. Built BavvbScan 2.6
  (fd172b8): craft records carry `cost` (/bsf's cheapest path at that moment), BSCost = units held (TSM totals) costed
  from the newest crafts, rest at today's cost; he chose craft-time cost over FIFO paid cost (no sync lag; cheap herb
  stock would understate the floor). TSM patch: BSCost source (only it is invalidated on bag/mail/auction events) and the
  tooltip's Crafting Cost line replaced by "Your crafting cost" with profit after the 5% cut from BSNow (TSM's crafted
  value was blank: TSM's crafting list for John has no flasks). Checked in TSM's code: custom sources are deleted only
  for invalid names, so never name one after a price source (my earlier `bscost` suggestion was wrong). Josh: works on
  both characters.
2026-12-06 late: Leveling planner: `excluded` recipe list in data/config/leveling.json (honoured by parse_pages.py),
  first entries the six Discolored Healing Potions (need a quest; Wowhead lists them as trainer); leveling-data.json
  edited to match (d6aae90, pushed). Josh asked why AH activity peaks ~8-9 PM PT: market.db, house 111, 14 days, units
  sold per hour (certain + probable departures, per-hour rate): plateau 4-10 PM PT within ~10% of the top (8 PM 327k),
  low 3 AM (166k); listings peak 9-10 PM. Departures are labelled at the later snapshot (~1 h late); the peak is where
  US time zones' evenings overlap. Not checked: the player mix by time zone.
2026-12-06 night: Forever Market Crafting tab (4ae2eb3): profession switch (All / one per profession with crafts on
  the faction; filters rows and tiles), under All one section per profession with its profit and stock at cost,
  clickable headers close/open a section (per browser), click-to-sort columns inside each section (blanks last; dragging
  off while sorted, "↺ Your order" restores). Josh approved the plan (sections, sort remembered) and checked both steps.
  Page-only change: no Market restart.
2026-12-07 (analysis tool, private): /bsf max prices explained (flagged recipes under the margin or with an unpriced
  reagent set no caps; THOROCKTHEBOLD's margin is 10g). Then a raid-week cycle tool for the alchemy plan in
  data/private/raid-cycles/: first a verdict-style weekly report (cycles.mjs; a week-median reference made every
  product "buy Tuesday 00-06", a trend artifact, fixed with a rolling +-3.5-day median). Josh: he wants a picture of the
  gaps, not a checker; the noise is the opportunity. Built gaps.mjs + gaps.template.html -> gaps.html: cost to make vs
  sale after cut, dips (one per stretch, judged against the best 6-hour sell window in the next 7 days), sell moments
  shaded (+10% over +-3.5 days), crafts' worth listed near the dip cost. Josh: "this is what I wanted". Pre-raid data
  only. Correction made in talk: I had said raids were already open (today was 12-07).
2026-12-07 evening (BavvbScan 2.7): BSCost on the posting account now knows crafts made on the other account. Options
  discussed: a PC-written file, the cost carried in the mail text (all in game), addon messages (both online). Josh
  first liked the mail option, then chose to keep it out of game. collector/sharedCrafts.mjs writes SharedCrafts.lua
  (every account's crafts) from updateLedger's parsed books, on Market's Crafting Refresh and in the hourly sync;
  Book.lua Core.mergeCrafts (GUID + record id; own copy wins; record ids are text, a first run wrote NaN, fixed before
  use). Market restarted for the new Refresh. Josh checked in game: works. a6c1188, pushed. Reran gaps.mjs (pre-raid).
2026-12-08 (talk, private notes only): recorded Josh's gut reads the day before raid launch in
  data/private/investment-calls.md: raid-recipe materials spike at recipe access; possible rep-gate dip at launch with a
  recovery within the week; herbs "fairly" valued (inflation from here); decision to slow investing and hold gold.
  Baseline prices from market.db (house 111, 12-08 22:23 UTC). Raised once: "fairly valued" vs his 12-04 herb good
  prices; Josh: don't worry about it for now.

2026-12-08 night (recipe check + auto-update; 50883a4, 5f1749f, pushed): Josh asked whether the addon could read
  recipes from the game and keep itself up to date. In-game tests: C_TradeSkillUI.GetRecipeSchematic exists on Forever;
  the window lists 593 Tailoring recipes (74 learned) vs 417 in the app (client data includes non-Forever recipes, so
  Wowhead stays the source for which recipes exist). Built in two steps with his yes each time: BavvbScan 2.8 recipe
  check (window open only, Josh's choice; full-screen red notice he "can't miss"; /bsf marker; /bsf mismatches; log to
  F:\ForeverAuctionData\recipe-changes.jsonl), then 2.9 auto-update (/bsf patched in memory, records -> recipe-game.json
  via sync/Crafting Refresh -> app uses the game's recipes, Model section updated). First run: 35 Leatherworking set
  recipes (Skycaller's, Stalker's, Stormrider's, Totemic, Warden's) need less of one reagent than the 11-15 pages; loop
  closed in game the same night. Also: Dawn Armor BSCost differing per character is by design (held units differ).

2026-12-10 (talk only): after raid launch Josh debriefed outcomes (moonshots failed, safe bets paid; end-game
  patterns moved into the new raids as random drops). Processing talk, no figures; no code or data changes.

2026-12-10 evening (talk only): the flask recipes Josh had been upset about are open to everyone, and he is the main
  crafter posting flasks, uncontested. He talked through feeling happy plus guilty (about the earlier outburst and
  about undeserved luck). Then an economics explainer: derived demand (Marshall), economic rent (Ricardo), fixed
  proportions: a cheaper reagent's saving moves to the limited reagent while the product price holds; cost sets the
  price only when supply can grow (Marshall's scissors). Established ideas, with assumptions (crafters compete,
  no substitutes, prices adjust quickly). No code or data changes.

2026-12-11 to 12-12 (paid cost + live common pool; 35d8f11, 7ba17ff, 3136a1e, 616a4b8, 50b8740, e82045c, pushed):
  ecosystem check (all healthy; /bsf "out of sync" = 101 stale Tailoring recipe flags, Josh clears them). Josh: BSCost
  = his purchase cost from now on (his cheap stock is used up). BavvbScan 2.11 BSCost paid / BSCostNow market
  (collector/paidCosts.mjs FIFO replay -> PaidCosts.lua, SharedCrafts pc); 2.12-2.13 CraftSync.lua: crafts, purchases
  and stock in one pool between Simone-Sharpe and John-Johnson via addon whispers (no TSM account sync, friends list,
  guild or chat filter; ToS-clean, information only); 2.14 BSPaid on TSM's tooltip. Bugs found in his tests and fixed:
  TSM-patch check case, 3 s freeze per bag change (measured with his /run, now ~1 ms), bye at Logout press, stock drop
  at logout/reload (TSM mail counted only after the mailbox opens: saved look used), hourly sync db handle. Talks:
  Marefoil/Death Lotus position from the ledger, Flask cost climb in a batch (FIFO), simultaneous logout.

2026-12-12 to 12-13 (BavvbScan 2.21-2.31, /bsf UI overhaul; 8b4d439 .. f87065b, all pushed): 2.21-2.28 small Stock
  and paid-cost features (held/target names, Stock switch for Make list, paid cost beside today's, won mails at paid,
  cheapest-first paid cost incl. collector/paidCosts.mjs, Crafts profit at the cheaper of stock or buying, Get column,
  Rune Thread AH-only at 50s). Then the overhaul Josh asked for ("visibility and usability are a complete mess"):
  mock-ups in data/private/ui-mock, Model.lua (2.29), the BSF window Window.lua (2.30: Crafts + detail panel, Queue,
  Stock, TSM-style takeover of Blizzard's profession window, many rounds of his in-game feedback on fonts, colours,
  columns, hovers), switchover (2.31: /bsf = BSF, CraftPanel.lua removed, Crafting.lua keeps Craft next / BATCH DONE /
  dialogs; tests moved to the model and BSF). After the switch: inventory basis in Queue rows, queued Crafts rows as
  averages (his call over my marginal suggestion), Keep % and max prices with inventory, inline Add on Crafts rows,
  Auctionator list in the Queue's order. 65 addon tests, 235 overall.

2026-12-13 evening (ed09014 + sign-off commit, pushed): Queue bag counts "stuck" during crafting. First fix: BSF redraws
  again 1.2 s after a bag change (PriceSource empties its held cache a second time after 1 s; nothing redrew after
  it). Real cause found from his /run output and screenshot: counts were right (67 Living Essence everywhere); the
  2.27 rule skipped held units paid above today's price (19 at 5g48s used, 48 at 5g92s skipped vs 5g66s today; 48
  Enchanted Leather all skipped as the dearest lots under cheapest-first). His design: bags always used > buy when
  cheaper > other inventory; built in Model.fromStock with two tests. (My first /run used the removed global
  GetItemCount: the Forever client needs C_Item.GetItemCount.) Gold-leak audit: no bug found; realized +6,583g on
  53,096g since 12-05 (Alliance, Market's crafting code on the ledger); vendor prices genuine; yields match (GAE 1.15
  vs 1); 235 + 77 tests pass; Arcane Salvager setting (deMult 1.1) to confirm. Dreamfoil: 900 bought on John at
  75s 61c vs Simone's 3:36 PM scan 73s 98c -> Queue said buy 720. Commodity buys arrive as one mail of hundreds of
  units (no per-listing match); subtracting his 900 only moves the price to ~74s 25c, so the market moved. Both a
  purchase-time rule and the subtraction are paused (CLAUDE.md Open items); workaround /bscan on the crafting character.

## 2026-12-13 night

- Stock tab price chart (3d/7d/14d/30d, hourly cheapest 15% + dashed 7-day; 30 days from ApiPrices.lua `hist`), held
  counts green at target, Queue crafts count editable (b306c82, 6eae8a5).
- Arcane Salvager removed completely at Josh's word ("I will ask for it if I need it"): model, Settings, recipe card,
  Favorites.lua deMult, FavCore.lua (copied to the WoW folder). His save file had it on (1.1), so DE values are ~9%
  lower than before. Workbook parity unaffected (the workbook had it off). 237 app tests pass.
- Josh confirmed Craft next / BATCH DONE, the recipe warning and the Stock tab work in play.

## 2026-12-13 late night

- Talk only (sounding board). Malleable Essence: Josh skips a speculative buy and holding stock ahead (thin supply caps position size, not price; capital tied up while the epics aren't selling yet). His capital-barrier thesis means crafting gets the margin. Watch for: essence rising faster than epic prices.

## 2026-12-13, last

- Talk only (personal sounding board, not about the tools). No code or data changes.

## 2026-12-14

- Explained the Flask of Natural Precision panel (top 24g 71s vs lines 18g 56s): queued = batch average at depth vs
  lines = one craft at unit prices; grey market line uses row.cheapest. Josh: depth in the cost was a mistake.
- Brainstormed a BSF cost redesign (next craft at its cheapest; "good for N crafts at your margin"; caps shared only
  among reagents to buy; editable margin; stock price bands in the reagent hover; Queue keeps depth). Paused for
  sleep; full agreed list in CLAUDE.md "Where we left off". No code changes.
- Later: explained unopened won mails (2.24: counted at paid price everywhere once a mailbox visit reads them). Josh
  flagged the Queue's "stock outside the bags only if paid <= today" rule for discussion in the revision. Stock tab
  "Max price" renamed "7-day avg" (7c11584, copied to the WoW folder). Signed off; all pushed.

## 2026-12-14, later

- Talk only (sounding board), no code or data changes; paused items stay paused. Josh is testing a material
  stockpile (~2,000g Leatherworking mats, ~2,000g Alchemy mats). Discomfort = unfamiliar concentration, not doubt in the
  thesis; small steps wouldn't test it (a small stockpile is just working inventory). Talked through: holding = loop
  margin + stock gain/loss (paid vs market at craft time, i.e. BSCost vs BSCostNow); one period can't separate method
  from tailwind. Josh's framing, accepted: the data is a reliable raw record (are crafts profitable), his own judgment
  of in-game shifts does the analysis; no tool to judge for him. Offered, not taken: record the stockpile baseline in
  investment-calls.md; a market.db check of 10-hour drops.

## 2026-12-14, evening

- Resumed the BSF cost redesign: Josh's two workflows (Alchemy bulk with top-ups, Leatherworking stockpile + profitable
  checks) need stock as a cost base plus top-up at real cost, stopping at the margin. Decisions: margin checked craft
  by craft; stock always used first wherever it is (drop the paid-vs-today rule); paid cost kept for the margin test
  (he rejected today's-price basis: buying cheap and converting is the strategy); one max price everywhere (dearest
  unit within the N crafts); Queue "good for N" with Set; market cost column for a feel of the market.
- Mock-up (data/private/ui-mock/flask-cost.html), then built BavvbScan 2.32 (FavCore.walk / steps / bands,
  BookCore.heldLots, Model recipeWalk / queueWalk, Window columns, panel, Queue). Real-data run (fengari): Precision
  21.53g vs market 24.81g, good for 326. Josh tested 14 steps in game: all good; follow-ups built the same evening
  (row hover trimmed, market hover grouped, reagents as a bill, Make list full amounts, minimize, left grip, progress
  bar, missing-reagents hover, click-to-craft). All copied to the WoW folder; the last batch not yet seen in game.
- Talk: stockpile experiment (discomfort = unfamiliar concentration; small steps wouldn't test it; holding = loop margin
  + stock gain/loss; his data is a raw record, his judgment does the analysis). BSCost confirmed to use the same paid
  rules (reflects what he spent).
- Late: Details button on each Queue row (Josh: from a "good for N" row to the recipe's unit prices). First version
  switched to the Crafts tab; Josh wanted it in place, so the card now opens beside the queue in the Queue tab
  (M.craftItem factored out of craftRows). Copied to the WoW folder; not yet seen in game. Signed off, pushed.

## 2026-12-14, last

- Talk only (personal sounding board, not about the tools). No code or data changes.

## 2026-12-14, night

- Pricing talk (Leatherworking, 7 days; private scripts in data/private/raid-cycles/): market margin since raid, 24-hour
  low-to-high gaps (3-hour hold), realized margins, deposits (~0.7% of cost) and cancels per sale (~3.5). Josh's "10% +
  deposits" judged reasonable (about bscost x 1.17), except Dawn Armor (cost + 11% reached 2 of 5 days).
- Stock targets: sales while listed preferred over total sales; listed time not measurable from TSM snapshots or a
  post/cancel rebuild, so BavvbScan 2.33 records his own listings at the AH (Book.lua "listed" -> ledger). Rerun the
  stock measure with them in about a week.
- Late: Marefoil shown in stock at ~1.78g (spiked market price) in BSF; records and sync checked fine, double count
  ruled out by Josh's /run; not reproducible after crafting (correct afterwards). Crafts' costs are recomputed by the
  PC hourly. TSM min for 10% after cut + deposits: bscost x 1.17.

## 2026-12-15

- New Wowhead page Aisarra Nightmeadow (Keeper of Knowledge, Guardians of Hyjal): 72 tier-set patterns (36 LW, 20 BS,
  16 Tailoring), each for Malleable Essence of Nature (8 legs / 6 other) or 1 Seal of Armorcrafting; Friendly + quest
  "Friendly Advice". All 72 recipes were already in game-data.json. Josh has the leg patterns only.
- Sales check for the 9 LW leg pieces (all same reagents, ~553g at Alliance prices; break-even ~582g after cut):
  only Wildstalker's Legguards sold on 111 (~9 probable departures since 12-11, 1,299g -> ~750g); Grovekeeper
  Legguards never listed on 111 (TSM region 0.11/day); Spiritcaller Leggings 40 h listed, no sales. Thin data.
- Favorites.lua edited by hand: group "LW tier legs" (the 9 leg recipes). Josh wants to stop relying on the web app for
  this kind of thing; the addon still takes its recipes from the app's Favorites.lua (offered: BSF building its list
  from known recipes in game, later).
- BavvbScan 2.34 (52718c0, pushed): Stock tab "Raw list" = materials short of target, full amounts, no max prices,
  own list "<name> raw" (first put on the Queue tab by mistake: he meant the Stock tab's raw materials). Explained:
  the Stock on/off switch for Make list is in BSF Settings ("Add Stock shortfall to the list").
- Consumables: Josh asked for a consumable addon like EllesmereUI + NovaConsumesHelper; what he lacked was a free order
  of EllesmereUI's AuraBuff Reminder icons, so we patched EllesmereUI instead (his choice) with a re-apply shortcut:
  addon/BavvbBuffOrder (/border window + movable flask button: order, rows Raid / Self / Consumables with per-reminder
  row tags, empty rows close up / keep, full names, a bags-only target per item and an Auctionator "Consumables"
  shopping list) and tools/ellesmere-patch (apply.mjs + "Apply EllesmereUI patch" shortcut on the Desktop and in
  Documents\Forever Web App; lines of our own in three EllesmereUI files; originals in data/private/ellesmere-patch).
  Josh confirmed order and rows work in game. EllesmereUI shows no reminders in rested areas, so the list fills
  outside cities; it is saved afterwards.
- Explained: tooltip "Your crafting cost" (BSCost, the held flasks' paid craft cost, newest crafts) vs BSF Crafts cost
  (next craft: your stock at what you paid, then today's listings); Natural Precision paid avg 15.34g (12-12) ->
  27.50g (12-15).
- Later: Josh confirmed BavvbBuffOrder's full names, targets and shopping list in game. Parsed the new Leatherworking
  page (12-15) and the unparsed Alchemy page (12-11 20:52) (5a662c9, pushed): Blessed Moonwell Water, Drums of Glory,
  6 Alchemy skill levels, Lich's Index Finger sell 2.50g -> 50s; the five Wowhead vendor prices removed again; bind
  types fetched (both new products: none).
- TSM min price: bscost x 1.17 too high (Timbermaw 1.10x cost all week, Black Dragonscale 1.08x now, Dawn Armor 0.98x).
  His manual rule is a gold profit: ~9-10g at 100g+ cost, ~5-6g under. Given: `(bscost * 1.007 + ifgte(bscost, 100g,
  9g, 5g)) / 0.95` (not yet confirmed that TSM reads it as intended).
- BavvbScan 2.35: Make list asked 11 of 30 Cured Rugged Hide with a fresh scan. His /run: cap 10.0162g (the cheapest
  layer). Cause: queueWalk took the lowest recipe cap; a recipe whose margin ended early (on another reagent) capped
  hides for the whole queue. Fix: lowest recipe cap, but never under the dearest unit the queued crafts buy in the
  walk. Test added (fails on 2.34). Copied to the WoW folder; not yet seen in game.

## 2026-12-16

Talk only, no code changes. Josh asked which reputation level unlocks each tier slot (Aisarra Nightmeadow). The saved
Wowhead page: legs = Friendly with Guardians of Hyjal + quest "Friendly Advice"; gloves, shoulders and boots =
"Further progress your reputation ... and choose to specialize in <slot>", with no level given (looks like a choice
of one slot). Same for all 18 sets (LW, BS, Tailoring). Pants of Conviction lists both the legs and gloves conditions
(likely a Wowhead error). Offered: read the "Friendly Advice" quest page if he saves it.

## 2026-12-17

- Desktop shortcut "Claude - Forever" (C:\Users\bavvb\Desktop): powershell -NoExit, cd to the repo, claude; Claude's
  icon. Josh pins it to the taskbar himself (Windows doesn't allow programs to pin).
- Asset clean-up resumed: tally rebuilt (24,832g goods, was 30,092g on 12-13, mostly normal trading). Xria Blacksmith
  done (3,263 Heavy Thorium gone; ledger ~3,700 bars sold since 12-13 for ~925g; 1,200 left on Xria Forever). Fused
  Wiring 366 moved Misc Bavvb -> Xria Forever, Azerothian Diamond 283 the other way. Paused at Misc Bavvb's tail.
- BavvbScan 2.36: what-if unit prices in the BSF recipe panel (click Each, type a price; line, total and the Your
  cost / Profit cards in amber; Reset what-if; panel only, cleared on another recipe). parseMoney accepts 1g50s,
  72s, 50c, or a bare number in gold. Compiles in fengari, addon tests 89/89; copied to the WoW folder; not yet seen
  in game.
- Later (talk + private scripts in the session scratchpad, no repo code): tier-piece sale check, Alliance 111, 7 days.
  Only leg pieces have ever been listed (none of the 54 gloves / shoulders / boots); 9 of 18 legs listed, ~25
  probable-sale departures in the week (~3/day for the set). Wildstalker's Legguards 9 departures, 5 of which coincide
  with Josh's own cancels (TSM cancel/expire records), so ~4 real; his 3 crafts (12-12 607g, 12-17 2x 457g) unsold
  after 57 cancels/expiries; cost now 391g (essence 70g x5 = 351g), break-even 412g. Justice Legguards 5, Legguards of
  Glory 4, Grovekeeper Legguards 3; Spiritcaller Leggings 0 in 3.5 days listed. TSM region sold/day exists only for
  Grimstitch Pants 0.42, Wildstalker's 0.16, Grovekeeper Legguards 0.09 of the 36 LW tier patterns.
- TSM operations "unassigned after every TSM update" (Josh's guess: faulty strings): TSM v4.15.14's code keeps invalid
  custom strings and drops a group's operation only when the operation no longer exists. The "500+" auctioning
  operation is gone on both accounts (Leatherwork`500+ / 2LW`500+ on #Default); 2LW`50+ / 2LW`100+ on #Default though
  their operations exist; nothing changed across that day's update (01:06 vs 12:22 saves). Cause not found. Offered: a
  task that re-applies the TSM patch at once after an update; a groups/operations snapshot with check/restore. Josh
  works around it for now and will say if it continues.
- Evening: BavvbBuffOrder 1.1 (18b6f96, pushed; copied to the WoW folder; Josh: "works"). Swiftstrike Shot (274388) is
  ammo (Bullet, no use spell, no buff), so EllesmereUI's custom consumables (they test the item's buff aura) can never
  track it. /border got an "Add item" box (item ID, link by shift-click, or name): key "item:<id>", row "(list only)"
  with held / target for the Shopping list, never an icon; x removes it; shift-click Reset keeps hand-added items.
  Offered, not taken: a low-ammo icon (one more EllesmereUI patch line).

## 2026-12-20

- Josh: crafting and buying on both accounts at the same time from the shared pool, one account ran short (Queue said
  he had reagents the other account was using). Built BavvbScan 2.38 in three steps, each on his yes:
  1. Queue claims (CraftSync QF/Q): each queue sends what it needs; each counts the other account's stock only less
     what that account's queue needs (own account's units first; I had first proposed "first queued wins", replaced
     by this symmetric rule, which can't race). Applies to Get/Buy, Make list, Good for, Crafts costs; "(n)" and Stock
     keep the full pool. Fix found while answering his question: Queue cards priced this queue's stock at the
     cheapest paid lots while the walk used the dearer ones; both now use the units this queue may use.
  2. Planned buys (UF/U, Josh: "skip any reagents that are spoken for"): where both queues buy a reagent, the one that
     started buying it first (since time; ties by name, John first) prices at the cheapest listings, the other
     without that many (FavCore.skipCheapest).
  3. Bought since the scan (Josh chose option 1, the mailbox purchase records, over an AH purchase hook): units
     either account bought after the listings' time come off them; records now carry bt = won mail expiry - 30 days
     (P message 10th field).
  Tests 251/251; copied to the WoW folder; pushed (Josh ran the push himself after regenerating the push token
  "wow-forever-tool-push"; git's store had erased the old one). Checkpoint before it: local tag
  checkpoint-pre-queue-claims, addon folder copy data/private/addon-backups/BavvbScan-pre-2.38. Not yet seen in game.
- 2026-12-19 (no entry then): 2.37, characters outside PARTNERS greet nobody (Xria-Forever whispered John-Johnson).
- 2026-12-20 (late): Stormshroud Shoulders cost check. Market cost ~20g/craft (Essence of Water 3 x ~4.8g is most of it);
  the ~9g came from two John crafts saved "made 2" (18:00:20, a shoulder posted the same second: posted() lowers the
  start count while the unit is still in the bags; 18:09:34, cause not found), so 197,280c / 2 per unit. BavvbScan 2.39
  (fc36461, pushed): made per craft capped at GetRecipeSchematic's quantityMax (kept in book.maxMade), old records
  corrected at login / TRADE_SKILL_SHOW (madeSrc "capped", madeBags), re-sent to the other client. Josh: build it in
  the addon, not from the web app. The ledger is append-only by id, so the two lines in ledger/2026-12.jsonl were fixed
  by hand (backup .pre-made-fix-2026-12-20.bak). Tests 252/252. Checkpoint: tag checkpoint-pre-2.39.

## 2026-12-21

- BavvbBuffOrder 1.2 (182d6ce, 1dcee0f; copied to the WoW folder by hand; not yet seen in game after the layout fix).
  Josh asked for a column showing items in the mail vs to buy, and consumables in a separate tab from buffs. Built
  after his yes: tabs Buffs (Raid + Self rows) / Consumables (Cons. row + items added by hand; a reminder's tab
  follows its row tag); columns Bags · Mail · Buy · Target (his order, more space between them after his screenshot;
  window 600 wide). Mail = this character's mailbox, the larger of TSM_API.GetMailQuantity (logs AH purchases when
  won) and BavvbScanMailHeld (last mailbox visit); bank and other characters still don't count. Buy = target - bags -
  mail, which is what the Shopping list now buys (was target - bags). Bags amber = short but the mail covers it.
  Window redraws 0.5 s after mailbox changes. With rows off, Up/Dn move within the tab. Tested in fengari with mocked
  game calls. Rollback: tag checkpoint-pre-border-1.2 + data/private/addon-backups/BavvbBuffOrder-pre-1.2.
- Later (2026-12-21): Josh saw the Well Fed icon (his food reminder, showing Swiftstrike Steak 250072) out of place
  and wondered about a mix-up with Swiftstrike Shot. Cause: EllesmereUI updated itself to 10.2.2 on 12-20 20:46 and
  replaced the three patched files, so BavvbBuffOrder's order and rows were off and EllesmereUI's own FvOrder (food
  always last, so a click doesn't cancel eating) showed. No key mix-up: the food reminder is "forever:wellfed", the
  ammo "item:274388" (list-only). All three hook points were still there once each; saved the 10.2.2 originals
  (data/private/ellesmere-patch/*.v10.2.2.orig) and ran tools/ellesmere-patch/apply.mjs. Not yet seen in game after /reload.
- Night (2026-12-21, 11:42 PM PT): Josh got a GitHub failure email. Run 51002516991 (07:40 UTC 12-22) stopped with
  "house list: HTTP 403" from Blizzard; the only failed run since 11-24. From the PC at 07:42 UTC, token, house list
  and house 111 (auctions + commodities, Last-Modified 07:32) all answered 200. Cause not known: a brief refusal or a
  block on that GitHub machine. Next run due 08:10 UTC, before the next refresh (~08:32), so no data lost if it works;
  not yet seen at sign off. PC sync healthy (07:55 UTC, 0 problems; it also showed the failed-run toast). No code changed.

## 2026-12-22

- BavvbScan 2.40 (e38e83a, pushed; toc + CraftSync.lua copied to the WoW folder). Josh: Simone's Crafts list showed only
  Wildstalker's Legguards held, though John had one each of three tier legs posted. The files saved at 11:03 had all
  three right on both accounts, so the count was lost in play. Three faults found by reading the code (details in
  docs/bavvbscan.md, Common pool): a post counted before TSM's own look at the auctions, refused addon messages lost
  but taken as told, no full list for a hello during the 5-minute count. Which one hit him is not proven. Three new
  tests; all pass (one unrelated live-files test hit its 5 s limit when four jobs ran at once, passed alone).
  Rollback: tag checkpoint-pre-2.40 + data/private/addon-backups/BavvbScan-pre-2.40.
- "Font in my TSM mailbox is too big": TSM 4.15.15 (installed 11:03 that day) made table rows taller and text larger;
  no setting found. Told him: Shift-drag the resize handle scales the window; right-click resets. Offered smaller text
  in the private patch. The update also removed the TSM patch (BSCost etc.); apply.mjs works unchanged on 4.15.15
  (tried on a copy first), and Josh has since run the shortcut (price sources and Activity Log fix both in the files).
- Collector: the 12-21 403 was a one-off; 56 of 57 runs from 12-21 20:10 to 12-22 22:10 UTC succeeded.
- 2026-12-23: Purchase cost on the TSM tooltip (Josh: "doesn't seem to be accurate", Malleable Essence on John). BSPaid
  80.11g for 40 bought that morning at 70.02g: 16 essences left the ledger's view on 12-17 and 12-19 (8 each; Josh
  confirmed: paid for recipes), and the end matching to TSM's count dropped the cheapest, i.e. the new ones. Also 3 more
  used on 12-22 than recorded, not explained (net 13). Built with his yes after a before/after list: the replay matches
  TSM's count through the history (7-day window), and BavvbScan 2.41 records items handed to a merchant ("spent", also in
  the ledger and Market's Crafting queues). 18 held items and 64 crafts changed (+293g). Hourly sync ran clean with it at
  16:55. The Greatest Race of Hunters' figure is a guess either way (21 left without a record). His model, confirmed:
  paid cost moves into the crafted item until it sells; reagent stock always current. Offered: live tracking in the addon.
  Rollback: tag checkpoint-pre-2.41 + data/private/addon-backups/BavvbScan-pre-2.41. Details: docs/bavvbscan.md.
- 2026-12-23, evening: the essence's purchase cost still read ~89g (on Simone). Cause: the 40 bought on John were mailed to
  Simone after John's TSM file was last saved (13:17), so both accounts counted them (70 held); the doubled reading also
  undid the morning's 7-day matching. Fix: `mailedBetween` in paidCosts.mjs (two new tests, collector + market 167/167).
  Essence 25 @ 70.02g; 8 held items and 21 crafts changed (Grovekeeper Legguards 517.22, Outlaw's Collar 330.73 again,
  Hide of the Wild 149.63). The 19:55 sync had started with the old code, so the files were rewritten by hand at 19:56.
  Josh: "looks fixed". He asked why TSM's Smart Avg Buy differs: it averages that account's newest purchases up to the
  units held (Simone 67.95g; John's 40 unknown to it), BSPaid pools both accounts, cheapest used first.
- 2026-12-24, 00:30: Josh asked to double check the essence again: ~86g. The 23:55 sync had revived the 13 old lots, because
  21 essences bought on John after its last TSM save (13:17) and mailed to Simone counted twice: `mailedBetween` capped what
  it takes off at the sender's last saved count. Now capped at that count moved on by the ledger. Essence 28 @ 72.57g (1 @
  70.02, 18 @ 72, 9 @ 74; matches a hand count); 8 held items and 419 crafts changed (+142g). New test fails on the old code,
  passes on the new. Cross-check tried and not adopted: judging missing units by the window's last reading, not its lowest.
- 2026-12-25: talk only, no code changes. Flask of Natural Precision vs Natural Aggression in the Christmas lull. Figures
  (Alliance, 00:15 snapshot): material cost 20.0g / 30.3g, cheapest 15% price 24.3g / 32.6g. Ledger: Aggression sold 124 on
  the evening of 12-23 (all he had, avg 38.9g, median 1 min after the latest post at that price); Precision's median is
  42 min over two weeks, best day 228. The hourly sale estimate had them about equal (148 / 163 a day): it misses fast
  sales, as Josh said, but Aggression has only one evening of records. Direction: lean to Aggression, a small Precision
  buffer, how much depends on the herb price. Sale times come from the ledger: t - (30 - mailDaysLeft) days. BavvbScan.lua
  scan prices are per stack, not per unit (use the raw snapshots for depth). Also a sounding-board talk. Offered,
  declined: a herb supply watch.
- 2026-12-25, afternoon: BavvbScan 2.42 (5bd780c, pushed, copied to the WoW folder). Josh asked to edit the AH price in the
  recipe panel like the material prices (2.36): type the listed price before the 5% cut, see the sale after it and the
  profit. Click the Sells for card; works together with reagent what-ifs; always an AH sale; panel only; no box for BoP.
  New test in parity.test.ts; full suite passes. Josh checked it in game: "it works". Noted for later: the reagent box may
  save half-typed text when another recipe opens (CLAUDE.md, Open items).
- 2026-12-26: BavvbScan 2.43 (copied to the WoW folder, not yet confirmed in game). Josh: the addon's default exit was DE;
  now the most profitable priced exit (`Core.exitOf`), his picks in `shop.exits` kept. Seven tests held the old rule: six
  updated, the Make list one now pins Disenchant (on the AH exit the recipe gets a max price, so the list asks only for units
  under it). All 257 tests pass. Talk: sharing scans between accounts through the PC offered, dropped ("nevermind"); a live
  transfer would be far too slow for a full scan (about 2 MB).
- 2026-12-26, later: BavvbScan 2.44 (copied to the WoW folder, not yet confirmed in game). Josh asked for a rarity filter: a
  menu beside Exit on Crafts; `M.quality` reads the product's rarity from the game and asks once for items not loaded yet.
  Recipes without a product (enchants) show only under All rarities. New test in parity.test.ts; all 258 tests pass.
- 2026-12-26, end of day: talk only. Sale rates per day (TSM all realms / our estimate on 111 / his own, 7 days to 12:55) for
  the 10 Leatherworking epic shoulders that need Malleable Essence: Grimstitch Spaulders 0.58 / 1.73; Wildstalker's Spaulders
  0.52 / 2.31 / 2.14 (15 sold since his first post on 12-23 20:28, about 5.6 a day since, mostly 366-410g); Spiritcaller
  Spaulders 0.29 / 0.87; Grovekeeper Pauldrons 0.25 / 1.16; Eternity Pauldrons 0.04 / 0.72; Grovekeeper Spaulders - / 0.43;
  the other four no sales seen. Stormshroud Shoulders (rare): 1.22 / 4.34 / 5.00, so he alone (35) sold more than the estimate
  for the whole house (~30). Slot 3 (shoulder) can be read from the saved Wowhead page ("slot":3); game-data.json has no slot.
- 2026-12-27: talk only, no code changes. Josh: BSF still shows DE as the default exit on some recipes. Ran the installed
  FavCore.lua on both accounts' live files: 469 recipes of all professions default to DE on 1120039#2 (466 on the other).
  Leatherworking there: 84 bind on pickup (DE beats vendor), 50 BoE with no AH price, 26 where DE beats the AH price, 2 his own
  clicks (Prowler's Leather Shoes, Wisdom's Leather Helm; both BoP, so DE anyway). Offered: default to AH, profit unknown, when
  a BoE item has no AH price. He asked whether it recalculates once listed (yes, from the next scan or hourly prices) and
  left it alone for now (CLAUDE.md, Open items).
- 2026-12-27, afternoon: "crafted check" command (Josh asked for the shoulder comparison again, with pants and prices, as a
  command). tools/crafted_check.mjs + .claude/skills/crafted-check; reports in data/private/crafted-check/. Reagents match his
  own craft records; slots come from the saved Wowhead page ("slotbak": 7 legs, 3 shoulders). recipe-game.json holds only
  recipes that differ from Wowhead, so a missing recipe there is not an unchecked one. First run (Alliance, 1:16 PM PT):
  Wildstalker's Spaulders 400g (500g a day ago, his average 405g, cost 265g), Grimstitch Spaulders 380g (450g), Wildstalker's
  Legguards 510g (his average 461g, cost 442g), Grimstitch Pants 556g (his average 469g); essence 81.81g (97.62g a day ago,
  79.85g over 7 days). At his averages the spaulders make about 120g, the two pants about break even.
- 2026-12-30: BavvbScan 2.45, Restock + Sync (copied to the WoW folder; Josh: "i think its working correctly"). From a
  brainstorm on a TSM-like restock: he sets the targets and presses a button; no minimum top-up, no automatic runs. His worry
  was the slow, uneven sync between the accounts, so Restock asks the other account for fresh counts first and a Sync button
  does it by hand. Found and fixed: a count changed during the 5-minute recount was overwritten by the older one. Tests now run
  two simulated clients. One live-price test fails, before this work too (Ironfeather Leggings buy-all 455792 in the addon,
  455632 in the app; perhaps the addon leaving out cheap outliers, not checked). He asked whether Sync sees the AH: only as of
  each account's last AH visit (TSM's code); offered a fix, "those cases are fine".
- 2027-01-01: "crafted check" renamed "malleable check" (skill malleable-check; the script and reports folder keep their
  names). TSM 4.15.16 (updated about noon) dropped the AppHelper addon: AppData.lua is now in the TradeSkillMaster folder and
  its blocks are `LoadAppData(`, so TSM sales were missing from sales.json and BSF for the afternoon with "0 problems" in the
  sync. Reader fixed (collector/tsmRegion.mjs, one TSM_FILE for the sync and Market); the sync now warns when TSM's sales
  can't be read. TSM patch was already re-applied. Malleable check: TSM shoulders 3.28 -> 2.71 a day since 12-30, pants 0.80.
