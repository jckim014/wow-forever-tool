-- BavvbScan crafting orders (2.31, the UI overhaul's step 6, Josh 2026-12-13: "finalize and switch over to /bsf").
-- What stays of the old crafting window (CraftPanel.lua, removed): no window of its own. BSF (Window.lua) is the window;
-- this file runs what it starts and asks for:
--   Craft next   one press = one order: the whole count of the first queued recipe of the open profession that the bags
--                allow (C_TradeSkillUI.CraftRecipe, as Create All; TSM's Craft Next does the same). Nothing repeats or
--                chains by itself. A queued recipe short of a reagent the list crafts gets that reagent made first
--                (Josh, 2026-12-05; FavCore.makeFirst); such an order doesn't count down the queue.
--   the queue    a finished craft of a queued recipe takes one off its count (UNIT_SPELLCAST_SUCCEEDED, spell = recipe ID).
--   times        this batch and the whole queue, from cast times or the measured gap between crafts.
--   BATCH DONE   the full-screen notice when an order ends (Josh, 2026-12-05/06: he alt-tabs and missed the end).
--   dialogs      a recipe's own Keep %, a Stock target, Add material (Blizzard's small dialogs).
-- Calculations are Model.lua's. Saved: BavvbScanDB.shop (the queue), itemTips, stockTargets (via CraftSync.lua).

local M = BavvbScanModel
local GREY, RED = M.GREY, M.RED
local color, say, pctText, parsePct = M.color, M.say, M.pctText, M.parsePct
local now, perCraft, duration, castLeft, measured = M.now, M.perCraft, M.duration, M.castLeft, M.measured
local STOCK_CRAFTED, stockTargets, setTarget = M.STOCK_CRAFTED, M.stockTargets, M.setTarget
local itemName, itemFromText = M.itemName, M.itemFromText

local busy       -- { rid, name, left, total, at, sub, forName } while an order started by Craft next is running
local nextInfo   -- the Craft next candidate at the last look (for "Next batch")
local batchEnded -- the batch notice (defined below)

-- Everything that changes the queue or stock calls this; BSF (Window.lua) adds its redraw to it.
function BavvbScanFavRefresh()
  if BavvbScanVendorSoon then BavvbScanVendorSoon() end -- the queue may have changed: update Buy for queue
end

-- CraftSync.lua: the other account's stock changed (a redraw at most twice a second)
local redrawPending = false
function BavvbScanStockRedraw()
  if redrawPending then return end
  redrawPending = true
  C_Timer.After(0.5, function() redrawPending = false; BavvbScanFavRefresh() end)
end

-- /bsf tips (Josh, 2026-12-06): hovering a row shows the game's item tooltip too, or not
function BavvbScanItemTipsToggle()
  BavvbScanDB.itemTips = not BavvbScanDB.itemTips or nil
  say("item tooltips on rows " .. (BavvbScanDB.itemTips and "on" or "off") .. ".")
end

-- /bscan fav (the old way in) opens BSF
function BavvbScanFavToggle() if BavvbScanBSFToggle then BavvbScanBSFToggle() end end

-- ---------- Blizzard's small dialogs ----------

local function editBox(self) return self.editBox or self.EditBox or (self.GetEditBox and self:GetEditBox()) end
local function askDialog(key, extra)
  if StaticPopupDialogs[key] then return end
  local d = {
    text = "%s", button1 = ACCEPT or "Accept", button2 = CANCEL or "Cancel", hasEditBox = true,
    timeout = 0, whileDead = true, hideOnEscape = true, preferredIndex = 3,
    OnShow = function(self, data)
      local eb = editBox(self)
      if eb then eb:SetText(data and data.cur or ""); eb:HighlightText() end
    end,
    OnAccept = function(self, data)
      local eb = editBox(self)
      if eb and data then data.set(eb:GetText()) end
    end,
    EditBoxOnEnterPressed = function(self, data)
      local d2 = data or (self:GetParent() and self:GetParent().data)
      if d2 then d2.set(self:GetText()) end
      self:GetParent():Hide()
    end,
    EditBoxOnEscapePressed = function(self) self:GetParent():Hide() end,
  }
  for k, v in pairs(extra or {}) do d[k] = v end
  StaticPopupDialogs[key] = d
end

-- A recipe's own % return (blank = back to the queue's %).
local function askReturn(rid, name)
  if not (StaticPopupDialogs and StaticPopup_Show) then return end
  askDialog("BAVVBSCAN_RETURN")
  local shop = BavvbScanShop()
  local cur = shop.retBy[rid]
  StaticPopup_Show("BAVVBSCAN_RETURN", "Keep at least this % return on " .. name .. "\n(blank = the queue's " .. pctText(shop.ret) .. ")", nil,
    { cur = cur and tostring(cur) or "", set = function(text)
      local n, blank = parsePct(text)
      if blank then shop.retBy[rid] = nil elseif n then shop.retBy[rid] = n end
      BavvbScanFavRefresh()
    end })
