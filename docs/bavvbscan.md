# BavvbScan addon and scan prices

Moved out of CLAUDE.md on 2026-12-03 to keep it under the size limit. Summary and hard rules stay in CLAUDE.md.

## Prices: BavvbScan and Auctioneer

- **Prices (BavvbScan, the main source since 2026-11-10)**: Josh's own addon (`addon/BavvbScan/`, copied into
  `F:\World of Warcraft\_forever_\Interface\AddOns\`), built after an Auctioneer update (4.0.3, 2026-11-10) stopped
  it loading and Josh dropped Auctioneer. At the AH, `/bscan` sends one full-scan request (`C_AuctionHouse.ReplicateItems`),
  counts the server as answered on REPLICATE_ITEM_LIST_UPDATE or when the replicate count changes from its size at the
  request, then waits until the count has stopped growing for 15 s (60 s while under 80% of the previous scan's count:
  on this server auctions arrive in waves and the event can fire on the first); the waiting line shows the live count, reads every listing (GetReplicateItemInfo:
  count 3, stack buyout 10, item ID 17; listings whose data isn't loaded are retried 5 times, then counted as skipped)
  and saves `BavvbScanDB.scan = { format "bavvbscan", version 1, realm, faction, time, auctions, listings, bidOnly,
  skipped, items = { [id] = "count:buyout,..." } }`. Only complete scans are saved (Josh: no partial scans; AH closed
  or server silent for 5 min (Josh's choice; scans arrive in ~2 min) = an error and the previous scan stays). `lastRequest` in the saved file enforces the
  15-minute limit across /reload. `/bscan status` shows the last scan and the next allowed time; `/bavvbscan` is an
  alias. While a scan runs a large panel covers the middle of the screen (75% x 70%; Josh, 2026-11-11: he alt-tabs
  between accounts and moves by muscle memory on return): amber "AH SCAN RUNNING / Don't move or close the auction
  house" with the live count, then green "SCAN SAVED" with a Reload button and the ready-check sound, or red "SCAN
  FAILED" with the reason and the raid-warning sound. Clicks pass through it. `/bscan demo` (`demo fail`) plays it
  through a fake 12 s scan without contacting the server. A movement-key lock was built and dropped at Josh's request:
  visual only. 182k auctions = 1.26 MB file (0.23 MB zipped in history). The app reads it with `app/src/prices/bavvbscan.ts` and the
  same p1/p2/p3 as Auctioneer (`pricesFromUnits` in `auctioneer.ts`); recognised by content, works with Import, Link
  and price history (summary `source: "BavvbScan"`). Tested against a simulated AH (fengari, scripts outside the
  repo), then for real 2026-11-10 14:55: 182,071 auctions, 4,870 items, 0 skipped, data in ~2 min, file 1.26 MB,
  server key "CAMWOW US1 Realm 3 PvE_Alliance". The first /bscan that day got no answer at all (replicate count stayed
  0 for 10 min; nothing else had requested a scan: Auctionator autoscan and full scan are off, TSM's full scan is
  Mists-only); the next one 15 min later worked. Likely cause, not proven: the price history shows Auctioneer completed
  a full scan at 14:10 that day (after the TOC fix, before Josh removed it), possibly < 15 min before that /bscan. If it happens again, the control is Auctionator's Full Scan button
  (the same request).
- **Prices (Auctioneer, the main source 2026-11-06 to 11-10, now uninstalled; the reader stays)**: Auctioneer's `Auc-ScanData.lua` holds every listing of
  the last full scan per realm/faction (`app/src/prices/auctioneer.ts`; listing fields from Auc-Advanced
  `CoreConst.lua`: COUNT 11, BUYOUT 17 = whole stack, ITEMID 23). Per item ID, over listings with a buyout, per unit:
  p1 = lowest buyout, p2 = median weighted by units, p3 = average of the cheapest 15% of units (at least one unit).
  **Wall cutoff for p3** (Josh, 2026-11-14, chose 5x after seeing 3x / 5x / 10x on live data): units priced over 5x
  the *anchor* are left out first, and p3 is the cheapest 15% of the units kept. Anchor = the price reached by the
  cheapest 5% of all units (not the lowest listing: Stonescale Eel had 1 bait unit at 21c under ~1,900 at 1s 64c).
  Why: Raw Longjaw Mud Snapper on Horde had 8,616 of 10,280 units at 22s, so 15% of all units reached past the 555
  units at 10c and p3 read 2s 18c; with the cutoff 10c. Changes ~35-42 items per faction by >10%. p1, p2, units and
  listings are unchanged. Same code in `auctioneer.ts` (`ANCHOR_SHARE`, `WALL_CUTOFF`) and `collector/syncLib.mjs`
  (`collectorSummary.test.ts` keeps them equal), so it applies to every scan reader, API summaries and Forever Market.
  Bid-only listings are left out. Only the latest scan is kept (no history yet; Auctioneer's Stat modules were empty
  after the first scan). Josh's file: `F:\World of Warcraft\_forever_\WTF\Account\1120039#2\SavedVariables\Auc-ScanData.lua`
  (account folder 1120039#2, not THOROCKTHEBOLD); first scan copied to `data/private/auctioneer-2026-11-06/`, which
  `auctioneer.test.ts` checks against the figures shown to Josh. Import and Link accept either addon's file (or a zip
  of one), recognised by content; Settings labels the three columns for the source of the current prices.
  Local addon patch (2026-11-06, outside the repo): the Forever build of Auctioneer gave up on its GetAll scan after
  30 s (`Auc-Advanced/CoreScan.lua` line 470, `retailScanTimeout`) while the server took longer (confirmed: 110,860
  replicate items arrived after the timeout). Raised to 120. Second patch (same evening): the scan frame registered for REPLICATE_ITEM_LIST_UPDATE only when created and unregistered after the first reply, so every scan after the first in a session (login or /reload) timed out at 0; it now registers on every scan, and at the 120 s timeout, if auctions are still arriving it keeps waiting in 15 s steps (up to 10 min) and processes them only once the count stops growing (a 16:54 scan was saved with 51,159 of ~130,000 when it processed at 120 s); "server sent 0 auctions" if none came. Original kept as `CoreScan.lua.orig`. An addon update
  undoes it: if scans "time out at 0 auctions" again, check that line first.
  **Price history** (Josh, 2026-11-06; storage only, prices still come from the latest import): File > Keep price
  history in a folder (Chrome/Edge directory handle in IndexedDB, `app/src/history/`). Every imported Auctioneer scan
  is saved there as two files named by the scan's own time (local) and server key, e.g.
  `2026-11-06_0025_CAMWOWUS1Realm3PvE_Alliance.zip` (the whole Auc-ScanData.lua, ~2.3 MB) and `.json` (per item ID:
  lowest, median, cheapest15, units, listings; ~65 KB; written last, so it marks a complete scan; one item per line).
  A scan already stored is skipped. Scans imported while the folder can't be written wait in memory for that visit
  ("Allow saving" in the toolbar). Josh's folder: `data/private/price-history/` (git-ignored). Auctioneer overwrites
  its file on each scan, so a scan is only kept if the app reads it before the next one. Auctionator imports are not
  archived.

## In-game crafting window and favorites panel

