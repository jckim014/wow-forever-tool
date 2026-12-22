-- BavvbBuffOrder (Josh, 2026-12-15): your own order for EllesmereUI's AuraBuff Reminder icons.
-- EllesmereUI decides which reminders show; this only decides their order. The patched line in
-- EllesmereUIAuraBuffReminders\EUI_AuraBuffReminders_Refresh.lua (tools/ellesmere-patch/apply.mjs) calls
-- BavvbBuffOrderSort(missing) on every refresh, before the icons are drawn, in and out of combat.
-- /border opens the order window: every reminder seen so far, top = leftmost. New reminders go to the end.
-- Rows (Josh, 2026-12-15): raid buffs on top, self buffs below, consumables below that. Two more patched lines, at the
-- end of EllesmereUI's layouts (EUI_AuraBuffReminders_Collect.lua out of combat, EUI_AuraBuffReminders_Icons.lua in
-- combat), call BavvbBuffOrderRows, which moves the icons into the rows. Each reminder's row is guessed from
-- EllesmereUI's own type; the window's row tag overrides it per reminder.

local db
local function DB()
  if not db then
    BavvbBuffOrderDB = BavvbBuffOrderDB or {}
    db = BavvbBuffOrderDB
    db.order = db.order or {}   -- keys, leftmost first
    db.seen = db.seen or {}     -- key -> { label, tex, row = the guessed row }
    db.rowOf = db.rowOf or {}   -- key -> 1/2/3, your choice over the guess
    db.target = db.target or {} -- item ID -> how many you want to hold (the Shopping list buys up to it)
    if db.rows == nil then db.rows = true end
  end
  return db
end

local showing = {}  -- keys in the last refresh (marked in the window)
local calls = 0      -- how often EllesmereUI handed us its list this session (0 = patch missing, or nothing refreshed yet)
local refreshWindow -- below

-- A reminder's stable key: EllesmereUI's dismiss key (the same one its middle-click dismiss uses); its numbered
-- consumable groups ("forever:g3") are numbered per session, so those go by their label.
local function keyOf(m)
  local dk = m.dismissKey or (m.data and m.data.key and m.cat and (m.cat .. ":" .. m.data.key)) or nil
  if not dk or dk:match("^forever:g%d+$") then dk = "label:" .. tostring(m.label or "?") end
  return dk
end

