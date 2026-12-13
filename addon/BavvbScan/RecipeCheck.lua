-- Recipe check (Josh, 2026-12-08: Forever pushes silent hotfixes): each time a profession window opens, every recipe
-- of that profession in Favorites.lua (the app's recipes, from Wowhead) is compared with what the game itself says it
-- needs and makes (C_TradeSkillUI.GetRecipeSchematic). Only recipes the app knows are checked: the game also lists
-- recipes that aren't on Forever (2026-12-08: 593 listed in Tailoring, 417 in the app).
-- A new difference brings up a red notice over most of the screen with the raid-warning sound; it stays until OK. A
-- difference already acknowledged doesn't come back unless the game changes that recipe again. While any is open,
-- /bsf shows "N recipes differ from the app"; /bsf mismatches lists them in chat; a fixed one gets a green chat line.
-- Every change and fix is logged with its time (BavvbScanDB.recipeCheck.log, the newest 500); the hourly sync copies
-- the log to F:\ForeverAuctionData\recipe-changes.jsonl (collector/ledger.mjs).
-- Auto-update (Josh, 2026-12-08): /bsf uses the game's version of a changed recipe at once (Favorites.lua's recipes are
-- patched in memory; at login from the records); the game's version is kept in BavvbScanDB.recipeCheck.game, which the
-- PC sync merges into F:\ForeverAuctionData\recipe-game.json; the app uses those in place of Wowhead's and writes them
-- into Favorites.lua, after which the check matches again.

local RC = {}
BavvbScanRecipeCheck = RC

-- ---------- pure part (tested in app/src/ingame/recipeCheck.test.ts) ----------

local function num(n)
  if n == math.floor(n) then return string.format("%d", n) end
  return (string.format("%.2f", n):gsub("0+$", ""))
end

-- The game's quantity made, mapped as tools/parse_pages.py maps Wowhead's (0 or missing = 1, max at least min).
function RC.made(qmin, qmax)
  local lo = (type(qmin) == "number" and qmin > 0) and qmin or 1
  local hi = (type(qmax) == "number" and qmax > 0) and qmax or lo
  if hi < lo then hi = lo end
  return (lo + hi) / 2
end

