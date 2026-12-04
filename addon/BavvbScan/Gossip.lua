-- BavvbScan: skip an NPC's dialogue window to the option you chose (Josh, 2026-12-04). A checkbox on the dialogue
-- window, "Skip to this option next time": tick it and pick the option; from then on talking to that NPC picks that
-- option at once (you still click the NPC: one action per click). Hold Shift while talking to see the window again
-- (and untick). Not skipped when the NPC has a quest to offer or to hand in, or when the option isn't on the menu.
-- The list is account-wide: BavvbScanDB.gossip[npc ID] = { npc, option (name), id (gossipOptionID) }. /bsf gossip lists it.

local function say(msg) print("|cffffd100BavvbScan|r: " .. msg) end

local function list()
  BavvbScanDB = BavvbScanDB or {}
  BavvbScanDB.gossip = BavvbScanDB.gossip or {}
  return BavvbScanDB.gossip
end

-- The NPC's ID from its GUID ("Creature-0-server-instance-zone-ID-spawn"); nil for players and objects.
local function npcID()
  local g = UnitGUID and UnitGUID("npc")
  if not g then return nil end
  local kind, _, _, _, _, id = strsplit("-", g)
  if kind ~= "Creature" and kind ~= "Vehicle" then return nil end
  return tonumber(id)
end

-- The menu's options: { id (gossipOptionID or nil), name, index }.
local function options()
  local out = {}
  if C_GossipInfo and C_GossipInfo.GetOptions then
    local opts = C_GossipInfo.GetOptions() or {}
    table.sort(opts, function(a, b) return (a.orderIndex or 0) < (b.orderIndex or 0) end)
    for i, o in ipairs(opts) do out[#out + 1] = { id = o.gossipOptionID, name = o.name, index = i, order = o.orderIndex } end
  elseif GetGossipOptions then
    local t = { GetGossipOptions() }
    for i = 1, #t, 2 do out[#out + 1] = { name = t[i], index = (i + 1) / 2 } end
  end
  return out
end

local function choose(o)
  if o.id and C_GossipInfo and C_GossipInfo.SelectOption then C_GossipInfo.SelectOption(o.id)
  elseif SelectGossipOption then SelectGossipOption(o.index) end
end

-- A quest to pick up or hand in: show the window then, so nothing is missed.
local function questWaiting()
  if not C_GossipInfo then return false end
  if C_GossipInfo.GetNumAvailableQuests and (C_GossipInfo.GetNumAvailableQuests() or 0) > 0 then return true end
  if C_GossipInfo.GetActiveQuests then
    for _, q in ipairs(C_GossipInfo.GetActiveQuests() or {}) do if q.isComplete then return true end end
  end
  return false
end

local function find(opts, e)
  for _, o in ipairs(opts) do if e.id and o.id == e.id then return o end end
  for _, o in ipairs(opts) do if o.name == e.option then return o end end
end

local box, current, shown, lastGuid, lastT

local function remember(o)
  if not (box and box:GetChecked() and current and o) then return end
  local e = list()[current]
  if e and e.option == o.name then return end
  list()[current] = { npc = UnitName and UnitName("npc") or ("NPC " .. current), option = o.name, id = o.id }
  say((list()[current].npc) .. ": next time, straight to \"" .. (o.name or "?") .. "\" (hold Shift to see the window).")
end

local function make()
  if box or not GossipFrame then return end
  box = CreateFrame("CheckButton", nil, GossipFrame, "UICheckButtonTemplate")
  box:SetSize(24, 24)
  box:SetPoint("BOTTOMLEFT", GossipFrame, "BOTTOMLEFT", 8, 4)
  local label = box:CreateFontString(nil, "OVERLAY", "GameFontNormalSmall")
  label:SetPoint("LEFT", box, "RIGHT", 2, 0)
  label:SetText("Skip to this option next time")
  box:SetScript("OnClick", function(self)
    if not self:GetChecked() and current and list()[current] then
      say(list()[current].npc .. ": the window shows again.")
      list()[current] = nil
    end
  end)
  box:SetScript("OnEnter", function(self)
    GameTooltip:SetOwner(self, "ANCHOR_TOPLEFT")
    GameTooltip:AddLine("Skip this window")
    GameTooltip:AddLine("Tick, then choose the option. Next time you talk to this NPC, BavvbScan picks it for you.", 1, 1, 1, true)
    GameTooltip:AddLine("Hold Shift while talking to the NPC to see this window again.", 0.55, 0.55, 0.55, true)
    GameTooltip:Show()
  end)
  box:SetScript("OnLeave", function() GameTooltip:Hide() end)
end

-- The option picked in the window is the one remembered while the box is ticked. Blizzard's window picks by
-- position (SelectOptionByIndex, orderIndex) on newer clients and by ID on older ones (Josh's first try, 2026-12-04:
-- only the ID was watched and nothing was saved), so all three ways are watched.
if hooksecurefunc and C_GossipInfo then
  if C_GossipInfo.SelectOption then
    hooksecurefunc(C_GossipInfo, "SelectOption", function(optionID)
      for _, o in ipairs(shown or {}) do if o.id == optionID then remember(o) return end end
    end)
  end
  if C_GossipInfo.SelectOptionByIndex then
    hooksecurefunc(C_GossipInfo, "SelectOptionByIndex", function(orderIndex)
      for _, o in ipairs(shown or {}) do if o.order == orderIndex then remember(o) return end end
    end)
  end
end
if hooksecurefunc and SelectGossipOption then
  hooksecurefunc("SelectGossipOption", function(index) remember((shown or {})[index]) end)
end

local f = CreateFrame("Frame")
f:SetScript("OnEvent", function(_, event)
  if event == "GOSSIP_SHOW" then
    make()
    current, shown = npcID(), options()
    local e = current and list()[current]
    if box then box:SetChecked(e ~= nil) end
    if not e or (IsShiftKeyDown and IsShiftKeyDown()) or questWaiting() then return end
    -- once per conversation: an option that opens another page of the same NPC isn't picked again and again. The
    -- conversation ends when the window closes or the shop opens (a 3 s lock alone made every other quick re-talk
    -- show the window: Josh, 2026-12-04).
    local guid = UnitGUID and UnitGUID("npc")
    if lastGuid and guid == lastGuid and GetTime() - (lastT or 0) < 3 then return end
    local o = find(shown, e)
    if o then
      lastGuid, lastT = guid, GetTime()
      choose(o)
    end
  elseif event == "GOSSIP_CLOSED" then
    current, shown = nil, nil
    lastGuid = nil
  else -- MERCHANT_SHOW and the like: the option did its job
    lastGuid = nil
  end
end)
for _, e in ipairs({ "GOSSIP_SHOW", "GOSSIP_CLOSED", "MERCHANT_SHOW", "TRAINER_SHOW", "TAXIMAP_OPENED", "BANKFRAME_OPENED" }) do
  pcall(f.RegisterEvent, f, e)
end

-- /bsf gossip
function BavvbScanGossipList()
  local n = 0
  for id, e in pairs(list()) do
    n = n + 1
    say((e.npc or "?") .. " (" .. id .. "): \"" .. (e.option or "?") .. "\"")
  end
  if n == 0 then say("no NPCs skip their window. Tick \"Skip to this option next time\" on a dialogue window to add one.")
  else say(n .. " NPC" .. (n == 1 and "" or "s") .. "; hold Shift while talking to one to see its window and untick.") end
end
