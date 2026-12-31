-- BavvbScan crafting model (2026-12-12, the UI overhaul's step 1: moved out of CraftPanel.lua unchanged, so the old
-- window and the new one share one copy): prices and costs (FavCore's price book, cached), profit at the cheaper of
-- stock or buying, the queue and its shopping list (stock used where it isn't dearer than buying, Get/Buy, max
-- prices, Make list), stock targets and covers, the next craft for Craft next, crafting times, and the shared money
-- and text formatting. No frames here: functions return their messages for the window to show.
-- Exposed as BavvbScanModel (M.<name>), plus the globals other files use (BavvbScanShop, BavvbScanCraftCost,
-- BavvbScanReagentNow, BavvbScanPaidCraftCost, BavvbScanCostEachNow, BavvbScanShopCheck, BavvbScanVendorNeeds,
-- BavvbScanAHInstead).

local Core = BavvbScanFavCore
local M = {}
BavvbScanModel = M
local DEFAULT_LIST = "BavvbScan"
local MAX_COUNT = 9999

local GOLD, GREY, GREEN, RED = "ffd100", "8c8c8c", "40ff40", "ff5050"
local AMBER = "ffa520" -- a product price that is a spike over its 7-day price (FavCore.spike)
local function color(hex, s) return "|cff" .. hex .. s .. "|r" end
local function say(msg) print("|cffffd100BavvbScan|r: " .. msg) end

-- 123456 -> "12g 34s" (copper dropped once there is gold), 3456 -> "34s 56c", nil -> grey dash
local function money(c)
  if c == nil then return color(GREY, "-") end
  local neg = c < 0
  c = math.floor(math.abs(c) + 0.5)
  local g, s, k = math.floor(c / 10000), math.floor(c / 100) % 100, c % 100
  local out
  if g > 0 then out = g .. color("ffd700", "g") .. " " .. string.format("%02d", s) .. color("c7c7cf", "s")
  elseif s > 0 then out = s .. color("c7c7cf", "s") .. " " .. string.format("%02d", k) .. color("eda55f", "c")
  else out = k .. color("eda55f", "c") end
  return (neg and "-" or "") .. out
end
local function profitText(c)
  if c == nil then return color(GREY, "-") end
  return color(c >= 0 and GREEN or RED, (c >= 0 and "+" or "")) .. money(c)
end
local function qtyText(q)
  if q == math.floor(q) then return string.format("%d", q) end
  return string.format("%.1f", q)
end
local function perDay(v)
  if v == nil then return color(GREY, "-") end
  if v < 10 then return string.format("%.1f", v) end
  return string.format("%d", math.floor(v + 0.5))
end
local function clock(t)
  if not t then return nil end
  return (date("%I:%M %p", t):gsub("^0", ""))
end
local function exitShort(name) return name == "Disenchant" and "DE" or name end
local function priced(c, source) return money(c) .. (source == "api" and color(GREY, "°") or "") end
local SOURCE = { custom = "custom", vendor = "vendor", craft = "craft", scan = "", api = "" }

function BavvbScanShop()
  BavvbScanDB.shop = BavvbScanDB.shop or {}
  local shop = BavvbScanDB.shop
  shop.recipes = shop.recipes or {}
  shop.name = shop.name or DEFAULT_LIST
  shop.ret = shop.ret or Core.DEFAULT_RETURN -- % return on cost every recipe must keep (2026-12-12; shop.margin was a flat amount)
  shop.retBy = shop.retBy or {} -- recipe ID -> its own % (overrides shop.ret)
  shop.exits = shop.exits or {} -- recipe ID -> the exit it is judged on
  return shop
end

local function pctText(n)
  if n == nil then return "?" end
  local t = string.format("%.1f", n):gsub("%.0$", "")
  return t .. "%"
end

-- A typed % (blank = nil): "15", "12.5%" -> number
local function parsePct(text)
  text = (text or ""):gsub("%%", ""):gsub("^%s+", ""):gsub("%s+$", "")
  if text == "" then return nil, true end
  return tonumber(text), false
end

local function settings()
  BavvbScanDB.craftSort = BavvbScanDB.craftSort or { key = "profit", desc = true }
  BavvbScanDB.craftFilter = BavvbScanDB.craftFilter or { profitable = false, unknown = false }
  BavvbScanDB.stars = BavvbScanDB.stars or {}
  return BavvbScanDB.craftSort, BavvbScanDB.craftFilter, BavvbScanDB.stars
end

local function guid() return UnitGUID and UnitGUID("player") or "?" end

local function countOf(rid)
  for _, e in ipairs(BavvbScanShop().recipes) do if e.id == rid then return e.count end end
  return nil
end
local function clampCount(n)
  n = math.floor(tonumber(n) or 1)
  if n < 1 then n = 1 end
  if n > MAX_COUNT then n = MAX_COUNT end
  return n
end
local function queueAdd(rid, n, name)
  n = clampCount(n)
  local shop = BavvbScanShop()
  for _, e in ipairs(shop.recipes) do
    if e.id == rid then
      e.count = clampCount(e.count + n)
      return "Queued " .. n .. " more " .. name .. " (now " .. e.count .. ")."
    end
  end
  shop.recipes[#shop.recipes + 1] = { id = rid, count = n }
  return "Queued " .. n .. " x " .. name .. "."
end
local function queueSet(rid, n)
  for _, e in ipairs(BavvbScanShop().recipes) do if e.id == rid then e.count = clampCount(n or e.count) end end
end
-- Moves a queued recipe one place up (-1) or down (+1); Craft next follows this order (Josh, 2026-12-03).
local function queueMove(rid, d)
  local list = BavvbScanShop().recipes
  for i, e in ipairs(list) do
    if e.id == rid then
      local j = i + d
      if list[j] then list[i], list[j] = list[j], list[i] end
      return
    end
  end
end
local function queueRemove(rid)
  local shop = BavvbScanShop()
  for i, e in ipairs(shop.recipes) do if e.id == rid then table.remove(shop.recipes, i); return end end
end

-- held = bags + this character's mailbox at its last visit (MailStock.lua)
local function bagCount(id)
  local n
  if C_Item and C_Item.GetItemCount then n = C_Item.GetItemCount(id) elseif GetItemCount then n = GetItemCount(id) end
  return n or 0
end
-- Units of an item you hold (Josh, 2026-12-06: "(n)" after a product's name): TSM's own totals, so bags, bank and mail
-- on every character TSM knows (this WoW account, plus synced ones) and units listed on the AH; TSM takes a sold auction
-- off at the "buyer has been found" message, before the gold is collected. Without TSM: this character's bags and bank.
local stockCache = {} -- item -> count; emptied when stock may have changed (bags, a post, a sale): scrolling asks TSM nothing
local function stockCount(id)
  if stockCache[id] then return stockCache[id] end
  local n = 0
  if BavvbScanHeld then
    -- the common pool: both accounts (PriceSource.lua; Josh, 2026-12-11: "show the pooled count")
    local ok, v = pcall(BavvbScanHeld, id)
    n = ok and v or 0
  elseif TSM_API and TSM_API.GetPlayerTotals then
    local ok, a, b, c, d = pcall(TSM_API.GetPlayerTotals, "i:" .. id)
    if ok then n = (a or 0) + (b or 0) + (c or 0) + (d or 0) end
  end
  if n == 0 and not (TSM_API and TSM_API.GetPlayerTotals) then
    if C_Item and C_Item.GetItemCount then n = C_Item.GetItemCount(id, true) or 0 elseif GetItemCount then n = GetItemCount(id, true) or 0 end
  end
  stockCache[id] = n
  return n
end

-- 2.38 queue claims (CraftSync.lua): the other account's units its own queue needs; this queue counts the pool less these
local function reserved(id)
  if not BavvbScanPartnerReserved then return 0 end
  local ok, v = pcall(BavvbScanPartnerReserved, id)
  return ok and v or 0
end
local function freeCount(id) return math.max(0, stockCount(id) - reserved(id)) end
-- 2.38 planned buys (CraftSync.lua): the cheapest listings the other account's queue buys first are left out here
local function aheadOf(id)
  if not BavvbScanPartnerBuysAhead then return 0 end
  local ok, v = pcall(BavvbScanPartnerBuysAhead, id)
  return ok and v or 0
end
-- 2.38: units bought (either account) since the listings in use were taken (your /bscan or the hourly data)
local function boughtSince(res, id)
  if not BavvbScanBoughtSince then return 0 end
  local src = res.book.price(id).reagentSource
  local t
  if src == "scan" then t = BavvbScanDB.scan and BavvbScanDB.scan.time
  elseif src == "api" then t = BavvbScanApi and BavvbScanApi[res.faction] and BavvbScanApi[res.faction].t end
  if not t then return 0 end
  local ok, v = pcall(BavvbScanBoughtSince, id, t, res.faction)
  return ok and v or 0
end
local function skipOf(res, id) return boughtSince(res, id) + aheadOf(id) end
local function listingsFor(res, id)
  local s = res.book.listings and res.book.listings(id) or nil
  local k = skipOf(res, id)
  if s and k > 0 then return Core.skipCheapest(s, k) end
  return s
end

local function mailCount(id)
  if BavvbScanMailHeld then return (BavvbScanMailHeld(id)) end
  return 0
end
local function held(id) return bagCount(id) + mailCount(id) end

local function professionName()
  local ok, info = pcall(function() return C_TradeSkillUI.GetBaseProfessionInfo() end)
  if ok and type(info) == "table" and info.professionName and info.professionName ~= "" then return info.professionName end
  ok, info = pcall(function() return C_TradeSkillUI.GetChildProfessionInfo() end)
  if ok and type(info) == "table" and info.parentProfessionName and info.parentProfessionName ~= "" then return info.parentProfessionName end
  if GetTradeSkillLine then
    local name = GetTradeSkillLine()
    if name and name ~= "" and name ~= "UNKNOWN" then return name end
  end
  return nil
end

-- Which recipes this character has learned, read from the open profession window and kept per character:
-- known[GUID][profession] = { at, learned = count the game reports, matched = how many are in Favorites.lua, ids }.
local function readKnown()
  local fav = BavvbScanFavorites
  local prof = professionName()
  if not prof or not fav or not fav.recipes then return end
  local ok, ids = pcall(function() return C_TradeSkillUI.GetAllRecipeIDs() end)
  if not ok or type(ids) ~= "table" then return end
  local learned, matched, set = 0, 0, {}
  for _, id in ipairs(ids) do
    local ok2, info = pcall(C_TradeSkillUI.GetRecipeInfo, id)
    if ok2 and type(info) == "table" and info.learned then
      learned = learned + 1
      local r = fav.recipes[id]
      if r and r.profession == prof then matched = matched + 1; set[id] = true end
    end
  end
  if learned == 0 then return end -- the list can be empty while the window loads
  BavvbScanDB.known = BavvbScanDB.known or {}
  BavvbScanDB.known[guid()] = BavvbScanDB.known[guid()] or {}
  BavvbScanDB.known[guid()][prof] = { at = time(), learned = learned, matched = matched, ids = set }
end

local function knownFor(prof)
  local k = BavvbScanDB.known and BavvbScanDB.known[guid()]
  return k and k[prof] or nil
end

local function now() return GetTime and GetTime() or 0 end

-- Seconds per craft: the gap measured between finished crafts of a Craft next order (cast + the pause between casts;
-- kept per recipe for the session), else the recipe's cast time from the game, else nil (unknown).
local measured = {} -- recipe ID -> { sum, n }
local function castTime(rid)
  local ms
  if C_Spell and C_Spell.GetSpellInfo then
    local ok, info = pcall(C_Spell.GetSpellInfo, rid)
    if ok and type(info) == "table" then ms = info.castTime end
  end
  if not ms and GetSpellInfo then
    local ok, _, _, _, t = pcall(GetSpellInfo, rid)
    if ok then ms = t end
  end
  return (ms and ms > 0) and ms / 1000 or nil
end
local function perCraft(rid)
  local m = measured[rid]
  if m and m.n > 0 then return m.sum / m.n end
  return castTime(rid)
end
local function duration(secs)
  secs = math.max(0, math.floor(secs + 0.5))
  local h, m, s = math.floor(secs / 3600), math.floor(secs / 60) % 60, secs % 60
  if h > 0 then return string.format("%d:%02d:%02d", h, m, s) end
  return string.format("%d:%02d", m, s)
end

-- Seconds left on the craft being cast now, if it is this recipe (UnitCastingInfo: the spell ID is the 8th value on
-- Classic clients, the 9th on newer ones).
local function castLeft(rid)
  if not UnitCastingInfo then return nil end
  local _, _, _, _, endMS, trade, _, a8, a9 = UnitCastingInfo("player")
  if not endMS then return nil end
  local spell = type(a9) == "number" and a9 or type(a8) == "number" and a8 or nil
  if spell ~= rid and not (spell == nil and trade) then return nil end
  return math.max(0, endMS / 1000 - now())
end

-- The price book, intermediates and each recipe's row, kept until the prices can have changed (a new /bscan, a new
-- hourly file or recipe file after /reload, another faction), so clicks, sorting and bag changes don't recost
-- hundreds of recipes. res.row(rid) gives a recipe's row.
local cache = {}
local function prices(fav)
  local faction = UnitFactionGroup("player")
  local scan = BavvbScanDB.scan
  local api = BavvbScanApi and BavvbScanApi[faction]
  local key = table.concat({ tostring(fav), tostring(fav.at), faction or "", tostring(scan), tostring(scan and scan.time),
    tostring(BavvbScanApi), tostring(api and api.t), tostring(BavvbScanShop().buyMade), tostring(BavvbScanRecipePatches) }, "|") -- recipes patched by RecipeCheck.lua
  if cache.key == key then return cache.res end
  local res = { faction = faction, rows = {} }
  res.book = Core.priceBook(fav, scan, BavvbScanApi, faction)
  res.inter = Core.intermediates(fav, res.book.price, BavvbScanShop().buyMade)
  res.row = function(rid)
    local r = res.rows[rid]
    if not r then r = Core.recipe(fav, res.book.price, res.inter, rid); res.rows[rid] = r end
    return r
  end
  -- the 7-day cost history of a recipe (FavCore.costHistory), worked out on its first hover and kept with the rest
  res.hist = {}
  res.history = function(rid)
    local h = res.hist[rid]
    if h == nil then h = Core.costHistory(fav, BavvbScanApi, faction, rid, BavvbScanShop().buyMade) or false; res.hist[rid] = h end
    return h or nil
  end
  cache.key, cache.res = key, res
  return res
end

-- One craft's cost as the window shows it now (the cheapest path, with the make/buy switch), or nil when unpriced:
-- Book.lua stores it with each craft (BSCost, Josh 2026-12-06).
function BavvbScanCraftCost(rid)
  local fav = BavvbScanFavorites
  if not (fav and fav.format == "bavvbfav" and fav.recipes and fav.recipes[rid]) then return nil end
  return prices(fav).row(rid).cheapest
end

-- Today's price of an item as /bsf prices a reagent (custom, vendor, AH), or nil (BSPaid's units with no record).
function BavvbScanReagentNow(id)
  local fav = BavvbScanFavorites
  if not (fav and fav.format == "bavvbfav") then return nil end
  return prices(fav).book.price(id).reagent
end

-- What one craft's reagents were paid (Josh, 2026-12-11: BSCost = his purchase cost), or nil when unpriced: each
-- reagent of the recipe from its oldest lots held (BavvbScanLots: the PC's PaidCosts.lua plus this account's newer
-- records; `held` = units of each held when the craft started), units with no record at the price /bsf shows for it
-- today (its line in the cost breakdown). Book.lua stores it with each craft as cost.
function BavvbScanPaidCraftCost(rid, held)
  local fav = BavvbScanFavorites
  if not (fav and fav.format == "bavvbfav" and fav.recipes and fav.recipes[rid]) then return nil end
  local faction = UnitFactionGroup("player")
  local total = 0
  for _, line in ipairs(prices(fav).row(rid).lines) do
    local c = BavvbScanBookCore.paidCost(BavvbScanLots(line.item, faction), held and held[line.item] or 0, line.qty, line.unit)
    if c == nil then return nil end
    total = total + c
  end
  return total
end

-- What one unit of an item costs to craft now (the cheapest recipe in the recipe file that makes it), or nil.
local makers, makersOf, makersPatched = nil, nil, nil -- product -> the recipes that make it, once per recipe file (2026-12-12: was a scan of
                                    -- every recipe for each BSCost TSM asked for)
function BavvbScanCostEachNow(id)
  local fav = BavvbScanFavorites
  if not (fav and fav.format == "bavvbfav" and fav.recipes) then return nil end
  if makersOf ~= fav or makersPatched ~= BavvbScanRecipePatches then -- RecipeCheck.lua may patch a product
    makers, makersOf, makersPatched = {}, fav, BavvbScanRecipePatches
    for rid, r in pairs(fav.recipes) do
      if r.product then makers[r.product] = makers[r.product] or {}; table.insert(makers[r.product], rid) end
    end
  end
  local best
  for _, rid in ipairs(makers[id] or {}) do
    local r = fav.recipes[rid]
    if (r.made or 0) > 0 then
      local c = prices(fav).row(rid).cheapest
      if c and (best == nil or c / r.made < best) then best = c / r.made end
    end
  end
  return best
end

-- One craft at the cheaper of your stock or buying (Josh, 2026-12-12: "the profit should compare the cheaper of buying
-- new or using my existing stock"): per reagent, the units you hold (both accounts) at what you paid where that is
-- below today's price, cheapest first (Core.paidCost), the rest at today's price. Returns { cost, saved, per = { [line]
-- = cost } } (per = the reagents that use stock), or nil when the recipe is unpriced. Only reagents with a paid lot below
-- today's price ask for a count (TSM, about 1.3 ms an item).
local function stockChoice(r)
  if not (r.cheapest and BavvbScanLots and BavvbScanBookCore) then return nil end
  local faction = UnitFactionGroup and UnitFactionGroup("player")
  local saved, per = 0, {}
  for _, l in ipairs(r.lines) do
    if l.item and l.unit and l.total and (l.qty or 0) > 0 then
      local lots = BavvbScanLots(l.item, faction)
      local capped, cheaper = {}, false
      for i, x in ipairs(lots) do
        if x.unit and x.unit < l.unit then cheaper = true end
        capped[i] = { units = x.units, unit = x.unit and math.min(x.unit, l.unit) or nil } -- a dearer unit: buy instead
      end
      if cheaper then
        local c = BavvbScanBookCore.paidCost(capped, stockCount(l.item), l.qty, l.unit)
        if c and c < l.total - 0.5 then saved = saved + (l.total - c); per[l] = c end
      end
    end
  end
  return { cost = r.cheapest - saved, saved = saved, per = per }
end

-- ---------- craft by craft (2.32, Josh 2026-12-14; FavCore.walk) ----------
-- Each reagent's supply: your units (both accounts, stockCount) at what you paid, cheapest first (units with no record
-- at today's price), then the AH listings between the cuts; vendor items at the vendor price; an AH price with no
-- listings to walk (or a custom price) as an unlimited price after your units.
local function stockSegs(res, id, fallback)
  local h = freeCount(id) -- 2.38: less what the other account's queue keeps
  if h <= 0 or not BavvbScanBookCore or not BavvbScanBookCore.heldLots then return {} end
  local lots = (BavvbScanLots and BavvbScanLots(id, res.faction)) or {}
  return BavvbScanBookCore.heldLots(lots, h, fallback)
end
local function newSupply(res, id, withStock)
  local p = res.book.price(id)
  if p.reagentSource == "vendor" then return Core.supply(nil, nil, p.reagent) end
  local fallback = p.reagent or (res.inter[id] and res.inter[id].best) -- a crafted reagent: what it costs to make
  local stock = withStock and stockSegs(res, id, fallback) or nil
  if (p.reagentSource == "scan" or p.reagentSource == "api") and p.fromListings then
    res.ladders = res.ladders or {}
    local key = id .. ":" .. skipOf(res, id)
    local lad = res.ladders[key]
    if lad == nil then lad = Core.ladder(listingsFor(res, id)) or false; res.ladders[key] = lad end
    if lad then return Core.supply(stock, lad, nil) end
  end
  return Core.supply(stock, nil, p.reagent)
end
-- supplies made as they are first asked for; withStock = false: the market (everything bought)
local function supplies(res, withStock)
  return setmetatable({}, { __index = function(t, id)
    local s = newSupply(res, id, withStock)
    rawset(t, id, s)
    return s
  end })
end

-- One craft's reagents for the walk, in the recipe's order (= the row's lines): a reagent the cheapest path crafts
-- (source Craft, Use chains on) is your units of it first, the rest made from its maker's reagents (one level, as the
-- shopping list).
local function partsOf(fav, res, rid)
  local r = fav.recipes[rid]
  local parts = {}
  for _, g in ipairs(r.reagents) do
    local maker, irow = fav.inter[g[1]], res.inter[g[1]]
    if r.chains and maker and irow and irow.source == "Craft" then
      local mrec = fav.recipes[maker.recipe]
      local subs = {}
      for _, s in ipairs(mrec.reagents) do subs[#subs + 1] = { id = s[1], qty = s[2] / (mrec.made or 1) } end
      parts[#parts + 1] = { id = g[1], qty = g[2], craft = { subs = subs } }
    else
      parts[#parts + 1] = { id = g[1], qty = g[2] }
    end
  end
  return parts
end
local function pctOf(rid)
  local shop = BavvbScanShop()
  return Core.returnOf({ pct = shop.ret, by = shop.retBy })(rid)
end

-- One recipe on its own (the Crafts tab): the next craft at its cheapest, the market cost (one craft, everything
-- bought), and with full = true the walk on to where the margin ends (good for N, max prices). Kept per recipe until
-- prices, your units of its reagents, its exit or its % change. Returns { walk, market, parts, used }.
local function recipeWalk(fav, res, rid, full)
  res.walks = res.walks or {}
  local row = res.row(rid)
  local used = Core.exitOf(row, BavvbScanShop().exits[rid])
  local parts = partsOf(fav, res, rid)
  local sig = { tostring(used and used.name), tostring(pctOf(rid)), tostring(BavvbScanBookVersion), tostring(BavvbScanSyncVersion),
    tostring(BavvbScanPaidCosts), tostring(BavvbScanDB.wonPending) }
  for _, p in ipairs(parts) do
    sig[#sig + 1] = freeCount(p.id)
    for _, s in ipairs(p.craft and p.craft.subs or {}) do sig[#sig + 1] = freeCount(s.id) end
  end
  local key = table.concat(sig, "|")
  local c = res.walks[rid]
  if c and c.key == key and (c.full or not full) then return c end
  local value = used and used.value
  local w = Core.walk(parts, supplies(res, true), { value = value, pct = pctOf(rid), count = 1, extend = full, max = 1000 })
  local m = Core.walk(parts, supplies(res, false), { count = 1 })
  c = { key = key, full = full, walk = w, market = m.next, marketWalk = m, parts = parts, used = used }
  res.walks[rid] = c
  return c
end

-- The whole queue in its order on one set of supplies (a recipe further down gets what the ones above leave): each
-- recipe's queued crafts (their cost = the Queue's figures, buying at depth) and where its margin ends. Returns
-- { [rid] = walk (+ parts) }, caps = { [item] = max price }: the lowest max price any recipe sets (a unit at it keeps
-- every recipe at its margin), but never under the dearest unit the queued crafts themselves buy in this walk (2.35,
-- Josh 2026-12-15: a recipe whose margin ends early on another reagent set Cured Rugged Hide's cap at the cheapest
-- layer, 10.0162g, so Make list asked for 11 of 30 while hundreds sat at 10.0164-10.02g; every unit the walk takes for
-- the queued crafts already keeps its recipe's margin).
local function queueWalk(fav, res)
  local shop = BavvbScanShop()
  local sup = supplies(res, true)
  local out, caps, top = {}, {}, {}
  for _, e in ipairs(shop.recipes) do
    local r = fav.recipes[e.id]
    if r and (e.count or 0) > 0 and not out[e.id] then
      local used = Core.exitOf(res.row(e.id), shop.exits[e.id])
      local parts = partsOf(fav, res, e.id)
      local w = Core.walk(parts, sup, { value = used and used.value, pct = pctOf(e.id), count = e.count, extend = true, max = e.count + 1000 })
      w.parts, w.used = parts, used
      out[e.id] = w
      for id, cap in pairs(w.caps) do if caps[id] == nil or cap < caps[id] then caps[id] = cap end end
      -- the dearest unit bought by the queued crafts that keep the margin
      for i = 1, math.min(e.count, w.n or 0) do
        for id, it in pairs(w.crafts[i] and w.crafts[i].items or {}) do
          if it.b > 0 and it.top and (top[id] == nil or it.top > top[id]) then top[id] = it.top end
        end
      end
    end
  end
  for id, t in pairs(top) do
    t = math.floor(t + 1e-6)
    if caps[id] ~= nil and t > caps[id] then caps[id] = t end
  end
  return out, caps, sup -- sup: what the queued crafts leave (restock carries on from there)
end

-- A reagent's price bands for a hover (FavCore.bands): your units, then the listings, against its max price.
local function bandsFor(res, id, cap)
  return Core.bands(newSupply(res, id, true), cap)
end

-- The queue's shopping list and profit check (FavCore: shopping, checkList), at the prices the queue's amounts cost
-- (FavCore.queuePrices, Josh 2026-12-12). Returns list, check, need (toBuy), qprice, depth info.
-- Where an item's units are (2.27): bags, the rest of this character (bank, mailbox), this account's other characters
-- (TSM's totals), the other account (CraftSync, last known). Auctions are left out: they can't be used.
local function whereHeld(id)
  local bags = bagCount(id)
  local here, alts = math.max(0, mailCount(id)), 0
  if TSM_API and TSM_API.GetPlayerTotals then
    local ok, a, b = pcall(TSM_API.GetPlayerTotals, "i:" .. id)
    if ok then here, alts = math.max(0, (a or 0) - bags), b or 0 end
  end
  local partner = BavvbScanPartnerStock and BavvbScanPartnerStock(id) or 0
  local keep = math.min(partner, reserved(id)) -- 2.38: the other account's queue uses these
  partner = partner - keep
  return { bags = bags, here = here, alts = alts, partner = partner, reserved = keep, total = bags + here + alts + partner }
end

-- The queue's reagents from your stock (Josh, 2026-12-12: buy "because I am missing them or they are cheaper than my
-- stock", and show what to grab): on each AH line, the units held anywhere (both accounts) are used unless they were
-- paid more than today's price (then buying is cheaper); the rest is bought. Sets l.held (used from stock), l.buy,
-- l.get (to fetch: used beyond what the bags hold), l.where, l.dearer (held but dearer than buying).
-- Order: units in this character's bags first, then units held elsewhere (bank, mail, alts, the other account); the
-- rest is bought. 2.32 (Josh, 2026-12-14: his stock is "a cost base", which units he uses is only accounting): every
-- unit you hold is used, whatever it was paid (2.27-2.31 used stock outside the bags only where paid at most today's
-- price, so the Queue said "buy" for Dreamfoil bought above a later scan's price).
local function fromStock(need, res)
  for _, l in ipairs(need.buy) do
    local w = whereHeld(l.item)
    local bags = math.min(l.need, w.bags)
    local other = math.max(0, w.total - w.bags)
    local use = bags + math.min(l.need - bags, other)
    l.held, l.buy = use, l.need - use
    l.get = math.max(0, use - w.bags)
    l.where, l.dearer = w, 0
  end
end

-- Vendor items bought on the AH instead, at a fixed max price in copper (Josh, 2026-12-12: Rune Thread, at most 50s,
-- its vendor price). They leave the vendor lines for the reagent lines (Make list, Get/Buy from stock); their cost in
-- the calculations stays as it was.
BavvbScanAHInstead = BavvbScanAHInstead or { [14341] = 5000 } -- Rune Thread
local AH_INSTEAD = BavvbScanAHInstead

-- What your inventory saves on the queue (2.27/2.31): per AH line, the units used from stock at what you paid against
-- today's price; then each reagent's saving split over the queued recipes by the units each uses of it (Josh,
-- 2026-12-13), so per-recipe figures add up to the whole queue. Returns { saved, byRecipe = { [rid] = copper for all
-- its queued crafts } }.
local function inventorySaved(fav, res, need)
  local shop = BavvbScanShop()
  local saved, savedItem = 0, {}
  for _, l in ipairs(need.buy) do
    local now = res.book.price(l.item).reagent
    if now and (l.held or 0) > 0 and BavvbScanLots and BavvbScanBookCore then
      local capped = {}
      for i, x in ipairs(BavvbScanLots(l.item, res.faction)) do capped[i] = { units = x.units, unit = x.unit and math.min(x.unit, now) or nil } end
      local part = BavvbScanBookCore.paidCost(capped, freeCount(l.item), l.held, now) -- 2.38: the units this queue may use (as the walk)
      if part and l.held * now - part > 0 then
        saved = saved + (l.held * now - part)
        savedItem[l.item] = (savedItem[l.item] or 0) + (l.held * now - part)
      end
    end
  end
  -- what inventory saves, per recipe (Josh, 2026-12-13: the Queue's recipe rows showed market figures under inventory
  -- cards): each reagent's saving split over the queued recipes by the units each uses of it, so the rows add up to
  -- the cards. A reagent no recipe lists on its own (shouldn't happen) is split evenly.
  local byRecipe = {}
  if saved > 0 then
    local uses, total = {}, {}
    for _, e in ipairs(shop.recipes) do
      local own = Core.shopping(fav, res.inter, { { id = e.id, count = e.count } }, held)
      local u = {}
      for _, part in ipairs({ own.buy or {}, own.vendor or {} }) do
        for _, l in ipairs(part) do
          if savedItem[l.item] then
            u[l.item] = (u[l.item] or 0) + (l.qty or 0)
            total[l.item] = (total[l.item] or 0) + (l.qty or 0)
          end
        end
      end
      uses[e.id] = u
      byRecipe[e.id] = 0
    end
    for item, amount in pairs(savedItem) do
      for _, e in ipairs(shop.recipes) do
        local share = (total[item] or 0) > 0 and ((uses[e.id][item] or 0) / total[item]) or (1 / #shop.recipes)
        byRecipe[e.id] = byRecipe[e.id] + amount * share
      end
    end
  end
  return { saved = saved, byRecipe = byRecipe }
end

-- 2.45: the units this account's queue will make of each product (CraftSync.lua tells the other account)
function BavvbScanQueuedGoods()
  local fav, out = BavvbScanFavorites, {}
  for _, e in ipairs(BavvbScanShop().recipes) do
    local r = fav and fav.recipes and fav.recipes[e.id]
    if r and r.product and (e.count or 0) > 0 then out[r.product] = (out[r.product] or 0) + e.count * (r.made or 1) end
  end
  return out
end

local function shopping(fav, res)
  local shop = BavvbScanShop()
  if BavvbScanQueueGoods then pcall(BavvbScanQueueGoods, BavvbScanQueuedGoods()) end -- 2.45: what this queue will make
  local list = Core.shopping(fav, res.inter, shop.recipes, held)
  local need = Core.toBuy(list, held)
  for i = #need.vendor, 1, -1 do
    if AH_INSTEAD[need.vendor[i].item] then table.insert(need.buy, table.remove(need.vendor, i)) end
  end
  if BavvbScanQueueClaims then -- 2.38: what this queue needs of each AH reagent, to the other account
    local claims = {}
    for _, l in ipairs(need.buy) do claims[l.item] = (claims[l.item] or 0) + (l.need or 0) end
    pcall(BavvbScanQueueClaims, claims)
  end
  fromStock(need, res)
  if BavvbScanQueueBuys then -- 2.38: what this queue still has to buy, to the other account
    local buys = {}
    for _, l in ipairs(need.buy) do if (l.buy or 0) > 0 then buys[l.item] = (buys[l.item] or 0) + l.buy end end
    pcall(BavvbScanQueueBuys, buys)
  end
  local qprice, depth = Core.queuePrices({ price = res.book.price, listings = function(id) return listingsFor(res, id) end }, need)
  -- the Keep % and the max prices judged with your inventory at what you paid (Josh, 2026-12-13: "use inventory to
  -- match"): each recipe's share of what stock saves, per craft
  local inv = inventorySaved(fav, res, need)
  local perCraft = {}
  for _, e in ipairs(shop.recipes) do
    if (e.count or 0) > 0 and (inv.byRecipe[e.id] or 0) > 0 then perCraft[e.id] = inv.byRecipe[e.id] / e.count end
  end
  local check = Core.checkList(fav, res.book.price, res.inter, shop.recipes, { pct = shop.ret, by = shop.retBy }, shop.exits, qprice, perCraft)
  -- 2.32 (Josh, 2026-12-14): craft by craft. Max prices = the dearest unit the crafts that keep the margin buy
  -- (FavCore.walk); a recipe is under its margin when not even its next queued craft keeps it.
  local walks, caps = queueWalk(fav, res)
  local touched = {}
  for _, e in ipairs(shop.recipes) do
    local c, w = check.recipes[e.id], walks[e.id]
    if c and w then
      c.walk, c.goodFor = w, w.n
      c.flagged = (w.n or 0) < 1
      if not c.flagged then
        for _, p in ipairs(w.parts) do
          touched[p.id] = true
          for _, sub in ipairs(p.craft and p.craft.subs or {}) do touched[sub.id] = true end
        end
      end
    end
  end
  -- an item still to buy that the walk never bought (e.g. counted a little differently): at most today's price
  for _, l in ipairs(need.buy) do
    if l.buy > 0 and not caps[l.item] and touched[l.item] then
      local p = res.book.price(l.item).reagent
      if p then caps[l.item] = math.floor(p) end
    end
  end
  check.caps = caps
  for id, cap in pairs(AH_INSTEAD) do check.caps[id] = cap end
  return list, check, need, qprice, depth, inv
end

local function underMargin(check)
  local names = {}
  for _, e in ipairs(BavvbScanShop().recipes) do
    local c = check.recipes[e.id]
    if c and c.flagged then names[#names + 1] = c.name end
  end
  return names
end

-- After each /bscan (BavvbScan.lua): name the queued recipes that no longer make their return.
function BavvbScanShopCheck()
  local fav = BavvbScanFavorites
  if not fav or fav.format ~= "bavvbfav" or not BavvbScanDB.shop or #BavvbScanShop().recipes == 0 then return end
  local shop = BavvbScanShop()
  local _, check = shopping(fav, prices(fav))
  for _, e in ipairs(shop.recipes) do
    local c = check.recipes[e.id]
    if c and c.flagged then
      say("queue: " .. color(RED, c.name) .. (c.walk and c.walk.next and (": the next craft costs " .. money(c.walk.next)) or " can't be priced")
        .. ", under the " .. pctText(c.pct) .. " return it must keep.")
    elseif c and c.goodFor and c.goodFor < e.count then
      say("queue: " .. c.name .. " is good for " .. c.goodFor .. " of " .. e.count .. " at " .. pctText(c.pct) .. ".")
    end
  end
end

local STOCK_CRAFTED = 5 -- a crafted good added from Crafts starts here (Josh's 5 of each)

-- the targets (CraftSync.lua's copy; without it, this account's own)
local function stockTargets()
  if BavvbScanStockTargets then return BavvbScanStockTargets() end
  if type(BavvbScanDB.stockTargets) ~= "table" then
    BavvbScanDB.stockTargets, BavvbScanDB.stockSeedVersion = Core.stockSeed(), Core.STOCK_SEED_VERSION
  end
  if (BavvbScanDB.stockSeedVersion or 1) < Core.STOCK_SEED_VERSION then
    BavvbScanDB.stockSeedVersion = Core.upgradeTargets(BavvbScanDB.stockTargets, BavvbScanDB.stockSeedVersion)
  end
  return BavvbScanDB.stockTargets
end
local function craftedTarget(id)
  local e = stockTargets()[id]
  return e and e.k == "c" and (e.n or 0) > 0 and e.n or nil
end
-- sets one (CraftSync.lua sends it to the other account; without it, this account's own copy only)
local function setTarget(id, n, k, cover, auto)
  if BavvbScanTargetSet then return BavvbScanTargetSet(id, n, k, cover, auto) end
  local cur = stockTargets()[id]
  Core.mergeTarget(stockTargets(), { id = id, n = math.max(0, math.floor(n or 0)), k = k, t = math.max(time(), ((cur and cur.t) or 0) + 1),
    cover = cover, auto = auto or nil })
end

local function itemName(id)
  local fav = BavvbScanFavorites
  local it = fav and fav.items and fav.items[id]
  if it and it.name then return it.name end
  if GetItemInfo then local n = GetItemInfo(id); if n then return n end end
  return nil
end

-- The item named by a shift-clicked link or typed name (the recipe file's names), or nil.
local function itemFromText(text)
  text = text or ""
  local id = tonumber(text:match("item:(%d+)"))
  if id then return id end
  local want = text:gsub("^%s+", ""):gsub("%s+$", ""):lower()
  if want == "" then return nil end
  local fav = BavvbScanFavorites
  for i, it in pairs((fav and fav.items) or {}) do if it.name and it.name:lower() == want then return i end end
  return nil
end

-- A recipe in the recipe file that makes item `id` (one this character knows when there is one), or nil.
local function makerOf(fav, id)
  local best
  for rid, r in pairs(fav.recipes) do
    if r.product == id and (r.made or 0) > 0 then
      local k = knownFor(r.profession)
      if k and k.ids and k.ids[rid] then return rid, r end
      if not best or rid < best then best = rid end
    end
  end
  if best then return best, fav.recipes[best] end
  return nil
end

-- The Stock lines (FavCore.stockLines): need = Core.toBuy's result (the queue's reagents, which stock doesn't count).
local function stockLines(fav, need)
  local reserve = {}
  for _, part in ipairs({ need and need.buy or {}, need and need.vendor or {} }) do
    for _, l in ipairs(part) do reserve[l.item] = (reserve[l.item] or 0) + (l.need or 0) end
  end
  local mine = BavvbScanQueuedGoods()
  local function theirs(id) return BavvbScanPartnerQueued and BavvbScanPartnerQueued(id) or 0 end -- 2.45
  local targets = stockTargets()
  local needs = Core.coverNeeds(targets, function(id) local _, r = makerOf(fav, id) return r end)
  local lines = Core.stockLines(targets, stockCount, itemName,
    function(id) return reserve[id] end, function(id) return (mine[id] or 0) + theirs(id) end, needs)
  for _, l in ipairs(lines.c) do l.theirs = theirs(l.id) end
  return lines
end

-- What the queue still needs from a vendor (Shopping's "From a vendor" lines with Buy > 0), for VendorBuy.lua.
function BavvbScanVendorNeeds()
  local fav = BavvbScanFavorites
  if not fav or fav.format ~= "bavvbfav" or #BavvbScanShop().recipes == 0 then return {} end
  local res = prices(fav)
  local need = Core.toBuy(Core.shopping(fav, res.inter, BavvbScanShop().recipes, held), held)
  local out = {}
  for _, l in ipairs(need.vendor) do
    if l.buy > 0 then out[#out + 1] = { item = l.item, name = l.name, buy = l.buy } end
  end
  return out
end

-- The first queued recipe of the open profession that this character knows and the bags allow now (as many as they
-- allow, up to the queued count), else nil and why. Going down the queue, a recipe the bags don't allow yet but whose
-- missing crafted reagent (FavCore.makeFirst) the bags can make here comes back as that reagent's craft instead
-- (sub = true, forName = the queued recipe), enough to cover the queued count.
local function nextCraft(fav, prof, only) -- prof = the open profession (nil: closed); only = that queued recipe (2.32)
  local shop = BavvbScanShop()
  if #shop.recipes == 0 then return nil, "the queue is empty" end
  local list = shop.recipes
  if only then
    list = {}
    for _, e in ipairs(shop.recipes) do if e.id == only then list[1] = e end end
    if #list == 0 then return nil, "that recipe isn't queued" end
  end
  if not prof then return nil, "open the profession window to craft" end
  local known = knownFor(prof)
  local useKnown = known and known.matched > 0
  local inter = prices(fav).inter
  local here, elsewhere = 0, nil
  for _, e in ipairs(list) do
    local r = fav.recipes[e.id]
    if r and r.profession == prof and (not useKnown or known.ids[e.id]) then
      here = here + 1
      local can = Core.canMake(fav, e.id, bagCount)
      if can >= 1 then
        return { rid = e.id, name = r.name, n = math.min(can, e.count), count = e.count, rest = #shop.recipes - 1 }
      end
      for _, m in ipairs(Core.makeFirst(fav, inter, shop.recipes, e.id, held)) do
        if m.profession == prof and (not useKnown or known.ids[m.recipe]) then
          local n = math.min(m.crafts, Core.canMake(fav, m.recipe, bagCount))
          if n >= 1 then
            return { rid = m.recipe, name = m.recipeName, n = n, count = m.crafts, sub = true, forName = r.name, rest = #shop.recipes }
          end
        elseif m.profession ~= prof and not elsewhere then elsewhere = m end
      end
    end
  end
  if here == 0 then return nil, only and ("not known here or not " .. prof) or ("nothing queued for " .. prof) end
  -- bags short, but bags + mail would do (Josh, 2026-12-03: materials sat in the mail unnoticed): name what to pick up
  -- for the first such recipe, as much as its queued count needs
  for _, e in ipairs(list) do
    local r = fav.recipes[e.id]
    if r and r.profession == prof and (not useKnown or known.ids[e.id]) and Core.canMake(fav, e.id, held) >= 1 then
      local parts = {}
      for _, g in ipairs(r.reagents) do
        local short = g[2] * e.count - bagCount(g[1])
        local inMail = math.min(short, mailCount(g[1]))
        if inMail > 0 then parts[#parts + 1] = ((fav.items[g[1]] or {}).name or ("item " .. g[1])) .. " x" .. inMail end
      end
      if #parts > 0 then return nil, color(GOLD, "Reagents in your mailbox: " .. table.concat(parts, ", ")) end
    end
  end
  if elsewhere then return nil, color(GOLD, "Make " .. elsewhere.name .. " first (" .. elsewhere.profession .. ")") end
  return nil, "not enough reagents in your bags: see the reagents"
end

-- A crafted good's cover one craft up or down (Josh, 2026-12-12: steps of one craft)
local function stepCover(id, d)
  local e = stockTargets()[id]
  if not e then return end
  setTarget(id, e.n, "c", math.max(0, (e.cover or 0) + d), nil)
end

-- ---------- Restock (2.45, Josh 2026-12-30: "preset a target and then press a button to reup") ----------

-- The items a restock works with, for the other account's quick recount (CraftSync.lua): the crafted goods with a target,
-- their reagents, and the ingredients of the craftable ones. Targets are the same on both accounts.
function BavvbScanRestockItems()
  local fav, out = BavvbScanFavorites, {}
  if not (fav and fav.recipes) then return out end
  for id, e in pairs(stockTargets()) do
    if e.k == "c" and (e.n or 0) > 0 then
      out[id] = true
      local _, r = makerOf(fav, id)
      for _, g in ipairs(r and r.reagents or {}) do
        out[g[1]] = true
        local maker = fav.inter and fav.inter[g[1]]
        local m = maker and fav.recipes[maker.recipe]
        for _, sub in ipairs(m and m.reagents or {}) do out[sub[1]] = true end
      end
    end
  end
  return out
end
-- CraftSync.lua: works the queue out afresh, so its claims, buys and goods are current when the other account asks
function BavvbScanQueueRefresh()
  local fav = BavvbScanFavorites
  if not (fav and fav.format == "bavvbfav") then return end
  stockCache = {}
  shopping(fav, prices(fav))
end

local function ordinal(n)
  local t = n % 100
  if t >= 11 and t <= 13 then return n .. "th" end
  return n .. (({ "st", "nd", "rd" })[n % 10] or "th")
end

-- Tops every crafted good up to its target: target - held (both accounts) - already queued on either. Only recipes this
-- character knows. The most profitable next craft goes first; all of them walk on one set of supplies, after what the
-- queue already uses, and each stops at the last craft that keeps its Keep % (FavCore.walk). A good with no AH price is
-- left out unless Josh picked another exit for it. full = true (shift-click): the whole shortfall, whatever it makes.
-- Never lowers a queued count. Returns the headline and the lines for chat.
local function restock(full)
  local fav = BavvbScanFavorites
  if not (fav and fav.format == "bavvbfav") then return color(RED, "No recipe file (Favorites.lua): nothing to restock."), {} end
  stockCache = {}
  local shop = BavvbScanShop()
  local res = prices(fav)
  local _, _, need = shopping(fav, res)
  local lines = stockLines(fav, need).c
  if #lines == 0 then return "Restock: no crafted goods with a target yet (right-click a recipe in Crafts to add one).", {} end
  local todo, unknown, short = {}, {}, 0
  for _, l in ipairs(lines) do
    if l.short > 0 then
      short = short + 1
      local rid, r = makerOf(fav, l.id)
      local k = r and knownFor(r.profession)
      if not (k and k.ids and k.ids[rid]) then unknown[#unknown + 1] = l.name
      else
        local row, want = res.row(rid), shop.exits[rid]
        local used = Core.exitOf(row, want)
        local picked = want ~= nil and used ~= nil and used.name == want
        local noAH = false
        for _, x in ipairs(row.exits) do
          if x.name == "AH" and x.value == nil and (not picked or want == "AH") then noAH = true end
        end
        local value = not noAH and used and used.value or nil
        local first = recipeWalk(fav, res, rid).walk.next
        todo[#todo + 1] = { rid = rid, name = r.name, n = math.ceil(l.short / (r.made or 1) - 1e-9), value = value, noAH = noAH,
          profit = value and first and value - first or nil }
      end
    end
  end
  if short == 0 then return color(GREEN, "Restock: nothing to do, every crafted good is at its target (queued ones count)."), {} end
  table.sort(todo, function(a, b)
    if (a.profit ~= nil) ~= (b.profit ~= nil) then return a.profit ~= nil end
    if a.profit ~= b.profit then return a.profit > b.profit end
    return a.name < b.name
  end)
  local _, _, sup = queueWalk(fav, res)
  local crafts, recipes, queued, held = 0, 0, {}, {}
  for _, x in ipairs(todo) do
    local n = math.min(x.n, MAX_COUNT - (countOf(x.rid) or 0))
    local take, why = n, nil
    if not full then
      if x.value == nil then take, why = 0, x.noAH and "no AH price" or "no price to sell at"
      elseif n > 0 then
        local parts, pct = partsOf(fav, res, x.rid), pctOf(x.rid)
        local at = {}
        for id, s in pairs(sup) do at[id] = { s.i, s.off } end
        local w = Core.walk(parts, sup, { value = x.value, pct = pct, count = n, max = n })
        take = w.n or 0
        if take < n then
          -- the supplies back to before this recipe, then only the crafts it gets
          for id, s in pairs(sup) do s.i, s.off = at[id] and at[id][1] or 1, at[id] and at[id][2] or 0 end
          if take > 0 then Core.walk(parts, sup, { value = x.value, pct = pct, count = take, max = take }) end
          local which = take == 0 and "even the next one" or ("the " .. ordinal(take + 1))
          local ender = w.ender and itemName(w.ender) or "a reagent"
          why = w.reason == "listings" and ("not enough " .. ender .. " listed for " .. (take == 0 and "the next one" or which))
            or w.reason == "unpriced" and ("no price for " .. ender)
            or (which .. " is under your Keep " .. pctText(pct))
        end
      end
    end
    if take > 0 then
      queueAdd(x.rid, take, x.name)
      crafts, recipes = crafts + take, recipes + 1
      queued[#queued + 1] = x.name .. " x" .. take
    end
    if why then held[#held + 1] = x.name .. ": " .. take .. " of " .. x.n .. ", " .. why .. "." end
  end
  local out = {}
  if #queued > 0 then out[1] = "Queued " .. table.concat(queued, ", ") .. "." end
  for _, h in ipairs(held) do out[#out + 1] = color(AMBER, h) end
  if #unknown > 0 then
    out[#out + 1] = color(AMBER, "Not known by this character, left out: " .. table.concat(unknown, ", ") .. ". (If it knows them, open that profession once.)")
  end
  local head
  if crafts == 0 then head = color(AMBER, "Restock: nothing queued.")
  else head = color(GREEN, "Restock: queued " .. crafts .. (crafts == 1 and " craft" or " crafts") .. " (" .. recipes .. (recipes == 1 and " recipe" or " recipes") .. ").") end
  local left = #held + #unknown
  if left > 0 then head = head .. color(AMBER, " " .. left .. " held back or cut (reasons in chat).") end
  return head, out
end

-- Creates (or replaces) the list in Auctionator, through Auctionator's own API, with what is left to buy. Returns the
-- message, and true when it stopped to ask first (a queued recipe under its return: force = make it anyway).
-- full (2.32, Josh 2026-12-14: the cut used old price data, Cured Rugged Hide listed 50 of 65 while 95 were under the
-- max price): true = every queue line at its full Buy amount (shift-click Make list); an item ID = that reagent at its
-- full amount (the Queue's "List all n" button), kept until the next plain Make list.
-- Third result: how many items the list got, nil when none was made.
local fullItems = {}
local function makeList(force, full)
  if full == nil or full == false then fullItems = {} elseif full ~= true then fullItems[full] = true end
  local note, made
  local fav = BavvbScanFavorites
  local shop = BavvbScanShop()
  local api = Auctionator and Auctionator.API and Auctionator.API.v1
  if not api or not api.CreateShoppingList then
    note = color(RED, "Auctionator isn't loaded: enable it in the AddOns list.")
  elseif not fav or fav.format ~= "bavvbfav" then
    note = color(RED, "No recipe file (Favorites.lua): nothing to list.")
  else
    local res = prices(fav)
    local list, check, need = shopping(fav, res)
    local terms, capped = {}, 0
    -- 2.20 (Josh, 2026-12-12): Auctionator's max price only decides whether an item shows; buying N units then walks up
    -- the listings past it. So a capped line asks only for the units listed at or under its max price in the latest
    -- prices (your /bscan or the hourly data): fewer, or none, when the cheap part is thin. The queue's line comes first;
    -- Stock's line for the same item gets what is left under its own cap.
    local took, cut, none = {}, 0, {}
    local function add(name, item, want, cap, queueLine)
      local qty, short = want, false
      if cap and not (queueLine and (full == true or fullItems[item])) then
        local listings = listingsFor(res, item) -- 2.38: less what the other account's queue buys first
        local under = Core.unitsUnder(listings, cap)
        if under then
          local left = math.max(0, under - (took[item] or 0))
          if left < want then qty, short = left, true end
        end
      end
      if qty <= 0 then none[#none + 1] = name; return false end
      took[item] = (took[item] or 0) + qty
      if short then cut = cut + 1 end
      terms[#terms + 1] = Core.searchTermCapped(name, qty, cap)
      if cap then capped = capped + 1 end
      return true
    end
    -- in the Queue tab's order (Josh, 2026-12-13: the list should read like the Queue's reagents): by name
    local lines = {}
    for _, l in ipairs(need.buy) do if l.buy > 0 then lines[#lines + 1] = l end end
    table.sort(lines, function(a, b) return (a.name or "") < (b.name or "") end)
    for _, l in ipairs(lines) do add(l.name, l.item, l.buy, check.caps[l.item], true) end
    -- Stock materials short of their target, at the 7-day price at most (none = not listed); a separate line from the
    -- queue's for the same item, which keeps its own max price. Left out when the bar's Stock switch is off.
    local stocked = 0
    for _, l in ipairs(BavvbScanDB.listStock == false and {} or stockLines(fav, need).m) do
      local w = Core.week(BavvbScanApi, res.faction, l.id)
      if l.short > 0 and w and add(l.name, l.id, l.short, w) then stocked = stocked + 1 end
    end
    local under = underMargin(check)
    if #under > 0 and not force then
      return color(RED, table.concat(under, ", ") .. " under the margin. Make list again to include anyway."), true
    end
    local tail = ""
    if full == true then tail = tail .. " Full amounts (no cut)."
    elseif next(fullItems) then
      local names = {}
      for id in pairs(fullItems) do names[#names + 1] = itemName(id) or ("item " .. id) end
      table.sort(names)
      tail = tail .. " Full amount: " .. table.concat(names, ", ") .. "."
    end
    if cut > 0 then tail = tail .. " " .. cut .. " cut to what's listed under the max price (shift-click: full amounts)." end
    if #none > 0 then tail = tail .. color(AMBER, " Nothing listed under the max price: " .. table.concat(none, ", ") .. ".") end
    if #terms == 0 then
      note = (#none > 0 and color(AMBER, "Nothing to buy at or under the max prices right now.") or color(GREEN, BavvbScanDB.listStock == false and "Nothing left to buy: you hold everything the queue needs (Stock is off)." or "Nothing left to buy: you hold everything the queue and Stock need (or Stock's short items have no 7-day price).")) .. tail
    else
      local ok, err = pcall(api.CreateShoppingList, "BavvbScan", shop.name, terms)
      if ok then
        made = #terms
        note = color(GREEN, 'Made "' .. shop.name .. '" in Auctionator: ' .. #terms .. (#terms == 1 and " item" or " items") .. ", " .. capped .. " with a max price"
          .. (stocked > 0 and (", " .. stocked .. " for Stock") or "") .. ".") .. tail
      else
        note = color(RED, "Auctionator refused the list: " .. tostring(err))
      end
    end
  end
  return note, nil, made
end

-- A plain list (2.34, Josh 2026-12-15: "a raw Auctionator shopping list of my reagents so I can manually purchase the
-- quantity", meaning the Stock tab's raw materials): every Stock material short of its target, at the full shortfall,
-- no max price, no cut to what's listed, no queue lines. Works whatever Settings' "Add Stock shortfall to the list" says
-- (that switch is Make list's). Its own list, "<list name> raw", so the Make list one is kept.
local function rawList()
  local fav = BavvbScanFavorites
  local api = Auctionator and Auctionator.API and Auctionator.API.v1
  if not api or not api.CreateShoppingList then return color(RED, "Auctionator isn't loaded: enable it in the AddOns list.") end
  if not fav or fav.format ~= "bavvbfav" then return color(RED, "No recipe file (Favorites.lua): nothing to list.") end
  local res = prices(fav)
  local _, _, need = shopping(fav, res)
  local terms = {}
  for _, l in ipairs(stockLines(fav, need).m) do
    if l.short > 0 then terms[#terms + 1] = Core.searchTerm(l.name, l.short) end
  end
  if #terms == 0 then return color(GREEN, "Nothing to buy: every Stock material is at its target.") end
  local name = BavvbScanShop().name .. " raw"
  local ok, err = pcall(api.CreateShoppingList, "BavvbScan", name, terms)
  if not ok then return color(RED, "Auctionator refused the list: " .. tostring(err)) end
  return color(GREEN, 'Made "' .. name .. '" in Auctionator: ' .. #terms .. (#terms == 1 and " material" or " materials") .. " short of target, full amounts, no max prices.")
end

-- ---------- the new window's Crafts list (2.30, UI overhaul step 2) ----------
-- One profession's recipes with the exit used, cost and profit at the cheaper of stock or buying (stockChoice), what one
-- craft sells for (the exit's value, after the AH cut), return on cost, sold/day, star / known / queued. opts: search
-- (lower case), profitable, unknown (unknown recipes too), starOnly, exit (only that exit), quality (only products of that
-- rarity; the third result counts products whose rarity is still loading), keep (always listed),
-- sort = { key, desc }. Starred rows first; blanks
-- last. Transmutes are left out (as in the old window).
local CRAFT_SORTS = {
  name = function(x) return x.name end, cost = function(x) return x.cost end, revenue = function(x) return x.revenue end,
  market = function(x) return x.mktCost end, vsmkt = function(x) return x.vsMkt end,
  profit = function(x) return x.profit end, ret = function(x) return x.ret end, ours = function(x) return x.ours end,
  exit = function(x) return x.used and x.used.name end,
}
local queueTotals -- below
-- One recipe's row (the Crafts list's item, and the card's: 2.32, the Queue opens it in place). opts: res, star,
-- known, cheap = leave sold/day and the spike to the caller (the list adds them only for rows it keeps).
function M.craftItem(fav, rid, opts)
  opts = opts or {}
  local res = opts.res or prices(fav)
  local r = fav.recipes[rid]
  local row = res.row(rid)
  local used, names = Core.exitOf(row, BavvbScanShop().exits[rid])
  local rw = recipeWalk(fav, res, rid, false)
  local cost = rw.walk.next
  local revenue = used and used.value
  local profit = (revenue and cost) and (revenue - cost) or nil
  local mktCost = rw.market
  local mktProfit = (revenue and mktCost) and (revenue - mktCost) or nil
  local vsMkt = (cost and mktCost and mktCost > 0) and (cost / mktCost - 1) or nil
  local star = opts.star
  if star == nil then local _, _, stars = settings(); star = stars[rid] and true or false end
  local known = opts.known
  if known == nil then local k = knownFor(r.profession); known = k and k.ids[rid] or false end
  local x = { rid = rid, name = r.name, product = r.product, row = row, used = used, names = names,
    cost = cost, revenue = revenue, profit = profit, ret = (profit and cost and cost > 0) and profit / cost or nil,
    mktCost = mktCost, mktProfit = mktProfit, vsMkt = vsMkt, inv = cost and mktCost and cost < mktCost - 0.5, rw = rw,
    star = star, known = known, queued = countOf(rid) }
  if not opts.cheap then
    x.ours, x.tsm = Core.sold(BavvbScanApi, res.faction, r.product)
    x.spike = Core.spike(row, Core.week(BavvbScanApi, res.faction, r.product))
  end
  return x
end

-- The rarity of an item from the game (0 poor .. 5 legendary), for the Rarity filter (2.44, Josh 2026-12-26). Items the
-- client hasn't seen yet give nil: they are asked for once, and M.qualityLoaded says when an answer is one of them.
local qualityAsked = {}
function M.quality(id)
  if not id then return nil end
  local q
  if C_Item and C_Item.GetItemQualityByID then local ok, v = pcall(C_Item.GetItemQualityByID, id); if ok then q = v end end
  if q == nil and qualityAsked[id] == nil and C_Item and C_Item.RequestLoadItemDataByID then
    qualityAsked[id] = "waiting"
    pcall(C_Item.RequestLoadItemDataByID, id)
  end
  return q, q == nil and qualityAsked[id] == "waiting"
end
function M.qualityLoaded(id)
  if qualityAsked[id] ~= "waiting" then return false end
  qualityAsked[id] = "done"
  return true
end

local function craftRows(fav, prof, opts)
  opts = opts or {}
  local res = prices(fav)
  -- 2.32 (Josh, 2026-12-14, reversing 12-13's queued averages): every row is the next craft at its cheapest (your
  -- units first at what you paid, then the cheapest listings), the same figure as its reagent lines
  local _, _, stars = settings()
  local known = prof and knownFor(prof)
  local useKnown = known and known.matched > 0 and not opts.unknown
  local search = opts.search or ""
  local out, loading = {}, 0
  for rid, r in pairs(fav.recipes) do
    if r.profession == prof and not r.name:find("^Transmute") then
      local isKnown = known and known.ids[rid] or false
      local star = stars[rid] and true or false
      -- opts.keep (the selected recipe) is listed whatever the filters (2.32: opened from the Queue's Details)
      if rid == opts.keep or ((search == "" or string.find(r.name:lower(), search, 1, true)) and (star or not useKnown or isKnown)
        and (not opts.starOnly or star)) then
        local rarityOk = not opts.quality or rid == opts.keep
        if not rarityOk then
          local q, waiting = M.quality(r.product)
          rarityOk = q == opts.quality
          if waiting then loading = loading + 1 end
        end
        local x = rarityOk and M.craftItem(fav, rid, { res = res, star = star, known = isKnown, cheap = true })
        -- opts.keep: the recipe selected in the new window stays listed whatever its profit (Josh, 2026-12-13: switching
        -- its exit dropped it from a Profitable list, and the panel with it)
        local exitOk = not opts.exit or rid == opts.keep or (x and x.used and x.used.name == opts.exit) -- the Exit filter (2.30)
        if x and exitOk and (star or rid == opts.keep or not opts.profitable or (x.profit and x.profit > 0)) then
          x.ours, x.tsm = Core.sold(BavvbScanApi, res.faction, r.product)
          x.spike = Core.spike(x.row, Core.week(BavvbScanApi, res.faction, r.product)) -- the AH price a likely spike
          out[#out + 1] = x
        end
      end
    end
  end
  local sort = opts.sort or { key = "profit", desc = true }
  local get = CRAFT_SORTS[sort.key] or CRAFT_SORTS.profit
  table.sort(out, function(a, b)
    if a.star ~= b.star then return a.star end
    local x, y = get(a), get(b)
    if x == nil and y == nil then return a.name < b.name end
    if x == nil then return false end
    if y == nil then return true end
    if x == y then return a.name < b.name end
    if sort.desc then return x > y end
    return x < y
  end)
  return out, res, loading
end

-- ---------- the new window's Queue (2.30, UI overhaul step 4) ----------
-- The whole queue at a glance (Josh, 2026-12-12: "not being able to immediately and clearly see costs, revenue,
-- profit"): revenue (each recipe's exit value x crafts, after the AH cut), cost at what the queue's amounts cost
-- (market), what your inventory saves (units used from stock at what you paid, as the Shopping tab's "with your stock"),
-- profit both ways, and the worst case paying every max price. Plus everything shopping() returns.
queueTotals = function(fav)
  local res = prices(fav)
  local list, check, need, qprice, depth, inv = shopping(fav, res)
  local shop = BavvbScanShop()
  -- 2.32: Your cost = the queued crafts walked one by one (stock at what you paid, the rest at depth), so each recipe
  -- row is its own crafts and the rows add up to the card; market = everything bought (at depth), for comparison
  local revenue, market, cost, worst, unpriced = 0, 0, 0, 0, 0
  for _, e in ipairs(shop.recipes) do
    local c = check.recipes[e.id]
    local w = c and c.walk
    if c and c.value and c.cost and w and w.cost then
      revenue = revenue + e.count * c.value
      market = market + e.count * c.cost
      cost = cost + w.cost
      worst = worst + (w.worst or w.cost)
    else unpriced = unpriced + 1 end
  end
  local saved, byRecipe = inv.saved, inv.byRecipe
  return { revenue = revenue, market = market, saved = saved, savedBy = byRecipe, cost = cost, profit = revenue - cost,
    marketProfit = revenue - market, worst = revenue - worst, floor = revenue - worst, unpriced = unpriced,
    list = list, check = check, need = need, qprice = qprice, depth = depth, res = res }
end

-- ---------- exposed ----------

function M.resetStock() stockCache = {} end -- held counts are read afresh (a refresh, bags, a sale)
M.DEFAULT_LIST = DEFAULT_LIST
M.GOLD = GOLD
M.GREY = GREY
M.GREEN = GREEN
M.RED = RED
M.AMBER = AMBER
M.color = color
M.say = say
M.money = money
M.profitText = profitText
M.qtyText = qtyText
M.perDay = perDay
M.clock = clock
M.exitShort = exitShort
M.priced = priced
M.SOURCE = SOURCE
M.pctText = pctText
M.parsePct = parsePct
M.settings = settings
M.guid = guid
M.countOf = countOf
M.clampCount = clampCount
M.queueAdd = queueAdd
M.queueSet = queueSet
M.queueMove = queueMove
M.queueRemove = queueRemove
M.bagCount = bagCount
M.stockCount = stockCount
M.reserved = reserved
M.mailCount = mailCount
M.held = held
M.professionName = professionName
M.readKnown = readKnown
M.knownFor = knownFor
M.now = now
M.castTime = castTime
M.perCraft = perCraft
M.duration = duration
M.castLeft = castLeft
M.measured = measured
M.prices = prices
M.stockChoice = stockChoice
M.whereHeld = whereHeld
M.fromStock = fromStock
M.shopping = shopping
M.underMargin = underMargin
M.STOCK_CRAFTED = STOCK_CRAFTED
M.stockTargets = stockTargets
M.craftedTarget = craftedTarget
M.setTarget = setTarget
M.itemName = itemName
M.itemFromText = itemFromText
M.makerOf = makerOf
M.stockLines = stockLines
M.nextCraft = nextCraft
M.stepCover = stepCover
M.restock = restock
M.makeList = makeList
M.rawList = rawList
M.craftRows = craftRows
M.queueTotals = queueTotals
M.recipeWalk = recipeWalk
M.bandsFor = bandsFor
M.pctOf = pctOf
-- the full walk of a Crafts row (good for N, max prices), worked out when first shown
function M.fullWalk(fav, rid) return recipeWalk(fav, prices(fav), rid, true) end