-- app: a Favorites.lua recipe { product, made, reagents = { {item, qty}, ... } }
-- game: { product = item ID or nil (not compared), made = number or nil, reagents = { [item] = qty } }
-- nameOf(id) gives an item's name. Returns the differences as { key, text } sorted by key (empty = same), and a
-- signature that identifies exactly this set of differences.
function RC.compare(app, game, nameOf)
  local out = {}
  local function add(key, text) out[#out + 1] = { key = key, text = text } end
  if game.product and app.product and game.product ~= app.product then
    add("p:" .. game.product, "makes " .. nameOf(game.product) .. " (app has " .. nameOf(app.product) .. ")")
  end
  if game.made and app.made and math.abs(game.made - app.made) > 1e-9 then
    add("m:" .. num(game.made), "makes " .. num(game.made) .. " (app has " .. num(app.made) .. ")")
  end
  local appQ = {}
  for _, g in ipairs(app.reagents or {}) do appQ[g[1]] = (appQ[g[1]] or 0) + g[2] end
  local ids, seen = {}, {}
  for id in pairs(appQ) do if not seen[id] then seen[id] = true; ids[#ids + 1] = id end end
  for id in pairs(game.reagents) do if not seen[id] then seen[id] = true; ids[#ids + 1] = id end end
  table.sort(ids)
  for _, id in ipairs(ids) do
    local a, g = appQ[id], game.reagents[id]
    if a ~= g then
      local key = string.format("r:%d:%s", id, g and num(g) or "-")
      if not g then add(key, "no " .. nameOf(id) .. " (app has " .. num(a) .. ")")
      elseif not a then add(key, nameOf(id) .. " " .. num(g) .. " (app has none)")
      else add(key, nameOf(id) .. " " .. num(g) .. " (app has " .. num(a) .. ")") end
    end
  end
  table.sort(out, function(x, y) return x.key < y.key end)
  local keys = {}
  for i, d in ipairs(out) do keys[i] = d.key end
  return out, table.concat(keys, ",")
end

-- One profession's check against the saved state. `results` = { { rid, name, diffs, sig }, ... } for every recipe
-- compared (diffs empty = same); `listed` = set of recipe IDs the window listed. Updates state.open and state.log and
-- returns { new = {rid...} (to show: new or changed, or not yet acknowledged), fixed = {name...} }.
function RC.apply(state, prof, results, listed, now, char)
  state.open = state.open or {}
  state.log = state.log or {}
  state.seq = state.seq or 0
  local shown, fixed = {}, {}
  local function log(kind, rid, name, lines)
    state.seq = state.seq + 1
    state.log[#state.log + 1] = { id = string.format("%d-%d", now, state.seq), t = now, kind = kind, recipe = rid, name = name, profession = prof, char = char, lines = lines }
  end
  local compared = {}
  for _, r in ipairs(results) do
    compared[r.rid] = true
    local cur = state.open[r.rid]
    if #r.diffs > 0 then
      local lines = {}
      for i, d in ipairs(r.diffs) do lines[i] = d.text end
      if not cur or cur.sig ~= r.sig then
        state.open[r.rid] = { sig = r.sig, at = now, name = r.name, profession = prof, lines = lines }
        log("changed", r.rid, r.name, lines)
        shown[#shown + 1] = r.rid
      elseif not cur.ack then
        cur.lines = lines -- names may read better now that items are loaded
        shown[#shown + 1] = r.rid
      end
    elseif cur then
      state.open[r.rid] = nil
      log("fixed", r.rid, r.name, nil)
      fixed[#fixed + 1] = r.name
    end
  end
  -- a recipe the window lists that the app no longer has: nothing left to compare
  for rid, o in pairs(state.open) do
    if listed[rid] and not compared[rid] and o.profession == prof then state.open[rid] = nil end
  end
  while #state.log > 500 do table.remove(state.log, 1) end
  table.sort(shown)
  return { new = shown, fixed = fixed }
end

-- A game version as one string (product, quantities, reagents by item ID): equal strings = same recipe.
function RC.gameSig(game)
  local ids = {}
  for id in pairs(game.reagents) do ids[#ids + 1] = id end
  table.sort(ids)
  local parts = { tostring(game.product or "-"), num(game.qtyMin or 1), num(game.qtyMax or 1) }
  for _, id in ipairs(ids) do parts[#parts + 1] = id .. "x" .. num(game.reagents[id]) end
  return table.concat(parts, ",")
end

-- The record kept for the PC (BavvbScanDB.recipeCheck.game[rid]): replaced only when the game's version changes, so
-- `t` is when this version was first seen. Kept when the app catches up. Returns true when it was written.
function RC.record(state, rid, name, prof, game, now, char)
  state.game = state.game or {}
  local sig = RC.gameSig(game)
  local cur = state.game[rid]
  if cur and cur.sig == sig then return false end
  local ids = {}
  for id in pairs(game.reagents) do ids[#ids + 1] = id end
  table.sort(ids)
  local reagents = {}
  for i, id in ipairs(ids) do reagents[i] = { id, game.reagents[id], game.names and game.names[id] or nil } end
  state.game[rid] = { recipe = rid, sig = sig, t = now, name = name, profession = prof, char = char,
    product = game.product, qtyMin = game.qtyMin or 1, qtyMax = game.qtyMax or 1, reagents = reagents }
  return true
end

-- Puts the game's version into a Favorites.lua recipe in memory (so /bsf's costs use it at once), keeping the app's
-- version in `orig` (the check always compares with that). The game's version equal to the app's restores it.
function RC.patch(fav, orig, rid, game)
  local r = fav.recipes[rid]
  if not r then return false end
  local o = orig[rid]
  if not o then
    o = { product = r.product, made = r.made, reagents = r.reagents }
    orig[rid] = o
  end
  local diffs = RC.compare(o, game, function(id) return tostring(id) end)
  if #diffs == 0 then
    r.product, r.made, r.reagents = o.product, o.made, o.reagents
    orig[rid] = nil
    return true
  end
  local ids = {}
  for id in pairs(game.reagents) do ids[#ids + 1] = id end
  table.sort(ids)
  local reagents = {}
  for i, id in ipairs(ids) do reagents[i] = { id, game.reagents[id] } end
  r.reagents = reagents
  r.made = game.made or o.made
  if game.product and fav.items and fav.items[game.product] then r.product = game.product end
  for _, id in ipairs(ids) do
    if fav.items and not fav.items[id] then fav.items[id] = { name = game.names and game.names[id] or ("item " .. id) } end
  end
  return true
end

-- A saved record as a game version (for patching at login).
function RC.fromRecord(rec)
  local g = { product = rec.product, qtyMin = rec.qtyMin, qtyMax = rec.qtyMax, made = (rec.qtyMin + rec.qtyMax) / 2, reagents = {}, names = {} }
  for _, x in ipairs(rec.reagents or {}) do g.reagents[x[1]] = x[2]; g.names[x[1]] = x[3] end
  return g
end

function RC.openCount(state)
  local n = 0
  for _ in pairs(state and state.open or {}) do n = n + 1 end
  return n
end

if not CreateFrame then return end -- the rest needs the game

-- ---------- in game ----------

local function say(msg) print("|cffffd100BavvbScan|r: " .. msg) end

local function state()
  BavvbScanDB.recipeCheck = BavvbScanDB.recipeCheck or {}
  return BavvbScanDB.recipeCheck
end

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

local function nameOf(id)
  local fav = BavvbScanFavorites
  local it = fav and fav.items and fav.items[id]
  if it and it.name then return it.name end
  local n = (C_Item and C_Item.GetItemNameByID and C_Item.GetItemNameByID(id)) or (GetItemInfo and GetItemInfo(id))
  return n or ("item " .. id)
end

-- The game's version of one recipe, or nil when it can't be read yet (no verdict then).
local function gameRecipe(rid)
  local ok, s = pcall(C_TradeSkillUI.GetRecipeSchematic, rid, false)
  if not ok or type(s) ~= "table" or type(s.reagentSlotSchematics) ~= "table" then return nil end
  local T = Enum and Enum.CraftingReagentType
  local reagents, names = {}, {}
  for _, slot in ipairs(s.reagentSlotSchematics) do
    local optional = T and slot.reagentType ~= nil and (slot.reagentType == T.Modifying or slot.reagentType == T.Finishing)
    if not optional then
      local r = slot.reagents and slot.reagents[1]
      local id, q = r and r.itemID, slot.quantityRequired
      if type(id) ~= "number" or type(q) ~= "number" then return nil end
      if q > 0 then reagents[id] = (reagents[id] or 0) + q; names[id] = nameOf(id) end
    end
  end
  local product = (type(s.outputItemID) == "number" and s.outputItemID > 0) and s.outputItemID or nil
  local lo = (type(s.quantityMin) == "number" and s.quantityMin > 0) and s.quantityMin or 1
  local hi = (type(s.quantityMax) == "number" and s.quantityMax > 0) and s.quantityMax or lo
  if hi < lo then hi = lo end
  return { product = product, made = (lo + hi) / 2, qtyMin = lo, qtyMax = hi, reagents = reagents, names = names }
end

-- ---------- the notice ----------

local MAX_LINES = 12
-- A flat button in the new window's style (2.30 notices): dark fill tinted with its colour, a thin border in it, Arial
-- Narrow; greyed while disabled. SetText / Disable / Enable work as on any button.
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
  local b = CreateFrame("Frame", "BavvbScanRecipeNotice", UIParent)
  b:SetPoint("CENTER")
  b:SetFrameStrata("FULLSCREEN_DIALOG")
  b:EnableMouse(false) -- clicks pass through except on OK
  b.bg = b:CreateTexture(nil, "BACKGROUND")
  b.bg:SetAllPoints()
  b.bg:SetColorTexture(0.07, 0.05, 0.06, 0.94) -- dark, a hint of red (the new window's style, 2.30)
  for _, side in ipairs({ { "TOPLEFT", "TOPRIGHT", "h" }, { "BOTTOMLEFT", "BOTTOMRIGHT", "h" }, { "TOPLEFT", "BOTTOMLEFT", "v" }, { "TOPRIGHT", "BOTTOMRIGHT", "v" } }) do
    local e = b:CreateTexture(nil, "BORDER")
    e:SetPoint(side[1])
    e:SetPoint(side[2])
    if side[3] == "h" then e:SetHeight(6) else e:SetWidth(6) end
    e:SetColorTexture(0.94, 0.44, 0.44, 1)
  end
  local function text(size, flags)
    local f = b:CreateFontString(nil, "OVERLAY")
    if f:SetFont("Fonts\\ARIALN.TTF", size, flags) == false then f:SetFont(STANDARD_TEXT_FONT, size, flags) end
    f:SetJustifyH("CENTER")
    if f.SetShadowOffset then f:SetShadowOffset(2, -2); f:SetShadowColor(0, 0, 0, 0.8) end
    return f
  end
  b.title = text(90, "")
  b.title:SetPoint("TOP", 0, -60)
  b.title:SetTextColor(0.94, 0.44, 0.44)
  b.list = text(30, "")
  b.list:SetPoint("TOP", b.title, "BOTTOM", 0, -40)
  b.list:SetTextColor(0.93, 0.91, 0.86)
  b.list:SetSpacing(8)
  b.foot = text(26, "")
  b.foot:SetTextColor(0.6, 0.62, 0.66)
  b.ok = flatButton(b, 300, 70, 30, { 0.94, 0.44, 0.44 })
  b.ok:SetPoint("BOTTOM", 0, 60)
  b.ok:SetText("OK")
  b.foot:SetPoint("BOTTOM", b.ok, "TOP", 0, 30)
  b.ok:SetScript("OnClick", function()
    if b.onOk then b.onOk() end
    b:Hide()
  end)
  notice = b
  return b
end

-- lines: { "Recipe: difference; difference", ... }; onOk runs when OK is clicked.
local function showNotice(lines, onOk)
  local b = makeNotice()
  local w, h = UIParent:GetWidth() * 0.96, UIParent:GetHeight() * 0.94
  b:SetSize(w, h)
  for _, f in ipairs({ b.title, b.list, b.foot }) do f:SetWidth(w - 100) end
  b.title:SetText(#lines == 1 and "RECIPE CHANGED IN THE GAME" or "RECIPES CHANGED IN THE GAME")
  local shown = {}
  for i = 1, math.min(#lines, MAX_LINES) do shown[i] = lines[i] end
  if #lines > MAX_LINES then shown[#shown + 1] = "... and " .. (#lines - MAX_LINES) .. " more: /bsf mismatches lists them all" end
  b.list:SetText(table.concat(shown, "\n"))
  b.foot:SetText("Costs now use the game's numbers here in /bsf. The app follows after your next /reload and the\nhourly sync (or Crafting Refresh in Forever Market).")
  b.onOk = onOk
  b:Show()
  if SOUNDKIT and SOUNDKIT.RAID_WARNING and PlaySound then pcall(PlaySound, SOUNDKIT.RAID_WARNING, "Master") end
  if FlashClientIcon then pcall(FlashClientIcon) end
end

local function lineOf(o) return o.name .. ": " .. table.concat(o.lines or {}, "; ") end

-- ---------- the check ----------

local checkedThisOpen = {} -- profession -> true while the window stays open
local orig = {} -- recipe ID -> the app's version of a recipe patched with the game's (RC.patch)
local windowOpen, pending = false, false

local function check(tries)
  local fav = BavvbScanFavorites
  if not windowOpen or not fav or fav.format ~= "bavvbfav" or not fav.recipes then return end
  local prof = professionName()
  if not prof or checkedThisOpen[prof] then return end
  local ok, ids = pcall(function() return C_TradeSkillUI.GetAllRecipeIDs() end)
  local results, listed, unread = {}, {}, 0
  if ok and type(ids) == "table" then
    for _, rid in ipairs(ids) do
      listed[rid] = true
      local app = fav.recipes[rid]
      if app then
        local game = gameRecipe(rid)
        if game then
          local diffs, sig = RC.compare(orig[rid] or app, game, nameOf) -- always against the app's own version
          results[#results + 1] = { rid = rid, name = app.name, diffs = diffs, sig = sig, game = game }
        else unread = unread + 1 end
      end
    end
  end
  if #results == 0 then -- the window's list may still be loading: try again a little later
    if (tries or 0) < 3 then C_Timer.After(1.5, function() check((tries or 0) + 1) end)
    else checkedThisOpen[prof] = true end -- nothing of the app's in this profession: don't keep trying
    return
  end
  checkedThisOpen[prof] = true
  local st = state()
  local char = UnitName and UnitName("player") or nil
  local res = RC.apply(st, prof, results, listed, time(), char)
  -- the auto-update: the game's version for /bsf now, and a record for the PC (recipe-game.json) whenever the game's
  -- version differs from the app's or from the one recorded before (a hotfix taken back is recorded too)
  local patched = false
  st.game = st.game or {}
  for _, r in ipairs(results) do
    if #r.diffs > 0 or st.game[r.rid] then RC.record(st, r.rid, r.name, prof, r.game, time(), char) end
    if #r.diffs > 0 or orig[r.rid] then patched = RC.patch(fav, orig, r.rid, r.game) or patched end
  end
  if patched then BavvbScanRecipePatches = (BavvbScanRecipePatches or 0) + 1 end
  st.checked = st.checked or {}
  local first = not st.checked[prof]
  st.checked[prof] = { t = time(), compared = #results, unread = unread }
  if #res.fixed > 3 then say("|cff33ff33" .. #res.fixed .. " " .. prof .. " recipes now match the game (the app has caught up).|r")
  else for _, name in ipairs(res.fixed) do say("|cff33ff33" .. name .. " now matches the game.|r") end end
  if #res.new > 0 then
    local lines = {}
    for i, rid in ipairs(res.new) do lines[i] = lineOf(st.open[rid]) end
    say("|cffff4040" .. #res.new .. (#res.new == 1 and " recipe differs" or " recipes differ") .. " from the app (" .. prof .. "). /bsf mismatches lists them.|r")
    local toAck = res.new
    showNotice(lines, function()
      for _, rid in ipairs(toAck) do if st.open[rid] then st.open[rid].ack = true end end
      if BavvbScanFavRefresh then BavvbScanFavRefresh() end
    end)
  elseif first then
    say("recipe check: " .. #results .. " " .. prof .. " recipes compared with the game" .. (RC.openCount(st) == 0 and ", all match." or "."))
  end
  if BavvbScanFavRefresh then BavvbScanFavRefresh() end
end

local function soon()
  if pending then return end
  pending = true
  C_Timer.After(1, function() pending = false; check(0) end)
end

-- For /bsf's subtitle: how many differences are open.
function BavvbScanRecipeMismatches()
  return RC.openCount(BavvbScanDB and BavvbScanDB.recipeCheck)
end

-- /bsf mismatches: every open difference in chat. /bsf mismatches demo: the notice with a made-up line.
function BavvbScanRecipeMismatchList(arg)
  if arg == "demo" then
    showNotice({ "Flask of Supreme Power: Dreamfoil 30 (app has 7)", "Elixir of the Mongoose: makes 2 (app has 1)" }, nil)
    return
  end
  local st = state()
  local list = {}
  for rid, o in pairs(st.open or {}) do list[#list + 1] = o end
  table.sort(list, function(a, b) return (a.profession .. a.name) < (b.profession .. b.name) end)
  if #list == 0 then
    local profs = {}
    for p in pairs(st.checked or {}) do profs[#profs + 1] = p end
    table.sort(profs)
    say("no recipe differs from the app" .. (#profs > 0 and (" (checked: " .. table.concat(profs, ", ") .. ")") or " (no profession window opened since the check was added)") .. ".")
    return
  end
  say(#list .. (#list == 1 and " recipe differs" or " recipes differ") .. " from the app (seen first / recipe: what the game says):")
  for _, o in ipairs(list) do
    print("  " .. date("%m-%d %H:%M", o.at) .. "  " .. o.profession .. ": " .. lineOf(o))
  end
end

-- At login: the game's versions recorded before go into Favorites.lua's recipes in memory, so /bsf is right for every
-- profession before its window is opened (the check then confirms or updates each one when it is).
local function patchAtLogin()
  local fav = BavvbScanFavorites
  local st = BavvbScanDB and BavvbScanDB.recipeCheck
  if not fav or fav.format ~= "bavvbfav" or not fav.recipes or not st or not st.game then return end
  local n = 0
  for rid, rec in pairs(st.game) do
    if fav.recipes[rid] and rec.reagents then
      local g = RC.fromRecord(rec)
      local diffs = RC.compare(fav.recipes[rid], g, function(id) return tostring(id) end)
      if #diffs > 0 and RC.patch(fav, orig, rid, g) then n = n + 1 end
    end
  end
  if n > 0 then BavvbScanRecipePatches = (BavvbScanRecipePatches or 0) + 1 end
end

local f = CreateFrame("Frame")
f:SetScript("OnEvent", function(_, event)
  if event == "PLAYER_LOGIN" then
    patchAtLogin()
  elseif event == "TRADE_SKILL_SHOW" then
    windowOpen = true
    checkedThisOpen = {}
    soon()
  elseif event == "TRADE_SKILL_LIST_UPDATE" then
    -- only matters for a profession not checked during this open (a switch, or the list arriving late)
    if windowOpen then
      local prof = professionName()
      if prof and not checkedThisOpen[prof] then soon() end
    end
  elseif event == "TRADE_SKILL_CLOSE" then
    windowOpen = false
    checkedThisOpen = {}
  end
end)
for _, e in ipairs({ "PLAYER_LOGIN", "TRADE_SKILL_SHOW", "TRADE_SKILL_LIST_UPDATE", "TRADE_SKILL_CLOSE" }) do pcall(f.RegisterEvent, f, e) end