end

-- A stock target (0 or blank removes the line; a material's blank = from the covers). Targets are kept by
-- CraftSync.lua, which sends every change to the other account.
local function askTarget(id, k, name)
  if not (StaticPopupDialogs and StaticPopup_Show) then return end
  askDialog("BAVVBSCAN_TARGET")
  local e = stockTargets()[id]
  local hint = k == "m" and "units across both accounts; blank = from the covers, 0 removes it" or "units across both accounts; 0 or blank removes it"
  StaticPopup_Show("BAVVBSCAN_TARGET", "Stock target for " .. name .. "\n(" .. hint .. ")", nil,
    { cur = (e and not e.auto and (e.n or 0) > 0) and tostring(e.n) or "", set = function(text)
      local typed = (text or ""):gsub("[%s,]", "")
      local n = tonumber(typed) or 0
      if k == "m" and typed == "" then setTarget(id, 0, "m", nil, true)
      else setTarget(id, n, k, k == "c" and e and e.cover or nil, nil) end
      BavvbScanFavRefresh()
    end })
end

-- A crafted good into Stock at the starting target, or its target asked when it is already in.
local function addToStock(id, k, name)
  local e = stockTargets()[id]
  if e and (e.n or 0) > 0 then askTarget(id, e.k or k, name) return end
  setTarget(id, STOCK_CRAFTED, k, 0)
  say("Stock: added " .. name .. ", target " .. STOCK_CRAFTED .. " (Stock tab: click the number to change it; + on its cover keeps materials for it).")
  BavvbScanFavRefresh()
end

-- A material to add: shift-click it (bags, a recipe, the AH, chat) or type its name; then its target.
local addBox -- the dialog's edit box while it is open (shift-clicked links go into it)
local function askMaterial()
  if not (StaticPopupDialogs and StaticPopup_Show) then return end
  askDialog("BAVVBSCAN_STOCKITEM", {
    text = "Add a material to Stock:\nshift-click it (bags, a recipe, the auction house) or type its name.",
    editBoxWidth = 260,
    OnShow = function(self)
      addBox = editBox(self)
      if addBox then addBox:SetText("") end
    end,
    OnHide = function() addBox = nil end,
    OnAccept = function(self)
      local eb = editBox(self)
      BavvbScanStockPick(eb and eb:GetText())
    end,
    EditBoxOnEnterPressed = function(self)
      local text = self:GetText()
      self:GetParent():Hide()
      BavvbScanStockPick(text)
    end,
  })
  StaticPopup_Show("BAVVBSCAN_STOCKITEM")
end
function BavvbScanStockPick(text)
  local id = itemFromText(text)
  if not id then
    say(color(RED, "Stock: no item found for \"" .. tostring(text or "") .. "\". Shift-click the item, or type its exact name."))
    return
  end
  local e = stockTargets()[id]
  askTarget(id, (e and (e.n or 0) > 0 and e.k) or "m", itemName(id) or ("item " .. id))
end
-- a shift-click while the Add dialog is open puts the item's link into it (the game's usual way to name an item)
if hooksecurefunc and ChatEdit_InsertLink then
  hooksecurefunc("ChatEdit_InsertLink", function(link)
    if addBox and addBox:IsVisible() and addBox:HasFocus() and type(link) == "string" then addBox:SetText(link) end
  end)
end

-- ---------- Craft next ----------

