-- Recipe check (Josh, 2026-12-08: Forever pushes silent hotfixes): each time a profession window opens, every recipe
-- of that profession in Favorites.lua (the app's recipes, from Wowhead) is compared with what the game itself says it
-- needs and makes (C_TradeSkillUI.GetRecipeSchematic). Only recipes the app knows are checked: the game also lists
-- recipes that aren't on Forever (2026-12-08: 593 listed in Tailoring, 417 in the app).
-- A new difference brings up a red notice over most of the screen with the raid-warning sound; it stays until OK. A
-- difference already acknowledged doesn't come back unless the game changes that recipe again. While any is open,
-- /bsf shows "N recipes differ from the app"; /bsf mismatches lists them in chat; a fixed one gets a green chat line.
-- Every change and fix is logged with its time (BavvbScanDB.recipeCheck.log, the newest 500); the hourly sync copies
-- the log to F:\ForeverAuctionData\recipe-changes.jsonl (collector/ledger.mjs).
-- Nothing here changes a cost: the app's data is fixed by hand (game-data.json), then Favorites.lua and /reload.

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
  local reagents = {}
  for _, slot in ipairs(s.reagentSlotSchematics) do
    local optional = T and slot.reagentType ~= nil and (slot.reagentType == T.Modifying or slot.reagentType == T.Finishing)
    if not optional then
      local r = slot.reagents and slot.reagents[1]
      local id, q = r and r.itemID, slot.quantityRequired
      if type(id) ~= "number" or type(q) ~= "number" then return nil end
      if q > 0 then reagents[id] = (reagents[id] or 0) + q end
    end
  end
  local product = (type(s.outputItemID) == "number" and s.outputItemID > 0) and s.outputItemID or nil
  return { product = product, made = RC.made(s.quantityMin, s.quantityMax), reagents = reagents }
end

-- ---------- the notice ----------

local MAX_LINES = 12
local notice
local function makeNotice()
  if notice then return notice end
  local b = CreateFrame("Frame", "BavvbScanRecipeNotice", UIParent)
  b:SetPoint("CENTER")
  b:SetFrameStrata("FULLSCREEN_DIALOG")
  b:EnableMouse(false) -- clicks pass through except on OK
  b.bg = b:CreateTexture(nil, "BACKGROUND")
  b.bg:SetAllPoints()
  b.bg:SetColorTexture(0.18, 0.02, 0.02, 0.9)
  for _, side in ipairs({ { "TOPLEFT", "TOPRIGHT", "h" }, { "BOTTOMLEFT", "BOTTOMRIGHT", "h" }, { "TOPLEFT", "BOTTOMLEFT", "v" }, { "TOPRIGHT", "BOTTOMRIGHT", "v" } }) do
    local e = b:CreateTexture(nil, "BORDER")
    e:SetPoint(side[1])
    e:SetPoint(side[2])
    if side[3] == "h" then e:SetHeight(16) else e:SetWidth(16) end
    e:SetColorTexture(1, 0.2, 0.2, 1)
  end
  local function text(size, flags)
    local f = b:CreateFontString(nil, "OVERLAY")
    f:SetFont(STANDARD_TEXT_FONT, size, flags)
    f:SetJustifyH("CENTER")
    return f
  end
  b.title = text(84, "THICKOUTLINE")
  b.title:SetPoint("TOP", 0, -60)
  b.title:SetTextColor(1, 0.25, 0.25)
  b.list = text(28, "OUTLINE")
  b.list:SetPoint("TOP", b.title, "BOTTOM", 0, -40)
  b.list:SetTextColor(1, 1, 1)
  b.list:SetSpacing(8)
  b.foot = text(26, "")
  b.foot:SetTextColor(0.9, 0.85, 0.85)
  b.ok = CreateFrame("Button", nil, b, "UIPanelButtonTemplate")
  b.ok:SetSize(300, 64)
  b.ok:SetPoint("BOTTOM", 0, 60)
  b.ok:SetText("OK")
  local fs = b.ok:GetFontString()
  if fs then fs:SetFont(STANDARD_TEXT_FONT, 28, "") end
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
  b.foot:SetText("Costs and max prices for " .. (#lines == 1 and "this recipe" or "these recipes") .. " are wrong until the app is updated.\nTell Claude: \"recipe mismatch\".")
  b.onOk = onOk
  b:Show()
  if SOUNDKIT and SOUNDKIT.RAID_WARNING and PlaySound then pcall(PlaySound, SOUNDKIT.RAID_WARNING, "Master") end
  if FlashClientIcon then pcall(FlashClientIcon) end
end

local function lineOf(o) return o.name .. ": " .. table.concat(o.lines or {}, "; ") end

-- ---------- the check ----------

local checkedThisOpen = {} -- profession -> true while the window stays open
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
          local diffs, sig = RC.compare(app, game, nameOf)
          results[#results + 1] = { rid = rid, name = app.name, diffs = diffs, sig = sig }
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
  st.checked = st.checked or {}
  local first = not st.checked[prof]
  st.checked[prof] = { t = time(), compared = #results, unread = unread }
  for _, name in ipairs(res.fixed) do say("|cff33ff33" .. name .. " now matches the game.|r") end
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

local f = CreateFrame("Frame")
f:SetScript("OnEvent", function(_, event)
  if event == "TRADE_SKILL_SHOW" then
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
for _, e in ipairs({ "TRADE_SKILL_SHOW", "TRADE_SKILL_LIST_UPDATE", "TRADE_SKILL_CLOSE" }) do pcall(f.RegisterEvent, f, e) end
