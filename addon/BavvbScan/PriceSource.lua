-- BavvbScan price figures for other addons (Josh, 2026-12-05: TSM's tooltip and custom prices with his own data).
-- BavvbScanPrice(itemID, key) -> copper (or units per day for "sold"), nil when unknown. Keys:
--   now     cheapest 15% of units listed (the shuffle app's column 3): this character's /bscan or the hourly API
--           price on its faction, the newer of the two where both have the item (a tie goes to the scan)
--   lowest  lowest buyout, same rule
--   week    7-day price (middle of the hourly cheapest 15% over 7 days; ApiPrices.lua week table)
--   low14   14-day low (10th percentile of the hourly cheapest 15% over 14 days; ApiPrices.lua range table)
--   high14  14-day high (90th percentile, same)
--   sold    our sold/day estimate on this faction's house (ApiPrices.lua sold table; a count, not money: whole units
--           from 10 up, one decimal below)
--   cost    what the units you hold cost to craft (Josh, 2026-12-06: a floor near breakeven for the batch being sold):
--           the newest crafts in the crafting book cover the units held (TSM's totals: bags, bank, mail, AH, on every
--           character TSM knows), each at what its reagents were paid (2.11, Josh 2026-12-11; the PC's figure from
--           SharedCrafts.lua where it has one); units no craft covers, or a craft with no paid cost, at today's cost
--           to craft one (Book.lua Core.heldCost). Nothing held = today's cost to craft one.
--           Crafts come from this account's book plus SharedCrafts.lua (every account's crafts, written by the PC).
--   costnow the same with each craft at the market cost /bsf showed when it was crafted (BSCost until 2.10; Josh
--           may switch his TSM formulas to it).
--   paid    what you paid per unit for the units you hold (Josh, 2026-12-12: "Your purchase cost" on reagents in TSM's
--           tooltip): the average over all units held in the common pool (both accounts), the newest purchases and
--           crafts covering them (Book.lua BavvbScanLots, first in first out); units with no purchase record at
--           today's price (Josh's choice), as /bsf prices the reagent. Nothing held = none.
-- BavvbScanPriceListen(fn): fn(which) runs when the figures change: which = nil after a new /bscan (BavvbScan.lua
-- calls BavvbScanPriceChanged()), "cost" when only BSCost can have changed (a craft, bags, mail, auctions).
-- Reads only BavvbScan's own data and TSM's public stock totals (TSM_API.GetPlayerTotals).
-- At login, if TradeSkillMaster is loaded but has no "BSNow" price source, a red chat line says so: the local TSM
-- patch that registers these figures is gone (a TSM update replaces its files).

local Core = BavvbScanFavCore
local cache, cacheKey = {}, nil
local listeners = {}

local function faction() return UnitFactionGroup and UnitFactionGroup("player") or nil end

-- the scan and API tables for this character's faction, and a key that changes when either does
local function sources()
  local f = faction()
  local scan = BavvbScanDB and BavvbScanDB.scan
  if scan and (scan.faction ~= f or not scan.items) then scan = nil end
  local api = BavvbScanApi and BavvbScanApi[f]
  local key = tostring(f) .. "|" .. tostring(scan and scan.time) .. "|" .. tostring(api and api.t) .. "|" .. tostring(BavvbScanApi)
  return scan, api, key
end

-- { lowest, now } for an item from the newer of scan and API, else whichever has it
local function current(id, scan, api)
  local s1, s3, a1, a3
  local str = scan and scan.items[id]
  if str then
    local p1, _, p3 = Core.summarize(str)
    s1, s3 = p1, p3
  end
  local astr = api and api.items and api.items[id]
  if astr then
    local x, _, z = string.match(astr, "^(%d*):(%d*):(%d*)$")
    a1, a3 = tonumber(x), tonumber(z)
    if a1 == 0 then a1 = nil end
    if a3 == 0 then a3 = nil end
  end
  local apiNewer = api ~= nil and (scan == nil or (api.t or 0) > (scan.time or 0))
  if s3 and a3 then
    if apiNewer then return { a1, a3 } end
    return { s1, s3 }
  end
  if s3 then return { s1, s3 } end
  if a3 then return { a1, a3 } end
  return false
end

