-- BavvbScan crafting book (Josh, 2026-12-05): records what the mail ledger can't see, so the PC can follow every
-- product from herbs to sale (cost first-in first-out per item and faction, Forever Market). Only watches; never acts.
--   craft   a finished craft: recipe, product, units made, reagents used (UNIT_SPELLCAST_SUCCEEDED for a recipe in
--           Favorites.lua; reagents from the recipe, x1 per craft). made = the product units that reached the bags
--           (madeSrc "bags"), else the recipe's amount (madeSrc "recipe": nothing arrived in time, e.g. bags moved).
--           cost = what one craft cost at that moment, as /bsf showed it (the recipe's cheapest path at this
--           character's prices, with the window's make/buy switch; Josh, 2026-12-06: the floor for TSM's BSCost);
--           none when a reagent had no price.
--   post    an auction posted (C_AuctionHouse.PostCommodity / PostItem, whoever calls them: Blizzard's UI, TSM,
--           Auctionator): itemID, item (name), count, unit price, duration, deposit = the game's own deposit calculation for that
--           post. status "ok" once AUCTION_HOUSE_AUCTION_CREATED came, "unconfirmed" when it didn't within 30 s (a post
--           the server may have refused: no deposit then). Deposits come back with a sale (the ledger's sale records),
--           so lost deposits = posted - returned.
--   vendor  a merchant purchase (BuyMerchantItem, by hand or Buy for queue): itemID, item (name), count = units that reached the bags,
--           price = count x the merchant's price per unit.
-- Saved: BavvbScanDB.book = { format = "bavvbbook", version = 1, next, records = { ... } }; every record has id, kind,
-- t (Unix s), char, full, guid, realm, faction. Kept KEEP_DAYS like the mail log; the hourly sync copies them into the
-- ledger (collector/ledger.mjs). Recorded on every character with BavvbScan enabled.

local KEEP_DAYS = 60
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

-- What the units of `id` held now cost to craft (BSCost; Josh, 2026-12-06: a floor near breakeven for the batch he
-- is selling). The newest crafts of the item on `faction` are taken as the units still held (older ones sold first),
-- until `held` units are covered; each unit at its craft's cost / units made. Units no craft accounts for, or from a
-- craft with no cost (unpriced, or crafted before costs were recorded), count at `nowEach` (today's cost to craft one).
-- Returns the average per unit, or nil when nothing is priced. With nothing held: `nowEach`.
function Core.heldCost(records, id, faction, held, nowEach)
  if not held or held <= 0 then return nowEach end
  local left, sum, priced = held, 0, 0
  for i = #records, 1, -1 do
    local r = records[i]
    if left <= 0 then break end
    if r.kind == "craft" and r.product == id and r.faction == faction and (r.made or 0) > 0 then
      local take = math.min(left, r.made)
      if r.cost then sum = sum + take * r.cost / r.made; priced = priced + take end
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
-- so a record is known by character GUID + record id and this account's own copy wins. Returns the craft records
-- oldest first (as heldCost expects).
function Core.mergeCrafts(own, shared)
  local out, seen = {}, {}
  for _, r in ipairs(own or {}) do
    if r.kind == "craft" then
      out[#out + 1] = r
      seen[tostring(r.guid) .. "|" .. tostring(r.id)] = true
    end
  end
  for _, s in ipairs(shared or {}) do
    local k = tostring(s.g) .. "|" .. tostring(s.i)
    if not seen[k] then
      seen[k] = true
      out[#out + 1] = { kind = "craft", guid = s.g, id = s.i, t = s.t, product = s.p, made = s.m, cost = s.c, faction = s.f }
    end
  end
  table.sort(out, function(a, b)
    if (a.t or 0) ~= (b.t or 0) then return (a.t or 0) < (b.t or 0) end
    if tostring(a.guid) ~= tostring(b.guid) then return tostring(a.guid) < tostring(b.guid) end
    return tostring(a.id) < tostring(b.id)
  end)
  return out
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

local function craftStarted(spellID)
  local r = recipeOf(spellID)
  if r and r.product and not waiting[r.product] then last[r.product] = count(r.product) end
end

local function crafted(spellID)
  local r = recipeOf(spellID)
  if not r or not r.product then return end
  local reagents = {}
  for _, g in ipairs(r.reagents or {}) do reagents[#reagents + 1] = { g[1], g[2] } end
  local cost
  if BavvbScanCraftCost then
    local ok, c = pcall(BavvbScanCraftCost, spellID)
    if ok and type(c) == "number" then cost = math.floor(c + 0.5) end
  end
  local rec = add({ kind = "craft", recipe = spellID, name = r.name, profession = r.profession, product = r.product,
    made = r.made, madeSrc = "recipe", reagents = reagents, cost = cost })
  if BavvbScanCostChanged then BavvbScanCostChanged() end
  local w = waiting[r.product] or { records = {} }
  w.records[#w.records + 1] = rec
  w.at = now()
  waiting[r.product] = w
  if last[r.product] == nil then last[r.product] = count(r.product) end -- no start seen: counted now (may miss this craft)
end

local function settleCrafts(force)
  for product, w in pairs(waiting) do
    local cur = count(product)
    local each = Core.share(cur - (last[product] or cur), #w.records)
    if each then
      for _, rec in ipairs(w.records) do rec.made, rec.madeSrc = each, "bags" end
      waiting[product], last[product] = nil, nil
    elseif force or now() - w.at > BAG_WAIT then
      waiting[product], last[product] = nil, nil -- nothing arrived: the recipe's amount stays
    end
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
  if not price or price <= 0 or ext then return end -- tokens and the like: not a gold purchase
  local b = buys[id]
  if b then b.unit, b.at = price / math.max(1, stack or 1), now()
  else buys[id] = { base = count(id), unit = price / math.max(1, stack or 1), at = now() } end
end

local function settleBuys(force)
  for id, b in pairs(buys) do
    local got = count(id) - b.base
    if got > 0 then
      add({ kind = "vendor", itemID = id, item = nameOf(id), count = got, unit = b.unit, price = math.floor(got * b.unit + 0.5) })
      b.base = count(id)
    end
    if force or now() - b.at > BAG_WAIT then buys[id] = nil end
  end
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
  elseif event == "AUCTION_HOUSE_AUCTION_CREATED" then
    postCreated()
  elseif event == "MERCHANT_CLOSED" then
    settleBuys(false)
  elseif event == "PLAYER_LOGOUT" then
    settleCrafts(true)
    settleBuys(true)
    settlePosts(true)
    if BavvbScanDB and BavvbScanDB.book then Core.prune(BavvbScanDB.book, time()) end
  end
end)
for _, e in ipairs({ "UNIT_SPELLCAST_START", "UNIT_SPELLCAST_SUCCEEDED", "BAG_UPDATE_DELAYED", "AUCTION_HOUSE_AUCTION_CREATED",
  "MERCHANT_CLOSED", "PLAYER_LOGOUT" }) do
  pcall(f.RegisterEvent, f, e)
end
-- posts waiting for confirmation, crafts and purchases waiting for their items: checked every few seconds
if C_Timer and C_Timer.NewTicker then
  C_Timer.NewTicker(5, function() settlePosts(false); settleCrafts(false); settleBuys(false) end)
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
  print("|cffffd100BavvbScan|r: crafting book: " .. n .. " records (crafts, auction posts, vendor purchases).")
  for i = n, math.max(1, n - 4), -1 do
    local r = b.records[i]
    local what = r.kind == "craft" and ((r.name or "?") .. " x" .. tostring(r.made))
      or r.kind == "post" and ("post " .. tostring(r.item or r.itemID) .. " x" .. tostring(r.count) .. ", deposit " .. tostring(r.deposit) .. "c, " .. tostring(r.status))
      or ("vendor " .. tostring(r.item or r.itemID) .. " x" .. tostring(r.count) .. " for " .. tostring(r.price) .. "c")
    print("  " .. date("%m-%d %H:%M", r.t) .. "  " .. r.kind .. ": " .. what)
  end
end
