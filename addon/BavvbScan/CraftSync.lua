-- BavvbScan pool sync (2.12 crafts, 2.13 purchases and stock; Josh 2026-12-11): his two accounts are logged in at the
-- same time and he crafts and posts on either, so both clients work from one common pool: every craft (paid and market
-- cost), every purchase (AH buys from the mailbox log, vendor purchases) and each account's stock of the items in the
-- recipe file. Each client whispers its own to the other at once; BSCost, BSCostNow, the paid lots and /bsf's "(n)"
-- then count both accounts. Information only: Blizzard's addon-message whisper between his own characters
-- (C_ChatInfo.SendAddonMessage), as TSM's account sync and DBM use; never acts in the game.
-- How (agreed with Josh): no friends list (own characters can't be added), no guild (he changes guilds), not TSM's
-- account sync ("poorly implemented"), nothing hidden from chat: at login a client says hello to each partner; one
-- that is offline makes the game print "No player named ... is currently playing." (left visible) and is taken as
-- offline. A partner that logs in later says hello itself. Hello carries "what I already have from you"; each side
-- then sends the crafts and purchases the other is missing (after the newest of the other account's records the PC
-- files already hold, so a few messages) and its full stock. While both are online, stock changes go out a few seconds
-- after the bags, mail, bank or AH change; the final stock goes at logout. The other account's stock is kept (saved)
-- as last known while it is offline. Received records are kept in BavvbScanDB.sync (60 days) and merged like the PC's
-- files (the files win for the same record).
-- Characters: PARTNERS below, in the game's whisper form "Name-Surname" (on Forever the surname takes the realm's
-- place: UnitFullName gives "John", "Johnson"). Replies go to the name the game reports for the sender.
-- Messages: H~since (hello), W~since (reply), B (bye), C~guid~id~t~product~made~paid~market~faction (a craft),
-- P~guid~id~t~item~count~price~faction~kind (a purchase: b = AH, v = vendor), SF~t~id:n,... (full stock, first part),
-- S~t~id:n,... (more stock, or changes; n = 0 = none), T~id~n~k~t~cover~auto (a stock target, 2.19: n = 0 = removed;
-- k = m / c; 2.20: cover = crafts' worth on a crafted good, auto = 1 on a material whose target comes from the covers),
-- QF~t~id:n,... / Q~t~id:n,... (2.38, queue claims: what this account's Queue needs of each AH reagent, the whole set;
-- QF replaces the partner's set, Q adds to it; an empty QF = an empty queue), UF~t~id:n:since,... / U~t~... (2.38,
-- planned buys: what this queue still has to buy of each AH reagent and since when; same full-set rule).
-- Planned buys (2.38, Josh 2026-12-20: "have the second account skip any reagents that are spoken for"): when both
-- queues buy the same reagent, the one that started buying it first (its since; same second: the name first in
-- alphabetical order) prices at the cheapest listings; the other prices without that many of the cheapest units.
-- Queue claims (2.38, Josh 2026-12-20: both accounts crafting at once from one pool, one ran short): each account's
-- queue uses its own account's units first; the other account counts only what is left of them (stock - claim) as
-- available. Symmetric, so no race over who claimed first. A partner's claims are dropped at its bye or when it is
-- found offline, and at login (it sends them again with its hello).
-- Queued goods (2.45, Josh 2026-12-30: Restock must not queue what the other account already queued): GF~t~id:n,... /
-- G~t~... = the units this account's queue will make of each product; same full-set rule, dropped with the claims.
-- Sync on request (2.45, Josh: "force sync", the counts felt slow and inconsistent): RF~token~since = send everything
-- again (records, targets, claims, goods, a fresh full stock); RQ~token = only what Restock needs (the crafted goods
-- with a target, their reagents, the queue), counted now. The answer ends with D~token~n (n = items sent, checked
-- against what arrived) or X~token (TSM didn't answer). For a full sync the asking side sends its own list too and
-- ends it with K~token, answered by A~token: "Synced" means both directions arrived.
-- /bsf sync prints the state.

local PREFIX = "BavvbSync"
local PARTNERS = { "Simone-Sharpe", "John-Johnson" }
local KEEP_DAYS = 60
local SEND_GAP = 0.2   -- seconds between messages (5 a second; the game refuses some of a long run, see send)
local RETRY_GAP = 1.5  -- seconds before a refused message is tried again
local STOCK_WAIT = 3   -- seconds after a bag, mail, bank or AH change before the stock changes go out
local CHUNK = 220      -- characters of stock per message (the game allows 255)

local Core = {}
BavvbScanSyncCore = Core

function Core.norm(s) return (string.lower(tostring(s or "")):gsub("[%s%-]", "")) end

local function f(x)
  if x == nil then return "" end
  if type(x) == "number" and x == math.floor(x) then return string.format("%d", x) end -- 2, not 2.0
  return tostring(x)
end

local function split(msg)
  local parts = {}
  for x in string.gmatch(msg .. "~", "([^~]*)~") do parts[#parts + 1] = x end
  return parts
end

-- one craft <-> one message ("~" between fields; none of them can hold one)
function Core.encode(r)
  return table.concat({ "C", f(r.g), f(r.i), f(r.t), f(r.p), f(r.m), f(r.pc), f(r.c), f(r.f) }, "~")
end

function Core.decode(msg)
  local parts = split(msg)
  if parts[1] ~= "C" or #parts < 9 then return nil end
  local n = tonumber
  local r = { g = parts[2], i = parts[3], t = n(parts[4]), p = n(parts[5]), m = n(parts[6]), pc = n(parts[7]), c = n(parts[8]),
    f = parts[9] ~= "" and parts[9] or nil }
  if r.g == "" or r.i == "" or not r.t or not r.p or not (r.m and r.m > 0) then return nil end
  return r
end

-- one purchase <-> one message: { g, i, t, id (item), n (units), price (paid for them), f, k = "b" AH / "v" vendor }
function Core.encodePurchase(r)
  return table.concat({ "P", f(r.g), f(r.i), f(r.t), f(r.id), f(r.n), f(r.price), f(r.f), f(r.k), f(r.bt) }, "~") -- bt: 2.38
end

function Core.decodePurchase(msg)
  local parts = split(msg)
  if parts[1] ~= "P" or #parts < 9 then return nil end
  local n = tonumber
  local r = { g = parts[2], i = parts[3], t = n(parts[4]), id = n(parts[5]), n = n(parts[6]), price = n(parts[7]),
    f = parts[8] ~= "" and parts[8] or nil, k = parts[9], bt = n(parts[10] or "") }
  if r.g == "" or r.i == "" or not r.t or not r.id or not (r.n and r.n > 0) or not r.price or (r.k ~= "b" and r.k ~= "v") then return nil end
  return r
end

-- A craft in this account's book as a shared record: cost = paid (2.11+), costNow = market; older records' cost is
-- the market figure.
function Core.fromBook(r)
  return { g = r.guid, i = r.id, t = r.t, p = r.product, m = r.made, pc = r.paid and r.cost or nil,
    c = r.paid and r.costNow or (not r.paid and r.cost) or nil, f = r.faction }
end

-- A purchase in this account's records (book vendor / mailbox buy) as a shared record, or nil.
function Core.purchaseOf(r)
  if r.kind == "vendor" and r.itemID and (r.count or 0) > 0 and r.price then
    return { g = r.guid, i = r.id, t = r.t, id = r.itemID, n = r.count, price = r.price, f = r.faction, k = "v" }
  elseif r.kind == "buy" and r.status == "ok" and r.itemID and (r.count or 0) > 0 and r.price then
    return { g = r.guid, i = r.id, t = r.t, id = r.itemID, n = r.count, price = r.price, f = r.faction, k = "b", bt = r.bt }
  end
  return nil
end

-- What this account already has from a partner: the newest record received from it, the newest craft of another
-- account in SharedCrafts.lua, and the newest acquisition of another account's characters in PaidCosts.lua (anything
-- older came with the PC's files). `own` = this account's character GUIDs.
function Core.since(state, partner, shared, own, upTo)
  local t = (state and state.newest and state.newest[partner]) or 0
  for _, s in ipairs(shared or {}) do
    if not own[s.g] and (s.t or 0) > t then t = s.t end
  end
  for g, u in pairs(upTo or {}) do
    if not own[g] and u > t then t = u end
  end
  return t
end

-- The crafts and purchases in this account's records newer than `since`, oldest first, as messages.
function Core.newer(book, sales, since)
  local out = {}
  for _, r in ipairs(book or {}) do
    if (r.t or 0) > since then
      if r.kind == "craft" and (r.made or 0) > 0 then out[#out + 1] = { t = r.t, msg = Core.encode(Core.fromBook(r)) }
      else
        local p = Core.purchaseOf(r)
        if p then out[#out + 1] = { t = r.t, msg = Core.encodePurchase(p) } end
      end
    end
  end
  for _, r in ipairs(sales or {}) do
    if (r.t or 0) > since then
      local p = Core.purchaseOf(r)
      if p then out[#out + 1] = { t = r.t, msg = Core.encodePurchase(p) } end
    end
  end
  table.sort(out, function(a, b) return a.t < b.t end)
  local msgs = {}
  for i, x in ipairs(out) do msgs[i] = x.msg end
  return msgs
end

-- The items whose stock is shared: every reagent and product in the recipe file (Josh: "things in my recipe file").
function Core.recipeItems(fav)
  local set = {}
  for _, r in pairs((fav and fav.recipes) or {}) do
    if r.product then set[r.product] = true end
    for _, g in ipairs(r.reagents or {}) do set[g[1]] = true end
  end
  return set
end

-- Stock { id = n } -> message bodies of at most CHUNK characters ("id:n,id:n"), items in ID order.
function Core.stockChunks(items)
  local ids = {}
  for id in pairs(items) do ids[#ids + 1] = id end
  table.sort(ids)
  local out, cur = {}, ""
  for _, id in ipairs(ids) do
    local piece = id .. ":" .. f(items[id])
    if #cur + #piece + 1 > CHUNK and cur ~= "" then out[#out + 1] = cur; cur = "" end
    cur = cur == "" and piece or (cur .. "," .. piece)
  end
  if cur ~= "" then out[#out + 1] = cur end
  return out
end

function Core.parseStock(body)
  local out = {}
  for id, n in string.gmatch(body or "", "(%d+):([%d%.]+)") do out[tonumber(id)] = tonumber(n) end
  return out
end

-- Won mails still in a mailbox (2.24): { [id] = "units:each,..." } <-> message bodies "id=units:each,...;id=..."
-- of at most CHUNK characters.
function Core.pendingChunks(lots)
  local ids = {}
  for id in pairs(lots or {}) do ids[#ids + 1] = id end
  table.sort(ids)
  local out, cur = {}, ""
  for _, id in ipairs(ids) do
    local piece = id .. "=" .. lots[id]
    if #cur + #piece + 1 > CHUNK and cur ~= "" then out[#out + 1] = cur; cur = "" end
    cur = cur == "" and piece or (cur .. ";" .. piece)
  end
  if cur ~= "" then out[#out + 1] = cur end
  return out
end

function Core.parsePending(body)
  local out = {}
  for id, str in string.gmatch(body or "", "(%d+)=([^;]*)") do out[tonumber(id)] = str end
  return out
end

-- The items whose count differs between two stock tables (a missing item counts 0), as { id = new count }.
function Core.diff(old, new)
  local out = {}
  for id, n in pairs(new) do if (old[id] or 0) ~= n then out[id] = n end end
  for id, n in pairs(old) do if new[id] == nil and n ~= 0 then out[id] = 0 end end
  return out
end

-- one stock target <-> one message: { id, n (units, 0 = removed), k = "m" material / "c" crafted, t = when set,
-- cover (crafted), auto (material) }
function Core.encodeTarget(r)
  return table.concat({ "T", f(r.id), f(r.n), f(r.k), f(r.t), f(r.cover), r.auto and "1" or "" }, "~")
end

function Core.decodeTarget(msg)
  local parts = split(msg)
  if parts[1] ~= "T" or #parts < 5 then return nil end
  local n = tonumber
  local r = { id = n(parts[2]), n = n(parts[3]), k = parts[4], t = n(parts[5]), cover = n(parts[6] or ""), auto = parts[7] == "1" or nil }
  if not r.id or not r.n or r.n < 0 or not r.t or (r.k ~= "m" and r.k ~= "c") then return nil end
  return r
end

function Core.prune(state, now)
  local cut = now - KEEP_DAYS * 86400
  for k, r in pairs(state.crafts or {}) do if (r.t or 0) < cut then state.crafts[k] = nil end end
  for k, r in pairs(state.buys or {}) do if (r.t or 0) < cut then state.buys[k] = nil end end
end

-- ---------- in game ----------

local function db()
  BavvbScanDB = BavvbScanDB or {}
  local s = BavvbScanDB.sync
  if type(s) ~= "table" or s.format ~= "bavvbsync" then
    s = { format = "bavvbsync", version = 1, crafts = {}, newest = {} }
    BavvbScanDB.sync = s
  end
  s.buys = s.buys or {}
  s.stock = s.stock or {}
  s.pending = s.pending or {} -- partner -> faction -> { [id] = lots } (won mails in its mailboxes, last known)
  s.claims = s.claims or {} -- partner -> { [id] = units its queue needs } (2.38; only while it is online)
  s.buys2 = s.buys2 or {} -- partner -> { [id] = { n = units it plans to buy, since } } (2.38; only while it is online)
  s.goods = s.goods or {} -- partner -> { [product] = units its queue will make } (2.45; only while it is online)
  return s
end

-- Book.lua: the other account's won mails still in a mailbox, as lot strings for one item
function BavvbScanSyncPending(id, faction)
  local out = {}
  for _, byF in pairs(db().pending) do
    local str = byF[faction] and byF[faction][id]
    if str and str ~= "" then out[#out + 1] = str end
  end
  return out
end

-- received crafts as a list (for Core.mergeCrafts), and received crafts and purchases as book / mailbox records (for
-- Book.lua's lots); rebuilt when something arrives
BavvbScanSyncVersion = 0
local cache, cacheVersion = nil, nil
local function lists()
  if cacheVersion ~= BavvbScanSyncVersion then
    local s = db()
    local crafts, book, sales = {}, {}, {}
    for _, r in pairs(s.crafts) do
      crafts[#crafts + 1] = r
      book[#book + 1] = { kind = "craft", guid = r.g, id = r.i, t = r.t, product = r.p, made = r.m, cost = r.pc, paid = r.pc ~= nil, faction = r.f }
    end
    for _, r in pairs(s.buys) do
      if r.k == "v" then book[#book + 1] = { kind = "vendor", guid = r.g, id = r.i, t = r.t, itemID = r.id, count = r.n, price = r.price, faction = r.f }
      else sales[#sales + 1] = { kind = "buy", status = "ok", guid = r.g, id = r.i, t = r.t, itemID = r.id, count = r.n, price = r.price, faction = r.f } end
    end
    cache, cacheVersion = { crafts = crafts, book = book, sales = sales }, BavvbScanSyncVersion
  end
  return cache
end
function BavvbScanSyncCrafts() return lists().crafts end
function BavvbScanSyncRecords() local c = lists() return c.book, c.sales end

-- Stock targets (FavCore's stockLines; this account's copy, the starting list on first use). Set one with
-- BavvbScanTargetSet: the change goes to the other account at once, or at the next hello.
BavvbScanTargetsVersion = 0
function BavvbScanStockTargets()
  BavvbScanDB = BavvbScanDB or {}
  if type(BavvbScanDB.stockTargets) ~= "table" then
    BavvbScanDB.stockTargets = BavvbScanFavCore.stockSeed()
    BavvbScanDB.stockSeedVersion = BavvbScanFavCore.STOCK_SEED_VERSION
  end
  if (BavvbScanDB.stockSeedVersion or 1) < BavvbScanFavCore.STOCK_SEED_VERSION then -- 2.20: covers
    BavvbScanDB.stockSeedVersion = BavvbScanFavCore.upgradeTargets(BavvbScanDB.stockTargets, BavvbScanDB.stockSeedVersion)
  end
  return BavvbScanDB.stockTargets
end

-- 2.38: units of the other account's stock that its own queue needs (min of its claim and its stock): the pool less
-- these is what this account's queue may use
function BavvbScanPartnerReserved(id)
  local s, n = db(), 0
  for p, c in pairs(s.claims) do
    local want = c[id] or 0
    if want > 0 then
      local st = s.stock[p]
      n = n + math.min(want, (st and st.items and st.items[id]) or 0)
    end
  end
  return n
end

-- 2.38: units of an item's cheapest listings the other account's queue buys before this one (its planned buy, when it
-- started buying that item earlier than this queue did, or this queue buys none)
function BavvbScanPartnerBuysAhead(id)
  local s, n = db(), 0
  local mine = BavvbScanDB and BavvbScanDB.myBuys and BavvbScanDB.myBuys[id]
  local n1, r1
  if UnitFullName then n1, r1 = UnitFullName("player") end
  local me = Core.norm((n1 or "") .. (r1 or "")) -- this character, as Core.norm writes a partner's name
  for p, b in pairs(s.buys2) do
    local x = b[id]
    if x and (x.n or 0) > 0 then
      local first = not mine or (x.since or 0) < (mine.since or 0)
        or ((x.since or 0) == (mine.since or 0) and Core.norm(p) < me)
      if first then n = n + x.n end
    end
  end
  return n
end

-- 2.38 (Josh, 2026-12-20): AH units of an item both accounts bought after `since` (the time of the listings in use), on
-- this faction: they are gone from those listings. Purchase records are made at the mailbox; bt = when bought (from
-- the won mail's expiry), else the visit's time.
local boughtIndex, boughtKey = {}, nil -- item -> { { t, n, f } }: rebuilt when either account's records change
function BavvbScanBoughtSince(id, since, faction)
  if not since then return 0 end
  local recs = (BavvbScanDB and BavvbScanDB.sales and BavvbScanDB.sales.records) or {}
  local key = tostring(recs) .. "|" .. #recs .. "|" .. tostring(BavvbScanSyncVersion)
  if key ~= boughtKey then
    boughtIndex, boughtKey = {}, key
    local function add(itemID, count, t, fac)
      if itemID and (count or 0) > 0 then
        local l = boughtIndex[itemID]
        if not l then l = {}; boughtIndex[itemID] = l end
        l[#l + 1] = { t = t or 0, n = count, f = fac }
      end
    end
    for _, r in ipairs(recs) do
      if r.kind == "buy" and r.status == "ok" then add(r.itemID, r.count, r.bt or r.t, r.faction) end
    end
    for _, r in pairs(db().buys) do
      if r.k == "b" then add(r.id, r.n, r.bt or r.t, r.f) end
    end
  end
  local n = 0
  for _, x in ipairs(boughtIndex[id] or {}) do
    if x.t > since and (x.f == nil or faction == nil or x.f == faction) then n = n + x.n end
  end
  return n
end

-- 2.45: units of a product the other account's queue will make (0 while it is offline)
function BavvbScanPartnerQueued(id)
  local n = 0
  for _, g in pairs(db().goods) do n = n + (g[id] or 0) end
  return n
end

-- the other account's units of an item (last known while it is offline)
function BavvbScanPartnerStock(id)
  local n = 0
  for _, st in pairs(db().stock) do n = n + ((st.items and st.items[id]) or 0) end
  return n
end

local function myName()
  local n, r
  if UnitFullName then n, r = UnitFullName("player") end
  n = n or (UnitName and UnitName("player")) or "?"
  if r and r ~= "" then return n .. "-" .. r end
  return n
end

local function partners()
  -- a character not in PARTNERS (Xria-Forever, a scan or bank character) takes no part: it greets nobody (2.37; it
  -- used to greet both partners, and John-Johnson, on the same account, made "No player named ..." at every login)
  local me, out, listed = Core.norm(myName()), {}, false
  for _, p in ipairs(PARTNERS) do
    if Core.norm(p) == me then listed = true else out[#out + 1] = p end
  end
  return listed and out or {}
end

local function partnerOf(sender)
  local s = Core.norm(sender)
  for _, p in ipairs(PARTNERS) do if Core.norm(p) == s then return p end end
  return nil
end

local online = {} -- partner -> the name to whisper (as the game reported it)
local queue = {}
local sent, received = 0, 0

local refused = 0
-- false when the game refused the message for going out too fast (2.40: such messages were lost, and since the item
-- then counted as told, the other account kept the old number until the next login)
local function send(target, msg)
  if not (C_ChatInfo and C_ChatInfo.SendAddonMessage) then return true end
  local ok, res = pcall(C_ChatInfo.SendAddonMessage, PREFIX, msg, "WHISPER", target)
  local E = Enum and Enum.SendAddonMessageResult
  if ok and res ~= nil and (res == (E and E.AddonMessageThrottle or 3) or res == (E and E.ChannelThrottle or 8)) then
    refused = refused + 1
    return false
  end
  sent = sent + 1
  return true
end

local pumping = false
local function pump()
  local q = table.remove(queue, 1)
  if not q then pumping = false; return end
  local gap = SEND_GAP
  if (online[q.partner] or q.hello) and not send(q.target, q.msg) then
    table.insert(queue, 1, q) -- refused: the same message again, still in order
    gap = RETRY_GAP
  end
  if C_Timer and C_Timer.After then C_Timer.After(gap, pump) else pump() end
end
local function enqueue(partner, target, msg, hello)
  queue[#queue + 1] = { partner = partner, target = target, msg = msg, hello = hello }
  if not pumping then pumping = true; pump() end
end
local function toOnline(msg) for p, target in pairs(online) do enqueue(p, target, msg) end end

local function ownGuids()
  local g = {}
  local book = BavvbScanDB and BavvbScanDB.book and BavvbScanDB.book.records
  local sales = BavvbScanDB and BavvbScanDB.sales and BavvbScanDB.sales.records
  for _, r in ipairs(book or {}) do if r.guid then g[r.guid] = true end end
  for _, r in ipairs(sales or {}) do if r.guid then g[r.guid] = true end end
  if UnitGUID then g[UnitGUID("player") or ""] = true end
  return g
end

local function sinceFor(partner)
  return Core.since(db(), partner, BavvbScanSharedCrafts and BavvbScanSharedCrafts.records, ownGuids(),
    BavvbScanPaidCosts and BavvbScanPaidCosts.upTo)
end

local function hello(partner, target, kind)
  enqueue(partner, target, kind .. "~" .. math.floor(sinceFor(partner)), true)
end

-- ---------- stock ----------

local told = nil -- the stock the partners were last told (this account's: id -> units, none = 0)
local itemSet, itemSetOf = nil, nil -- the recipe file's items (~2,400), worked out once per recipe file
local itemSetTargets = nil
local function items()
  if itemSetOf ~= BavvbScanFavorites or itemSetTargets ~= BavvbScanTargetsVersion then
    itemSet, itemSetOf, itemSetTargets = Core.recipeItems(BavvbScanFavorites), BavvbScanFavorites, BavvbScanTargetsVersion
    for id in pairs(BavvbScanStockTargets()) do itemSet[id] = true end -- a stock item outside the recipe file is pooled too
  end
  return itemSet
end

-- TSM counts one item across the account's characters in about 1.3 ms (2026-12-12: a recount of all ~2,400 items
-- froze the game for 3 s after every bag change). So a change is found from what this character can see cheaply: its
-- bag (and, while open, bank) slots and its mailbox; TSM is then asked about those items only. A full recount (the
-- list sent on hello, and every 5 minutes for what the bags can't show: AH sales, other characters) is spread over a
-- few seconds, 5 items at a time (about 7 ms each).
local BATCH, BATCH_GAP, REFRESH = 5, 0.02, 300
local bankOpen = false
local seenSlots = nil -- id -> units in the slots read last time
local seenMail = {}   -- id -> true for items in the mailbox last time

local function slotCounts()
  local out = {}
  local modern = C_Container and C_Container.GetContainerNumSlots and C_Container.GetContainerItemInfo
  local function bag(b)
    local n = (modern and C_Container.GetContainerNumSlots(b)) or (GetContainerNumSlots and GetContainerNumSlots(b)) or 0
    for slot = 1, n do
      local id, count
      if modern then
        local info = C_Container.GetContainerItemInfo(b, slot)
        if info then id, count = info.itemID, info.stackCount end
      elseif GetContainerItemInfo then
        local _, c, _, _, _, _, _, _, _, i = GetContainerItemInfo(b, slot)
        id, count = i, c
      end
      if id then out[id] = (out[id] or 0) + (count or 1) end
    end
  end
  for b = 0, 4 do bag(b) end
  if bankOpen then
    bag(-1)
    for b = 5, 11 do bag(b) end
  end
  return out
end

local function mailItems()
  local out = {}
  local n = GetInboxNumItems and GetInboxNumItems() or 0
  for i = 1, n do
    for a = 1, 16 do
      local ok, _, id = pcall(GetInboxItem, i, a)
      if ok and id then out[id] = true end
    end
  end
  return out
end

-- This account's auctions (2.40): posting changes the bags at once, but TSM counts the auction only after its own look
-- at the owned list. Counted in between, a posted item read 0, and nothing looked again until the 5-minute refresh. So
-- a change in the owned list makes an item a candidate too, and items that move while the AH is open are counted
-- again RECHECK seconds later, twice.
local RECHECK, RECHECKS = 10, 2
local ahOpen, ownedDirty = false, false
local seenOwned = {}  -- id -> units listed at the last look
local recheck = {}    -- id -> looks left
local rechecking = false

local function ownedItems()
  local A = C_AuctionHouse
  if not (A and A.GetNumOwnedAuctions and A.GetOwnedAuctionInfo) then return nil end
  local ok, n = pcall(A.GetNumOwnedAuctions)
  if not ok then return nil end
  local out = {}
  for i = 1, n or 0 do
    local ok2, a = pcall(A.GetOwnedAuctionInfo, i)
    local id = ok2 and type(a) == "table" and a.status ~= 1 and a.itemKey and a.itemKey.itemID -- status 1 = sold
    if id then out[id] = (out[id] or 0) + (a.quantity or 1) end
  end
  return out
end

-- the items whose count may have changed since the last look
local function candidates()
  local set = items()
  local out = {}
  local now = slotCounts()
  if seenSlots then
    for id, n in pairs(now) do if set[id] and seenSlots[id] ~= n then out[id] = true end end
    for id in pairs(seenSlots) do if set[id] and now[id] == nil then out[id] = true end end
  end
  seenSlots = now
  if ownedDirty then
    ownedDirty = false
    local owned = ownedItems()
    if owned then
      for id in pairs(Core.diff(seenOwned, owned)) do if set[id] then out[id] = true; recheck[id] = RECHECKS end end
      seenOwned = owned
    end
  end
  if ahOpen then for id in pairs(out) do recheck[id] = RECHECKS end end
  local mail = mailItems()
  for id in pairs(mail) do if set[id] then out[id] = true end end
  for id in pairs(seenMail) do if set[id] then out[id] = true end end
  seenMail = mail
  return out
end

-- this account's units of an item, or nil when TSM doesn't answer (then nothing is sent for it)
local function countOf(id)
  if not BavvbScanOwnHeld then return nil end
  return BavvbScanOwnHeld(id)
end

local lastStockOut, lastStockItems = nil, 0
local function sendChanges(d)
  if next(d) == nil then return end
  local n = 0
  for _ in pairs(d) do n = n + 1 end
  for _, c in ipairs(Core.stockChunks(d)) do toOnline("S~" .. time() .. "~" .. c) end
  lastStockOut, lastStockItems = time(), n
end

-- the items that changed since the last look, counted afresh; changes against what the partners were told go out
local during = nil -- item -> units counted while a full recount runs (2.45, see recount)
local function countAndSend(ids)
  local d = {}
  for id in pairs(ids) do
    local n = countOf(id)
    if n ~= nil and during then during[id] = n end
    if n ~= nil and (told[id] or 0) ~= n then d[id] = n; told[id] = n > 0 and n or nil end
  end
  sendChanges(d)
end
local function recheckSoon()
  if rechecking or next(recheck) == nil or not (C_Timer and C_Timer.After) then return end
  rechecking = true
  C_Timer.After(RECHECK, function()
    rechecking = false
    local ids = {}
    for id, left in pairs(recheck) do ids[id] = left end
    for id, left in pairs(ids) do recheck[id] = left > 1 and left - 1 or nil end
    if told ~= nil and next(online) ~= nil then countAndSend(ids) end
    recheckSoon()
  end)
end
local function checkChanges()
  if told == nil then return end
  countAndSend(candidates())
  recheckSoon()
end

-- counts a list of items a few at a time; done(counts, failed): counts[id] = units (0 = none), failed = TSM didn't
-- answer for one. In a slow window (the client in the background draws few frames) each step takes more items, so the
-- count doesn't drag on (2.45).
local function batchSize()
  local fps = GetFramerate and GetFramerate() or 60
  if not fps or fps >= 40 then return BATCH end
  return math.min(25, math.ceil(BATCH * 60 / math.max(fps, 1)))
end
local function countList(ids, done)
  local counts, i, failed = {}, 1, false
  local function step()
    local last = math.min(#ids, i + batchSize() - 1)
    for k = i, last do
      local n = countOf(ids[k])
      if n == nil then failed = true else counts[ids[k]] = n end
    end
    i = last + 1
    if i <= #ids then
      if C_Timer and C_Timer.After then C_Timer.After(BATCH_GAP, step) else step() end
      return
    end
    done(counts, failed)
  end
  step()
end

-- the whole list; done(counts) when finished (items held only), fail() when TSM didn't answer
local recounting = false
local fullFor, fullWanted = nil, nil -- the partner a running full list is for; one asked for during another count (2.40)
local function recount(done, fail)
  if recounting then return end
  recounting = true
  during = {}
  local ids = {}
  for id in pairs(items()) do ids[#ids + 1] = id end
  countList(ids, function(all, failed)
    -- an item that changed while the count ran was counted again and sent: that newer number stands (2.45: the count's
    -- older one used to go out over it and stay until the next count, 5 minutes later)
    for id, n in pairs(during) do all[id] = n end
    during = nil
    local counts = {}
    for id, n in pairs(all) do if n > 0 then counts[id] = n end end
    recounting = false
    if not failed then done(counts) -- TSM didn't answer: no full list this time (the next one, or the 5-minute refresh, sends it)
    elseif fail then fail() end
    fullFor = nil
    local w = fullWanted
    fullWanted = nil
    if w then w() end
  end)
end

-- after hello: the full list to that partner (counted afresh; it becomes what the partners were told)
local fullSent, fullFailed -- 2.45, below: a full list went out / couldn't be counted
local sendFull
sendFull = function(partner, target)
  if recounting then
    -- a hello during the 5-minute count used to get no full list at all
    if fullFor ~= partner then fullWanted = function() sendFull(partner, target) end end
    return
  end
  fullFor = partner
  -- the bags and mailbox as the count starts: what changes while it runs (a craft, looting) is checked again at the end
  -- (2026-12-12: a Fire Oil crafted during the first count was never sent)
  candidates()
  recount(function(counts)
    local chunks = Core.stockChunks(counts)
    if #chunks == 0 then chunks = { "" } end
    for i, c in ipairs(chunks) do enqueue(partner, target, (i == 1 and "SF~" or "S~") .. time() .. "~" .. c) end
    local n = 0
    for _ in pairs(counts) do n = n + 1 end
    fullSent(partner, target, n)
    if told then sendChanges(Core.diff(told, counts)) end -- other partners hear what changed
    told = counts
    checkChanges()
  end, function() fullFailed(partner, target) end)
end

-- every 5 minutes while a partner is online: what the bags can't show
local function refresh()
  if told == nil or next(online) == nil then return end
  recount(function(counts)
    sendChanges(Core.diff(told, counts))
    told = counts
  end)
end

local stockPending = false
local function stockChanged()
  if stockPending or next(online) == nil or told == nil then return end
  stockPending = true
  local function go()
    stockPending = false
    checkChanges()
  end
  if C_Timer and C_Timer.After then C_Timer.After(STOCK_WAIT, go) else go() end
end

-- this account's won mails still in a mailbox (Sales.lua, every character), per faction
local function ownPending()
  local by = { Alliance = {}, Horde = {} }
  for _, w in pairs((BavvbScanDB and BavvbScanDB.wonPending) or {}) do
    if w.f and w.lots then
      by[w.f] = by[w.f] or {}
      for id, str in pairs(w.lots) do by[w.f][id] = by[w.f][id] and (by[w.f][id] .. "," .. str) or str end
    end
  end
  return by
end
-- the whole list per faction ("MF" replaces what the partner had, "M" adds); partner nil = every partner online
local function sendPending(partner, target)
  for fac, lots in pairs(ownPending()) do
    local chunks = Core.pendingChunks(lots)
    if #chunks == 0 then chunks = { "" } end
    for i, c in ipairs(chunks) do
      local msg = (i == 1 and "MF~" or "M~") .. time() .. "~" .. fac .. "~" .. c
      if partner then enqueue(partner, target, msg) else toOnline(msg) end
    end
  end
end
-- Sales.lua: this character's won mails changed (a mailbox visit)
function BavvbScanPendingChanged() sendPending() end

-- 2.38 queue claims: this account's queue needs (Model.lua's shopping, each time it is worked out), the whole set to a
-- partner (partner nil = every partner online)
local function claimsKey(c)
  local ids = {}
  for id, n in pairs(c or {}) do if n > 0 then ids[#ids + 1] = id .. ":" .. f(n) end end
  table.sort(ids)
  return table.concat(ids, ",")
end
local function sendClaims(partner, target)
  local mine = BavvbScanDB and BavvbScanDB.myClaims or {}
  local chunks = Core.stockChunks(mine)
  if #chunks == 0 then chunks = { "" } end
  for i, c in ipairs(chunks) do
    local msg = (i == 1 and "QF~" or "Q~") .. time() .. "~" .. c
    if partner then enqueue(partner, target, msg) else toOnline(msg) end
  end
end
-- planned buys: the whole set ("id:n:since")
local function sendBuys(partner, target)
  local set = {}
  for id, b in pairs((BavvbScanDB and BavvbScanDB.myBuys) or {}) do set[id] = f(b.n) .. ":" .. f(b.since) end
  local chunks = Core.stockChunks(set)
  if #chunks == 0 then chunks = { "" } end
  for i, c in ipairs(chunks) do
    local msg = (i == 1 and "UF~" or "U~") .. time() .. "~" .. c
    if partner then enqueue(partner, target, msg) else toOnline(msg) end
  end
end
local buysPending = false
function BavvbScanQueueBuys(buy)
  BavvbScanDB = BavvbScanDB or {}
  local old, new, same = BavvbScanDB.myBuys or {}, {}, true
  for id, n in pairs(buy or {}) do
    n = math.ceil(n)
    if n > 0 then
      new[id] = { n = n, since = (old[id] and old[id].since) or time() } -- since: when this queue started buying it
      if not old[id] or old[id].n ~= n then same = false end
    end
  end
  for id in pairs(old) do if not new[id] then same = false end end
  if same then return end
  BavvbScanDB.myBuys = new
  BavvbScanSyncVersion = BavvbScanSyncVersion + 1 -- which queue is first may have changed: walks are worked out again
  if buysPending or next(online) == nil then return end
  buysPending = true
  local function go() buysPending = false; sendBuys() end
  if C_Timer and C_Timer.After then C_Timer.After(STOCK_WAIT, go) else go() end
end

-- 2.45 queued goods: what this account's queue will make (Model.lua), the whole set
local function sendGoods(partner, target)
  local ok, goods = pcall(function() return BavvbScanQueuedGoods and BavvbScanQueuedGoods() end)
  local chunks = Core.stockChunks(ok and goods or {})
  if #chunks == 0 then chunks = { "" } end
  for i, c in ipairs(chunks) do
    local msg = (i == 1 and "GF~" or "G~") .. time() .. "~" .. c
    if partner then enqueue(partner, target, msg) else toOnline(msg) end
  end
end
local goodsKey, goodsPending = "", false
-- Model.lua, each time the queue is worked out: sent when it changed
function BavvbScanQueueGoods(goods)
  local key = claimsKey(goods)
  if key == goodsKey then return end
  goodsKey = key
  if goodsPending or next(online) == nil then return end
  goodsPending = true
  local function go() goodsPending = false; sendGoods() end
  if C_Timer and C_Timer.After then C_Timer.After(STOCK_WAIT, go) else go() end
end

local claimsPending = false
function BavvbScanQueueClaims(need)
  BavvbScanDB = BavvbScanDB or {}
  local c = {}
  for id, n in pairs(need or {}) do if n > 0 then c[id] = math.ceil(n) end end
  if claimsKey(c) == claimsKey(BavvbScanDB.myClaims) then return end
  BavvbScanDB.myClaims = c -- kept: after a /reload the hello carries the queue's claims at once
  if claimsPending or next(online) == nil then return end
  claimsPending = true
  local function go() claimsPending = false; sendClaims() end
  if C_Timer and C_Timer.After then C_Timer.After(STOCK_WAIT, go) else go() end
end

local function changed()
  BavvbScanSyncVersion = BavvbScanSyncVersion + 1
  if BavvbScanCostChanged then BavvbScanCostChanged() end
  if BavvbScanStockRedraw then BavvbScanStockRedraw() end
end

-- ---------- records ----------

-- what the partner is missing (after `since`, what it said it has), then this account's full stock
local function catchUp(partner, since)
  local book = BavvbScanDB and BavvbScanDB.book and BavvbScanDB.book.records
  local sales = BavvbScanDB and BavvbScanDB.sales and BavvbScanDB.sales.records
  for _, msg in ipairs(Core.newer(book, sales, since)) do enqueue(partner, online[partner], msg) end
  -- every stock target edited in game (the starting list is the same on both): the newer one wins on the other side
  for id, e in pairs(BavvbScanStockTargets()) do
    if (e.t or 0) > 1 then enqueue(partner, online[partner], Core.encodeTarget({ id = id, n = e.n, k = e.k, t = e.t, cover = e.cover, auto = e.auto })) end
  end
  sendPending(partner, online[partner])
  sendClaims(partner, online[partner])
  sendBuys(partner, online[partner])
  sendGoods(partner, online[partner])
  sendFull(partner, online[partner])
end

-- ---------- sync on request (2.45) ----------

local QUIET = 10       -- seconds without a word from the other account before giving up
local QUIET_COUNT = 60 -- the same once a full sync has been answered (it is counting ~2,400 items meanwhile)
local run = nil        -- { token, kind = "full"/"quick", left = { [partner] = { D, K } }, heard, answered, got, done = { fn } }
local lastSync = nil   -- the last full sync: { t, ok, why }
local askedBy = {}     -- partner -> the token of the full list it asked for
local tokens = 0

local function clockNow() return GetTime and GetTime() or time() end
local function finish(ok, why)
  local r = run
  if not r then return end
  run = nil
  if r.ticker and r.ticker.Cancel then r.ticker:Cancel() end
  if r.kind == "full" then lastSync = { t = time(), ok = ok, why = why } end
  for _, fn in ipairs(r.done) do fn(ok, why) end
end
local function finishIfDone()
  if not run then return end
  for _, l in pairs(run.left) do if next(l) ~= nil then return end end
  finish(true)
end
local function lostPartner(p) if run and run.left[p] then finish(false, "offline") end end

local function start(kind, done)
  if run then -- one at a time: this one's answer serves both (a full sync covers a quick one)
    if kind == "quick" then run.done[#run.done + 1] = done end
    return
  end
  local list = partners()
  if #list == 0 then done(false, "nosync"); return end
  if kind == "quick" then
    for _, p in ipairs(list) do if not online[p] then done(false, "offline"); return end end
  end
  tokens = tokens + 1
  local token = string.format("%d", (time() % 1000000) * 100 + tokens % 100)
  local r = { token = token, kind = kind, left = {}, heard = clockNow(), got = {}, done = { done } }
  run = r
  for _, p in ipairs(list) do r.left[p] = { D = true, K = kind == "full" or nil } end
  if C_Timer and C_Timer.NewTicker then
    r.ticker = C_Timer.NewTicker(1, function()
      if run == r and clockNow() - r.heard > (r.answered and QUIET_COUNT or QUIET) then finish(false, "silent") end
    end)
  end
  for _, p in ipairs(list) do
    if kind == "full" then enqueue(p, online[p] or p, "RF~" .. token .. "~" .. math.floor(sinceFor(p)), true)
    else enqueue(p, online[p], "RQ~" .. token) end
  end
end
-- done(ok, why): why = offline / silent / tsm / lost / nosync (BavvbScanSyncWhy)
function BavvbScanSyncNow(done) start("full", done) end
function BavvbScanQuickSync(done) start("quick", done) end
function BavvbScanSyncWhy(why)
  return ({ offline = "The other account isn't online on John or Simone", silent = "The other account didn't answer (a /reload there may help)",
    tsm = "TSM didn't answer, so the stock couldn't be counted", lost = "Part of the other account's list got lost on the way",
    nosync = "This character isn't part of the sync" })[why] or "The sync failed"
end
-- { running = kind or nil, last = the last full sync, stockAt = when the other account's counts last arrived }
function BavvbScanSyncState()
  local at
  for _, st in pairs(db().stock) do
    local t = math.max(st.t or 0, st.ok or 0)
    if t > 0 and (at == nil or t > at) then at = t end
  end
  return { running = run and run.kind or nil, last = lastSync, stockAt = at }
end

fullSent = function(p, target, n)
  if askedBy[p] then enqueue(p, target, "D~" .. askedBy[p] .. "~" .. n); askedBy[p] = nil end
  if run and run.kind == "full" and run.left[p] and run.left[p].K then enqueue(p, target, "K~" .. run.token) end
end
fullFailed = function(p, target)
  if askedBy[p] then enqueue(p, target, "X~" .. askedBy[p]); askedBy[p] = nil end
  if run and run.kind == "full" and run.left[p] then finish(false, "tsm") end
end

-- RQ: the items Restock works with, counted now (zeros too: a stale number on the other side must go), and the queue
local function quickReply(p, token)
  if BavvbScanQueueRefresh then pcall(BavvbScanQueueRefresh) end
  local ids = {}
  local ok, set = pcall(function() return BavvbScanRestockItems and BavvbScanRestockItems() end)
  for id in pairs(ok and set or {}) do ids[#ids + 1] = id end
  countList(ids, function(counts, failed)
    local target = online[p]
    if not target then return end
    if failed then enqueue(p, target, "X~" .. token); return end
    for id, n in pairs(counts) do
      if told then told[id] = n > 0 and n or nil end
      if during then during[id] = n end
    end
    for _, c in ipairs(Core.stockChunks(counts)) do toOnline("S~" .. time() .. "~" .. c) end
    sendClaims(p, target)
    sendBuys(p, target)
    sendGoods(p, target)
    enqueue(p, target, "D~" .. token .. "~" .. #ids)
  end)
end

-- the answers to this client's request, and the other client's own requests; true when the message was one of these
local function onSyncMessage(p, sender, kind, rest)
  local token, n = string.match(rest or "", "^(%d+)~?(%d*)$")
  local mine = run and token == run.token and run.left[p]
  if kind == "RF" then
    online[p] = sender
    askedBy[p] = token
    hello(p, sender, "W")
    catchUp(p, tonumber(n) or 0)
  elseif kind == "RQ" then
    online[p] = sender
    if token then quickReply(p, token) end
  elseif kind == "K" then
    if token then enqueue(p, online[p] or sender, "A~" .. token) end
  elseif kind == "A" then
    if mine then mine.K = nil; finishIfDone() end
  elseif kind == "X" then
    if mine then finish(false, "tsm") end
  elseif kind == "D" then
    if mine then
      local st = db().stock[p]
      local have = 0
      for _ in pairs(run.got) do have = have + 1 end -- what arrived for this request, not what was already known
      if have < (tonumber(n) or 0) or (run.kind == "full" and not run.fullSeen) then finish(false, "lost"); return true end
      if st then st.ok = time() end
      mine.D = nil
      finishIfDone()
    end
  else return false end
  return true
end

-- Crafting.lua / BSF: a stock target set in game (n = 0 removes it; kept as 0 so the removal reaches the other account);
-- cover = crafts' worth on a crafted good, auto = true on a material taking its target from the covers
function BavvbScanTargetSet(id, n, k, cover, auto)
  local r = { id = id, n = math.max(0, math.floor(n or 0)), k = k, t = time(), cover = cover, auto = auto or nil }
  local targets = BavvbScanStockTargets()
  local cur = targets[id]
  if cur and (cur.t or 0) >= r.t then r.t = cur.t + 1 end -- two edits in one second: the later still wins
  if not BavvbScanFavCore.mergeTarget(targets, r) then return end
  BavvbScanTargetsVersion = BavvbScanTargetsVersion + 1
  toOnline(Core.encodeTarget(r))
end

-- Book.lua: a craft's units made have settled
function BavvbScanCraftSettled(rec)
  if not rec or rec.kind ~= "craft" or not ((rec.made or 0) > 0) then return end
  toOnline(Core.encode(Core.fromBook(rec)))
end

-- Book.lua (vendor purchase) and Sales.lua (AH buys collected at the mailbox): new purchase records
function BavvbScanPurchasesRecorded(recs)
  for _, r in ipairs(recs or {}) do
    local p = Core.purchaseOf(r)
    if p then toOnline(Core.encodePurchase(p)) end
  end
end

local function onMessage(msg, sender)
  local p = partnerOf(sender)
  if not p then return end
  local kind, rest = string.match(msg, "^(%a+)~?(.*)$")
  local s = db()
  if run and run.left[p] then
    run.heard = clockNow()
    if kind == "W" then run.answered = true end
  end
  if onSyncMessage(p, sender, kind, rest) then return end
  if kind == "H" or kind == "W" then
    online[p] = sender
    if kind == "H" then hello(p, sender, "W") end
    catchUp(p, tonumber(rest) or 0)
  elseif kind == "B" then
    online[p] = nil
    if s.claims[p] or s.buys2[p] or s.goods[p] then s.claims[p] = nil; s.buys2[p] = nil; s.goods[p] = nil; changed() end
    lostPartner(p)
  elseif kind == "UF" or kind == "U" then
    local _, body = string.match(rest, "^(%d*)~?(.*)$")
    if kind == "UF" or not s.buys2[p] then s.buys2[p] = {} end
    for id, n, since in string.gmatch(body or "", "(%d+):(%d+):(%d+)") do
      id, n = tonumber(id), tonumber(n)
      s.buys2[p][id] = n > 0 and { n = n, since = tonumber(since) } or nil
    end
    changed()
  elseif kind == "GF" or kind == "G" then
    local _, body = string.match(rest, "^(%d*)~?(.*)$")
    if kind == "GF" or not s.goods[p] then s.goods[p] = {} end
    for id, n in pairs(Core.parseStock(body)) do s.goods[p][id] = n > 0 and n or nil end
    changed()
  elseif kind == "QF" or kind == "Q" then
    local _, body = string.match(rest, "^(%d*)~?(.*)$")
    if kind == "QF" or not s.claims[p] then s.claims[p] = {} end
    for id, n in pairs(Core.parseStock(body)) do s.claims[p][id] = n > 0 and n or nil end
    changed()
  elseif kind == "C" or kind == "P" then
    online[p] = online[p] or sender
    local r = kind == "C" and Core.decode(msg) or Core.decodePurchase(msg)
    if not r then return end
    if kind == "C" then s.crafts[r.g .. "|" .. r.i] = r else s.buys[r.g .. "|" .. r.i] = r end
    if r.t > (s.newest[p] or 0) then s.newest[p] = r.t end
    received = received + 1
    changed()
  elseif kind == "T" then
    local r = Core.decodeTarget(msg)
    if r and BavvbScanFavCore.mergeTarget(BavvbScanStockTargets(), r) then
      BavvbScanTargetsVersion = BavvbScanTargetsVersion + 1
      if BavvbScanFavRefresh then BavvbScanFavRefresh() end
    end
  elseif kind == "MF" or kind == "M" then
    -- won mails in the partner's mailboxes (doesn't mark it online, like stock)
    local _, fac, body = string.match(rest, "^(%d*)~([^~]*)~?(.*)$")
    if not fac or fac == "" then return end
    local byF = s.pending[p] or {}
    s.pending[p] = byF
    if kind == "MF" or not byF[fac] then byF[fac] = {} end
    for id, str in pairs(Core.parsePending(body)) do byF[fac][id] = str end
    changed()
  elseif kind == "SF" or kind == "S" then
    -- stock doesn't mark the sender online: its final counts follow its bye at logout
    local t, body = string.match(rest, "^(%d*)~?(.*)$")
    local st = s.stock[p]
    if kind == "SF" or not st then st = { items = {} }; s.stock[p] = st end
    if kind == "SF" and run then run.got, run.fullSeen = {}, true end
    for id, n in pairs(Core.parseStock(body)) do
      st.items[id] = n > 0 and n or nil
      if run then run.got[id] = true end
    end
    st.t = tonumber(t) or time()
    changed()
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
        local sy = BavvbScanDB and BavvbScanDB.sync
        if sy and ((sy.claims and sy.claims[p]) or (sy.buys2 and sy.buys2[p]) or (sy.goods and sy.goods[p])) then
          if sy.claims then sy.claims[p] = nil end
          if sy.buys2 then sy.buys2[p] = nil end
          if sy.goods then sy.goods[p] = nil end
          changed()
        end
        for i = #queue, 1, -1 do if queue[i].partner == p then table.remove(queue, i) end end
        lostPartner(p)
      end
    end
  end
end

local STOCK_EVENTS = { BAG_UPDATE_DELAYED = true, MAIL_INBOX_UPDATE = true, MAIL_CLOSED = true, BANKFRAME_CLOSED = true,
  PLAYERBANKSLOTS_CHANGED = true, OWNED_AUCTIONS_UPDATED = true, AUCTION_HOUSE_AUCTION_CREATED = true }

-- the bye: at most once per logout
local byeSent = false
local function sayBye()
  if byeSent then return end
  byeSent = true
  for _, target in pairs(online) do send(target, "B") end
end
-- sent when Logout or Exit is pressed (also /logout, /quit, /camp), while the character is still connected
if hooksecurefunc then
  for _, name in ipairs({ "Logout", "Quit", "ForceLogout", "ForceQuit" }) do
    if type(_G[name]) == "function" then pcall(hooksecurefunc, name, function() pcall(sayBye) end) end
  end
end

local frame = CreateFrame("Frame")
frame:SetScript("OnEvent", function(_, event, a, b, c, d)
  if event == "CHAT_MSG_ADDON" then
    if a == PREFIX and c == "WHISPER" then onMessage(b, d) end
  elseif event == "CHAT_MSG_SYSTEM" then
    onSystem(a)
    stockChanged() -- "a buyer has been found": TSM takes the auction off
  elseif STOCK_EVENTS[event] then
    if event == "BANKFRAME_CLOSED" then bankOpen = false end
    if event == "OWNED_AUCTIONS_UPDATED" then ownedDirty = true end
    stockChanged()
  elseif event == "AUCTION_HOUSE_SHOW" then
    ahOpen = true
  elseif event == "AUCTION_HOUSE_CLOSED" then
    stockChanged()
    ahOpen = false
  elseif event == "BANKFRAME_OPENED" then
    bankOpen = true
  elseif event == "PLAYER_LOGIN" then
    if C_ChatInfo and C_ChatInfo.RegisterAddonMessagePrefix then pcall(C_ChatInfo.RegisterAddonMessagePrefix, PREFIX) end
    Core.prune(db(), time())
    db().claims = {} -- 2.38: a partner's queue claims count only while it is online; it sends them with its hello
    db().buys2 = {}
    db().goods = {}
    local function greet() for _, p in ipairs(partners()) do hello(p, p, "H") end end
    if C_Timer and C_Timer.NewTicker then C_Timer.NewTicker(REFRESH, refresh) end
    if C_Timer and C_Timer.After then C_Timer.After(5, greet) else greet() end
  elseif event == "PLAYER_LOGOUT" then
    -- only the bye (2026-12-12): counted at logout, TSM no longer had the mailbox and reported its items as 0, which
    -- emptied them from the other client's last known stock. Changes during play went out within seconds already.
    -- Sent here it is usually lost (the connection is closing; Josh's test 2026-12-12), so it goes when Logout or
    -- Exit is pressed (below); this one is only for /reload.
    sayBye()
  elseif event == "LOGOUT_CANCEL" or event == "QUIT_CANCEL" then
    -- the logout was cancelled after the bye went: hello again (the partner replies and both catch up)
    byeSent = false
    for _, p in ipairs(partners()) do hello(p, p, "H") end
  end
end)
for _, e in ipairs({ "CHAT_MSG_ADDON", "CHAT_MSG_SYSTEM", "PLAYER_LOGIN", "PLAYER_LOGOUT", "LOGOUT_CANCEL", "QUIT_CANCEL", "BAG_UPDATE_DELAYED", "MAIL_INBOX_UPDATE", "BANKFRAME_OPENED",
  "MAIL_CLOSED", "BANKFRAME_CLOSED", "PLAYERBANKSLOTS_CHANGED", "OWNED_AUCTIONS_UPDATED", "AUCTION_HOUSE_AUCTION_CREATED",
  "AUCTION_HOUSE_SHOW", "AUCTION_HOUSE_CLOSED" }) do
  pcall(frame.RegisterEvent, frame, e)
end

-- The partners online now (names as configured), for the new window's title bar (2.30)
function BavvbScanSyncOnline()
  local out = {}
  for _, p in ipairs(partners()) do if online[p] then out[#out + 1] = p end end
  return out
end

-- /bsf sync
function BavvbScanSyncStatus()
  local list = partners()
  local s = db()
  local nc, nb = 0, 0
  for _ in pairs(s.crafts) do nc = nc + 1 end
  for _ in pairs(s.buys) do nb = nb + 1 end
  print("|cffffd100BavvbScan|r: pool sync with " .. (#list > 0 and table.concat(list, ", ") or "nobody (this character isn't in the list)") .. ".")
  for _, p in ipairs(list) do
    local st = s.stock[p]
    local items = 0
    for _ in pairs((st and st.items) or {}) do items = items + 1 end
    print("  " .. p .. ": " .. (online[p] and "|cff33ff33online|r" or "not online")
      .. (s.newest[p] and (", newest record received " .. date("%m-%d %H:%M", s.newest[p])) or "")
      .. (st and st.t and (", stock of " .. items .. " items as of " .. date("%m-%d %H:%M", st.t)) or ", no stock received yet"))
  end
  local claimed = 0
  for _, c in pairs(s.claims) do for _ in pairs(c) do claimed = claimed + 1 end end
  local mineC = 0
  for _ in pairs((BavvbScanDB and BavvbScanDB.myClaims) or {}) do mineC = mineC + 1 end
  print("  Queue claims: the other account's queue needs " .. claimed .. " items; this queue " .. mineC .. ".")
  local theirs, mineB = 0, 0
  for _, b in pairs(s.buys2) do for _ in pairs(b) do theirs = theirs + 1 end end
  for _ in pairs((BavvbScanDB and BavvbScanDB.myBuys) or {}) do mineB = mineB + 1 end
  print("  Planned buys: the other account's queue " .. theirs .. " items; this queue " .. mineB .. ".")
  print("  Kept from the other account: " .. nc .. " crafts, " .. nb .. " purchases. This session sent " .. sent .. " messages (" .. refused .. " refused by the game and sent again), received " .. received .. " records.")
  local mine = 0
  for _ in pairs(told or {}) do mine = mine + 1 end
  print("  This account's stock: " .. (recounting and "being counted" or (told and (mine .. " items counted") or "not counted yet (counted after hello)"))
    .. (lastStockOut and (", last change sent " .. date("%H:%M:%S", lastStockOut) .. " (" .. lastStockItems .. " items)") or ", no change sent yet") .. ".")
end
