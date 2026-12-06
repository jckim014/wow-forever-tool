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
-- BavvbScanPriceListen(fn): fn() runs when the figures change (a new /bscan saved); BavvbScan.lua calls
-- BavvbScanPriceChanged(). Reads only BavvbScan's own data (no other addon's code).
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

function BavvbScanPrice(id, key)
  id = tonumber(id)
  if not id then return nil end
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

-- the login check for the TSM patch
local f = CreateFrame("Frame")
f:RegisterEvent("PLAYER_LOGIN")
f:SetScript("OnEvent", function()
  C_Timer.After(10, function()
    if not (TSM_API and TSM_API.GetPriceSourceKeys) then return end
    local ok, keys = pcall(TSM_API.GetPriceSourceKeys, {})
    if not ok or type(keys) ~= "table" then return end
    for _, k in ipairs(keys) do if k == "bsnow" then return end end
    print("|cffffd100BavvbScan|r: |cffff5050TSM has no BavvbScan price sources (BSNow etc.): a TSM update replaced the patch. Run the re-apply script (data/private/tsm-patch), then /reload.|r")
  end)
end)
