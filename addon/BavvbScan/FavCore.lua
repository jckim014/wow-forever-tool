-- BavvbScan favorites: the price math behind the in-game favorites panel (FavPanel.lua). Pure Lua (no WoW API), so the
-- shuffle app's tests run it next to the app's own model (app/src/ingame/parity.test.ts) and require the same numbers.
--
-- Inputs:
--   BavvbScanFavorites  (Favorites.lua, written by the shuffle app: favorites, recipes, settings already applied)
--   BavvbScanDB.scan    (this character's latest /bscan, live in memory from the moment it is saved)
--   BavvbScanApi        (ApiPrices.lua, written by the hourly PC sync: newest API prices per faction)
-- The rules are the shuffle app's (CLAUDE.md, Model): reagent price = custom, else vendor buy price (only exported when
-- that setting is on; older files only carry it then), else imported; selling price = custom, else imported; imported = the scan or the hourly API
-- price, the newer of the two winning per item where both have it (a tie goes to the scan). Money in copper; nil =
-- unpriced, never zero.

local C = {}
BavvbScanFavCore = C

C.CHEAPEST_SHARE = 0.15
C.ANCHOR_SHARE = 0.05
C.WALL_CUTOFF = 5

-- Python's round(): half to even (as the app's roundHalfEven).
local function rhe(x)
  local r = math.floor(x + 0.5)
  if math.abs(x % 1) == 0.5 and r % 2 ~= 0 then r = r - 1 end
  return r
end
C.roundHalfEven = rhe

