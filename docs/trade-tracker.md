# Trade tracker (retired 2026-11-16)

Moved out of CLAUDE.md on 2026-12-03 to keep it under the size limit. One-line pointer stays in CLAUDE.md.

A small separate page on the same site: `app/trades.html` -> https://jckim014.github.io/wow-forever-tool/trades.html
(second Vite entry in `vite.config.ts`; code in `app/src/trades/`, classes `t-*`, own stylesheet; shares no data with
the shuffle app). Josh wanted it **extremely simple** ("you are overengineering this"): he types every figure; no
market prices, predictions or TSM links. Purpose: how much gold is in the arbitrage and whether it profits.
- Records (model.ts, tested with the agreed example): starting gold per faction (editable); three kinds of entry,
  each with faction, item (matched by name, ignoring case/extra spaces), qty, total gold and an editable time:
  purchase (gold spent), transfer (from a faction; price = the Blackwater listing; sending side gets price - 15%, the
  other pays price), sale (gold received in the mailbox; one entry can
  lump many AH sales). Adjustments (faction, +/- amount, required note; amber in the history, never trading profit).
  **No batches** (Josh, 2026-11-14: matching scattered sales to overlapping purchases was unwieldy; the batch version
  4a2c5ab is read as version 1 and converted). Inventory: one stock pool per item and faction with a running average
  cost, entries applied in time order: purchase adds units + gold; transfer moves units with their share of cost;
  sale takes units out at the average (its profit is shown). Taking more than a pool holds is allowed, flagged
  amber, extra units cost nothing. Purchase and transfer keep the original UI (Josh, 2026-11-14: they won't change and
  it's convenient): Purchase dialog has no time field; each purchase shows as a card under "Waiting for transfer" (total and price each) with
  "Transfer to Horde/Alliance" (quantity, defaulting to the units left, and price; the transfer stores `purchase` =
  its id. Josh, 2026-11-14: a smaller quantity keeps the rest on the card ("12 of 20 units left to transfer"), so a
  purchase can move in several parts; transfers follow the purchase's item and faction, and its quantity only when a
  single transfer moved all of it; Undo in the history puts its units back on the card). Transfer prices are typed
  per unit in both dialogs (stored as the total = per unit x qty; an untouched edit keeps the exact old total). A card also drops out
  once its faction holds none of the item. Sales (and a free Transfer from the item table) use the item dialog with
  the time field. Page: Items in stock table (holdings per faction with cost each, tied up, sold,
  received, profit; Buy / Transfer / Sell buttons prefill; Edit opens the item's panel for typos (Josh, 2026-11-14):
  rename on every entry (a name matching another item merges them), its entries with Edit/Delete, and Delete item
  with all its entries (the confirm shows each balance's change)), Sold out (collapsed), History (every entry editable).
  Both item tables show Avg buy (gold spent on all purchases / units bought, Blackwater's cut not included) and Avg sell
  (received as recorded, i.e. after the AH cut, / units sold; Josh, 2026-11-14: "show as is"), for restock prices.
- **Sales from the mailbox** (Josh, 2026-11-14: typing scattered small sales was tedious; he doesn't trust TSM's
  records for this). BavvbScan 1.1 `addon/BavvbScan/Sales.lua` records each auction sale when its gold reaches the
  character: it watches the inbox (any opener: by hand, Open All, TSM's mailbox), queues mails whose money leaves, and
  matches each gold rise (PLAYER_MONEY) to a set of queued mails summing to exactly that amount; a mail that comes back
  cancels its wait, so ghost mails / double clicks never count twice. Saved in `BavvbScanDB.sales` (format
  `bavvbsales` v1): records (item, count, price, deposit, cut, money, received = money - deposit = sale - AH cut (Josh
  chose this over the full mail gold; past typed entries used the full mail gold), status ok / nogold = mail left but no
  gold came, src invoice / subject) and one visit line per mailbox opening (goldIn, sales, deposits, other mail money,
  unexplained gold, missing). Mailbox open/close from PLAYER_INTERACTION_MANAGER_FRAME_SHOW/_HIDE (type MailInfo),
  as TSM reads them; MAIL_CLOSED only as a fallback (confirmed from the event log 2026-11-14: this client never sends
  MAIL_CLOSED, so the first version only saved visits on /reload). The chat report comes the moment the
  mailbox closes (Josh asked); the visit stays open 10 s more for late gold and the report is corrected only if that
  changes it. First real visits 2026-11-14: 4 sales on Xria (Horde), gold check OK.
  **Purchases** (Josh, 2026-11-14): "Auction won" mails (invoice "buyer": 4th value = total paid, 5th = quantity,
  checked by screenshot; 100 Pristine Leather came as one mail with 5 attachments of 20). Gold left at the AH, so the
  check is items: when a won mail leaves the inbox, that item's units that left the inbox and the bag rises
  (BAG_UPDATE_DELAYED, C_Item.GetItemCount) must cover its quantity; units from other mails of the same item count
  first. Records kind "buy" (price = total paid, itemID, status ok / noitem); visits buys / spent / buyMissing.
  **Won mails emptied over several visits** (Josh, 2026-11-14: he often has room for half a big purchase, mails it
  off, comes back for the rest): the check is per won mail (units taken out of it that reached the bags, other mails'
  units of the item first); each visit records the part that arrived at its share of the price (record count = units
  of the part, price = paid for them, plus mailCount / mailPrice), and `sales.wonCarry` remembers what is recorded of
  each mail still in the inbox ({sig, expiry, units, price, t}; expiry = now + daysLeft, fixed per mail; dropped after
  35 days). When the mail is gone the last part takes the rest of the price; units that never arrived are a noitem
  record. Matching a listing to a known mail: same sig, expiry within 300 s, units only go down, unchanged first, then
  closest expiry; a saved entry goes to the mail whose remaining + recorded = its quantity, and an untouched mail never
  takes one (identical mails bought seconds apart are interchangeable). A mail half-emptied before this version (no
  saved entry) ends with a noitem part for the earlier units (Add as purchase). Tracker: Purchases table under Sales; ticked when the
  tracker already knows the item, new items unticked; added as purchase entries (cards under Waiting for transfer).
  **Automatic chain with roles** (Josh, 2026-11-14; replaced the ticking): Josh's characters and strict roles:
  Alliance = Xfaction Bavvb (trader: buys/sells on the Alliance AH) + Jeder Hillmont (transfer: Blackwater), account
  THOROCKTHEBOLD; Horde = Xria Two (trader) + Horde Xria (transfer), account 1120039#2. Goods move between a faction's
  own characters by mail (ignored: same faction stock). **Short names collide**: UnitName is only the first word, and
  account 1120039#2 has Xria Two (Horde trader), Xria Forever (Alliance, not trading) and Xria Blacksmith, all "Xria"
  (character folders in WTF/Account/<acct>/91/ are "First-Last"). Since 2026-11-14 records and visits carry `guid`
  (UnitGUID) and `full` (UnitFullName's second word when it isn't the realm; unconfirmed what Forever returns).
  Roles (`doc.mail.roles`, trader / transfer / none) are keyed by GUID; older records without one count as the only
  GUID of that short name and faction, else as "name|faction" (`whoFinder`); a role set on "name|faction" carries over
  to that character's GUID while it's the only one. The old name-only roles / `chars` list count only for a name that
  is one character in the log (so "Xria" asked again; Xfaction stayed a trader). Checked on Josh's real files. `plan()` in mailSales.ts applies by itself (in
  MailPanel's effect, which saves whenever `plan().changed`): trader purchases -> one purchase card per item, faction
  and visit; **a transfer char's Blackwater won mail alone -> a transfer at once** (Josh, 2026-11-14: the seller's
  Blackwater gold arrives an hour+ later and he leaves it in the mailbox; with strict roles such a purchase is always a
  transfer), from the other faction at the price paid, applied to the oldest waiting cards (split across cards, rest
  free); the selling side's Blackwater sale, whenever collected, is matched to it (same item, quantity, price; mail
  becomes [won, sold]) and its cut checked at 15% +-1% (wrong cut -> Needs a look, transfer kept). A Blackwater sale
  with no such transfer waits ("Blackwater listings sold, no transfer yet": a stranger bought it -> Add as sale).
  Trader sales -> one sale per item, faction and visit while the faction holds the units; amber records, sales beyond
  stock or of unknown items -> "Needs a look" (Add / Dismiss). Known trade-off: a transfer char buying a stranger's
  Blackwater item counts as a transfer (delete it). Jeder's first Blackwater sale (2026-11-14) was collected with the
  addon off: recorded by hand; Dismiss its won-mail half if it shows. `sales.events` keeps the last 120 mailbox events for diagnosis. Never stores buyer/sender names. Forever's GetInboxInvoiceInfo (checked by screenshot
  2026-11-14): type, item, buyer, sale price, count, deposit, cut, 0, 0, 0, count, false; mail money = sale + deposit -
  cut. **Every character records** since 2026-11-16 (mail ledger, see Collector); from 2026-11-14 to 11-16 only the six
  trading characters did (`TRADERS` in Sales.lua, now removed: Xfaction Bavvb Player-6925-03AADB1A, Jeder
  Player-6925-037750ED, Horde Xria Player-6921-0306E8F7, Xria Two Player-6921-0308022D, Xfaction Two
  Player-6921-03DDDF8A (Alliance, account 1120039#2), Xfaction Horde Player-6925-03DF8156 (Horde, THOROCKTHEBOLD)).
  `/bscan mail off|on` still switches a character (BavvbScanDB.mailChars, by GUID). The trades page keeps the six as
  roles (`KNOWN_ROLES` in mailSales.ts, plus "Xfaction|Alliance"); other characters now show "Choose…" there (Josh
  no longer uses the page; it stays live, untouched). Sale records also carry `mailDaysLeft` (sale mails last 30 days:
  sale time ~ t - (30 - mailDaysLeft) days). Chat line since 2026-11-16 is short ("N sales (g), M purchases (g)
  recorded"; no checks or waiting notes; `/bscan sales` flags records whose gold/items weren't seen). Chat line after each visit (a popup with a Reload button was dropped 2026-11-14 at
  Josh's request: logging off writes SavedVariables too, so his routine is just to log off; the risk is a crash,
  which loses that session's records since the mails are gone); `/bscan sales`. Tested in a fengari harness (192 checks incl. the popup, purchases, partial won mails, GUIDs, the 60-day limit and per-character switch; scratchpad, gone).
  **Matching fixes (BavvbScan 1.2, 2026-11-15)** after two bad visits that morning: (1) 58 sale mails emptied in 6 s on
  Xfaction, none matched (the gold came in lumps over more than the 12-mail combination window, and unmatched mails at
  the queue's front blocked every later rise): now a single exact match searches every waiting mail, a rise equal to
  all waiting mails takes them all, and whenever the unmatched gold equals the waiting mails to the copper they are all
  paid. (2) 4 sale mails on Xria Two counted twice (first read before the subject loaded: sig "nil|money", kind other;
  the gold went to that copy): a mail without sale details "leaving" in the same read as a same-money mail arriving is
  the same mail. Events kept: 1000 (was 120). Checked in a fengari harness (10 scenarios, 31 checks; the old code fails
  15 of them; scratchpad). Trades page: a visit whose unmatched gold covers its "no gold" sale mails shows "Gold
  arrived: add N sales" (`markPaid`, `doc.mail.paid` = visit ids; those records then go through the normal sale path,
  per item and in stock).
  Tracker side (`mailSales.ts` tested, `mailLink.ts`, `MailPanel.tsx`): File > Link BavvbScan.lua (mailbox sales), one
  or more files (Josh has two accounts, 1120039#2 and THOROCKTHEBOLD), read on open and Refresh. Josh ticks his
  trading characters once (`doc.mail.chars`); suggestions grouped per item and faction, ticked in time order while the
  tracker holds the units on that faction (nogold and untracked items unticked); Add makes one sale per item+faction
  (`mail`: record ids), added or dismissed ids go in `doc.mail.handled` and never return. Visit checks show ✓ or amber.
- **Gold sent** (Josh, 2026-11-14): gold moved between the factions with a junk item, `GOLD_ITEM` = Skinning Knife
  (model.ts; Josh's choice, used for nothing else). The receiving side's transfer char lists it on Blackwater at the
  amount to send, the other side's transfer char buys it. Stored apart from the item entries (`doc.gold`: id, at, to,
  price, mail): the payer -price, `to` +price - 15%; the 15% counts against trading profit (`totals().goldLoss`,
  history days); no item, no stock. From the mailbox: a transfer char's Blackwater won mail of the knife -> gold sent at
  once; the listing side's Blackwater sale of it is matched later (same price and count, cut checked); one with no
  match waits like other Blackwater sales (a stranger bought it). Toolbar "Send gold" types one by hand; history rows
  "Gold sent" with Edit/Delete. Forever Market's Faction profit assumes these sends refill each trade's Blackwater cut.
- Figures: balances per faction and total gold = liquid gold only; tied up = cost of units held (not in the total;
  Josh confirmed); trading profit = received - cost of units sold - transfer loss, per item and overall (= total +
  tied up - starting gold - adjustments, tested).
- Storage like the shuffle app's edits but separate keys: file picked once (File > Create/Open trades file;
  Josh's file `data/private/trades.json`), IndexedDB key `tradesFile`; browser copy in IndexedDB `tradesCopy` (since
  2026-11-14; was localStorage `wow-forever-shuffle:trades:v1`, ~5 MB per site shared with the shuffle app, read once
  and removed after the first IndexedDB write; localStorage only if IndexedDB fails); newer savedAt wins; format
  `forever-trades` v2 (v1 read and converted). File > Download a copy.
- **Growth and speed** (measured 2026-11-14: 87 entries on day one, 19 KB; a simulated year at 90 entries/day =
  33k entries, ~5 MB): totals/ledger ~17 ms, mailbox plan ~27 ms, history ~9 ms. The waiting-cards calculation was
  quadratic (1.4 s a year in) and now goes through `movedFromCards` in one pass. The addon keeps 60 days of records
  and visits (KEEP_DAYS, pruned on save and at logout); the page ignores records older than 70 days (IGNORE_DAYS) and
  drops handled ids older than 75 (FORGET_DAYS; the time is in the id). So Josh must open the page at least every
  ~2 months; raw per-mail detail older than 60 days is gone by design (Josh: fine, no archive).
- **History grouped by day** (Josh, 2026-11-14: "just a huge long list"): today open, older days one line (entries,
  each faction's gold change, trading profit = sales' profit - Blackwater cut on that day's transfers;
  `historyDays` in model.ts, local days), click to open; a search box filters by item (or adjustment note) across
  all days, matching days open. Only open days draw rows.