- **Margin = % return on cost** (BavvbScan 2.16, Josh, 2026-12-12; replaces the flat amount per craft of 11-24). Why:
  one flat amount can't fit 100-200g epic Leatherworking patterns and 30-50g ones at once. Shopping's "Keep at least"
  is a % (whole numbers in the box; `shop.ret`, default 10, old `shop.margin` ignored); the Queue's **Keep** column
  shows it per recipe (grey = the queue's, white = its own) and a click opens a Blizzard dialog for the recipe's own %
  (`shop.retBy[rid]`, decimals allowed, blank = back to the queue's). No floor (Josh). `checkList(..., ret)`: cost =
  value - profit, flagged when profit < cost x pct; caps keep the return at the price paid: factor = (value / (1 + p) -
  vendor reagents) / AH reagents; `atCaps` = value x p / (1 + p) for Session's "at least" line.
- **Reagent prices without cheap outliers; the queue at depth** (BavvbScan 2.15, Josh, 2026-12-12). Why: thin
  reagents (240 Living Essence listed, 100+ needed) cost more than the cheapest-15% price, and a few severely
  underpriced listings (32 cheap Core of Earth: 76s instead of 88s) pulled costs down. Rules (`FavCore.lua`):
  - Reagent prices only (crafting cost); sale prices, BSNow etc. and the web app keep `C.summarize`. From the listings
    (the scan, or ApiPrices.lua's `ladder` for API prices), units under `LOW_CUT` (0.5) x the anchor are left out
    besides the wall (over 5x); anchor = price at the cheapest 5% of units, so under 5% of units can go
    (`C.ladder`, `C.reagentSummary`). An API price with no ladder (older file) keeps its three figures.
  - Crafts tab: unchanged per-unit price (with the cut). Queue and Shopping (`C.queuePrices`): each AH reagent on the
    list = held units at today's price + units to buy at the average of the cheapest that many listings between the
    cuts (`C.depth`); more than listed = the rest at the dearest listing, shown red. `checkList(..., qprice)`: profit =
    the model's less what the amounts cost above today's prices (`extra`), caps from the queue's prices; Session,
    Queue totals and Total expected cost follow. Shopping's To buy has an **Each** column (amber above today's price,
    red when not enough is listed) and a hover with today's price, the average, the last unit and units listed.
  - Known: the list itself (craft or buy a reagent) is still chosen at today's prices.
- **In-game crafting window** (Josh, 2026-12-03; BavvbScan 2.0, `addon/BavvbScan/CraftPanel.lua` + `MailStock.lua`;
  replaced FavPanel.lua, whose notes below stay for FavCore, the export and the shopping-list rules, all reused).
  Why: Josh is starting an Alchemy crafter and wanted TSM's crafting flow (most profitable crafts, large queues,
  buying) with BavvbScan prices; the old panel's inline breakdown rows were hard for him to read. Plan approved
  2026-12-03 (`~/.claude/plans/proud-shimmying-sphinx-of-8acd91c6-c084-4811-9153-505c116b93bb.md`). His decisions:
  crafting = Blizzard's Create (the addon never crafts: a click selects the recipe via `C_TradeSkillUI.OpenRecipe`
  and fills `ProfessionsFrame.CraftingPage.CreateMultipleInputBox`; ToS-clean); held stock = the crafter's bags +
  mailbox only (no bank, no alts); recipes = the ones the character knows, plus in-game stars (start empty; web-app
  favorites no longer feed the game). Favorites.lua now carries **all 2,029 recipes** (~710 KB; Josh agreed to drop
  the planned per-profession setting since the known filter narrows it). Window 640 wide, docks right of the profession
  window, `/bsf` alone (profession switch at the top; docked 52 px right of the profession window, clear of its side tabs), virtualised rows + own scroll bar (no templates beyond
  UIPanelButtonTemplate / InputBoxTemplate / UIPanelCloseButton). Tabs: **Crafts** (star, name, exit (click
  switches; shared with the queue), cost, profit, /day ours, TSM; recipes named "Transmute..." left out (Josh,
  2026-12-03; the "N known" count still includes them); header click sorts, default profit high first,
  blanks last; filters search / Profitable only / Known recipes; hover = breakdown tooltip with aligned columns and
  sold/day; click = open in Blizzard's window (known only); box + Add queues), **Queue** (`BavvbScanDB.shop.recipes`,
  can make from bags, profit each / total, count box, x; UNIT_SPELLCAST_SUCCEEDED for "player" with spellID = recipe
  ID takes one off, "queue done" at 0; click = open with the amount), **Shopping** (margin, Session, To buy with
  Need / Held / Buy / Max price via `Core.toBuy`; vendor items apart; Make list sends only Buy > 0, with caps).
  Known recipes: `C_TradeSkillUI.GetAllRecipeIDs` + `GetRecipeInfo(id).learned` on each window open, saved in
  `BavvbScanDB.known[GUID][profession] = { at, learned, matched, ids }`; if none match our IDs (recipe ID = Wowhead
  spell ID, unverified on Forever) every recipe is shown with a red note. Mail: `MailStock.lua` snapshots the inbox
  per GUID at each visit (`BavvbScanDB.mailStock`; not after closing), "mail as of" under the title. Rows are cached
  until the scan, hourly file, recipe file or faction changes (fengari on Josh's data: re-sort 5-10x faster than a
  full recost). Saved: `stars`, `known`, `mailStock`, `craftSort`, `craftFilter`, `craftTab`, `craftProf`, `favPos`.
  FavCore gained `sold`, `canMake`, `toBuy`. Tests: parity.test.ts "CraftPanel.lua runs" (known filter, ID mismatch,
  stars, sort, tooltip, click, queue count-down, mail snapshot, held subtraction, Make list terms) and a real-data
  smoke test over all nine professions. Josh checked docking, hover, click-to-open, the queue, Shopping and Make list in game (2026-12-03;
  the first Crafts click after opening didn't jump once, fine after reopening: watch).
  **Craft next** (BavvbScan 2.1, Josh, 2026-12-03, reversing "the addon never crafts" with his yes; TSM's Craft Next
  is the precedent): a wide button at the top of the Queue tab. One press = one `C_TradeSkillUI.CraftRecipe(rid, n)`
  (exists on Forever, checked by Josh) for the first queued recipe of the open profession that he knows and the bags
  allow, n = min(queued, can make) ("x3 of 5"); nothing chains by itself. Greyed while the order runs (`busy`: cleared
  by the last UNIT_SPELLCAST_SUCCEEDED, INTERRUPTED/FAILED, TRADE_SKILL_CLOSE, or 10 s with no craft and no cast).
  When nothing can be made, the button says why; if bags + mail would do, "Reagents in your mailbox: X xN" (Josh: mail
  he hadn't picked up stalled a session; he chose this over a Shopping "Pick up from mail" section and a mailbox
  take-button, both offered). Craft next and the reminder checked in game by Josh (2026-12-03).
  **Crafted reagents first** (Josh, 2026-12-05, Alchemy oils): going down the queue, a recipe the bags don't allow
  yet whose missing crafted reagent (`FavCore.makeFirst`: source Craft, Use chains on, short of the queued count after
  bags + mail) can be made from the bags in the open profession comes back as that reagent's craft, enough for the
  queued count ("Craft next: Bolt x3 of 4  for Bag"); still one press, one order; such an order (`busy.sub`) doesn't
  count the queue down. Another profession's reagent: "Make X first (Mining)". Queue rows show "· make N X first".
  Shopping lists a crafted reagent already held (bags + mail) as itself, covered, and only the rest as ingredients
  (`C.shopping(..., have)`; the app's list has no holdings, so parity is unchanged).
  **Crafted reagents switch** (Josh, 2026-12-05; a calculation change he approved, addon only): Shopping tab row
  "Crafted reagents: make them when cheaper / buy them ready-made" (`shop.buyMade`). Buy = `C.intermediates(..., true)`:
  no reagent is crafted, as Allow crafting off for all, so the whole window's costs, profits, list and max prices use
  buy prices (an unlisted reagent leaves the recipe unpriced); subtitle shows "crafted reagents bought". Checked
  in game by Josh (2026-12-05: "seems to be working"). Craft next making reagents first: not reported on separately yet.
  **Batch notice** (Josh, 2026-12-05: he alt-tabs during a batch and misses its end): when a Craft next order ends, a
  big panel like SCAN SAVED (`BavvbScanCraftNotice`, 75% x 70% of the screen, clicks pass through): green BATCH DONE /
  red BATCH STOPPED (interrupted, failed, 10 s without a word), "N x <item> made [of M] [for <recipe>]", and a Craft
  next button for the next order (off for the first second: the bags may not hold the last product yet; rechecked on
  BAG_UPDATE_DELAYED), plus the queue left. Ready-check sound (raid warning when stopped) and FlashClientIcon. Hides on
  its X, on the next order, on TRADE_SKILL_CLOSE. Sound while alt-tabbed needs WoW's "Sound in Background" on. Checked
  in game by Josh (2026-12-05: "seems to be working").
  **Spike marker** (Josh, 2026-12-04: buyouts lifted product prices far above normal and made recipes look
  profitable): a product whose AH price used is 1.5x (`FavCore.SPIKE`) its 7-day price or more (`FavCore.week`, from
  ApiPrices.lua's week table; `FavCore.spike`) shows amber with " !" in the Crafts AH cell (WoW's font has no triangle)
  and "! " before Profit each in the Queue when the AH exit is used; hovers add the ratio, the 7-day price and the AH
  profit at the 7-day price. Display only; custom prices never flagged. 125 of 2,023 products flagged on 12-04's
  Alliance hourly data. Offered, not built: value products at the lower of now and the 7-day price (a calculation
  change, would need the web app too). Josh checked it in game.
  **7-day crafting cost** (2.10, Josh 2026-12-11: craft ahead and stock up when making a recipe is cheap now): the
  recipe hover shows, under Cost, "7-day average (now N% below/above)" and "7-day low (1 hour in 10 was cheaper)".
  The sync writes per faction `hours` (the house's snapshot times over 7 days) and `hourly` (cheapest 15% per reagent
  of the recipes in Favorites.lua, aligned, carried forward up to 3 h; `hourlyPrices` / `favoriteReagents` in
  collector/addonPrices.mjs; ~0.1 s per house, ApiPrices.lua 1.6 -> 2.3 MB). `FavCore.costHistory` costs the recipe for
  every hour with the window's own rules (`C.priceRule` shared with priceBook; `C.lazyIntermediates` resolves only what
  the recipe needs; make/buy switch applied), avg = mean of the priced hours, low = 10th percentile (Josh chose it over
  the cheapest hour); fewer than 24 priced hours = "not enough hourly prices". Cost now stays the window's (his
  /bscan, API filling gaps): Josh, "the historical price doesn't need to be that precise". Worked out on the first
  hover per recipe, kept until the prices change. Always the cheapest-15% column, whatever the import column setting.
  **Row tag** (2.17, Josh 2026-12-12): each Crafts row shows the same % after the name and stock, green "-N%" when
  making it now is below the 7-day average, red "+N%" above, nothing when it rounds to 0 or there is no history.
  Worked out when the row is drawn (rows on screen only): costing a whole profession up front took 3.5 s for
  Alchemy's 179 recipes in fengari.
  2.18 (Josh, 2026-12-12: the % cut names off): the window is 680 px wide (was 640), all of it to the names. Docked
  beside the profession window, /bsf is no longer clamped to the screen, so it follows that window off the edge instead
  of being held over it; on its own (/bsf) and in Compact it stays clamped (dragged by itself, it can't get lost).
  **Stock** (2.19, Josh 2026-12-12, after a talk on material risk): its own tab; tab order Crafts, Shopping, Queue,
  Stock (Josh). Make list (on Shopping or Stock) makes one list: the queue's reagents and what Stock is short of. Materials: target, held (the common pool, both accounts), to buy = target - (held - what the queue
  uses up), max price = the 7-day price (ApiPrices week; none = not listed), so a gouged material isn't bought and the
  stock covers it. Make list adds those as their own lines (a queue line for the same item keeps its own max price);
  Make list works with an empty queue. Crafted stock: target, held, to craft = target - held - units already queued;
  "Queue them" queues the crafts (a recipe this character knows when there is one). Starting list (FavCore
  STOCK_SEED, t = 1): 2 days of his Alliance epic sales of the gouge-prone materials (Black Dragonscale 538, Pristine
  Scale 535, Fel Leather 1,069, Ironfeather 1,440, Warbear Leather 303, Living Essence 215, Powerful Mojo 115, Guardian
  Stone 58, Larval Acid 48, Jade 48) and 5 of each epic he sells (Warbear Helm, Black Dragonscale Helm, Ironfeather
  Leggings, Hide of the Wild, Dawn Armor, Timbermaw Tunic, Living Crown). Editing in game: click a target (0 / blank
  removes); right-click a Crafts row adds its product at 5; "Add material" takes a shift-clicked item (hook on
  ChatEdit_InsertLink while the dialog has focus) or an exact name from the recipe file. Targets live in
  BavvbScanDB.stockTargets per account and travel by CraftSync (T~id~n~k~t; edited ones again at each hello; newer
  wins, a removal kept as 0); a target item outside the recipe file is pooled too.
  **Covers** (2.20, Josh 2026-12-12: "increments" with shared materials worked out): each crafted good has a cover =
  crafts' worth of materials kept for it, stepped one craft by - / + on its row; a material marked "from the covers"
  (auto) takes as target the sum over every covered good's recipe (FavCore coverNeeds; the hover lists each part).
  Clicking a material's target: a number = its own target, blank = back to the covers, 0 removes. Starting covers =
  2 days of his Alliance sales (Warbear Helm 15, Black Dragonscale Helm 13, Ironfeather Leggings 12, Hide of the Wild 6,
  Dawn Armor 6, Timbermaw Tunic 6, Living Crown 1); the ten materials from the covers. A 2.19 list is upgraded
  (STOCK_SEED_VERSION 2; entries edited in game kept). Materials show Held value = held (both accounts) x 7-day
  price and To fill = to buy x 7-day price, with a Total row. Crafted goods come first on the tab. T messages carry
  cover and auto (T~id~n~k~t~cover~auto).
  **UI overhaul** (Josh, 2026-12-12: "visibility and usability are a complete mess"; core flow stays). Agreed: one
  window of its own, movable and resizable, replacing Blizzard's profession window (kept open off screen: crafting needs
  it; a "Blizzard window" button shows it); tabs Crafts (list + recipe detail panel with reagent icons, Have/Need, game
  item tooltips) · Queue (Queue and Shopping merged: Revenue / Cost / Profit up top, recipe table, reagent table with
  Need / In bags / Get / Buy / Price / Max, Make list + Craft next) · Stock; all settings behind a gear; one style
  (clean, flat, dark, gold accent, a bundled Inter font) incl. the notices. Mock-up: data/private/ui-mock/ (private;
  extract.mjs pulls real data, build.mjs writes index.html). Josh: "looks good", wants to judge in game. Build plan:
  1 Model.lua (done, 2.29) · 2 new window frame (built 2.30, checked) · 3 Crafts + detail (built 2.30, checked) · 4 Queue
  (built 2.30, checked) · 5 Stock + notices (built 2.30) · 6 switch /bsf over, remove the old window (done, 2.31). **All
  six steps done.**
  **Window.lua** (2.30, step 2): the new window, `/bsf new` (sets BavvbScanDB.bsfNew: it then takes the profession
  window and the old one stops docking; `/bsf old` goes back; plain /bsf still opens the old one). Frame
  BavvbScanBSFWindow: movable by its title bar, resizable (grip; 640x440 to 1800x1200), Escape closes it, saved in
  bsfWin. Title: BSF, profession (open one, else click for the next known), Scan / Hourly times, partner online
  (CraftSync's new BavvbScanSyncOnline), recipe-mismatch warning; "Blizzard window" (moves Blizzard's window back on
  screen / off again; it goes off screen when a profession opens unless Settings says keep it), Settings, ×. Tabs
  Crafts · Queue (count) · Stock (Queue and Stock are placeholders until steps 4-5). Crafts: search, chips Profitable /
  Known / Starred, count; a sortable scrolling table (star, Recipe + "held · target · queued" line, Cost with the 7-day %,
  Sells for, Profit, Return, Sold/day) from Model.lua's craftRows (cost and profit at the cheaper of stock or buying);
  hover = summary (or the game's item tooltip if that setting is on); click selects (detail panel: step 3); right-click
  opens it in Blizzard's window. Settings panel: Keep %, Crafted reagents Make/Buy, Stock shortfall in the list, list
  name, item tooltips, hide Blizzard's window, sync. Font: Inter 4.1 (fonts/, SIL OFL, Inter-OFL.txt), regular, medium
  and semibold; it lacks ⚙ ✕ ◢ ▾ (so "Settings", ×, and the game's size grabber). Money: "1,234g" from 100g,
  "41g 45s", "34s 12c", coin-coloured unit letters. BavvbScanFavRefresh is wrapped so both windows redraw together.
  After Josh's first look (2026-12-13): every column has its own width, resizable by dragging the edge between two
  headers (double-click = default; BavvbScanDB.bsfCols[table][key]), no stretching Recipe column; the 7-day % in its
  own "vs 7d" column (not sortable); whole font sizes and the medium weight for table text (12.5 pt regular looked
  jagged); the profession is a dropdown (the professions this character knows now, from GetProfessions /
  GetSkillLineInfo, kept to those in the recipe file; else the ones it has opened; the one that opens is shown).
  Fix: on first open only one row showed (rows made before the window had a height): the table lays out again when
  its height changes, and once a frame after the window shows.
  Second look (2026-12-13): body text back to Inter regular (medium was too heavy) with a soft shadow; Return green /
  red; recipes this character doesn't know at 45% opacity; × in the search box; hovers are BSF's own card beside the
  mouse (statement layout: Sells for, Your cost, rule, Profit + %; Market cost / Profit at market cost only when stock
  changes it; held / target, sold per day). Settings stay inside the window (Josh asked; my view: rarely used, and a
  panel outside would collide with the AH beside it). Open: known recipes need the profession opened once per
  character (only readable while its window is open); Josh: "work on that at some point".
  Third look (2026-12-13): the shadow made Inter "crispier but worse": a temporary font picker in Settings (Inter,
  Inter without shadow, Friz Quadrata, Arial Narrow +1 pt; BavvbScanDB.bsfFont; switches live via a registry of font
  strings). Hover wording: "Your cost (stock)" / "Profit (stock)", and "Your cost (market)" / "Profit (market)" when
  stock changes the figure (Josh's labels; "stock" as the Stock tab says). TSM-style swap: Settings "Open professions in
  BSF" (bsfHideBlizz; on by default); the title bar's Blizzard window button switches to Blizzard's window (remembered)
  and closes BSF; a gold BSF button on Blizzard's profession window (top right) switches back. Only while /bsf new is on.
  Fourth look (2026-12-13): Arial Narrow read best; added similar narrow fonts to try (bundled, SIL OFL, each with its
  -OFL.txt: PT Sans Narrow, IBM Plex Sans Condensed, Fira Sans Condensed, Barlow Semi Condensed). Stars showed as boxes
  in the game's fonts (no ★): symbols (★ ▼ ↓ ↑ ×) are always drawn in Inter; the game's fonts get "-" for minus.
  "inventory" in place of "stock" in the hover. BSF opens and closes with the profession (TRADE_SKILL_CLOSE hides it when
  the profession opened it; its × closes the profession via C_TradeSkillUI.CloseTradeSkill; not on a swap). The BSF
  button on Blizzard's window moved left of TSM's (-110).
  Fifth look (2026-12-13): the four narrow fonts dropped (Josh: "variants of Arial"); fonts to try: Inter, Arial Narrow
  (+1 pt), Arial Narrow without shadow, Arial Narrow larger (+2), Liberation Sans Narrow (Arial Narrow's metric clone,
  regular + bold for headings, GPL with the font exception, COPYING kept), Liberation Sans (Arial's clone, SIL OFL).
  Hover: only two versions, "Your cost (market)" / "Profit (market)", or "(inventory)" first with the market lines
  under it. Swap without the flash: BSF hooks Blizzard's window's OnShow (on load or ADDON_LOADED Blizzard_Professions)
  and takes over in the same frame; TRADE_SKILL_SHOW (0.1 s later) still reads the profession and known recipes.
  Font settled (2026-12-13): the game's Arial Narrow (+1 pt, soft shadow), no picker; Inter-Regular kept only for the
  symbols Arial Narrow lacks; the other fonts removed. Hover rows one size (totals bold only).
  **Recipe detail panel** (step 3, 2.30, 2026-12-13): a click on a Crafts row opens a 350 px panel beside the list (a
  second click or its × closes it): icon (quality border, the game's item tooltip), name in its quality colour, Makes /
  AH each / sold per day; three figures Your cost (market or inventory) / Sells for (exit) / Profit (border green or
  red), return %, the market figures under them when inventory changes them; an exit switch when there are several
  (shop.exits, as the queue); each reagent: icon + game tooltip, amount and name (blue "inventory" where your units are
  cheaper), price each (vendor / crafted noted), Have / Need (pooled), line cost, a crafted reagent's ingredients; the
  7-day average cost, now %, low; Add to queue with a count box and the queue message.
  First check (2026-12-13): figures, tooltips and Add to queue right. Fixes: the selected recipe stays listed whatever
  the filters (craftRows opts.keep: switching its exit under Profitable had dropped it, panel and all); column headers
  clipped at the list's edge and the panel drawn above the list (they overlapped); − count + stepper and Add to queue
  one height; the resize corner above the panel.
  Second check: the list scrolls to the selected recipe after an exit switch moves it; a "Best exit" button beside the
  exit switch when another exit is picked (clears shop.exits for it); no shadow on dark text on gold; columns can't be
  dragged narrower than their title + 30 px (Recipe 140).
  Third check: Best exit removed (Josh didn't need it); an Exit column (AH / DE / Vendor, sortable) and an Exit filter
  dropdown in the toolbar (craftFilter.exit; craftRows opts.exit); numbers and their headings centred in their columns
  (Recipe stays left).
  **Queue tab** (step 4, 2.30, 2026-12-13): Queue and Shopping in one. Cards Revenue / Your cost (inventory or market) /
  Profit (+ return %; green or red border), from Model.lua queueTotals (shopping + checkList + session + what inventory
  saves); under them Profit (market) when inventory changes it, the worst case paying every max price, unpriced
  recipes. Recipes: name (red = under its Keep %), crafts − n +, Cost / Revenue / Profit for the crafts, Keep (click:
  the old window's dialog, BavvbScanAskReturn), ▲ ▼ ×; hover = statement for the crafts. Reagents (to buy, then to
  get, then in bags): a dot (green in bags / amber get from your inventory / red buy), icon, name (vendor marked), Need,
  In bags, Get, Buy, Each (depth price; red ! = not enough listed), Max price; hover = where the units are, why bought,
  today's price and depth, the max price. Footer: Make Auctionator list (M.makeList; asks again when a recipe is under
  its Keep %), the message, Craft next (CraftPanel's running order via BavvbScanCraftNextNow / BavvbScanCraftStatus,
  times in its hover), Clear (twice). CraftPanel's dock() now records the open profession before stepping aside for
  the new window (Craft next needs it).
  First check (2026-12-13): figures, Get hover, Make list, stepper/Keep/move all right. Changes: reagent hover short
  (Need; Inventory with Bags / Bank / Mail / Other Characters / Other Account; Buy; Avg price (n); Max price; no
  explanations); recipe names keep their rarity colour, under-Keep shows as a red Keep cell; Crafts hover shows both
  cost versions side by side (the one used, the other greyed under it) and both profits.
  Reagents reworked (2026-12-13; Josh picked layout B from three mock-ups in data/private/ui-mock/reagents.html, with
  Get and Buy apart): a list grouped To buy / To get / Ready (in your bags), columns Get (amber) and Buy (red), blank
  at 0; beside it a detail panel for the selected reagent (state.gsel, first by default) working the sum down: Need,
  − In your bags, − Get (and where: Other Account / Other Characters / Mail / Bank, only those with units), = Buy, ×
  price = cost; then Market (the price for the amount to buy, else today's) against Yours (the average paid for the
  units you hold with a purchase record: Book.lua Core.heldPaid), the cheaper green; Max price; notes for units dearer
  than buying and thin listings. Vendor items: Get = mail, Buy at the vendor price.
  Colours: Ready blue (units in your bags, its own column), Get amber, Buy red (blue / gold for Get / Buy tried
  2026-12-13, Josh preferred these). The detail's total on its own
  line: "× price" right-aligned under the amount, then Cost, bold, a size larger, on a lighter band. The list has a
  Cost column (amount to buy x price) at a fixed spot right after the names (names 150 px), blank when nothing is bought.
  Zebra stripes (every second row a faint lighter shade, no lines between rows) in the Crafts list, the queue's
  recipes and the reagent list (restarting per group).
  **Stock tab** (step 5, 2.30, 2026-12-13): the old Stock tab's content in the new style: Crafted goods (icon, name,
  Target (click: the old dialog, BavvbScanAskTarget), Held, To craft (red), Cover − n +; Queue shortfall) and Materials
  (Target grey = from the covers; Held; To buy; 7-day avg (was Max price, renamed 2026-12-14); Held value; To fill; a Total band; Add material,
  BavvbScanAskMaterial); hovers with the cover parts; zebra stripes. **Notices restyled**: BATCH DONE / STOPPED and
  the recipe warning keep the whole screen (can't be missed) but use the new look: dark background with a hint of
  their colour, a 6 px border in the window's green or red, Arial Narrow with a shadow, flat buttons (CraftPanel's and
  RecipeCheck's flatButton; SetText / Disable / Enable as before, greyed when disabled).
  Crafts -> Queue (2026-12-13, Josh: the tabs at the top left were a trip): a queue strip along the bottom of Crafts
  (recipes, crafts, the queue's profit and %, click or Open queue to go there; "empty: ..." when empty) and an Open
  queue button in the detail panel's footer after an add. Queue recipe hover: "Worst case", no closing note.
  Back to Crafts buttons on Queue (footer, left) and Stock (beside Queue shortfall). Right-click on a Crafts row adds
  its product to Stock (BavvbScanAddToStock; opening Blizzard's window from a row glitched the window, removed); the
  detail panel has a Stock button by its ×: "Add to Stock", or "Stock held / target" (click: the target dialog).
  Craft next moved from the Queue footer to a big button under the reagents (gold when ready; greyed with the reason,
  or "Crafting ... n left" during a batch; this batch's and the whole queue's time under it). Same order as the old
  window and the BATCH DONE notice's button. "see Shopping" in nextCraft's reason is now "see the reagents". Crafts:
  an amber "!" after Sells for when the AH price looks like a spike over its 7-day price (craftRows' spike =
  FavCore.spike), the hover adds the ratio, the 7-day price and the profit at it. The Crafts columns share the table's
  width (saved widths are shares; the star column fixed; minimums kept; a drag saves the dragged width as a share), so
  resizing the window sizes the columns.
  Columns can be reordered by dragging a header (a gold line shows where it lands; the star stays first; saved in
  BavvbScanDB.bsfColOrder[table]; a click still sorts). Stock has the Queue's footer: Back to Crafts, Make Auctionator
  list (queue + Stock shortfall), the message, Queue shortfall, Add material. The spike marker (the game's amber warning
  triangle, UI-Dialog-Icon-AlertNew, after the price; also in the detail panel's Sells for) shows only on the AH exit
  (on Josh's data 12-13: Alchemy 13 spiking recipes, Leatherworking 6 of 34 on the AH exit, Tailoring 8 of 28).
  **Switchover** (2.31, step 6, 2026-12-13, Josh: "Finalize and switch over to /bsf"): BSF is the only crafting window.
  `/bsf` (and `/bsf new`, `/bscan fav`) opens it, a second `/bsf` closes it; `/bsf old` is gone, and so is
  BavvbScanDB.bsfNew (no longer read; the stale key is harmless). CraftPanel.lua removed (repo and WoW folder). What
  BSF still needed from it is **Crafting.lua** (~430 lines, no window): Craft next and the running order (busy, the
  finished-craft count, the stale check, crafting times), the BATCH DONE / STOPPED notice, Blizzard's small dialogs
  (Keep %, Stock target, Add material + shift-click into it), /bsf tips (BavvbScanDB.itemTips, also in BSF's Settings),
  the base BavvbScanFavRefresh (Buy for queue; Window.lua adds its redraw), BavvbScanStockRedraw (throttled to 0.5 s),
  and reading the known recipes on TRADE_SKILL_SHOW / LIST_UPDATE. Craft next takes the open profession live
  (Blizzard's window is open off screen while BSF shows it). Messages that went to the old window's subtitle (a refused
  craft, Add to Stock, no item found) go to chat. Dropped with the old window: Compact mode (BSF moves Blizzard's window
  off screen itself), its docking, the "(n)" fitting (BavvbScanFitName) and the old Crafts/Queue/Shopping/Stock
  screens. The BSF button on Blizzard's profession window now always shows. Tests: the old window's screen tests were
  moved to the model (queueTotals, makeList, stockLines, craftRows) and to BSF's Queue tab (Craft next label and times);
  the real-files test opens every profession in BSF.
  **Queue recipe rows on the inventory basis** (2.31, 2026-12-13, Josh: Devilsaur Leggings showed +7g 35s a craft in
  Crafts and +36g in the Profit card, but +11g 17s on its Queue row): the rows showed market figures (check.recipes at
  the queue's prices) under inventory cards. queueTotals now returns savedBy[rid]: each reagent's inventory saving split
  over the queued recipes by the units each uses of it (FavCore.shopping per recipe), so the rows add up to the cards;
  the row's hover shows inventory cost/profit with the market figures dimmed under them. Left as is, by design: Crafts is
  one craft at today's unit prices, the Queue prices the amounts to buy at depth (Josh's 150 Rugged Leather walk up the
  listings), so 5 x the Crafts figure can differ from the Queue by a little (here ~0.5g).
  **Crafts rows: inline Add and queued averages** (2.31, 2026-12-13). Each row ends in a count box and Add (Josh: used
  to the old window's inline way; blank = 1, Enter adds too; a `tail` column of makeTable: fixed width, always last,
  not moved or resized). A queued recipe's Cost / Sells for / Profit / Return are the **average over its queued
  crafts** = its Queue row / the count (craftRows uses queueTotals: the queue's prices and its savedBy share); the sub
  line says "n queued · average figures" and the hover starts "Average over your n queued". Not queued: one craft at
  today's prices as before. I had suggested the next craft's cost after the queue (marginal); Josh chose the average:
  "if I look at the next cost, I will never craft my leggings with my existing supply because I will mistakenly think
  the next price is the current price". The detail panel's reagent lines stay one craft at today's prices.
  **Keep % on the inventory basis** (2.31, 2026-12-13, Josh: "use inventory to match"; Devilsaur Leggings showed +27%
  but a red 10% Keep, no max prices, Worst case = market profit). FavCore.checkList takes `saved` (copper per craft,
  per recipe: Model's inventorySaved = the queue's savedBy / count): flagged when profit + saved < (cost - saved) x pct;
  caps factor = (value / (1 + pct) - vendor reagents + saved) / AH reagents, so stock's saving raises the max prices of
  what is bought; atCaps unchanged (value x pct / (1 + pct)); session's floor counts an uncapped recipe at profit +
  saved, so Worst case is on the inventory basis too. value / profit / cost stay market (info.saved carries it). The
  stricter market test (would the craft beat selling the stock?) was offered and declined.
  Make list puts the queue's lines in the Queue tab's order, by name (Josh, 2026-12-13: Auctionator keeps the order it
  is given, which was the recipes' reagent order); Stock's lines follow, by name as before.
  **Craft by craft** (2.32, 2026-12-14; designed with Josh 2026-12-14, mock-up data/private/ui-mock/flask-cost.html,
  built from `flaskmock.mjs`). Trigger: the Flask of Natural Precision panel's top cost (24g 71s, the queued batch
  average with the buy amounts at depth) disagreed with its reagent lines (18g 56s, one craft at today's prices); Josh:
  folding depth into the cost "was a mistake". Agreed rules, now in FavCore.walk (pure, tested) and Model.lua:
  - **Supplies**: each reagent = your units (both accounts, stockCount) at what you paid, cheapest first
    (BookCore.heldLots: the paidCost picture; units with no record at today's price, a crafted reagent's at its cost to
    make), then the AH listings between the cuts (C.ladder, read in place), or for vendor/custom/no-listings prices an
    unlimited fixed price. A crafted reagent the cheapest path makes: your units of it first, the rest made from its
    maker's reagents (one level).
  - **Crafts tab** = the next craft at its cheapest (replaces 12-13's queued averages, which Josh reversed: stock now
    comes first at paid cost, so the next craft no longer reads as "today's price"). New columns Market (the same craft,
    everything bought at the cheapest listings, stock left out; Josh asked for it "to keep a feel for the market"),
    vs mkt (%), Good for (lazy, rows on screen). New columns land at the end of a saved column order (drag them).
  - **Good for N**: crafts walked one by one (up to 1,000) while each craft's own cost <= sale after cut / (1 + Keep %)
    (Josh chose craft by craft over a batch average: cheap stock must not pay for expensive top-up). The ender = the
    reagent whose cost rose most since the first craft ("margin"), or that ran out ("listings") / has no price.
  - **Max price** = the dearest unit bought within the N crafts, one figure everywhere (Queue, detail panel, Auctionator
    list), independent of the queued count (Josh agreed after I argued next-craft caps would overpay in bulk; the
    shared-slack and "alone" figures of the brainstorm were dropped). An AH price with no listings: price x limit / cost
    at craft N. Lowest over the queued recipes. An item to buy the walk never bought: today's price.
  - **Queue**: one set of supplies walked in queue order (a recipe lower down gets what the ones above leave); Your cost
    = the queued crafts walked (stock at paid, the rest at depth), so rows add up to the cards; a recipe row's "At
    margin" = "all n" or amber "good for N" (click sets the count to N; hover = the steps); flagged (red Keep, no caps,
    Make list asks) only when not even the next queued craft keeps the margin; /bscan's queue check also names "good
    for N of M". Under the cards: "Profit if you bought it all" (checkList at depth) and Worst case (bought units at
    their max price).
  - **Stock always used first**, wherever it is (Josh: stock is "a cost base"; which units are used is accounting).
    Dropped 2.27-2.31's rule that stock outside the bags was used only where paid at most today's price (the Dreamfoil
    case). Josh reconfirmed paid cost (not today's price) for the margin test: buying cheap and converting is the
    strategy.
  - **Hovers**: detail panel's Market line (each reagent yours vs market), Good for line (the steps), each reagent line
    (price bands: stock, then listings grouped within 6%, the band the max price falls in; FavCore.bands); the Queue's
    reagent detail lists the same bands. Keep % is a button in the detail panel (BavvbScanAskReturn).
  - **Make list full amounts** (same evening, Josh: Cured Rugged Hide listed 50 of 65 because the 2.20 cut used 5:30 PM
    prices while 95 were under the max price at 7 PM): shift-click Make list (Queue or Stock tab) = every queue line at
    its full Buy amount, no cut; the Queue's reagent detail has "List all n" = that reagent at its full amount, kept
    (with others clicked since) until the next plain Make list. Max prices stay. Offered, not chosen: cut only when
    the price data is under 30 min old.
  - Detail panel reagents as a small bill (Josh: unit cost first, to tally one craft): EACH and COST columns on the
    name's line, have / need · max price in the grey line under it, a Next craft total = the Your cost card. Row
    hover without Held / Sold per day; the market hover splits "From your stock" (yours vs market) from "Bought (you
    hold none)" (one price).
  - **Window and Queue** (same evening, Josh's list): a minimize button (title bar, left of ×) folds BSF to its title
    bar where it is, remembered (bsfWin.min; the full height kept for the restore; refresh skips the view while
    folded); a second resize grip in the bottom-left corner; Craft next is a progress bar while a batch runs (gold fill =
    this craft's cast from UnitCastingInfo, thin strip = the batch, (made + cast) / total; BavvbScanCraftBusy, OnUpdate
    every 0.05 s only while busy); a Queue recipe row's hover = what the bags lack for the whole queued count ("Can
    craft now n of m", each short reagent have / need, missing, "(n elsewhere)"; the money statement kept behind
    QUEUE_ROW_TIP = "money" in Window.lua); clicking a Queue row crafts that recipe (M.nextCraft(fav, prof, only):
    as many as the bags allow up to its count, a missing crafted reagent first, as Craft next; same one-click-per-batch
    craft call).
  - **Details** on each Queue row (same night, Josh: from a "good for N" row to the recipe's unit prices, without
    leaving the Queue): shows the recipe's card (the Crafts tab's panel, makeDetail(parent, onClose), item from
    M.craftItem, factored out of craftRows) on the right of the Queue tab; the label turns "Hide" and a second click or
    the card's × closes it; the footer's Open queue button is hidden there. The card is the recipe on its own; in the
    Queue, recipes above it use shared stock first, so Good for can differ when they share a reagent. (A first version
    switched to the Crafts tab; Josh wanted it in place. craftRows still lists the selected recipe whatever the filters.)
  - checkList / queuePrices / inventorySaved still run (market and depth figures, savedBy) but no longer set caps or
    flags. Timing on real data in fengari (much slower than WoW): Alchemy's 166 rows +0.27 s on top of the price book
    (1.6 s), +0.09 s on a refresh with nothing changed; a full walk ~50 ms per recipe (cached per stock state).
  **Model.lua** (2.29, step 1): the calculations moved out of CraftPanel.lua unchanged (prices cache, profit at the
  cheaper of stock or buying, shopping/fromStock, stock targets/covers, nextCraft(fav, prof), crafting times, Make list,
  formatting); `BavvbScanModel` (M.*). Functions that set the window's message now return it (queueAdd, queueStock,
  makeList(force) -> message, asked). The running Craft next order, the batch notice and the popups stayed in
  CraftPanel.lua until 2.31 moved them to Crafting.lua.
  **Vendor items bought on the AH instead** (2.28, Josh 2026-12-12): `BavvbScanAHInstead` in CraftPanel.lua (item ->
  fixed max price in copper), now Rune Thread 14341 at 50s (its vendor price). Such an item leaves "From a vendor" (and
  Buy for queue at merchants) for the reagent lines: Get/Buy from stock, on the Auctionator list with that max price
  (the cut to units listed under it applies). Its cost in the calculations is unchanged.
  **Shopping from your stock** (2.27, Josh 2026-12-12: buy reagents "because I am missing them or they are cheaper than
  my stock", and show "what materials I need to grab from my existing stock"). Per AH line (`fromStock` after
  Core.toBuy): held anywhere = bags + the rest of this character (bank, mailbox) + this account's other characters (TSM's
  GetPlayerTotals player/alt parts, auctions left out) + the other account (CraftSync, last known); used = the held units
  paid at most today's price (`Core.unitsAtOrBelow`, cheapest first, no-record units count as usable), up to Need;
  Buy = Need - used (the list); **Get** (replaces Mail on the reagent lines) = used beyond what the bags hold, amber, its
  hover says where (bags, bank/mailbox, other characters, other account) and how many held units were dearer than
  buying. Buy's hover gives the reason. Vendor lines unchanged (bags + mail). Session = expected profit with what stock
  saves (used units at paid vs today), today's figure in its hover; "With your stock at what you paid" = used units at
  paid + Buy at the depth price. Queue prices (Core.queuePrices) weight held = used units at today's price.
  **Crafts profit at the cheaper of stock or buying** (2.26, Josh 2026-12-12: "the profit should compare the cheaper of
  buying new or using my existing stock", visible only in the hover). `stockChoice(row)`: per reagent line, the paid
  lots capped at today's price (a unit bought dearer counts as bought today) through Core.paidCost with the pooled
  count, cheapest first; only reagents with a lot below today's price ask TSM for a count. The Profit column, its sort,
  the profitable filter and the Exit cell's "Best" line use it; the hover marks stock reagents ("stock", each paid), shows
  "Cost (stock where cheaper)" + "Cost, today's prices" and "Profit" + "Profit, today's prices" when they differ (replaces
  2.23's "your stock first" lines). Today's prices still drive the 7-day %, max prices, Keep, the Queue tab and Shopping
  (step 3 next: Shopping buys only what's missing or cheaper than stock, and lists what to take from stock).
  BavvbScanLots is now memoised per item (key: book/sync versions, PaidCosts.lua, wonPending; Sales.lua bumps the book
  version when it records buys).
  **Won mails in the mailbox priced at what was paid** (2.24, Josh 2026-12-12: he keeps stock in the mailbox; a buy is
  only recorded once its units reach the bags). Sales.lua saves the won mails still in the inbox as lots
  (BavvbScanDB.wonPending[guid] = { at, f, lots = { [id] = "units:each,..." } }, Core.pendingLots: units still attached
  at the mail's total / quantity, soonest expiry first) on the first inbox read of a visit and again when the visit
  ends (after the records, so a unit taken is either pending or recorded, never both). BavvbScanLots adds them (same
  faction, every character of the account) as the newest lots, plus the other account's: CraftSync messages
  "MF~t~faction~id=lots;..." (replaces that faction's list) / "M~..." (more), sent at hello and after each mailbox
  visit, kept as last known (sync.pending). Limits: the inbox shows 50 mails at a time, so mails beyond those aren't
  read (no price, and TSM doesn't count them); won mails expire after 30 days.
  **Cost with your stock at what you paid** (2.23, Josh 2026-12-12, the held thread: "show both"): units held on both
  accounts count at what you paid (BavvbScanLots, oldest first, Core.paidCost), the rest at today's price; units with no
  purchase record at today's price (as BSPaid). Crafts hover, one craft: "Cost, your stock first" and "Profit, your stock
  first" (BavvbScanPaidCraftCost with the pooled counts), shown only when they differ from today's. Shopping, whole
  queue: a grey line "With your stock at what you paid" under Total expected cost (held units first, the rest at the
  queue price); just the figure, no breakdown (Josh). Columns, max prices and Keep stay at today's prices (paid cost
  would raise the caps). Stock units count (Josh: "that is precisely the purpose of the stock").
  **Stock switch** (2.22, Josh 2026-12-12: "let the restock be overridable"): on the Shopping and Stock tabs a
  "Stock: on / off" button left of the list name decides whether Make list adds what Stock is short of. Saved in
  BavvbScanDB.listStock (false = off; nil = on, the default), per account.
  **Target after the name** (2.21, Josh 2026-12-12): a crafted good with a Stock target shows "(held/target)" after its
  name in Crafts and Queue, e.g. "Black Dragonscale Helm (3/5)", and "(0/5)" when none is held; without a target the
  "(n)" held count stays as before (nothing when none). Materials are not marked.
  **List quantities under the cap** (2.20, Josh 2026-12-12: "the max price cap doesn't always limit my purchases"):
  Auctionator's max price (Source_ModernAH/Search/Filters/Price.lua) only compares the cheapest listing with it, and
  the commodity buy then takes the list's quantity up the listings. So Make list asks a capped line only for the units
  listed at or under its cap in the latest listings (book.listings: the /bscan or the hourly ladder; FavCore unitsUnder,
  every listing incl. cheap outliers); none = left off and named. The queue's line comes first; Stock's line for the
  same item gets what is left under its own cap. Uncapped lines unchanged. Close, not exact: listings change between scans.
  **Crafting time** (Josh, 2026-12-04): two lines beside Craft next (`timeLines` / `showTimes`, two font strings: one
  string with a line break hid the second line). Top: "Next batch: m:ss" (the Craft next candidate) or, while an order
  runs, "This batch: m:ss left" = time left on the current cast (UnitCastingInfo; spell ID 8th value on Classic, 9th
  newer) + crafts left x time per craft, refreshed twice a second (panel OnUpdate, text only). Bottom: "Whole queue:
  m:ss · N recipes" over every queued recipe. Time per craft = average measured gap between finished crafts of a
  Craft next order (per recipe, session only, not saved), else the spell's cast time (C_Spell.GetSpellInfo /
  GetSpellInfo), else "time unknown". Crafts started from Blizzard's Create button don't run the batch countdown.
  **Skip NPC dialogue** (`Gossip.lua`, 2.2, Josh 2026-12-04; he declined Leatrix Plus as too much): a checkbox on the
  gossip window, "Skip to this option next time"; tick + pick an option -> `BavvbScanDB.gossip[npcID] = { npc, option,
  id }` (account-wide). On GOSSIP_SHOW for a listed NPC it picks that option (by gossipOptionID, else name), unless Shift
  is held or a quest is available / ready to hand in. Blizzard's window clicks via `C_GossipInfo.SelectOptionByIndex`
  (orderIndex) on this client: hooked together with SelectOption and SelectGossipOption. Once per conversation: the
  lock ends on GOSSIP_CLOSED / MERCHANT_SHOW / trainer / taxi / bank (a plain 3 s lock made every other quick re-talk
  show the window). `/bsf gossip` lists the NPCs. Checked in game by Josh on the Crystal Vial vendor.
  **Buy for queue** (`VendorBuy.lua`, 2.1, Josh's yes 2026-12-03): at a merchant, a button under MerchantFrame buys the
  queue's "From a vendor" Buy amounts this merchant sells (`BavvbScanVendorNeeds` in CraftPanel.lua, plan in
  `BavvbScanVendorPlan`, tested). Bundled items: whole bundles, one `BuyMerchantItem(index)` per bundle (quantity
  semantics differ by client); single items in chunks of GetMerchantItemMaxStack; limited stock = what's there; not
  enough gold = nothing bought; currency items skipped; hover lists items and prices; the button sits below the
  Merchant/Buyback tabs (MerchantFrameTab1). Josh checked it in game (22 Rune Thread, exact; 2026-12-04: 20 Crystal Vials = 4 bundles of 5, exact).
  Refresh: on opening, at 1 s and 3 s, on GET_ITEM_INFO_RECEIVED / MERCHANT_UPDATE / BAG_UPDATE_DELAYED (coalesced,
  `BavvbScanVendorSoon`) and on every queue change (`BavvbScanFavRefresh` calls it). 2026-12-04 fix: on first opening a
  vendor, `C_MerchantFrame.GetItemInfo` can return nil until item data loads, and the single check at MERCHANT_SHOW
  hid the button for good. This client has no `GetMerchantItemInfo` (only the C_MerchantFrame call).
  **Total expected cost** (Shopping tab, under Session; Josh, 2026-12-03, checked in game; changed the same day to the
  whole queue, whatever is held): Need x today's reagent price
  for the AH lines + Need x vendor price; hover = AH / vendor split and the total at every max price.
  **Later 2026-12-03 (Josh checked all in game)**: Queue rows have ^ / v arrows to set the craft order (Craft next
  takes the first craftable); Shopping columns are Need / Bags / Mail / Buy / Max price, reagent name green when the
  bags hold the need, red when not (Josh: he kept missing mail pickups); Crafts columns are Exit / AH / Profit / /day /
  TSM (AH = the product's price used, per unit, before the cut, sortable; replaced Cost: three money columns were
  "too visually messy"); cost stays in the row hover, and hovering the AH price shows Cost (per unit when a craft
  makes several) and the price's source and time. Josh had the "Price used" / "Lowest listed" lines removed from it.
- **In-game favorites panel** (Josh, 2026-11-23; BavvbScan 1.3; replaced 2026-12-03 by the crafting window above): the Favorites tab's recipes in game, priced from the
  character's own /bscan the moment it finishes (no /reload), the hourly API prices filling gaps. Three parts:
  (1) the app writes `Interface\AddOns\BavvbScan\Favorites.lua` (`app/src/ingame/`: `buildExport` / `exportLua`,
  File > Link game addon folder, handle in IndexedDB `addonDir`, rewritten by itself whenever favorites, custom or
  vendor prices, Allow crafting, Use chains, settings or the DE table change, never for price imports; status bar
  "Game: favorites sent ..."): favorite groups, their recipes and every reagent chain they reach, settings already
  applied (vendor buy only if that setting is on, Allow crafting x profession toggle, loop breaks from the app),
  DE band per product; no prices. (2) ApiPrices.lua from the sync (see Collector). (3) `addon/BavvbScan/FavCore.lua`
  (pure Lua: the app's price rule incl. newer-wins between scan and API, intermediates, exits, best exit, cost
  breakdown; scan prices via the same p1/p2/p3 + wall cutoff) and `FavPanel.lua` (UI). The scan counts only on the
  faction it was taken on; the API side follows the character's faction (111/114), not Settings' API house.
  Panel: docks to the right of `ProfessionsFrame` (the Forever client uses the retail profession window; profession
  from C_TradeSkillUI.GetBaseProfessionInfo) when that profession has favorites, showing only those; the close button
  hides it until that window opens again; `/bsf` (or `/bscan fav`) opens it alone (all professions, draggable, position saved in
  BavvbScanDB.favPos; again to close). Rows: name, the exit the recipe is judged on (2026-11-26, Josh: it was unclear which exit was used; `Core.exitOf`, shared with the shopping list: the one picked in `shop.exits`, else the best exit (since 2.43, 2026-12-26; before, Disenchant when possible came first); click the exit word to switch, both screens follow; hover names it and the best exit if different), the product's AH listing price (per unit, before the cut; 2026-11-26) and the profit at that exit in brackets (tooltip: cost and every exit, the used one marked); click elsewhere = breakdown (exits line marks the used exit with a gold >, best with *):
  each reagent with source (craft / vendor / custom; scan = blank), price each and total, a crafted reagent's
  ingredients under it, then the exits. A grey ° marks an hourly API price (hover says why). Josh's choices
  (2026-11-23): font 13, no buy-instead / craft (off) lines, price each column, times like 6:48 PM. Groups fold (kept
  in BavvbScanDB.favFolded). **Tests**: `app/src/ingame/parity.test.ts` runs FavCore.lua in fengari (devDependency)
  next to compute() + recipeDetail() and requires the same numbers (made-up case always; Josh's save file, scan and
  ApiPrices.lua when present: 15 favorites, 68 lines matched), plus FavPanel.lua under stand-ins for WoW's frame API.
  Josh checked it in game ("working pretty well", then "looks great").
  **Shopping list** (BavvbScan 1.4, Josh, 2026-11-24): each breakdown ends with "Shopping list · crafts [1] [Add]"
  (default 1, any number; Add again adds to the count); a bar at the bottom ("Shopping list: N recipes", Show, Clear
  with a 3 s "Sure?"); Show = the list view (recipes with count box and x; To buy = `Core.shopping` in FavCore.lua,
  the web app's Shopping view with default ticks: merged, a crafted reagent replaced by its ingredients for
  ceil(need / made) crafts, one level; From a vendor = left off), list name box (default "BavvbScan"), Make list =
  `Auctionator.API.v1.CreateShoppingList("BavvbScan", name, terms)` (replaces a same-name list; Josh chose direct
  creation over a paste string). Saved in `BavvbScanDB.shop = { name, recipes = { {id, count} } }`, per account, not
  synced with the web app. Favorites.lua now sends vendor buy prices always and `settings.useVendorBuy` (FavCore
  prices with them only when it isn't false), so vendor items stay off the list either way. parity.test.ts checks the
  list string against `auctionatorImport(shopLines(...))` on every favorite. Josh checked it in game ("working great").
  **Profit check and max prices** (BavvbScan 1.5, Josh, 2026-11-24, for crafting to disenchant): list view has "Keep at
  least [10] silver per craft" (`shop.margin`, copper, default `Core.DEFAULT_MARGIN` 1000; after the AH cut, which the
  exit values already include). Each recipe is judged on one exit: `shop.exits[id]` (click the recipe in the list view:
  Vendor -> Disenchant -> AH, only exits that apply; kept per recipe), else the most profitable priced exit
  (2.43, Josh, 2026-12-26; before, Disenchant came first when possible); profit per craft = the model's. Under the margin = red, bar "N under margin", Make
  list holds back once (second click within 5 s goes ahead), chat names it after each /bscan (`BavvbScanShopCheck`).
  Max price per AH item (`Core.checkList`): factor = (exit value - margin - vendor reagents) / AH reagents at today's
  prices (reagents as the list buys them, per one craft, unrounded), cap = price x factor, the lowest over recipes;
  same % headroom for every reagent (so paying every cap still keeps the margin; Josh asked and accepted that it
  doesn't move room between reagents). Recipes under the margin or unpriced set no caps. Caps go in Auctionator's max
  price field (field 10, gold: `Core.searchTermCapped`). Tested in parity.test.ts against the rule re-done from the
  app's prices (margins 0 / 1s / 10s). `/bsf` = the panel (Josh; `/bscan fav` still works). Josh checked in game.
  **Session line** (list view, 2026-11-24, checked in game and committed 2026-11-25): "Session" = expected profit of the
  whole list at today's prices (crafts x profit per craft, each recipe on its exit; unpriced recipes left out and
  counted) and "At least, paying every max price" (each capped recipe then keeps exactly the margin; `Core.session`,
  tested in parity.test.ts).
  Favorites.lua and ApiPrices.lua are generated
  and not in the repo: copying the repo's addon folder over the WoW copy leaves them alone.

### Less screen space (2026-12-06, Josh: AH + profession window + /bsf crowded his screen)

- **Stock "(n)"** after product names on Crafts and Queue rows (not Shopping reagents): one total from
  `TSM_API.GetPlayerTotals` (bags, bank, alts, own and alts' auctions; a sold auction comes off only when that account's AH is
  next open: corrected 2026-12-30, the comments in Model.lua and CraftSync.lua still say at the "buyer" message), else `C_Item.GetItemCount(id, true)`. Cached per item; the cache
  clears on Refresh and on each redraw, which BAG_UPDATE_DELAYED, the sold chat line and AUCTION_HOUSE_AUCTION_CREATED
  trigger. Replaces looking at the Blizzard window for stock.
- **Breakdown tooltip** shows only the chosen exit, as "Profit (AH, sells X each)" right under Cost (or "no exit").
- **`/bsf tips`** switches hover to the game's item tooltip (TSM's lines included) with the breakdown under it as one
  measured column (side by side if taller than the screen). Default off: Josh prefers the old single tooltip
  (`BavvbScanDB.itemTips`).
- **Compact** button (top right of /bsf, "Compact" / "Full window"; `BavvbScanCompactToggle`): the profession window
  must stay open for `C_TradeSkillUI.CraftRecipe`, so compact moves it just off the left edge at full size (anchors
  saved and restored; a hook on UpdateUIPanelPositions moves it off again if the game re-places it). Shrinking it with
  SetScale was tried first and broke its bottom bar. When compact, /bsf can be dragged and remembers
  `BavvbScanDB.compactPos`. Josh checked compact and dragging in game (2026-12-06); crafting from compact not yet.

## Prices for TSM (2.3, 2026-12-05)

Josh wants TSM's features with his own prices (TSM's Forever data is pooled by realm type: "Normal-Alliance" etc.,
not his house). `PriceSource.lua`: `BavvbScanPrice(itemID, key)` with keys now (cheapest 15%, newer of this
character's /bscan and the hourly API on its faction, as the app's "meaning A"), lowest, week (7-day), low14 / high14
(10th / 90th percentile of the hourly cheapest 15% over 14 days: ApiPrices.lua `range`, written by
`collector/addonPrices.mjs` rangePrices, 48 hours at least), sold (our sold/day; a count). `BavvbScanPriceListen` /
`BavvbScanPriceChanged` (called after a saved /bscan) let TSM drop its cached values.
TSM side: a personal-use patch kept only in `data/private/tsm-patch/` (TSM licence: personal modifications allowed;
distributing them, or instructions for them, is not, so never in this public repo): it registers BSNow, BSLowest,
BSWeek, BSLow, BSHigh, BSSold as TSM price sources (module "External", PRICE_DB). `apply.mjs` installs it (copies
one file into TSM, adds one line to LibTSMApp.xml; safe to rerun); a TSM update removes it, and BavvbScan then prints a
red line at login (checks `TSM_API.GetPriceSourceKeys` for "bsnow"). Tooltip: TSM shows only user-made Custom Sources
there, each with its own tick box (TSM keys and Custom Source names: lowercase letters only; Josh types the
strings in lowercase, e.g. `bslow`, and matching is case-insensitive), so Josh makes one Custom Source per figure he wants (e.g. name `bs14low`, value
`BSLow`; BSSold with format "number"). Checked headless on his real files and set up in game by Josh (2026-12-05; Custom Source names are sorted
alphabetically in the tooltip, so he orders them by name, e.g. anow, blowest, ...).
Tooltip labels (Josh, 2026-12-05): the patch also edits TSM's Tooltip\Internal\General\CustomSources.lua so a
Custom Source whose value is one BS source is labelled with that figure's name ("14-day low", "Sold per day") and any
other Custom Source with its own name, instead of "Custom Source (name)". apply.mjs stops with an error if TSM changes
those lines; the login check covers only the price sources.
**BSPaid, "Your purchase cost"** (2.14, Josh 2026-12-12: his own purchase cost on reagents in TSM's tooltip): key
"paid" = the average paid per unit over all units held in the common pool (both accounts), the newest purchases and
crafts covering TSM's count (BavvbScanLots; cheapest first since 2.25, so the dearer units are what is held); units with no purchase record at today's price as
/bsf prices the reagent (`BavvbScanReagentNow`; Josh chose this over leaving them out) and the average over everything
held (his choice over "what the next craft pays"). Nothing held = no figure. Cached per item until stock, the book,
the sync or PaidCosts.lua change. Shown by a TSM custom source whose value is `bspaid` (label "Your purchase cost").

**Common pool** (2.13, Josh 2026-12-11: "purchases and craft tracking completely interchangeable ... a common pool both
share from", stock included; he crafts mostly on Simone, sometimes on John). CraftSync.lua now also sends purchases
(`P~guid~id~t~item~count~price~faction~b|v`: AH buys when the mailbox visit is saved, Sales.lua; vendor purchases
when they reach the bags, Book.lua) and stock: each account's TSM totals (bags, bank, mail, AH) for the items in the
recipe file (~2,400; Josh's choice), a full list after hello (`SF~t~id:n,...` then `S~` parts, 220 characters each)
and only changed counts 3 s after bag, mail (MAIL_INBOX_UPDATE: counted when the mailbox is looked at, not emptied),
bank or AH changes, final changes before the bye at logout. The other account's stock is kept in
BavvbScanDB.sync.stock as last known while it is offline (Josh: yes, if it updates between logins). Pool = this
account's live TSM count + the other's: PriceSource.lua `BavvbScanHeld` (BSCost, BSCostNow, the paid cost's held
count) and /bsf's "(n)" (Josh: pooled); `BavvbScanOwnHeld` = this account only. Paid lots (`BavvbScanLots`) include
the other account's received crafts and purchases newer than PaidCosts.lua's upTo. Catch-up since = newest received
record, else the other account's newest in SharedCrafts.lua or PaidCosts.lua's upTo. Unchanged on purpose: Craft
next, Buy for queue and the shopping list use what this character carries. Known gap: mail between the accounts is
in neither count until opened (Josh: fine, as long as it counts when he looks at the mail).
Fixes found in Josh's tests (2026-12-12), all in 2.13:
- Speed: TSM's GetPlayerTotals takes ~1.3 ms per item (measured in game); recounting all ~2,400 recipe items after
  every bag change froze the game 3.1 s. Now a change is found from this character's bag slots (bank while open) and
  mailbox, and TSM is asked about those items only; the full list (after hello, and every 5 min for AH sales and
  other characters) is counted 5 items at a time in the background. BSCost keeps each TSM count until stock may have
  changed (PriceSource heldCache), and its craft records and recipe makers are indexed by item (100 lookups: 120 ms
  -> ~0.5-1 ms).
- A craft during the background count is checked again when the count ends.
- When TSM's call fails (it did at a logout), nothing is sent: the old fallback to the game's bags-and-bank count made
  every mail item read 0 and emptied it from the other client's pool.
- At logout only the bye: final counts taken then were wrong (above). The bye at PLAYER_LOGOUT was lost (connection
  closing; Josh's test: the same message sent by hand in the world arrived), so it goes when Logout / Quit is pressed
  (hooks on Logout, Quit, ForceLogout, ForceQuit); LOGOUT_CANCEL / QUIT_CANCEL say hello again. Josh declined a
  2-minute ping as a safety net for a lost bye.
- TSM counts the current character's mail only after its mailbox is opened in the session (its scanner starts empty;
  Josh confirmed that's how TSM works). Until then PriceSource adds MailStock.lua's saved last look at this
  character's mailbox, so a /reload no longer drops the mail from the pool.
- Posted items missing from the other account's pool (2.40, Josh 2026-12-22: three tier legs posted on John, two not
  held on Simone; the saved files had all three right, so the loss is during play). Three faults in the code, which of
  them hit him not proven: (1) a post changes the bags at once, but TSM counts the auction only after its own look at the
  owned list; counted 3 s later it could read 0, and an auction-only change never made an item a candidate again until
  the 5-minute refresh. Now a change in the owned-auction list does, and items that move while the AH is open are
  counted again 10 s and 20 s later. (2) Messages the game refused for going too fast were lost but counted as told,
  so the refresh never repeated them; now sent again (`/bsf sync` shows how many). (3) A hello during the 5-minute
  count got no full list; now it follows. TSM can't look at the auctions once the AH is closed: an item posted just
  before closing it can stay uncounted (in TSM too) until the next AH visit.
- /bsf rows: a long product name is shortened with "..." so the pooled "(n)" stays whole; the counts shown are
  refreshed when the other account's stock changes even while the window is closed.
- The TSM patch login check compared lower-case keys with TSM's "BSNow" and warned at every login since 12-05 (fixed
  2026-12-11, 3136a1e).

**Craft sync between the two clients** (2.12, Josh 2026-12-11; `CraftSync.lua`): Josh is logged in on both accounts at
once (crafts on one, posts from the other), so each client whispers its crafts (paid and market cost) to the other
and BSCost there counts them at once, without /reload or the hourly SharedCrafts.lua. Blizzard's addon-message
whisper (prefix "BavvbSync") between his own characters, information only. Decided with Josh: not TSM's account sync
("poorly implemented"), no friends list (own characters can't be added), no guild (he changes guilds), and nothing
hidden from chat: a hello to an offline partner shows the game's "No player named X is currently playing." once
(at login or /reload while the other client is closed, or after the partner logged out without its bye arriving);
the addon reads that line to mark the partner offline. First test (2026-12-11 23:21): both directions worked; after
John logged out his bye arrived, Simone showed him "not online" and sent nothing, so no red line at all. Partners: `PARTNERS` in CraftSync.lua, "Simone-Sharpe" and
"John-Johnson" (on Forever the surname is the realm part: UnitFullName gives "John", "Johnson"; WTF folders are
John-Johnson); replies go to the name the game reports. Messages: `H~<since>` hello at login (5 s after), `W~<since>`
reply, `C~guid~id~t~product~made~paid~market~faction` one craft, `B` bye at logout. since = the newest craft received
from that partner, else the newest craft of another account in SharedCrafts.lua; each side then sends its book's
crafts after the other's since (5 messages a second). New crafts go out when their units made settle (Book.lua
calls BavvbScanCraftSettled). Received crafts: BavvbScanDB.sync.crafts (60 days), merged by Core.mergeCrafts after
SharedCrafts.lua (the file wins for the same craft). Crafting costs only (Josh: purchases can be added later as
another message type). `/bsf sync` prints partners, online state and counts. Characters other than the two in the
list neither send nor receive.

**BSCost = what you paid** (2.11, Josh 2026-12-11: "use my purchase cost as the crafting cost", at least for now;
he reverses the 12-06 choice below, whose reason was that cheap herb stock would set the floor below the herbs'
current value). Each craft record now has `cost` = what its reagents were paid, `costNow` = the old figure (the
cheapest path /bsf showed), `paid = true`. Price sources: **BSCost** (key "cost") uses the paid cost, **BSCostNow** (key
"costnow", new in the TSM patch) the market one: switching is a change of TSM formula. Paid cost, agreed with Josh:
per item and faction, both accounts pooled, **cheapest first** (2.25, Josh 2026-12-12; was first in first out: /bsf
chooses the cheaper of stock or buying, so a craft records the cheapest units held and the dearer ones stay held until
nothing cheaper is left; a sale takes the cheapest too; a no-record unit ranks at the market price when used, none =
last; ties = the older lot); units with no purchase record (farmed, older than the
records, unrecorded) at today's price; a reagent he crafted at its own paid craft cost; crafts already recorded are
recalculated. TSM's counts are the truth. **Market-priced items** (Josh, 2026-12-12: Death Lotus 248822, a written-off
position whose paid price would hold up the price of what is made from it): `MARKET_PRICED` in paidCosts.mjs; their
purchases count as no record (replay: market price when used; crafts already recorded are recalculated), and
PaidCosts.lua's `market` list makes `BavvbScanLots` return no lots in game, so new buys there are ignored too and
BSPaid for the item is today's price. Where it is worked out:
- PC: `collector/paidCosts.mjs` (hourly sync, after the holdings log; Forever Market's Crafting Refresh) replays the
  ledger from the crafting book's start (12-05; stock held then = holdings log, covered by the newest purchases before
  it, else no record; in the replay a no-record unit costs the market price when used, cheapest 15% of that faction's
  house). Writes `SharedCrafts.lua` with `c` = market cost and `pc` = paid cost per craft, and `PaidCosts.lua`
  (`BavvbScanPaidCosts`: per faction and item the lots held now, oldest first, matched to TSM's counts by dropping
  the cheapest, read from the
  live TradeSkillMaster.lua files when newer than the log; `upTo` = each character GUID's newest acquisition in the ledger).
- Game (Book.lua): at UNIT_SPELLCAST_START the reagents held are counted (TSM's totals; in a batch, a count above what
  the last craft left within 30 s is taken as what it left, since TSM may lag); at SUCCEEDED `BavvbScanPaidCraftCost`
  (CraftPanel.lua) takes each reagent's cheapest held units from `BavvbScanLots` = the file's lots plus this account's own
  buys, vendor purchases and crafts newer than `upTo` (`Core.ownLots`), via `Core.paidCost`; no-record units at the
  reagent's price in /bsf's breakdown. In game the units used since the file was written are taken as the cheapest
  (exact again at the next hourly write). `Core.mergeCrafts`: own copy wins, but the PC's `pc` replaces the in-game paid
  cost; a pre-2.11 record without `pc` has no paid cost (its units at today's cost to craft one).
**Units that left without a record** (Josh, 2026-12-23: 40 Malleable Essences bought at 70.02g showed 80.11g; 16 had
been paid to Aisarra for patterns, unrecorded, and the end matching dropped 13 of the new cheap ones, keeping old 97-111g
lots). (1) `missingUnits` in paidCosts.mjs compares the ledger with TSM at every holdings reading: units over TSM's count
that stay missing in every reading of the next 7 days (GONE_DAYS) are dropped at that time, cheapest first; mail between
accounts comes back into line, so it is kept. First run: 18 of 223 held items changed, 64 of 4,107 crafts (+293g in all,
mostly tier legs). (2) BavvbScan 2.41: Book.lua records items handed to a merchant as a price (kind "spent": itemID,
count, on = what was bought, once the units left the bags); the replay and Market's Crafting take them off the lots,
their cost goes to no product. Known limit: between two PC writes the game still takes used units as the cheapest, so
buying after using up old stock can show the old error until the next sync + /reload. Rollback: tag checkpoint-pre-2.41
+ data/private/addon-backups/BavvbScan-pre-2.41.
Same evening: the tooltip read 89g. John's 40 had been mailed to Simone while John's TSM file was from before, so both
counted them (70 held), which added 27 no-record units and kept the 13 old lots after all (a /reload on John alone would
not have cleared it: the doubled reading stays in the history). `mailedBetween` takes units that turn up on one account
off the other's older count. Essence 25 @ 70.02g; 8 held items and 21 crafts changed. No addon change.
2026-12-24: 86g again: units bought on John after John's last TSM save and mailed on (21) still counted twice; they now come
off the sender's moved-on count too. Essence 28 @ 72.57g (checked by hand from the purchases); 8 items, 419 crafts changed.
Switch to cheapest first (2.25, 2026-12-12, dry run on the real ledger): 1,155 of 2,423 crafts' paid cost changed;
all crafts together 48,806g -> 48,540g (Flask of Natural Precision 455 crafts -152.7g, Wildstalker's Legguards -62g,
Flask of Supreme Power -25.3g). Crafts already recorded are recalculated at the next hourly sync.
First run (2026-12-11 22:12): 2,140 crafts, 2,130 with a paid cost, 212 items with lots; the 44 Flasks of Natural
Precision held: BSCost 23.34g paid vs BSCostNow 21.00g.

**BSCost** (2.6, Josh 2026-12-06: an Auctioning floor near breakeven for the batch he is selling, so a severe price
drop makes TSM hold the batch instead of posting at a 10-20% loss; he sells in batches). Key "cost": what the units held
cost to craft. Each craft record now carries `cost` = that craft's cheapest path as /bsf showed it at that moment
(CraftPanel's `BavvbScanCraftCost`, same prices and make/buy switch; Josh chose this over FIFO paid cost: no sync delay,
and his cheap herb stock would otherwise set the floor below the herbs' current value). Units held = TSM's
`GetPlayerTotals` (bags, bank, mail, AH, every character TSM knows); the newest crafts of the item on this faction cover
them (older units sold first), each unit at craft cost / units made; units no costed craft covers (before 2.6, or
unpriced) count at today's cost to craft one (`BavvbScanCostEachNow`, cheapest recipe in Favorites.lua). Nothing held =
today's cost. Pure part: `BavvbScanBookCore.heldCost` (tested in parity.test.ts). **Both accounts' crafts** (2.7, Josh 2026-12-07: he crafts on one account and mails the goods to the other to post; he chose a PC-written file over carrying the cost in the mail): the PC writes `SharedCrafts.lua` (`BavvbScanSharedCrafts`, collector/sharedCrafts.mjs) into the addon folder with every account's craft records, on Forever Market's Crafting Refresh and in the hourly sync; `Core.mergeCrafts` adds them to this account's book (a record = GUID + record id, own copy wins, sorted by time). Order: log out or /reload the crafting account, Refresh, /reload the posting account. TSM's cached BSCost is dropped on
bag, mail, auction and system-chat events and after each craft (listener arg "cost", at most twice a second). The
login check also says when the TSM patch predates BSCost. Suggested operation (TSM's wording): Minimum price
`bscost * 1.06` (breakeven after the 5% cut), When below minimum "Don't post", Normal `max(bsnow, bscost * 1.06)`,
Maximum `bshigh`.
The patch also makes TSM's tooltip "Crafting Cost" line show BSCost as "Your crafting cost" (profit = BSNow after the
5% AH cut minus it, as /bsf; TSM's own crafting data doesn't know Forever's crafted items, so its line never showed) whenever BavvbScan has one, TSM's own line otherwise (Josh, 2026-12-06).

## Crafting book (2.4, 2026-12-05)

Josh wants to know whether preparing consumables in advance pays: costs, sales and profit per product. The mail ledger
already had AH purchases and sales; `Book.lua` adds what it can't see, in `BavvbScanDB.book` (format "bavvbbook" v1,
KEEP_DAYS 60, copied into the ledger by collector/ledger.mjs): craft (UNIT_SPELLCAST_SUCCEEDED for a Favorites.lua
recipe; units made from the product's bag count, shared evenly when crafts overlap, else the recipe amount, madeSrc; never more than the game's most for the recipe (2.39, madeSrc "capped", madeBags kept);
2.5: a post of the product while crafts wait lowers their starting count, and a share under 1 keeps the recipe amount:
2.4 recorded 0.1 a craft when Josh posted elixirs mid-batch),
post (hooks C_AuctionHouse.PostCommodity / PostItem, so Blizzard's window, TSM and Auctionator alike; deposit from
CalculateCommodityDeposit / CalculateItemDeposit; status ok on AUCTION_HOUSE_AUCTION_CREATED, else "unconfirmed" after
30 s), vendor (hooks BuyMerchantItem; units = bag increase, x the merchant's unit price). `/bscan book` lists the last
five. Decided with Josh: costs first-in first-out per item and faction across all characters and both accounts; items
with no purchase record (farmed, traded, guild bank, held before recording) valued at market on the day used; every
craft on every character recorded. Checked in game by Josh (2026-12-05: 5 Greater Mageblood crafts and posts, a
vendor buy, Simone's kits on the other account). The FIFO view is Forever Market's Crafting tab (docs/forever-market.md).

**Restock and Sync** (2.45, 2026-12-30, Josh: "preset/control a target and then press a button to reup"; no minimum
top-up, no automatic runs, no suggested targets). Replaces Queue shortfall; the button is on the Stock and Queue tabs.
- `M.restock(full)` (Model.lua): per crafted good, target - held (both accounts) - queued on either account; only recipes
  this character knows; adds crafts, never lowers a count. Most profitable next craft first; all walk on one set of
  supplies after what the queue uses, each stopping at the last craft that keeps its Keep %. No AH price = left out,
  unless he picked another exit. Shift-click = the full shortfall. Reasons for everything left out go to chat.
- Each press first runs `BavvbScanQuickSync`: the other client counts the targets' goods and reagents afresh and sends
  them with its claims, buys and queued goods (`GF`/`G`, new; also makes the Stock tab's "To craft" count its queue). No
  answer in 10 s / offline / TSM silent: the counts' age is shown and a second press within 10 s goes by them.
- **Sync** button (title bar; "force sync"): `BavvbScanSyncNow`: both sides count and send everything. "Synced <time>" only
  when both lists arrived (D = the other's list with its item count, K/A = ours); else "Sync failed" + the reason.
- **Bug fixed**: an item that changed while the 5-minute recount ran was overwritten with the recount's older number until
  the next one (`during` in CraftSync.lua). In a slow (background) window the recount takes more items per step.
- Evidence before it (saved files, 12-30 16:24): 4 items differed between the synced and TSM's own counts (Wildstalker's
  Spaulders 3 vs 2, Spiritcaller 2 vs 1, Thorium Bar 10 vs 9, Arcane Crystal 0 vs 9); causes not proven.
- Not covered: characters other than John / Simone take no part; goods in the mail between the accounts count on
  neither until the mailbox is opened; a sale away from the AH still counts as
  listed until that account opens the AH (TSM updates its listed counts only there, so Sync can't see it either; TSM's code
  read 2026-12-30). Same for expired auctions, which then show again once the mailbox is opened. Josh: those cases are fine.
- Josh, 2026-12-30: "i think its working correctly".
- Tests: parity.test.ts "Restock (2.45)" and "two clients (2.45)" (two Lua states, one clock, messages carried between them).
- Copied 2026-12-30 with 2.45 (toc, CraftSync.lua, Model.lua, Window.lua). Rollback: tag checkpoint-pre-2.45 +
  data/private/addon-backups/BavvbScan-pre-2.45. Both clients need a /reload (an old one doesn't answer).
- **2.46** (2026-12-31, Josh): shift-click Restock then remakes the Auctionator list, as shift-click Make list does (whole
  queue, full amounts, Stock's materials if that switch is on), without the under-margin question. Reagents only used by
  crafts under their Keep % get no max price. Plain Restock leaves the list alone. Copied 2026-12-31 (toc, Model.lua,
  Window.lua). Rollback: tag checkpoint-pre-2.46 + data/private/addon-backups/BavvbScan-pre-2.46.

**Own listings** (2.33, 2026-12-14, Josh: stock targets should follow sales while his goods are listed, not total sales,
which run-outs pull down). Book.lua writes kind "listed" records: at the AH it asks QueryOwnedAuctions (when the AH
opens and every LISTED_GAP = 120 s while it stays open) and, after OWNED_AUCTIONS_UPDATED (2 s settle), notes this
character's active auctions as items = "itemID:units,..." (Core.listedString, tested; sold ones left out; "" = none).
A change is written at most every 120 s (the last change when the gap ends); the same list again every 120 s while
the AH is open. collector/ledger.mjs copies them (BOOK_KINDS). Why: TSM's on-AH counts in the holdings log mostly read
0 for his gear, and rebuilding listings from posts minus sales/cancels drifted (Hide of the Wild stuck at 24). Next:
after about a week, data/private/raid-cycles/stockrate.mjs should use these records for "sold per day while listed"
and "hours on the AH per sale" (it still uses the drifting rebuild; until then its table is 7-day sales as a floor).

## Recipe check and auto-update (2.8 / 2.9, 2026-12-08)

Josh: Forever pushes silent hotfixes, so the addon checks the app's recipes against the game. `RecipeCheck.lua`.
- **When**: each time a profession window opens (TRADE_SKILL_SHOW; a profession switch or a late list via
  TRADE_SKILL_LIST_UPDATE, once per profession per open). Josh chose window open only (no re-checks while it is open).
- **What**: every recipe of that profession that is in Favorites.lua (which carries every recipe of the app's game
  data, not just favorites) against `C_TradeSkillUI.GetRecipeSchematic(id, false)`: reagents and amounts (basic slots;
  Modifying/Finishing skipped), amount made ((min+max)/2 with parse_pages.py's 0 -> 1 mapping), product when the game
  gives outputItemID. Recipes the app doesn't know are ignored: the client lists recipes that aren't on Forever
  (2026-12-08 test: 593 listed vs 417 Tailoring in the app; first ID 461653 Brilliant Chromatic Cloak, not in game
  data). Josh's test the same day: GetRecipeSchematic exists on Forever (name, 6 slots, made 1-1).
- **Warning** (Josh: "large and visible ... can't miss"): a new or changed difference brings up a red notice over
  96% x 94% of the screen ("RECIPE(S) CHANGED IN THE GAME", up to 12 lines "Recipe: Dreamfoil 30 (app has 7)", "Tell
  Claude: recipe mismatch"), raid-warning sound and taskbar flash, until OK. OK acknowledges what it showed; an
  acknowledged difference stays quiet unless the game changes that recipe again; an unacknowledged one shows again at
  the next open. Plus one red chat line. While any is open, /bsf's subtitle shows "! N recipes differ from the app:
  /bsf mismatches" (amber). A recipe that matches again: green chat line, removed. First check of a profession ever
  prints one line ("N Alchemy recipes compared with the game, all match").
- **/bsf mismatches** lists the open ones in chat (first seen, profession, differences); **/bsf mismatches demo**
  shows the notice with made-up lines.
- **Record**: `BavvbScanDB.recipeCheck` = open (per recipe: sig, at, name, profession, lines, ack), checked (per
  profession: last time, compared count), log (changed / fixed with time, character; newest 500). The hourly sync
  (`updateLedger` with recipeChangesFile) appends new log records to `F:\ForeverAuctionData\recipe-changes.jsonl`
  (one JSON per line, account + id once).
- **On "recipe mismatch"**: read /bsf mismatches or recipe-changes.jsonl; fix `game-data.json` (re-parse a re-saved
  Wowhead page, or a hand correction the parser applies on every run); the app rewrites Favorites.lua; /reload.
  Nothing in the check changes a cost. Letting the game's numbers replace Wowhead's automatically was discussed as a
  later step (a model data-source change: needs Josh's yes).
- Tests: `app/src/ingame/recipeCheck.test.ts` (pure part in fengari), `collector/ledger.test.mjs` (the copy).
- First real run (2026-12-08): 35 Leatherworking recipes (Skycaller's, Stalker's, Stormrider's, Totemic, Warden's
  sets) need less of one reagent than the 11-15 Wowhead pages (e.g. Elemental Water 2, app 6).
- **Auto-update (2.9, 2026-12-08, Josh approved the plan)**: for each recipe whose game version differs from the app's
  (or from one recorded before, so a hotfix taken back is recorded too), the addon keeps the game's version in
  `BavvbScanDB.recipeCheck.game[rid]` (recipe, sig, t = first seen of this version, name, profession, char, product,
  qtyMin, qtyMax, reagents {item, qty, name}) and patches `BavvbScanFavorites.recipes[rid]` in memory (`RC.patch`; the
  app's version kept in `orig`, which the check always compares with), so /bsf's costs, max prices and BSCost use it at
  once; at PLAYER_LOGIN the records patch Favorites.lua before any window opens. `BavvbScanRecipePatches` is in /bsf's
  price cache key. The sync and Market's Crafting Refresh merge the records (newest t per recipe, any account; never
  removed) into `F:\ForeverAuctionData\recipe-game.json` (`collector/recipeGame.mjs`); the app reads it with the API data
  and uses the game's recipes (`app/src/gamerecipes/apply.ts`), then rewrites Favorites.lua; after a /reload the check
  matches ("N recipes now match the game" as one green line when more than 3). The notice now says costs use the
  game's numbers in /bsf and the app follows after /reload + sync.

## Addon upkeep and copy log

- Addon upkeep: the copy in `F:\World of Warcraft\_forever_\Interface\AddOns\BavvbScan\` is refreshed by hand after
  any change to `addon/BavvbScan/` (a `/reload` loads it, even new files and .toc changes:
  Josh, 2026-11-14; no restart needed).
  TSM patch re-applied 2026-12-22 by Josh after TSM 4.15.15 replaced it (apply.mjs unchanged). Copied 2026-12-26 with 2.44 (toc, Model.lua, Window.lua: Rarity filter on Crafts beside Exit; the product's rarity read from the game, unseen items requested once and shown when loaded; the search box narrows in a small window). Copied 2026-12-26 with 2.43 (toc, FavCore.lua: a recipe with no exit picked uses its most profitable exit, not Disenchant first). Copied 2026-12-25 with 2.42 (toc, Window.lua: a typed AH listing price in the recipe panel: click the Sells for card, price for one before the cut; the card shows it after the cut, Profit and the return follow, together with any reagent what-if; always judged as an AH sale; panel only; no box for BoP; rollback = git tag checkpoint-pre-2.42 + data/private/addon-backups/BavvbScan-pre-2.42). Copied 2026-12-23 with 2.41 (toc, Book.lua: items spent at merchants). Copied 2026-12-22 with 2.40 (toc, CraftSync.lua: posted items no longer read 0 on the other account; rollback = git tag checkpoint-pre-2.40 + data/private/addon-backups/BavvbScan-pre-2.40). Copied 2026-12-20 evening with 2.39 (toc, Book.lua: a craft never makes more than the game's most for the recipe, GetRecipeSchematic quantityMax kept in book.maxMade; older records over it corrected at login and on profession window open, madeSrc "capped", madeBags = the bag count; cause: a product posted in the same moment the craft finished counted twice, John's two Stormshroud Shoulders x2 at 18:00 and 18:09; the two ledger lines in F:\ForeverAuctionData\ledger\2026-12.jsonl corrected by hand the same way, backup 2026-12.jsonl.pre-made-fix-2026-12-20.bak there, since the ledger never replaces a record; rollback = git tag checkpoint-pre-2.39 + data/private/addon-backups/BavvbScan-pre-2.39). Copied 2026-12-20 with 2.38 (toc, CraftSync.lua, Model.lua, Window.lua: queue claims between the two accounts; Model.lua again: Queue cards price this queue's stock at the units it may use; CraftSync.lua, Model.lua, FavCore.lua again: planned buys, the second queue prices without the cheapest listings the first buys; Sales.lua, CraftSync.lua, Model.lua again: units bought since the scan (both accounts, purchase time from the won mail's expiry) come off the listings; rollback = git tag checkpoint-pre-queue-claims, live-folder copy in data/private/addon-backups/BavvbScan-pre-2.38). Copied 2026-12-19 with 2.37 (toc, CraftSync.lua: a character not in PARTNERS, e.g. Xria-Forever, greets nobody; it had whispered John-Johnson, on the same account, at every login). Copied 2026-12-21: BavvbBuffOrder 1.2 (toc, BavvbBuffOrder.lua: Buffs / Consumables tabs, Mail and Buy columns, Shopping list buys target - bags - mail; again with the columns in the order Bags, Mail, Buy, Target and more space between them, window 600 wide; rollback = git tag checkpoint-pre-border-1.2 + data/private/addon-backups/BavvbBuffOrder-pre-1.2) by hand. Copied 2026-12-17 evening: BavvbBuffOrder 1.1 (toc, BavvbBuffOrder.lua: Add item box) by hand. Copied 2026-12-17 with 2.36 (toc, Window.lua: what-if unit prices in the recipe panel; click a reagent's Each, the total and the Your cost / Profit cards follow in amber, Reset what-if). Copied 2026-12-15 late with 2.35 (toc, Model.lua: Queue max price never under the dearest unit the queued crafts buy). BavvbBuffOrder (2026-12-15, its own addon) is copied by tools/ellesmere-patch/apply.mjs, which also patches EllesmereUIAuraBuffReminders (Refresh, Collect, Icons .lua; originals data/private/ellesmere-patch/*.v10.1.6.orig); re-applied 2026-12-21 after EllesmereUI 10.2.2 (12-20) dropped it, originals *.v10.2.2.orig, BavvbBuffOrder copied again by the script; later fixes to BavvbBuffOrder.lua were copied by hand the same day. Copied 2026-12-15 with 2.34 (toc, Model.lua, Window.lua: Stock tab "Raw list" button, materials short of target at full amounts, no max prices; first put on the Queue tab by mistake, moved the same day). Favorites.lua edited by hand 2026-12-15: group "LW tier legs" (nine Leatherworking tier leg recipes; backup data/private/Favorites.before-tier-legs-2026-12-15.lua; the app overwrites it when favorites or settings change). Copied 2026-12-14 night with 2.33 (toc, Book.lua: own listings records). Copied 2026-12-14 evening with 2.32 (toc, FavCore.lua, Book.lua, Model.lua, Window.lua: craft by craft; Window.lua again: row hover without Held/Sold per day, market hover grouped into stock vs bought; Window.lua again: reagents as a bill, Each and Cost columns, Next craft total; Model.lua, Window.lua again: Make list shift-click = full amounts, Queue reagent "List all n"; Model.lua, Window.lua, Crafting.lua again: minimize, bottom-left grip, Craft next progress bar, Queue row hover = missing reagents, click a Queue row to craft it; Model.lua, Window.lua again: Queue row Details button, then the card shown inside the Queue tab). Copied 2026-12-14 (Window.lua: Stock tab "Max price" renamed "7-day avg", hover "Average 7-day price (most it buys at)"). Copied 2026-12-13 night (FavCore.lua: no Arcane Salvager multiplier on DE values; the app no longer writes deMult). Copied 2026-12-13 again (Window.lua: Queue crafts count is a box to type into). Copied 2026-12-13 again (FavCore.lua, Window.lua: Stock tab price chart for the selected material; ApiPrices.lua gets hist from the 17:55 sync on, collector/addonPrices.mjs). Copied 2026-12-13 again (Window.lua: Crafts "N held" and the Stock tab materials Held green when the stock target is met). Copied 2026-12-13 again (Model.lua: Queue uses bag units first, then stock elsewhere only where paid at most today). Copied 2026-12-13 again (Window.lua: Queue counts redrawn once more 1.2 s after a bag change). Copied 2026-12-13 again (Model.lua: Auctionator list in the Queue's order). Copied 2026-12-13 again (Model.lua, FavCore.lua: Keep % and max prices with inventory). Copied 2026-12-13 again (Model.lua, Window.lua: Crafts inline Add, queued averages). Copied 2026-12-13 again (Model.lua, Window.lua: Queue recipe rows on the inventory basis). Copied 2026-12-13 with 2.31 (toc lists Crafting.lua in place of CraftPanel.lua; Window.lua, BavvbScan.lua: /bsf opens BSF; CraftSync.lua, PriceSource.lua: comments; CraftPanel.lua deleted from the WoW folder). Copied 2026-12-13 with 2.30 (toc lists Window.lua, new; fonts/ new; Model.lua: craftRows; CraftPanel.lua: no docking while /bsf new; CraftSync.lua: BavvbScanSyncOnline; BavvbScan.lua: /bsf new, /bsf old). Copied 2026-12-12 with 2.29 (toc lists Model.lua, new; CraftPanel.lua: calculations moved to Model.lua, nothing on screen changes). Copied 2026-12-12 with 2.28 (toc, CraftPanel.lua: Rune Thread on the AH list at most 50s). Copied 2026-12-12 with 2.27 (toc, Book.lua, CraftPanel.lua: Shopping from your stock, Get column). Copied 2026-12-12 with 2.26 (toc, CraftPanel.lua, Book.lua, Sales.lua: Crafts profit at the cheaper of stock or buying). Copied 2026-12-12 with 2.25 (toc, Book.lua: paid cost cheapest first; collector/paidCosts.mjs runs from the repo). Copied 2026-12-12 with 2.24 (toc, Sales.lua, Book.lua, CraftSync.lua: won mails in the mailbox priced at what was paid). Copied 2026-12-12 with 2.23 (toc, CraftPanel.lua: cost with your stock at what you paid). Copied 2026-12-12 with 2.22 (toc, CraftPanel.lua: Stock on/off switch for Make list). Copied 2026-12-12 with 2.21 (toc, CraftPanel.lua: "(held/target)" after crafted names). Copied 2026-12-12 with 2.20 (toc, FavCore.lua, CraftSync.lua, CraftPanel.lua: covers, held value, to fill; FavCore.lua and CraftPanel.lua again: list quantities under the cap). Copied 2026-12-12 with 2.19 (toc, FavCore.lua, CraftSync.lua, CraftPanel.lua: Stock; CraftPanel.lua again with Stock as its own tab). Copied 2026-12-12 with 2.18 (toc, CraftPanel.lua: 680 px wide, not clamped when docked). Copied 2026-12-12 with 2.17 (toc, CraftPanel.lua: 7-day cost % after the Crafts names). Copied 2026-12-12 with 2.16 (toc, FavCore.lua, CraftPanel.lua: % return margin, per-recipe Keep). Copied 2026-12-12 with 2.15 (toc, FavCore.lua, CraftPanel.lua: outlier cut and queue at depth; ApiPrices.lua rewritten by hand with the ladder table). Copied 2026-12-12 (Book.lua: market-priced items, Death Lotus; PaidCosts.lua/SharedCrafts.lua rewritten by hand). Copied 2026-12-12 with 2.14 (toc, PriceSource.lua, CraftPanel.lua: BSPaid; TSM patch re-applied with BSPaid). Copied 2026-12-12 with 2.13 (toc, CraftSync.lua, PriceSource.lua, CraftPanel.lua, Book.lua, Sales.lua: the common pool); again several times that night with the fixes above, last CraftSync.lua and PriceSource.lua at 00:3x). Copied 2026-12-11 late (PriceSource.lua: the login check for the TSM patch compared lower-case keys with TSM's "BSNow", so it warned at every login; now ignores case). Copied 2026-12-11 night with 2.12 (toc lists CraftSync.lua, new; Book.lua, PriceSource.lua, BavvbScan.lua: /bsf sync). Copied 2026-12-11 night with 2.11 (toc lists PaidCosts.lua, Book.lua, CraftPanel.lua, PriceSource.lua: BSCost = paid cost, BSCostNow; first PaidCosts.lua and SharedCrafts.lua with pc written by hand; TSM patch re-applied with BSCostNow). Copied 2026-12-11 with 2.10 (toc, FavCore.lua, CraftPanel.lua: 7-day crafting cost in the recipe hover; ApiPrices.lua rewritten with the hourly table). Copied 2026-12-08 with 2.9 (RecipeCheck.lua: auto-update, CraftPanel.lua: cache key, toc). Copied 2026-12-08 with 2.8 (RecipeCheck.lua new, toc, BavvbScan.lua: /bsf mismatches, CraftPanel.lua: subtitle marker). Copied 2026-12-07 with 2.7 (toc lists SharedCrafts.lua, Book.lua, PriceSource.lua: BSCost uses both accounts' crafts; first SharedCrafts.lua written by hand, 488 crafts). Copied 2026-12-06 evening with 2.6 (toc, Book.lua, PriceSource.lua, CraftPanel.lua: BSCost; TSM patch re-applied). Copied 2026-12-06 late (CraftPanel.lua: batch notice 96% x 94% of the screen, bigger text and button). Copied 2026-12-06 (CraftPanel.lua: item tooltip above the mouse, breakdown below; again with the tooltips as one measured column and "(n)" stock after product names from TSM_API.GetPlayerTotals; again with stock counts cached, one Profit line, and /bsf tips (BavvbScan.lua too) switching the item tooltip, default off; again with compact mode; again with compact moving the profession window off screen instead of shrinking it, and /bsf draggable when compact). Copied 2026-12-05 late with 2.5 (Book.lua + toc: units made survive mid-batch posts, = 4f88c47). Copied 2026-12-05 with 2.4 (Book.lua new, BavvbScan.lua, toc: crafting book). Copied 2026-12-05 with 2.3 (PriceSource.lua new, BavvbScan.lua, toc: prices for TSM). Copied 2026-12-05 (FavCore.lua + CraftPanel.lua: Craft next makes crafted reagents first, Crafted reagents make/buy switch, held crafted reagents on the list; CraftPanel.lua again with the batch notice). Copied 2026-12-04 night (FavCore.lua + CraftPanel.lua: spike marker; CraftPanel.lua again after the sold/day tooltip revert, = 8254bac; ApiPrices.lua rewritten by hand with the week table), Copied 2026-12-04 (CraftPanel.lua: crafting time lines), with 2.2 (Gossip.lua new, BavvbScan.lua, toc) and (VendorBuy.lua + CraftPanel.lua: Buy for queue re-checks after opening and on queue changes); earlier 2026-12-04 (CraftPanel.lua: Crafts right margin 92 -> 104 so the Add box no longer clips TSM). Copied 2026-12-03 with 2.1 (toc, CraftPanel.lua, new VendorBuy.lua; CraftPanel.lua again in the evening, = 7f1a318, and late evening, = f495b53; again for the whole-queue Total expected cost) and 2.0 (crafting window: toc, BavvbScan.lua, FavCore.lua, MailStock.lua, CraftPanel.lua; Favorites.lua written by hand); 2026-11-26 (FavPanel.lua: listing price on rows; later FavCore.lua + FavPanel.lua: exit per row with click switch); 2026-11-24 with 1.5 (margin, max prices, exit switch, /bsf: FavCore, FavPanel, BavvbScan.lua, toc; plus the Session line in FavCore/FavPanel, committed 2026-11-25) and 1.4 (shopping list: FavCore.lua, FavPanel.lua, toc); 2026-11-23 with 1.3 (favorites panel: FavCore.lua, FavPanel.lua, toc lists the two generated files); 2026-11-11 with the scan panel; 2026-11-14 with Sales.lua (1.1), 2026-11-15 with 1.2 (matching fixes), last copy 2026-11-16 (every character records, short chat line). A fengari harness for Sales.lua (mock mailbox, gold, bags; 156 checks; rebuilt 2026-11-15
  as 10 matching scenarios / 31 checks on BavvbScanSalesCore with a CreateFrame stub) lived in the scratchpad and is
  gone; rebuild it the same way before changing Sales.lua. To check the page on Josh's real files without a browser:
  a throwaway script in app/src/trades running readMailLog + mergeLogs + plan via `npx vite-node` (delete after). `.gitignore` ignores `*.lua` (SavedVariables copies) with an
  exception `!addon/**/*.lua`. Addon logic tests: a fengari harness with a simulated AH (11 scenarios: scans, failures, combat, the panel's states,
  the demo) lived in the session scratchpad and is gone; rebuild it (npm fengari, mock C_AuctionHouse/C_Timer/frames) if the addon changes.
- Auctioneer history (removed 2026-11-10; its reader stays for old scans): its Forever build needed local patches to
  CoreScan.lua for the scan timeout (gone with the uninstall); scans took ~4 min because of Auctioneer's own storing;
  `/reload` cleared its 15-minute guard; tooltip errors in `!Swatter.lua` were harmless noise.