-- "count:stackBuyout,..." -> p1 lowest, p2 unit-weighted median, p3 average of the cheapest 15% of units after the
-- wall cutoff (the app's pricesFromUnits). nil when the string has no listing with a buyout.
function C.summarize(s)
  local xs, units = {}, 0
  for count, buyout in string.gmatch(s, "(%d+):(%d+)") do
    count, buyout = tonumber(count), tonumber(buyout)
    if count > 0 and buyout > 0 then
      xs[#xs + 1] = { buyout / count, count }
      units = units + count
    end
  end
  if #xs == 0 then return nil end
  table.sort(xs, function(a, b) return a[1] < b[1] end)
  local acc, med = 0, xs[#xs][1]
  for _, x in ipairs(xs) do
    acc = acc + x[2]
    if acc >= units / 2 then med = x[1]; break end
  end
  local atShare = math.max(1, C.ANCHOR_SHARE * units)
  acc = 0
  local anchor = xs[#xs][1]
  for _, x in ipairs(xs) do
    acc = acc + x[2]
    if acc >= atShare then anchor = x[1]; break end
  end
  local keptUnits = 0
  for _, x in ipairs(xs) do if x[1] <= C.WALL_CUTOFF * anchor then keptUnits = keptUnits + x[2] end end
  local need = math.max(1, C.CHEAPEST_SHARE * keptUnits)
  local took, sum = 0, 0
  for _, x in ipairs(xs) do
    if x[1] <= C.WALL_CUTOFF * anchor then
      local take = math.min(x[2], need - took)
      sum = sum + x[1] * take
      took = took + take
      if took >= need then break end
    end
  end
  return rhe(xs[1][1]), rhe(med), rhe(sum / took)
end

-- ---------- reagent prices: the listings a buyer would really pay (Josh, 2026-12-12) ----------
-- For crafting costs only (sale prices keep C.summarize, as the app): besides the wall above (over WALL_CUTOFF x the
-- anchor), units priced under LOW_CUT x the anchor are left out, so a few severely underpriced listings can't pull a
-- reagent's cost down. The anchor is the price at the cheapest 5% of units, so this only ever drops under 5% of them.
C.LOW_CUT = 0.5

-- "count:stackBuyout,..." -> the listings between the two cuts, cheapest first ({ unit price, units }), and their units.
function C.ladder(s)
  local xs, units = {}, 0
  for count, buyout in string.gmatch(s or "", "(%d+):(%d+)") do
    count, buyout = tonumber(count), tonumber(buyout)
    if count > 0 and buyout > 0 then
      xs[#xs + 1] = { buyout / count, count }
      units = units + count
    end
  end
  if #xs == 0 then return nil, 0 end
  table.sort(xs, function(a, b) return a[1] < b[1] end)
  local atShare = math.max(1, C.ANCHOR_SHARE * units)
  local acc, anchor = 0, xs[#xs][1]
  for _, x in ipairs(xs) do
    acc = acc + x[2]
    if acc >= atShare then anchor = x[1]; break end
  end
  local out, kept = {}, 0
  for _, x in ipairs(xs) do
    if x[1] >= C.LOW_CUT * anchor and x[1] <= C.WALL_CUTOFF * anchor then
      out[#out + 1] = x
      kept = kept + x[2]
    end
  end
  return out, kept
end

-- The listings ("count:stackBuyout,...") with the cheapest `n` units a buyer would take left out (2.38, Josh
-- 2026-12-20: the other account's queue buys them first): taken from the listings between the cuts, cheapest first
-- (a stack partly; cheap outliers under the cut stay, as no buyer's walk takes them). Same string form back.
function C.skipCheapest(s, n)
  if not s or not n or n <= 0 then return s end
  local xs = C.ladder(s)
  if not xs then return s end
  local low = xs[1][1]
  local all = {}
  for count, buyout in string.gmatch(s, "(%d+):(%d+)") do
    count, buyout = tonumber(count), tonumber(buyout)
    if count > 0 and buyout > 0 then all[#all + 1] = { buyout / count, count } end
  end
  table.sort(all, function(a, b) return a[1] < b[1] end)
  local left, out = n, {}
  for _, x in ipairs(all) do
    local count = x[2]
    if left > 0 and x[1] >= low then
      local k = math.min(count, left)
      count, left = count - k, left - k
    end
    if count > 0 then out[#out + 1] = string.format("%d:%d", count, math.floor(x[1] * count + 0.5)) end
  end
  return table.concat(out, ",")
end

-- Units listed at a unit price of at most `cap` (2.20, Josh 2026-12-12: Auctionator's max price only decides whether
-- an item shows; buying N units walks up the listings past it). Every listing counts, cheap outliers too (they can be
-- bought). nil when there are no listings to count.
function C.unitsUnder(s, cap)
  if not (s and cap) then return nil end
  local n, any = 0, false
  for count, buyout in string.gmatch(s, "(%d+):(%d+)") do
    count, buyout = tonumber(count), tonumber(buyout)
    if count > 0 and buyout > 0 then
      any = true
      if buyout / count <= cap then n = n + count end
    end
  end
  return any and n or nil
end

-- A list quantity cut to the units listed under its max price: want, or fewer; `listings` = the item's listings
-- ("count:buyout,..."), nil = not known (then want as it is). Returns qty, cut (true when fewer than want).
function C.capQuantity(want, cap, listings)
  local under = C.unitsUnder(listings, cap)
  if not under or under >= want then return want, false end
  return under, true
end

-- The three price columns from the listings between the cuts: lowest, unit-weighted median, average of the cheapest
-- 15% of units. nil when nothing is listed.
function C.reagentSummary(s)
  local xs, units = C.ladder(s)
  if not xs or units <= 0 then return nil end
  local acc, med = 0, xs[#xs][1]
  for _, x in ipairs(xs) do
    acc = acc + x[2]
    if acc >= units / 2 then med = x[1]; break end
  end
  local need = math.max(1, C.CHEAPEST_SHARE * units)
  local took, sum = 0, 0
  for _, x in ipairs(xs) do
    local take = math.min(x[2], need - took)
    sum = sum + x[1] * take
    took = took + take
    if took >= need then break end
  end
  return rhe(xs[1][1]), rhe(med), rhe(sum / took)
end

-- What buying `n` units costs, walking up the listings between the cuts: { each = average copper per unit, last = the
-- dearest unit's price, listed = units between the cuts, short = units missing (priced at the dearest listing) }.
-- nil when nothing is listed.
function C.depth(s, n)
  local xs, units = C.ladder(s)
  if not xs or units <= 0 or not n or n <= 0 then return nil end
  local took, sum, last = 0, 0, xs[1][1]
  for _, x in ipairs(xs) do
    local take = math.min(x[2], n - took)
    if take <= 0 then break end
    sum = sum + x[1] * take
    took = took + take
    last = x[1]
  end
  local short = math.max(0, n - took)
  if short > 0 then last = xs[#xs][1]; sum = sum + short * last end
  return { each = sum / n, last = last, listed = units, short = short }
end

local function column(a, b, c, col)
  local v = col == 1 and a or col == 2 and b or c
  if v == nil or v == 0 then return nil end
  return v
end

-- A price lookup for one character: price(id) -> { reagent, reagentSource, selling, sellingSource, imported,
-- importedSource } with sources "custom" / "vendor" / "scan" / "api". Plus book.scanTime / book.apiTime (Unix s or nil)
-- and book.listings(id) = the listings behind an AH reagent price ("count:buyout,..." from the scan or ApiPrices.lua's
-- `ladder`, whichever gave the price), for the queue's prices at depth (C.queuePrices). The reagent price from listings
-- leaves out the cheap outliers (C.reagentSummary, Josh 2026-12-12); the selling price doesn't.
function C.priceBook(fav, scan, api, faction)
  local s = fav.settings
  local scanItems = s.useImports and scan and scan.faction == faction and scan.items or nil
  local apiF = s.useApi and api and api[faction] or nil
  local scanTime = scanItems and scan.time or nil
  local apiNewer = apiF ~= nil and (scanTime == nil or apiF.t > scanTime)

  local function fromScan(id)
    local str = scanItems and scanItems[id]
    if not str then return nil end
    local a, b, c = C.summarize(str)
    if not a then return nil end
    local ra, rb, rc = C.reagentSummary(str)
    return column(a, b, c, s.column), ra and column(ra, rb, rc, s.column) or nil, str
  end
  local function fromApi(id)
    local str = apiF and apiF.items[id]
    if not str then return nil end
    local a, b, c = string.match(str, "^(%d*):(%d*):(%d*)$")
    local v = column(tonumber(a), tonumber(b), tonumber(c), s.column)
    local lad = apiF.ladder and apiF.ladder[id]
    if lad then
      local ra, rb, rc = C.reagentSummary(lad)
      if ra then return v, column(ra, rb, rc, s.column), lad end
    end
    return v, nil, nil
  end

  local listings = {}
  local price = C.priceRule(fav, function(id)
    local sv, sr, sl = fromScan(id)
    local av, ar, al = fromApi(id)
    if av and (apiNewer or not sv) then listings[id] = al; return av, "api", ar
    elseif sv then listings[id] = sl; return sv, "scan", sr end
  end)

  return { price = price, scanTime = scanTime, apiTime = apiF and apiF.t or nil, faction = faction,
    listings = function(id) price(id); return listings[id] end }
end

-- The app's price rule over any imported price: `imported(id)` -> copper, source, and optionally the reagent price
-- from the listings with the cheap outliers left out (used for the reagent price when given), or nil. Returns price(id) as
-- C.priceBook's (cached per item). Shared by priceBook and the cost history, so both use the same rule.
function C.priceRule(fav, imported)
  local s = fav.settings
  local cache = {}
  return function(id)
    local p = cache[id]
    if p then return p end
    local it = fav.items[id] or {}
    local imp, impSrc, impReagent = imported(id)
    p = { imported = imp, importedSource = impSrc }
    if it.typed then p.reagent, p.reagentSource = it.typed, "custom"
    elseif it.vendor and s.useVendorBuy ~= false then p.reagent, p.reagentSource = it.vendor, "vendor"
    elseif imp then p.reagent, p.reagentSource, p.fromListings = impReagent or imp, impSrc, impReagent ~= nil end
    if it.typed then p.selling, p.sellingSource = it.typed, "custom"
    elseif imp then p.selling, p.sellingSource = imp, impSrc end
    cache[id] = p
    return p
  end
end

local function has(list, v)
  for _, x in ipairs(list) do if x == v then return true end end
  return false
end

-- Every craftable reagent's buy / craft / best cost and source ("Craft" / "Buy"), as the app's intermediates.
-- `buyMade` (the window's "Crafted reagents: buy them" switch, Josh 2026-12-05): no reagent is crafted, as if Allow
-- crafting were off for all of them, so costs, profits, the list and its max prices all use the buy price; such rows
-- carry bought = true.
function C.intermediates(fav, price, buyMade)
  local out, resolve = C.lazyIntermediates(fav, price, buyMade)
  for id in pairs(fav.inter) do resolve(id) end
  return setmetatable(out, nil)
end

-- The same table, filled in only as it is read (out[id] resolves that intermediate and what it needs): for the cost
-- history, which costs one recipe at a time. Returns out, resolve.
function C.lazyIntermediates(fav, price, buyMade)
  local out = {}
  local resolve
  setmetatable(out, { __index = function(_, id)
    if fav.inter[id] == nil then return nil end
    resolve(id)
    return rawget(out, id)
  end })
  function resolve(id)
    local r = rawget(out, id)
    if r then return r.best end
    local row = fav.inter[id]
    local rec = fav.recipes[row.recipe]
    local buy = price(id).reagent
    local craft
    if row.craft and not buyMade then
      local sum, priced = 0, true
      for j, g in ipairs(rec.reagents) do
        local unit
        if fav.inter[g[1]] and not has(row.breaks, j) then unit = resolve(g[1]) else unit = price(g[1]).reagent end
        if unit == nil then priced = false else sum = sum + g[2] * unit end
      end
      if priced then craft = sum / rec.made end
    end
    local best
    if craft == nil then best = buy elseif buy == nil then best = craft else best = math.min(buy, craft) end
    local source
    if best ~= nil then source = (craft ~= nil and (buy == nil or craft < buy)) and "Craft" or "Buy" end
    rawset(out, id, { buy = buy, craft = craft, best = best, source = source, bought = (buyMade and row.craft) or nil })
    return best
  end
  return out, resolve
end

-- What one unit would cost to craft, ignoring Allow crafting (display only; the app's potentialCraft).
local function potentialCraft(fav, inter, price, id)
  local row = fav.inter[id]
  local rec = fav.recipes[row.recipe]
  local sum = 0
  for j, g in ipairs(rec.reagents) do
    local unit
    if inter[g[1]] and not has(row.breaks, j) then unit = inter[g[1]].best else unit = price(g[1]).reagent end
    if unit == nil then return nil end
    sum = sum + g[2] * unit
  end
  return sum / rec.made
end

local function sub(a, b) if a == nil or b == nil then return nil end return a - b end

-- One favorite recipe: costs, the three exits and the best one (the app's computeRecipe), plus the cost breakdown
-- (the app's recipeDetail lines). `inter` from C.intermediates.
function C.recipe(fav, price, inter, rid)
  local r = fav.recipes[rid]
  local item = fav.items[r.product] or {}
  local q = r.made
  local cut = 1 - fav.settings.ahCut
  local row = { id = rid, name = r.name, profession = r.profession, product = r.product, made = q }

  row.vendorValue = item.sell and rhe(item.sell * q) or nil

  local buyAll, cheapest = 0, 0
  local lines = {}
  for _, g in ipairs(r.reagents) do
    local id, qty = g[1], g[2]
    local own = price(id)
    local maker = fav.inter[id]
    local used = r.chains and maker and inter[id] or nil
    local unit
    if used then unit = used.best else unit = own.reagent end
    if own.reagent == nil or buyAll == nil then buyAll = nil else buyAll = buyAll + qty * own.reagent end
    if unit == nil or cheapest == nil then cheapest = nil else cheapest = cheapest + qty * unit end
    local crafted = used ~= nil and used.source == "Craft"
    local line = { item = id, name = (fav.items[id] or {}).name, qty = qty, unit = unit, total = unit and qty * unit or nil,
      source = crafted and "craft" or own.reagentSource, buyUnit = own.reagent, buySource = own.reagentSource }
    if maker then
      local mrec = fav.recipes[maker.recipe]
      local each = potentialCraft(fav, inter, price, id)
      line.craft = { recipe = mrec.name, profession = mrec.profession, made = mrec.made, used = crafted,
        cost = each and qty * each or nil,
        off = (not r.chains) and "recipe" or (not maker.craft) and "item" or (inter[id] and inter[id].bought) and "setting" or nil, lines = {} }
      for j, s in ipairs(mrec.reagents) do
        local subRow = (not has(maker.breaks, j)) and inter[s[1]] or nil
        local subUnit
        if subRow then subUnit = subRow.best else subUnit = price(s[1]).reagent end
        local sq = qty * s[2] / mrec.made
        line.craft.lines[#line.craft.lines + 1] = { item = s[1], name = (fav.items[s[1]] or {}).name, qty = sq, unit = subUnit,
          total = subUnit and sq * subUnit or nil,
          source = (subRow and subRow.source == "Craft") and "craft" or price(s[1]).reagentSource }
      end
    end
    lines[#lines + 1] = line
  end
  row.buyAll, row.cheapest, row.lines = buyAll, cheapest, lines

  -- disenchant
  local band = item.de and fav.bands[item.de] or nil
  if band then
    local withChance, priced, value = 0, 0, 0
    local mats = {}
    for _, m in ipairs(band.results) do
      local w = (m[2] or 0) * (m[3] or 0)
      local p = m[1] ~= 0 and price(m[1]) or nil
      local sp = p and p.selling or nil
      if w > 0 then
        withChance = withChance + 1
        if sp then priced = priced + 1 end
      end
      value = value + w * (sp or 0)
      mats[#mats + 1] = { item = m[1], name = (fav.items[m[1]] or {}).name, chance = m[2], avg = m[3], price = sp, source = p and p.sellingSource }
    end
    if priced < withChance then value = nil end
    row.deBand = band.band
    row.deMaterials = mats
    row.deValue = value and value * q * cut or nil
  end

  -- auction house (0 = unpriced); a product that binds on pickup can't be listed
  local pp = price(r.product)
  local ahPrice = pp.selling
  if ahPrice == 0 then ahPrice = nil end
  row.ahPrice, row.ahSource = ahPrice, ahPrice and pp.sellingSource or nil
  row.ahApplies = item.bind ~= "pickup"
  row.ahValue = (ahPrice and row.ahApplies) and ahPrice * q * cut or nil

  -- best exit: highest priced value; ties go to the earlier exit (Vendor, Disenchant, AH)
  local exits = {}
  if row.vendorValue then exits[#exits + 1] = { name = "Vendor", value = row.vendorValue } end
  if band then exits[#exits + 1] = { name = "Disenchant", value = row.deValue } end
  if row.ahApplies then exits[#exits + 1] = { name = "AH", value = row.ahValue } end
  local best
  row.unpriced = {}
  for _, e in ipairs(exits) do
    e.profit = sub(e.value, cheapest)
    if e.value ~= nil and (best == nil or e.value > best.value) then best = e end
    if e.name ~= "Vendor" and e.value == nil then row.unpriced[#row.unpriced + 1] = e.name == "Disenchant" and "DE" or e.name end
  end
  if best then best.isBest = true end
  row.exits = exits
  row.bestExitName = best and best.name or nil
  row.bestValue = best and best.value or nil
  row.profitBest = sub(row.bestValue, cheapest)
  return row
end

-- Every favorite, in the app's groups and order. `profession` (optional) keeps only that profession's recipes;
-- groups left empty are dropped. Returns { groups = { { name, rows } }, book }.
function C.compute(fav, scan, api, faction, profession)
  local book = C.priceBook(fav, scan, api, faction)
  local inter = C.intermediates(fav, book.price)
  local groups = {}
  for _, g in ipairs(fav.groups) do
    local rows = {}
    for _, rid in ipairs(g.recipes) do
      local r = fav.recipes[rid]
      if r and (not profession or r.profession == profession) then rows[#rows + 1] = C.recipe(fav, book.price, inter, rid) end
    end
    if #rows > 0 then groups[#groups + 1] = { name = g.name, rows = rows } end
  end
  return { groups = groups, book = book, inter = inter }
end

-- Units sold per day of an item on a faction, from ApiPrices.lua's `sold` table ("ours:tsm"): ours = our 7-day
-- estimate on that faction's house, tsm = TSM's region figure. Either can be nil.
function C.sold(api, faction, id)
  local f = api and api[faction]
  local s = f and f.sold and f.sold[id]
  if not s then return nil, nil end
  local a, b = string.match(s, "^([%d%.]*):([%d%.]*)")
  return tonumber(a), tonumber(b)
end

-- The item's 7-day price on a faction (middle of the hourly cheapest 15% over 7 days; ApiPrices.lua's week table,
-- written by the sync since 2026-12-04), or nil.
function C.week(api, faction, id)
  local f = api and api[faction]
  local w = f and f.week and f.week[id]
  return (w and w > 0) and w or nil
end

-- A product whose AH price now is a spike (Josh, 2026-12-04: buyouts lift the cheapest 15% far above normal and made
-- recipes look profitable): the price used is SPIKE x its 7-day price or more. Returns { ratio, week, profit = the
-- AH exit's profit at the 7-day price (nil when the AH exit doesn't apply or isn't priced) }, else nil. Display only:
-- nothing is worked out from the 7-day price. A custom price is never flagged.
C.SPIKE = 1.5
function C.spike(row, week)
  if not (row and row.ahPrice and week and row.ahSource ~= "custom") then return nil end
  local ratio = row.ahPrice / week
  if ratio < C.SPIKE then return nil end
  local profit
  if row.ahValue and row.cheapest then profit = row.ahValue * week / row.ahPrice - row.cheapest end
  return { ratio = ratio, week = week, profit = profit }
end

-- ---------- 7-day crafting cost (Josh, 2026-12-11) ----------
-- Is making a recipe cheap now compared with the past week (to craft ahead and stock up)? ApiPrices.lua's `hourly`
-- table (written by the sync) has each reagent's hourly price (cheapest 15%) on the faction's house over 7 days:
-- `hours = "t1,t2,..."` and `hourly = { [id] = "c1,c2,,c4" }` aligned to them (blank = no price; the sync carries a
-- price forward up to 3 hours). The recipe's cost is worked out for every hour with the same rules as now (custom and
-- vendor prices, buy or craft each intermediate, Use chains, the make/buy switch), only the imported price being that
-- hour's; then avg = mean over the priced hours, low = their 10th percentile (Josh: not the single cheapest hour).
C.HISTORY_MIN_HOURS = 24
C.HISTORY_LOW = 0.1

-- Parsed hourly data of a faction, cached on the faction table: { times = {..}, at = function(id) -> array or nil }.
function C.hourlyData(api, faction)
  local f = api and api[faction]
  if not (f and f.hours and f.hourly) then return nil end
  if f._hd then return f._hd end
  local times = {}
  for x in string.gmatch(f.hours, "[^,]+") do times[#times + 1] = tonumber(x) end
  local parsed = {}
  local function at(id)
    local a = parsed[id]
    if a ~= nil then return a or nil end
    local str = f.hourly[id]
    if not str then parsed[id] = false; return nil end
    a = {}
    local i = 0
    for x in string.gmatch(str .. ",", "([^,]*),") do
      i = i + 1
      local v = tonumber(x)
      if v and v > 0 then a[i] = v end
    end
    parsed[id] = a
    return a
  end
  f._hd = { times = times, at = at }
  return f._hd
end

-- One item's price history on a faction for the Stock tab's chart (Josh, 2026-12-13): the hourly cheapest 15% over the
-- last `days` before the newest snapshot, from ApiPrices.lua's 30-day `hist` table (Stock materials) when it has the
-- item, else the 7-day `hourly` table (recipe reagents). Returns { points = { { t, v or false }, ... } (false = no
-- price that hour: the line breaks), from = first time asked for, to = newest time, days available } or nil.
function C.history(api, faction, id, days)
  local f = api and api[faction]
  if not f then return nil end
  local hoursStr, str, avail
  if f.hist and f.histHours and f.hist[id] then hoursStr, str, avail = f.histHours, f.hist[id], 30
  elseif f.hourly and f.hours and f.hourly[id] then hoursStr, str, avail = f.hours, f.hourly[id], 7 end
  if not str then return nil end
  local times = {}
  for x in string.gmatch(hoursStr, "[^,]+") do times[#times + 1] = tonumber(x) end
  local to = times[#times]
  if not to then return nil end
  local from = to - (days or avail) * 86400
  local pts, i = {}, 0
  for x in string.gmatch(str .. ",", "([^,]*),") do
    i = i + 1
    local t = times[i]
    if t and t >= from then
      local v = tonumber(x)
      pts[#pts + 1] = { t, (v and v > 0) and v or false }
    end
  end
  return { points = pts, from = from, to = to, days = avail }
end

-- Percentile of a sorted array, linear between neighbours (as the sync's percentile()).
local function percentile(v, p)
  local x = (#v - 1) * p
  local i = math.floor(x)
  local fr = x - i
  if i + 2 <= #v then return v[i + 1] + fr * (v[i + 2] - v[i + 1]) end
  return v[i + 1]
end

-- One recipe's cost per craft over the hours: { avg, low, hours = priced hours, of = hours in the data } or nil when
-- the file has no hourly table. avg / low are nil with fewer than HISTORY_MIN_HOURS priced hours.
function C.costHistory(fav, api, faction, rid, buyMade)
  local hd = C.hourlyData(api, faction)
  if not hd or not fav.recipes[rid] then return nil end
  local costs = {}
  for h = 1, #hd.times do
    local price = C.priceRule(fav, function(id)
      local a = hd.at(id)
      local v = a and a[h]
      if v then return v, "api" end
    end)
    local inter = C.lazyIntermediates(fav, price, buyMade)
    local c = C.recipe(fav, price, inter, rid).cheapest
    if c then costs[#costs + 1] = c end
  end
  local out = { hours = #costs, of = #hd.times }
  if #costs >= C.HISTORY_MIN_HOURS then
    local sum = 0
    for _, c in ipairs(costs) do sum = sum + c end
    out.avg = sum / #costs
    table.sort(costs)
    out.low = percentile(costs, C.HISTORY_LOW)
  end
  return out
end

-- How many crafts of a recipe the reagents in hand allow: `have(item)` -> units held. Crafted reagents count only as
-- themselves (what's in the bags), as the game's own count does.
function C.canMake(fav, rid, have)
  local r = fav.recipes[rid]
  if not r then return 0 end
  local n
  for _, g in ipairs(r.reagents) do
    local k = math.floor((have(g[1]) or 0) / g[2])
    if n == nil or k < n then n = k end
  end
  return n or 0
end

-- Crafted reagents to make before `rid` can be crafted (Craft next makes them first, Josh 2026-12-05): each of its
-- reagents that the list crafts (C.shopping's rule: source Craft and some queued recipe in `entries` has Use chains
-- on) and that `have(item)` doesn't cover for the queued count. Returns { { item, name, short = units missing,
-- recipe = maker's recipe ID, recipeName, profession, crafts = maker crafts to cover it } }, in reagent order.
function C.makeFirst(fav, inter, entries, rid, have)
  local out = {}
  local r = fav.recipes[rid]
  if not r then return out end
  local count, chained = 0, {}
  for _, e in ipairs(entries) do
    local q = fav.recipes[e.id]
    if e.id == rid then count = e.count or 0 end
    if q and q.chains and (e.count or 0) > 0 then for _, g in ipairs(q.reagents) do chained[g[1]] = true end end
  end
  for _, g in ipairs(r.reagents) do
    local maker, row = fav.inter[g[1]], inter[g[1]]
    if maker and row and row.source == "Craft" and chained[g[1]] then
      local short = g[2] * count - math.max(0, have(g[1]) or 0)
      local m = fav.recipes[maker.recipe]
      if short > 0 and m then
        out[#out + 1] = { item = g[1], name = (fav.items[g[1]] or {}).name or ("Item " .. g[1]), short = short,
          recipe = maker.recipe, recipeName = m.name, profession = m.profession, crafts = math.ceil(short / m.made - 1e-9) }
      end
    end
  end
  return out
end

-- The list (C.shopping's buy / vendor lines) less what is already held: need = units for the queue (rounded up),
-- held = units in hand (`have(item)`, capped at need), buy = need - held. Lines left with nothing to buy stay, so the
-- window can show them as covered.
function C.toBuy(list, have)
  local function lines(src)
    local out = {}
    for _, l in ipairs(src) do
      local need = math.ceil(l.qty - 1e-9)
      local held = math.min(need, math.max(0, have(l.item) or 0))
      out[#out + 1] = { item = l.item, name = l.name, need = need, held = held, buy = need - held }
    end
    return out
  end
  return { buy = lines(list.buy), vendor = lines(list.vendor) }
end

-- ---------- shopping list ----------

-- Auctionator's own separators; a name containing them would break the list.
local function clean(s)
  s = s:gsub('[%^;"\r\n]', " ")
  s = s:gsub("^%s+", ""):gsub("%s+$", "")
  return s
end

-- One Auctionator search term (Source/Search/Advanced.lua; the app's auctionatorImport): exact name in quotes, 14
-- fields split by ";", tier "#" (none), quantity last.
function C.searchTerm(name, qty)
  return '"' .. clean(name) .. '";;;;;;;;;;;#;;' .. string.format("%d", qty)
end

-- What to buy for `entries` ({ {id = recipe ID, count = crafts}, ... }), the app's Shopping view with its default
-- ticks (shopLines + auctionatorImport): reagents merged by item; a reagent the cheapest path crafts (source Craft, and
-- some chosen recipe has Use chains on) is replaced by its maker's ingredients for ceil(needed / made) crafts (one
-- level, as the app); anything a vendor sells is left off and listed apart. Returns { buy = { {item, name, qty} },
-- vendor = { ... }, unknown = { recipe IDs not in Favorites.lua } }, in the app's order.
-- `have(item)` (optional; the window passes bags + mail, Josh 2026-12-05): units of a crafted reagent already held are
-- listed as the reagent itself (so they show as covered) and only the rest is replaced by ingredients.
function C.shopping(fav, inter, entries, have)
  local need, order, chained, unknown = {}, {}, {}, {}
  for _, e in ipairs(entries) do
    local r = fav.recipes[e.id]
    if not r then unknown[#unknown + 1] = e.id
    elseif (e.count or 0) > 0 then
      for _, g in ipairs(r.reagents) do
        if not need[g[1]] then need[g[1]] = 0; order[#order + 1] = g[1] end
        need[g[1]] = need[g[1]] + g[2] * e.count
        if r.chains then chained[g[1]] = true end
      end
    end
  end
  local buy, vendor, at = {}, {}, {}
  local function add(id, qty)
    local it = fav.items[id] or {}
    local list = it.vendor and vendor or buy
    local key = (it.vendor and "v" or "b") .. id
    if at[key] then at[key].qty = at[key].qty + qty
    else at[key] = { item = id, name = it.name or ("Item " .. id), qty = qty }; list[#list + 1] = at[key] end
  end
  for _, id in ipairs(order) do
    local row, maker = inter[id], fav.inter[id]
    if maker and row and row.source == "Craft" and chained[id] then
      local mrec = fav.recipes[maker.recipe]
      local got = have and math.min(need[id], math.max(0, have(id) or 0)) or 0
      if got > 0 then add(id, got) end
      local crafts = math.ceil((need[id] - got) / mrec.made - 1e-9)
      if crafts > 0 then for _, s in ipairs(mrec.reagents) do add(s[1], crafts * s[2]) end end
    else
      add(id, need[id])
    end
  end
  return { buy = buy, vendor = vendor, unknown = unknown }
end

-- ---------- the queue's prices at depth (Josh, 2026-12-12) ----------
-- A thin reagent (200 listed, 100+ needed) costs more than its price per unit says: buying walks up the listings.
-- For the queue only (the Crafts tab keeps today's price per unit): each AH reagent on the list (C.toBuy's lines) is
-- priced at what its units cost: the units held at today's price, the units to buy at the average of the cheapest
-- that many listings between the cuts (C.depth). Custom and vendor prices, and AH prices with no listings to walk
-- (an older ApiPrices.lua), stay as they are. Returns qprice(id) (as book.price, reagent replaced) and
-- info[id] = { each = the average to pay, now = today's price, last, listed, short, buy } for the lines walked.
function C.queuePrices(book, need)
  local info, over = {}, {}
  for _, l in ipairs(need.buy or {}) do
    local p = book.price(l.item)
    local lad = (p.reagentSource == "scan" or p.reagentSource == "api") and p.fromListings and book.listings(l.item) or nil
    if lad and l.buy > 0 and l.need > 0 and p.reagent then
      local d = C.depth(lad, l.buy)
      if d then
        info[l.item] = { each = d.each, now = p.reagent, last = d.last, listed = d.listed, short = d.short, buy = l.buy }
        local q = {}
        for k, v in pairs(p) do q[k] = v end
        q.reagent = (l.held * p.reagent + l.buy * d.each) / l.need
        over[l.item] = q
      end
    end
  end
  local function qprice(id) return over[id] or book.price(id) end
  return qprice, info
end

-- ---------- profit check and price caps for the shopping list ----------

-- The margin is a return on cost (Josh, 2026-12-12; was a flat amount per craft since 2026-11-24): a recipe must make
-- at least `pct`% of what its reagents cost (profit / cost), so 100g epic patterns and 40g ones are judged alike.
-- One % for the queue, and a % per recipe that overrides it. No floor (Josh).
C.DEFAULT_RETURN = 10

-- `ret`: a number (% for every recipe) or { pct = n, by = { [recipe ID] = n } }. -> pct(rid).
function C.returnOf(ret)
  if type(ret) == "table" then
    local by = ret.by or {}
    return function(rid) return by[rid] or ret.pct or C.DEFAULT_RETURN end
  end
  return function() return ret or C.DEFAULT_RETURN end
end

-- The exit a recipe is judged on, in the favorites rows and the shopping list alike: `want` (the one Josh picked)
-- when it applies to that recipe, else Disenchant when the product can be disenchanted, else the best exit.
-- Returns that exit (or nil) and the names of every exit that applies, in Vendor, Disenchant, AH order.
function C.exitOf(row, want)
  local exit, names = nil, {}
  for _, x in ipairs(row.exits) do
    names[#names + 1] = x.name
    if x.name == want then exit = x end
  end
  if not exit then for _, x in ipairs(row.exits) do if x.name == "Disenchant" then exit = x end end end
  if not exit then for _, x in ipairs(row.exits) do if x.isBest then exit = x end end end
  return exit, names
end

-- For each recipe on the list: the exit it is judged on (`exits[id]`, the one Josh picked, when it applies to that
-- recipe; else Disenchant when the product can be disenchanted, else the best exit), the exits it can switch to, its
-- value and profit per craft (the model's, as the panel's rows), cost = value - profit, the return it must keep (`ret`,
-- C.returnOf: pct per recipe) and flagged = profit unknown or under pct% of cost (keep = cost x pct / 100).
-- Caps: the highest price per unit for each item on the list such that, paying the cap for every AH-bought item, each
-- recipe still returns pct% on what it then costs (cost <= value / (1 + pct/100)):
--   factor = (exit value / (1 + pct/100) - off-list reagents) / AH reagents at the queue's prices, cap = that price x factor
-- with the reagents taken as the list buys them (the same crafted-reagent choice as C.shopping, per one craft,
-- unrounded) at their reagent prices; vendor items are off the list and count at their price. An item used by several
-- recipes gets the lowest cap. A recipe under its return (flagged) or with an unpriced reagent sets no caps.
-- atCaps = the profit per craft if every cap is paid (value x p / (1 + p)), for C.session.
-- `qprice` (optional, C.queuePrices): the queue's prices at depth; the profit is then the model's less what the
-- queue's amounts cost above today's prices (info.extra per craft). Without it, today's prices.
-- `saved` (optional, { [id] = copper per craft }): what your inventory saves on the recipe (stock at what you paid; Josh,
-- 2026-12-13): the return is judged on profit + saved against cost - saved, and the caps leave room for it. value,
-- profit and cost stay market figures (info.saved carries the saving).
-- Returns { recipes = { [id] = { name, exit, exits, value, profit, cost, pct, keep, flagged, factor, atCaps } },
-- caps = { [item] = copper } }.
function C.checkList(fav, price, inter, entries, ret, exits, qprice, saved)
  local pctOf = C.returnOf(ret)
  qprice = qprice or price
  local chained = {}
  for _, e in ipairs(entries) do
    local r = fav.recipes[e.id]
    if r and r.chains and (e.count or 0) > 0 then for _, g in ipairs(r.reagents) do chained[g[1]] = true end end
  end
  local out, caps = {}, {}
  for _, e in ipairs(entries) do
    local r = fav.recipes[e.id]
    if r and not out[e.id] then
      local row = C.recipe(fav, price, inter, e.id)
      local exit, names = C.exitOf(row, exits and exits[e.id])
      local info = { name = r.name, exit = exit and exit.name, exits = names, value = exit and exit.value, profit = exit and exit.profit }
      info.pct = pctOf(e.id)
      local p = info.pct / 100
      local s = (saved and saved[e.id]) or 0
      info.saved = s > 0 and s or nil
      local function judge()
        info.cost = (info.value and info.profit) and info.value - info.profit or nil
        info.keep = info.cost and (info.cost - s) * p or nil
        info.flagged = info.profit == nil or info.keep == nil or info.profit + s < info.keep
      end
      judge()
      -- what one craft buys, as the list buys it
      local qty, order = {}, {}
      local function add(id, q)
        if not qty[id] then qty[id] = 0; order[#order + 1] = id end
        qty[id] = qty[id] + q
      end
      for _, g in ipairs(r.reagents) do
        local maker, irow = fav.inter[g[1]], inter[g[1]]
        if maker and irow and irow.source == "Craft" and chained[g[1]] then
          local mrec = fav.recipes[maker.recipe]
          for _, s in ipairs(mrec.reagents) do add(s[1], g[2] * s[2] / mrec.made) end
        else add(g[1], g[2]) end
      end
      local fixed, ah, priced, extra = 0, 0, info.value ~= nil, 0
      for _, id in ipairs(order) do
        local p, q = price(id).reagent, qprice(id).reagent
        if p == nil or q == nil then priced = false
        elseif (fav.items[id] or {}).vendor then fixed = fixed + qty[id] * p
        else ah = ah + qty[id] * q; extra = extra + qty[id] * (q - p) end
      end
      -- at depth: the model's profit less what the queue's amounts cost above today's prices
      if extra ~= 0 and info.profit ~= nil and priced then
        info.profit = info.profit - extra
        judge()
      end
      info.extra = extra
      if priced and ah > 0 then
        local f = (info.value / (1 + p) - fixed + s) / ah
        info.factor = f
        if f > 0 and not info.flagged then -- a recipe already under its return sets no caps (it is flagged instead)
          info.atCaps = info.value * p / (1 + p)
          for _, id in ipairs(order) do
            if not (fav.items[id] or {}).vendor then
              local cap = math.floor(qprice(id).reagent * f)
              if cap >= 1 and (caps[id] == nil or cap < caps[id]) then caps[id] = cap end
            end
          end
        end
      end
      out[e.id] = info
    end
  end
  return { recipes = out, caps = caps }
end

-- A search term with a maximum price (copper; Auctionator takes it in gold, field 10).
function C.searchTermCapped(name, qty, cap)
  if not cap then return C.searchTerm(name, qty) end
  local g = string.format("%.4f", cap / 10000):gsub("0+$", ""):gsub("%.$", "")
  return '"' .. clean(name) .. '";;;;;;;;;' .. g .. ';;#;;' .. string.format("%d", qty)
end

-- The list as one crafting session, from C.checkList: expected = sum of crafts x profit per craft on each recipe's
-- exit at the queue's prices; floor = the same if every AH item is bought at its max price (a recipe that sets caps
-- then keeps exactly its return, atCaps per craft; one under it or with nothing capped keeps its own profit). Recipes
-- without a profit are left out and counted. Returns { expected, floor, unpriced }.
function C.session(check, entries)
  local expected, floor, unpriced = 0, 0, 0
  for _, e in ipairs(entries) do
    local c = check.recipes[e.id]
    local n = e.count or 0
    if c and n > 0 then
      if c.profit == nil then unpriced = unpriced + 1
      else
        expected = expected + n * c.profit
        floor = floor + n * (c.atCaps or (c.profit + (c.saved or 0)))
      end
    end
  end
  return { expected = expected, floor = floor, unpriced = unpriced }
end

-- ---------- craft by craft (2.32, Josh 2026-12-14) ----------
-- The cost redesign: a craft's cost is what that craft really uses, your stock first (each unit at what you paid,
-- cheapest first), then the cheapest listings, one craft after another. The Crafts tab shows the next craft; "good for
-- N" counts the crafts, one by one, that still keep the margin (a craft is judged on its own cost, not a batch
-- average); a reagent's max price is the price of the dearest unit those N crafts buy, so every unit bought at or under
-- it keeps every craft at the margin. Stock is always used first, wherever it is, at what you paid (Josh: his stock is
-- "a cost base").

-- One reagent's supply, cheapest first: stock = { { units, unit } } (your units, cheapest first; unit = what you paid),
-- then `ladder` (C.ladder's listings, { unit price, units }, cheapest first); with no listings, an unlimited `fixed`
-- price after the stock (vendor, custom, an AH price with no listings to walk). Nothing left = short.
function C.supply(stock, ladder, fixed)
  local own = {}
  for _, s in ipairs(stock or {}) do
    if (s.units or 0) > 1e-9 then own[#own + 1] = { u = s.units, p = s.unit, s = true } end
  end
  local listed = ladder ~= nil and #ladder > 0
  -- the listings are read in place (not copied: a busy reagent has thousands)
  return { own = own, lad = listed and ladder or nil, n = #own + (listed and #ladder or 0), i = 1, off = 0,
    fixed = (not listed) and fixed or nil, listed = listed }
end

-- Segment i of a supply: { u = units, p = unit price, s = from your stock }, or nil past the end.
local LSEG = {}
function C.seg(sup, i)
  local o = sup.own[i]
  if o then return o end
  local x = sup.lad and sup.lad[i - #sup.own]
  if not x then return nil end
  LSEG.u, LSEG.p, LSEG.s = x[2], x[1], nil
  return LSEG
end

-- Takes `q` units from a supply (it moves on). stockOnly: from your units only. Returns cost (nil when a unit has no
-- price), units from stock, the stock's cost, units bought, the dearest bought unit's price, and the units missing.
function C.take(sup, q, stockOnly)
  local cost, st, sc, bought, top = 0, 0, 0, 0, nil
  local left = q
  while left > 1e-9 do
    local seg = C.seg(sup, sup.i)
    if not seg or (stockOnly and not seg.s) then
      if seg == nil and sup.fixed and not stockOnly then
        if cost then cost = cost + left * sup.fixed end
        bought = bought + left
        top = math.max(top or 0, sup.fixed)
        left = 0
      end
      break
    end
    local k = math.min(seg.u - sup.off, left)
    if k > 0 then
      if seg.p == nil then cost = nil elseif cost then cost = cost + k * seg.p end
      if seg.s then st = st + k; sc = sc + k * (seg.p or 0)
      else bought = bought + k; top = math.max(top or 0, seg.p or 0) end
      left = left - k
      sup.off = sup.off + k
    end
    if sup.off >= seg.u - 1e-9 then sup.i = sup.i + 1; sup.off = 0 end
  end
  return cost, st, sc, bought, top, (left > 1e-9) and left or 0
end

-- Walks crafts one by one. parts = one craft's reagents { { id, qty, craft = { subs = { { id, qty per unit } } } } }
-- (craft: a crafted reagent, your units of it first, the rest made from its subs); supplies[id] = C.supply (shared, so
-- queued recipes walk one after another on the same units). opts: value = what one craft sells for after the cut (nil:
-- no margin test), pct = the return to keep (%), count = crafts taken (default 1), extend = keep walking after `count`
-- to find where the margin ends (the supplies are put back after), max = crafts walked at most (default count + 1000).
-- Returns { crafts = { { cost, parts = { [k] = { c, s, b } }, items = { [id] = { s, sc, b, bc, top } } } }, next = the
-- first craft's cost, cost = the `count` crafts' cost (nil: unpriced), n = crafts from the first that keep the margin
-- (nil without a value), limit = the most a craft may cost, ender = the reagent that ends it, reason = "margin" /
-- "listings" (ran out) / "unpriced", failCost, caps = { [id] = max price }, worst = the `count` crafts' cost with every
-- bought unit at its max price }.
function C.walk(parts, supplies, opts)
  local count = opts.count or 1
  local max = math.max(opts.max or (count + 1000), count)
  local limit = opts.value and opts.value / (1 + (opts.pct or 0) / 100) or nil
  local w = { crafts = {}, limit = limit, caps = {} }
  local saved
  local total, failed = 0, false
  local k = 0
  while k < max do
    k = k + 1
    if k == count + 1 then
      if not (opts.extend and limit and not failed) then break end
      saved = {}
      for id, s in pairs(supplies) do saved[id] = { s.i, s.off } end
    end
    local rec = { cost = 0, parts = {}, items = {} }
    local short
    local function note(id, c, s, sc, b, top)
      local it = rec.items[id]
      if not it then it = { s = 0, sc = 0, b = 0, bc = 0 }; rec.items[id] = it end
      it.s, it.sc, it.b = it.s + s, it.sc + sc, it.b + b
      if c and b > 0 then it.bc = it.bc + (c - sc) end
      if top and (it.top == nil or top > it.top) then it.top = top end
    end
    for j, p in ipairs(parts) do
      local c, s, sc, b, top, left = C.take(supplies[p.id], p.qty, p.craft ~= nil)
      note(p.id, c, s, sc, b, top)
      local pc, pb = c, b
      if p.craft and left > 0 then
        for _, sub in ipairs(p.craft.subs) do
          local c2, s2, sc2, b2, top2, left2 = C.take(supplies[sub.id], left * sub.qty)
          note(sub.id, c2, s2, sc2, b2, top2)
          if pc and c2 then pc = pc + c2 else pc = nil end
          pb = pb + b2
          if left2 > 0 and not short then short = sub.id end
        end
        left = 0
      end
      if left > 0 and not short then short = p.id end
      rec.parts[j] = { c = pc, s = s, b = pb }
      if rec.cost and pc then rec.cost = rec.cost + pc else rec.cost = nil end
    end
    if short then rec.cost = nil end
    w.crafts[k] = rec
    if k <= count then
      if total and rec.cost then total = total + rec.cost else total = nil end
    end
    if not failed then
      if rec.cost == nil then
        failed = true
        w.reason = short and (supplies[short].listed or supplies[short].fixed) and "listings" or "unpriced"
        w.ender = short or w.ender
        if not w.ender then
          for j, p in ipairs(parts) do if rec.parts[j].c == nil then w.ender = p.id; break end end
        end
      elseif limit and rec.cost > limit + 1e-6 then
        failed = true
        w.reason, w.failCost = "margin", rec.cost
        -- the reagent that ends it: the one whose cost rose most since the first craft
        -- (the first craft already over: its dearest reagent)
        local best, rise = nil, nil
        for j, p in ipairs(parts) do
          local a, b = w.crafts[1].parts[j].c, rec.parts[j].c
          local d = (k == 1) and b or (a and b and b - a)
          if d and (rise == nil or d > rise) then best, rise = p.id, d end
        end
        w.ender = best
      elseif limit then w.n = k end
    end
    if failed and k >= count then break end
  end
  -- put the supplies back as they were after `count` crafts (one first used past `count` back to its start)
  if saved then
    for id, s in pairs(supplies) do
      local v = saved[id]
      s.i, s.off = v and v[1] or 1, v and v[2] or 0
    end
  end
  if limit and not w.n then w.n = 0 end
  w.next = w.crafts[1] and w.crafts[1].cost
  w.cost = total
  -- max prices: the dearest unit bought within the N crafts (an AH price with no listings: its price with the room
  -- left at craft N spread over the craft's cost)
  local n = w.n or 0
  for i = 1, n do
    for id, it in pairs(w.crafts[i].items) do
      if it.b > 0 and it.top and (w.caps[id] == nil or it.top > w.caps[id]) then w.caps[id] = it.top end
    end
  end
  for id, cap in pairs(w.caps) do
    local s = supplies[id]
    if s.fixed and not s.listed and n > 0 and w.crafts[n].cost and w.crafts[n].cost > 0 then
      w.caps[id] = cap * math.max(1, limit / w.crafts[n].cost)
    end
    w.caps[id] = math.floor(w.caps[id] + 1e-6)
  end
  -- worst case: the `count` crafts with every bought unit at its max price
  if total then
    local worst = 0
    for i = 1, math.min(count, #w.crafts) do
      for id, it in pairs(w.crafts[i].items) do
        worst = worst + it.sc + ((w.caps[id] and it.b > 0) and math.max(it.b * w.caps[id], it.bc) or it.bc)
      end
    end
    w.worst = worst
  end
  return w
end

-- The walk as a few lines for a hover: runs of crafts that use the same reagents from stock (s) / bought (b) / both
-- (m), up to the first craft that fails. Returns { { from, to, lo, hi, sig = { [k] = "s"/"b"/"m" }, fail } }.
function C.steps(w, parts)
  local out, last = {}, (w.n or 0) + 1
  for i = 1, math.min(last, #w.crafts) do
    local rec = w.crafts[i]
    local sig, key = {}, ""
    for j, p in ipairs(parts) do
      local pt = rec.parts[j]
      local t = (pt.b or 0) <= 1e-9 and "s" or ((pt.s or 0) <= 1e-9 and "b" or "m")
      sig[j] = t; key = key .. t
    end
    local fail = i > (w.n or 0)
    local g = out[#out]
    if g and not fail and not g.fail and g.key == key then
      g.to = i
      if rec.cost then g.lo = math.min(g.lo or rec.cost, rec.cost); g.hi = math.max(g.hi or rec.cost, rec.cost) end
    else
      out[#out + 1] = { from = i, to = i, lo = rec.cost, hi = rec.cost, sig = sig, key = key, fail = fail }
    end
  end
  return out
end

-- A reagent's supply as price bands for a hover: your stock, then the listings, units grouped while the price stays
-- within 6% of the band's first price; after `maxAh` listing bands the rest is one line (more = true). `cap` marks the
-- band the max price falls in (cut) and the ones above it (over). Returns { { units, lo, hi, stock, more, cut, over } }
-- plus, with no listings, { fixed = price }.
function C.bands(sup, cap, maxAh)
  maxAh = maxAh or 4
  local out, cur, ah = {}, nil, 0
  for i = 1, sup.n do
    local sg = C.seg(sup, i)
    local stock = sg.s or false
    if cur and cur.stock == stock and (cur.more or (sg.p and cur.lo and sg.p <= cur.lo * 1.06)) then
      cur.units = cur.units + sg.u
      if sg.p then cur.hi = math.max(cur.hi or sg.p, sg.p) end
    else
      cur = { units = sg.u, lo = sg.p, hi = sg.p, stock = stock }
      if not stock then
        ah = ah + 1
        if ah > maxAh then cur.more = true end
      end
      out[#out + 1] = cur
    end
  end
  for _, b in ipairs(out) do
    if cap and not b.stock and b.lo then
      if b.lo > cap then b.over = true elseif (b.hi or b.lo) > cap then b.cut = true end
    end
  end
  if sup.fixed then out[#out + 1] = { fixed = sup.fixed, over = cap ~= nil and sup.fixed > cap } end
  return out
end

-- ---------- stock targets (2.19, Josh 2026-12-12; covers 2.20) ----------
-- Josh keeps a small stock of the materials that get gouged and a few of each crafted epic, in the common pool of both
-- accounts. A target = { n = units, k = "m" material (bought) / "c" crafted (made), t = when it was set, and
--   crafted: cover = crafts' worth of materials to keep for it (2.20, Josh: steps of one craft);
--   material: auto = true when its target is worked out from the covers (C.coverNeeds), else n is its own target }.
-- n = 0 on a crafted good or a material without auto = removed. Both accounts keep their own copy; CraftSync.lua sends
-- each change and the newer one wins (C.mergeTarget). The starting list has t = 1, so any edit in game wins over it.
-- Starting list (2.20): covers = 2 days of his Alliance sales of each epic (7 days to 12-12), the ten gouge-prone
-- materials from the covers; 5 of each epic.
C.STOCK_SEED_VERSION = 2
C.STOCK_SEED = {
  m = { 15416, 249429, 248825, 15420, 15419, 12803, 12804, 12809, 18512, 1529 }, -- Black Dragonscale, Pristine Scale,
      -- Fel Leather, Ironfeather, Warbear Leather, Living Essence, Powerful Mojo, Guardian Stone, Larval Acid, Jade
  c = { [252485] = 15, [252605] = 13, [252486] = 12, [18510] = 6, [252483] = 6, [252484] = 6, [252561] = 1 }, -- covers:
      -- Warbear Helm, Black Dragonscale Helm, Ironfeather Leggings, Hide of the Wild, Dawn Armor, Timbermaw Tunic, Living Crown
  crafted = 5,
}
function C.stockSeed()
  local out = {}
  for _, id in ipairs(C.STOCK_SEED.m) do out[id] = { n = 0, k = "m", t = 1, auto = true } end
  for id, cover in pairs(C.STOCK_SEED.c) do out[id] = { n = C.STOCK_SEED.crafted, k = "c", t = 1, cover = cover } end
  return out
end

-- A saved list from an older starting list: entries never edited (t = 1) take the new starting values; edited ones
-- stay. Returns the version now held.
function C.upgradeTargets(targets, version)
  if (version or 1) >= C.STOCK_SEED_VERSION then return version end
  for id, e in pairs(C.stockSeed()) do
    local cur = targets[id]
    if not cur or (cur.t or 0) <= 1 then targets[id] = e end
  end
  return C.STOCK_SEED_VERSION
end

-- Applies a target { id, n, k, t, cover, auto } when it is newer than the one held (a tie keeps the one held).
function C.mergeTarget(targets, r)
  if not (r and r.id and r.n and r.t and (r.k == "m" or r.k == "c")) then return false end
  local cur = targets[r.id]
  if cur and (cur.t or 0) >= r.t then return false end
  targets[r.id] = { n = r.n, k = r.k, t = r.t, cover = r.k == "c" and r.cover or nil, auto = r.k == "m" and r.auto or nil }
  return true
end

-- What the covers need of each material: recipeOf(product) -> the recipe that makes it ({ name, reagents }) or nil.
-- Returns { [material] = { total = units, parts = { { name = epic's recipe name, cover, units }, ... } } }.
function C.coverNeeds(targets, recipeOf)
  local out = {}
  for id, e in pairs(targets) do
    if e.k == "c" and (e.n or 0) > 0 and (e.cover or 0) > 0 then
      local r = recipeOf(id)
      for _, g in ipairs((r and r.reagents) or {}) do
        local x = out[g[1]]
        if not x then x = { total = 0, parts = {} }; out[g[1]] = x end
        local units = e.cover * g[2]
        x.total = x.total + units
        x.parts[#x.parts + 1] = { name = r.name, cover = e.cover, units = units }
      end
    end
  end
  for _, x in pairs(out) do table.sort(x.parts, function(a, b) return a.units > b.units end) end
  return out
end

-- The Stock lines, materials and crafted goods apart, each sorted by name: { id, name, target, held, free, short,
-- auto, cover, parts }. held(id) = units in the common pool (both accounts); reserve(id) = units of a material the
-- queue will use up (they don't count as stock); coming(id) = units of a crafted good already queued (they count);
-- needs = C.coverNeeds (a material with auto takes its target from it, 0 when no cover uses it).
function C.stockLines(targets, held, name, reserve, coming, needs)
  local out = { m = {}, c = {} }
  for id, e in pairs(targets) do
    local need = e.k == "m" and e.auto and needs and needs[id] or nil
    local target = (e.k == "m" and e.auto) and (need and need.total or 0) or (e.n or 0)
    if out[e.k] and (target > 0 or (e.k == "m" and e.auto)) then
      local h = held(id) or 0
      local free = h
      if e.k == "m" and reserve then free = free - (reserve(id) or 0) end
      if e.k == "c" and coming then free = free + (coming(id) or 0) end
      local short = target - free
      out[e.k][#out[e.k] + 1] = { id = id, name = name(id) or ("item " .. id), target = target, held = h, free = free,
        short = short > 0 and short or 0, auto = e.auto, cover = e.cover, parts = need and need.parts or nil }
    end
  end
  for _, l in pairs(out) do table.sort(l, function(a, b) return a.name < b.name end) end
  return out
end