-- The full name for the window (Josh, 2026-12-15: EllesmereUI's labels keep only the first word): the item's name,
-- else the spell's, else EllesmereUI's own name for it, else its label.
local function fullName(m)
  local item = m.tooltipItem or m.itemID or m.cooldownItemID
  if item and C_Item and C_Item.GetItemNameByID then
    local n = C_Item.GetItemNameByID(item)
    if n then return n end
  end
  local spell = m.spellID or (m.data and m.data.castSpell)
  if spell then
    local n = (C_Spell and C_Spell.GetSpellName and C_Spell.GetSpellName(spell)) or (GetSpellInfo and GetSpellInfo(spell))
    if n then return n end
  end
  return (m.data and m.data.name) or m.label
end

local function texOf(m)
  if m.texture then return m.texture end
  if m.spellID then
    if C_Spell and C_Spell.GetSpellTexture then return C_Spell.GetSpellTexture(m.spellID) end
    if GetSpellTexture then return GetSpellTexture(m.spellID) end
  end
  return nil
end

-- The row guessed from EllesmereUI's type: 1 raid buffs, 2 self buffs, 3 consumables.
local CONSUMABLE = { ["consumable:rune"] = true, ["consumable:flask"] = true, ["consumable:food"] = true,
  ["consumable:inky_black"] = true, ["consumable:healthstone"] = true }
local function guessRow(m)
  if m.cat == "raidbuff" then return 1 end
  if m.cat == "aura" or m.fvSelf then return 2 end
  local dk = m.dismissKey or ""
  if m.cat == "consumable" then
    if CONSUMABLE[dk] or dk:match("^consumable:weapon_enchant_") then return 3 end
    return 2 -- poisons, rites, imbues, shields, pets: your class's own
  end
  return 3 -- the Forever consumables: flask, elixirs, scrolls, food, oils, camp, censer, sleeping bag
end
local ROW_NAME = { "Raid", "Self", "Cons." }
local rowByDk = {} -- EllesmereUI's dismiss key (the icons carry it) -> row

local function itemName(item, fallback)
  return (C_Item and C_Item.GetItemNameByID and C_Item.GetItemNameByID(item)) or fallback
end

local pos, keys, idx = {}, {}, {}
function BavvbBuffOrderSort(missing)
  calls = calls + 1
  if not missing or #missing == 0 then wipe(showing); return end
  local d = DB()
  wipe(pos)
  for i, k in ipairs(d.order) do pos[k] = i end
  wipe(showing)
  local added = false
  for i, m in ipairs(missing) do
    local k = keyOf(m)
    keys[m], idx[m] = k, i
    showing[k] = true
    if not pos[k] then
      d.order[#d.order + 1] = k
      pos[k] = #d.order
      added = true
    end
    local s = d.seen[k]
    if not s then s = {}; d.seen[k] = s; added = true end
    s.label = m.label or s.label
    s.name = fullName(m) or s.name
    s.tex = texOf(m) or s.tex
    s.item = m.tooltipItem or m.itemID or m.cooldownItemID or s.item
    s.row = guessRow(m)
    if m.dismissKey then rowByDk[m.dismissKey] = d.rowOf[k] or s.row end
  end
  table.sort(missing, function(a, b)
    local pa, pb = pos[keys[a]], pos[keys[b]]
    if pa ~= pb then return pa < pb end
    return idx[a] < idx[b]
  end)
  wipe(keys); wipe(idx)
  if refreshWindow then refreshWindow(added) end
end

-- ---------- items added by hand (Josh, 2026-12-17) ----------
-- For items EllesmereUI can't remind about (Swiftstrike Shot is ammo: no use spell, no buff): a row in the window
-- with held / target, so the Shopping list buys it. Key "item:<id>"; it never becomes an icon on screen.
local function addItem(text)
  text = (text or ""):match("^%s*(.-)%s*$")
  if text == "" then return end
  local id = tonumber(text:match("item:(%d+)") or text:match("^(%d+)$"))
  if not id and C_Item and C_Item.GetItemInfoInstant then id = C_Item.GetItemInfoInstant(text) end
  if not id then return "|cffff5050Not an item: type its ID, or shift-click the item into the box.|r" end
  local d, k = DB(), "item:" .. id
  if d.seen[k] then return "Already listed." end
  d.seen[k] = { manual = true, item = id, row = 3, name = itemName(id), tex = C_Item and C_Item.GetItemIconByID and C_Item.GetItemIconByID(id) }
  d.order[#d.order + 1] = k
  if Item and Item.CreateFromItemID then
    Item:CreateFromItemID(id):ContinueOnItemLoad(function()
      local s = d.seen[k]
      if s then s.name = itemName(id) or s.name; s.tex = C_Item.GetItemIconByID(id) or s.tex end
      if refreshWindow then refreshWindow() end
    end)
  end
  return "|cff60e0b0Added " .. (itemName(id) or ("item " .. id)) .. ": set a target to put it on the Shopping list.|r"
end

local function redraw()
  if _G._EABR_RequestRefresh then _G._EABR_RequestRefresh() end
end

-- ---------- rows ----------
-- Called by the patched lines at the end of EllesmereUI's layouts, after it has placed the icons in one row: moves
-- them into rows under the anchor's top edge (the anchor keeps one row's height, so the top row stays where it was;
-- the rows below hang under it). Out of combat the anchor takes the widest row's width; each row is aligned by the
-- grow direction (centre, left for Grow Right, right for Grow Left). In combat (inCombat) EllesmereUI's own raid-buff
-- button can't move: when it holds its slot (reserve) the raid row's icons go after it, where the last layout put it.
local rowLists = { {}, {}, {} }
local providerX, providerY = 0, 0
function BavvbBuffOrderRows(icons, anchor, p, sz, iconH, provider, inCombat, reserve)
  local d = DB()
  if not d.rows or not icons or not anchor then return end
  for r = 1, 3 do wipe(rowLists[r]) end
  for _, f in ipairs(icons) do
    local r = (f == provider and 1) or (f._dismissKey and rowByDk[f._dismissKey]) or 3
    local l = rowLists[r]; l[#l + 1] = f
  end
  local spacing = p.iconSpacing or 8
  local pitch = sz + spacing
  local textH = p.showText and ((p.textSize or 11) + math.abs(p.textYOffset or -2)) or 0
  local rowH = iconH + textH + spacing
  local function width(n, extra) n = n + (extra or 0); return n > 0 and (n * sz + (n - 1) * spacing) or 0 end
  local extra = { (inCombat and reserve) and 1 or 0, 0, 0 }
  local W
  if inCombat then
    W = anchor:GetWidth() or 0
  else
    W = 0
    for r = 1, 3 do W = math.max(W, width(#rowLists[r], extra[r])) end
    if W > 0 and not InCombatLockdown() then anchor:SetSize(W, iconH + textH) end
  end
  local grow = p.growDirection
  local y = 0
  for r = 1, 3 do
    local l = rowLists[r]
    local n = #l + extra[r]
    if n > 0 then
      local rw = width(n)
      local x0 = (grow == "RIGHT" and 0) or (grow == "LEFT" and (W - rw)) or ((W - rw) / 2)
      if inCombat and r == 1 and reserve then x0, y = providerX, providerY end
      for i, f in ipairs(l) do
        local x = x0 + (i - 1 + extra[r]) * pitch
        f:ClearAllPoints()
        f:SetPoint("TOPLEFT", anchor, "TOPLEFT", x, y)
        if f == provider then providerX, providerY = x, y end
      end
      y = y - rowH
    elseif d.keepEmpty then
      y = y - rowH
    end
  end
end

-- ---------- shopping (Josh, 2026-12-15: a target per consumable, then an Auctionator list) ----------
local LIST_NAME = "Consumables"
local function held(item)
  -- bags only (Josh, 2026-12-15): the bank, mail and other characters don't count
  if C_Item and C_Item.GetItemCount then return C_Item.GetItemCount(item, false) or 0 end
  return GetItemCount and GetItemCount(item, false) or 0
end
-- This character's mailbox (Josh, 2026-12-21: "items in my mail vs if I need to buy"): the larger of TSM's mail count
-- (it logs AH purchases when they are won, before you visit) and BavvbScan's look at the last mailbox visit (mail from
-- your other characters TSM may not know yet). The bank and other characters still don't count.
local function mailHeld(item)
  local n = 0
  if TSM_API and TSM_API.GetMailQuantity then
    local ok, v = pcall(TSM_API.GetMailQuantity, "i:" .. item)
    if ok and type(v) == "number" then n = v end
  end
  if BavvbScanMailHeld then
    local ok, v = pcall(BavvbScanMailHeld, item)
    if ok and type(v) == "number" and v > n then n = v end
  end
  return n
end
-- Auctionator's own separators would break the list
local function clean(n) return (n:gsub('[%^;"\r\n]', " "):gsub("^%s+", ""):gsub("%s+$", "")) end

-- What to buy: every item with a target, the shortfall (target - bags - mail), once per item, in the window's order.
local function shortfalls()
  local d, out, done = DB(), {}, {}
  local keys = {}
  for i, k in ipairs(d.order) do keys[i] = k end
  for _, k in ipairs(keys) do
    local s = d.seen[k]
    local item = s and s.item
    local t = item and d.target[item]
    if t and not done[item] then
      done[item] = true
      local need = t - held(item) - mailHeld(item)
      if need > 0 then out[#out + 1] = { item = item, name = itemName(item, s.name or s.label), qty = need } end
    end
  end
  return out
end

local function makeShoppingList()
  local api = Auctionator and Auctionator.API and Auctionator.API.v1
  if not api or not api.CreateShoppingList then return "|cffff5050Auctionator isn't loaded: enable it in the AddOns list.|r" end
  local items = shortfalls()
  if #items == 0 then return "|cff60e0b0Nothing to buy: every item with a target is at it.|r" end
  local terms, missing = {}, {}
  for _, l in ipairs(items) do
    if l.name then terms[#terms + 1] = '"' .. clean(l.name) .. '";;;;;;;;;;;#;;' .. string.format("%d", l.qty)
    else missing[#missing + 1] = "item " .. l.item end
  end
  local ok, err = pcall(api.CreateShoppingList, "BavvbBuffOrder", LIST_NAME, terms)
  if not ok then return "|cffff5050Auctionator refused the list: " .. tostring(err) .. "|r" end
  return '|cff60e0b0Made "' .. LIST_NAME .. '" in Auctionator: ' .. #terms .. (#terms == 1 and " item" or " items") .. ".|r"
    .. (#missing > 0 and (" |cffffc040No name yet for " .. table.concat(missing, ", ") .. ": try again.|r") or "")
end

-- ---------- the window ----------
-- The list is grouped by row (Raid, Self, Cons.) when rows are on; Up / Dn move a reminder within its row (your order
-- is one list underneath: moving past a reminder of another row would change nothing on screen).
local ROW, W = 26, 600
local win, rows

local ROW_COLOR = { { 1, 0.82, 0.25 }, { 0.45, 0.75, 1 }, { 0.6, 1, 0.6 } }
local function effRow(k)
  local d = DB()
  return d.rowOf[k] or (d.seen[k] and d.seen[k].row) or 3
end

-- Tabs (Josh, 2026-12-21): Buffs = the Raid and Self rows, Consumables = the Cons. row (items added by hand included).
-- A reminder's tab follows its row, so the row tag moves it between tabs.
local function tabOf(k) return effRow(k) == 3 and 2 or 1 end

-- the keys in the window's order, on the open tab: by row (when rows are on), then your order
local function listed()
  local d, out, at = DB(), {}, {}
  local tab = d.tab or 1
  for i, k in ipairs(d.order) do at[k] = i; if tabOf(k) == tab then out[#out + 1] = k end end
  if d.rows then
    table.sort(out, function(a, b)
      local ra, rb = effRow(a), effRow(b)
      if ra ~= rb then return ra < rb end
      return at[a] < at[b]
    end)
  end
  return out
end

-- dir -1 up / +1 down, far = to the top / bottom of its row (of its tab when rows are off: past what you can see)
local function moveKey(k, dir, far)
  local d = DB()
  local o = d.order
  local same, my = {}, nil
  for i, x in ipairs(o) do
    if (d.rows and effRow(x) == effRow(k)) or (not d.rows and tabOf(x) == tabOf(k)) then
      same[#same + 1] = i
      if x == k then my = #same end
    end
  end
  if not my then return end
  local target = dir < 0 and (far and same[1] or same[my - 1]) or (far and same[#same] or same[my + 1])
  if not target or target == same[my] then return end
  table.remove(o, same[my])
  table.insert(o, target, k)
  refreshWindow(true)
  redraw()
end

local function makeButton(parent, label, w, onClick)
  local b = CreateFrame("Button", nil, parent, "BackdropTemplate")
  b:SetSize(w, 20)
  b:SetBackdrop({ bgFile = "Interface\\Buttons\\WHITE8x8", edgeFile = "Interface\\Buttons\\WHITE8x8", edgeSize = 1 })
  b:SetBackdropColor(0.16, 0.18, 0.22, 1)
  b:SetBackdropBorderColor(0.28, 0.30, 0.35, 1)
  b.text = b:CreateFontString(nil, "OVERLAY", "GameFontHighlightSmall")
  b.text:SetPoint("CENTER")
  b.text:SetText(label)
  b:SetScript("OnEnter", function(s)
    s:SetBackdropColor(0.05, 0.55, 0.47, 1)
    if s.tip then
      GameTooltip:SetOwner(s, "ANCHOR_RIGHT")
      local t = type(s.tip) == "function" and s.tip() or s.tip
      GameTooltip:SetText(t[1])
      if t[2] then GameTooltip:AddLine(t[2], 1, 1, 1, true) end
      GameTooltip:Show()
    end
  end)
  b:SetScript("OnLeave", function(s) s:SetBackdropColor(0.16, 0.18, 0.22, 1); GameTooltip:Hide() end)
  b:SetScript("OnClick", onClick)
  return b
end

local function build()
  win = CreateFrame("Frame", "BavvbBuffOrderFrame", UIParent, "BackdropTemplate")
  win:SetSize(W, 510)
  win:SetPoint("CENTER")
  win:SetFrameStrata("DIALOG")
  win:SetBackdrop({ bgFile = "Interface\\Buttons\\WHITE8x8", edgeFile = "Interface\\Buttons\\WHITE8x8", edgeSize = 1 })
  win:SetBackdropColor(0.07, 0.08, 0.10, 0.96)
  win:SetBackdropBorderColor(0.05, 0.82, 0.62, 1)
  win:EnableMouse(true); win:SetMovable(true); win:SetClampedToScreen(true)
  win:RegisterForDrag("LeftButton")
  win:SetScript("OnDragStart", win.StartMoving)
  win:SetScript("OnDragStop", win.StopMovingOrSizing)
  tinsert(UISpecialFrames, "BavvbBuffOrderFrame")
  local t = win:CreateFontString(nil, "OVERLAY", "GameFontNormal")
  t:SetPoint("TOPLEFT", 12, -10)
  t:SetText("Reminder order")
  local sub = win:CreateFontString(nil, "OVERLAY", "GameFontDisableSmall")
  sub:SetPoint("TOPLEFT", 12, -28); sub:SetPoint("RIGHT", -12, 0); sub:SetJustifyH("LEFT")
  sub:SetText("Top = leftmost. Green = showing now. Shift-click an arrow: to the top / bottom. Click a row tag to move it to another row (Cons. = the Consumables tab).")
  -- tabs (the selected one: white text and a green border; makeButton's hover only changes the fill)
  win.tabs = {}
  for i, name in ipairs({ "Buffs", "Consumables" }) do
    local b = makeButton(win, name, 96, function() DB().tab = i; refreshWindow(true) end)
    b:SetPoint("TOPLEFT", 130 + (i - 1) * 102, -7)
    win.tabs[i] = b
  end
  win.tabs[1].tip = { "Buffs", "The Raid and Self rows." }
  win.tabs[2].tip = { "Consumables", "The Cons. row and the items you added by hand, with bags, mail, target and what to buy." }
  -- column heads, lined up with the rows' columns
  local head = CreateFrame("Frame", nil, win)
  head:SetSize(W - 40, 16); head:SetPoint("TOPLEFT", 8, -78)
  local function colHead(text, right, w, tipTitle, tip)
    local f = CreateFrame("Frame", nil, head)
    f:SetSize(w, 16); f:SetPoint("RIGHT", right, 0)
    local fs = f:CreateFontString(nil, "OVERLAY", "GameFontDisableSmall")
    fs:SetAllPoints(); fs:SetJustifyH(text == "Target" and "CENTER" or "RIGHT"); fs:SetText(text)
    f:EnableMouse(true)
    f:SetScript("OnEnter", function(s)
      GameTooltip:SetOwner(s, "ANCHOR_RIGHT"); GameTooltip:SetText(tipTitle)
      GameTooltip:AddLine(tip, 1, 1, 1, true); GameTooltip:Show()
    end)
    f:SetScript("OnLeave", function() GameTooltip:Hide() end)
  end
  colHead("Bags", -250, 40, "Bags", "In this character's bags. Green: at the target. Amber: short, but the mail covers it (go to the mailbox). Red: you need to buy.")
  colHead("Mail", -200, 40, "Mail", "In this character's mailbox: the larger of TSM's count (it logs AH purchases as you win them) and what BavvbScan saw at your last mailbox visit. The bank and other characters don't count.")
  colHead("Target", -104, 34, "Target", "How many to hold. Blank or 0: not on the Shopping list.")
  colHead("Buy", -150, 40, "Buy", "Target minus bags minus mail: what the Shopping list buys.")
  win.status = win:CreateFontString(nil, "OVERLAY", "GameFontHighlightSmall")
  win.status:SetPoint("TOPLEFT", 12, -56); win.status:SetPoint("RIGHT", -12, 0); win.status:SetJustifyH("LEFT")
  local close = makeButton(win, "x", 20, function() win:Hide() end)
  close:SetPoint("TOPRIGHT", -8, -8)
  -- scroll area
  local view = CreateFrame("ScrollFrame", nil, win, "UIPanelScrollFrameTemplate")
  view:SetPoint("TOPLEFT", 8, -96); view:SetPoint("BOTTOMRIGHT", -30, 92)
  local content = CreateFrame("Frame", nil, view)
  content:SetSize(W - 40, 10)
  view:SetScrollChild(content)
  win.content = content
  rows = {}
  -- add an item by hand
  local addLabel = win:CreateFontString(nil, "OVERLAY", "GameFontHighlightSmall")
  addLabel:SetPoint("BOTTOMLEFT", 12, 68); addLabel:SetText("Add item:")
  local box = CreateFrame("EditBox", nil, win, "InputBoxTemplate")
  box:SetSize(190, 18); box:SetPoint("LEFT", addLabel, "RIGHT", 10, 0)
  box:SetAutoFocus(false); box:SetMaxLetters(300)
  local function add()
    local msg = addItem(box:GetText())
    if msg then win.shopNote = msg; print("|cff0cd29fBavvbBuffOrder|r: " .. msg) end
    box:SetText(""); box:ClearFocus()
    refreshWindow(true)
  end
  box:SetScript("OnEnterPressed", add)
  box:SetScript("OnEscapePressed", function(b) b:ClearFocus() end)
  box:SetScript("OnEnter", function(b)
    GameTooltip:SetOwner(b, "ANCHOR_RIGHT")
    GameTooltip:SetText("Add an item by hand")
    GameTooltip:AddLine("For items EllesmereUI can't remind about, such as ammo. Type the item ID, or click here and shift-click the item in your bags. It gets a row with a target for the Shopping list; it never shows as an icon.", 1, 1, 1, true)
    GameTooltip:Show()
  end)
  box:SetScript("OnLeave", function() GameTooltip:Hide() end)
  win.addBox = box
  local addBtn = makeButton(win, "Add", 44, add)
  addBtn:SetPoint("LEFT", box, "RIGHT", 6, 0)
  -- shift-click an item while the box has focus puts its link there
  local function took(link)
    if win:IsShown() and box:HasFocus() and type(link) == "string" then box:SetText(link) end
  end
  if ChatEdit_InsertLink then hooksecurefunc("ChatEdit_InsertLink", took) end
  if ChatFrameUtil and ChatFrameUtil.InsertLink then hooksecurefunc(ChatFrameUtil, "InsertLink", took) end
  -- switches
  win.rowsBtn = makeButton(win, "", 150, function() DB().rows = not DB().rows; refreshWindow(true); redraw() end)
  win.rowsBtn:SetPoint("BOTTOMLEFT", 10, 36)
  win.rowsBtn.tip = { "Rows", "On: raid buffs on top, self buffs below, consumables below that. Off: EllesmereUI's one row, in your order." }
  win.emptyBtn = makeButton(win, "", 170, function() DB().keepEmpty = not DB().keepEmpty; refreshWindow(true); redraw() end)
  win.emptyBtn:SetPoint("LEFT", win.rowsBtn, "RIGHT", 8, 0)
  win.emptyBtn.tip = { "Empty rows", "Close up: when a row has nothing missing, the rows below move up. Keep in place: each row stays at its own height." }
  local reset = makeButton(win, "Reset to EllesmereUI's order", 190, function()
    if IsShiftKeyDown() then
      local d = DB()
      local kept = {}
      for _, k in ipairs(d.order) do if d.seen[k] and d.seen[k].manual then kept[#kept + 1] = k end end
      for k, s in pairs(d.seen) do if not s.manual then d.seen[k] = nil end end
      wipe(d.order); for i, k in ipairs(kept) do d.order[i] = k end
      wipe(d.rowOf); refreshWindow(true); redraw()
    else print("|cff0cd29fBavvbBuffOrder|r: shift-click Reset to forget your order and row choices.") end
  end)
  reset:SetPoint("BOTTOMLEFT", 10, 10)
  local shop = makeButton(win, "Shopping list", 110, function()
    local msg = makeShoppingList()
    print("|cff0cd29fBavvbBuffOrder|r: " .. msg)
    win.shopNote = msg
    refreshWindow()
  end)
  shop:SetPoint("BOTTOMRIGHT", -10, 36)
  shop.text:SetTextColor(0.6, 1, 0.85)
  shop.tip = function()
    local items = shortfalls()
    local lines = {}
    for _, l in ipairs(items) do lines[#lines + 1] = l.qty .. " x " .. (l.name or ("item " .. l.item)) end
    return { "Auctionator list \"" .. LIST_NAME .. "\"", #lines > 0 and table.concat(lines, "\n") or "Nothing to buy: every item with a target is at it (or no targets yet)." }
  end
  local note = win:CreateFontString(nil, "OVERLAY", "GameFontDisableSmall")
  note:SetPoint("LEFT", reset, "RIGHT", 8, 0); note:SetPoint("RIGHT", -10, 0); note:SetJustifyH("LEFT")
  win.note = note
end

local function row(i)
  local r = rows[i]
  if r then return r end
  r = CreateFrame("Frame", nil, win.content, "BackdropTemplate")
  r:SetSize(W - 40, ROW - 2)
  r:SetPoint("TOPLEFT", 0, -(i - 1) * ROW)
  r:SetBackdrop({ bgFile = "Interface\\Buttons\\WHITE8x8" })
  r.tag = makeButton(r, "", 40, function()
    local d = DB()
    local nxt = effRow(r.key) % 3 + 1
    local guess = d.seen[r.key] and d.seen[r.key].row or 3
    d.rowOf[r.key] = (nxt ~= guess) and nxt or nil
    refreshWindow(true); redraw()
  end)
  r.tag:SetPoint("LEFT", 2, 0)
  r.tag.tip = function()
    local d = DB()
    local guess = d.seen[r.key] and d.seen[r.key].row or 3
    return { "Row: " .. ROW_NAME[effRow(r.key)], "Click: next row (Raid, Self, Cons.). EllesmereUI's type says " .. ROW_NAME[guess] .. (d.rowOf[r.key] and "; your choice is kept over it." or ".") }
  end
  r.icon = r:CreateTexture(nil, "ARTWORK")
  r.icon:SetSize(20, 20); r.icon:SetPoint("LEFT", 48, 0); r.icon:SetTexCoord(0.08, 0.92, 0.08, 0.92)
  r.label = r:CreateFontString(nil, "OVERLAY", "GameFontHighlightSmall")
  r.label:SetPoint("LEFT", r.icon, "RIGHT", 6, 0); r.label:SetPoint("RIGHT", -296, 0); r.label:SetJustifyH("LEFT")
  -- bags, mail, the target box and what to buy, for reminders that use an item
  r.held = r:CreateFontString(nil, "OVERLAY", "GameFontHighlightSmall")
  r.held:SetPoint("RIGHT", -250, 0); r.held:SetWidth(40); r.held:SetJustifyH("RIGHT")
  r.mail = r:CreateFontString(nil, "OVERLAY", "GameFontHighlightSmall")
  r.mail:SetPoint("RIGHT", -200, 0); r.mail:SetWidth(40); r.mail:SetJustifyH("RIGHT")
  r.buy = r:CreateFontString(nil, "OVERLAY", "GameFontHighlightSmall")
  r.buy:SetPoint("RIGHT", -150, 0); r.buy:SetWidth(40); r.buy:SetJustifyH("RIGHT")
  r.target = CreateFrame("EditBox", nil, r, "InputBoxTemplate")
  r.target:SetSize(34, 18); r.target:SetPoint("RIGHT", -104, 0)
  r.target:SetAutoFocus(false); r.target:SetNumeric(true); r.target:SetMaxLetters(4); r.target:SetJustifyH("CENTER")
  local function save(box)
    local item = r.item
    if not item then return end
    local n = tonumber(box:GetText())
    DB().target[item] = (n and n > 0) and n or nil
    box:ClearFocus()
    refreshWindow()
  end
  r.target:SetScript("OnEnterPressed", save)
  r.target:SetScript("OnEditFocusLost", save)
  r.target:SetScript("OnEscapePressed", function(box) box:ClearFocus() end)
  r.target:SetScript("OnEnter", function(box)
    GameTooltip:SetOwner(box, "ANCHOR_RIGHT")
    GameTooltip:SetText("Target")
    GameTooltip:AddLine("How many to hold. The Shopping list buys the rest (target minus bags minus mail; the bank doesn't count). Blank or 0: not on the list.", 1, 1, 1, true)
    GameTooltip:Show()
  end)
  r.target:SetScript("OnLeave", function() GameTooltip:Hide() end)
  r.up = makeButton(r, "Up", 28, function() moveKey(r.key, -1, IsShiftKeyDown()) end)
  r.up:SetPoint("RIGHT", -64, 0)
  r.down = makeButton(r, "Dn", 28, function() moveKey(r.key, 1, IsShiftKeyDown()) end)
  r.down:SetPoint("RIGHT", -32, 0)
  r.del = makeButton(r, "x", 24, function()
    local d = DB()
    for i, k in ipairs(d.order) do if k == r.key then table.remove(d.order, i); break end end
    d.seen[r.key] = nil; d.rowOf[r.key] = nil
    refreshWindow(true); redraw()
  end)
  r.del:SetPoint("RIGHT", -2, 0)
  r.del:SetScript("OnEnter", function(s)
    s:SetBackdropColor(0.6, 0.15, 0.15, 1)
    GameTooltip:SetOwner(s, "ANCHOR_RIGHT")
    local man = DB().seen[r.key] and DB().seen[r.key].manual
    GameTooltip:SetText(man and "Remove this item" or "Forget this reminder")
    GameTooltip:AddLine(man and "Added by hand: it leaves the list (its target is kept if you add it again)." or "It comes back at the end of its row the next time it shows.", 1, 1, 1, true)
    GameTooltip:Show()
  end)
  r.del:SetScript("OnLeave", function(s) s:SetBackdropColor(0.16, 0.18, 0.22, 1); GameTooltip:Hide() end)
  rows[i] = r
  return r
end

refreshWindow = function(changed)
  if not win or not win:IsShown() then return end
  local d = DB()
  local list = listed()
  for i, k in ipairs(list) do
    local r = row(i)
    r.key = k
    local s = d.seen[k] or {}
    local rr = effRow(k)
    if d.rows then
      r.tag.text:SetText(ROW_NAME[rr])
      r.tag.text:SetTextColor(ROW_COLOR[rr][1], ROW_COLOR[rr][2], ROW_COLOR[rr][3])
      r.tag:Show()
    else
      r.tag:Hide()
    end
    r.icon:SetTexture(s.tex or 134400)
    r.label:SetText((s.name or s.label or k) .. (s.manual and " |cff8c8c8c(list only)|r" or ""))
    r.item = s.item
    if s.item then
      local h, m, t = held(s.item), mailHeld(s.item), d.target[s.item]
      r.held:SetText(tostring(h))
      if t and h >= t then r.held:SetTextColor(0.4, 1, 0.5)
      elseif t and h + m >= t then r.held:SetTextColor(1, 0.75, 0.25)
      elseif t then r.held:SetTextColor(1, 0.45, 0.4)
      else r.held:SetTextColor(0.7, 0.7, 0.7) end
      r.mail:SetText(tostring(m))
      if m > 0 then r.mail:SetTextColor(0.9, 0.9, 0.9) else r.mail:SetTextColor(0.45, 0.45, 0.45) end
      local need = t and (t - h - m)
      if need and need > 0 then r.buy:SetText(tostring(need)); r.buy:SetTextColor(1, 0.45, 0.4)
      elseif need then r.buy:SetText("-"); r.buy:SetTextColor(0.4, 1, 0.5)
      else r.buy:SetText("") end
      if not r.target:HasFocus() then r.target:SetText(t and tostring(t) or "") end
      r.held:Show(); r.mail:Show(); r.buy:Show(); r.target:Show()
    else
      r.held:Hide(); r.mail:Hide(); r.buy:Hide(); r.target:Hide()
    end
    if showing[k] then
      r:SetBackdropColor(0.05, 0.35, 0.28, 0.55); r.label:SetTextColor(0.6, 1, 0.85)
    else
      r:SetBackdropColor(0.12, 0.13, 0.16, 0.6); r.label:SetTextColor(0.75, 0.75, 0.75)
    end
    r:Show()
  end
  for i = #list + 1, #rows do rows[i]:Hide() end
  win.content:SetHeight(math.max(10, #list * ROW))
  for i, b in ipairs(win.tabs) do
    if i == (d.tab or 1) then b.text:SetTextColor(1, 1, 1); b:SetBackdropBorderColor(0.05, 0.82, 0.62, 1)
    else b.text:SetTextColor(0.6, 0.6, 0.6); b:SetBackdropBorderColor(0.28, 0.30, 0.35, 1) end
  end
  win.rowsBtn.text:SetText(d.rows and "Rows: on" or "Rows: off (one row)")
  win.emptyBtn.text:SetText(d.keepEmpty and "Empty rows: keep in place" or "Empty rows: close up")
  if d.rows then win.emptyBtn:Show() else win.emptyBtn:Hide() end
  win.note:SetText(win.shopNote or (#list .. " on this tab"))
  -- what's going on, in one line (Josh 2026-12-15: an empty window with no reason)
  local st
  if not (C_AddOns and C_AddOns.IsAddOnLoaded and C_AddOns.IsAddOnLoaded("EllesmereUIAuraBuffReminders")) then
    st = "|cffff5050EllesmereUI AuraBuff Reminders isn't loaded on this character.|r"
  elseif not BavvbBuffOrderPatched or (BavvbBuffOrderRowsPatched or 0) < 2 then
    st = "|cffff5050Patch missing or old: run the Apply EllesmereUI patch shortcut, then /reload.|r"
  elseif IsResting() or UnitIsDeadOrGhost("player") or (IsMounted() and IsFlying()) then
    st = "|cffffc040EllesmereUI shows no reminders here (rested area, dead or flying): leave it to see them.|r"
  elseif #d.order == 0 then
    st = "Patch active. Nothing seen yet: a reminder is listed once EllesmereUI shows it."
  else
    st = "|cff60e0b0Patch active|r (" .. calls .. " updates this session)."
  end
  win.status:SetText(st)
end

local function toggle()
  if not win then build(); win:Hide() end -- a new frame starts shown: hide it so the toggle below opens it
  if win:IsShown() then win:Hide() else win.shopNote = nil; win:Show(); refreshWindow(true) end
end

-- ---------- the launcher button (Josh, 2026-12-15) ----------
-- A small movable icon: click opens / closes the window, drag moves it (saved), right-click hides it
-- (/border button brings it back).
local launcher
local function placeLauncher()
  local pt = DB().button
  launcher:ClearAllPoints()
  if pt and pt.point then launcher:SetPoint(pt.point, UIParent, pt.point, pt.x, pt.y)
  else launcher:SetPoint("CENTER", UIParent, "CENTER", 0, -200) end
end
local function makeLauncher()
  local b = CreateFrame("Button", "BavvbBuffOrderLauncher", UIParent, "BackdropTemplate")
  b:SetSize(30, 30)
  b:SetFrameStrata("MEDIUM")
  b:SetBackdrop({ bgFile = "Interface\\Buttons\\WHITE8x8", edgeFile = "Interface\\Buttons\\WHITE8x8", edgeSize = 1 })
  b:SetBackdropColor(0.07, 0.08, 0.10, 0.9)
  b:SetBackdropBorderColor(0.05, 0.82, 0.62, 1)
  b.icon = b:CreateTexture(nil, "ARTWORK")
  b.icon:SetPoint("TOPLEFT", 2, -2); b.icon:SetPoint("BOTTOMRIGHT", -2, 2)
  b.icon:SetTexture(134821) -- a flask
  b.icon:SetTexCoord(0.08, 0.92, 0.08, 0.92)
  b:SetHighlightTexture("Interface\\Buttons\\WHITE8x8")
  b:GetHighlightTexture():SetVertexColor(1, 1, 1, 0.15)
  b:SetMovable(true); b:SetClampedToScreen(true)
  b:RegisterForClicks("LeftButtonUp", "RightButtonUp")
  b:RegisterForDrag("LeftButton")
  b:SetScript("OnDragStart", function(s) GameTooltip:Hide(); s:StartMoving() end)
  b:SetScript("OnDragStop", function(s)
    s:StopMovingOrSizing()
    local point, _, _, x, y = s:GetPoint(1)
    DB().button = { point = point, x = x, y = y }
    placeLauncher()
  end)
  b:SetScript("OnClick", function(_, btn)
    if btn == "RightButton" then
      DB().buttonHidden = true; b:Hide()
      print("|cff0cd29fBavvbBuffOrder|r: button hidden. /border button brings it back.")
    else toggle() end
  end)
  b:SetScript("OnEnter", function(s)
    GameTooltip:SetOwner(s, "ANCHOR_RIGHT")
    GameTooltip:SetText("Reminder order")
    GameTooltip:AddLine("Click: open / close. Drag: move. Right-click: hide (/border button shows it again).", 1, 1, 1, true)
    GameTooltip:Show()
  end)
  b:SetScript("OnLeave", function() GameTooltip:Hide() end)
  launcher = b
  placeLauncher()
  if DB().buttonHidden then b:Hide() else b:Show() end
end

SLASH_BAVVBBUFFORDER1 = "/border"
SLASH_BAVVBBUFFORDER2 = "/buforder"
SlashCmdList.BAVVBBUFFORDER = function(msg)
  msg = (msg or ""):lower():match("^%s*(.-)%s*$")
  if msg == "button" then
    local d = DB()
    d.buttonHidden = not d.buttonHidden
    if launcher then if d.buttonHidden then launcher:Hide() else launcher:Show() end end
    print("|cff0cd29fBavvbBuffOrder|r: button " .. (d.buttonHidden and "hidden." or "shown."))
  elseif msg == "button reset" then
    DB().button = nil; DB().buttonHidden = nil
    if launcher then placeLauncher(); launcher:Show() end
  else
    toggle()
  end
end

-- At login: a red line when EllesmereUI's reminders are loaded but the patch isn't in (an EllesmereUI update replaces
-- the file): run the "Apply EllesmereUI patch" shortcut, then /reload.
local ev = CreateFrame("Frame")
ev:RegisterEvent("PLAYER_LOGIN")
ev:RegisterEvent("BAG_UPDATE_DELAYED")
ev:RegisterEvent("MAIL_INBOX_UPDATE")
ev:RegisterEvent("MAIL_CLOSED")
ev:SetScript("OnEvent", function(_, event)
  if event == "BAG_UPDATE_DELAYED" then if win and win:IsShown() then refreshWindow() end; return end
  if event == "MAIL_INBOX_UPDATE" or event == "MAIL_CLOSED" then
    -- after BavvbScan and TSM have read the mailbox
    if win and win:IsShown() then C_Timer.After(0.5, function() refreshWindow() end) end
    return
  end
  DB()
  makeLauncher()
  local loaded = C_AddOns and C_AddOns.IsAddOnLoaded and C_AddOns.IsAddOnLoaded("EllesmereUIAuraBuffReminders")
  if loaded and (not BavvbBuffOrderPatched or (BavvbBuffOrderRowsPatched or 0) < 2) then
    print("|cffff3030BavvbBuffOrder: the EllesmereUI patch is missing (EllesmereUI was updated?). Your reminder order is not applied. Run the \"Apply EllesmereUI patch\" shortcut, then /reload.|r")
  end
  if _G._EABR_RequestRefresh then C_Timer.After(1, redraw) end
end)
