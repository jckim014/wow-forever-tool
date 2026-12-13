-- BavvbScan crafting window (/bsf; replaced the favorites panel 2026-12-03): every recipe this character knows, costed
-- from its own /bscan with the hourly API prices filling gaps (FavCore.lua), a crafting queue and a shopping list.
-- Three tabs:
--   Crafts    the open profession's recipes this character knows (starred ones pinned on top), sortable by cost,
--             profit, sold/day; hover = cost breakdown and exits; click = that recipe in Blizzard's profession window;
--             a box + Add puts crafts on the queue.
--   Queue     recipes and crafts queued (BavvbScanDB.shop.recipes, the old shopping list). A finished craft takes one
--             off (UNIT_SPELLCAST_SUCCEEDED for the recipe's spell). Click = the recipe in Blizzard's window with the
--             queued amount filled in. "Craft next" (Josh, 2026-12-03, reversing "never craft"): one press starts one
--             order, the whole count of the first queued recipe of the open profession that the bags allow
--             (C_TradeSkillUI.CraftRecipe, as Create All; TSM's Craft Next does the same). Nothing repeats or chains
--             by itself: the next recipe waits for the next press. A queued recipe short of a reagent the list
--             crafts (an oil from its fish) gets that reagent made first, by the same one-press-one-order rule
--             (Josh, 2026-12-05; FavCore.makeFirst); such an order doesn't count down the queue.
--   Shopping  reagents for the whole queue, less what this character holds (bags + mailbox at its last visit), with
--             max prices, and Make list in Auctionator (Auctionator.API.v1.CreateShoppingList). Crafted reagents:
--             "make them" (the model's cheapest path, default) or "buy them" (shop.buyMade: nothing is crafted, for
--             the whole window's costs and profits too; Josh, 2026-12-05).
-- Docks to the right of the profession window; /bsf opens it on its own (movable; a profession switch at the top).
-- Saved: BavvbScanDB.stars[rid], known[GUID][profession], shop (queue, list name, margin, exits), craftSort,
-- craftFilter, craftTab, craftProf, favPos. Anything the Forever client may not offer is called through pcall and
-- falls back (recipe IDs that don't match: all recipes shown, with a note; no recipe selection: rows only highlight).

local Core = BavvbScanFavCore
local W, H, ROW, PAD, SIZE = 680, 560, 19, 10, 13 -- 680: room for the 7-day % after the Crafts names (Josh, 2026-12-12; was 640)
local LIST_TOP = 122 -- the list starts this far below the window's top
local panel, list, slider
local rows = {}         -- the visible row buttons
local specs = {}        -- every line of the current tab
local header            -- the column-header line's spec (Crafts / Queue / Shopping)
local offset = 0        -- first spec shown
local mode              -- "profession" (docked) or "alone" (/bsf)
local profession        -- the profession window's profession, when docked
local closedFor         -- the profession the close button hid it for (until that window opens again)
local addQty = {}       -- recipe ID -> crafts typed in its Add box (this session)
local note              -- last message, shown under the title
local search = ""
local clearArmed, makeArmed
local selected          -- recipe ID last sent to the profession window (highlighted)
local busy              -- { rid, name, left, at } while an order started by Craft next is running
local DEFAULT_LIST = "BavvbScan"
local prices            -- the price book and costs (defined below)
local batchEnded        -- the batch notice (defined below)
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

-- ---------- saved state ----------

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

-- Asks for a recipe's own % return in a small Blizzard dialog (blank = back to the queue's %).
local function askReturn(rid, name)
  if not (StaticPopupDialogs and StaticPopup_Show) then return end
  StaticPopupDialogs.BAVVBSCAN_RETURN = StaticPopupDialogs.BAVVBSCAN_RETURN or {
    text = "%s", button1 = ACCEPT or "Accept", button2 = CANCEL or "Cancel", hasEditBox = true,
    timeout = 0, whileDead = true, hideOnEscape = true, preferredIndex = 3,
    OnShow = function(self, data)
      local eb = self.editBox or self.EditBox or (self.GetEditBox and self:GetEditBox())
      if eb then eb:SetText(data and data.cur or ""); eb:HighlightText() end
    end,
    OnAccept = function(self, data)
      local eb = self.editBox or self.EditBox or (self.GetEditBox and self:GetEditBox())
      if eb and data then data.set(eb:GetText()) end
    end,
    EditBoxOnEnterPressed = function(self, data)
      local d = data or (self:GetParent() and self:GetParent().data)
      if d then d.set(self:GetText()) end
      self:GetParent():Hide()
    end,
    EditBoxOnEscapePressed = function(self) self:GetParent():Hide() end,
  }
  local shop = BavvbScanShop()
  local cur = shop.retBy[rid]
  StaticPopup_Show("BAVVBSCAN_RETURN", "Keep at least this % return on " .. name .. "\n(blank = the queue's " .. pctText(shop.ret) .. ")", nil,
    { cur = cur and tostring(cur) or "", set = function(text)
      local n, blank = parsePct(text)
      if blank then shop.retBy[rid] = nil elseif n then shop.retBy[rid] = n end
      BavvbScanFavRefresh()
    end })
end

local function settings()
  BavvbScanDB.craftSort = BavvbScanDB.craftSort or { key = "profit", desc = true }
  BavvbScanDB.craftFilter = BavvbScanDB.craftFilter or { profitable = false, unknown = false }
  BavvbScanDB.stars = BavvbScanDB.stars or {}
  return BavvbScanDB.craftSort, BavvbScanDB.craftFilter, BavvbScanDB.stars
end

local function tab() return BavvbScanDB.craftTab or "crafts" end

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
      note = "Queued " .. n .. " more " .. name .. " (now " .. e.count .. ")."
      return
    end
  end
  shop.recipes[#shop.recipes + 1] = { id = rid, count = n }
  note = "Queued " .. n .. " x " .. name .. "."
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

local function cycleExit(rid, names, current)
  if #names < 2 then return end
  local nextName = names[1]
  for i, name in ipairs(names) do if name == current then nextName = names[i % #names + 1] end end
  BavvbScanShop().exits[rid] = nextName
  BavvbScanFavRefresh()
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
-- a row's name with the stock of its product after it ("\001" in the name marks the place; none held = nothing shown),
-- then the row's tag (s.tag(), worked out when drawn: the Crafts rows' cost now vs the 7-day average)
-- A crafted good with a Stock target shows "(held/target)" (Josh, 2026-12-12: the target after the name), "(0/5)" too.
local craftedTarget -- id -> the target of a crafted good, or nil (set with the Stock tab's code below)
local function marks(s)
  local n = s.stock and stockCount(s.stock) or 0
  local t = s.stock and craftedTarget and craftedTarget(s.stock)
  local m = t and (" (" .. n .. "/" .. t .. ")") or (n > 0 and (" (" .. n .. ")") or "")
  return m .. (s.tag and s.tag() or "")
end
local function withStock(s)
  local text = s.left or ""
  if not (s.stock or s.tag) then return text end
  local m = marks(s)
  return (text:gsub("\001", function() return m end, 1))
end
-- The name shortened to fit `avail` pixels with its "(n)" whole (Josh, 2026-12-12: the pooled count made long names cut
-- off the count): `pre` = the text before the stock mark (plain at its end), `tail` = " (n)" and what follows;
-- measure(text) = its width. Drops whole characters from the end of `pre` and adds "...". Pure (tested).
function BavvbScanFitName(pre, tail, measure, avail)
  local full = pre .. tail
  if measure(full) <= avail then return full end
  local cuts = {} -- byte positions where a character ends
  for pos in string.gmatch(pre, "()[%z\1-\127\194-\244][\128-\191]*") do if pos > 1 then cuts[#cuts + 1] = pos - 1 end end
  local lo, hi, best = 1, #cuts, nil
  while lo <= hi do -- the longest start of `pre` that fits
    local mid = math.floor((lo + hi) / 2)
    local text = string.sub(pre, 1, cuts[mid]) .. "..." .. tail
    if measure(text) <= avail then best, lo = text, mid + 1 else hi = mid - 1 end
  end
  return best or ("..." .. tail)
end

-- sets a row's name with its stock (and tag), shortened to fit when needed
local function setName(fs, s, avail)
  local text = withStock(s)
  fs:SetText(text)
  if not (s.stock or s.tag) or not (avail and avail > 0) or not fs.GetStringWidth then return end
  local w = fs:GetStringWidth()
  if not w or w <= avail then return end
  local pre, post = string.match(s.left or "", "^(.-)\001(.*)$")
  local m = marks(s)
  if not pre or m == "" then return end
  fs:SetText(BavvbScanFitName(pre, m .. post, function(t) fs:SetText(t); return fs:GetStringWidth() or 0 end, avail))
end
local function mailCount(id)
  if BavvbScanMailHeld then return (BavvbScanMailHeld(id)) end
  return 0
end
local function held(id) return bagCount(id) + mailCount(id) end

-- ---------- the profession window ----------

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

-- Shows a recipe in Blizzard's profession window, with `amount` in its quantity box when given. Returns false when
-- this client doesn't let an addon do that (the row is then only highlighted).
local function openRecipe(rid, amount)
  selected = rid
  local ok = C_TradeSkillUI and C_TradeSkillUI.OpenRecipe and pcall(C_TradeSkillUI.OpenRecipe, rid)
  if ok and amount then
    C_Timer.After(0.2, function()
      pcall(function()
        local box = ProfessionsFrame.CraftingPage.CreateMultipleInputBox
        if box.SetValue then box:SetValue(amount) else box:SetText(tostring(amount)) end
      end)
    end)
  end
  if not ok then note = color(GREY, "This client won't let an addon pick the recipe: choose it in the profession window yourself.") end
  BavvbScanFavRefresh()
  return ok and true or false
end

-- ---------- Craft next ----------

local function now() return GetTime and GetTime() or 0 end
local function professionOpen()
  local host = ProfessionsFrame or TradeSkillFrame
  return host and host:IsShown() and profession
end

-- The first queued recipe of the open profession that this character knows and the bags allow now (as many as they
-- allow, up to the queued count), else nil and why. Going down the queue, a recipe the bags don't allow yet but whose
-- missing crafted reagent (FavCore.makeFirst) the bags can make here comes back as that reagent's craft instead
-- (sub = true, forName = the queued recipe), enough to cover the queued count.
local function nextCraft(fav)
  local shop = BavvbScanShop()
  if #shop.recipes == 0 then return nil, "the queue is empty" end
  local prof = professionOpen()
  if not prof then return nil, "open the profession window to craft" end
  local known = knownFor(prof)
  local useKnown = known and known.matched > 0
  local inter = prices(fav).inter
  local here, elsewhere = 0, nil
  for _, e in ipairs(shop.recipes) do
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
  if here == 0 then return nil, "nothing queued for " .. prof end
  -- bags short, but bags + mail would do (Josh, 2026-12-03: materials sat in the mail unnoticed): name what to pick up
  -- for the first such recipe, as much as its queued count needs
  for _, e in ipairs(shop.recipes) do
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
  return nil, "not enough reagents in your bags: see Shopping"
end

-- ---------- crafting time (Josh, 2026-12-04) ----------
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
local nextInfo -- the Craft next candidate at the last refresh (for "Next batch")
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

-- The two lines beside Craft next: this batch (counting down while an order runs) and the whole queue; returns the
-- batch line (or nil) and the queue line.
local function timeLines()
  local shop = BavvbScanShop()
  local batch
  if busy then
    local per = perCraft(busy.rid)
    if per then
      local c = castLeft(busy.rid)
      local left = c and (c + (busy.left - 1) * per) or busy.left * per
      batch = "This batch: " .. duration(left) .. " left"
    else batch = "This batch: time unknown" end
  elseif nextInfo then
    local per = perCraft(nextInfo.rid)
    batch = "Next batch: " .. (per and duration(nextInfo.n * per) or "time unknown")
  end
  local total, unknown = 0, 0
  for _, e in ipairs(shop.recipes) do
    local per = perCraft(e.id)
    if per then
      if busy and busy.rid == e.id then
        total = total + (castLeft(e.id) or per) + (e.count - 1) * per
      else total = total + e.count * per end
    else unknown = unknown + 1 end
  end
  local whole = #shop.recipes == 0 and "Queue empty" or ("Whole queue: "
    .. (unknown == #shop.recipes and "time unknown" or (duration(total) .. (unknown > 0 and (" + " .. unknown .. " unknown") or "")))
    .. " · " .. #shop.recipes .. " recipe" .. (#shop.recipes == 1 and "" or "s"))
  return batch, whole
end

-- Two lines when there is a batch line, else the queue line alone, centred on the button (one font string is one line
-- tall: a "\n" in it hid the queue line, Josh 2026-12-04).
local function showTimes()
  local a, b = timeLines()
  local p = panel
  p.craftInfo:ClearAllPoints()
  p.craftInfo:SetPoint("RIGHT", p, "RIGHT", -PAD, 0)
  if a then
    p.craftInfo:SetPoint("BOTTOMLEFT", p.craft, "RIGHT", 10, 1)
    p.craftInfo:SetText(a)
    p.craftInfo2:SetText(b)
    p.craftInfo2:Show()
  else
    p.craftInfo:SetPoint("LEFT", p.craft, "RIGHT", 10, 0)
    p.craftInfo:SetText(b)
    p.craftInfo2:SetText("")
    p.craftInfo2:Hide()
  end
end

-- An order that stopped without a word from the game (no craft for 10 s and not casting) frees the button.
local function staleCheck()
  if busy and now() - busy.at >= 10 and not (UnitCastingInfo and UnitCastingInfo("player")) then
    local o = busy
    busy = nil
    batchEnded(o, true)
    BavvbScanFavRefresh()
  end
end

-- One press = one order. Must run straight from the click (the game wants a key or mouse press behind a craft).
local function craftNext()
  local fav = BavvbScanFavorites
  if busy or not fav or fav.format ~= "bavvbfav" then return end
  local nx, why = nextCraft(fav)
  if not nx then note = why
  elseif not (C_TradeSkillUI and C_TradeSkillUI.CraftRecipe) then note = color(RED, "This client has no craft call.")
  else
    local ok, err = pcall(C_TradeSkillUI.CraftRecipe, nx.rid, nx.n)
    if ok then
      busy = { rid = nx.rid, name = nx.name, left = nx.n, total = nx.n, at = now(), sub = nx.sub, forName = nx.forName }
      if BavvbScanCraftNotice then BavvbScanCraftNotice:Hide() end
      selected = nx.rid
      note = "Crafting " .. nx.n .. " x " .. nx.name .. (nx.sub and (" for " .. nx.forName) or "") .. "."
      C_Timer.After(11, staleCheck)
    else
      note = color(RED, "The game refused the craft: " .. tostring(err))
    end
  end
  BavvbScanFavRefresh()
end

-- ---------- batch notice (Josh, 2026-12-05: he starts a batch, alt-tabs and misses its end) ----------
-- When a Craft next order ends, a panel over almost the whole screen (Josh, 2026-12-06: 75% x 70% still got missed behind
-- Chrome after an alt-tab) like the scan's SCAN SAVED one: green BATCH
-- DONE, or red BATCH STOPPED (interrupted, failed, or no word from the game), what was made, and a Craft next button
-- for the next order (a click is the key press the game wants behind a craft). Ready-check sound (raid warning when
-- stopped) and a flashing taskbar icon. Clicks pass through it except on its buttons; it closes with its X, when the
-- next order starts, or when the profession window closes. Nothing is crafted without a click.
local notice
local function makeNotice()
  if notice then return notice end
  local b = CreateFrame("Frame", "BavvbScanCraftNotice", UIParent)
  b:SetPoint("CENTER", UIParent, "CENTER", 0, 0)
  b:SetFrameStrata("DIALOG")
  b:EnableMouse(false)
  b.bg = b:CreateTexture(nil, "BACKGROUND")
  b.bg:SetAllPoints()
  b.edges = {}
  for _, side in ipairs({ { "TOPLEFT", "TOPRIGHT", "h" }, { "BOTTOMLEFT", "BOTTOMRIGHT", "h" }, { "TOPLEFT", "BOTTOMLEFT", "v" }, { "TOPRIGHT", "BOTTOMRIGHT", "v" } }) do
    local e = b:CreateTexture(nil, "BORDER")
    e:SetPoint(side[1])
    e:SetPoint(side[2])
    if side[3] == "h" then e:SetHeight(16) else e:SetWidth(16) end
    b.edges[#b.edges + 1] = e
  end
  local function text(size, flags)
    local f = b:CreateFontString(nil, "OVERLAY")
    f:SetFont(STANDARD_TEXT_FONT, size, flags)
    f:SetJustifyH("CENTER")
    return f
  end
  b.title = text(120, "THICKOUTLINE")
  b.title:SetPoint("BOTTOM", b, "CENTER", 0, 40)
  b.sub = text(44, "OUTLINE")
  b.sub:SetPoint("TOP", b, "CENTER", 0, 10)
  b.sub:SetTextColor(1, 1, 1)
  b.line = text(30, "")
  b.line:SetPoint("TOP", b.sub, "BOTTOM", 0, -30)
  b.line:SetTextColor(0.85, 0.85, 0.85)
  b.go = CreateFrame("Button", nil, b, "UIPanelButtonTemplate")
  b.go:SetSize(820, 64)
  b.go:SetPoint("BOTTOM", 0, 60)
  local gf = b.go:GetFontString()
  if gf then gf:SetFont(STANDARD_TEXT_FONT, 24, "") end
  b.go:SetScript("OnClick", function() craftNext() end)
  b.close = CreateFrame("Button", nil, b, "UIPanelCloseButton")
  b.close:SetSize(64, 64)
  b.close:SetPoint("TOPRIGHT", -10, -10)
  b.close:SetScript("OnClick", function() b:Hide() end)
  notice = b
  return b
end

-- The notice's button and bottom line: the next order, or why there is none (bags change after the last craft, so
-- the button is off for the first second, then this runs again, and on bag updates).
local function noticeNext()
  local b = notice
  if not b or not b:IsShown() then return end
  if busy then b:Hide(); return end -- an order started some other way
  if b.wait then b.go:SetText("Craft next"); b.go:Disable(); b.line:SetText(""); return end
  local fav = BavvbScanFavorites
  local nx, why
  if fav and fav.format == "bavvbfav" then nx, why = nextCraft(fav) else why = "no recipe file" end
  local shop = BavvbScanShop()
  if nx then
    b.go:SetText("Craft next: " .. nx.name .. " x" .. nx.n .. (nx.n < nx.count and (" of " .. nx.count) or "") .. (nx.sub and ("  for " .. nx.forName) or ""))
    b.go:Enable()
    local crafts = 0
    for _, e in ipairs(shop.recipes) do crafts = crafts + e.count end
    b.line:SetText("Queue: " .. #shop.recipes .. (#shop.recipes == 1 and " recipe, " or " recipes, ") .. crafts .. " crafts left")
  else
    b.go:SetText("Craft next")
    b.go:Disable()
    b.line:SetText(#shop.recipes == 0 and "Queue done." or (why:gsub("^%l", string.upper)))
  end
end

batchEnded = function(o, stopped)
  local b = makeNotice()
  local c = stopped and { 1, 0.25, 0.25 } or { 0.25, 1, 0.25 }
  local w, h = UIParent:GetWidth() * 0.96, UIParent:GetHeight() * 0.94 -- measured each time: the UI scale can change
  b:SetSize(w, h)
  for _, f in ipairs({ b.title, b.sub, b.line }) do f:SetWidth(w - 80) end
  b.bg:SetColorTexture(c[1] * 0.15, c[2] * 0.15, c[3] * 0.15, 0.85)
  for _, e in ipairs(b.edges) do e:SetColorTexture(c[1], c[2], c[3], 1) end
  b.title:SetTextColor(c[1], c[2], c[3])
  b.title:SetText(stopped and "BATCH STOPPED" or "BATCH DONE")
  local made = (o.total or 0) - math.max(0, o.left or 0)
  b.sub:SetText(made .. " x " .. o.name .. " made" .. (stopped and (" of " .. (o.total or "?")) or "") .. (o.sub and (" for " .. o.forName) or ""))
  b:Show()
  -- the bags may not hold the last craft's product yet: the button waits a second, or it could offer the wrong craft
  b.wait = true
  noticeNext()
  C_Timer.After(1, function() b.wait = nil; noticeNext() end)
  local kit = SOUNDKIT and SOUNDKIT[stopped and "RAID_WARNING" or "READY_CHECK"]
  if kit and PlaySound then pcall(PlaySound, kit, "Master") end
  if FlashClientIcon then pcall(FlashClientIcon) end
end

-- ---------- frame ----------

-- Column layouts per tab: name stretches, the rest are fixed widths from the right. `click` cells get a button.
local COLUMNS = {
  crafts = { { w = 44, j = "LEFT" }, { w = 74 }, { w = 74 }, { w = 40 }, { w = 40 } },
  queue = { { w = 64 }, { w = 48 }, { w = 74 }, { w = 80 } },
  shop = { { w = 44 }, { w = 44 }, { w = 44 }, { w = 44 }, { w = 74 }, { w = 74 } },
  stock = { { w = 44 }, { w = 44 }, { w = 48 }, { w = 58 }, { w = 66 }, { w = 66 } },
}
-- room on the right for a box + buttons (crafts: queue box + Add; queue: count box + up/down + x)
local ARROWS = 48 -- two 22-wide arrow buttons and their gaps
local CONTROLS = { crafts = 104, queue = 80 + ARROWS, shop = 0, stock = ARROWS + 4 } -- stock: a cover's - / + -- crafts: 12 px clear of the box's left border art (it clipped TSM)

local function fillTip(tt, tip)
  for n, line in ipairs(tip) do
    if n == 1 then tt:SetText(type(line) == "table" and line[1] or line)
    elseif type(line) == "table" then tt:AddDoubleLine(line[1], line[2], 0.9, 0.9, 0.9, 1, 1, 1)
    else tt:AddLine(line, 0.9, 0.9, 0.9, true) end
  end
end

local function setTip(owner, tip)
  if not tip then return end
  if type(tip) == "function" then tip = tip() end
  GameTooltip:SetOwner(owner, "ANCHOR_RIGHT")
  fillTip(GameTooltip, tip)
  GameTooltip:Show()
end

-- A row about an item (Josh, 2026-12-06): the game's own tooltip for the item (TSM adds its lines there as everywhere)
-- with the /bsf breakdown right under it, as one column beside the mouse. The column is measured once both are filled
-- and moved as a block so it stays on screen (2026-12-06: placed separately, a tall item tooltip was pushed down over
-- the breakdown); taller than the screen, the breakdown goes beside the item tooltip instead. The breakdown hangs from
-- the item tooltip, so it follows if the item tooltip grows (item data arriving late).
local breakdownTip
local GAP = 4
local function hideTips()
  GameTooltip:Hide()
  if breakdownTip then breakdownTip:Hide() end
end
local function placeTips(bd)
  local scale = UIParent:GetEffectiveScale()
  local x, y = GetCursorPosition()
  x, y = x / scale + 16, y / scale
  local screen = UIParent:GetHeight()
  local h1 = GameTooltip:GetHeight()
  local h2 = bd and bd:GetHeight() or 0
  GameTooltip:ClearAllPoints()
  if bd then bd:ClearAllPoints() end
  if not bd or h1 + GAP + h2 <= screen then
    local column = h1 + (bd and GAP + h2 or 0)
    -- the item tooltip's bottom a little above the mouse, so the breakdown starts near the mouse; then kept on screen
    local top = math.max(math.min(y + h1 + 8, screen), column)
    GameTooltip:SetPoint("TOPLEFT", UIParent, "BOTTOMLEFT", x, top)
    if bd then bd:SetPoint("TOPLEFT", GameTooltip, "BOTTOMLEFT", 0, -GAP) end
  else
    local top = math.max(math.min(y + h1 / 2, screen), math.max(h1, h2))
    GameTooltip:SetPoint("TOPLEFT", UIParent, "BOTTOMLEFT", x, top)
    bd:SetPoint("TOPLEFT", GameTooltip, "TOPRIGHT", GAP, 0)
  end
end
-- /bsf tips (Josh, 2026-12-06: "I want to try back and forth"): off = the breakdown alone beside the row, as before
function BavvbScanItemTipsToggle()
  BavvbScanDB.itemTips = not BavvbScanDB.itemTips or nil
  print("|cff33ff99BavvbScan|r: hovering a /bsf row now shows " .. (BavvbScanDB.itemTips
    and "the game's item tooltip with the breakdown under it." or "the breakdown only, beside the row (as before).")
    .. " Type /bsf tips to switch.")
end

local function setItemTips(owner, item, tip)
  GameTooltip:SetOwner(owner, "ANCHOR_NONE")
  GameTooltip:SetPoint("TOPLEFT", UIParent, "BOTTOMLEFT", 0, 0) -- placed properly once measured
  GameTooltip:SetHyperlink("item:" .. item)
  GameTooltip:Show()
  if type(tip) == "function" then tip = tip() end
  local bd
  if tip then
    if not breakdownTip then
      breakdownTip = CreateFrame("GameTooltip", "BavvbScanBreakdownTip", UIParent, "GameTooltipTemplate")
      breakdownTip:SetClampedToScreen(true)
    end
    bd = breakdownTip
    bd:SetOwner(owner, "ANCHOR_NONE")
    bd:SetPoint("TOPLEFT", UIParent, "BOTTOMLEFT", 0, 0)
    fillTip(bd, tip)
    bd:Show()
  end
  placeTips(bd)
end

local function makeRow(i, parent)
  local b = CreateFrame("Button", nil, parent or list)
  b:SetHeight(ROW)
  local function fs(justify)
    local f = b:CreateFontString(nil, "OVERLAY", "GameFontHighlight")
    f:SetFont(STANDARD_TEXT_FONT, SIZE, "")
    f:SetJustifyH(justify)
    f:SetWordWrap(false)
    return f
  end
  b.star = CreateFrame("Button", nil, b)
  b.star:SetSize(16, ROW)
  b.star:SetPoint("LEFT", b, "LEFT", 0, 0)
  b.star.text = b.star:CreateFontString(nil, "OVERLAY", "GameFontHighlight")
  b.star.text:SetFont(STANDARD_TEXT_FONT, SIZE, "")
  b.star.text:SetAllPoints()
  b.star:SetScript("OnClick", function(self) local s = self:GetParent().spec; if s and s.starClick then s.starClick() end end)
  b.star:SetScript("OnEnter", function(self)
    self:GetParent().hl:Show()
    setTip(self, { "Star", "Starred recipes stay at the top of Crafts whatever the sort and filters." })
  end)
  b.star:SetScript("OnLeave", function(self) self:GetParent().hl:Hide(); GameTooltip:Hide() end)
  b.name = fs("LEFT")
  b.cells = {}
  for c = 1, 6 do
    b.cells[c] = fs("RIGHT")
    local cb = CreateFrame("Button", nil, b)
    cb:SetAllPoints(b.cells[c])
    if cb.RegisterForClicks then cb:RegisterForClicks("LeftButtonUp", "RightButtonUp") end
    cb:SetScript("OnClick", function(self, mouse)
      local s = self:GetParent().spec
      if mouse == "RightButton" then if s and s.rightClick then s.rightClick() end return end
      if s and s.cellClick and s.cellClick[c] then s.cellClick[c]()
      elseif s and s.onClick then s.onClick() end -- a cell with only a hover tip clicks like the rest of the row
    end)
    cb:SetScript("OnEnter", function(self)
      local s = self:GetParent().spec
      self:GetParent().hl:Show()
      if s and s.cellTip and s.cellTip[c] then setTip(self, s.cellTip[c]) end
    end)
    cb:SetScript("OnLeave", function(self) self:GetParent().hl:Hide(); GameTooltip:Hide() end)
    cb:Hide()
    b.cells[c].btn = cb
  end
  b.hl = b:CreateTexture(nil, "BACKGROUND")
  b.hl:SetAllPoints()
  b.hl:SetColorTexture(1, 1, 1, 0.08)
  b.hl:Hide()
  b.sel = b:CreateTexture(nil, "BACKGROUND")
  b.sel:SetAllPoints()
  b.sel:SetColorTexture(1, 0.82, 0, 0.12)
  b.sel:Hide()
  b:SetScript("OnEnter", function(self)
    local s = self.spec
    if s and (s.onClick or s.tip or s.item) then self.hl:Show() end
    if s and s.item and BavvbScanDB.itemTips then setItemTips(self, s.item, s.tip)
    elseif s then setTip(self, s.tip) end
  end)
  b:SetScript("OnLeave", function(self) self.hl:Hide(); hideTips() end)
  if b.RegisterForClicks then b:RegisterForClicks("LeftButtonUp", "RightButtonUp") end
  b:SetScript("OnClick", function(self, mouse)
    local s = self.spec
    if mouse == "RightButton" then if s and s.rightClick then s.rightClick() end return end -- Crafts: add to stock
    if s and s.onClick then s.onClick() end
  end)
  b:EnableMouseWheel(true)
  b:SetScript("OnMouseWheel", function(_, d) BavvbScanCraftScroll(-d * 3) end)
  if i then rows[i] = b end
  return b
end

local function visibleRows()
  local h = (panel and panel:GetHeight() or H) - LIST_TOP - PAD - 34
  return math.max(5, math.floor(h / ROW))
end

-- One line on a row button. A box being typed in keeps its text only while the same line (key) stays on it.
local function drawRow(b, s, cols, controls)
  if b.box and b.box:HasFocus() and (not s.box or b.box.editKey ~= s.key) then b.box:ClearFocus() end
  b.spec = s
  -- the fixed columns, laid out from the right (the last column is rightmost); the name takes what is left
  local right = -(controls > 0 and controls or 4)
  for c = 6, 1, -1 do
    local col, cell = cols[c], b.cells[c]
    cell:ClearAllPoints()
    if col and s.cells and s.cells[c] ~= nil then
      cell:SetPoint("RIGHT", b, "RIGHT", right, 0)
      cell:SetWidth(col.w)
      cell:SetJustifyH(col.j or "RIGHT")
      cell:SetText(s.cells[c])
      cell:Show()
      if (s.cellClick and s.cellClick[c]) or (s.cellTip and s.cellTip[c]) then cell.btn:Show() else cell.btn:Hide() end
    else
      cell:SetText("")
      cell:Hide()
      cell.btn:Hide()
    end
    if col then right = right - col.w - 6 end
  end
  if not s.cells and not s.box and not s.btn then right = -4 end -- a plain line (message, heading) uses the full width
  local left = s.indent or 0
  if s.star ~= nil then
    b.star.text:SetText(s.star and color(GOLD, "*") or color(GREY, "·"))
    b.star:Show()
    left = left + 18
  else b.star:Hide() end
  b.name:ClearAllPoints()
  b.name:SetPoint("LEFT", b, "LEFT", left, 0)
  b.name:SetPoint("RIGHT", b, "RIGHT", right, 0)
  setName(b.name, s, (b:GetWidth() or 0) - left + right)
  if s.rid and s.rid == selected then b.sel:Show() else b.sel:Hide() end
  -- a number box and/or a button on the right
  if s.box then
    if not b.box then
      b.box = CreateFrame("EditBox", nil, b, "InputBoxTemplate")
      b.box:SetSize(44, ROW - 2)
      b.box:SetAutoFocus(false)
      b.box:SetNumeric(true)
      b.box:SetMaxLetters(4)
      b.box:SetJustifyH("RIGHT")
      b.box:SetScript("OnEnterPressed", function(self) self:ClearFocus() end)
      b.box:SetScript("OnEscapePressed", function(self) self.cancel = true; self:ClearFocus() end)
      b.box:SetScript("OnEditFocusGained", function(self)
        local spec = self:GetParent().spec
        self.editing, self.editKey = spec and spec.box, spec and spec.key
      end)
      b.box:SetScript("OnEditFocusLost", function(self)
        local editing, cancel = self.editing, self.cancel
        self.editing, self.editKey, self.cancel = nil, nil, nil
        if editing and not cancel then editing.set(tonumber(self:GetText() or "")) end
        C_Timer.After(0, BavvbScanFavRefresh) -- not now: this can run in the middle of a layout
      end)
    end
    b.box:ClearAllPoints()
    b.box:SetPoint("RIGHT", b, "RIGHT", -(s.btn and (s.btn.width or 40) + 6 or 4) - (s.arrows and ARROWS or 0), 0)
    if not b.box:HasFocus() then b.box:SetText(tostring(s.box.get())) end
    b.box:Show()
  elseif b.box then b.box:ClearFocus(); b.box:Hide() end
  if s.btn then
    if not b.btn then
      b.btn = CreateFrame("Button", nil, b, "UIPanelButtonTemplate")
      b.btn:SetHeight(ROW)
      b.btn:SetScript("OnClick", function(self)
        local spec = self:GetParent().spec
        if spec and spec.btn then spec.btn.onClick(self:GetParent()) end
      end)
    end
    b.btn:ClearAllPoints()
    b.btn:SetPoint("RIGHT", b, "RIGHT", -2, 0)
    b.btn:SetWidth(s.btn.width or 40)
    b.btn:SetText(s.btn.text)
    b.btn:Show()
  elseif b.btn then b.btn:Hide() end
  -- up / down arrows between the box and the button (the queue's order)
  if s.arrows then
    if not b.up then
      for _, k in ipairs({ "up", "down" }) do
        local a = CreateFrame("Button", nil, b, "UIPanelButtonTemplate")
        a:SetSize(22, ROW)
        a:SetText(k == "up" and "^" or "v") -- set again on each draw (Stock's cover uses - / +)
        a:SetScript("OnClick", function(self)
          local spec = self:GetParent().spec
          local fn = spec and spec.arrows and spec.arrows[k]
          if fn then fn() end
        end)
        a:SetScript("OnEnter", function(self)
          self:GetParent().hl:Show()
          local spec = self:GetParent().spec
          local tip = spec and spec.arrows and spec.arrows.tips and spec.arrows.tips[k]
          setTip(self, tip or { k == "up" and "Move up" or "Move down", "Craft next takes the first recipe from the top that your bags allow." })
        end)
        a:SetScript("OnLeave", function(self) self:GetParent().hl:Hide(); GameTooltip:Hide() end)
        b[k] = a
      end
    end
    local right = -((s.btn and (s.btn.width or 40) or 0) + 4)
    b.down:ClearAllPoints(); b.down:SetPoint("RIGHT", b, "RIGHT", right, 0)
    b.up:ClearAllPoints(); b.up:SetPoint("RIGHT", b.down, "LEFT", -2, 0)
    for _, k in ipairs({ "up", "down" }) do
      b[k]:SetText((s.arrows.text and s.arrows.text[k]) or (k == "up" and "^" or "v"))
      if s.arrows[k] then b[k]:Enable() else b[k]:Disable() end
      b[k]:Show()
    end
  elseif b.up then b.up:Hide(); b.down:Hide() end
  b:Show()
end

local function layout()
  local cols, controls = COLUMNS[tab()], CONTROLS[tab()]
  if header then drawRow(panel.header, header, cols, controls) else panel.header:Hide() end
  local n = visibleRows()
  local maxOff = math.max(0, #specs - n)
  if offset > maxOff then offset = maxOff end
  if offset < 0 then offset = 0 end
  for i = 1, n do
    local s = specs[offset + i]
    local b = rows[i] or makeRow(i)
    b:ClearAllPoints()
    b:SetPoint("TOPLEFT", list, "TOPLEFT", 0, -(i - 1) * ROW)
    b:SetPoint("RIGHT", list, "RIGHT", 0, 0)
    if s then drawRow(b, s, cols, controls)
    else
      if b.box then b.box:ClearFocus(); b.box:Hide() end
      b:Hide(); b.spec = nil
    end
  end
  for i = n + 1, #rows do rows[i]:Hide(); rows[i].spec = nil end
  if maxOff > 0 then
    slider:SetMinMaxValues(0, maxOff)
    slider.updating = true
    slider:SetValue(offset)
    slider.updating = nil
    slider:Show()
  else slider:Hide() end
end

-- redraw the visible rows (not a recalculation) once, a moment after stock changed
local redrawPending
local function redrawSoon(delay)
  if redrawPending or not (panel and panel:IsShown()) then return end
  redrawPending = true
  C_Timer.After(delay, function() redrawPending = false; stockCache = {}; if panel and panel:IsShown() then layout() end end)
end
-- CraftSync.lua: the other account's stock changed
function BavvbScanStockRedraw()
  stockCache = {} -- also while the window is closed: opening it later must not show the old counts (2026-12-12)
  redrawSoon(0.5)
end
-- "A buyer has been found for your auction of %s." up to the item name
local SOLD_PREFIX = ERR_AUCTION_SOLD_S and ERR_AUCTION_SOLD_S:match("^(.-)%%s") or nil

function BavvbScanCraftScroll(delta)
  offset = offset + delta
  if panel and panel:IsShown() then layout() end
end

local function button(parent, w, text, fn)
  local b = CreateFrame("Button", nil, parent, "UIPanelButtonTemplate")
  b:SetSize(w, 22)
  b:SetText(text)
  b:SetScript("OnClick", function(self) if self.onClick then self.onClick() end end)
  b.onClick = fn
  return b
end

local restoreHost -- compact mode (below): puts the profession window back to its own size
local function makePanel()
  if panel then return panel end
  local p = CreateFrame("Frame", "BavvbScanFavPanel", UIParent)
  p:SetSize(W, H)
  p:SetFrameStrata("HIGH")
  p:SetClampedToScreen(true)
  p:EnableMouse(true)
  p:SetMovable(true)
  p:RegisterForDrag("LeftButton")
  -- movable on its own and in compact mode (Josh, 2026-12-06); docked beside the profession window it follows that
  p:SetScript("OnDragStart", function(self)
    if mode == "alone" or (mode == "profession" and BavvbScanDB.compact) then self:StartMoving() end
  end)
  p:SetScript("OnDragStop", function(self)
    self:StopMovingOrSizing()
    local x, y = self:GetLeft(), self:GetTop()
    if not (x and y) then return end
    if mode == "alone" then BavvbScanDB.favPos = { x, y } else BavvbScanDB.compactPos = { x, y, self:GetHeight() } end
  end)
  p.bg = p:CreateTexture(nil, "BACKGROUND")
  p.bg:SetAllPoints()
  p.bg:SetColorTexture(0.05, 0.05, 0.06, 0.95)
  for _, side in ipairs({ { "TOPLEFT", "TOPRIGHT", "h" }, { "BOTTOMLEFT", "BOTTOMRIGHT", "h" }, { "TOPLEFT", "BOTTOMLEFT", "v" }, { "TOPRIGHT", "BOTTOMRIGHT", "v" } }) do
    local e = p:CreateTexture(nil, "BORDER")
    e:SetPoint(side[1])
    e:SetPoint(side[2])
    if side[3] == "h" then e:SetHeight(1) else e:SetWidth(1) end
    e:SetColorTexture(0.45, 0.38, 0.2, 1)
  end
  p.title = p:CreateFontString(nil, "OVERLAY", "GameFontNormalLarge")
  p.title:SetPoint("TOPLEFT", PAD, -PAD)
  p.title:SetJustifyH("LEFT")
  p.sub = p:CreateFontString(nil, "OVERLAY", "GameFontDisable")
  p.sub:SetPoint("TOPLEFT", p.title, "BOTTOMLEFT", 0, -3)
  p.sub:SetPoint("RIGHT", p, "RIGHT", -PAD, 0)
  p.sub:SetJustifyH("LEFT")
  p.sub:SetWordWrap(false)
  p.close = CreateFrame("Button", nil, p, "UIPanelCloseButton")
  p.close:SetPoint("TOPRIGHT", 2, 2)
  p.close:SetScript("OnClick", function()
    if mode == "profession" then closedFor = profession; restoreHost(ProfessionsFrame or TradeSkillFrame) end -- never left invisible
    p:Hide()
  end)
  -- tabs
  p.tabs = {}
  local prev
  -- Josh's order (2026-12-12): Crafts, Shopping, Queue, Stock
  for _, t in ipairs({ { "crafts", "Crafts" }, { "shop", "Shopping" }, { "queue", "Queue" }, { "stock", "Stock" } }) do
    local b = button(p, 90, t[2], function() BavvbScanDB.craftTab = t[1]; offset = 0; note = nil; BavvbScanFavRefresh() end)
    if prev then b:SetPoint("LEFT", prev, "RIGHT", 4, 0) else b:SetPoint("TOPLEFT", PAD, -50) end
    b.key, b.label = t[1], t[2]
    p.tabs[#p.tabs + 1] = b
    prev = b
  end
  p.prof = button(p, 150, "", nil) -- the profession shown, when on its own: click for the next
  p.prof:SetPoint("TOPRIGHT", -PAD, -50)
  -- docked: Compact shrinks the profession window out of sight (still open, so crafting works) and puts /bsf in its place
  p.compact = button(p, 150, "", function() BavvbScanCompactToggle() end)
  p.compact:SetPoint("TOPRIGHT", -PAD, -50)
  p.compact:SetScript("OnEnter", function(self)
    setTip(self, BavvbScanDB.compact
      and { "Full window", "Brings the profession window back and docks this window beside it again." }
      or { "Compact", "Shrinks the profession window out of sight and puts this window in its place. The profession window stays open, so Craft next keeps working; clicking a recipe still selects it there.", "Click again (Full window) to bring it back. Kept until you switch it off." })
  end)
  p.compact:SetScript("OnLeave", function() GameTooltip:Hide() end)
  p.compact:Hide()
  -- the Crafts filters
  p.search = CreateFrame("EditBox", nil, p, "InputBoxTemplate")
  p.search:SetSize(160, 20)
  p.search:SetAutoFocus(false)
  p.search:SetPoint("TOPLEFT", PAD + 6, -78)
  p.search:SetScript("OnTextChanged", function(self)
    local t = (self:GetText() or ""):lower()
    if t ~= search then search = t; offset = 0; BavvbScanFavRefresh() end
  end)
  p.search:SetScript("OnEnterPressed", function(self) self:ClearFocus() end)
  p.search:SetScript("OnEscapePressed", function(self) self:SetText(""); self:ClearFocus() end)
  p.searchLabel = p:CreateFontString(nil, "OVERLAY", "GameFontDisable")
  p.searchLabel:SetPoint("LEFT", p.search, "RIGHT", 6, 0)
  p.searchLabel:SetText("search")
  p.fProfit = button(p, 130, "", function() local _, f = settings(); f.profitable = not f.profitable; offset = 0; BavvbScanFavRefresh() end)
  p.fProfit:SetPoint("LEFT", p.searchLabel, "RIGHT", 12, 0)
  p.fUnknown = button(p, 150, "", function() local _, f = settings(); f.unknown = not f.unknown; offset = 0; BavvbScanFavRefresh() end)
  p.fUnknown:SetPoint("LEFT", p.fProfit, "RIGHT", 4, 0)
  -- the Queue's Craft next button (the line where Crafts has its filters)
  p.craft = button(p, 400, "", craftNext)
  p.craft:SetHeight(26)
  p.craft:SetPoint("TOPLEFT", PAD, -76)
  p.craftInfo = p:CreateFontString(nil, "OVERLAY", "GameFontDisable")
  p.craftInfo:SetPoint("LEFT", p.craft, "RIGHT", 10, 0)
  p.craftInfo:SetPoint("RIGHT", p, "RIGHT", -PAD, 0)
  p.craftInfo:SetJustifyH("LEFT")
  p.craftInfo:SetWordWrap(false)
  p.craftInfo2 = p:CreateFontString(nil, "OVERLAY", "GameFontDisable")
  p.craftInfo2:SetPoint("TOPLEFT", p.craft, "RIGHT", 10, -1)
  p.craftInfo2:SetPoint("RIGHT", p, "RIGHT", -PAD, 0)
  p.craftInfo2:SetJustifyH("LEFT")
  p.craftInfo2:SetWordWrap(false)
  -- the batch countdown: twice a second while the Queue tab shows (only this text, not the list)
  local tick = 0
  p:SetScript("OnUpdate", function(_, elapsed)
    tick = tick + elapsed
    if tick < 0.5 then return end
    tick = 0
    if tab() == "queue" and p.craftInfo:IsShown() and BavvbScanFavorites then showTimes() end
  end)
  -- column headers (drawn like a row), then the list
  p.header = makeRow(nil, p)
  p.header:SetPoint("TOPLEFT", PAD, -(LIST_TOP - ROW - 2))
  p.header:SetPoint("RIGHT", p, "RIGHT", -PAD - 18, 0)
  list = CreateFrame("Frame", nil, p)
  list:SetPoint("TOPLEFT", PAD, -LIST_TOP)
  list:SetPoint("BOTTOMRIGHT", -PAD - 18, PAD + 34)
  list:EnableMouseWheel(true)
  list:SetScript("OnMouseWheel", function(_, d) BavvbScanCraftScroll(-d * 3) end)
  -- a plain scroll bar (no template: the Forever client's UI may lack the old ones)
  slider = CreateFrame("Slider", nil, p)
  slider:SetOrientation("VERTICAL")
  slider:SetPoint("TOPRIGHT", -PAD, -LIST_TOP)
  slider:SetPoint("BOTTOMRIGHT", -PAD, PAD + 34)
  slider:SetWidth(12)
  slider.track = slider:CreateTexture(nil, "BACKGROUND")
  slider.track:SetAllPoints()
  slider.track:SetColorTexture(1, 1, 1, 0.06)
  slider.thumb = slider:CreateTexture(nil, "OVERLAY")
  slider.thumb:SetColorTexture(0.45, 0.38, 0.2, 1)
  slider.thumb:SetSize(12, 30)
  slider:SetThumbTexture(slider.thumb)
  slider:SetValueStep(1)
  slider:SetScript("OnValueChanged", function(self, v)
    if self.updating then return end
    offset = math.floor(v + 0.5)
    layout()
  end)
  -- the bar along the bottom
  local bar = CreateFrame("Frame", nil, p)
  bar:SetPoint("BOTTOMLEFT", PAD, PAD)
  bar:SetPoint("BOTTOMRIGHT", -PAD, PAD)
  bar:SetHeight(24)
  local rule = bar:CreateTexture(nil, "BORDER")
  rule:SetPoint("TOPLEFT", 0, 4)
  rule:SetPoint("TOPRIGHT", 0, 4)
  rule:SetHeight(1)
  rule:SetColorTexture(0.45, 0.38, 0.2, 0.6)
  bar.text = bar:CreateFontString(nil, "OVERLAY", "GameFontHighlight")
  bar.text:SetFont(STANDARD_TEXT_FONT, SIZE, "")
  bar.text:SetPoint("LEFT", 0, 0)
  bar.text:SetJustifyH("LEFT")
  bar.b2 = button(bar, 70, "", nil)
  bar.b2:SetPoint("RIGHT", 0, 0)
  bar.b1 = button(bar, 86, "", nil)
  bar.b1:SetPoint("RIGHT", bar.b2, "LEFT", -4, 0)
  bar.name = CreateFrame("EditBox", nil, bar, "InputBoxTemplate")
  bar.name:SetSize(130, 20)
  bar.name:SetAutoFocus(false)
  bar.name:SetMaxLetters(40)
  bar.name:SetPoint("RIGHT", bar.b1, "LEFT", -10, 0)
  -- whether Make list adds what Stock is short of (Josh, 2026-12-12: "let the restock be overridable"); saved, on by default
  bar.stock = button(bar, 76, "", nil)
  bar.stock:SetPoint("RIGHT", bar.name, "LEFT", -12, 0)
  bar.stock:SetScript("OnEnter", function(self)
    GameTooltip:SetOwner(self, "ANCHOR_TOP")
    GameTooltip:SetText("Stock in the list")
    GameTooltip:AddLine("On: Make list adds what the Stock tab is short of, after the queue's reagents.", 1, 1, 1, true)
    GameTooltip:AddLine("Off: the list has only the queue's reagents. Click to switch; it stays as you leave it.", 1, 1, 1, true)
    GameTooltip:Show()
  end)
  bar.stock:SetScript("OnLeave", function() GameTooltip:Hide() end)
  bar.name:SetScript("OnEnterPressed", function(self) self:ClearFocus() end)
  bar.name:SetScript("OnEscapePressed", function(self) self.cancel = true; self:ClearFocus() end)
  bar.name:SetScript("OnEditFocusLost", function(self)
    local cancel = self.cancel
    self.cancel = nil
    if not cancel then
      local t = ((self:GetText() or ""):gsub("^%s+", ""):gsub("%s+$", ""))
      BavvbScanShop().name = t ~= "" and t or DEFAULT_LIST
    end
    C_Timer.After(0, BavvbScanFavRefresh)
  end)
  p.bar = bar
  p:Hide()
  panel = p
  return p
end

-- ---------- prices and the queue's sums ----------

-- The price book, intermediates and each recipe's row, kept until the prices can have changed (a new /bscan, a new
-- hourly file or recipe file after /reload, another faction), so clicks, sorting and bag changes don't recost
-- hundreds of recipes. res.row(rid) gives a recipe's row.
local cache = {}
function prices(fav)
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

local function apiTip(book)
  local t = clock(book.apiTime)
  if book.scanTime and book.apiTime and book.apiTime > book.scanTime then
    return "° Hourly API price (" .. (t or "?") .. "): newer than your /bscan (" .. clock(book.scanTime) .. ")."
  end
  return "° Hourly API price (" .. (t or "?") .. "): not in your /bscan" .. (book.scanTime and "" or " (no scan on this faction yet)") .. "."
end

-- The Crafts row's tag after the name (Josh, 2026-12-12): cost now vs the 7-day average, green below, red above; nothing
-- when the history is missing or the two round to the same %. Worked out when the row is drawn (rows on screen only).
local function historyTag(r)
  local fav = BavvbScanFavorites
  local h = r.cheapest and fav and fav.recipes and fav.recipes[r.id] and prices(fav).history(r.id)
  if not (h and h.avg and h.avg > 0) then return "" end
  local pct = math.floor(math.abs(r.cheapest / h.avg - 1) * 100 + 0.5) -- rounded as in the hover's "(now N% below)"
  if pct == 0 then return "" end
  if r.cheapest < h.avg then return "  " .. color(GREEN, "-" .. pct .. "%") end
  return "  " .. color(RED, "+" .. pct .. "%")
end

-- Under Cost: the recipe's 7-day average and low cost (Josh, 2026-12-11: craft ahead when making it is cheap now).
-- Cost now stays this window's own (your /bscan, API filling gaps); the history is the hourly API data.
local function historyLines(t, r)
  local fav = BavvbScanFavorites
  local h = fav and fav.recipes and fav.recipes[r.id] and prices(fav).history(r.id)
  if not h then return end
  if not h.avg then
    t[#t + 1] = color(GREY, "7-day cost: not enough hourly prices yet (" .. h.hours .. " of " .. h.of .. " hours priced)")
    return
  end
  local vs = ""
  if r.cheapest and h.avg > 0 then
    local pct = math.floor(math.abs(r.cheapest / h.avg - 1) * 100 + 0.5)
    if pct == 0 then vs = "  (now about the same)"
    else vs = "  (now " .. pct .. "% " .. (r.cheapest < h.avg and "below" or "above") .. ")" end
  end
  t[#t + 1] = { "7-day average" .. color(GREY, vs), money(h.avg) }
  t[#t + 1] = { "7-day low" .. color(GREY, "  (1 hour in 10 was cheaper)"), money(h.low) }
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

-- The hover on a recipe: each reagent (each and total), the cost, every exit (the one used marked), sold/day.
-- choice (stockChoice; the Crafts tab): reagents from stock marked, cost and profit at the cheaper of stock or buying.
local function recipeTip(r, used, book, knownNow, choice)
  if choice and choice.saved < 0.5 then choice = nil end
  local t = { r.name .. (r.made ~= 1 and color(GREY, "  (makes " .. qtyText(r.made) .. ")") or "") }
  local anyApi = false
  for _, l in ipairs(r.lines) do
    if l.source == "api" then anyApi = true end
    local src = SOURCE[l.source or ""] or ""
    local fromStock = choice and choice.per[l]
    if fromStock then
      t[#t + 1] = { qtyText(l.qty) .. " " .. (l.name or "?") .. color(GREEN, "  stock") .. color(GREY, "  " .. money(math.floor(fromStock / l.qty + 0.5)) .. " each"),
        money(math.floor(fromStock + 0.5)) }
    else
      t[#t + 1] = { qtyText(l.qty) .. " " .. (l.name or "?") .. color(GREY, (src ~= "" and ("  " .. src) or "") .. (l.unit and ("  " .. money(l.unit) .. " each") or "")),
        l.unit and priced(l.total, l.source) or color(RED, "unpriced") }
    end
    if l.craft and l.craft.used then
      for _, s in ipairs(l.craft.lines) do
        if s.source == "api" then anyApi = true end
        t[#t + 1] = { color(GREY, "    " .. qtyText(s.qty) .. " " .. (s.name or "?")), color(GREY, s.unit and money(s.total) or "unpriced") }
      end
    end
  end
  if choice then
    t[#t + 1] = { color(GOLD, "Cost") .. color(GREY, "  (stock where cheaper)"), money(math.floor(choice.cost + 0.5)) }
    t[#t + 1] = { "Cost, today's prices", money(r.cheapest) }
  else
    t[#t + 1] = { color(GOLD, "Cost"), money(r.cheapest) }
  end
  historyLines(t, r)
  -- only the exit in use (Josh, 2026-12-06), labelled Profit to line up with Cost; the others are on the Exit cell
  if used then
    local at = exitShort(used.name)
    if used.name == "AH" and r.ahPrice then at = at .. ", sells " .. money(r.ahPrice) .. " each" end
    if choice and used.profit then
      t[#t + 1] = { color(GOLD, "Profit") .. color(GREY, "  (" .. at .. ")"), profitText(used.profit + choice.saved) }
      t[#t + 1] = { "Profit, today's prices", profitText(used.profit) }
    else
      t[#t + 1] = { color(GOLD, "Profit") .. color(GREY, "  (" .. at .. ")"), profitText(used.profit) }
    end
  else
    t[#t + 1] = { color(GOLD, "Profit"), color(GREY, "no exit") }
  end
  if #r.unpriced > 0 then t[#t + 1] = color(GREY, table.concat(r.unpriced, ", ") .. " unpriced") end
  if choice then t[#t + 1] = color(GREY, "Stock: units you hold (both accounts) at what you paid, used where cheaper than buying today, cheapest first.") end
  local ours, tsm = Core.sold(BavvbScanApi, book.faction, r.product)
  t[#t + 1] = color(GREY, "Sold / day: " .. perDay(ours) .. " here (our estimate, 7 days), " .. perDay(tsm) .. " TSM region")
  if anyApi then t[#t + 1] = color(GREY, apiTip(book)) end
  t[#t + 1] = color(GREY, knownNow and "Click: open it in the profession window." or "Not known by this character.")
  return t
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
  return { bags = bags, here = here, alts = alts, partner = partner, total = bags + here + alts + partner }
end

-- The queue's reagents from your stock (Josh, 2026-12-12: buy "because I am missing them or they are cheaper than my
-- stock", and show what to grab): on each AH line, the units held anywhere (both accounts) are used unless they were
-- paid more than today's price (then buying is cheaper); the rest is bought. Sets l.held (used from stock), l.buy,
-- l.get (to fetch: used beyond what the bags hold), l.where, l.dearer (held but dearer than buying).
local function fromStock(need, res)
  for _, l in ipairs(need.buy) do
    local w = whereHeld(l.item)
    local ok = w.total
    local p = res.book.price(l.item).reagent
    if p and BavvbScanLots and BavvbScanBookCore then
      ok = math.min(ok, math.floor(BavvbScanBookCore.unitsAtOrBelow(BavvbScanLots(l.item, res.faction), stockCount(l.item), p) + 1e-9))
    end
    local use = math.min(l.need, ok)
    l.held, l.buy = use, l.need - use
    l.get = math.max(0, use - w.bags)
    l.where, l.dearer = w, math.max(0, math.min(l.need, w.total) - use)
  end
end

-- Vendor items bought on the AH instead, at a fixed max price in copper (Josh, 2026-12-12: Rune Thread, at most 50s,
-- its vendor price). They leave the vendor lines for the reagent lines (Make list, Get/Buy from stock); their cost in
-- the calculations stays as it was.
BavvbScanAHInstead = BavvbScanAHInstead or { [14341] = 5000 } -- Rune Thread
local AH_INSTEAD = BavvbScanAHInstead

local function shopping(fav, res)
  local shop = BavvbScanShop()
  local list = Core.shopping(fav, res.inter, shop.recipes, held)
  local need = Core.toBuy(list, held)
  for i = #need.vendor, 1, -1 do
    if AH_INSTEAD[need.vendor[i].item] then table.insert(need.buy, table.remove(need.vendor, i)) end
  end
  fromStock(need, res)
  local qprice, depth = Core.queuePrices(res.book, need)
  local check = Core.checkList(fav, res.book.price, res.inter, shop.recipes, { pct = shop.ret, by = shop.retBy }, shop.exits, qprice)
  for id, cap in pairs(AH_INSTEAD) do check.caps[id] = cap end
  return list, check, need, qprice, depth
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
      say("queue: " .. color(RED, c.name) .. (c.profit and (" makes " .. money(c.profit) .. " per craft on " .. (c.exit or "?")) or " can't be priced")
        .. ", under the " .. pctText(c.pct) .. " return it must keep.")
    end
  end
end

-- ---------- stock targets (2.19, Josh 2026-12-12) ----------
-- The Stock tab: a few days of the materials that get gouged and a few of each crafted good, counted in the
-- common pool (both accounts). Targets are kept by CraftSync.lua (BavvbScanStockTargets / BavvbScanTargetSet), which
-- sends every change to the other account. Materials short of their target go on the Auctionator list at their 7-day
-- price at most (so a gouged material isn't bought); crafted goods short of theirs can be queued with one button.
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
craftedTarget = function(id)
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

local function stockTipLine(id)
  local e = stockTargets()[id]
  if e and (e.n or 0) > 0 then return "In Stock: target " .. e.n .. "." end
  return "Right-click: add to Stock, target " .. STOCK_CRAFTED .. "."
end

-- Asks for a stock target in a small Blizzard dialog (0 or blank removes the line).
local function askTarget(id, k, name)
  if not (StaticPopupDialogs and StaticPopup_Show) then return end
  StaticPopupDialogs.BAVVBSCAN_TARGET = StaticPopupDialogs.BAVVBSCAN_TARGET or {
    text = "%s", button1 = ACCEPT or "Accept", button2 = CANCEL or "Cancel", hasEditBox = true,
    timeout = 0, whileDead = true, hideOnEscape = true, preferredIndex = 3,
    OnShow = function(self, data)
      local eb = self.editBox or self.EditBox or (self.GetEditBox and self:GetEditBox())
      if eb then eb:SetText(data and data.cur or ""); eb:HighlightText() end
    end,
    OnAccept = function(self, data)
      local eb = self.editBox or self.EditBox or (self.GetEditBox and self:GetEditBox())
      if eb and data then data.set(eb:GetText()) end
    end,
    EditBoxOnEnterPressed = function(self, data)
      local d = data or (self:GetParent() and self:GetParent().data)
      if d then d.set(self:GetText()) end
      self:GetParent():Hide()
    end,
    EditBoxOnEscapePressed = function(self) self:GetParent():Hide() end,
  }
  local e = stockTargets()[id]
  local hint = k == "m" and "units across both accounts; blank = from the covers, 0 removes it" or "units across both accounts; 0 or blank removes it"
  StaticPopup_Show("BAVVBSCAN_TARGET", "Stock target for " .. name .. "\n(" .. hint .. ")", nil,
    { cur = (e and not e.auto and (e.n or 0) > 0) and tostring(e.n) or "", set = function(text)
      local typed = (text or ""):gsub("[%s,]", "")
      local n = tonumber(typed) or 0
      if k == "m" and typed == "" then
        setTarget(id, 0, "m", nil, true)
        note = "Stock: " .. name .. " target from the covers."
      else
        setTarget(id, n, k, k == "c" and e and e.cover or nil, nil)
        note = n > 0 and ("Stock: " .. name .. " target " .. math.floor(n) .. ".") or ("Stock: " .. name .. " removed.")
      end
      BavvbScanFavRefresh()
    end })
end

-- From a Crafts row (right-click): a crafted good in at the starting target, or its target asked when already in.
local function addToStock(id, k, name)
  local e = stockTargets()[id]
  if e and (e.n or 0) > 0 then askTarget(id, e.k or k, name) return end
  setTarget(id, STOCK_CRAFTED, k, 0)
  note = "Stock: added " .. name .. ", target " .. STOCK_CRAFTED .. " (Stock tab: click the number to change it; + on its cover keeps materials for it)."
  say(note)
  BavvbScanFavRefresh()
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

-- Asks for a material to add: shift-click it (bags, a recipe, the AH, chat) or type its name; then its target.
local addBox -- the dialog's edit box while it is open (shift-clicked links go into it)
local function askMaterial()
  if not (StaticPopupDialogs and StaticPopup_Show) then return end
  StaticPopupDialogs.BAVVBSCAN_STOCKITEM = StaticPopupDialogs.BAVVBSCAN_STOCKITEM or {
    text = "Add a material to Stock:\nshift-click it (bags, a recipe, the auction house) or type its name.",
    button1 = ACCEPT or "Accept", button2 = CANCEL or "Cancel", hasEditBox = true, editBoxWidth = 260,
    timeout = 0, whileDead = true, hideOnEscape = true, preferredIndex = 3,
    OnShow = function(self)
      addBox = self.editBox or self.EditBox or (self.GetEditBox and self:GetEditBox())
      if addBox then addBox:SetText("") end
    end,
    OnHide = function() addBox = nil end,
    OnAccept = function(self)
      local eb = self.editBox or self.EditBox or (self.GetEditBox and self:GetEditBox())
      BavvbScanStockPick(eb and eb:GetText())
    end,
    EditBoxOnEnterPressed = function(self)
      local text = self:GetText()
      self:GetParent():Hide()
      BavvbScanStockPick(text)
    end,
    EditBoxOnEscapePressed = function(self) self:GetParent():Hide() end,
  }
  StaticPopup_Show("BAVVBSCAN_STOCKITEM")
end
function BavvbScanStockPick(text)
  local id = itemFromText(text)
  if not id then
    note = color(RED, "Stock: no item found for \"" .. tostring(text or "") .. "\". Shift-click the item, or type its exact name.")
    say(note)
    BavvbScanFavRefresh()
    return
  end
  local name = itemName(id) or ("item " .. id)
  local e = stockTargets()[id]
  askTarget(id, (e and (e.n or 0) > 0 and e.k) or "m", name)
end
-- a shift-click while the Add dialog is open puts the item's link into it (the game's usual way to name an item)
if hooksecurefunc and ChatEdit_InsertLink then
  hooksecurefunc("ChatEdit_InsertLink", function(link)
    if addBox and addBox:IsVisible() and addBox:HasFocus() and type(link) == "string" then addBox:SetText(link) end
  end)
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
  local coming = {}
  for _, e in ipairs(BavvbScanShop().recipes) do
    local r = fav.recipes[e.id]
    if r and r.product then coming[r.product] = (coming[r.product] or 0) + e.count * (r.made or 1) end
  end
  local targets = stockTargets()
  local needs = Core.coverNeeds(targets, function(id) local _, r = makerOf(fav, id) return r end)
  return Core.stockLines(targets, stockCount, itemName,
    function(id) return reserve[id] end, function(id) return coming[id] end, needs)
end

-- A crafted good's cover one craft up or down (Josh, 2026-12-12: steps of one craft)
local function stepCover(id, d)
  local e = stockTargets()[id]
  if not e then return end
  setTarget(id, e.n, "c", math.max(0, (e.cover or 0) + d), nil)
  BavvbScanFavRefresh()
end

-- Queues the crafts that cover each crafted good's shortfall (what is already queued counts).
local function queueStock()
  local fav = BavvbScanFavorites
  if not (fav and fav.recipes) then return end
  local res = prices(fav)
  local _, _, need = shopping(fav, res)
  local lines = stockLines(fav, need)
  local added, missing = 0, {}
  for _, l in ipairs(lines.c) do
    if l.short > 0 then
      local rid, r = makerOf(fav, l.id)
      if rid then
        queueAdd(rid, math.ceil(l.short / (r.made or 1)), r.name)
        added = added + 1
      else missing[#missing + 1] = l.name end
    end
  end
  if added == 0 and #missing == 0 then note = "Stock: every crafted good is at its target."
  else
    note = "Stock: queued " .. added .. (added == 1 and " recipe" or " recipes") .. " to cover the shortfall."
      .. (#missing > 0 and color(RED, " No recipe in the recipe file for " .. table.concat(missing, ", ") .. ".") or "")
  end
  say(note)
  BavvbScanFavRefresh()
end

-- The Stock tab (Josh, 2026-12-12: its own tab after Queue)
local function buildStock(fav, res)
  header = nil
  specs = {}
  local need = nil
  if #BavvbScanShop().recipes > 0 then
    local _, _, n = shopping(fav, res)
    need = n
  end
  local lines = stockLines(fav, need)
  local week = function(id) return Core.week(BavvbScanApi, res.faction, id) end
  local colTip = { { "Target", "Units to keep across both accounts. Click to change." },
    { "Held", "Units in the common pool: both accounts' bags, bank, mail and auctions." } }

  -- crafted goods first: their covers set the material targets below
  local shortCrafted = 0
  for _, l in ipairs(lines.c) do if l.short > 0 then shortCrafted = shortCrafted + 1 end end
  specs[#specs + 1] = { key = "stockc", left = color(GOLD, "Crafted stock") .. color(GREY, "  ·  right-click a recipe in Crafts to add one"),
    btn = { text = "Queue them", width = 100, onClick = function() queueStock() end },
    tip = { "Crafted stock", "Crafted goods to keep across both accounts. Queue them adds the crafts that cover what is short (what is already queued counts).",
      "Cover: crafts' worth of materials kept for the item. - / + step it one craft; the material targets below add up every cover that uses them.",
      color(GREY, shortCrafted > 0 and (shortCrafted .. " short now.") or "None short now.") } }
  specs[#specs + 1] = { left = "", indent = 8, cells = { color(GREY, "Target"), color(GREY, "Held"), color(GREY, "To craft"), "", "", color(GREY, "Cover") },
    cellTip = { colTip[1], colTip[2], { "To craft", "Target minus held minus what the queue already makes." }, nil, nil,
      { "Cover", "Crafts' worth of materials kept for this item. - / + on the right: one craft." } } }
  for _, l in ipairs(lines.c) do
    local queued = l.free - l.held
    local tip = { l.name, { "Target", tostring(l.target) }, { "Held (both accounts)", tostring(l.held) } }
    if queued > 0 then tip[#tip + 1] = { "Queued", tostring(queued) } end
    tip[#tip + 1] = { "To craft", tostring(l.short) }
    tip[#tip + 1] = { "Cover", (l.cover or 0) .. " crafts' worth of materials" }
    tip[#tip + 1] = color(GREY, "Click the target to change it; - / + change the cover.")
    local id = l.id
    specs[#specs + 1] = { key = "sc:" .. id, left = l.name, indent = 8, item = id,
      cells = { tostring(l.target), tostring(l.held), l.short > 0 and color(AMBER, tostring(l.short)) or color(GREY, "-"), "", "",
        (l.cover or 0) > 0 and tostring(l.cover) or color(GREY, "0") },
      cellClick = { function() askTarget(id, "c", l.name) end }, cellTip = { colTip[1] },
      arrows = { up = (l.cover or 0) > 0 and function() stepCover(id, -1) end or nil, down = function() stepCover(id, 1) end,
        text = { up = "-", down = "+" },
        tips = { up = { "One craft less", "Keeps one craft's worth less of its materials." }, down = { "One craft more", "Keeps one craft's worth more of its materials." } } },
      tip = tip }
  end
  if #lines.c == 0 then specs[#specs + 1] = { left = color(GREY, "No crafted goods. Right-click a recipe in Crafts."), indent = 8 } end

  -- materials: target (from the covers, or its own), held across both accounts, and what they are worth
  specs[#specs + 1] = { left = "" }
  specs[#specs + 1] = { key = "stock", left = color(GOLD, "Materials") .. color(GREY, "  ·  both accounts; what's short goes on the list"),
    btn = { text = "Add material", width = 100, onClick = function() askMaterial() end },
    tip = { "Materials", "The materials that get gouged, counted across both accounts. Make list adds what is short, at the 7-day price at most, so a gouged material isn't bought: your stock covers it until the price is back.",
      "Target: what the covers above need (grey), or a number you set (white).",
      color(GREY, "Click a target to change it: blank = from the covers, 0 removes the line. Add material: shift-click an item or type its name. Targets reach the other account through the sync.") } }
  specs[#specs + 1] = { left = "", indent = 8, cells = { color(GREY, "Target"), color(GREY, "Held"), color(GREY, "To buy"), color(GREY, "Max price"), color(GREY, "Held value"), color(GREY, "To fill") },
    cellTip = { colTip[1], colTip[2], { "To buy", "Target minus held. Units the queue will use up don't count as stock." },
      { "Max price", "The 7-day price (middle of the hourly cheapest 15% over 7 days). Without one the material isn't listed. Make list asks only for the units listed at or under it in the latest prices, so the list can ask for fewer than To buy." },
      { "Held value", "Held (both accounts) x the 7-day price: the gold sitting in this material." },
      { "To fill", "To buy x the 7-day price: the most filling it costs (the list never pays more per unit)." } } }
  local heldValue, fillCost, unpriced = 0, 0, 0
  for _, l in ipairs(lines.m) do
    local w = week(l.id)
    local hv, fc = w and l.held * w or nil, w and l.short * w or nil
    if w then heldValue, fillCost = heldValue + hv, fillCost + fc else unpriced = unpriced + 1 end
    local tip = { l.name, { "Target" .. (l.auto and color(GREY, "  (from the covers)") or ""), tostring(l.target) } }
    for _, part in ipairs(l.parts or {}) do
      tip[#tip + 1] = { color(GREY, "    " .. part.name .. "  x" .. part.cover), color(GREY, tostring(part.units)) }
    end
    if l.auto and l.target == 0 then tip[#tip + 1] = color(GREY, "No cover uses it: + on a crafted good's cover, or click the target to set your own.") end
    tip[#tip + 1] = { "Held (both accounts)", tostring(l.held) }
    if l.free ~= l.held then tip[#tip + 1] = { "Used by the queue", tostring(l.held - l.free) } end
    tip[#tip + 1] = { "To buy", tostring(l.short) }
    tip[#tip + 1] = { "7-day price", w and money(w) or color(GREY, "none") }
    if l.short > 0 and not w then tip[#tip + 1] = color(RED, "No 7-day price: not put on the list.") end
    tip[#tip + 1] = color(GREY, "Click the target to change it (blank = from the covers, 0 removes it).")
    local id = l.id
    specs[#specs + 1] = { key = "st:" .. id, left = l.name, indent = 8, item = id,
      cells = { l.auto and color(GREY, tostring(l.target)) or tostring(l.target), tostring(l.held),
        l.short > 0 and color(AMBER, tostring(l.short)) or color(GREY, "-"), w and money(w) or color(GREY, "none"),
        (hv and hv > 0) and money(hv) or color(GREY, "-"), fc and (fc > 0 and money(fc) or color(GREY, "-")) or color(GREY, "-") },
      cellClick = { function() askTarget(id, "m", l.name) end }, cellTip = { colTip[1] },
      tip = tip }
  end
  if #lines.m == 0 then specs[#specs + 1] = { left = color(GREY, "No materials. Add material, above."), indent = 8 }
  else
    specs[#specs + 1] = { key = "stockTotal", left = color(GOLD, "Total") .. (unpriced > 0 and color(GREY, "  ·  " .. unpriced .. " without a 7-day price left out") or ""), indent = 8,
      cells = { "", "", "", "", money(heldValue), fillCost > 0 and money(fillCost) or color(GREY, "-") },
      tip = { "Total", { "Held value (both accounts)", money(heldValue) }, { "To fill", money(fillCost) }, { "Both", money(heldValue + fillCost) },
        color(GREY, "At the 7-day price. Filling never pays more per unit than that.") } }
  end
end

-- ---------- Crafts ----------

-- The profession shown: the window's when docked, else the one picked at the top (or the first this character knows).
local function shownProfession(fav)
  if mode == "profession" and profession then return profession end
  local list = {}
  local k = BavvbScanDB.known and BavvbScanDB.known[guid()] or {}
  for p in pairs(k) do list[#list + 1] = p end
  if #list == 0 then
    local seen = {}
    for _, r in pairs(fav.recipes) do if not seen[r.profession] then seen[r.profession] = true; list[#list + 1] = r.profession end end
  end
  table.sort(list)
  local want = BavvbScanDB.craftProf
  for _, p in ipairs(list) do if p == want then return p, list end end
  return list[1], list
end

local SORTS = {
  name = function(x) return x.r.name end,
  exit = function(x) return x.used and x.used.name end,
  cost = function(x) return x.r.cheapest end,
  ah = function(x) return x.r.ahPrice end,
  profit = function(x) return x.profit end,
  ours = function(x) return x.ours end,
  tsm = function(x) return x.tsm end,
}

local function sortRows(items)
  local sort = settings()
  local get = SORTS[sort.key] or SORTS.profit
  table.sort(items, function(a, b)
    local x, y = get(a), get(b)
    if x == nil and y == nil then return a.r.name < b.r.name end
    if x == nil then return false end -- blanks last either way
    if y == nil then return true end
    if x == y then return a.r.name < b.r.name end
    if sort.desc then return x > y end
    return x < y
  end)
end

local function headerCell(key, label)
  local sort = settings()
  if sort.key == key then return color(GOLD, label .. (sort.desc and " v" or " ^")) end
  return color(GREY, label)
end
local function sortBy(key)
  return function()
    local sort = settings()
    if sort.key == key then sort.desc = not sort.desc else sort.key = key; sort.desc = key ~= "name" end
    offset = 0
    BavvbScanFavRefresh()
  end
end

-- Hover on a Crafts row's AH price: where it came from, how fresh, and the lowest listing in that data (so a severe
-- undercut shows even when the price used is the cheapest-15% average). Josh, 2026-12-03: a glance before posting.
-- The spike lines for a tooltip (FavCore.spike), or nothing.
local function spikeLines(t, sp)
  if not sp then return end
  t[#t + 1] = { color(AMBER, "Likely a spike"), color(AMBER, string.format("%.1fx", sp.ratio) .. " the 7-day price") }
  t[#t + 1] = { "7-day price", money(sp.week) }
  if sp.profit then t[#t + 1] = { "AH profit at the 7-day price", profitText(sp.profit) } end
  t[#t + 1] = color(GREY, "Someone may have bought out the cheap listings. The 7-day price is the middle of the hourly cheapest 15% over a week.")
end

local function ahTip(r, book, sp)
  if not r.ahPrice then return { "AH", "No auction house price for the product." } end
  local when
  if r.ahSource == "scan" then when = "your scan " .. (clock(book.scanTime) or "?")
  elseif r.ahSource == "api" then when = "the hourly data " .. (clock(book.apiTime) or "?")
  else when = "your custom price" end
  local t = { "AH price" }
  -- the cost only (Josh, 2026-12-03: price used / lowest listed lines removed); per unit when a craft makes several,
  -- so it compares with the AH column
  if r.cheapest then
    local made = r.made or 1
    t[#t + 1] = { made ~= 1 and ("Cost per unit (a craft makes " .. qtyText(made) .. ")") or "Cost",
      money(r.cheapest / made) }
  end
  t[#t + 1] = color(GREY, "From " .. when .. ". Undercuts since then don't show: /bscan again, or check the AH when posting.")
  spikeLines(t, sp)
  return t
end

local function buildCrafts(fav, res)
  local sort, filter, stars = settings()
  local prof, profs = shownProfession(fav)
  panel.profs = profs
  local known = prof and knownFor(prof)
  local useKnown = known and known.matched > 0 and not filter.unknown
  local items = {}
  for rid, r in pairs(fav.recipes) do
    -- transmutes are left out of the list (Josh, 2026-12-03: cooldowns, not something to queue)
    if r.profession == prof and not r.name:find("^Transmute") then
      local isKnown = known and known.ids[rid] or false
      local star = stars[rid] and true or false
      local nameOk = search == "" or string.find(r.name:lower(), search, 1, true)
      if nameOk and (star or not useKnown or isKnown) then
        local row = res.row(rid)
        local used, names = Core.exitOf(row, BavvbScanShop().exits[rid])
        -- profit at the cheaper of your stock or buying, reagent by reagent (2.26)
        local choice = used and used.profit and stockChoice(row)
        local profit = used and used.profit and (used.profit + (choice and choice.saved or 0))
        if star or not filter.profitable or (profit and profit > 0) then
          local ours, tsm = Core.sold(BavvbScanApi, res.faction, r.product)
          local spike = Core.spike(row, Core.week(BavvbScanApi, res.faction, r.product))
          items[#items + 1] = { r = row, used = used, names = names, ours = ours, tsm = tsm, star = star, known = isKnown, spike = spike,
            choice = choice, profit = profit }
        end
      end
    end
  end
  sortRows(items)
  header = { left = headerCell("name", "Recipe"), star = nil, indent = 18,
    -- AH price instead of Cost (Josh, 2026-12-03: a glance at the posting price; cost is in the row's hover)
    cells = { headerCell("exit", "Exit"), headerCell("ah", "AH"), headerCell("profit", "Profit"), headerCell("ours", "/day"), headerCell("tsm", "TSM"), "" },
    onClick = sortBy("name"),
    cellClick = { sortBy("exit"), sortBy("ah"), sortBy("profit"), sortBy("ours"), sortBy("tsm") },
    cellTip = { nil, { "AH", "The product's auction house price per unit, before the cut: the price the AH profit is worked out from. Only as fresh as your last /bscan or the hourly data." }, { "Profit", "Per craft at the exit used, with each reagent at the cheaper of your stock (what you paid, both accounts) or buying it today. Hover a row to see which reagents come from stock." }, { "/day", "Units of the product sold per day on this faction: our estimate from the hourly snapshots over 7 days (counts some relisting, so cheap items look high)." }, { "TSM", "TSM's sold per day across all Forever realms (TSM users only)." } } }
  specs = {}
  local function add(x)
    local rid, r, used = x.r.id, x.r, x.used
    local q = countOf(rid)
    local exitTip = { "Exit: " .. (used and used.name or "none") }
    for _, e in ipairs(r.exits) do
      if e.isBest and e ~= used then exitTip[#exitTip + 1] = "Best: " .. e.name .. ", profit " .. profitText(e.profit and (e.profit + (x.choice and x.choice.saved or 0))) end
    end
    if #x.names > 1 then exitTip[#exitTip + 1] = color(GREY, "Click to switch (" .. table.concat(x.names, ", ") .. "). The queue uses the same exit.") end
    local name = r.name .. ""
    if known and not x.known then name = color(GREY, name) end
    if q then name = name .. color(GREY, "  (" .. q .. " queued)") end
    specs[#specs + 1] = { key = "c:" .. rid, rid = rid, left = name, star = x.star, item = r.product, stock = r.product,
      tag = function() return historyTag(r) end,
      starClick = function() stars[rid] = not stars[rid] or nil; BavvbScanFavRefresh() end,
      cells = { color(GREY, used and exitShort(used.name) or "-"),
        r.ahPrice and (x.spike and color(AMBER, money(r.ahPrice) .. " !") or priced(r.ahPrice, r.ahSource)) or color(GREY, "-"),
        profitText(x.profit), perDay(x.ours), perDay(x.tsm), "" },
      cellClick = { #x.names > 1 and function() cycleExit(rid, x.names, used and used.name) end or nil },
      cellTip = { exitTip, ahTip(r, res.book, x.spike) },
      tip = function()
        local t = recipeTip(r, used, res.book, x.known or not known, x.choice)
        if r.product then t[#t + 1] = color(GREY, stockTipLine(r.product)) end
        return t
      end,
      rightClick = r.product and function() addToStock(r.product, "c", r.name) end or nil,
      onClick = function() if x.known or not known then openRecipe(rid) end end,
      box = { get = function() return addQty[rid] or 1 end, set = function(n) addQty[rid] = clampCount(n) end },
      btn = { text = "Add", width = 40, onClick = function(line)
        if line.box and line.box:HasFocus() then -- a number still being typed counts
          addQty[rid] = clampCount(line.box:GetText())
          line.box.editing = nil
          line.box:ClearFocus()
        end
        queueAdd(rid, addQty[rid] or 1, r.name)
        addQty[rid] = nil
        BavvbScanFavRefresh()
      end } }
  end
  local starred, rest = 0, 0
  for _, x in ipairs(items) do if x.star then add(x); starred = starred + 1 end end
  if starred > 0 then specs[#specs + 1] = { left = "" } end
  for _, x in ipairs(items) do if not x.star then add(x); rest = rest + 1 end end
  if starred + rest == 0 then
    specs[#specs + 1] = { left = color(GREY, search ~= "" and "No recipe matches the search." or (filter.profitable and "Nothing profitable right now." or "No recipes for " .. tostring(prof) .. ".")) }
  end
  -- what the list is made of, under the title
  local what
  if not known then what = "all " .. tostring(prof) .. " recipes (open the profession window once to list only the known ones)"
  elseif known.matched == 0 then what = color(RED, "all recipes: this client's recipe IDs didn't match (" .. known.learned .. " learned)")
  elseif filter.unknown then what = "all recipes, unknown greyed"
  else what = known.matched .. " known" end
  return prof, what
end

-- ---------- Queue ----------

local function buildQueue(fav, res)
  local shop = BavvbScanShop()
  header = { left = color(GREY, "Recipe"), cells = { color(GREY, "Can make"), color(GREY, "Keep"), color(GREY, "Profit each"), color(GREY, "Total") },
    cellTip = { { "Can make", "Crafts the reagents in your bags allow right now (crafted reagents count only if they are in the bags)." },
      { "Keep", "The % return on cost the recipe must keep: the queue's (grey, set in Shopping) or its own (white). Click a recipe's cell to set its own; blank goes back to the queue's." } } }
  specs = {}
  if #shop.recipes == 0 then
    specs[1] = { left = "Nothing queued." }
    specs[2] = { left = color(GREY, "In Crafts, type a number and press Add.") }
    return
  end
  local _, check = shopping(fav, res)
  local total, crafts = 0, 0
  for qi, e in ipairs(shop.recipes) do
    local rid, r = e.id, fav.recipes[e.id]
    local c = check.recipes[rid]
    crafts = crafts + e.count
    if c and c.profit then total = total + e.count * c.profit end
    local can = r and Core.canMake(fav, rid, bagCount) or 0
    -- the AH exit on a spiked price: the profit is marked (Josh, 2026-12-04)
    local sp = r and c and c.exit == "AH" and Core.spike(res.row(rid), Core.week(BavvbScanApi, res.faction, r.product)) or nil
    local each = profitText(c and c.profit)
    if sp then each = color(AMBER, "! ") .. each end
    -- crafted reagents still to make for it (Craft next makes them first)
    local first = (r and can < e.count) and Core.makeFirst(fav, res.inter, shop.recipes, rid, held) or {}
    local firstText = ""
    if #first > 0 then
      local parts = {}
      for _, m in ipairs(first) do
        parts[#parts + 1] = qtyText(m.short) .. " " .. m.name .. (m.profession ~= r.profession and (" (" .. m.profession .. ")") or "")
      end
      firstText = color(GREY, "  · make " .. table.concat(parts, ", ") .. " first")
    end
    specs[#specs + 1] = { key = "q:" .. rid, rid = rid, item = r and r.product, stock = r and r.product,
      left = r and ((c and c.flagged) and color(RED, r.name) or r.name) .. "" .. color(GREY, "  " .. (c and c.exit and exitShort(c.exit) or "")) .. firstText or color(RED, "Recipe " .. rid .. " (not in Favorites.lua)"),
      cells = { can >= e.count and color(GREEN, tostring(can)) or tostring(can),
        shop.retBy[rid] and pctText(shop.retBy[rid]) or color(GREY, pctText(shop.ret)), each, profitText(c and c.profit and e.count * c.profit) },
      cellClick = r and { nil, function() askReturn(rid, r.name) end } or nil,
      tip = r and function()
        local row = res.row(rid)
        local used = Core.exitOf(row, shop.exits[rid])
        local t = recipeTip(row, used, res.book, true)
        t[#t] = color(GREY, "Click: open it in the profession window with " .. e.count .. " filled in, then press Create All.")
        if c and c.flagged then t[#t + 1] = color(RED, "Under the " .. pctText(c.pct) .. " return it must keep" .. (c.keep and (" (" .. money(math.floor(c.keep + 0.5)) .. " per craft)") or "") .. ".") end
        for _, m in ipairs(first) do
          t[#t + 1] = color(GREY, "Make " .. qtyText(m.short) .. " " .. m.name .. " first: " .. m.crafts .. " x " .. m.recipeName
            .. (m.profession ~= r.profession and (" (" .. m.profession .. ")") or " (Craft next does this)") .. ".")
        end
        spikeLines(t, sp)
        return t
      end or nil,
      onClick = r and function() openRecipe(rid, e.count) end or nil,
      box = { get = function() return countOf(rid) or 1 end, set = function(n) queueSet(rid, n) end },
      arrows = { up = qi > 1 and function() queueMove(rid, -1); BavvbScanFavRefresh() end or nil,
        down = qi < #shop.recipes and function() queueMove(rid, 1); BavvbScanFavRefresh() end or nil },
      btn = { text = "x", width = 24, onClick = function() queueRemove(rid); BavvbScanFavRefresh() end } }
  end
  specs[#specs + 1] = { left = "" }
  specs[#specs + 1] = { left = color(GOLD, "Queued") .. color(GREY, "  ·  " .. crafts .. " crafts, expected at what the queue's amounts cost"), cells = { "", "", "", profitText(total) } }
end

-- ---------- Shopping ----------

local function buildShop(fav, res)
  local shop = BavvbScanShop()
  header = nil
  specs = {}
  if #shop.recipes == 0 then
    specs[1] = { left = "The queue is empty: nothing to buy." }
    specs[2] = { left = color(GREY, BavvbScanDB.listStock == false and "Stock is off: Make list has nothing to add (switch it on below)." or "Make list still adds what Stock is short of (Stock tab).") }
    return
  end
  local list, check, need, qprice, depth = shopping(fav, res)
  specs[#specs + 1] = { key = "margin", left = "Keep at least" .. color(GREY, "  ·  % return on cost, after the AH cut"),
    tip = { "Keep at least", "Each recipe must return at least this % on what its reagents cost (profit / cost, at its exit, after the AH cut). Max prices keep it there; a recipe under it shows red in the queue and is named after each /bscan.",
      color(GREY, "A recipe can have its own %: click its Keep cell in the Queue.") },
    box = { get = function() return shop.ret end, set = function(n) if n then shop.ret = n end end } }
  specs[#specs + 1] = { key = "buyMade",
    left = "Crafted reagents" .. color(GREY, "  ·  " .. (shop.buyMade and "buy them ready-made" or "make them when cheaper")),
    btn = { text = shop.buyMade and "Make them" or "Buy them", width = 90, onClick = function()
      shop.buyMade = not shop.buyMade or nil
      note = shop.buyMade and "Crafted reagents: buying them ready-made." or "Crafted reagents: making them when that is cheaper."
      BavvbScanFavRefresh()
    end },
    tip = { "Crafted reagents", "Make them (default): where crafting a reagent (an oil, a bar) is cheaper than buying it, the list buys its ingredients and Craft next makes it first.",
      "Buy them: nothing is crafted; the list buys the reagents themselves, and every cost, profit and max price in this window uses their buy price.",
      color(GREY, "Same as switching Allow crafting off for every reagent in the shuffle app, here only.") } }
  -- what the whole queue's reagents cost, whatever is already held (Josh, 2026-12-03; was Buy = what is still to buy):
  -- Need x today's price on the AH lines, Need x vendor price
  local ah, vendor, capped, unpriced = 0, 0, 0, 0
  for _, l in ipairs(need.buy) do
    if l.need > 0 then
      local p = qprice(l.item).reagent
      if p then
        ah = ah + l.need * p
        capped = capped + l.need * (check.caps[l.item] or p)
      else unpriced = unpriced + 1 end
    end
  end
  for _, l in ipairs(need.vendor) do
    if l.need > 0 then vendor = vendor + l.need * ((fav.items[l.item] or {}).vendor or 0) end
  end
  -- the same reagents as you'll actually pay for them (Josh, 2026-12-12: the actual cost of the whole queue; no
  -- breakdown): the units used from your stock (both accounts) at what you paid, cheapest first, and the rest at what
  -- buying them costs. A unit paid more than today's price isn't used (2.27: bought instead). saved = what stock saves
  -- against today's prices; Session counts it.
  local paidAh, saved = 0, 0
  for _, l in ipairs(need.buy) do
    if l.need > 0 then
      local now = res.book.price(l.item).reagent
      local qp = qprice(l.item).reagent
      if now and qp then
        local stockPart = l.held * now
        if l.held > 0 and BavvbScanLots and BavvbScanBookCore then
          local cappedLots = {}
          for i, x in ipairs(BavvbScanLots(l.item, res.faction)) do cappedLots[i] = { units = x.units, unit = x.unit and math.min(x.unit, now) or nil } end
          stockPart = BavvbScanBookCore.paidCost(cappedLots, stockCount(l.item), l.held, now) or stockPart
        end
        local d = depth[l.item]
        paidAh = paidAh + stockPart + l.buy * (d and d.each or now)
        saved = saved + (l.held * now - stockPart)
      elseif qp then paidAh = paidAh + l.need * qp end
    end
  end
  local sess = Core.session(check, shop.recipes)
  local expected = sess.expected and (sess.expected + saved)
  specs[#specs + 1] = { left = color(GOLD, "Session") .. color(GREY, "  ·  expected, your stock where cheaper" .. (sess.unpriced > 0 and (", " .. sess.unpriced .. " unpriced left out") or "")),
    cells = { "", "", "", "", "", profitText(expected) },
    tip = { "Session", "Profit per craft x crafts over the queue, each recipe on its exit, with the reagents used from your stock at what you paid and the rest at what buying them costs.",
      { "At today's prices", profitText(sess.expected) },
      "If you pay every max price: at least " .. profitText(sess.floor) .. "." } }
  specs[#specs + 1] = { left = color(GREY, "At least, paying every max price"), indent = 8, cells = { "", "", "", "", "", profitText(sess.floor) } }
  specs[#specs + 1] = { left = color(GOLD, "Total expected cost") .. color(GREY, "  ·  all reagents for the queue, at what its amounts cost" .. (unpriced > 0 and (", " .. unpriced .. " unpriced left out") or "")),
    cells = { "", "", "", "", "", money(ah + vendor) },
    tip = { "Total expected cost", { "Auction house", money(ah) }, { "Vendor", money(vendor) },
      { "With your stock at what you paid", money(math.floor(paidAh + vendor + 0.5)) },
      { "At most, paying every max price", money(capped + vendor) },
      color(GREY, "Every reagent the queue needs, including what you already hold: held units at today's price, units to buy at the average of the cheapest listings that cover them (custom and vendor prices as they are)."),
      color(GREY, "Cheap outliers (under half the price at the cheapest 5% of units) and walls (over 5x) are left out.") } }
  specs[#specs + 1] = { left = color(GREY, "With your stock at what you paid"), indent = 8, cells = { "", "", "", "", "", money(math.floor(paidAh + vendor + 0.5)) },
    tip = { "With your stock at what you paid", "The same reagents as you'll pay for them: the units used from your stock (both accounts) at what you paid, cheapest first, and the rest at what buying them costs.",
      color(GREY, "Stock bought for more than today's price isn't used: buying is cheaper. Units with no purchase record count at today's price. Max prices and Keep still use today's prices.") } }
  specs[#specs + 1] = { left = "" }
  -- each reagent green once the bags hold all the queue needs, red while any is missing from the bags (Josh,
  -- 2026-12-03: items left in the mailbox stalled his crafting twice); Mail = units waiting in the mailbox
  local function reagentName(l)
    return color(bagCount(l.item) >= l.need and GREEN or RED, l.name)
  end
  local function mailCell(l)
    local m = math.min(mailCount(l.item), l.need)
    return m > 0 and tostring(m) or color(GREY, "0")
  end
  local mailTip = { "Mail", "In this character's mailbox at your last visit: pick it up before crafting." }
  -- Get = units to fetch from your stock (2.27); Buy = what stock doesn't cover, or covers only at more than buying
  local getTip = { "Get", "Units to take from your stock before crafting: this character's bank or mailbox, your other characters, or the other account. Hover a row's Get for where they are." }
  local buyTip = { "Buy", "What your stock doesn't cover, plus units you hold but paid more for than today's price (buying is cheaper). Goes on the list." }
  specs[#specs + 1] = { left = color(GOLD, "Reagents") .. color(GREY, "  ·  Buy goes on the list"),
    cells = { color(GREY, "Need"), color(GREY, "Bags"), color(GREY, "Get"), color(GREY, "Buy"), color(GREY, "Each"), color(GREY, "Max price") },
    cellTip = { nil, nil, getTip, buyTip, { "Each", "What one unit costs on average when you buy the Buy amount: the cheapest listings that cover it, cheap outliers and walls left out. Amber: above today's price; red: not enough listed." },
      { "Max price", "The most per unit that keeps the recipe's return. Make list asks only for the units listed at or under it in the latest prices (Auctionator's max price alone doesn't stop a big buy from walking up the listings)." } } }
  local buying = 0
  for _, l in ipairs(need.buy) do
    local cap = check.caps[l.item]
    if l.buy > 0 then buying = buying + 1 end
    local bags = math.min(bagCount(l.item), l.need)
    local d = depth[l.item]
    local p = res.book.price(l.item).reagent
    local eachCell
    if d then
      eachCell = money(math.floor(d.each + 0.5))
      if d.short > 0 then eachCell = color(RED, eachCell) elseif d.each > d.now * 1.005 then eachCell = color(AMBER, eachCell) end
    elseif l.buy > 0 and p then eachCell = money(p) else eachCell = color(GREY, "-") end
    local tip = { l.name, { "Bags", tostring(bagCount(l.item)) }, { "Mailbox (last visit)", tostring(mailCount(l.item)) } }
    if d then
      tip[#tip + 1] = { "Today's price", money(d.now) }
      tip[#tip + 1] = { "Buying " .. d.buy .. ": average", money(math.floor(d.each + 0.5)) }
      tip[#tip + 1] = { "Last unit", money(math.floor(d.last + 0.5)) }
      tip[#tip + 1] = { "Listed (outliers left out)", tostring(d.listed) }
      if d.short > 0 then tip[#tip + 1] = color(RED, "Only " .. d.listed .. " listed: the other " .. d.short .. " are priced at the dearest listing.") end
    elseif l.buy > 0 and p then
      tip[#tip + 1] = color(GREY, "Each: today's price (no listings to walk for this price source).")
    end
    tip[#tip + 1] = color(GREY, "Green: the bags hold all the queue needs. Red: some is still missing from the bags.")
    local w = l.where or {}
    local where = { "Get " .. l.name, { "Use from stock", tostring(l.held) }, { "In your bags", tostring(w.bags or 0) },
      { "This character's bank and mailbox", tostring(w.here or 0) }, { "Other characters (this account)", tostring(w.alts or 0) },
      { "Other account", tostring(w.partner or 0) } }
    if (l.dearer or 0) > 0 then where[#where + 1] = color(AMBER, l.dearer .. " held but paid more than today's price: bought instead.") end
    where[#where + 1] = color(GREY, "Counts from TSM (bank and alts as of their last visit) and the other account's client. Units on the AH aren't counted.")
    local buyWhy = { "Buy " .. l.name, { "Need", tostring(l.need) }, { "From stock", tostring(l.held) } }
    if (l.dearer or 0) > 0 then buyWhy[#buyWhy + 1] = color(AMBER, l.dearer .. " of yours were paid more than today's price, so these are bought instead.") end
    specs[#specs + 1] = { left = reagentName(l), indent = 8, item = l.item,
      cells = { tostring(l.need), bags > 0 and tostring(bags) or color(GREY, "0"), (l.get or 0) > 0 and color(AMBER, tostring(l.get)) or color(GREY, "0"),
        l.buy > 0 and tostring(l.buy) or color(GREY, "0"), eachCell, cap and money(cap) or color(GREY, "none") },
      cellTip = { nil, nil, where, buyWhy },
      tip = tip }
  end
  if #need.buy == 0 then specs[#specs + 1] = { left = color(GREY, "Nothing."), indent = 8 } end
  if #need.vendor > 0 then
    specs[#specs + 1] = { left = "" }
    specs[#specs + 1] = { left = color(GOLD, "From a vendor") .. color(GREY, "  ·  not on the list"),
      cells = { color(GREY, "Need"), color(GREY, "Bags"), color(GREY, "Mail"), color(GREY, "Buy"), "" }, cellTip = { nil, nil, mailTip } }
    for _, l in ipairs(need.vendor) do
      local bags = math.min(bagCount(l.item), l.need)
      specs[#specs + 1] = { left = reagentName(l), indent = 8, item = l.item,
        cells = { tostring(l.need), bags > 0 and tostring(bags) or color(GREY, "0"), mailCell(l), l.buy > 0 and tostring(l.buy) or color(GREY, "0"), "" } }
    end
  end
  return buying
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

-- Creates (or replaces) the list in Auctionator, through Auctionator's own API, with what is left to buy.
local function makeList()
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
    local function add(name, item, want, cap)
      local qty, short = want, false
      if cap then
        local listings = res.book.listings and res.book.listings(item) or nil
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
    for _, l in ipairs(need.buy) do
      if l.buy > 0 then add(l.name, l.item, l.buy, check.caps[l.item]) end
    end
    -- Stock materials short of their target, at the 7-day price at most (none = not listed); a separate line from the
    -- queue's for the same item, which keeps its own max price. Left out when the bar's Stock switch is off.
    local stocked = 0
    for _, l in ipairs(BavvbScanDB.listStock == false and {} or stockLines(fav, need).m) do
      local w = Core.week(BavvbScanApi, res.faction, l.id)
      if l.short > 0 and w and add(l.name, l.id, l.short, w) then stocked = stocked + 1 end
    end
    local under = underMargin(check)
    if #under > 0 and not makeArmed then
      makeArmed = true
      C_Timer.After(5, function() makeArmed = nil end)
      note = color(RED, table.concat(under, ", ") .. " under the margin. Make list again to include anyway.")
      say(note)
      BavvbScanFavRefresh()
      return
    end
    makeArmed = nil
    local tail = ""
    if cut > 0 then tail = tail .. " " .. cut .. " cut to what's listed under the max price." end
    if #none > 0 then tail = tail .. color(AMBER, " Nothing listed under the max price: " .. table.concat(none, ", ") .. ".") end
    if #terms == 0 then
      note = (#none > 0 and color(AMBER, "Nothing to buy at or under the max prices right now.") or color(GREEN, BavvbScanDB.listStock == false and "Nothing left to buy: you hold everything the queue needs (Stock is off)." or "Nothing left to buy: you hold everything the queue and Stock need (or Stock's short items have no 7-day price).")) .. tail
    else
      local ok, err = pcall(api.CreateShoppingList, "BavvbScan", shop.name, terms)
      if ok then
        note = color(GREEN, 'Made "' .. shop.name .. '" in Auctionator: ' .. #terms .. (#terms == 1 and " item" or " items") .. ", " .. capped .. " with a max price"
          .. (stocked > 0 and (", " .. stocked .. " for Stock") or "") .. ".") .. tail
      else
        note = color(RED, "Auctionator refused the list: " .. tostring(err))
      end
    end
  end
  say(note)
  BavvbScanFavRefresh()
end

local function clearQueue()
  if not clearArmed then
    clearArmed = true
    C_Timer.After(3, function() clearArmed = nil; BavvbScanFavRefresh() end)
  else
    clearArmed = nil
    BavvbScanShop().recipes = {}
    note = nil
  end
  BavvbScanFavRefresh()
end

-- ---------- drawing ----------

local function setBar()
  local bar, t = panel.bar, tab()
  local shop = BavvbScanShop()
  local n, crafts = #shop.recipes, 0
  for _, e in ipairs(shop.recipes) do crafts = crafts + e.count end
  local function set(b, text, fn, enabled)
    b:SetText(text)
    b.onClick = fn
    if enabled == false then b:Disable() else b:Enable() end
    b:Show()
  end
  local queueText = "Queue: " .. (n == 0 and color(GREY, "empty") or (n .. (n == 1 and " recipe, " or " recipes, ") .. crafts .. " crafts"))
  if t == "shop" or t == "stock" then
    bar.text:SetText("List name")
    if not bar.name:HasFocus() then bar.name:SetText(shop.name) end
    bar.name:Show()
    set(bar.b1, "Make list", makeList) -- one list: the queue's reagents and (switch on) what Stock is short of
    set(bar.stock, BavvbScanDB.listStock == false and color(GREY, "Stock: off") or "Stock: on", function()
      if BavvbScanDB.listStock == false then BavvbScanDB.listStock = nil else BavvbScanDB.listStock = false end
      BavvbScanFavRefresh()
    end)
    if t == "stock" then bar.b2:Hide() else set(bar.b2, clearArmed and "Sure?" or "Clear", clearQueue, n > 0) end
  else
    bar.name:ClearFocus()
    bar.name:Hide()
    bar.stock:Hide()
    bar.text:SetText(queueText)
    if t == "queue" then
      set(bar.b1, "Shopping", function() BavvbScanDB.craftTab = "shop"; offset = 0; BavvbScanFavRefresh() end)
      set(bar.b2, clearArmed and "Sure?" or "Clear", clearQueue, n > 0)
    else
      bar.b1:Hide()
      set(bar.b2, "Queue", function() BavvbScanDB.craftTab = "queue"; offset = 0; BavvbScanFavRefresh() end)
    end
  end
end

function BavvbScanFavRefresh()
  if BavvbScanVendorSoon then BavvbScanVendorSoon() end -- the queue may have changed: update Buy for queue
  if not panel or not panel:IsShown() then return end
  stockCache = {} -- a full refresh reads stock afresh too
  local fav = BavvbScanFavorites
  local t = tab()
  for _, b in ipairs(panel.tabs) do
    if b.key == t then b:SetText(color(GOLD, b.label)); b:Disable() else b:SetText(b.label); b:Enable() end
  end
  local crafts = t == "crafts"
  for _, w in ipairs({ panel.search, panel.searchLabel, panel.fProfit, panel.fUnknown }) do if crafts then w:Show() else w:Hide() end end
  if t == "queue" and fav and fav.format == "bavvbfav" then
    local nx, why = nextCraft(fav)
    nextInfo = (not busy) and nx or nil
    if busy then
      panel.craft:SetText(color(GREY, "Crafting " .. busy.name .. "... " .. busy.left .. " left"))
      panel.craft:Disable()
    elseif nx then
      panel.craft:SetText("Craft next: " .. nx.name .. " x" .. nx.n .. (nx.n < nx.count and (" of " .. nx.count) or "")
        .. (nx.sub and color(GREY, "  for " .. nx.forName) or ""))
      panel.craft:Enable()
    else
      -- why there's nothing to craft, on the button itself (the space beside it is too narrow for a list of reagents)
      panel.craft:SetText(why:find("|c") and why or color(GREY, (why:gsub("^%l", string.upper))))
      panel.craft:Disable()
    end
    panel.craft:Show(); panel.craftInfo:Show()
    showTimes()
  else panel.craft:Hide(); panel.craftInfo:Hide(); panel.craftInfo2:Hide() end
  local _, filter = settings()
  panel.fProfit:SetText(filter.profitable and "Profitable only" or "All profits")
  panel.fUnknown:SetText(filter.unknown and "Known + unknown" or "Known recipes")
  setBar()
  if not fav or fav.format ~= "bavvbfav" then
    header, specs = nil, { { left = "No recipe file yet. In the shuffle app: File > Link game addon folder, then /reload here." } }
    panel.title:SetText("Crafting")
    panel.sub:SetText("")
    panel.prof:Hide()
    layout()
    return
  end
  local res = prices(fav)
  local prof, what
  if t == "crafts" then prof, what = buildCrafts(fav, res)
  elseif t == "queue" then buildQueue(fav, res)
  elseif t == "stock" then buildStock(fav, res)
  else buildShop(fav, res) end
  if t == "crafts" and mode == "alone" and panel.profs and #panel.profs > 1 then
    panel.prof:SetText((prof or "?") .. "  >")
    panel.prof.onClick = function()
      local list, nextP = panel.profs, panel.profs[1]
      for i, p in ipairs(list) do if p == prof then nextP = list[i % #list + 1] end end
      BavvbScanDB.craftProf = nextP
      offset = 0
      BavvbScanFavRefresh()
    end
    panel.prof:Show()
  else panel.prof:Hide() end
  layout()
  panel.title:SetText(t == "crafts" and ("Crafting " .. color(GREY, "· " .. tostring(prof))) or t == "queue" and "Queue" or t == "stock" and "Stock" or "Shopping list")
  -- the last message first (if any), then what the window shows and how fresh its prices and mail counts are
  local parts = {}
  if note then parts[1] = note end
  local mism = BavvbScanRecipeMismatches and BavvbScanRecipeMismatches() or 0 -- RecipeCheck.lua
  if mism > 0 then parts[#parts + 1] = color(AMBER, "! " .. mism .. (mism == 1 and " recipe differs" or " recipes differ") .. " from the app: /bsf mismatches") end
  if what then parts[#parts + 1] = what end
  if BavvbScanShop().buyMade then parts[#parts + 1] = color(AMBER, "crafted reagents bought") end
  if t == "shop" and BavvbScanMailHeld then
    local _, at, partial = BavvbScanMailHeld(0)
    parts[#parts + 1] = at and ("mail as of " .. clock(at) .. (partial and " (more mail than shown)" or "")) or "mailbox not seen yet"
  end
  parts[#parts + 1] = res.book.scanTime and ("scan " .. clock(res.book.scanTime)) or "no scan on this faction"
  if res.book.apiTime then parts[#parts + 1] = "hourly " .. clock(res.book.apiTime) end
  panel.sub:SetText(table.concat(parts, "  ·  "))
end

-- ---------- showing it ----------

-- Compact mode (Josh, 2026-12-06: the AH, the profession window and /bsf don't fit on screen together, and he only
-- looked at the profession window for stock, now the "(n)"). The profession window is moved just off the left edge of
-- the screen at full size, not closed (that ends the crafting session) and not shrunk (2026-12-06: shrinking and growing
-- it back broke the layout of its bottom bar). Its own anchors are kept and put back for Full window, on close and on
-- /bsf's close, so it always opens where the game puts it. If the game re-places it (its panel layout), it goes off again.
local hostPoints, hostClamped -- the profession window's anchors and clamping while it is moved away
function restoreHost(host)
  if not (host and hostPoints) then return end
  pcall(function()
    host:ClearAllPoints()
    for _, pt in ipairs(hostPoints) do host:SetPoint((unpack or table.unpack)(pt)) end
    if host.SetClampedToScreen then host:SetClampedToScreen(hostClamped) end
  end)
  hostPoints = nil
end
local function moveAway(host)
  pcall(function()
    if not hostPoints then
      hostPoints = {}
      for i = 1, (host:GetNumPoints() or 0) do hostPoints[i] = { host:GetPoint(i) } end
      hostClamped = host.IsClampedToScreen and host:IsClampedToScreen() or false
    end
    if host.SetClampedToScreen then host:SetClampedToScreen(false) end
    host:ClearAllPoints()
    host:SetPoint("TOPRIGHT", UIParent, "TOPLEFT", -100, 0) -- just off the left edge: still shown, nothing to click
  end)
end
local function placeDocked(p, host)
  p:ClearAllPoints()
  if BavvbScanDB.compact then
    local pos = BavvbScanDB.compactPos
    if pos then
      p:SetPoint("TOPLEFT", UIParent, "BOTTOMLEFT", pos[1], pos[2])
      p:SetHeight(pos[3] or H)
    else
      -- where the profession window was (its top-left corner, in this window's units)
      local left, top = host:GetLeft(), host:GetTop()
      local ratio = host:GetEffectiveScale() / p:GetEffectiveScale()
      if left and top then p:SetPoint("TOPLEFT", UIParent, "BOTTOMLEFT", left * ratio, top * ratio) else p:SetPoint("CENTER") end
      p:SetHeight(math.max(360, host:GetHeight() * ratio))
    end
    moveAway(host)
    p:SetClampedToScreen(true) -- dragged by itself: kept on screen so it can't be lost
  else
    restoreHost(host)
    -- docked: follows the profession window off the screen's edge rather than being held on screen over it (Josh, 2026-12-12)
    p:SetClampedToScreen(false)
    p:SetPoint("TOPLEFT", host, "TOPRIGHT", 52, 0) -- clear of the profession tabs on the window's right edge
    p:SetHeight(math.max(360, host:GetHeight()))
  end
  p.compact:SetText(BavvbScanDB.compact and "Full window" or "Compact")
  p.compact:Show()
end
-- the game's panel layout may put the profession window back on screen: while compact, it goes off again
if hooksecurefunc and UpdateUIPanelPositions then
  hooksecurefunc("UpdateUIPanelPositions", function()
    local host = ProfessionsFrame or TradeSkillFrame
    if hostPoints and host and host:IsShown() and BavvbScanDB.compact then hostPoints = nil; moveAway(host) end
  end)
end

local function dock()
  local host = ProfessionsFrame or TradeSkillFrame
  if not host or not host:IsShown() then return end
  readKnown()
  local prof = professionName()
  if prof ~= profession then closedFor = nil; offset = 0 end
  profession = prof
  if closedFor and closedFor == prof then return end
  if mode == "alone" and panel and panel:IsShown() then BavvbScanFavRefresh() return end -- left where Josh put it
  local p = makePanel()
  mode = "profession"
  if not hostPoints then placeDocked(p, host) end -- already compact: stays where it is (a profession switch, a refresh)
  p:Show()
  BavvbScanFavRefresh()
end

function BavvbScanCompactToggle()
  local host = ProfessionsFrame or TradeSkillFrame
  BavvbScanDB.compact = not BavvbScanDB.compact or nil
  if panel and mode == "profession" and host and host:IsShown() then
    if not BavvbScanDB.compact then restoreHost(host) end
    placeDocked(panel, host)
  end
end

local function undock()
  closedFor = nil
  restoreHost(ProfessionsFrame or TradeSkillFrame) -- it opens at full size next time
  if panel and mode == "profession" then panel:Hide() end
end

-- /bsf (or /bscan fav): on its own, movable; a second /bsf closes it.
function BavvbScanFavToggle()
  local p = makePanel()
  if p:IsShown() and mode == "alone" then p:Hide() return end
  if mode == "profession" then restoreHost(ProfessionsFrame or TradeSkillFrame) end
  p.compact:Hide()
  mode = "alone"
  p:SetClampedToScreen(true) -- dragged by itself: kept on screen so it can't be lost
  p:ClearAllPoints()
  local pos = BavvbScanDB.favPos
  if pos then p:SetPoint("TOPLEFT", UIParent, "BOTTOMLEFT", pos[1], pos[2]) else p:SetPoint("CENTER") end
  p:SetHeight(H)
  p:Show()
  BavvbScanFavRefresh()
end

-- A finished craft of a queued recipe takes one off its count (the recipe ID is the craft's spell ID). A crafted
-- reagent made by Craft next for a queued recipe (busy.sub) doesn't.
local function crafted(spellID)
  local forQueued = busy and busy.rid == spellID and busy.sub
  if busy and busy.rid == spellID then
    local t = now()
    if busy.lastOk and t - busy.lastOk < 60 then -- the gap since the previous craft of this order
      local m = measured[spellID] or { sum = 0, n = 0 }
      m.sum, m.n = m.sum + (t - busy.lastOk), m.n + 1
      measured[spellID] = m
    end
    busy.lastOk = t
    busy.left, busy.at = busy.left - 1, t
    if busy.left <= 0 then
      local o = busy
      busy = nil
      batchEnded(o, false)
    else C_Timer.After(11, staleCheck) end
  end
  if forQueued then BavvbScanFavRefresh(); return end
  local shop = BavvbScanDB and BavvbScanDB.shop
  if not shop or not shop.recipes then return end
  for i, e in ipairs(shop.recipes) do
    if e.id == spellID then
      e.count = e.count - 1
      if e.count <= 0 then
        table.remove(shop.recipes, i)
        local r = BavvbScanFavorites and BavvbScanFavorites.recipes and BavvbScanFavorites.recipes[spellID]
        say((r and r.name or "Recipe " .. spellID) .. ": queue done.")
      end
      BavvbScanFavRefresh()
      return
    end
  end
end

local f = CreateFrame("Frame")
local hooked, pending, bagsPending = false, false, false
f:SetScript("OnEvent", function(_, event, a, b, c)
  if event == "ADDON_LOADED" then
    if not hooked and ProfessionsFrame then
      hooked = true
      ProfessionsFrame:HookScript("OnShow", function() C_Timer.After(0, dock) end)
      ProfessionsFrame:HookScript("OnHide", undock)
    end
  elseif event == "TRADE_SKILL_CLOSE" then
    busy = nil
    if notice then notice:Hide() end
    undock()
  elseif event == "UNIT_SPELLCAST_SUCCEEDED" then
    if a == "player" and type(c) == "number" then crafted(c) end
  elseif event == "UNIT_SPELLCAST_INTERRUPTED" or event == "UNIT_SPELLCAST_FAILED" then
    -- the order stopped (moved, cancelled, no reagents): the button is free again
    if a == "player" and busy and c == busy.rid then
      local o = busy
      busy = nil
      batchEnded(o, true)
      BavvbScanFavRefresh()
    end
  elseif event == "CHAT_MSG_SYSTEM" or event == "AUCTION_HOUSE_AUCTION_CREATED" then
    -- an auction sold or posted: TSM updates its counts on these too, so redraw the (n) a moment later
    if event == "AUCTION_HOUSE_AUCTION_CREATED" or (type(a) == "string" and SOLD_PREFIX and a:find(SOLD_PREFIX, 1, true)) then redrawSoon(1) end
  elseif event == "BAG_UPDATE_DELAYED" then
    if notice and notice:IsShown() then C_Timer.After(0.2, noticeNext) end
    if tab() == "crafts" then redrawSoon(0.5) end -- the Crafts rows' (n): just a redraw, no recalculation
    -- held counts and "can make" follow the bags (at most twice a second)
    if panel and panel:IsShown() and tab() ~= "crafts" and not bagsPending then
      bagsPending = true
      C_Timer.After(0.5, function() bagsPending = false; BavvbScanFavRefresh() end)
    end
  elseif not pending then -- the window opened or switched profession: wait for its info to settle
    pending = true
    C_Timer.After(0.1, function() pending = false; dock() end)
  end
end)
for _, e in ipairs({ "TRADE_SKILL_SHOW", "TRADE_SKILL_CLOSE", "TRADE_SKILL_LIST_UPDATE", "ADDON_LOADED", "UNIT_SPELLCAST_SUCCEEDED", "UNIT_SPELLCAST_INTERRUPTED", "UNIT_SPELLCAST_FAILED", "BAG_UPDATE_DELAYED", "CHAT_MSG_SYSTEM", "AUCTION_HOUSE_AUCTION_CREATED" }) do
  pcall(f.RegisterEvent, f, e)
end
