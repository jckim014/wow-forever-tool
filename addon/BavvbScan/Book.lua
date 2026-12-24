-- BavvbScan crafting book (Josh, 2026-12-05): records what the mail ledger can't see, so the PC can follow every
-- product from herbs to sale (cost first-in first-out per item and faction, Forever Market). Only watches; never acts.
--   craft   a finished craft: recipe, product, units made, reagents used (UNIT_SPELLCAST_SUCCEEDED for a recipe in
--           Favorites.lua; reagents from the recipe, x1 per craft). made = the product units that reached the bags
--           (madeSrc "bags"), else the recipe's amount (madeSrc "recipe": nothing arrived in time, e.g. bags moved);
--           never more than the game's most for the recipe (2.39: madeSrc "capped", madeBags = what the bags said).
--           cost = what the craft's reagents were paid (2.11, Josh 2026-12-11: BSCost is his purchase cost): each
--           reagent from its oldest lots held (PaidCosts.lua, written by the PC from the ledger, plus this account's
--           own purchases and crafts since; Core.paidCost), units with no record at the price /bsf shows today;
--           costNow = what one craft cost at today's prices, as /bsf showed it (the recipe's cheapest path at this
--           character's prices, with the window's make/buy switch; BSCost until 2.10, now BSCostNow); paid = true
--           (2.11+; older records have only cost = the market figure). Either is none when a reagent had no price.
--   post    an auction posted (C_AuctionHouse.PostCommodity / PostItem, whoever calls them: Blizzard's UI, TSM,
--           Auctionator): itemID, item (name), count, unit price, duration, deposit = the game's own deposit calculation for that
--           post. status "ok" once AUCTION_HOUSE_AUCTION_CREATED came, "unconfirmed" when it didn't within 30 s (a post
--           the server may have refused: no deposit then). Deposits come back with a sale (the ledger's sale records),
--           so lost deposits = posted - returned.
--   vendor  a merchant purchase (BuyMerchantItem, by hand or Buy for queue): itemID, item (name), count = units that reached the bags,
--           price = count x the merchant's price per unit.
--   spent   (2.41, Josh 2026-12-23: 16 Malleable Essences paid for two patterns had no record) items handed to a merchant
--           as the price of something: itemID, item, count = units that left the bags, on / onName = what was bought.
--           Only takes the units out of the stock; their cost goes to no product.
--   listed  (2.33, Josh 2026-12-14: how long his goods are on the AH, for stock targets by sales while listed) this
--           character's active auctions while the AH is open: items = "itemID:units,..." (sorted; "" = nothing listed),
--           from C_AuctionHouse.GetOwnedAuctionInfo after the game's owned-auctions update (asked for when the AH
--           opens). A new record when the list changes, at most one per LISTED_GAP seconds (the last change is written
--           when the gap ends), and one at least every LISTED_GAP while it stays the same and the AH is open.
-- Saved: BavvbScanDB.book = { format = "bavvbbook", version = 1, next, records = { ... } }; every record has id, kind,
-- t (Unix s), char, full, guid, realm, faction. Kept KEEP_DAYS like the mail log; the hourly sync copies them into the
-- ledger (collector/ledger.mjs). Recorded on every character with BavvbScan enabled.

local KEEP_DAYS = 60
local LISTED_GAP = 120 -- seconds between two "listed" records
local CONFIRM_WAIT = 30 -- seconds a post waits for the game's "auction created"
local BAG_WAIT = 5      -- seconds a craft or purchase waits for its items to reach the bags

local Core = {}
BavvbScanBookCore = Core

