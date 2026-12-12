-- BavvbScan craft sync (2.12, Josh 2026-12-11): his two accounts are logged in at the same time (crafts on one,
-- posts from the other), so each client whispers its crafts (paid and market cost) to the other at once, and BSCost
-- there counts them without a /reload or the PC's hourly SharedCrafts.lua. Information only: Blizzard's addon-message
-- whisper between his own characters (C_ChatInfo.SendAddonMessage), as TSM's account sync and DBM use; never acts in
-- the game.
-- How (agreed with Josh): no friends list (own characters can't be added), no guild (he changes guilds), nothing
-- hidden from chat (his choice): at login a client says hello to each partner; one that is offline makes the game
-- print "No player named ... is currently playing." once (left visible) and is taken as offline. A partner that logs
-- in later says hello itself. Hello carries "what I already have from you"; each side then sends the crafts the other
-- is missing (only those after the newest of the other account's crafts in SharedCrafts.lua, so a few messages). New
-- crafts go to an online partner as soon as their units made settle (Book.lua). Received crafts are kept in
-- BavvbScanDB.sync (60 days) and merged like SharedCrafts.lua's (Book.lua Core.mergeCrafts: the PC's file wins).
-- Characters: PARTNERS below, in the game's whisper form "Name-Surname" (on Forever the surname takes the realm's
-- place: UnitFullName gives "John", "Johnson"). Replies go to the name the game reports for the sender.
-- /bsf sync prints the state.

