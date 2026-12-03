-- BavvbScan mail stock: what each character's mailbox holds, per item ID, for the crafting window's shopping list
-- (held = bags + mailbox). The game only lists mail while the mailbox is open, so the counts are taken at each visit
-- (opening, and every change while it is open) and kept in BavvbScanDB.mailStock[GUID] = { at, items = {[id] = units},
-- partial = true when the inbox holds more mail than the client shows }. Only item IDs and counts: no senders.
-- Separate from Sales.lua on purpose (that file's mail matching is delicate and stays untouched).

local open = false

local function mailType()
  return Enum and Enum.PlayerInteractionType and Enum.PlayerInteractionType.MailInfo
end

local function itemID(i, a)
  local link = GetInboxItemLink and GetInboxItemLink(i, a)
  local id = link and tonumber(link:match("item:(%d+)"))
  if id then return id end
  local _, second = GetInboxItem(i, a)
  return type(second) == "number" and second or nil
end

local function snapshot()
  local guid = UnitGUID and UnitGUID("player")
  if not guid or not GetInboxNumItems then return end
  local shown, total = GetInboxNumItems()
  local items = {}
  for i = 1, shown or 0 do
    local _, _, _, _, _, _, _, hasItem = GetInboxHeaderInfo(i)
    if type(hasItem) == "number" and hasItem > 0 then
      for a = 1, (ATTACHMENTS_MAX_RECEIVE or 16) do
        local _, _, _, n = GetInboxItem(i, a)
        local id = n and n > 0 and itemID(i, a)
        if id then items[id] = (items[id] or 0) + n end
      end
    end
  end
  BavvbScanDB = BavvbScanDB or {}
  BavvbScanDB.mailStock = BavvbScanDB.mailStock or {}
  BavvbScanDB.mailStock[guid] = { at = time(), items = items, partial = (total or 0) > (shown or 0) or nil }
  if BavvbScanFavRefresh then BavvbScanFavRefresh() end
end

-- Units of an item in this character's mailbox at the last visit, and that visit's time.
function BavvbScanMailHeld(id)
  local guid = UnitGUID and UnitGUID("player")
  local m = guid and BavvbScanDB and BavvbScanDB.mailStock and BavvbScanDB.mailStock[guid]
  if not m then return 0, nil end
  return m.items[id] or 0, m.at, m.partial
end

local frame = CreateFrame("Frame")
frame:SetScript("OnEvent", function(_, event, arg)
  if event == "PLAYER_INTERACTION_MANAGER_FRAME_SHOW" then
    if arg == mailType() then open = true end
  elseif event == "PLAYER_INTERACTION_MANAGER_FRAME_HIDE" then
    if arg == mailType() then open = false end
  elseif event == "MAIL_SHOW" then
    open = true
  elseif event == "MAIL_CLOSED" then
    if not mailType() then open = false end
  elseif event == "MAIL_INBOX_UPDATE" then
    -- not after closing: the client may then report an empty inbox
    if open then snapshot() end
  end
end)
for _, e in ipairs({ "MAIL_SHOW", "MAIL_CLOSED", "MAIL_INBOX_UPDATE", "PLAYER_INTERACTION_MANAGER_FRAME_SHOW", "PLAYER_INTERACTION_MANAGER_FRAME_HIDE" }) do
  pcall(frame.RegisterEvent, frame, e) -- an event this client doesn't know is skipped
end
