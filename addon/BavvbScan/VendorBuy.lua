-- BavvbScan: "Buy for queue" at a merchant (Josh, 2026-12-03). When the crafting queue still needs items this merchant
-- sells (the Shopping tab's "From a vendor" lines: need for the whole queue less bags + mail), a button under the
-- merchant window buys exactly that with one press, as TSM's vendor Buy does. Nothing is bought without the press.
-- Items sold in bundles (e.g. 5 vials per purchase) are rounded up to whole bundles and bought one purchase at a time
-- (BuyMerchantItem(index) with no quantity = one purchase on every client; how a quantity counts bundles differs);
-- single items go in chunks of the merchant's max per purchase. Limited stock: what is there. Not enough gold: nothing.

local function say(msg) print("|cffffd100BavvbScan|r: " .. msg) end
local GREY = "8c8c8c"
local function color(hex, s) return "|cff" .. hex .. s .. "|r" end

local function money(c)
  c = math.floor(c + 0.5)
  local g, s, k = math.floor(c / 10000), math.floor(c / 100) % 100, c % 100
  local parts = {}
  if g > 0 then parts[#parts + 1] = g .. color("ffd700", "g") end
  if s > 0 or g > 0 then parts[#parts + 1] = s .. color("c7c7cf", "s") end
  if g == 0 then parts[#parts + 1] = k .. color("eda55f", "c") end
  return table.concat(parts, " ")
end

-- The merchant's items: { index, item, name, price (per purchase), stack (units per purchase), avail (purchases left,
-- -1 = unlimited), maxStack (purchases... or units per call for single items), ok (gold only, purchasable) }.
local function merchantItems()
  local out = {}
  local n = GetMerchantNumItems and GetMerchantNumItems() or 0
  for i = 1, n do
    local id = GetMerchantItemID and GetMerchantItemID(i)
    local name, price, stack, avail, purchasable, ext
    if C_MerchantFrame and C_MerchantFrame.GetItemInfo then
      local info = C_MerchantFrame.GetItemInfo(i)
      if info then
        name, price, stack, avail, purchasable, ext = info.name, info.price, info.stackCount, info.numAvailable, info.isPurchasable, info.hasExtendedCost
      end
    elseif GetMerchantItemInfo then
      local _
      name, _, price, stack, avail, purchasable, _, ext = GetMerchantItemInfo(i)
    end
    if id and price then
      out[#out + 1] = { index = i, item = id, name = name, price = price, stack = math.max(1, stack or 1), avail = avail or -1,
        maxStack = math.max(1, (GetMerchantItemMaxStack and GetMerchantItemMaxStack(i)) or 1),
        ok = purchasable ~= false and not ext and price > 0 }
    end
  end
  return out
end

-- What to buy here: per needed item this merchant sells, the units, purchases, cost and the BuyMerchantItem calls
-- ({ index, quantity or nil }). `elsewhere` = needed vendor items this merchant doesn't sell.
function BavvbScanVendorPlan(needs, items)
  local byItem = {}
  for _, m in ipairs(items) do if m.ok and not byItem[m.item] then byItem[m.item] = m end end
  local plan = { lines = {}, total = 0, elsewhere = 0 }
  for _, need in ipairs(needs) do
    local m = byItem[need.item]
    if not m then plan.elsewhere = plan.elsewhere + 1
    else
      local purchases, calls = 0, {}
      if m.stack > 1 then
        purchases = math.ceil(need.buy / m.stack)
        if m.avail >= 0 then purchases = math.min(purchases, m.avail) end
        for _ = 1, purchases do calls[#calls + 1] = { m.index } end
      else
        purchases = need.buy
        if m.avail >= 0 then purchases = math.min(purchases, m.avail) end
        local left = purchases
        while left > 0 do
          local q = math.min(left, m.maxStack)
          calls[#calls + 1] = { m.index, q }
          left = left - q
        end
      end
      if purchases > 0 then
        local units = purchases * m.stack
        plan.lines[#plan.lines + 1] = { name = need.name or m.name, item = need.item, need = need.buy, units = units,
          cost = purchases * m.price, calls = calls, short = units < need.buy }
        plan.total = plan.total + purchases * m.price
      end
    end
  end
  return plan
end

local button, info, busy

local function currentPlan()
  return BavvbScanVendorPlan(BavvbScanVendorNeeds and BavvbScanVendorNeeds() or {}, merchantItems())
end

local function refresh()
  if not button then return end
  if not (MerchantFrame and MerchantFrame:IsShown()) then button:Hide(); info:Hide() return end
  local plan = currentPlan()
  if #plan.lines == 0 then button:Hide(); info:Hide() return end
  local parts = {}
  for _, l in ipairs(plan.lines) do parts[#parts + 1] = l.name .. " x" .. l.units end
  button:SetText(busy and "Buying..." or ("Buy for queue: " .. money(plan.total)))
  if busy then button:Disable() else button:Enable() end
  info:SetText(table.concat(parts, ", "))
  button.plan = plan
  button:Show(); info:Show()
end
BavvbScanVendorRefresh = refresh

local function buy()
  if busy then return end
  local plan = currentPlan()
  if #plan.lines == 0 then refresh() return end
  local have = GetMoney and GetMoney() or 0
  if have < plan.total then
    say("not enough gold: the queue's vendor items here cost " .. money(plan.total) .. ", you have " .. money(have) .. ". Nothing bought.")
    return
  end
  local bought = {}
  for _, l in ipairs(plan.lines) do
    for _, c in ipairs(l.calls) do
      if c[2] then BuyMerchantItem(c[1], c[2]) else BuyMerchantItem(c[1]) end
    end
    bought[#bought + 1] = l.units .. " " .. l.name .. (l.short and color(GREY, " (all there was; needed " .. l.need .. ")") or "")
  end
  say("bought " .. table.concat(bought, ", ") .. " for " .. money(plan.total) .. ".")
  busy = true
  refresh()
  C_Timer.After(2, function() busy = nil; refresh() end)
end

local function tip(self)
  local plan = self.plan
  if not plan then return end
  GameTooltip:SetOwner(self, "ANCHOR_BOTTOMRIGHT")
  GameTooltip:AddLine("Buy for the crafting queue")
  for _, l in ipairs(plan.lines) do
    GameTooltip:AddDoubleLine(l.name .. " x" .. l.units .. (l.short and " (all there is)" or ""), money(l.cost), 1, 1, 1, 1, 1, 1)
  end
  if plan.elsewhere > 0 then
    GameTooltip:AddLine(plan.elsewhere .. " more vendor item" .. (plan.elsewhere == 1 and "" or "s") .. " on Shopping, not sold here.", 0.55, 0.55, 0.55)
  end
  GameTooltip:AddLine("Need for the whole queue, less your bags and mail.", 0.55, 0.55, 0.55)
  GameTooltip:Show()
end

local function make()
  if button or not MerchantFrame then return end
  button = CreateFrame("Button", nil, MerchantFrame, "UIPanelButtonTemplate")
  button:SetSize(180, 24)
  -- below the Merchant / Buyback tabs, which hang under the frame (Josh: they covered it)
  if MerchantFrameTab1 then button:SetPoint("TOPLEFT", MerchantFrameTab1, "BOTTOMLEFT", 4, -2)
  else button:SetPoint("TOPLEFT", MerchantFrame, "BOTTOMLEFT", 0, -36) end
  button:SetScript("OnClick", buy)
  button:SetScript("OnEnter", tip)
  button:SetScript("OnLeave", function() GameTooltip:Hide() end)
  info = MerchantFrame:CreateFontString(nil, "OVERLAY", "GameFontHighlightSmall")
  info:SetPoint("LEFT", button, "RIGHT", 8, 0)
  info:SetWidth(360)
  info:SetJustifyH("LEFT")
  info:SetWordWrap(false)
  button:Hide(); info:Hide()
end

-- One refresh shortly, however many triggers arrive meanwhile (only while a merchant is open).
local pending = false
local function soon()
  if pending or not (button and MerchantFrame and MerchantFrame:IsShown()) then return end
  pending = true
  C_Timer.After(0.3, function() pending = false; refresh() end)
end
BavvbScanVendorSoon = soon -- the crafting window calls this when the queue changes

local f = CreateFrame("Frame")
f:SetScript("OnEvent", function(_, event)
  if event == "MERCHANT_SHOW" then
    make(); refresh()
    -- On opening, the merchant's item details may not be loaded yet (C_MerchantFrame.GetItemInfo gives nil: seen with
    -- Crystal Vials, 2026-12-04), so look again a little later as well as when item info arrives.
    C_Timer.After(1, refresh)
    C_Timer.After(3, refresh)
  elseif event == "MERCHANT_CLOSED" then busy = nil; if button then button:Hide(); info:Hide() end
  else soon() end -- stock, bags or item info changed
end)
for _, e in ipairs({ "MERCHANT_SHOW", "MERCHANT_CLOSED", "MERCHANT_UPDATE", "BAG_UPDATE_DELAYED", "GET_ITEM_INFO_RECEIVED" }) do
  pcall(f.RegisterEvent, f, e)
end