-- Shares the product units that arrived (`delta`) among the crafts waiting for them: all to one craft, else evenly.
-- Returns the units per craft, or nil when nothing arrived (the crafts keep the recipe's amount). Under 1 a craft is
-- impossible (every recipe makes at least 1): units of the product left the bags meanwhile (2026-12-05: elixirs posted
-- mid-batch gave 0.1 each), so nil too.
function Core.share(delta, n)
  if not delta or delta <= 0 or n <= 0 then return nil end
  local each = delta / n
  if each < 1 then return nil end
  return each
end

-- 2.39 (Josh, 2026-12-20: two Stormshroud Shoulders crafts saved as x2, so BSCost showed half the cost): a craft never
-- makes more than the recipe's most (the game's own recipe data, GetRecipeSchematic quantityMax). A product posted in
-- the same moment a craft finished was counted twice by the bag count. `maxOf(recipe, product)` gives the most or nil.
-- Corrects the craft records over it in place (made = the most, madeBags = what the bags said, madeSrc = "capped") and
-- returns the corrected records.
function Core.capMade(records, maxOf)
  local fixed = {}
  for _, r in ipairs(records or {}) do
    if r.kind == "craft" and r.recipe and (r.made or 0) > 0 then
      local most = maxOf(r.recipe, r.product)
      if most and most > 0 and r.made > most + 1e-9 then
        r.madeBags, r.made, r.madeSrc = r.made, most, "capped"
        fixed[#fixed + 1] = r
      end
    end
  end
  return fixed
end

-- What the units of `id` held now cost to craft (BSCost; Josh, 2026-12-06: a floor near breakeven for the batch he
-- is selling). The newest crafts of the item on `faction` are taken as the units still held (older ones sold first),
-- until `held` units are covered; each unit at its craft's cost / units made. Units no craft accounts for, or from a
-- craft with no cost (unpriced, or crafted before costs were recorded), count at `nowEach` (today's cost to craft one).
-- Returns the average per unit, or nil when nothing is priced. With nothing held: `nowEach`.
-- `field` = the record's cost to use: "cost" (paid, BSCost; the default) or "costNow" (market at craft time, BSCostNow).
function Core.heldCost(records, id, faction, held, nowEach, field)
  field = field or "cost"
  if not held or held <= 0 then return nowEach end
  local left, sum, priced = held, 0, 0
  for i = #records, 1, -1 do
    local r = records[i]
    if left <= 0 then break end
    if r.kind == "craft" and r.product == id and r.faction == faction and (r.made or 0) > 0 then
      local take = math.min(left, r.made)
      local c = r[field]
      if c then sum = sum + take * c / r.made; priced = priced + take end
      left = left - take
    end
  end
  local rest = held - priced
  if rest > 0 then
    if nowEach then sum = sum + rest * nowEach; priced = held end
  end
  if priced <= 0 then return nil end
  return sum / priced
end

-- This account's book plus the crafts of every account in SharedCrafts.lua (Josh, 2026-12-07: he crafts on one account
-- and posts from the other, so BSCost there needs the first account's crafts). The PC writes that file (collector/
-- sharedCrafts.mjs) from every account's saved book; it includes this account's own records, possibly older copies,
-- so a record is known by character GUID + record id and this account's own copy wins, except for the paid cost: the
-- PC's (pc, from both accounts' ledgers, 2026-12-11) replaces the one worked out in game. Each record comes back with
-- cost = paid (nil when not known: an old record the PC hasn't priced) and costNow = market at craft time. `remote` =
-- crafts the other account's client whispered (CraftSync.lua, same fields as the file's), used where neither has
-- the record. Returns the craft records oldest first (as heldCost expects).
function Core.mergeCrafts(own, shared, remote)
  local out, byKey = {}, {}
  local function key(g, i) return tostring(g) .. "|" .. tostring(i) end
  for _, s in ipairs(shared or {}) do byKey[key(s.g, s.i)] = s end
  local seen = {}
  for _, r in ipairs(own or {}) do
    if r.kind == "craft" then
      local k = key(r.guid, r.id)
      local s = byKey[k]
      local paid = r.paid and r.cost or nil
      if s and s.pc then paid = s.pc end
      out[#out + 1] = { kind = "craft", guid = r.guid, id = r.id, t = r.t, product = r.product, made = r.made, faction = r.faction,
        cost = paid, costNow = r.paid and r.costNow or (not r.paid and r.cost) or nil }
      seen[k] = true
    end
  end
  for _, s in ipairs(shared or {}) do
    local k = key(s.g, s.i)
    if not seen[k] then
      seen[k] = true
      out[#out + 1] = { kind = "craft", guid = s.g, id = s.i, t = s.t, product = s.p, made = s.m, cost = s.pc, costNow = s.c, faction = s.f }
    end
  end
  for _, s in ipairs(remote or {}) do
    local k = key(s.g, s.i)
    if not seen[k] then
      seen[k] = true
      out[#out + 1] = { kind = "craft", guid = s.g, id = s.i, t = s.t, product = s.p, made = s.m, cost = s.pc, costNow = s.c, faction = s.f }
    end
  end
  table.sort(out, function(a, b)
    if (a.t or 0) ~= (b.t or 0) then return (a.t or 0) < (b.t or 0) end
    if tostring(a.guid) ~= tostring(b.guid) then return tostring(a.guid) < tostring(b.guid) end
    return tostring(a.id) < tostring(b.id)
  end)
  return out
end

-- How many of the `held` units were paid at most `price` each (2.27: Shopping uses those from stock and buys instead of
-- using the dearer ones). Same picture as Core.paidCost: the cheapest `total - held` units are gone, the rest are held;
-- held units beyond every lot and lots with no record count as at `price` (so they are used). Pure (tested).
function Core.unitsAtOrBelow(lots, held, price)
  held = math.max(0, held or 0)
  local list, total = {}, 0
  for i, l in ipairs(lots or {}) do
    if (l.units or 0) > 0 then list[#list + 1] = { units = l.units, unit = l.unit, i = i }; total = total + l.units end
  end
  if held > total then list[#list + 1] = { units = held - total, i = #list + 1 }; total = held end
  local function key(l) return l.unit or price end
  table.sort(list, function(a, b)
    if key(a) ~= key(b) then return key(a) < key(b) end
    return a.i < b.i
  end)
  local skip, n = total - held, 0
  for _, l in ipairs(list) do
    local u = l.units
    local s = math.min(skip, u); skip = skip - s; u = u - s
    if u > 0 and key(l) <= price then n = n + u end
  end
  return n
end

-- What the `held` units cost you (2.30, the Queue's "Yours"): the units held (the cheapest `total - held` gone, as
-- Core.paidCost) that have a purchase record, as { units, cost }; units with no record are left out. Pure (tested).
function Core.heldPaid(lots, held, price)
  held = math.max(0, held or 0)
  local list, total = {}, 0
  for i, l in ipairs(lots or {}) do
    if (l.units or 0) > 0 then list[#list + 1] = { units = l.units, unit = l.unit, i = i }; total = total + l.units end
  end
  local function key(l) return l.unit or price or math.huge end
  table.sort(list, function(a, b)
    if key(a) ~= key(b) then return key(a) < key(b) end
    return a.i < b.i
  end)
  local skip, units, cost = math.max(0, total - held), 0, 0
  for _, l in ipairs(list) do
    local u = l.units
    local s = math.min(skip, u); skip = skip - s; u = u - s
    if u > 0 and l.unit then units = units + u; cost = cost + u * l.unit end
  end
  return { units = units, cost = cost }
end

-- The `held` units as { { units, unit } }, cheapest first (2.32, the craft-by-craft walk): the same picture as
-- Core.paidCost (the cheapest `total - held` units are gone); held units beyond every lot and lots with no record at
-- `price` (today's; nil = unpriced). Pure (tested).
function Core.heldLots(lots, held, price)
  held = math.max(0, held or 0)
  local list, total = {}, 0
  for i, l in ipairs(lots or {}) do
    if (l.units or 0) > 0 then list[#list + 1] = { units = l.units, unit = l.unit, i = i }; total = total + l.units end
  end
  if held > total then list[#list + 1] = { units = held - total, i = #list + 1 }; total = held end
  local function key(l) return l.unit or price or math.huge end
  table.sort(list, function(a, b)
    if key(a) ~= key(b) then return key(a) < key(b) end
    return a.i < b.i
  end)
  local skip, out = total - held, {}
  for _, l in ipairs(list) do
    local u = l.units
    local s = math.min(skip, u); skip = skip - s; u = u - s
    if u > 0 then out[#out + 1] = { units = u, unit = l.unit or price } end
  end
  return out
end

-- PaidCosts.lua's lots of one item ("units:each,units:,..." oldest first; no each = no record) -> { { units, unit } }.
function Core.parseLots(str)
  local out = {}
  for u, e in string.gmatch(str or "", "([%d%.]+):([%d%.]*)") do
    out[#out + 1] = { units = tonumber(u), unit = tonumber(e) }
  end
  return out
end

-- What `qty` units of an item cost when a craft uses them (Josh, 2026-12-11: his purchase cost), cheapest first
-- (Josh, 2026-12-12: /bsf chooses the cheaper of stock or buying, so a craft records the cheapest units; was first in,
-- first out). `lots` = every lot ({ units, unit }; unit nil = no record), oldest first; `held` = units held now (before
-- this craft). The units used since the lots were counted are taken as the cheapest (the PC's file is exact up to its
-- hourly write), the rest are held, and the craft takes the cheapest `qty` of those. Held units beyond every lot and
-- lots with no record rank and cost at `fallback` (today's price; none: ranked last); units needed beyond what is held
-- cost `fallback` too. Returns the copper for the `qty` units, or nil when a unit needs the fallback and there is none.
function Core.paidCost(lots, held, qty, fallback)
  if not qty or qty <= 0 then return 0 end
  held = math.max(0, held or 0)
  local list, total = {}, 0
  for i, l in ipairs(lots or {}) do
    if (l.units or 0) > 0 then list[#list + 1] = { units = l.units, unit = l.unit, i = i }; total = total + l.units end
  end
  if held > total then list[#list + 1] = { units = held - total, i = #list + 1 }; total = held end -- held beyond every lot
  local function key(l) return l.unit or fallback or math.huge end
  table.sort(list, function(a, b)
    if key(a) ~= key(b) then return key(a) < key(b) end
    return a.i < b.i
  end)
  local skip, take = total - held, qty -- the cheapest `skip` units are gone; the craft takes the next `take`
  local sum, missing = 0, 0
  for _, l in ipairs(list) do
    local u = l.units
    local s = math.min(skip, u); skip = skip - s; u = u - s
    local k = math.min(take, u); take = take - k
    if k > 0 then
      if l.unit then sum = sum + k * l.unit else missing = missing + k end
    end
    if take <= 1e-9 then break end
  end
  missing = missing + math.max(0, take) -- needs more than is held
  if missing > 1e-9 then
    if not fallback then return nil end
    sum = sum + missing * fallback
  end
  return sum
end

-- This account's acquisitions of `id` on `faction` newer than the PC's file (upTo[guid] = its newest buy, vendor
-- purchase or craft for that character), oldest first as lots: AH buys (mail log), vendor purchases and crafts (at
-- their paid cost; a craft with none is a lot with no record).
function Core.ownLots(book, sales, id, faction, upTo)
  local list = {}
  local function newer(r) return (r.t or 0) > ((upTo or {})[r.guid] or -1) end
  for _, r in ipairs(book or {}) do
    if r.faction == faction and newer(r) then
      if r.kind == "vendor" and r.itemID == id and (r.count or 0) > 0 then
        list[#list + 1] = { t = r.t, units = r.count, unit = r.price / r.count }
      elseif r.kind == "craft" and r.product == id and (r.made or 0) > 0 then
        list[#list + 1] = { t = r.t, units = r.made, unit = (r.paid and r.cost) and r.cost / r.made or nil }
      end
    end
  end
  for _, r in ipairs(sales or {}) do
    if r.kind == "buy" and r.status == "ok" and r.itemID == id and r.faction == faction and (r.count or 0) > 0 and newer(r) then
      list[#list + 1] = { t = r.t, units = r.count, unit = r.price / r.count }
    end
  end
  table.sort(list, function(a, b) return a.t < b.t end)
  return list
end

function Core.prune(book, now)
  local cut = now - KEEP_DAYS * 86400
  local out = {}
  for _, r in ipairs(book.records or {}) do if (r.t or 0) >= cut then out[#out + 1] = r end end
  book.records = out
end

local function db()
  BavvbScanDB = BavvbScanDB or {}
  local b = BavvbScanDB.book
  if type(b) ~= "table" or b.format ~= "bavvbbook" then
    b = { format = "bavvbbook", version = 1, next = 1, records = {} }
    BavvbScanDB.book = b
  end
  return b
end

local function fullName()
  local name, realm = UnitFullName and UnitFullName("player")
  if name and realm and realm ~= "" then return name .. "-" .. realm end
  return name or (UnitName and UnitName("player")) or "?"
end

-- adds a record with who / when; returns it (callers may still fill made from the bags)
local function add(r)
  local b = db()
  r.t = r.t or time()
  r.char = UnitName and UnitName("player") or "?"
  r.full, r.guid = fullName(), UnitGUID and UnitGUID("player")
  r.realm, r.faction = GetRealmName and GetRealmName() or "", UnitFactionGroup and UnitFactionGroup("player")
  r.id = "b-" .. r.char .. "-" .. r.t .. "-" .. b.next
  b.next = b.next + 1
  b.records[#b.records + 1] = r
  BavvbScanBookVersion = (BavvbScanBookVersion or 0) + 1
  return r
end

local function now() return GetTime and GetTime() or 0 end
local function nameOf(id)
  local ok, n = pcall(function() return (C_Item and C_Item.GetItemNameByID and C_Item.GetItemNameByID(id)) or (GetItemInfo and GetItemInfo(id)) end)
  return ok and n or nil
end
local function count(id)
  local n
  if C_Item and C_Item.GetItemCount then n = C_Item.GetItemCount(id) elseif GetItemCount then n = GetItemCount(id) end
  return n or 0
end

-- ---------- crafts ----------

local last = {}    -- product -> bag count when the first of its waiting crafts started
local waiting = {} -- product -> { records, at }

local function recipeOf(spellID)
  local fav = BavvbScanFavorites
  return fav and fav.recipes and fav.recipes[spellID]
end

-- Every lot of `id` on `faction`, oldest first: PaidCosts.lua's (the PC's ledger replay, matched to TSM's counts) plus
-- this account's own purchases and crafts since (Core.ownLots). For Core.paidCost.
-- Kept per item until a record, the sync, the PC's file or the mailbox's won mails change (2.26: /bsf asks for every
-- reagent of a profession's recipes at once; each call read every record). Callers must not change the list.
local lotsMemo, lotsKey = {}, nil
function BavvbScanLots(id, faction)
  local key = tostring(BavvbScanBookVersion) .. "|" .. tostring(BavvbScanSyncVersion) .. "|" .. tostring(BavvbScanPaidCosts)
    .. "|" .. tostring(BavvbScanDB and BavvbScanDB.wonPending)
  if key ~= lotsKey then lotsMemo, lotsKey = {}, key end
  local mk = tostring(id) .. "|" .. tostring(faction)
  if lotsMemo[mk] == nil then lotsMemo[mk] = BavvbScanLotsFresh(id, faction) end
  return lotsMemo[mk]
end
function BavvbScanLotsFresh(id, faction)
  local file = BavvbScanPaidCosts
  local lots = {}
  -- items counted at today's price whatever was paid (PaidCosts.lua `market`; Josh, 2026-12-12: Death Lotus): no lots
  if file and file.market and file.market[id] then return lots end
  if file and file.format == "bavvbpaid" and file.lots and file.lots[faction] then
    lots = Core.parseLots(file.lots[faction][id])
  end
  local book = BavvbScanDB and BavvbScanDB.book and BavvbScanDB.book.records
  local sales = BavvbScanDB and BavvbScanDB.sales and BavvbScanDB.sales.records
  -- the common pool: the other account's crafts and purchases received live (CraftSync.lua)
  if BavvbScanSyncRecords then
    local rb, rs = BavvbScanSyncRecords()
    local b2, s2 = {}, {}
    for _, r in ipairs(book or {}) do b2[#b2 + 1] = r end
    for _, r in ipairs(rb or {}) do b2[#b2 + 1] = r end
    for _, r in ipairs(sales or {}) do s2[#s2 + 1] = r end
    for _, r in ipairs(rs or {}) do s2[#s2 + 1] = r end
    book, sales = b2, s2
  end
  for _, l in ipairs(Core.ownLots(book, sales, id, faction, file and file.upTo)) do lots[#lots + 1] = l end
  -- 2.24: won mails still in a mailbox (this account's characters, Sales.lua; the other account's, CraftSync.lua), the
  -- newest units held: not purchase records yet, but what was paid is known
  local function add(str) for _, l in ipairs(Core.parseLots(str)) do lots[#lots + 1] = l end end
  for _, w in pairs((BavvbScanDB and BavvbScanDB.wonPending) or {}) do
    if w.f == faction and w.lots then add(w.lots[id]) end
  end
  if BavvbScanSyncPending then for _, str in ipairs(BavvbScanSyncPending(id, faction)) do add(str) end end
  return lots
end

-- Reagents held when a craft starts (TSM's totals, before the craft uses them), for its paid cost. In a batch TSM may
-- not have counted the last craft's reagents yet: a count above what the last craft left (within 30 s) is taken as
-- what it left, so each craft of a batch takes the next units.
local heldMemo = {}   -- reagent id -> { held, qty, at }
local heldStart = {}  -- spellID -> { [reagent id] = held }

local function heldNow(r)
  local out = {}
  for _, g in ipairs(r.reagents or {}) do
    local id = g[1]
    local h = BavvbScanHeld and BavvbScanHeld(id) or count(id)
    local m = heldMemo[id]
    if m and now() - m.at < 30 and h > m.held - m.qty then h = m.held - m.qty end
    out[id] = h
  end
  return out
end

local function craftStarted(spellID)
  local r = recipeOf(spellID)
  if r and r.product and not waiting[r.product] then last[r.product] = count(r.product) end
  if r then
    local ok, h = pcall(heldNow, r)
    heldStart[spellID] = ok and h or nil
  end
end

local function crafted(spellID)
  local r = recipeOf(spellID)
  if not r or not r.product then return end
  local reagents = {}
  for _, g in ipairs(r.reagents or {}) do reagents[#reagents + 1] = { g[1], g[2] } end
  local costNow, cost
  if BavvbScanCraftCost then
    local ok, c = pcall(BavvbScanCraftCost, spellID)
    if ok and type(c) == "number" then costNow = math.floor(c + 0.5) end
  end
  local held = heldStart[spellID]
  heldStart[spellID] = nil
  if not held then
    local ok, h = pcall(heldNow, r)
    held = ok and h or nil
  end
  if BavvbScanPaidCraftCost and held then
    local ok, c = pcall(BavvbScanPaidCraftCost, spellID, held)
    if ok and type(c) == "number" then cost = math.floor(c + 0.5) end
  end
  for _, g in ipairs(r.reagents or {}) do
    if held and held[g[1]] then heldMemo[g[1]] = { held = held[g[1]], qty = g[2], at = now() } end
  end
  local rec = add({ kind = "craft", recipe = spellID, name = r.name, profession = r.profession, product = r.product,
    made = r.made, madeSrc = "recipe", reagents = reagents, cost = cost, costNow = costNow, paid = true })
  if BavvbScanCostChanged then BavvbScanCostChanged() end
  local w = waiting[r.product] or { records = {} }
  w.records[#w.records + 1] = rec
  w.at = now()
  waiting[r.product] = w
  if last[r.product] == nil then last[r.product] = count(r.product) end -- no start seen: counted now (may miss this craft)
end

-- The most one craft of `recipe` makes, from the game (kept in BavvbScanDB.book.maxMade, so it is known at login and
-- when the game can't answer); nil when never read. Only a schematic for the same product counts.
local function maxMade(recipe, product)
  local b = db()
  b.maxMade = b.maxMade or {}
  if C_TradeSkillUI and C_TradeSkillUI.GetRecipeSchematic then
    local ok, s = pcall(C_TradeSkillUI.GetRecipeSchematic, recipe, false)
    if ok and type(s) == "table" and type(s.quantityMax) == "number" and s.quantityMax > 0
      and (not product or s.outputItemID == product) then
      local lo = (type(s.quantityMin) == "number" and s.quantityMin > 0) and s.quantityMin or 1
      b.maxMade[recipe] = math.max(lo, s.quantityMax)
    end
  end
  return b.maxMade[recipe]
end

-- Corrects saved crafts over the recipe's most (Core.capMade), tells the other account's client, says so in chat.
local function fixMade()
  local b = BavvbScanDB and BavvbScanDB.book
  if not b or not b.records then return end
  local fixed = Core.capMade(b.records, maxMade)
  if #fixed == 0 then return end
  BavvbScanBookVersion = (BavvbScanBookVersion or 0) + 1
  local names = {}
  for _, r in ipairs(fixed) do
    names[#names + 1] = (r.name or "?") .. " x" .. tostring(r.madeBags) .. " -> x" .. tostring(r.made)
    if BavvbScanCraftSettled then pcall(BavvbScanCraftSettled, r) end
  end
  print("|cffffd100BavvbScan|r: " .. #fixed .. (#fixed == 1 and " craft" or " crafts") .. " corrected to the recipe's amount: "
    .. table.concat(names, ", "))
  if BavvbScanCostChanged then BavvbScanCostChanged() end
end

local function settleCrafts(force)
  for product, w in pairs(waiting) do
    local cur = count(product)
    local each = Core.share(cur - (last[product] or cur), #w.records)
    local done
    if each then
      for _, rec in ipairs(w.records) do
        local most = rec.recipe and maxMade(rec.recipe, product)
        if most and each > most + 1e-9 then rec.made, rec.madeSrc, rec.madeBags = most, "capped", each
        else rec.made, rec.madeSrc = each, "bags" end
      end
      BavvbScanBookVersion = (BavvbScanBookVersion or 0) + 1
      waiting[product], last[product] = nil, nil
      done = true
    elseif force or now() - w.at > BAG_WAIT then
      waiting[product], last[product] = nil, nil -- nothing arrived: the recipe's amount stays
      done = true
    end
    -- units made are final: the other account's client gets the craft (CraftSync.lua)
    if done and BavvbScanCraftSettled then for _, rec in ipairs(w.records) do pcall(BavvbScanCraftSettled, rec) end end
  end
end

-- ---------- posts ----------

local posts = {} -- posted, waiting for "auction created"

local function posted(item, duration, quantity, unit, commodity)
  local id = C_Item and C_Item.GetItemID and select(2, pcall(C_Item.GetItemID, item)) or nil
  if type(id) ~= "number" then return end
  -- posting a product while its crafts wait for the bags: those units leave, so the crafts' starting count drops too
  if last[id] ~= nil then last[id] = last[id] - (quantity or 0) end
  local ok, dep
  if commodity then ok, dep = pcall(C_AuctionHouse.CalculateCommodityDeposit, id, duration, quantity)
  else ok, dep = pcall(C_AuctionHouse.CalculateItemDeposit, item, duration, quantity) end
  posts[#posts + 1] = { item = id, count = quantity, unit = unit, duration = duration, deposit = ok and dep or nil,
    t = time(), at = now() }
end

local function postRecord(p, status)
  add({ kind = "post", t = p.t, itemID = p.item, item = nameOf(p.item), count = p.count, unit = p.unit, duration = p.duration, deposit = p.deposit,
    status = status })
end

local function postCreated()
  local p = table.remove(posts, 1)
  if p then postRecord(p, "ok") end
end

local function settlePosts(force)
  while posts[1] and (force or now() - posts[1].at > CONFIRM_WAIT) do postRecord(table.remove(posts, 1), "unconfirmed") end
end

-- ---------- vendor purchases ----------

local buys = {} -- item -> { base, unit, at }
local spends = {} -- cost item -> { base = bag count before, at, list = { { n, on } } } oldest first

-- what a purchase costs in items (not currencies): remembered until those units have left the bags
local function spending(index, id, quantity, stack)
  if not (GetMerchantItemCostInfo and GetMerchantItemCostItem) then return end
  local times = math.max(1, math.ceil((quantity or 1) / math.max(1, stack or 1)))
  for i = 1, (GetMerchantItemCostInfo(index) or 0) do
    local _, value, link = GetMerchantItemCostItem(index, i)
    local cost = type(link) == "string" and tonumber(string.match(link, "item:(%d+)"))
    if cost and (value or 0) > 0 then
      local s = spends[cost]
      if not s then s = { base = count(cost), list = {} }; spends[cost] = s end
      s.at = now()
      s.list[#s.list + 1] = { n = value * times, on = id }
    end
  end
end

-- a purchase is recorded once its whole price has left the bags; one the merchant refused is forgotten
local function settleSpends(force)
  for id, s in pairs(spends) do
    while s.list[1] and s.base - count(id) >= s.list[1].n do
      local p = table.remove(s.list, 1)
      add({ kind = "spent", itemID = id, item = nameOf(id), count = p.n, on = p.on, onName = nameOf(p.on) })
      s.base = s.base - p.n
    end
    if not s.list[1] or force or now() - s.at > BAG_WAIT then spends[id] = nil end
  end
end

local function bought(index, quantity)
  local id = GetMerchantItemID and GetMerchantItemID(index)
  if not id then return end
  local price, stack, ext
  if C_MerchantFrame and C_MerchantFrame.GetItemInfo then
    local ok, info = pcall(C_MerchantFrame.GetItemInfo, index)
    if ok and type(info) == "table" then price, stack, ext = info.price, info.stackCount, info.hasExtendedCost end
  elseif GetMerchantItemInfo then
    local _, _, p, s, _, _, _, e = GetMerchantItemInfo(index)
    price, stack, ext = p, s, e
  end
  if ext then spending(index, id, quantity, stack) end
  if not price or price <= 0 or ext then return end -- tokens and the like: not a gold purchase
  local b = buys[id]
  if b then b.unit, b.at = price / math.max(1, stack or 1), now()
  else buys[id] = { base = count(id), unit = price / math.max(1, stack or 1), at = now() } end
end

local function settleBuys(force)
  for id, b in pairs(buys) do
    local got = count(id) - b.base
    if got > 0 then
      local rec = add({ kind = "vendor", itemID = id, item = nameOf(id), count = got, unit = b.unit, price = math.floor(got * b.unit + 0.5) })
      if BavvbScanPurchasesRecorded then pcall(BavvbScanPurchasesRecorded, { rec }) end -- the common pool (CraftSync.lua)
      b.base = count(id)
    end
    if force or now() - b.at > BAG_WAIT then buys[id] = nil end
  end
end

-- ---------- own listings (2.33) ----------

-- this character's active auctions: "itemID:units,..." sorted by item, or nil when the game can't say
function Core.listedString(auctions)
  local by = {}
  for _, a in ipairs(auctions or {}) do
    local id = a.itemKey and a.itemKey.itemID
    if id and (a.status == nil or a.status == 0) then by[id] = (by[id] or 0) + (a.quantity or 1) end -- 0 = active, 1 = sold
  end
  local ids = {}
  for id in pairs(by) do ids[#ids + 1] = id end
  table.sort(ids)
  local parts = {}
  for _, id in ipairs(ids) do parts[#parts + 1] = id .. ":" .. by[id] end
  return table.concat(parts, ",")
end
local function ownedAuctions()
  if not (C_AuctionHouse and C_AuctionHouse.GetNumOwnedAuctions and C_AuctionHouse.GetOwnedAuctionInfo) then return nil end
  local ok, n = pcall(C_AuctionHouse.GetNumOwnedAuctions)
  if not ok then return nil end
  local out = {}
  for i = 1, (n or 0) do
    local ok2, a = pcall(C_AuctionHouse.GetOwnedAuctionInfo, i)
    if ok2 and type(a) == "table" then out[#out + 1] = a end
  end
  return out
end
local listed = { last = nil, at = 0, pending = false, open = false }
local function noteListed()
  listed.pending = false
  if not listed.open then return end
  local a = ownedAuctions()
  if not a then return end
  local s = Core.listedString(a)
  local t = time()
  if s == listed.last and t - listed.at < LISTED_GAP then return end
  if t - listed.at < LISTED_GAP then -- changed too soon: write it when the gap ends
    listed.pending = true
    if C_Timer then C_Timer.After(LISTED_GAP - (t - listed.at) + 1, noteListed) end
    return
  end
  listed.last, listed.at = s, t
  add({ kind = "listed", items = s })
end
local function listedChanged()
  if listed.pending then return end
  listed.pending = true
  if C_Timer then C_Timer.After(2, noteListed) else noteListed() end -- a moment for a batch of posts to settle
end

-- ---------- wiring ----------

local f = CreateFrame("Frame")
f:SetScript("OnEvent", function(_, event, a, b, c)
  if event == "UNIT_SPELLCAST_START" then
    if a == "player" and type(c) == "number" then craftStarted(c) end
  elseif event == "UNIT_SPELLCAST_SUCCEEDED" then
    if a == "player" and type(c) == "number" then crafted(c) end
  elseif event == "BAG_UPDATE_DELAYED" then
    settleCrafts(false)
    settleBuys(false)
    settleSpends(false)
  elseif event == "AUCTION_HOUSE_AUCTION_CREATED" then
    postCreated()
  elseif event == "MERCHANT_CLOSED" then
    settleBuys(false)
    settleSpends(false)
  elseif event == "AUCTION_HOUSE_SHOW" then
    listed.open = true
    if C_AuctionHouse and C_AuctionHouse.QueryOwnedAuctions then pcall(C_AuctionHouse.QueryOwnedAuctions, {}) end
  elseif event == "AUCTION_HOUSE_CLOSED" then
    listed.open = false
  elseif event == "OWNED_AUCTIONS_UPDATED" then
    listedChanged()
  elseif event == "PLAYER_LOGIN" then
    if C_Timer then C_Timer.After(5, fixMade) else fixMade() end -- 2.39: crafts over the recipe's most
  elseif event == "TRADE_SKILL_SHOW" then
    if C_Timer then C_Timer.After(2, fixMade) end -- the game's recipe data is surely there now
  elseif event == "PLAYER_LOGOUT" then
    settleCrafts(true)
    settleBuys(true)
    settleSpends(true)
    settlePosts(true)
    if BavvbScanDB and BavvbScanDB.book then Core.prune(BavvbScanDB.book, time()) end
  end
end)
for _, e in ipairs({ "UNIT_SPELLCAST_START", "UNIT_SPELLCAST_SUCCEEDED", "BAG_UPDATE_DELAYED", "AUCTION_HOUSE_AUCTION_CREATED",
  "MERCHANT_CLOSED", "PLAYER_LOGOUT", "PLAYER_LOGIN", "TRADE_SKILL_SHOW", "AUCTION_HOUSE_SHOW", "AUCTION_HOUSE_CLOSED", "OWNED_AUCTIONS_UPDATED" }) do
  pcall(f.RegisterEvent, f, e)
end
-- posts waiting for confirmation, crafts and purchases waiting for their items: checked every few seconds
if C_Timer and C_Timer.NewTicker then
  C_Timer.NewTicker(5, function() settlePosts(false); settleCrafts(false); settleBuys(false); settleSpends(false) end)
  -- while the AH is open, the list again every LISTED_GAP (a record even when nothing changed: proof it was still listed)
  C_Timer.NewTicker(LISTED_GAP, function()
    if listed.open and C_AuctionHouse and C_AuctionHouse.QueryOwnedAuctions then pcall(C_AuctionHouse.QueryOwnedAuctions, {}) end
  end)
end

if hooksecurefunc then
  if C_AuctionHouse and C_AuctionHouse.PostCommodity then
    hooksecurefunc(C_AuctionHouse, "PostCommodity", function(item, duration, quantity, unitPrice)
      pcall(posted, item, duration, quantity, unitPrice, true)
    end)
  end
  if C_AuctionHouse and C_AuctionHouse.PostItem then
    hooksecurefunc(C_AuctionHouse, "PostItem", function(item, duration, quantity, _, buyout)
      pcall(posted, item, duration, quantity, buyout, false)
    end)
  end
  if BuyMerchantItem then
    hooksecurefunc("BuyMerchantItem", function(index, quantity) pcall(bought, index, quantity) end)
  end
end

-- /bscan book: the last few records
function BavvbScanBookStatus()
  local b = db()
  local n = #b.records
  print("|cffffd100BavvbScan|r: crafting book: " .. n .. " records (crafts, auction posts, vendor purchases, items spent at vendors).")
  for i = n, math.max(1, n - 4), -1 do
    local r = b.records[i]
    local what = r.kind == "craft" and ((r.name or "?") .. " x" .. tostring(r.made))
      or r.kind == "post" and ("post " .. tostring(r.item or r.itemID) .. " x" .. tostring(r.count) .. ", deposit " .. tostring(r.deposit) .. "c, " .. tostring(r.status))
      or r.kind == "spent" and (tostring(r.item or r.itemID) .. " x" .. tostring(r.count) .. " on " .. tostring(r.onName or r.on))
      or r.kind == "listed" and "own auctions"
      or ("vendor " .. tostring(r.item or r.itemID) .. " x" .. tostring(r.count) .. " for " .. tostring(r.price) .. "c")
    print("  " .. date("%m-%d %H:%M", r.t) .. "  " .. r.kind .. ": " .. what)
  end
end