-- units held on this account, from TSM (bags, bank, mail and AH on every character it knows); without TSM, this
-- character's bags and bank
-- nil when TSM is there but doesn't answer (2026-12-12: at a logout it failed and the bags-only fallback below made
-- every item in the mail read 0, which emptied them from the other client's pool); the game's own count only without TSM
-- TSM counts the character you are on as having no mail until its mailbox has been opened in this session (its mail
-- scanner starts empty; other characters' mail comes from its saved data). Until then the last look at this
-- character's mailbox (MailStock.lua, saved) is added (Josh, 2026-12-12: mail counts once he has looked at it; a
-- /reload made Simone's 22 mail items vanish from the pool).
local mailOpened = false
local function tsmCount(id)
  if TSM_API and TSM_API.GetPlayerTotals then
    local ok, a, b, c, d = pcall(TSM_API.GetPlayerTotals, "i:" .. id)
    if not ok then return nil end
    local n = (a or 0) + (b or 0) + (c or 0) + (d or 0)
    if not mailOpened and BavvbScanMailHeld then n = n + ((BavvbScanMailHeld(id)) or 0) end
    return n
  end
  local n
  if C_Item and C_Item.GetItemCount then n = C_Item.GetItemCount(id, true) elseif GetItemCount then n = GetItemCount(id, true) end
  return n or 0
end
-- TSM takes about 1.3 ms per item (measured 2026-12-12), and TSM asks for BSCost item by item: each count is kept
-- until stock may have changed (the events below; emptied again a second later, after TSM has counted)
local heldCache = {}
local paidCache, paidKey = {}, nil -- BSPaid per item, until stock, records or the PC's file change
local function ownHeld(id)
  local c = heldCache[id]
  if c == nil then c = tsmCount(id); heldCache[id] = c end
  return c or 0
end
local function freshHeld(id)
  local c = tsmCount(id)
  heldCache[id] = c
  return c
end
local function forgetHeld()
  heldCache, paidCache = {}, {}
  if C_Timer and C_Timer.After then C_Timer.After(1, function() heldCache, paidCache = {}, {} end) end
end

-- this account's crafts plus the other accounts' from SharedCrafts.lua (BavvbScanSharedCrafts, written by the PC) and
-- from the other client live (CraftSync.lua), merged once per change of any (TSM asks for BSCost often)
local merged, mergedKey = nil, nil
local byItem = {} -- product -> its craft records, oldest first (2026-12-12: TSM asks for BSCost item by item, e.g. a whole
                  -- AH search; scanning every craft for each was slow)
local function craftRecords()
  local book = BavvbScanDB and BavvbScanDB.book
  local own = (book and book.records) or {}
  local shared = BavvbScanSharedCrafts and BavvbScanSharedCrafts.records
  local key = tostring(own) .. "|" .. #own .. "|" .. tostring(book and book.next) .. "|" .. tostring(shared)
    .. "|" .. tostring(BavvbScanBookVersion) -- Book.lua: bumped when a record is added or a craft's units made settle
    .. "|" .. tostring(BavvbScanSyncVersion) -- CraftSync.lua: bumped when the other account's client sends a craft
  if key ~= mergedKey then
    merged, mergedKey = BavvbScanBookCore.mergeCrafts(own, shared, BavvbScanSyncCrafts and BavvbScanSyncCrafts() or nil), key
    byItem = {}
    for _, r in ipairs(merged) do
      if r.product then
        local l = byItem[r.product]
        if not l then l = {}; byItem[r.product] = l end
        l[#l + 1] = r
      end
    end
  end
  return merged
end

-- the common pool (Josh, 2026-12-11): this account's units plus the other account's (CraftSync.lua: live while its
-- client is online, else the last known)
local function held(id)
  return ownHeld(id) + (BavvbScanPartnerStock and BavvbScanPartnerStock(id) or 0)
end
-- for Book.lua (a craft's reagents held when it starts), CraftPanel.lua ("(n)") and CraftSync.lua (this account's stock)
BavvbScanHeld = held
BavvbScanOwnHeld = freshHeld -- CraftSync.lua asks only about items that changed, or a few at a time

local function heldCost(id, field)
  local nowEach = BavvbScanCostEachNow and BavvbScanCostEachNow(id) or nil
  craftRecords()
  local v = BavvbScanBookCore.heldCost(byItem[id] or {}, id, faction(), held(id), nowEach, field)
  return v and math.floor(v + 0.5) or nil
end

local function paidEach(id)
  local key = tostring(BavvbScanBookVersion) .. "|" .. tostring(BavvbScanSyncVersion) .. "|" .. tostring(BavvbScanPaidCosts) .. "|" .. tostring(faction())
  if key ~= paidKey then paidCache, paidKey = {}, key end
  local c = paidCache[id]
  if c ~= nil then return c or nil end
  local h = held(id)
  local v
  if h > 0 and BavvbScanLots and BavvbScanBookCore then
    local now = BavvbScanReagentNow and BavvbScanReagentNow(id)
    if now == nil then now = BavvbScanPrice(id, "now") end
    local total = BavvbScanBookCore.paidCost(BavvbScanLots(id, faction()), h, h, now)
    if total then v = math.floor(total / h + 0.5) end
  end
  paidCache[id] = v or false
  return v
end

function BavvbScanPrice(id, key)
  id = tonumber(id)
  if not id then return nil end
  if key == "paid" then
    local ok, v = pcall(paidEach, id)
    return ok and v or nil
  end
  if key == "cost" or key == "costnow" then
    local ok, v = pcall(heldCost, id, key == "costnow" and "costNow" or "cost")
    return ok and v or nil
  end
  local scan, api, k = sources()
  if k ~= cacheKey then cache, cacheKey = {}, k end
  if key == "now" or key == "lowest" then
    local c = cache[id]
    if c == nil then c = current(id, scan, api); cache[id] = c end
    if not c then return nil end
    return key == "now" and c[2] or c[1]
  elseif key == "week" then
    local w = api and api.week and api.week[id]
    return (w and w > 0) and w or nil
  elseif key == "low14" or key == "high14" then
    local r = api and api.range and api.range[id]
    if not r then return nil end
    local lo, hi = string.match(r, "^(%d+):(%d+)$")
    local v = tonumber(key == "low14" and lo or hi)
    return (v and v > 0) and v or nil
  elseif key == "sold" then
    -- whole units from 10 up, one decimal below (TSM's Number format prints any fraction with three decimals)
    local ours = Core.sold(BavvbScanApi, faction(), id)
    if not ours then return nil end
    if ours >= 10 then return math.floor(ours + 0.5) end
    return math.floor(ours * 10 + 0.5) / 10
  end
  return nil
end

function BavvbScanPriceListen(fn) listeners[#listeners + 1] = fn end

function BavvbScanPriceChanged()
  cache, cacheKey = {}, nil
  for _, fn in ipairs(listeners) do pcall(fn) end
end

-- BSCost depends on stock and crafts: tell TSM at most twice a second (bag updates come in bursts)
local costPending = false
function BavvbScanCostChanged()
  if costPending then return end
  costPending = true
  local function fire()
    costPending = false
    for _, fn in ipairs(listeners) do pcall(fn, "cost") end
  end
  if C_Timer and C_Timer.After then C_Timer.After(0.5, fire) else fire() end
end
local cf = CreateFrame("Frame")
for _, e in ipairs({ "BAG_UPDATE_DELAYED", "MAIL_INBOX_UPDATE", "AUCTION_HOUSE_AUCTION_CREATED", "OWNED_AUCTIONS_UPDATED",
  "AUCTION_HOUSE_SHOW_FORMATTED_NOTIFICATION", "CHAT_MSG_SYSTEM" }) do
  pcall(cf.RegisterEvent, cf, e)
end
cf:SetScript("OnEvent", function(_, event, arg)
  if event == "MAIL_SHOW" or (event == "PLAYER_INTERACTION_MANAGER_FRAME_SHOW" and Enum and Enum.PlayerInteractionType
    and arg == Enum.PlayerInteractionType.MailInfo) then
    mailOpened = true -- TSM's scanner now has this character's mail
  end
  forgetHeld(); BavvbScanCostChanged()
end)
for _, e in ipairs({ "MAIL_SHOW", "PLAYER_INTERACTION_MANAGER_FRAME_SHOW" }) do pcall(cf.RegisterEvent, cf, e) end

-- the login check for the TSM patch
local f = CreateFrame("Frame")
f:RegisterEvent("PLAYER_LOGIN")
f:SetScript("OnEvent", function()
  C_Timer.After(10, function()
    if not (TSM_API and TSM_API.GetPriceSourceKeys) then return end
    local ok, keys = pcall(TSM_API.GetPriceSourceKeys, {})
    if not ok or type(keys) ~= "table" then return end
    local have = {}
    -- TSM lists its sources as registered ("BSNow"), not lower case (fixed 2026-12-11: the warning showed at every login)
    for _, k in ipairs(keys) do if type(k) == "string" then have[string.lower(k)] = true end end
    if have.bsnow and have.bscost and have.bscostnow and have.bspaid then return end
    if have.bsnow and have.bscost then
      print("|cffffd100BavvbScan|r: |cffff5050TSM's BavvbScan patch is from before " .. (have.bscostnow and "BSPaid" or "BSCostNow") .. ": run the re-apply script (data/private/tsm-patch), then /reload.|r")
      return
    end
    if have.bsnow then
      print("|cffffd100BavvbScan|r: |cffff5050TSM's BavvbScan patch is from before BSCost: run the re-apply script (data/private/tsm-patch), then /reload.|r")
      return
    end
    print("|cffffd100BavvbScan|r: |cffff5050TSM has no BavvbScan price sources (BSNow etc.): a TSM update replaced the patch. Run the re-apply script (data/private/tsm-patch), then /reload.|r")
  end)
end)