local PREFIX = "BavvbSync"
local PARTNERS = { "Simone-Sharpe", "John-Johnson" }
local KEEP_DAYS = 60
local SEND_GAP = 0.2 -- seconds between messages (5 a second, well under the game's limit)

local Core = {}
BavvbScanSyncCore = Core

function Core.norm(s) return (string.lower(tostring(s or "")):gsub("[%s%-]", "")) end

-- one craft <-> one message ("~" between fields; none of them can hold one)
function Core.encode(r)
  local function f(x)
    if x == nil then return "" end
    if type(x) == "number" and x == math.floor(x) then return string.format("%d", x) end -- 2, not 2.0
    return tostring(x)
  end
  return table.concat({ "C", f(r.g), f(r.i), f(r.t), f(r.p), f(r.m), f(r.pc), f(r.c), f(r.f) }, "~")
end

function Core.decode(msg)
  local parts = {}
  for x in string.gmatch(msg .. "~", "([^~]*)~") do parts[#parts + 1] = x end
  if parts[1] ~= "C" or #parts < 9 then return nil end
  local function n(x) return tonumber(x) end
  local r = { g = parts[2], i = parts[3], t = n(parts[4]), p = n(parts[5]), m = n(parts[6]), pc = n(parts[7]), c = n(parts[8]),
    f = parts[9] ~= "" and parts[9] or nil }
  if r.g == "" or r.i == "" or not r.t or not r.p or not (r.m and r.m > 0) then return nil end
  return r
end

-- A craft in this account's book as a shared record: cost = paid (2.11+), costNow = market; older records' cost is
-- the market figure.
function Core.fromBook(r)
  return { g = r.guid, i = r.id, t = r.t, p = r.product, m = r.made, pc = r.paid and r.cost or nil,
    c = r.paid and r.costNow or (not r.paid and r.cost) or nil, f = r.faction }
end

-- What this account already has from a partner: the newest craft received from it, else the newest craft of another
-- account in SharedCrafts.lua (anything older came with the file). `own` = this account's character GUIDs.
function Core.since(state, partner, shared, own)
  local t = (state and state.newest and state.newest[partner]) or 0
  for _, s in ipairs(shared or {}) do
    if not own[s.g] and (s.t or 0) > t then t = s.t end
  end
  return t
end

-- The crafts in `book` newer than `since`, oldest first, as shared records.
function Core.newer(book, since)
  local out = {}
  for _, r in ipairs(book or {}) do
    if r.kind == "craft" and (r.made or 0) > 0 and (r.t or 0) > since then out[#out + 1] = Core.fromBook(r) end
  end
  table.sort(out, function(a, b) return a.t < b.t end)
  return out
end

function Core.prune(state, now)
  local cut = now - KEEP_DAYS * 86400
  for k, r in pairs(state.crafts or {}) do if (r.t or 0) < cut then state.crafts[k] = nil end end
end

-- ---------- in game ----------

local function db()
  BavvbScanDB = BavvbScanDB or {}
  local s = BavvbScanDB.sync
  if type(s) ~= "table" or s.format ~= "bavvbsync" then
    s = { format = "bavvbsync", version = 1, crafts = {}, newest = {} }
    BavvbScanDB.sync = s
  end
  return s
end

-- received crafts as a list (for Core.mergeCrafts); rebuilt when one arrives
local list, listVersion = nil, nil
BavvbScanSyncVersion = 0
function BavvbScanSyncCrafts()
  if listVersion ~= BavvbScanSyncVersion then
    list = {}
    for _, r in pairs(db().crafts) do list[#list + 1] = r end
    listVersion = BavvbScanSyncVersion
  end
  return list
end

local function myName()
  local n, r
  if UnitFullName then n, r = UnitFullName("player") end
  n = n or (UnitName and UnitName("player")) or "?"
  if r and r ~= "" then return n .. "-" .. r end
  return n
end

local function partners()
  local me, out = Core.norm(myName()), {}
  for _, p in ipairs(PARTNERS) do if Core.norm(p) ~= me then out[#out + 1] = p end end
  return out, me
end

local function partnerOf(sender)
  local s = Core.norm(sender)
  for _, p in ipairs(PARTNERS) do if Core.norm(p) == s then return p end end
  return nil
end

local online = {} -- partner -> the name to whisper (as the game reported it)
local queue = {}
local sent, received = 0, 0
local lastIn, lastOut

local function now() return GetTime and GetTime() or 0 end

local function send(target, msg)
  if not (C_ChatInfo and C_ChatInfo.SendAddonMessage) then return end
  pcall(C_ChatInfo.SendAddonMessage, PREFIX, msg, "WHISPER", target)
  sent = sent + 1
  lastOut = time()
end

local pumping = false
local function pump()
  local q = table.remove(queue, 1)
  if not q then pumping = false; return end
  if online[q.partner] or q.hello then send(q.target, q.msg) end
  if C_Timer and C_Timer.After then C_Timer.After(SEND_GAP, pump) else pump() end
end
local function enqueue(partner, target, msg, hello)
  queue[#queue + 1] = { partner = partner, target = target, msg = msg, hello = hello }
  if not pumping then pumping = true; pump() end
end

local function ownGuids()
  local g = {}
  local book = BavvbScanDB and BavvbScanDB.book and BavvbScanDB.book.records
  for _, r in ipairs(book or {}) do if r.guid then g[r.guid] = true end end
  if UnitGUID then g[UnitGUID("player") or ""] = true end
  return g
end

local function sinceFor(partner)
  return Core.since(db(), partner, BavvbScanSharedCrafts and BavvbScanSharedCrafts.records, ownGuids())
end

local function hello(partner, target, kind)
  enqueue(partner, target, kind .. "~" .. math.floor(sinceFor(partner)), true)
end

-- the crafts the partner is missing (after `since`, what it said it has)
local function catchUp(partner, since)
  local book = BavvbScanDB and BavvbScanDB.book and BavvbScanDB.book.records
  for _, r in ipairs(Core.newer(book, since)) do enqueue(partner, online[partner], Core.encode(r)) end
end

-- Book.lua: a craft's units made have settled
function BavvbScanCraftSettled(rec)
  if not rec or rec.kind ~= "craft" or not ((rec.made or 0) > 0) then return end
  local msg = Core.encode(Core.fromBook(rec))
  for p, target in pairs(online) do enqueue(p, target, msg) end
end

local function onMessage(msg, sender)
  local p = partnerOf(sender)
  if not p then return end
  local kind, rest = string.match(msg, "^(%a)~?(.*)$")
  if kind == "H" or kind == "W" then
    online[p] = sender
    lastIn = time()
    if kind == "H" then hello(p, sender, "W") end
    catchUp(p, tonumber(rest) or 0)
  elseif kind == "B" then
    online[p] = nil
  elseif kind == "C" then
    online[p] = online[p] or sender
    local r = Core.decode(msg)
    if not r then return end
    local s = db()
    s.crafts[r.g .. "|" .. r.i] = r
    if r.t > (s.newest[p] or 0) then s.newest[p] = r.t end
    received = received + 1
    lastIn = time()
    BavvbScanSyncVersion = BavvbScanSyncVersion + 1
    if BavvbScanCostChanged then BavvbScanCostChanged() end
  end
end

-- the game's "No player named X is currently playing." after a whisper to a partner that isn't online (left in chat)
local function onSystem(text)
  local fmt = ERR_CHAT_PLAYER_NOT_FOUND_S
  if type(fmt) ~= "string" or type(text) ~= "string" then return end
  for _, p in ipairs(PARTNERS) do
    for _, name in ipairs({ p, online[p] }) do
      if name and text == string.format(fmt, name) then
        online[p] = nil
        for i = #queue, 1, -1 do if queue[i].partner == p then table.remove(queue, i) end end
      end
    end
  end
end

local f = CreateFrame("Frame")
f:SetScript("OnEvent", function(_, event, a, b, c, d)
  if event == "CHAT_MSG_ADDON" then
    if a == PREFIX and c == "WHISPER" then onMessage(b, d) end
  elseif event == "CHAT_MSG_SYSTEM" then
    onSystem(a)
  elseif event == "PLAYER_LOGIN" then
    if C_ChatInfo and C_ChatInfo.RegisterAddonMessagePrefix then pcall(C_ChatInfo.RegisterAddonMessagePrefix, PREFIX) end
    Core.prune(db(), time())
    local function greet()
      local list = partners()
      for _, p in ipairs(list) do hello(p, p, "H") end
    end
    if C_Timer and C_Timer.After then C_Timer.After(5, greet) else greet() end
  elseif event == "PLAYER_LOGOUT" then
    for p, target in pairs(online) do send(target, "B") end
  end
end)
for _, e in ipairs({ "CHAT_MSG_ADDON", "CHAT_MSG_SYSTEM", "PLAYER_LOGIN", "PLAYER_LOGOUT" }) do pcall(f.RegisterEvent, f, e) end

-- /bsf sync
function BavvbScanSyncStatus()
  local list = partners()
  local s = db()
  local n = 0
  for _ in pairs(s.crafts) do n = n + 1 end
  print("|cffffd100BavvbScan|r: craft sync with " .. (#list > 0 and table.concat(list, ", ") or "nobody (this character isn't in the list)") .. ".")
  for _, p in ipairs(list) do
    print("  " .. p .. ": " .. (online[p] and "|cff33ff33online|r" or "not online") .. (s.newest[p] and (", newest craft received " .. date("%m-%d %H:%M", s.newest[p])) or ""))
  end
  print("  " .. n .. " crafts kept from the other account; this session sent " .. sent .. " messages, received " .. received .. " crafts.")
end
