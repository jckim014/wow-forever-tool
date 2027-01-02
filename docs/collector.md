# Collector: Blizzard API auction history

Moved out of CLAUDE.md on 2026-12-03 to keep it under the size limit. Summary stays in CLAUDE.md.

A separate backend tool: collect every WoW Forever US auction house's full listings over time for Josh's own trend
analysis, stored on his F: drive. The app uses the newest summary as a baseline price source (see Model, "Imported
price"; `app/src/apiprices/`), alongside BavvbScan/imports, which stay for up-to-the-minute prices.
- **API facts (probed 2026-11-12, from https://blizzard.pinta.land/forever/, not documented by Blizzard)**: OAuth
  client credentials (`oauth.battle.net/token`, token 24 h). Namespace `dynamic-forever-us`. No realms; rulesets
  1 PvP, 2 Normal, 3 RP, 15 RP-PvP all list the same 15 houses with the same data (ruleset doesn't filter):
  110-121, 123-125. `/data/wow/ruleset/2/auctions/{house}` (auctions: buyout/bid per auction) and `.../commodities`
  (unit_price). 112/115/118 are empty (no `auctions` field). Data refreshes hourly at about :22 (all houses within
  seconds); `If-Modified-Since` is honoured (304). Snapshot of all houses ~7.7 MB gzipped (~67 GB/year hourly).
- **Houses**: Josh's realm ("CAMWOW US1 Realm 3 PvE") = **111 Alliance, 114 Horde, 117 Blackwater (neutral)**, each
  confirmed by matching an in-game BavvbScan listing by listing: 111 91.6% identical (2026-11-12, other houses
  <= 22%), 114 90.0% (Horde scan 2026-11-13 04:41 UTC, next best 18.5%), 117 87.9% (neutral scan 05:01 UTC, next best
  6.4%). Josh scanned Horde and Blackwater with a Horde character on account folder 1120039#2. The ID pattern holds:
  groups of Alliance/Horde/Blackwater 110/113/116, 111/114/117, 112/115/118 (empty), 119/120/121, 123/124/125.
  **NA PvP = 110 Alliance, 113 Horde** (2026-11-13: TSM realm data "PvP-Alliance"/"PvP-Horde" in AppData.lua, lowest
  buyouts 64% identical with those houses vs <= 7% with any other; "Normal-Horde" matched 114 at 66%, re-confirming it);
  116 is PvP Blackwater by the ID pattern only (TSM has no neutral data). **NA RP Alliance = 119** (2026-11-29: TSM
  "Roleplay-Alliance" lowest buyouts 100.0% identical with 119 at the same hour, 5,842 items, vs <= 4% elsewhere);
  120/121 = RP Horde/Blackwater by the pattern, unconfirmed (add Roleplay-Horde in the TSM app to check). 123-125 are
  then most likely RP-PvP (unconfirmed). Josh wants all 15 collected, but only as background
  data for questions or later looks: his apps stay on his PvE realm (Alliance default, Horde for faction arbitrage);
  no PvP views or labels wanted (2026-11-13).
- **Cloud side** (`collector/collect.mjs`, pure checks in `lib.mjs` with `node --test collector/*.test.mjs`):
  **started by a Google Apps Script timer every 30 min** (Josh chose 30 over 15: two chances per hourly refresh is enough) (`collector/apps-script-timer.gs`, project "Forever auction
  timer" in Josh's Google account, trigger "Minutes timer, every 30 minutes", failure email immediately; script
  property GITHUB_TOKEN = a second fine-grained token "forever-collector-timer", this repo, Actions read/write).
  Why: GitHub runs no scheduled workflows in this repo (2026-11-12: the cron never fired in 3.5 h, a resync commit,
  disable/enable and a minimal */5 probe workflow didn't help; matches the 2026 reports in
  github.com/orgs/community/discussions/185355, where an external timer calling workflow_dispatch is the only
  confirmed fix). The `schedule:` line (:06/:26/:46) stays in case GitHub starts honouring it; concurrency queues
  any overlap and idle runs cost 1 request. Token reused from the Actions cache, encrypted (AES-GCM, secret `TOKEN_CACHE_KEY`) because
  pull-request workflows in a public repo can read caches. Conditional GETs, 1 s apart, one retry on 5xx/network,
  never on 429. Fails the run (GitHub emails Josh) on: house list change, malformed listings, a house >= 5000
  listings halving, newest data > 3 h old, HTTP errors. New API fields are notes (warnings), not failures. Raw
  responses saved unchanged (gzipped) with `manifest.json` (format `forever-auction-snapshot` v1: per file house,
  kind, lastModified, listings, items, sizes, sha256) as artifact `snapshot-<YYYYMMDDTHHMMSSZ>`, kept 90 days.
  Run workflow has a "test_failure" box: collects normally, then fails on purpose (checks the email and PC alert).
  In the API every regular auction has quantity 1; stacks are commodities (unit_price).
  **Daily PC-sync check** (first run after 17:00 UTC = 9 am Pacific, day kept in the cached state): if any snapshot
  has waited on GitHub over 2 days, that run fails (one email a day) because the PC sync has stopped picking them up
  and they are lost after 90 days. Uses the workflow's GITHUB_TOKEN (actions: read). "sync_check_now" box on Run
  workflow forces it. Known unwatched: the Google timer stopping while the PC is off (noticed at next login), and
  disk space on F: (Josh declined a free-space alert, 2026-11-12).
- **PC side** (`collector/sync.mjs`, pure parts in `syncLib.mjs`): Windows task "Forever auction sync"
  (`collector/install-task.ps1`; node runs with --max-old-space-size=512 (set in sync-hidden.vbs: Node frees memory
  lazily, so one sync peaked at ~690 MB; with the ceiling the estimate rebuild used 199 MB instead of 380 MB); 2 min after logon and hourly at :55 (moved from :40 on 2026-11-12 so it falls after the timer-started runs), priority 7, run via `sync-hidden.vbs` so no
  window; node from `C:\nvm4w\nodejs\node.exe`, re-run the installer if that changes). Downloads every `snapshot-*`
  artifact (GitHub token `data/private/github-token.txt`: fine-grained, this repo only, Actions read/write, made
  2026-11-12, ~1 year), checks sha256 against the manifest, writes `F:\ForeverAuctionData\raw\YYYY\MM\DD\<id>\`
  (UTC date of the data; API responses unchanged) and `summary\YYYY\MM\DD\<id>.json.gz` (format
  `forever-auction-summary` v1: per house, per item [lowest, median, cheapest15, units, listings], auctions and
  commodities merged; identical to the app's pricesFromUnits, checked by `app/src/history/collectorSummary.test.ts`),
  then deletes the artifact. Log `F:\ForeverAuctionData\sync.log`; state, lock (and the log if F: is missing) in
  `%LOCALAPPDATA%\ForeverAuctionSync\`. Windows toasts (click opens GitHub): F: not writable, GitHub unreachable twice
  in a row or token rejected, schedule not active, newest data > 3 h old, token expiring within 14 days (lasting
  problems: on start, every 6 h, and "fixed"); failed collector runs, a snapshot that can't be stored (kept on GitHub,
  retried next hour; a failed download first gets one more try 30 s after the rest of the run, and only a second
  failure alerts: 2026-11-18, the logon run hit "fetch failed" on two mornings before the network was up), new collector notes/problems (once each). **Backup for the timer**: if no collector run has started for
  70 min, the sync starts one (workflow_dispatch, `state.backupStartedAt`) and alerts until a run it didn't start
  appears (the timer is back). `--dry-run` and `--test-notification` flags. First real sync
  2026-11-12: 8.2 MB snapshot in 8.6 s, peak 336 MB; nothing new: 1 s, 56 MB. Summary of 111 vs a BavvbScan 25 min
  earlier: 80% same lowest, 90% cheapest-15% within 5%. No healthchecks.io (Josh: no new accounts), so nothing watches
  while the PC is off.
- **Item names** (for Forever Market, 2026-11-13): `collector/fetch_names.mjs` (logic in `namesLib.mjs`) names every
  item ID in the summaries from `nether.wowhead.com/forever/tooltip/item/<id>` (game data only: name, quality, icon;
  covers Forever-only items), 1/s, falling back to Blizzard's item API (static-forever-us, then static-us). Cache
  `F:\ForeverAuctionData\items.json` (`{id: {name, quality, icon, source, at} | {missing, at}}`, fetch order: new
  items, then misses (retried daily), then names older than 30 days (monthly re-check for renames; a failed re-check
  keeps the name)), saved every 50 items; restartable. First full run 2026-11-12/13: 7,026 items, all named (none
  missing); checked: 1,384/1,384 equal to the shuffle app's names, 193/195 of a random 200 equal to Blizzard's API
  (120/120 Forever data; the 2 differences are later Retail renames, e.g. 1934 Stonemason Trousers). Forever Market's plan
  (`~/.claude/plans/polymorphic-sleeping-lighthouse.md`, 2026-11-12) is superseded by the Forever Market section below,
  which keeps the current step list.
- **Price database** (Forever Market step 3, 2026-11-13): `F:\ForeverAuctionData\market.db`, SQLite via Node's
  built-in `node:sqlite` (`collector/marketDb.mjs`; "experimental" warning, silenced with
  `--disable-warning=ExperimentalWarning`). Tables: `snapshots(t, id, collected_at)` (t = data time, Unix s),
  `snapshot_houses(house, t, listings, bid_only, items)`, `prices(item, house, t, lowest, median, cheapest15, units,
  listings)` (PK item, house, t; WITHOUT ROWID), `item_ids(item, first_t)`; WAL mode. Filled by
  `collector/build_db.mjs` (backfill/catch-up from the summaries, skips stored snapshots), by
  `collector/rebuild_summaries.mjs` (after a change to the summary calculation: recomputes every summary from raw and
  rewrites market.db's rows; takes the sync's lock; 37 snapshots in 87 s on 2026-11-14) and by `sync.mjs` right after
  it stores each summary (a failure there notifies and is caught up by build_db). After storing snapshots the sync runs
  `fetch_names.mjs --limit 120` for new items (lock `items.json.lock`, one fetch at a time; it reads IDs from
  `item_ids`). Indexes `prices_by_time (house, t)` and `departures_by_time` (for the Faction tab);
  `journal_size_limit` 4 MB keeps the WAL file small. Size: prices ~1.3 MB per snapshot + index ~0.6 MB + estimate
  ~0.2 MB, about 19 GB/year. Names stay in items.json, not the DB.
- **Holdings log** (2026-11-23, for Forever Market's Portfolio tab): each sync run, `collector/holdings.mjs` appends a
  reading for every account whose TradeSkillMaster.lua changed since its last logged one (read only) to
  `F:\ForeverAuctionData\holdings\YYYY-MM.jsonl` (local month; `{t: TSM file time, account, items: {"Faction:itemID":
  {place: units}}}`; places `<char>|bag/bank/mail/auction`, `<char>|pending` (unopened mail between own characters),
  `guild:<name>`; Normal realm only; README.txt there). Failure or no TSM file = lasting toast (`conditions.holdings`).
  `node collector/write_holdings.mjs` writes one by hand. First readings 2026-11-23 (2 accounts, ~17 KB).
- **ApiPrices.lua** (2026-11-23, for BavvbScan's in-game favorites panel): after each new snapshot the sync
  (`collector/addonPrices.mjs`; by hand `node collector/write_addon_prices.mjs`) writes
  `F:\World of Warcraft\_forever_\Interface\AddOns\BavvbScan\ApiPrices.lua` (env FOREVER_ADDON_DIR): `BavvbScanApi =
  { Alliance = { house = 111, t, items = { [id] = "lowest:median:cheapest15" } }, Horde = { house = 114, ... } }`, the
  newest snapshot's prices (~14k items, ~440 KB). Failure (e.g. BavvbScan.toc missing there) = toast. WoW reads it at
  login or /reload. Since 2026-12-03 (852ae9a) each faction also has `sold = { [id] = "ours:tsm" }` (units/day: our
  7-day estimate on that house, TSM region; the same salesDoc the sync writes to sales.json, built once per run) for the
  crafting window; a separate table so older addon copies, which read items as exactly "a:b:c", keep working. ~885 KB.
  Since 2026-12-12 also `ladder = { [id] = "count:buyout,..." }`: every listing of the recipe file's reagents in the
  newest snapshot, read from the raw files (`listingLadders`, ~0.7 s per house; same unit price merged), so the crafting
  window can leave out cheap outliers and price the queue at depth (see docs/bavvbscan.md). File ~2.6 MB.
- **SharedCrafts.lua** (2026-12-07): after the ledger copy, the sync writes every account's craft records (from the same
  parsed BavvbScan.lua files; `collector/sharedCrafts.mjs`) into the addon folder, so BSCost on one account knows the
  other account's crafts. Forever Market's Crafting Refresh writes it too. Failure = toast.
  Since 2026-12-04 also `week = { [id] = copper }`: the 7-day price (middle of the hourly cheapest15 over 7 days on that
  house, >= 24 hourly prices; `weekPrices`, ~1 s per house) for the crafting window's spike marker. ~1.2 MB, ~14 s.
  Since 2026-12-05 also `range = { [id] = "low:high" }`: 10th / 90th percentile of the hourly cheapest15 over 14 days
  (>= 48 hourly prices; `rangePrices`, ~4 s per house) for TSM's BSLow / BSHigh (docs/bavvbscan.md). ~19 s in all.
- **recipe-changes.jsonl / recipe-game.json** (2026-12-08): from every account's BavvbScan.lua in `updateLedger`
  (also Market's Crafting Refresh): the recipe check's log (changed / fixed, appended once per account + id) and the
  game's own recipes (`recipeGame.mjs`, newest version per recipe, never removed; the shuffle app uses them in place of
  Wowhead's). Details: docs/bavvbscan.md, "Recipe check and auto-update".
- **sales.json** (2026-11-15, for the shuffle app's Leveling view): `F:\ForeverAuctionData\sales.json`, format
  `forever-sales` v1 `{at, days: 7, houses: {111|114: {hours, items: {id: units/day}}}}` = Forever Market's estimate
  (certain + probable over the last 7 days, scaled by the snapshot-pair hours). Written by the sync after each
  departures update (`collector/salesFile.mjs`; failure = toast; TSM's sales missing or unreadable = lasting toast, `conditions.tsm`, 2027-01-01) and by `node collector/write_sales.mjs`. The app reads
  it with the API prices (`readSales` in apiprices/folder.ts; only when its lastModified changes). First write: 6,550
  items Alliance, 6,450 Horde, 78 h of pairs, ~3 s. Since 2026-11-23 it also carries `tsm: { region, downloadTime, items: {id: sold/day} }`, TSM's
  region sold/day from AppData.lua (env FOREVER_TSM_FILE; left out when unreadable), for the shuffle app's rows. Cheap relisted items look high (Linen Bag ~425/day, Red Linen Bag
  ~900/day): the estimate counts some cancels/reposts as sales.
- **Mail ledger** (Josh, 2026-11-16: the trade tracker outlived its use; he wants a background record of all his
  auction trading for bookkeeping and looking back, e.g. a strategy at the next Classic launch or in 10 years):
  BavvbScan's mailbox log now records on **every character** (see Trade tracker > Sales from the mailbox), and the
  sync (`collector/ledger.mjs`, every run, tested) copies new records and visits from every account's BavvbScan.lua
  under `F:\World of Warcraft\_forever_\WTF\Account\*\` (env FOREVER_WTF_ACCOUNTS; read only) into
  `F:\ForeverAuctionData\ledger\YYYY-MM.jsonl` (local month; one JSON per line, lines only added; key account + id;
  kind sale / buy / visit; sales get itemID from items.json when the name is unique; README.txt there explains the
  fields). Own small SavedVariables parser (no TS import). Failure = lasting toast (`conditions.ledger`); the addon
  keeps 60 days, so nothing is lost meanwhile. Seeded 2026-11-16: 2,401 entries, 11 characters, ~0.9 MB for ~3 days
  (~100 MB/year at that pace); `ledger	rade-tracker-2026-11-16.json` = copy of the trades file then. F: only, no
  second copy (Josh: nice to have, he manages it). To answer questions about past trades, read these files.
  Since 2026-12-05 it also copies BavvbScan's crafting book (kinds craft / post / vendor; docs/bavvbscan.md).
  Since 2026-12-14 (BavvbScan 2.33) the ledger also gets kind "listed": one character's active auctions while it is at
  the AH (items = "itemID:units,..."), for measuring how long his goods are listed (stock targets by sales while listed).
- **The cloud run checks out only `collector/`** (sparse checkout in collect.yml) and runs its tests first: a collector
  file importing from `market/` or elsewhere fails every cloud run, so no snapshot is stored that hour (2026-11-24 03:40
  UTC: salesFile.mjs imported market/tsm.mjs; fixed by moving the parser into collector/). Shared code lives in
  collector/ and market/ imports it. Check with a copy of only collector/ before pushing.
- Secrets/keys: Blizzard client in `data/private/blizzard-api.json`, cache key in `data/private/token-cache-key.txt`;
  the same values are GitHub secrets `BLIZZARD_CLIENT_ID`, `BLIZZARD_CLIENT_SECRET`, `TOKEN_CACHE_KEY`.
  GitHub repo settings: fork PR workflows need approval for all external contributors.
- Rate: an idle run is 1 request (sentinel: house 111 auctions unchanged = all unchanged, since all houses refresh within seconds; a run where 111 changed but others did not fails, as the sentinel would then miss data); a full run ~31. With the 30-min timer about 24 idle + 24 full runs, ~770 requests/day; Blizzard allows 36,000/hour. Josh: stay well clear of Blizzard limits; chose token reuse per their advice.


## TSM AppData.lua

- TSM (explored 2026-11-06, parked for the long term; Josh: "this will work well in the long term"): the TSM
  desktop app writes `F:\World of Warcraft\_forever_\Interface\AddOns\TradeSkillMaster\AppData.lua`
  about hourly (in TradeSkillMaster_AppHelper, as `LoadData`, until TSM 4.15.16 on 2027-01-01). Blocks `LoadAppData("<kind>","<realm>",[[return {downloadTime=..., fields={...}, data={{id,v,...}}}]])`,
  numbers in base 32 (0-9A-V). Josh's realm is "Normal-Alliance" (its min buyouts match his scans); region
  "Forever-US". Since 2026-11-13 the TSM app also downloads "Normal-Horde", "PvP-Alliance" and "PvP-Horde" (Josh added
  them; nothing reads those blocks). Kinds: NON_COMMODITY_DATA (minBuyout, numAuctions, marketValueRecent), NON_COMMODITY_SCAN_STAT
  (marketValue = DBMarket), NON_COMMODITY_HISTORICAL (historical), REGION_STAT (regionMarketValue), REGION_HISTORICAL,
  REGION_SALE (regionSale, regionSoldPerDay, regionSalePercent: the last two are x1000, confirmed by Josh against
  TSM's tooltip 2026-11-13; Forever Market reads them, see there). A trial CSV is `data/private/tsm-prices-2026-11-06.csv` (p1 minBuyout,
  p2 marketValueRecent, p3 marketValue). Next step when Josh wants it: a TSM reader (link AppData.lua like the
  scan file) and his choice of which figures fill the three columns; needs his yes. TSM's full scan only runs on the
  Mists client and only uploads listings; it is not a price source by itself. TSM on that account also records his
  real AH sales (TradeSkillMaster.lua `csvSales`).