-- the open profession (Blizzard's window is kept open, off screen, while BSF shows it)
local function professionOpen()
  local host = ProfessionsFrame or TradeSkillFrame
  return host and host:IsShown() and M.professionName() or nil
end

local function nextCraft(fav, only) return M.nextCraft(fav, professionOpen(), only) end

-- This batch (counting down while an order runs, else the next one) and the whole queue; returns two lines (the
-- first may be nil).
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
-- only (2.32, Josh 2026-12-14: click the recipe you want in the Queue): that queued recipe's batch, its missing crafted
-- reagent first, as Craft next.
local function craftNext(only)
  local fav = BavvbScanFavorites
  if busy or not fav or fav.format ~= "bavvbfav" then return end
  local nx, why = nextCraft(fav, only)
  if not nx then say(why)
  elseif not (C_TradeSkillUI and C_TradeSkillUI.CraftRecipe) then say(color(RED, "This client has no craft call."))
  else
    local ok, err = pcall(C_TradeSkillUI.CraftRecipe, nx.rid, nx.n)
    if ok then
      busy = { rid = nx.rid, name = nx.name, left = nx.n, total = nx.n, at = now(), sub = nx.sub, forName = nx.forName }
      if BavvbScanCraftNotice then BavvbScanCraftNotice:Hide() end
      C_Timer.After(11, staleCheck)
    else
      say(color(RED, "The game refused the craft: " .. tostring(err)))
    end
  end
  BavvbScanFavRefresh()
end

-- ---------- the batch notice ----------
-- When a Craft next order ends, a panel over almost the whole screen (Josh, 2026-12-06: 75% x 70% still got missed behind
-- Chrome after an alt-tab): green BATCH DONE, or red BATCH STOPPED (interrupted, failed, or no word from the game), what
-- was made, and a Craft next button for the next order (a click is the key press the game wants behind a craft).
-- Ready-check sound (raid warning when stopped) and a flashing taskbar icon. Clicks pass through it except on its
-- buttons; it closes with its ×, when the next order starts, or when the profession closes. Nothing is crafted without
-- a click. BSF's style (2.30): Arial Narrow, flat buttons.

-- A flat button: dark fill tinted with its colour, a thin border in it; greyed while disabled.
local function flatButton(parent, w, h, size, c)
  local b = CreateFrame("Button", nil, parent)
  b:SetSize(w, h)
  local bg = b:CreateTexture(nil, "BACKGROUND")
  bg:SetAllPoints()
  bg:SetColorTexture(c[1] * 0.22, c[2] * 0.22, c[3] * 0.22, 0.95)
  for _, side in ipairs({ { "TOPLEFT", "TOPRIGHT", "h" }, { "BOTTOMLEFT", "BOTTOMRIGHT", "h" }, { "TOPLEFT", "BOTTOMLEFT", "v" }, { "TOPRIGHT", "BOTTOMRIGHT", "v" } }) do
    local e = b:CreateTexture(nil, "BORDER")
    e:SetPoint(side[1]); e:SetPoint(side[2])
    if side[3] == "h" then e:SetHeight(2) else e:SetWidth(2) end
    e:SetColorTexture(c[1], c[2], c[3], 1)
  end
  local fs = b:CreateFontString(nil, "OVERLAY")
  if fs:SetFont("Fonts\\ARIALN.TTF", size, "") == false then fs:SetFont(STANDARD_TEXT_FONT, size, "") end
  fs:SetTextColor(1, 1, 1)
  fs:SetPoint("CENTER")
  b:SetFontString(fs)
  b:SetScript("OnEnter", function() bg:SetColorTexture(c[1] * 0.34, c[2] * 0.34, c[3] * 0.34, 0.95) end)
  b:SetScript("OnLeave", function() bg:SetColorTexture(c[1] * 0.22, c[2] * 0.22, c[3] * 0.22, 0.95) end)
  b:SetScript("OnDisable", function() b:SetAlpha(0.4) end)
  b:SetScript("OnEnable", function() b:SetAlpha(1) end)
  return b
end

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
    if side[3] == "h" then e:SetHeight(6) else e:SetWidth(6) end
    b.edges[#b.edges + 1] = e
  end
  local function text(size, flags)
    local f = b:CreateFontString(nil, "OVERLAY")
    if f:SetFont("Fonts\\ARIALN.TTF", size, flags) == false then f:SetFont(STANDARD_TEXT_FONT, size, flags) end
    f:SetJustifyH("CENTER")
    if f.SetShadowOffset then f:SetShadowOffset(2, -2); f:SetShadowColor(0, 0, 0, 0.8) end
    return f
  end
  b.title = text(130, "")
  b.title:SetPoint("BOTTOM", b, "CENTER", 0, 40)
  b.sub = text(46, "")
  b.sub:SetPoint("TOP", b, "CENTER", 0, 10)
  b.sub:SetTextColor(0.93, 0.91, 0.86)
  b.line = text(30, "")
  b.line:SetPoint("TOP", b.sub, "BOTTOM", 0, -30)
  b.line:SetTextColor(0.6, 0.62, 0.66)
  b.go = flatButton(b, 820, 70, 28, { 0.886, 0.710, 0.290 })
  b.go:SetPoint("BOTTOM", 0, 60)
  b.go:SetScript("OnClick", function() craftNext() end)
  b.close = flatButton(b, 64, 64, 40, { 0.55, 0.57, 0.61 })
  b.close:SetText("×")
  b.close:SetPoint("TOPRIGHT", -24, -24)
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
    b.line:SetText(#shop.recipes == 0 and "Queue done." or (why:gsub("|c%x%x%x%x%x%x%x%x", ""):gsub("|r", ""):gsub("^%l", string.upper)))
  end
end

batchEnded = function(o, stopped)
  local b = makeNotice()
  local c = stopped and { 0.94, 0.44, 0.44 } or { 0.37, 0.82, 0.48 } -- BSF's red / green
  local w, h = UIParent:GetWidth() * 0.96, UIParent:GetHeight() * 0.94 -- measured each time: the UI scale can change
  b:SetSize(w, h)
  for _, f in ipairs({ b.title, b.sub, b.line }) do f:SetWidth(w - 80) end
  b.bg:SetColorTexture(0.04 + c[1] * 0.03, 0.05 + c[2] * 0.03, 0.06 + c[3] * 0.03, 0.93) -- dark, a hint of its colour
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

-- ---------- for BSF (Window.lua) ----------

function BavvbScanCraftNextNow() craftNext() end -- must run straight from a click (the game wants a key or mouse press)
function BavvbScanCraftRecipeNow(rid) craftNext(rid) end -- one queued recipe, from a click on its Queue row (2.32)
function BavvbScanCraftBusy() return busy end -- the running order (cheap: the progress bar asks often)
-- busy (the running order or nil), the next order (or nil) and why there is none
function BavvbScanCraftStatus()
  local fav = BavvbScanFavorites
  if not (fav and fav.format == "bavvbfav") then return busy, nil, "no recipe file" end
  local nx, why = nextCraft(fav)
  nextInfo = (not busy) and nx or nil
  return busy, nx, why
end
function BavvbScanCraftTimes() return timeLines() end
function BavvbScanAskReturn(rid, name) askReturn(rid, name) end
function BavvbScanAskTarget(id, k, name) askTarget(id, k, name) end
function BavvbScanAskMaterial() askMaterial() end
function BavvbScanAddToStock(id, k, name) addToStock(id, k, name) end

-- ---------- the game's events ----------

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

-- "A buyer has been found for your auction of %s." up to the item name
local SOLD_PREFIX = ERR_AUCTION_SOLD_S and ERR_AUCTION_SOLD_S:match("^(.-)%%s") or nil

local f = CreateFrame("Frame")
local pending = false
f:SetScript("OnEvent", function(_, event, a, b, c)
  if event == "TRADE_SKILL_CLOSE" then
    busy = nil
    if notice then notice:Hide() end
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
    -- an auction sold or posted: TSM updates its counts on these too, so redraw the counts a moment later
    if event == "AUCTION_HOUSE_AUCTION_CREATED" or (type(a) == "string" and SOLD_PREFIX and a:find(SOLD_PREFIX, 1, true)) then
      C_Timer.After(1, BavvbScanFavRefresh)
    end
  elseif event == "BAG_UPDATE_DELAYED" then
    if notice and notice:IsShown() then C_Timer.After(0.2, noticeNext) end
  elseif not pending then -- a profession opened or its recipes changed: the character's known recipes, once settled
    pending = true
    C_Timer.After(0.1, function() pending = false; M.readKnown(); BavvbScanFavRefresh() end)
  end
end)
for _, e in ipairs({ "TRADE_SKILL_SHOW", "TRADE_SKILL_CLOSE", "TRADE_SKILL_LIST_UPDATE", "UNIT_SPELLCAST_SUCCEEDED", "UNIT_SPELLCAST_INTERRUPTED", "UNIT_SPELLCAST_FAILED", "BAG_UPDATE_DELAYED", "CHAT_MSG_SYSTEM", "AUCTION_HOUSE_AUCTION_CREATED" }) do
  pcall(f.RegisterEvent, f, e)
end
