-- BSF, the crafting window (/bsf; UI overhaul, Josh 2026-12-12: "the visibility and usability are a complete mess";
-- the core flow stays). Design agreed on the mock-up (data/private/ui-mock): one window of its own, movable and
-- resizable, that takes over from Blizzard's profession window (kept open off screen: crafting goes through Blizzard's
-- own calls, which need the profession open; "Blizzard window" brings it back); tabs Crafts · Queue · Stock; every
-- setting behind the gear; one clean, flat style with the bundled Inter font.
-- Built in 2.30 (steps 2-5: frame and building blocks, Crafts with its detail panel, Queue, Stock); 2.31 (step 6) made
-- it the only crafting window: /bsf opens and closes it, the old window (CraftPanel.lua) is gone. Craft next's running
-- order, the BATCH DONE notice and the small dialogs are in Crafting.lua; calculations in Model.lua (BavvbScanModel).
-- Saved: bsfWin = { x, y, w, h }, bsfTab, bsfProf, bsfHideBlizz (false = keep Blizzard's window on screen), bsfCols,
-- bsfColOrder; the Crafts sort, filters and stars keep the old window's keys (craftSort, craftFilter, stars).

local M = BavvbScanModel
local Core = BavvbScanFavCore

-- ---------- style ----------

local DIR = "Interface\\AddOns\\BavvbScan\\fonts\\"
local FONT = { regular = DIR .. "Inter-Regular.ttf", medium = DIR .. "Inter-Regular.ttf", semi = DIR .. "Inter-Regular.ttf" } -- symbols
local C = {
  win = { 0.082, 0.094, 0.114 }, panel = { 0.106, 0.122, 0.149 }, raise = { 0.133, 0.153, 0.192 },
  line = { 0.165, 0.184, 0.224 }, line2 = { 0.208, 0.231, 0.278 }, rowline = { 0.118, 0.133, 0.165 },
  text = { 0.914, 0.898, 0.855 }, muted = { 0.553, 0.573, 0.612 }, faint = { 0.365, 0.384, 0.424 },
  gold = { 0.886, 0.710, 0.290 }, golddim = { 0.659, 0.522, 0.184 }, ink = { 0.106, 0.086, 0.031 },
  pos = { 0.373, 0.820, 0.478 }, neg = { 0.941, 0.439, 0.439 }, amber = { 0.910, 0.639, 0.239 }, blue = { 0.435, 0.659, 1 },
  hover = { 0.102, 0.118, 0.145 }, sel = { 0.122, 0.141, 0.188 },
  silver = { 0.78, 0.78, 0.81 }, copper = { 0.93, 0.65, 0.37 },
}
local function hex(c) return string.format("%02x%02x%02x", math.floor(c[1] * 255 + 0.5), math.floor(c[2] * 255 + 0.5), math.floor(c[3] * 255 + 0.5)) end
local function paint(s, c) return "|cff" .. hex(c) .. s .. "|r" end

local MINUS -- the minus sign for the chosen font (set with the fonts, below)

local function withCommas(n)
  local s = tostring(n)
  local out = s:reverse():gsub("(%d%d%d)", "%1,"):reverse()
  return (out:gsub("^,", ""))
end

-- Money, plain and easy to scan (Josh, 2026-12-12: numbers clear and distinct): "1,234g" from 100g, "41g 45s",
-- "34s 12c", "12c"; the unit letters in coin colours; "—" for none. sign = "+" on gains.
local function money(c, sign)
  if c == nil then return paint("—", C.faint) end
  local neg = c < 0
  c = math.floor(math.abs(c) + 0.5)
  local g, s, k = math.floor(c / 10000), math.floor(c / 100) % 100, c % 100
  local t
  if g >= 100 then t = withCommas(math.floor(c / 10000 + 0.5)) .. paint("g", C.gold)
  elseif g >= 1 then t = g .. paint("g", C.gold) .. " " .. string.format("%02d", s) .. paint("s", C.silver)
  elseif s >= 1 then t = s .. paint("s", C.silver) .. " " .. string.format("%02d", k) .. paint("c", C.copper)
  else t = k .. paint("c", C.copper) end
  return (neg and MINUS() or (sign and "+" or "")) .. t
end
-- typed money for the what-if prices: "1g50s", "1g 50s 20c", "72s", "50c", or a bare number = gold ("1.5" = 1g 50s)
local function parseMoney(t)
  t = (t or ""):lower():gsub("%s+", "")
  if t == "" then return nil end
  local n = tonumber(t)
  if n then return n >= 0 and math.floor(n * 10000 + 0.5) or nil end
  local total, rest = 0, t
  for num, unit in t:gmatch("([%d%.]+)([gsc])") do
    local v = tonumber(num)
    if not v then return nil end
    total = total + v * (unit == "g" and 10000 or unit == "s" and 100 or 1)
  end
  rest = rest:gsub("[%d%.]+[gsc]", "")
  if rest ~= "" then return nil end
  return math.floor(total + 0.5)
end
local function plainMoney(c) -- the what-if box's starting text, in the same form it reads back
  if not c then return "" end
  c = math.floor(c + 0.5)
  local g, s, k = math.floor(c / 10000), math.floor(c / 100) % 100, c % 100
  local t = (g > 0 and (g .. "g") or "") .. (s > 0 and (s .. "s") or "") .. ((k > 0 or c == 0) and (k .. "c") or "")
  return t
end
local function profit(c)
  if c == nil then return paint("—", C.faint) end
  return paint(c >= 0 and "+" or MINUS(), c >= 0 and C.pos or C.neg) .. money(math.abs(c))
end
local function pct(p)
  if p == nil then return "" end
  local n = math.floor(math.abs(p) * 100 + 0.5)
  return (p >= 0 and "+" or MINUS()) .. n .. "%"
end
local function perDay(v)
  if v == nil then return paint("—", C.faint) end
  if v < 10 then return string.format("%.1f", v) end
  return tostring(math.floor(v + 0.5))
end

-- ---------- building blocks ----------

local function tex(parent, layer, c, a)
  local t = parent:CreateTexture(nil, layer or "BACKGROUND")
  t:SetColorTexture(c[1], c[2], c[3], a or 1)
  return t
end
-- 1-pixel edges around a frame
local function border(f, c, a)
  f.edges = f.edges or {}
  local sides = { { "TOPLEFT", "TOPRIGHT", true }, { "BOTTOMLEFT", "BOTTOMRIGHT", true }, { "TOPLEFT", "BOTTOMLEFT", false }, { "TOPRIGHT", "BOTTOMRIGHT", false } }
  for i, s in ipairs(sides) do
    local e = f.edges[i] or tex(f, "BORDER", c, a)
    e:SetColorTexture(c[1], c[2], c[3], a or 1)
    e:ClearAllPoints()
    e:SetPoint(s[1]); e:SetPoint(s[2])
    if s[3] then e:SetHeight(1) else e:SetWidth(1) end
    f.edges[i] = e
  end
end
local function setEdges(f, c, a) for _, e in ipairs(f.edges or {}) do e:SetColorTexture(c[1], c[2], c[3], a or 1) end end

-- The font: the game's Arial Narrow (Josh, 2026-12-13, after trying Inter, its weights and shadow, narrow fonts, Arial
-- clones and Expressway). One size step up, a soft shadow. Inter (bundled) only draws the symbols Arial Narrow lacks.
local FONTS = {
  { key = "arialn", label = "Arial Narrow", path = "Fonts\\ARIALN.TTF", shadow = true, bigger = 1, ascii = true },
}
local function fontChoice() return FONTS[1] end
local fontsInUse = setmetatable({}, { __mode = "k" }) -- every font string and box -> { weight, size }, to switch fonts live
local function setFont(f, weight, size)
  fontsInUse[f] = { weight or "regular", size or 13 }
  local ch = fontChoice()
  local sz = (size or 13) + (ch.bigger or 0)
  local ok = f:SetFont((ch.paths and ch.paths[weight or "regular"]) or ch.path or FONT[weight or "regular"], sz, "")
  if ok == false and ch.fallback then ok = f:SetFont(ch.fallback, sz, "") end
  if ok == false then f:SetFont(STANDARD_TEXT_FONT, sz, "") end
  if f.SetShadowOffset then
    if ch.shadow then f:SetShadowOffset(1, -1); f:SetShadowColor(0, 0, 0, 0.75) else f:SetShadowOffset(0, 0) end
  end
end

-- Symbols (★ ▼ ↓ ↑ ×) in Inter whatever font is chosen: the game's fonts and the narrow ones have no ★ or ▼ and drew
-- boxes (Josh, 2026-12-13). The game's fonts get a plain "-" for minus too.
local function symbol(parent, size, c, justify)
  local f = parent:CreateFontString(nil, "OVERLAY")
  local ok = f:SetFont(FONT.regular, size or 13, "")
  if ok == false then f:SetFont(STANDARD_TEXT_FONT, size or 13, "") end
  c = c or C.text
  f:SetTextColor(c[1], c[2], c[3])
  f:SetJustifyH(justify or "CENTER")
  return f
end
MINUS = function() return fontChoice().ascii and "-" or "−" end

-- a font string in the chosen font (the game's font if the file can't be loaded)
local function text(parent, size, weight, c, justify)
  local f = parent:CreateFontString(nil, "OVERLAY")
  setFont(f, weight, size)
  c = c or C.text
  f:SetTextColor(c[1], c[2], c[3])
  f:SetJustifyH(justify or "LEFT")
  if f.SetWordWrap then f:SetWordWrap(false) end
  return f
end

-- BSF's own tooltip, a small card beside the mouse (Josh, 2026-12-13: the game's tooltip sat at the window's edge and
-- read poorly). lines: the first is the title (a string, or { text, colour }); then
--   "text"                          a note (grey, wraps)
--   { left, right }                 a row: label left, figure right
--   { left, right, total = true }   a total: a rule above it, bold
--   { left, right, dim = true }     a secondary row (grey)
--   { rule = true }                 a rule
--   { gap = true }                  a little space
local card
local CARD_W = 290
local function makeCard()
  local c = CreateFrame("Frame", "BavvbScanBSFCard", UIParent)
  c:Hide()
  c:SetFrameStrata("TOOLTIP")
  c:SetClampedToScreen(true)
  c.bg = tex(c, "BACKGROUND", { 0.071, 0.082, 0.102 }, 0.97)
  c.bg:SetAllPoints()
  border(c, C.line2)
  c.left, c.right, c.rules = {}, {}, {}
  return c
end
local function showTip(owner, lines)
  if not lines or #lines == 0 then return end
  card = card or makeCard()
  local c = card
  for _, f in ipairs(c.left) do f:Hide() end
  for _, f in ipairs(c.right) do f:Hide() end
  for _, r in ipairs(c.rules) do r:Hide() end
  local nL, nR, nRule = 0, 0, 0
  local function L(size, weight, col)
    nL = nL + 1
    local f = c.left[nL]
    if not f then f = text(c, 12, "regular", C.text); c.left[nL] = f end
    setFont(f, weight, size)
    f:SetTextColor(col[1], col[2], col[3])
    f:ClearAllPoints()
    f:Show()
    return f
  end
  local function R(size, weight, col)
    nR = nR + 1
    local f = c.right[nR]
    if not f then f = text(c, 12, "regular", C.text, "RIGHT"); c.right[nR] = f end
    setFont(f, weight, size)
    f:SetTextColor(col[1], col[2], col[3])
    f:ClearAllPoints()
    f:Show()
    return f
  end
  local function rule(y)
    nRule = nRule + 1
    local r = c.rules[nRule] or tex(c, "ARTWORK", C.line2)
    c.rules[nRule] = r
    r:ClearAllPoints()
    r:SetPoint("TOPLEFT", 12, y); r:SetPoint("TOPRIGHT", -12, y); r:SetHeight(1)
    r:Show()
  end
  local y = -12
  for i, l in ipairs(lines) do
    if i == 1 then
      local t = type(l) == "table" and l or { l }
      local f = L(13, "semi", t[2] or C.text)
      f:SetPoint("TOPLEFT", 12, y); f:SetWidth(CARD_W - 24)
      f:SetText(t[1])
      y = y - 22
    elseif type(l) == "string" then
      local f = L(11, "regular", C.muted)
      if f.SetWordWrap then f:SetWordWrap(true) end
      f:SetPoint("TOPLEFT", 12, y - 2); f:SetWidth(CARD_W - 24)
      f:SetText(l)
      y = y - (f:GetStringHeight() or 14) - 6
    elseif l.rule then rule(y - 3); y = y - 8
    elseif l.gap then y = y - 6
    else
      if l.total then rule(y - 2); y = y - 7 end
      local col = l.dim and C.muted or C.text
      local f = L(12, l.total and "semi" or "regular", col) -- one size for every row (Josh, 2026-12-13)
      if f.SetWordWrap then f:SetWordWrap(false) end
      f:SetPoint("TOPLEFT", 12, y); f:SetWidth(CARD_W - 120)
      f:SetText(l[1] or "")
      local g = R(12, l.total and "semi" or "regular", col)
      g:SetPoint("TOPRIGHT", -12, y); g:SetWidth(110)
      g:SetText(l[2] or "")
      y = y - 18
    end
  end
  c:SetSize(CARD_W, -y + 8)
  -- beside the mouse, kept on screen
  local scale = UIParent.GetEffectiveScale and UIParent:GetEffectiveScale() or 1
  local x, cy = 0, 0
  if GetCursorPosition then x, cy = GetCursorPosition(); x, cy = x / scale, cy / scale end
  c:ClearAllPoints()
  c:SetPoint("TOPLEFT", UIParent, "BOTTOMLEFT", (x or 0) + 18, (cy or 0) - 14)
  c:Show()
end
local function hideTip() if card then card:Hide() end; GameTooltip:Hide() end
local function tipOn(f, lines)
  f:SetScript("OnEnter", function(self) showTip(self, type(lines) == "function" and lines() or lines) end)
  f:SetScript("OnLeave", hideTip)
end

-- style = "primary" (gold), "ghost" (no fill) or nil
local function button(parent, label, style, onClick, w)
  local b = CreateFrame("Button", nil, parent)
  b:SetHeight(26)
  b.style = style
  b.bg = tex(b, "BACKGROUND", style == "primary" and C.gold or C.raise)
  b.bg:SetAllPoints()
  if style == "ghost" then b.bg:SetAlpha(0) end
  border(b, style == "primary" and C.gold or C.line2)
  if label == "×" or label == "▲" or label == "▼" then b.label = symbol(b, label == "×" and 16 or 10, C.text, "CENTER") -- always Inter (see symbol)
  else b.label = text(b, 13, style == "primary" and "semi" or "medium", style == "primary" and C.ink or C.text, "CENTER") end
  -- dark text on gold: no shadow (Josh, 2026-12-13: it looked smudged)
  if style == "primary" and b.label.SetShadowOffset then b.label:SetShadowOffset(0, 0) end
  b.label:SetPoint("CENTER")
  b.fixed = w
  function b.SetLabel(self, t)
    self.label:SetText(t)
    if self.fixed then self:SetWidth(self.fixed) else self:SetWidth((self.label:GetStringWidth() or 60) + 24) end
  end
  b:SetLabel(label)
  b:SetScript("OnEnter", function(self)
    if self.style == "primary" then self.bg:SetColorTexture(0.925, 0.765, 0.365) else self.bg:SetAlpha(1); self.bg:SetColorTexture(0.165, 0.188, 0.235) end
    if self.tip then showTip(self, type(self.tip) == "function" and self.tip() or self.tip) end
  end)
  b:SetScript("OnLeave", function(self)
    if self.style == "primary" then self.bg:SetColorTexture(C.gold[1], C.gold[2], C.gold[3])
    else self.bg:SetColorTexture(C.raise[1], C.raise[2], C.raise[3]); if self.style == "ghost" then self.bg:SetAlpha(0) end end
    hideTip()
  end)
  b:SetScript("OnClick", function(self, mouse) if self.onClick then self.onClick(self, mouse) end end)
  b.onClick = onClick
  return b
end

-- an on/off switch; get() / set(on)
local function toggle(parent, get, set)
  local t = CreateFrame("Button", nil, parent)
  t:SetSize(34, 18)
  t.track = tex(t, "BACKGROUND", C.line2)
  t.track:SetAllPoints()
  t.knob = tex(t, "ARTWORK", { 0.81, 0.83, 0.85 })
  t.knob:SetSize(14, 14)
  function t.Update(self)
    local on = get()
    self.track:SetColorTexture((on and C.golddim or C.line2)[1], (on and C.golddim or C.line2)[2], (on and C.golddim or C.line2)[3])
    self.knob:ClearAllPoints()
    self.knob:SetPoint(on and "RIGHT" or "LEFT", on and -2 or 2, 0)
  end
  t:SetScript("OnClick", function(self) set(not get()); self:Update() end)
  t:Update()
  return t
end

-- two or more choices side by side; get() -> key, set(key)
local function segmented(parent, choices, get, set)
  local s = CreateFrame("Frame", nil, parent)
  s:SetHeight(24)
  border(s, C.line2)
  s.parts = {}
  local x = 1
  for i, ch in ipairs(choices) do
    local b = CreateFrame("Button", nil, s)
    b.bg = tex(b, "BACKGROUND", C.raise)
    b.bg:SetAllPoints()
    b.label = text(b, 12, "medium", C.muted, "CENTER")
    b.label:SetPoint("CENTER")
    b.label:SetText(ch[2])
    local w = (b.label:GetStringWidth() or 40) + 20
    b:SetSize(w, 22)
    b:SetPoint("TOPLEFT", x, -1)
    x = x + w
    b:SetScript("OnClick", function() set(ch[1]); s:Update() end)
    s.parts[i] = { b = b, key = ch[1] }
  end
  s:SetWidth(x + 1)
  function s.Update(self)
    for _, p in ipairs(self.parts) do
      local on = get() == p.key
      p.b.bg:SetAlpha(on and 1 or 0)
      local c = on and C.text or C.muted
      p.b.label:SetTextColor(c[1], c[2], c[3])
    end
  end
  s:Update()
  return s
end

-- a text box; get() -> text, set(text) on Enter or when it loses focus
local function box(parent, w, get, set, numeric)
  local e = CreateFrame("EditBox", nil, parent)
  e:SetSize(w, 24)
  e:SetAutoFocus(false)
  setFont(e, "regular", 13)
  e:SetTextColor(C.text[1], C.text[2], C.text[3])
  e:SetTextInsets(8, 8, 0, 0)
  if numeric then e:SetJustifyH("RIGHT") end
  e.bg = tex(e, "BACKGROUND", C.panel)
  e.bg:SetAllPoints()
  border(e, C.line2)
  local function commit(self)
    if self.cancel then self.cancel = nil; self:SetText(get() or ""); return end
    set(self:GetText())
    self:SetText(get() or "")
  end
  e:SetScript("OnEnterPressed", function(self) self:ClearFocus() end)
  e:SetScript("OnEscapePressed", function(self) self.cancel = true; self:ClearFocus() end)
  e:SetScript("OnEditFocusLost", commit)
  e:SetScript("OnEditFocusGained", function(self) setEdges(self, C.golddim) end)
  e:HookScript("OnEditFocusLost", function(self) setEdges(self, C.line2) end)
  function e.Update(self) if not self:HasFocus() then self:SetText(get() or "") end end
  e:Update()
  return e
end

-- A sortable, scrolling table. cols = { { key, label, w (default width), align ("LEFT"/"RIGHT"), tip, sub (a second
-- line under this column's text), fixed (no resizing) } }. Every column keeps its own width (Josh, 2026-12-13: no
-- stretching gap; columns resized one by one): drag the edge between two headers to resize the column on its left,
-- double-click the edge for the default width; widths saved in BavvbScanDB.bsfCols[opts.save][key].
-- opts: save, rowH, cell(item, key) -> text, sub(item) -> the second line, onClick(item, mouse),
-- tip(item) -> lines, item(item) -> item ID for the game's tooltip, sortKey() -> key, desc(), onSort(key),
-- star(item) / onStar(item) for a star column (key "star"), selected(item), onAdd(item, n) for an Add column (key "add":
-- a count box and an Add button; a `tail` column: fixed width, always last, not moved or resized).
local function makeTable(parent, cols, opts)
  -- the saved column order (Josh, 2026-12-13: reorder the columns himself); fixed columns (the star) stay first
  do
    local saved = opts.save and BavvbScanDB and BavvbScanDB.bsfColOrder and BavvbScanDB.bsfColOrder[opts.save]
    local copy = {}
    for i, c in ipairs(cols) do copy[#copy + 1] = { c = c, i = i } end
    local rank = {}
    for i, k in ipairs(saved or {}) do rank[k] = i end
    table.sort(copy, function(a, b)
      if (a.c.fixed and true or false) ~= (b.c.fixed and true or false) then return a.c.fixed and true or false end
      if (a.c.tail and true or false) ~= (b.c.tail and true or false) then return b.c.tail and true or false end -- tail columns last
      local ra, rb = rank[a.c.key] or (1000 + a.i), rank[b.c.key] or (1000 + b.i)
      if ra ~= rb then return ra < rb end
      return a.i < b.i
    end)
    cols = {}
    for _, x in ipairs(copy) do cols[#cols + 1] = x.c end
  end
  local t = CreateFrame("Frame", nil, parent)
  t.cols, t.opts, t.items, t.rows, t.offset = cols, opts, {}, {}, 0
  t.rowH = opts.rowH or 30
  t.head = CreateFrame("Frame", nil, t)
  t.head:SetPoint("TOPLEFT"); t.head:SetPoint("TOPRIGHT")
  t.head:SetHeight(26)
  if t.head.SetClipsChildren then t.head:SetClipsChildren(true) end -- columns wider than the list stop at its edge
  local hl = tex(t.head, "BORDER", C.line)
  hl:SetPoint("BOTTOMLEFT"); hl:SetPoint("BOTTOMRIGHT"); hl:SetHeight(1)
  local function widths()
    BavvbScanDB.bsfCols = BavvbScanDB.bsfCols or {}
    local k = opts.save or "table"
    BavvbScanDB.bsfCols[k] = BavvbScanDB.bsfCols[k] or {}
    return BavvbScanDB.bsfCols[k]
  end
  function t.Width(self, col) return widths()[col.key] or col.w or 80 end
  local function scale() return (UIParent and UIParent.GetEffectiveScale and UIParent:GetEffectiveScale()) or 1 end
  local function cursorX() local x = GetCursorPosition and GetCursorPosition() or 0; return x / scale() end
  t.headCells, t.grips = {}, {}
  for i, col in ipairs(cols) do
    local h = CreateFrame("Button", nil, t.head)
    h.label = text(h, 12, "medium", C.muted, col.align or "LEFT")
    h.arrow = symbol(h, 11, C.gold)
    if col.align == "RIGHT" then
      h.label:SetPoint("RIGHT", -8, 0)
      h.arrow:SetPoint("RIGHT", h.label, "LEFT", -3, 0) -- the arrow before a right-aligned label
    elseif col.align == "CENTER" then
      h.label:SetPoint("CENTER", 0, 0) -- centred, as the figures under it (Josh, 2026-12-13)
      h.arrow:SetPoint("LEFT", h.label, "RIGHT", 3, 0)
    else
      h.label:SetPoint("LEFT", 8, 0)
      h.arrow:SetPoint("LEFT", h.label, "RIGHT", 3, 0)
    end
    h:SetScript("OnClick", function()
      if t.droppedAt and GetTime and GetTime() - t.droppedAt < 0.3 then return end -- the end of a drag, not a click
      if opts.onSort and col.label ~= "" and not col.nosort then opts.onSort(col.key) end
    end)
    -- drag a header left or right to move its column (a gold line shows where it lands)
    if not col.fixed and not col.tail then
      h:RegisterForDrag("LeftButton")
      h:SetScript("OnDragStart", function(self)
        t.dragging = col
        t.marker:Show()
        self:SetScript("OnUpdate", function()
          local k = t:DropIndex()
          local pos = t:Positions()
          local x = (k <= #pos) and pos[k].x or (pos[#pos].x + pos[#pos].w)
          t.marker:ClearAllPoints()
          t.marker:SetPoint("TOPLEFT", t.head, "TOPLEFT", x - 1, 0)
        end)
      end)
      h:SetScript("OnDragStop", function(self)
        self:SetScript("OnUpdate", nil)
        t.marker:Hide()
        t.droppedAt = GetTime and GetTime() or 0
        local c = t.dragging
        t.dragging = nil
        if not c then return end
        local from
        for idx, cc in ipairs(t.cols) do if cc == c then from = idx end end
        local k = t:DropIndex()
        local to = (k > from) and (k - 1) or k
        local first, last = 1, #t.cols
        for idx, cc in ipairs(t.cols) do if cc.fixed then first = idx + 1 end end
        for idx = #t.cols, 1, -1 do if t.cols[idx].tail then last = idx - 1 end end
        t:Move(from, math.max(first, math.min(last, to)))
      end)
    end
    if col.tip then tipOn(h, col.tip) end
    t.headCells[i] = h
    -- the grip on the column's right edge: drag to resize, double-click for the default
    if not col.fixed and not col.tail then
      local g = CreateFrame("Button", nil, t.head)
      g:SetSize(9, 26)
      g:SetFrameLevel((h:GetFrameLevel() or 1) + 2)
      g.line = tex(g, "ARTWORK", C.line2)
      g.line:SetPoint("TOP", 0, -6); g.line:SetPoint("BOTTOM", 0, 6); g.line:SetWidth(1)
      g:SetScript("OnEnter", function(self) self.line:SetColorTexture(C.gold[1], C.gold[2], C.gold[3]) end)
      g:SetScript("OnLeave", function(self) if not self.drag then self.line:SetColorTexture(C.line2[1], C.line2[2], C.line2[3]) end end)
      g:SetScript("OnMouseDown", function(self)
        self.drag = { x = cursorX(), w = t:Width(col), f = col.fixed and 1 or t:Factor() }
        self:SetScript("OnUpdate", function(me)
          -- not narrower than its title plus a little room (Josh, 2026-12-13); the recipe column at least 140
          local least = col.min or math.max(44, math.floor((h.label:GetStringWidth() or 30) + 30))
          -- the dragged width on screen, saved as a share (divided by the scale at the drag's start)
          local shown = math.max(least, me.drag.w * me.drag.f + cursorX() - me.drag.x)
          local w = math.floor(shown / me.drag.f + 0.5)
          if w ~= widths()[col.key] then widths()[col.key] = w; t:Layout() end
        end)
      end)
      g:SetScript("OnMouseUp", function(self)
        self:SetScript("OnUpdate", nil)
        self.drag = nil
        self.line:SetColorTexture(C.line2[1], C.line2[2], C.line2[3])
      end)
      g:SetScript("OnDoubleClick", function() widths()[col.key] = nil; t:Layout() end)
      t.grips[col.key] = g
    end
  end
  t.marker = tex(t.head, "OVERLAY", C.gold)
  t.marker:SetSize(2, 26)
  t.marker:Hide()
  -- where a dragged header would land: before column k (#cols + 1 = at the end)
  function t.DropIndex(self)
    local x = cursorX() - (self.head:GetLeft() or 0)
    for k, p in ipairs(self:Positions()) do if x < p.x + p.w / 2 then return k end end
    return #self.cols + 1
  end
  -- moves column `from` to place `to`, in the headers and every row, and saves the order
  function t.Move(self, from, to)
    if not from or from == to then return end
    local function mv(arr) local x = table.remove(arr, from); table.insert(arr, to, x) end
    mv(self.cols); mv(self.headCells)
    for _, r in ipairs(self.rows) do
      mv(r.cells)
      for c, cc in ipairs(self.cols) do if cc.sub then r.flex = c end end
    end
    if opts.save then
      BavvbScanDB.bsfColOrder = BavvbScanDB.bsfColOrder or {}
      local keys = {}
      for _, cc in ipairs(self.cols) do keys[#keys + 1] = cc.key end
      BavvbScanDB.bsfColOrder[opts.save] = keys
    end
    self:Layout()
  end
  t.body = CreateFrame("Frame", nil, t)
  t.body:SetPoint("TOPLEFT", t.head, "BOTTOMLEFT")
  t.body:SetPoint("BOTTOMRIGHT", -8, 0)
  if t.body.SetClipsChildren then t.body:SetClipsChildren(true) end
  t.body:EnableMouseWheel(true)
  t.body:SetScript("OnMouseWheel", function(_, d) t:Scroll(-d * 3) end)
  -- a slim scrollbar
  t.bar = tex(t, "ARTWORK", C.line2)
  t.bar:SetWidth(4)
  t.empty = text(t.body, 13, "regular", C.faint, "CENTER")
  t.empty:SetPoint("TOP", 0, -40)

  -- The columns share the table's width (Josh, 2026-12-13: resizing the window should size the columns): each column's
  -- saved width is its share; fixed columns (the star) keep theirs. Minimum widths still hold.
  function t.Factor(self)
    local fixedW, flexW = 0, 0
    for _, col in ipairs(self.cols) do
      if col.fixed or col.tail then fixedW = fixedW + (col.tail and col.w or self:Width(col)) else flexW = flexW + self:Width(col) end
    end
    local avail = (self.body:GetWidth() or 0) - fixedW
    if avail <= 0 or flexW <= 0 then return 1 end
    return avail / flexW
  end
  function t.Positions(self)
    local f = self:Factor()
    local x, out = 0, {}
    for i, col in ipairs(self.cols) do
      local w = col.tail and col.w or col.fixed and self:Width(col) or math.floor(self:Width(col) * f)
      if col.min then w = math.max(w, col.min) end
      out[i] = { x = x, w = w }
      x = x + w
    end
    return out
  end

  local function makeRow(i)
    local r = CreateFrame("Button", nil, t.body)
    r:SetHeight(t.rowH)
    r:SetPoint("TOPLEFT", 0, -(i - 1) * t.rowH)
    r:SetPoint("TOPRIGHT", 0, -(i - 1) * t.rowH)
    if r.RegisterForClicks then r:RegisterForClicks("LeftButtonUp", "RightButtonUp") end
    r.bg = tex(r, "BACKGROUND", C.hover)
    r.bg:SetAllPoints(); r.bg:SetAlpha(0)
    r.mark = tex(r, "ARTWORK", C.gold)
    r.mark:SetPoint("TOPLEFT"); r.mark:SetPoint("BOTTOMLEFT"); r.mark:SetWidth(2); r.mark:Hide()
    -- zebra stripes instead of lines between rows (Josh, 2026-12-13: rows were hard to follow)
    r.stripe = tex(r, "BACKGROUND", { 1, 1, 1 }, 0.035)
    r.stripe:SetDrawLayer("BACKGROUND", -1)
    r.stripe:SetAllPoints(); r.stripe:Hide()
    r.cells = {}
    for c, col in ipairs(t.cols) do
      if col.key == "star" then
        local s = CreateFrame("Button", nil, r)
        s.label = symbol(s, 13, C.faint, "CENTER")
        s.label:SetPoint("CENTER")
        s.label:SetText("★")
        s:SetScript("OnClick", function() if r.item and opts.onStar then opts.onStar(r.item) end end)
        r.cells[c] = s
      elseif col.key == "add" then
        -- a count and Add on the row (Josh, 2026-12-13: the old window's inline way); Enter in the box adds too
        local a = CreateFrame("Frame", nil, r)
        t.addQty = t.addQty or {}
        local function key() return r.item and opts.addKey and opts.addKey(r.item) end
        a.box = box(a, 42, function() local k = key() return k and t.addQty[k] or "" end,
          function(text) local k = key() if k then t.addQty[k] = (text ~= "" and text) or nil end end, true)
        if a.box.SetNumeric then a.box:SetNumeric(true) end
        if a.box.SetMaxLetters then a.box:SetMaxLetters(4) end
        a.box:SetHeight(22)
        a.box:SetPoint("LEFT", 0, 0)
        a.hint = text(a.box, 13, "regular", C.faint, "RIGHT")
        a.hint:SetPoint("RIGHT", -8, 0)
        a.hint:SetText("1")
        local function add()
          if not (r.item and opts.onAdd) then return end
          local k = key()
          local n = tonumber(k and t.addQty[k] or "") or 1
          if k then t.addQty[k] = nil end
          a.box:SetText("")
          opts.onAdd(r.item, math.max(1, n))
        end
        a.box:HookScript("OnEnterPressed", add)
        a.box:HookScript("OnTextChanged", function(self) if (self:GetText() or "") == "" then a.hint:Show() else a.hint:Hide() end end)
        a.btn = button(a, "Add", nil, add, 44)
        a.btn:SetHeight(22)
        a.btn:SetPoint("LEFT", a.box, "RIGHT", 4, 0)
        a.btn.tip = { "Add to queue", "Queues the number in the box (blank = 1). Enter in the box does the same." }
        function a.SetText() end -- the table sets every cell's text; this one draws itself
        r.cells[c] = a
      else
        local f = text(r, 13, "regular", C.text, col.align or "LEFT")
        r.cells[c] = f
        if col.sub and not r.sub then
          r.sub = text(r, 11, "regular", C.muted, "LEFT")
          r.flex = c
        end
      end
    end
    r:SetScript("OnEnter", function(self)
      if self.item == nil then return end
      self.bg:SetAlpha(1)
      local id = opts.item and opts.item(self.item)
      if id and BavvbScanDB.itemTips then
        GameTooltip:SetOwner(self, "ANCHOR_CURSOR_RIGHT", 18, -14)
        pcall(GameTooltip.SetHyperlink, GameTooltip, "item:" .. id)
        GameTooltip:Show()
      elseif opts.tip then showTip(self, opts.tip(self.item)) end
    end)
    r:SetScript("OnLeave", function(self) self.bg:SetAlpha(self.isSel and 1 or 0); hideTip() end)
    r:SetScript("OnClick", function(self, mouse) if self.item ~= nil and opts.onClick then opts.onClick(self.item, mouse) end end)
    return r
  end

  function t.Layout(self)
    local pos = self:Positions()
    for i, h in ipairs(self.headCells) do
      h:ClearAllPoints()
      h:SetPoint("TOPLEFT", self.head, "TOPLEFT", pos[i].x, 0)
      h:SetSize(pos[i].w, 26)
      local g = self.grips[self.cols[i].key]
      if g then g:ClearAllPoints(); g:SetPoint("CENTER", self.head, "TOPLEFT", pos[i].x + pos[i].w, -13) end
    end
    local visible = math.max(1, math.floor((self.body:GetHeight() or 400) / self.rowH) + 1)
    for i = #self.rows + 1, visible do self.rows[i] = makeRow(i) end
    for _, r in ipairs(self.rows) do
      for c, cell in ipairs(r.cells) do
        cell:ClearAllPoints()
        if self.cols[c].key == "star" then
          cell:SetPoint("LEFT", r, "LEFT", pos[c].x, 0); cell:SetSize(pos[c].w, self.rowH)
        elseif self.cols[c].key == "add" then
          cell:SetPoint("LEFT", r, "LEFT", pos[c].x + 4, 0); cell:SetSize(pos[c].w - 8, self.rowH)
        elseif r.sub and c == r.flex then
          cell:SetPoint("TOPLEFT", r, "TOPLEFT", pos[c].x + 8, -5); cell:SetWidth(pos[c].w - 16)
          r.sub:ClearAllPoints()
          r.sub:SetPoint("TOPLEFT", cell, "BOTTOMLEFT", 0, -2); r.sub:SetWidth(pos[c].w - 16)
        else
          cell:SetPoint("LEFT", r, "LEFT", pos[c].x + 8, 0); cell:SetWidth(pos[c].w - 16)
        end
      end
    end
    self.visible = math.floor((self.body:GetHeight() or 400) / self.rowH)
    self.laidH = self.body:GetHeight()
    self:Draw()
  end

  function t.Scroll(self, d)
    local max = math.max(0, #self.items - (self.visible or 1))
    self.offset = math.max(0, math.min(max, self.offset + d))
    self:Draw()
  end

  -- scrolls so the item (opts.selected) is in view when it isn't (Josh, 2026-12-13: an exit switch moved it to the
  -- bottom, out of sight)
  function t.ShowSelected(self)
    if not opts.selected then return end
    for i, it in ipairs(self.items) do
      if opts.selected(it) then
        local vis = self.visible or 1
        if i <= self.offset then self.offset = i - 1
        elseif i > self.offset + vis then self.offset = i - vis end
        self:Draw()
        return
      end
    end
  end

  function t.SetItems(self, items, emptyText)
    -- laid out again whenever the height changed (Josh, 2026-12-13: on first open only one row showed; the window had
    -- no height yet when the rows were made)
    if #self.rows == 0 or self.laidH ~= self.body:GetHeight() then self:Layout() end
    self.items = items or {}
    self.emptyText = emptyText
    local max = math.max(0, #self.items - (self.visible or 1))
    if self.offset > max then self.offset = max end
    self:Draw()
  end

  function t.Draw(self)
    local key, desc = opts.sortKey and opts.sortKey(), opts.desc and opts.desc()
    for i, h in ipairs(self.headCells) do
      local col = self.cols[i]
      local on = key == col.key
      h.label:SetText(col.label)
      h.arrow:SetText(on and (desc and "↓" or "↑") or "")
      local c = on and C.gold or C.muted
      h.label:SetTextColor(c[1], c[2], c[3])
    end
    for i, r in ipairs(self.rows) do
      local item = self.items[self.offset + i]
      r.item = item
      if item == nil then r:Hide() else
        r:Show()
        local sel = opts.selected and opts.selected(item)
        r.isSel = sel
        if (self.offset + i) % 2 == 0 then r.stripe:Show() else r.stripe:Hide() end
        r:SetAlpha(opts.dim and opts.dim(item) and 0.45 or 1) -- e.g. a recipe this character doesn't know
        r.bg:SetColorTexture((sel and C.sel or C.hover)[1], (sel and C.sel or C.hover)[2], (sel and C.sel or C.hover)[3])
        r.bg:SetAlpha(sel and 1 or 0)
        if sel then r.mark:Show() else r.mark:Hide() end
        for c, cell in ipairs(r.cells) do
          local col = self.cols[c]
          if col.key == "star" then
            local on = opts.star and opts.star(item)
            local sc = on and C.gold or C.faint
            cell.label:SetTextColor(sc[1], sc[2], sc[3])
          elseif col.key == "add" then
            cell.box:Update()
            if (cell.box:GetText() or "") == "" then cell.hint:Show() else cell.hint:Hide() end
          else cell:SetText(opts.cell(item, col.key) or "") end
        end
        if r.sub then
          local s = opts.sub and opts.sub(item) or ""
          r.sub:SetText(s)
          local cell = r.cells[r.flex]
          cell:ClearAllPoints()
          if s == "" then cell:SetPoint("LEFT", r, "LEFT", (self:Positions()[r.flex].x) + 8, 0)
          else cell:SetPoint("TOPLEFT", r, "TOPLEFT", (self:Positions()[r.flex].x) + 8, -5) end
        end
      end
    end
    self.empty:SetText(#self.items == 0 and (self.emptyText or "") or "")
    -- scrollbar
    local total, vis = #self.items, self.visible or 1
    if total > vis then
      local h = self.body:GetHeight() or 400
      local bh = math.max(24, h * vis / total)
      local y = (h - bh) * self.offset / math.max(1, total - vis)
      self.bar:ClearAllPoints()
      self.bar:SetPoint("TOPRIGHT", self.body, "TOPRIGHT", 6, -y)
      self.bar:SetHeight(bh)
      self.bar:Show()
    else self.bar:Hide() end
  end

  t:SetScript("OnSizeChanged", function(self) self:Layout() end)
  return t
end

-- A small list under a button (Josh, 2026-12-13: the profession as a dropdown). items = { { label, onPick, current } };
-- a second click on the same button, a pick or Escape closes it.
local menu
local function showMenu(anchor, items)
  if not menu then
    menu = CreateFrame("Frame", "BavvbScanBSFMenu", UIParent)
    menu:Hide()
    menu:SetFrameStrata("DIALOG")
    menu:EnableMouse(true)
    menu.bg = tex(menu, "BACKGROUND", C.panel)
    menu.bg:SetAllPoints()
    border(menu, C.line2)
    menu.buttons = {}
    if UISpecialFrames then table.insert(UISpecialFrames, "BavvbScanBSFMenu") end
  end
  if menu:IsShown() and menu.anchor == anchor then menu:Hide() return end
  menu.anchor = anchor
  local w = 170
  for i, it in ipairs(items) do
    local b = menu.buttons[i]
    if not b then
      b = CreateFrame("Button", nil, menu)
      b:SetHeight(28)
      b.hl = tex(b, "BACKGROUND", C.hover)
      b.hl:SetAllPoints(); b.hl:SetAlpha(0)
      b.label = text(b, 13, "regular", C.text)
      b.label:SetPoint("LEFT", 12, 0)
      b:SetScript("OnEnter", function(self) self.hl:SetAlpha(1) end)
      b:SetScript("OnLeave", function(self) self.hl:SetAlpha(0) end)
      menu.buttons[i] = b
    end
    b:ClearAllPoints()
    b:SetPoint("TOPLEFT", 1, -1 - (i - 1) * 28); b:SetPoint("TOPRIGHT", -1, -1 - (i - 1) * 28)
    b.label:SetText(it[1])
    local c = it[3] and C.gold or C.text
    b.label:SetTextColor(c[1], c[2], c[3])
    w = math.max(w, (b.label:GetStringWidth() or 120) + 40)
    b:SetScript("OnClick", function() menu:Hide(); it[2]() end)
    b:Show()
  end
  for i = #items + 1, #menu.buttons do menu.buttons[i]:Hide() end
  menu:SetSize(w, #items * 28 + 2)
  menu:ClearAllPoints()
  menu:SetPoint("TOPLEFT", anchor, "BOTTOMLEFT", 0, -4)
  menu:Show()
end
local function hideMenu() if menu then menu:Hide() end end

-- ---------- the window ----------

local W, H = 860, 640
local win -- the frame
local state = { sel = nil, search = "" }
local hostPoints, hostClamped -- Blizzard's profession window's own anchors while it is moved off screen

local function db()
  BavvbScanDB.bsfWin = BavvbScanDB.bsfWin or {}
  return BavvbScanDB.bsfWin
end
local function hideBlizz() return BavvbScanDB.bsfHideBlizz ~= false end
local function host() return ProfessionsFrame or TradeSkillFrame end
local function hostOpen() local h = host() return h and h:IsShown() end

-- Blizzard's window just off the left edge of the screen (still open, nothing to click), or back where the game put it
local function blizzAway()
  local h = host()
  if not (h and h:IsShown()) or hostPoints then return end
  pcall(function()
    hostPoints = {}
    for i = 1, (h:GetNumPoints() or 0) do hostPoints[i] = { h:GetPoint(i) } end
    hostClamped = h.IsClampedToScreen and h:IsClampedToScreen() or false
    if h.SetClampedToScreen then h:SetClampedToScreen(false) end
    h:ClearAllPoints()
    h:SetPoint("TOPRIGHT", UIParent, "TOPLEFT", -100, 0)
  end)
end
local function blizzBack()
  local h = host()
  if not (h and hostPoints) then hostPoints = nil; return end
  pcall(function()
    h:ClearAllPoints()
    for _, pt in ipairs(hostPoints) do h:SetPoint((unpack or table.unpack)(pt)) end
    if h.SetClampedToScreen then h:SetClampedToScreen(hostClamped) end
  end)
  hostPoints = nil
end
-- the game's panel layout may put it back on screen: away again while BSF has it
if hooksecurefunc and UpdateUIPanelPositions then
  hooksecurefunc("UpdateUIPanelPositions", function()
    if hostPoints and hostOpen() and win and win:IsShown() then hostPoints = nil; blizzAway() end
  end)
end

-- The professions this character knows now, from the game (Josh, 2026-12-13: not every one it has ever opened):
-- GetProfessions (+ GetProfessionInfo), else the skill list (GetSkillLineInfo); nil when the game says nothing.
local function professionsNow()
  local names = {}
  local ok = pcall(function()
    if GetProfessions and GetProfessionInfo then
      for _, idx in ipairs({ GetProfessions() }) do
        if idx then local n = GetProfessionInfo(idx); if n then names[n] = true end end
      end
    end
  end)
  if next(names) == nil and GetNumSkillLines and GetSkillLineInfo then
    pcall(function()
      for i = 1, GetNumSkillLines() do
        local n, header = GetSkillLineInfo(i)
        if n and not header then names[n] = true end
      end
    end)
  end
  if not ok and next(names) == nil then return nil end
  return next(names) and names or nil
end

-- the profession shown: the open one, else the one picked, else the first this character knows
local function professions(fav)
  local now = professionsNow()
  if now then
    local list, seen = {}, {}
    for _, r in pairs(fav.recipes) do
      if now[r.profession] and not seen[r.profession] then seen[r.profession] = true; list[#list + 1] = r.profession end
    end
    if #list > 0 then table.sort(list); return list end
  end
  local list, seen = {}, {}
  local k = BavvbScanDB.known and BavvbScanDB.known[M.guid()] or {}
  for p in pairs(k) do if not seen[p] then seen[p] = true; list[#list + 1] = p end end
  if #list == 0 then for _, r in pairs(fav.recipes) do if not seen[r.profession] then seen[r.profession] = true; list[#list + 1] = r.profession end end end
  table.sort(list)
  return list
end
local function shownProfession(fav)
  if state.prof then return state.prof end -- picked in the dropdown, or the profession window that opened last
  if hostOpen() then local p = M.professionName(); if p then return p end end
  local list = professions(fav)
  for _, p in ipairs(list) do if p == BavvbScanDB.bsfProf then return p end end
  return list[1]
end

local function tab() return BavvbScanDB.bsfTab or "crafts" end

local refresh -- defined below

-- the item quality colour of a product (the game's cache, else none)
local function qualityColor(id)
  local q
  if C_Item and C_Item.GetItemQualityByID then local ok, v = pcall(C_Item.GetItemQualityByID, id); if ok then q = v end end
  if q and ITEM_QUALITY_COLORS and ITEM_QUALITY_COLORS[q] and q >= 2 then
    local c = ITEM_QUALITY_COLORS[q]
    return { c.r, c.g, c.b }
  end
  return nil
end

-- ---------- craft by craft (2.32, Josh 2026-12-14) ----------
local function itemNameOf(fav, id) return (((fav and fav.items) or {})[id] or {}).name or ("item " .. tostring(id)) end
local function units(n) return withCommas(math.floor((n or 0) + 0.5)) end
local function moneyRange(lo, hi)
  if lo and hi and math.abs(hi - lo) >= 1 then return money(lo) .. " - " .. money(hi) end
  return money(lo)
end
-- "good for N" as text: n crafts in a row keep the margin (walked up to 1000)
local function goodText(w, count)
  local n = w and w.n
  if n == nil then return paint("—", C.faint) end
  if count then
    if n >= count then return paint("all " .. count, C.muted) end
    return paint("good for " .. n, n == 0 and C.neg or C.amber)
  end
  if n >= 1000 then return paint("1000+", C.muted) end
  return n == 0 and paint("0", C.neg) or tostring(n)
end
-- the walk's steps as hover lines (the "good for N" hover, Crafts and Queue alike)
local function stepLines(fav, w, parts, title, pctKeep)
  local t = { { title } }
  local Core = BavvbScanFavCore
  for _, g in ipairs(Core.steps(w, parts)) do
    if g.fail then
      local why
      if w.reason == "margin" then
        local rec = w.crafts[g.from]
        local it = rec and w.ender and rec.items[w.ender]
        why = "over your margin: " .. itemNameOf(fav, w.ender) .. ((it and it.top) and (" at " .. money(it.top)) or "") .. " ends it"
      elseif w.reason == "listings" then why = itemNameOf(fav, w.ender) .. ": no more listed"
      else why = itemNameOf(fav, w.ender) .. " has no price" end
      t[#t + 1] = { paint("Craft " .. g.from, C.neg), money(g.lo) }
      t[#t + 1] = why
    else
      t[#t + 1] = { g.from == g.to and ("Craft " .. g.from) or ("Crafts " .. g.from .. "-" .. g.to), moneyRange(g.lo, g.hi) }
      local st, bo = {}, {}
      for j, p in ipairs(parts) do
        local nm = itemNameOf(fav, p.id)
        if g.sig[j] == "s" then st[#st + 1] = nm elseif g.sig[j] == "m" then bo[#bo + 1] = nm .. " (some from stock)" else bo[#bo + 1] = nm end
      end
      local line = (#st > 0 and (table.concat(st, " + ") .. " from stock") or "")
        .. ((#st > 0 and #bo > 0) and "; " or "") .. (#bo > 0 and (table.concat(bo, " + ") .. " bought") or "")
      if line ~= "" then t[#t + 1] = line end
    end
  end
  if w.n and w.n >= 1000 then t[#t + 1] = "... and on past 1,000 crafts." end
  t[#t + 1] = { gap = true }
  t[#t + 1] = { "Most a craft may cost (" .. tostring(pctKeep or "?"):gsub("%.0$", "") .. "%)", money(w.limit), dim = true }
  return t
end
-- a reagent's price bands for a hover: your units, then the listings, against its max price
local function bandLines(fav, res, id, cap, per)
  local t = { { itemNameOf(fav, id) .. (per and paint("   need " .. M.qtyText(per) .. " a craft", C.muted) or "") } }
  for _, b in ipairs(M.bandsFor(res, id, cap)) do
    if b.fixed then
      t[#t + 1] = { "AH price (no listings to walk)", money(b.fixed), dim = b.over }
    elseif b.stock then
      t[#t + 1] = { units(b.units) .. " in stock", moneyRange(b.lo, b.hi) .. paint(" paid", C.faint) }
    else
      t[#t + 1] = { (b.more and ("then " .. units(b.units) .. " more") or ("AH: " .. units(b.units))), moneyRange(b.lo, b.hi), dim = b.over }
      if b.cut then t[#t + 1] = paint("your max price falls in this band", C.gold) end
    end
  end
  t[#t + 1] = { gap = true }
  t[#t + 1] = cap and { "Your max price", money(cap) } or "No max price: nothing to buy within the crafts that keep your margin."
  return t
end

-- the Crafts table's cells
local CRAFT_COLS = {
  { key = "star", label = "", w = 26, fixed = true },
  { key = "name", label = "Recipe", w = 250, sub = true, min = 140 },
  { key = "exit", label = "Exit", w = 58, align = "CENTER", tip = { "Exit", "How the product is sold: AH, DE (disenchant) or Vendor. Click a recipe to switch its exit." } },
  { key = "cost", label = "Your cost", w = 92, align = "CENTER", tip = { "Your cost", "The next craft at its cheapest: your units first, each at what you paid (cheapest first), then the cheapest listings. The panel's reagent lines add up to it." } },
  { key = "market", label = "Market", w = 88, align = "CENTER", tip = { "Market cost", "The same craft with every reagent bought at today's cheapest listings (your stock left out)." } },
  { key = "vsmkt", label = "vs mkt", w = 62, align = "CENTER", tip = { "vs market", "Your cost against the market cost: green = yours is lower, red = higher." } },
  { key = "week", label = "vs 7d", w = 58, align = "CENTER", nosort = true, tip = { "vs 7d", "Cost now against its 7-day average: green = cheaper than usual, red = dearer." } },
  { key = "revenue", label = "Sells for", w = 88, align = "CENTER", tip = { "Sells for", "What one craft brings at the exit used, after the 5% AH cut." } },
  { key = "profit", label = "Profit", w = 90, align = "CENTER", tip = { "Profit", "Sells for minus Your cost: the next craft." } },
  { key = "ret", label = "Return", w = 64, align = "CENTER", tip = { "Return", "Profit as a % of Your cost." } },
  { key = "goodfor", label = "Good for", w = 70, align = "CENTER", nosort = true, tip = { "Good for", "How many crafts in a row keep your margin (Keep %), each judged on its own cost: your stock first, then the listings. Click a recipe: the panel's hover shows the steps." } },
  { key = "ours", label = "Sold/day", w = 72, align = "CENTER", tip = { "Sold/day", "Units of the product sold per day on this faction (our estimate from the hourly data, 7 days)." } },
  { key = "add", label = "", w = 104, tail = true, nosort = true },
}

-- the spike marker: the game's amber warning triangle after the price (Josh, 2026-12-13: the "!" was easy to miss)
local SPIKE_ICON = " |TInterface\\DialogFrame\\UI-Dialog-Icon-AlertNew:16:16:0:0|t"

-- cost now vs its 7-day average, worked out for rows on screen only (FavCore.costHistory is slow for whole lists)
local function weekTag(x)
  local fav = BavvbScanFavorites
  local h = x.row.cheapest and fav and M.prices(fav).history(x.rid)
  if not (h and h.avg and h.avg > 0) then return "" end
  local p = x.row.cheapest / h.avg - 1
  if math.floor(math.abs(p) * 100 + 0.5) == 0 then return "" end
  return paint(pct(p), p < 0 and C.pos or C.neg)
end

local function craftCell(x, key)
  if key == "name" then
    local qc = x.product and qualityColor(x.product)
    return qc and paint(x.name, qc) or x.name
  elseif key == "exit" then return paint(x.used and (x.used.name == "Disenchant" and "DE" or x.used.name) or "—", C.muted)
  elseif key == "cost" then return money(x.cost)
  elseif key == "market" then return money(x.mktCost)
  elseif key == "vsmkt" then
    if not x.vsMkt then return paint("—", C.faint) end
    if math.floor(math.abs(x.vsMkt) * 100 + 0.5) == 0 then return paint("0%", C.muted) end
    return paint(pct(x.vsMkt), x.vsMkt < 0 and C.pos or C.neg)
  elseif key == "goodfor" then
    local fav = BavvbScanFavorites
    local c = fav and M.fullWalk(fav, x.rid)
    return goodText(c and c.walk)
  elseif key == "week" then return weekTag(x)
  elseif key == "revenue" then return money(x.revenue) .. ((x.spike and x.used and x.used.name == "AH") and SPIKE_ICON or "")
  elseif key == "profit" then return profit(x.profit)
  elseif key == "ret" then return x.ret and paint(pct(x.ret), x.ret >= 0 and C.pos or C.neg) or paint("—", C.faint)
  elseif key == "ours" then return paint(perDay(x.ours), C.muted) end
  return ""
end
local function craftSub(x)
  local parts = {}
  local held = x.product and M.stockCount(x.product) or 0
  local target = x.product and M.craftedTarget(x.product)
  if target then -- green once the target is met (Josh, 2026-12-13)
    parts[#parts + 1] = (held >= target and paint(held .. " held", C.pos) or (held .. " held")) .. " · target " .. target
  elseif held > 0 then parts[#parts + 1] = held .. " held" end
  if x.queued then parts[#parts + 1] = paint(x.queued .. " queued", C.gold) end
  if not x.known and x.star then parts[#parts + 1] = "not known here" end
  return table.concat(parts, paint("  ·  ", C.faint))
end
-- The row's hover, read like a small statement (Josh, 2026-12-13): what it sells for, less your cost, the profit.
-- "Your cost" uses your stock where it's cheaper than buying today; "Market cost" = buying it all today (only shown
-- when it differs).
local function craftTip(x)
  local qc = x.product and qualityColor(x.product)
  local t = { { x.name, qc } }
  local exit = x.used and x.used.name or "no exit"
  t[#t + 1] = { "Sells for" .. paint("  " .. (exit == "AH" and "AH, after the 5% cut" or exit), C.faint), money(x.revenue) }
  -- 2.32 (Josh, 2026-12-14): the next craft at its cheapest, and the market cost beside it for a feel of the market
  local function retTag(p, c) return (p and c and c > 0) and paint("   " .. pct(p / c), p >= 0 and C.pos or C.neg) or "" end
  t[#t + 1] = { "Your cost (next craft)", x.cost and (MINUS() .. money(x.cost)) or money(nil) }
  t[#t + 1] = { "Profit" .. retTag(x.profit, x.cost), profit(x.profit), total = true }
  t[#t + 1] = { gap = true }
  t[#t + 1] = { "Market cost (buy all now)", money(x.mktCost), dim = true }
  if x.vsMkt then t[#t + 1] = { "You vs market", paint(pct(x.vsMkt), x.vsMkt <= 0 and C.pos or C.neg), dim = true } end
  if x.spike and x.used and x.used.name == "AH" then
    -- the AH price looks like a spike (someone bought out the cheap listings): what it'd be at the 7-day price
    t[#t + 1] = { gap = true }
    t[#t + 1] = { paint("Likely a spike", C.amber) .. SPIKE_ICON, paint(string.format("%.1fx", x.spike.ratio) .. " the 7-day price", C.amber) }
    t[#t + 1] = { "7-day price", money(x.spike.week), dim = true }
    if x.spike.profit then t[#t + 1] = { "Profit at the 7-day price", profit(x.spike.profit), dim = true } end
  end
  -- (Held and Sold per day left out, Josh 2026-12-14: the row and its columns show them)
  if not x.known then t[#t + 1] = "This character doesn't know this recipe." end
  t[#t + 1] = "Click for its reagents · right-click to add it to Stock"
  return t
end

-- ---------- the recipe detail panel (step 3) ----------
-- Beside the Crafts list when a recipe is selected (the mock-up's panel; Josh, 2026-12-13: he opens Blizzard's window
-- only for an item tooltip or the reagents, so both are here): the product, its three figures (your cost, sells for,
-- profit + return; market and inventory as in the hover), the exit when there are several, each reagent with its icon
-- (the game's tooltip on hover), Have / Need (both accounts), the price each and the line's cost (an "inventory" tag
-- where your units are cheaper than buying; a crafted reagent's ingredients under it), the 7-day cost, and Add to queue.

local function itemIcon(id)
  local t
  if C_Item and C_Item.GetItemIconByID then local ok, v = pcall(C_Item.GetItemIconByID, id); if ok then t = v end end
  if not t and GetItemIcon then local ok, v = pcall(GetItemIcon, id); if ok then t = v end end
  return t or "Interface\\Icons\\INV_Misc_QuestionMark"
end
local function itemTip(owner, id)
  if not id then return end
  GameTooltip:SetOwner(owner, "ANCHOR_CURSOR_RIGHT", 18, -14)
  pcall(GameTooltip.SetHyperlink, GameTooltip, "item:" .. id)
  GameTooltip:Show()
end
-- an icon with a thin border in the item's quality colour; hover = the game's item tooltip
local function iconButton(parent, size)
  local b = CreateFrame("Button", nil, parent)
  b:SetSize(size, size)
  b.icon = b:CreateTexture(nil, "ARTWORK")
  b.icon:SetPoint("TOPLEFT", 1, -1); b.icon:SetPoint("BOTTOMRIGHT", -1, 1)
  b.icon:SetTexCoord(0.08, 0.92, 0.08, 0.92)
  border(b, C.line2)
  b:SetScript("OnEnter", function(self) itemTip(self, self.item) end)
  b:SetScript("OnLeave", hideTip)
  function b.SetItem(self, id)
    self.item = id
    self.icon:SetTexture(itemIcon(id))
    setEdges(self, (id and qualityColor(id)) or C.line2)
  end
  return b
end

local DETAIL_W = 350
local function makeDetail(parent, onClose) -- onClose: the × (default: deselect on the Crafts tab)
  local d = CreateFrame("Frame", nil, parent)
  d:SetWidth(DETAIL_W)
  d.bg = tex(d, "BACKGROUND", { 0.090, 0.102, 0.125 })
  d.bg:SetAllPoints()
  local edge = tex(d, "BORDER", C.line)
  edge:SetPoint("TOPLEFT"); edge:SetPoint("BOTTOMLEFT"); edge:SetWidth(1)
  -- header
  d.icon = iconButton(d, 38)
  d.icon:SetPoint("TOPLEFT", 14, -14)
  d.name = text(d, 15, "semi", C.text)
  d.name:SetPoint("TOPLEFT", d.icon, "TOPRIGHT", 10, -1)
  d.name:SetPoint("RIGHT", d, "RIGHT", -130, 0)
  d.meta = text(d, 12, "regular", C.muted)
  d.meta:SetPoint("TOPLEFT", d.name, "BOTTOMLEFT", 0, -4)
  d.meta:SetPoint("RIGHT", d, "RIGHT", -14, 0)
  d.close = button(d, "×", "ghost", onClose or function() state.sel = nil; refresh() end, 26)
  d.close:SetPoint("TOPRIGHT", -8, -10)
  -- Stock: add the product, or change its target (Josh, 2026-12-13: there was no way to add a crafted good)
  d.stock = button(d, "Add to Stock", "ghost", nil)
  d.stock:SetHeight(24)
  d.stock:SetPoint("RIGHT", d.close, "LEFT", -4, 0)
  -- the three figures
  d.stats = {}
  local sw = math.floor((DETAIL_W - 28 - 16) / 3)
  for i = 1, 3 do
    local b = CreateFrame("Frame", nil, d)
    b:SetSize(sw, 54)
    b:SetPoint("TOPLEFT", d, "TOPLEFT", 14 + (i - 1) * (sw + 8), -66)
    b.bg = tex(b, "BACKGROUND", C.panel)
    b.bg:SetAllPoints()
    border(b, C.line)
    b.k = text(b, 11, "regular", C.muted)
    b.k:SetPoint("TOPLEFT", 8, -7); b.k:SetPoint("RIGHT", -6, 0)
    b.v = text(b, 16, "semi", C.text)
    b.v:SetPoint("BOTTOMLEFT", 8, 8); b.v:SetPoint("RIGHT", -6, 0)
    d.stats[i] = b
  end
  d.note = text(d, 12, "regular", C.muted)
  d.note:SetPoint("TOPLEFT", 14, -132)
  d.note:SetPoint("RIGHT", d, "RIGHT", -110, 0)
  -- the margin, editable where the figures are read (Josh, 2026-12-14: the recipe's own Keep %)
  d.keep = button(d, "Keep 10%", "ghost", nil)
  d.keep:SetHeight(22)
  d.keep:SetPoint("TOPRIGHT", d, "TOPRIGHT", -12, -127)
  -- one line each, with a hover: the market cost (per reagent, yours against the market) and good for N (the steps)
  local function hoverLine(y)
    local b = CreateFrame("Button", nil, d)
    b:SetHeight(18)
    b:SetPoint("TOPLEFT", 14, y); b:SetPoint("RIGHT", d, "RIGHT", -14, 0)
    b.t = text(b, 12, "regular", C.muted)
    b.t:SetPoint("LEFT", 0, 0); b.t:SetPoint("RIGHT", 0, 0)
    b:SetScript("OnEnter", function(self) if self.tip then showTip(self, type(self.tip) == "function" and self.tip() or self.tip) end end)
    b:SetScript("OnLeave", hideTip)
    return b
  end
  d.market = hoverLine(-156)
  d.good = hoverLine(-176)
  -- exits (when there are several)
  d.exitLabel = text(d, 12, "regular", C.muted)
  d.exitLabel:SetText("Exit")
  d.exits = {}
  -- reagents
  d.rhead = text(d, 11, "medium", C.muted)
  d.rhead:SetText("REAGENTS")
  -- the reagents as a small bill (Josh, 2026-12-14: unit cost first, to tally one craft): Each and Cost in aligned
  -- columns, a total row = the Your cost card; have / need and the max price in the grey line under the name
  d.rhead2 = text(d, 11, "medium", C.muted, "RIGHT")
  d.rhead2:SetText("COST")
  d.rhead2:SetWidth(64)
  d.rhead3 = text(d, 11, "medium", C.muted, "RIGHT")
  d.rhead3:SetText("EACH")
  d.rhead3:SetWidth(64)
  d.totRule = tex(d, "ARTWORK", C.line2)
  d.totRule:SetHeight(1)
  d.totL = text(d, 13, "semi", C.text)
  d.totR = text(d, 13, "semi", C.text, "RIGHT")
  d.totR:SetWidth(100)
  -- what-if prices (Josh, 2026-12-17): click a reagent's Each to try another unit price; the bill's total and the
  -- Your cost / Profit cards show the result in amber. Panel only (the list, Queue, Good for and max prices stay
  -- real); cleared on Reset or when another recipe is shown.
  d.wi = { items = {} }
  d.wiReset = button(d, "Reset what-if", "ghost", function() d.wi.items = {}; d.wi.sale = nil; refresh() end)
  d.wiReset:SetHeight(20)
  d.wiReset:Hide()
  -- the same for the sale (Josh, 2026-12-25): click the Sells for card and type an AH listing price for one unit, before
  -- the cut; the card shows it after the cut and Profit follows. Always judged as an AH sale, whatever the exit used.
  local sale = d.stats[2]
  d.saleBtn = CreateFrame("Button", nil, sale)
  d.saleBtn:SetAllPoints()
  d.saleBtn:SetScript("OnEnter", function(self) setEdges(sale, C.golddim); showTip(self, d.saleTip) end)
  d.saleBtn:SetScript("OnLeave", function() setEdges(sale, d.wi.sale and C.amber or C.line); hideTip() end)
  d.saleEdit = box(sale, 90, function() return d.saleStart or "" end, function(t)
    -- left as it was, or another recipe is shown by now: no change
    if d.saleRid ~= d.wi.rid or t == d.saleStart then return end
    if (t or ""):gsub("%s+", "") == "" then d.wi.sale = nil
    else
      local c = parseMoney(t)
      if c then d.wi.sale = c end -- unreadable text: no change
    end
    C_Timer.After(0, refresh)
  end, true)
  d.saleEdit:SetPoint("BOTTOMLEFT", 6, 5)
  d.saleEdit:HookScript("OnEditFocusLost", function(self) self:Hide(); sale.v:Show(); d.saleBtn:Show() end)
  d.saleEdit:Hide()
  d.saleBtn:SetScript("OnClick", function(self)
    hideTip()
    d.saleRid = d.wi.rid
    d.saleStart = plainMoney(d.wi.sale or d.item.row.ahPrice)
    sale.v:Hide(); self:Hide()
    d.saleEdit:Show()
    d.saleEdit:SetText(d.saleStart)
    d.saleEdit:SetFocus()
    d.saleEdit:HighlightText()
  end)
  d.lines = {}
  d.week = text(d, 12, "regular", C.muted)
  d.week:SetPoint("RIGHT", d, "RIGHT", -14, 0)
  -- footer: Add to queue
  d.foot = CreateFrame("Frame", nil, d)
  d.foot:SetPoint("BOTTOMLEFT"); d.foot:SetPoint("BOTTOMRIGHT")
  d.foot:SetHeight(52)
  local fl = tex(d.foot, "BORDER", C.line)
  fl:SetPoint("TOPLEFT"); fl:SetPoint("TOPRIGHT"); fl:SetHeight(1)
  -- − count + and Add to queue, all one height (Josh, 2026-12-13: the box and button looked off together)
  local function step(n) state.addQty = math.max(1, math.min(9999, (state.addQty or 1) + n)); d.qty:Update() end
  d.minus = button(d.foot, "-", nil, function() step(-1) end, 28)
  d.minus:SetHeight(28)
  d.minus:SetPoint("LEFT", 14, 0)
  d.qty = box(d.foot, 48, function() return tostring(state.addQty or 1) end,
    function(t) local n = math.floor(tonumber(t) or 1); state.addQty = math.max(1, math.min(9999, n)) end, true)
  d.qty:SetHeight(28)
  d.qty:SetJustifyH("CENTER")
  d.qty:SetPoint("LEFT", d.minus, "RIGHT", -1, 0)
  d.plus = button(d.foot, "+", nil, function() step(1) end, 28)
  d.plus:SetHeight(28)
  d.plus:SetPoint("LEFT", d.qty, "RIGHT", -1, 0)
  d.add = button(d.foot, "Add to queue", "primary", function()
    if d.qty:HasFocus() then d.qty:ClearFocus() end
    local x = d.item
    if not x then return end
    state.note = M.queueAdd(x.rid, state.addQty or 1, x.name)
    state.addQty = nil
    refresh()
  end)
  d.add:SetHeight(28)
  d.add:SetPoint("LEFT", d.plus, "RIGHT", 10, 0)
  d.queued = text(d.foot, 12, "regular", C.muted)
  d.queued:SetPoint("LEFT", d.add, "RIGHT", 10, 0)
  -- after an add, a link straight to the Queue (Josh, 2026-12-13: Crafts -> Queue was a trip to the tabs)
  d.open = button(d.foot, "Open queue", "ghost", function() BavvbScanDB.bsfTab = "queue"; state.note = nil; refresh() end)
  d.open:SetHeight(24)
  d.open:SetPoint("RIGHT", d.foot, "RIGHT", -10, 0)
  d.queued:SetPoint("RIGHT", d.open, "LEFT", -6, 0)

  -- one reagent line (a pooled row): icon, name (+ inventory tag), price each under it, have / need, cost
  local function line(i)
    local r = d.lines[i]
    if r then return r end
    r = CreateFrame("Frame", nil, d)
    r:SetHeight(34)
    r.icon = iconButton(r, 26)
    r.icon:SetPoint("LEFT", 0, 0)
    r.name = text(r, 13, "regular", C.text)
    r.name:SetPoint("TOPLEFT", r.icon, "TOPRIGHT", 8, -1)
    r.name:SetPoint("RIGHT", r, "RIGHT", -128, 0)
    r.each = text(r, 11, "regular", C.muted)
    r.each:SetPoint("TOPLEFT", r.name, "BOTTOMLEFT", 0, -2)
    r.each:SetPoint("RIGHT", r, "RIGHT", 0, 0) -- the grey line under the name takes the full width
    r.have = text(r, 13, "regular", C.text, "RIGHT") -- Each, on the name's line
    r.have:SetPoint("TOPRIGHT", r, "TOPRIGHT", -64, -1)
    r.have:SetWidth(64)
    r.cost = text(r, 13, "regular", C.text, "RIGHT")
    r.cost:SetPoint("TOPRIGHT", r, "TOPRIGHT", 0, -1)
    r.cost:SetWidth(64)
    -- Each is clickable: a box in its place for a what-if unit price (Enter = use it, empty = back to the real price,
    -- Esc = leave it as it was)
    r.wiBtn = CreateFrame("Button", nil, r)
    r.wiBtn:SetPoint("TOPRIGHT", r, "TOPRIGHT", -64, 2)
    r.wiBtn:SetSize(66, 18)
    r.wiBtn:SetScript("OnEnter", function(self)
      showTip(self, { { "Try another price" }, "Click to type a unit price for " .. (r.wiName or "this reagent") .. " (e.g. 1g50s, 72s, or 1.5 for 1g 50s).",
        "The total and the Your cost / Profit cards show what the craft would cost. Empty = the real price again." })
    end)
    r.wiBtn:SetScript("OnLeave", hideTip)
    r.wiEdit = box(r, 72, function() return r.wiStart or "" end, function(t)
      if not r.wiItem then return end
      if (t or ""):gsub("%s+", "") == "" then d.wi.items[r.wiItem] = nil
      else
        local c = parseMoney(t)
        if c then d.wi.items[r.wiItem] = c end -- unreadable text: no change
      end
      C_Timer.After(0, refresh)
    end, true)
    r.wiEdit:SetHeight(20)
    r.wiEdit:SetPoint("TOPRIGHT", r, "TOPRIGHT", -62, 2)
    r.wiEdit:HookScript("OnEditFocusLost", function(self) self:Hide(); r.have:Show() end)
    r.wiEdit:Hide()
    r.wiBtn:SetScript("OnClick", function()
      hideTip()
      r.wiStart = plainMoney(r.wiEach)
      r.have:Hide()
      r.wiEdit:Show()
      r.wiEdit:SetText(r.wiStart)
      r.wiEdit:SetFocus()
      r.wiEdit:HighlightText()
    end)
    local ln = tex(r, "BORDER", C.rowline)
    ln:SetPoint("BOTTOMLEFT"); ln:SetPoint("BOTTOMRIGHT"); ln:SetHeight(1)
    r.sub = text(r, 11, "regular", C.faint) -- a crafted reagent's ingredients
    r.sub:SetPoint("TOPLEFT", r.each, "BOTTOMLEFT", 0, -2)
    r.sub:SetPoint("RIGHT", r, "RIGHT", 0, 0)
    d.lines[i] = r
    return r
  end

  function d.Set(self, x)
    self.item = x
    if self.wi.rid ~= x.rid then
      self.wi = { rid = x.rid, items = {} }
      if self.saleEdit:IsShown() then self.saleEdit:ClearFocus() end
    end
    local fav = BavvbScanFavorites
    local row = x.row
    self.icon:SetItem(x.product)
    local qc = x.product and qualityColor(x.product)
    self.name:SetText(x.name)
    local nc = qc or C.text
    self.name:SetTextColor(nc[1], nc[2], nc[3])
    local made = (fav.recipes[x.rid] or {}).made or 1
    local target = x.product and M.craftedTarget(x.product)
    if target then
      self.stock:SetLabel("Stock " .. M.stockCount(x.product) .. " / " .. target)
      self.stock.tip = { "Stock", "Held / target across both accounts. Click to change the target (0 removes it)." }
      self.stock.onClick = function() if BavvbScanAskTarget then BavvbScanAskTarget(x.product, "c", x.name) end end
    else
      self.stock:SetLabel("Add to Stock")
      self.stock.tip = { "Add to Stock", "Keep a few of these across both accounts (target 5); the Stock tab tops them up." }
      self.stock.onClick = function() if BavvbScanAddToStock then BavvbScanAddToStock(x.product, "c", x.name) end end
    end
    if x.product then self.stock:Show() else self.stock:Hide() end
    local parts = { "Makes " .. M.qtyText(made) }
    if self.wi.sale then parts[#parts + 1] = paint("listed at ", C.amber) .. money(self.wi.sale) .. " each"
    elseif row.ahPrice then parts[#parts + 1] = "AH " .. money(row.ahPrice) .. " each" end
    parts[#parts + 1] = (x.ours and (perDay(x.ours) .. " sold/day")) or "no sales seen"
    self.meta:SetText(table.concat(parts, paint("  ·  ", C.faint)))
    -- figures: the next craft at its cheapest (2.32, Josh 2026-12-14)
    local res = M.prices(fav)
    local cw = M.fullWalk(fav, x.rid)
    local w = cw.walk
    local first = w.crafts[1]
    self.stats[1].k:SetText("Your cost (next craft)")
    self.stats[1].v:SetText(money(x.cost))
    self.stats[2].k:SetText("Sells for" .. (x.used and ("  (" .. (x.used.name == "Disenchant" and "DE" or x.used.name) .. ")") or ""))
    self.stats[2].v:SetText(money(x.revenue) .. ((x.spike and x.used and x.used.name == "AH") and SPIKE_ICON or ""))
    self.stats[3].k:SetText("Profit (next craft)")
    self.stats[3].v:SetText(profit(x.profit))
    setEdges(self.stats[3], x.profit and (x.profit >= 0 and { 0.22, 0.42, 0.27 } or { 0.45, 0.22, 0.22 }) or C.line)
    self.note:SetText((x.ret and (paint(pct(x.ret), x.ret >= 0 and C.pos or C.neg) .. " return on cost") or "")
      .. (x.used and x.used.name == "AH" and paint("  ·  after the 5% AH cut", C.faint) or ""))
    local keep = M.pctOf(x.rid)
    self.keep:SetLabel("Keep " .. M.pctText(keep))
    self.keep.tip = { "Your margin", "This recipe keeps at least this % return on cost (its own Keep %, as on the Queue). Click to change it." }
    self.keep.onClick = function() if BavvbScanAskReturn then BavvbScanAskReturn(x.rid, x.name) end end
    -- the market cost, and yours against it; hover: each reagent
    self.market.t:SetText("Market cost " .. money(x.mktCost) .. (x.vsMkt and ("   ·   you " .. paint(pct(x.vsMkt), x.vsMkt <= 0 and C.pos or C.neg)) or ""))
    self.market.tip = function()
      -- your stock (yours vs market), then what you hold none of and simply buy (one price; Josh, 2026-12-14)
      local t = { { "Next craft: yours vs market" } }
      local mk = cw.marketWalk and cw.marketWalk.crafts[1]
      local own, buy = {}, {}
      for k, l in ipairs(row.lines) do
        local pt = first and first.parts[k]
        local a = pt and pt.c
        local b = mk and mk.parts[k] and mk.parts[k].c
        local label = M.qtyText(l.qty) .. " " .. (l.name or "?")
        if pt and (pt.s or 0) > 1e-9 then own[#own + 1] = { label, money(a) .. paint(" vs ", C.faint) .. money(b), dim = true }
        else buy[#buy + 1] = { label, money(a), dim = true } end
      end
      if #own > 0 then
        t[#t + 1] = paint("From your stock: yours vs market", C.muted)
        for _, x2 in ipairs(own) do t[#t + 1] = x2 end
      end
      if #buy > 0 then
        if #own > 0 then t[#t + 1] = { gap = true } end
        t[#t + 1] = paint("Bought (you hold none)", C.muted)
        for _, x2 in ipairs(buy) do t[#t + 1] = x2 end
      end
      t[#t + 1] = { "Total", money(x.cost) .. paint(" vs ", C.faint) .. money(x.mktCost), total = true }
      t[#t + 1] = "Market = the same craft with every reagent bought at today's cheapest listings."
      return t
    end
    -- good for N at the margin; hover: the steps
    local endName = w.ender and itemNameOf(fav, w.ender)
    if w.n == nil then self.good.t:SetText(paint("Good for: no exit priced", C.faint))
    else
      self.good.t:SetText("Good for " .. paint(w.n >= 1000 and "1000+" or tostring(w.n), w.n == 0 and C.neg or C.text) .. " crafts at " .. M.pctText(keep)
        .. ((endName and w.n < 1000) and paint("   ·   " .. endName .. (w.reason == "margin" and " ends it" or (w.reason == "listings" and " runs out" or " unpriced")), C.amber) or ""))
    end
    self.good.tip = function() return stepLines(fav, w, cw.parts, x.name .. ": craft by craft", keep) end
    -- exits: a switch when the recipe has several (the queue uses the same exit)
    local y = -200
    for _, b in ipairs(self.exits) do b:Hide() end
    if x.names and #x.names > 1 then
      self.exitLabel:ClearAllPoints()
      self.exitLabel:SetPoint("TOPLEFT", 14, y - 6)
      self.exitLabel:Show()
      local prev
      for i, name in ipairs(x.names) do
        local b = self.exits[i] or button(self, "", nil, nil)
        self.exits[i] = b
        b:SetHeight(22)
        local value
        for _, e in ipairs(row.exits) do if e.name == name then value = e.value end end
        b:SetLabel((name == "Disenchant" and "DE" or name) .. "  " .. money(value))
        local on = x.used and x.used.name == name
        setEdges(b, on and C.golddim or C.line2)
        local tc = on and C.text or C.muted
        b.label:SetTextColor(tc[1], tc[2], tc[3])
        b.onClick = function() BavvbScanShop().exits[x.rid] = name; state.follow = true; refresh() end
        b:ClearAllPoints()
        if prev then b:SetPoint("LEFT", prev, "RIGHT", 6, 0) else b:SetPoint("LEFT", self.exitLabel, "RIGHT", 10, 0) end
        b:Show()
        prev = b
      end
      y = y - 34
    else self.exitLabel:Hide() end
    -- reagents
    self.rhead:ClearAllPoints(); self.rhead:SetPoint("TOPLEFT", 14, y - 8)
    self.rhead2:ClearAllPoints(); self.rhead2:SetPoint("TOPRIGHT", -14, y - 8)
    self.rhead3:ClearAllPoints(); self.rhead3:SetPoint("TOPRIGHT", -78, y - 8)
    y = y - 26
    local n = 0
    local wiOn = next(self.wi.items) ~= nil
    local wiTotal = 0 -- the next craft with the what-if prices (nil once a line is unpriced)
    for _, l in ipairs(row.lines) do
      n = n + 1
      local r = line(n)
      r:ClearAllPoints()
      r:SetPoint("TOPLEFT", 14, y); r:SetPoint("TOPRIGHT", -14, y)
      r.icon:SetItem(l.item)
      -- the next craft's units of it: from your stock (at what you paid) or bought (the cheapest listings)
      local pt = first and first.parts[n]
      local lc = pt and pt.c
      local tag = ""
      if pt and lc then
        if (pt.b or 0) <= 1e-9 then tag = paint("  stock", C.blue)
        elseif (pt.s or 0) > 1e-9 then tag = paint("  part stock", C.blue) end
      end
      r.name:SetText(M.qtyText(l.qty) .. " " .. (l.name or "?") .. tag)
      local each = lc and (lc / l.qty) or l.unit
      local src = l.source == "vendor" and "  vendor" or (l.source == "craft" and "  crafted" or "")
      local cap = w.caps[l.item]
      local have = l.item and M.stockCount(l.item) or 0
      local need = l.qty
      r.each:SetText(paint("have ", C.faint) .. paint(tostring(have), have >= need and C.pos or C.muted) .. paint(" / need " .. M.qtyText(need), C.faint)
        .. (cap and (paint("  ·  max ", C.faint) .. money(cap)) or "") .. paint(src, C.faint))
      -- hover: its price bands (your units, then the listings) against the max price
      local item, qty = l.item, l.qty
      r:EnableMouse(true)
      r:SetScript("OnEnter", function(self) showTip(self, bandLines(fav, res, item, cap, qty)) end)
      r:SetScript("OnLeave", hideTip)
      local ov = l.item and self.wi.items[l.item]
      r.wiItem, r.wiName, r.wiEach = l.item, l.name, ov or each
      if l.item then r.wiBtn:Show() else r.wiBtn:Hide() end
      r.wiEdit:Hide(); r.have:Show()
      if ov then
        r.have:SetText(money(ov)); r.have:SetTextColor(C.amber[1], C.amber[2], C.amber[3])
        r.cost:SetText(money(ov * l.qty)); r.cost:SetTextColor(C.amber[1], C.amber[2], C.amber[3])
      else
        r.have:SetText(each and money(each) or paint("unpriced", C.neg)) -- Each
        r.cost:SetText(lc and money(lc) or paint("—", C.faint))
        r.have:SetTextColor(C.text[1], C.text[2], C.text[3]); r.cost:SetTextColor(C.text[1], C.text[2], C.text[3])
      end
      local lineCost = ov and (ov * l.qty) or lc
      if wiTotal and lineCost then wiTotal = wiTotal + lineCost else wiTotal = nil end
      local h = 34
      if l.craft and l.craft.used and l.craft.lines then
        local sub = {}
        for _, sl in ipairs(l.craft.lines) do sub[#sub + 1] = M.qtyText(sl.qty) .. " " .. (sl.name or "?") end
        r.sub:SetText("made from " .. table.concat(sub, ", "))
        h = 48
      else r.sub:SetText("") end
      r:SetHeight(h)
      r:Show()
      y = y - h
    end
    for i = n + 1, #self.lines do self.lines[i]:Hide() end
    -- the total: the next craft (= the Your cost card)
    self.totRule:ClearAllPoints()
    self.totRule:SetPoint("TOPLEFT", 14, y - 4); self.totRule:SetPoint("TOPRIGHT", -14, y - 4)
    self.totL:ClearAllPoints(); self.totL:SetPoint("TOPRIGHT", -120, y - 12)
    self.totR:ClearAllPoints(); self.totR:SetPoint("TOPRIGHT", -14, y - 12)
    if wiOn then
      self.totL:SetText(paint("What-if", C.amber) .. paint("   (real " .. money(x.cost) .. paint(")", C.faint), C.faint))
      self.totR:SetText(wiTotal and money(wiTotal) or paint("unpriced", C.neg))
      self.totR:SetTextColor(C.amber[1], C.amber[2], C.amber[3])
    else
      self.totL:SetText("Next craft")
      self.totR:SetText(money(x.cost))
      self.totR:SetTextColor(C.text[1], C.text[2], C.text[3])
    end
    -- the cards follow the what-if cost and / or listing price (amber = a typed figure is in it)
    local ws = self.wi.sale
    local cut = fav.settings.ahCut
    local wCost = x.cost
    if wiOn then wCost = wiTotal end
    local wRev = x.revenue
    if ws then wRev = ws * made * (1 - cut) end
    local wp = (wRev and wCost) and (wRev - wCost) or nil
    local c1, c2 = wiOn and C.amber or C.text, ws and C.amber or C.text
    self.stats[1].v:SetTextColor(c1[1], c1[2], c1[3])
    self.stats[2].v:SetTextColor(c2[1], c2[2], c2[3])
    setEdges(self.stats[2], ws and C.amber or C.line)
    if wiOn then
      self.stats[1].k:SetText("Your cost (what-if)")
      self.stats[1].v:SetText(money(wCost))
    end
    if ws then
      self.stats[2].k:SetText("After " .. M.pctText(cut * 100) .. " cut")
      self.stats[2].v:SetText(money(wRev))
    end
    if wiOn or ws then
      local wr = (wp and wCost > 0) and wp / wCost or nil
      self.stats[3].k:SetText("Profit (what-if)")
      self.stats[3].v:SetText(profit(wp))
      setEdges(self.stats[3], C.amber)
      self.note:SetText((wr and (paint(pct(wr), wr >= 0 and C.pos or C.neg) .. " return on cost" .. paint("  ·  ", C.amber)) or "")
        .. paint("what-if" .. (x.ret and (" (real " .. pct(x.ret) .. ")") or ""), C.amber))
      self.wiReset:ClearAllPoints(); self.wiReset:SetPoint("TOPLEFT", 14, y - 9)
      self.wiReset:Show()
    else self.wiReset:Hide() end
    -- the Sells for card: its hover, and a click to try a listing price (not for a product that can't be listed)
    if row.ahApplies then
      local listed = ws or row.ahPrice
      local t = { { ws and "If you list it at this price" or "Try a listing price" } }
      if listed then
        t[#t + 1] = { "Listed" .. (made ~= 1 and (" (" .. M.qtyText(made) .. " x " .. plainMoney(listed) .. ")") or ""), money(listed * made) }
        t[#t + 1] = { M.pctText(cut * 100) .. " AH cut", "-" .. money(listed * made * cut), dim = true }
        t[#t + 1] = { "After the cut", money(listed * made * (1 - cut)) }
        t[#t + 1] = { "Your cost" .. (wiOn and " (what-if)" or ""), money(wCost), dim = true }
        t[#t + 1] = { "Profit", profit(wCost and (listed * made * (1 - cut) - wCost)), total = true }
      end
      if ws then t[#t + 1] = { "Real AH price", money(row.ahPrice), dim = true } end
      t[#t + 1] = "Click to type a listing price for one, before the cut (e.g. 120g, 1g50s, or 1.5 for 1g 50s). Empty = the real price again."
      self.saleTip = t
      if not self.saleEdit:IsShown() then self.saleBtn:Show() end
    else self.saleBtn:Hide() end
    y = y - 32
    -- the 7-day cost
    local hist = row.cheapest and M.prices(fav).history(x.rid)
    self.week:ClearAllPoints()
    self.week:SetPoint("TOPLEFT", 14, y - 10)
    self.week:SetPoint("RIGHT", self, "RIGHT", -14, 0)
    if hist and hist.avg and hist.avg > 0 then
      local p = row.cheapest / hist.avg - 1
      self.week:SetText("7-day average cost " .. money(hist.avg) .. "   ·   now " .. paint(pct(p), p < 0 and C.pos or C.neg)
        .. (hist.low and ("   ·   low " .. money(hist.low)) or ""))
    else self.week:SetText(paint("No 7-day cost history yet.", C.faint)) end
    -- footer
    self.qty:Update()
    local q = M.countOf(x.rid)
    self.queued:SetText(state.note and paint(state.note, C.gold) or (q and (q .. " queued") or ""))
    if (state.note or q) and not self.inQueue then self.open:Show() else self.open:Hide() end
  end
  d:Hide()
  return d
end

local function makeCrafts(parent)
  local v = CreateFrame("Frame", nil, parent)
  v:SetAllPoints()
  local _, filter = M.settings()
  v.search = box(v, 220, function() return state.search end, function(s) state.search = (s or ""):lower(); refresh() end)
  v.search:SetPoint("TOPLEFT", 14, -10)
  v.search:SetScript("OnTextChanged", function(self, user) if user then state.search = (self:GetText() or ""):lower(); refresh() end end)
  v.hint = text(v.search, 13, "regular", C.faint)
  v.hint:SetPoint("LEFT", 8, 0)
  v.hint:SetText("Search recipes")
  v.search:HookScript("OnEditFocusGained", function() v.hint:Hide() end)
  v.search:HookScript("OnEditFocusLost", function(self) if (self:GetText() or "") == "" then v.hint:Show() end end)
  -- × clears the search (Josh, 2026-12-13)
  v.clear = button(v.search, "×", "ghost", function()
    state.search = ""
    v.search:SetText("")
    v.search:ClearFocus()
    v.hint:Show()
    refresh()
  end, 22)
  v.clear:SetHeight(20)
  v.clear:SetPoint("RIGHT", -2, 0)
  v.clear:Hide()
  v.search:HookScript("OnTextChanged", function(self) if (self:GetText() or "") ~= "" then v.clear:Show() else v.clear:Hide() end end)
  v.search:SetTextInsets(8, 24, 0, 0)
  local function chip(label, get, set, tip)
    local b = button(v, label, nil, function() set(not get()); refresh() end)
    b:SetHeight(24)
    b.tip = tip
    b.Update = function(self)
      local on = get()
      setEdges(self, on and C.golddim or C.line2)
      local c = on and C.text or C.muted
      self.label:SetTextColor(c[1], c[2], c[3])
    end
    return b
  end
  v.fProfit = chip("Profitable", function() return filter.profitable end, function(on) filter.profitable = on end,
    { "Profitable", "Only recipes that make a profit (starred ones always show)." })
  v.fKnown = chip("Known", function() return not filter.unknown end, function(on) filter.unknown = not on end,
    { "Known", "Only recipes this character knows (open the profession once to read them)." })
  v.fStar = chip("★ Starred", function() return state.starOnly end, function(on) state.starOnly = on end, { "Starred", "Only your starred recipes." })
  v.fProfit:SetPoint("LEFT", v.search, "RIGHT", 10, 0)
  v.fKnown:SetPoint("LEFT", v.fProfit, "RIGHT", 6, 0)
  v.fStar:SetPoint("LEFT", v.fKnown, "RIGHT", 6, 0)
  -- the Exit filter (Josh, 2026-12-13: sort or filter by exit): All, AH, Disenchant, Vendor
  local EXITS = { { nil, "All exits" }, { "AH", "AH" }, { "Disenchant", "Disenchant" }, { "Vendor", "Vendor" } }
  local function exitLabel() for _, e in ipairs(EXITS) do if e[1] == filter.exit then return e[2] end end return "All exits" end
  v.fExit = button(v, "All exits", nil, nil)
  v.fExit:SetHeight(24)
  v.fExit.onClick = function(b)
    local items = {}
    for _, e in ipairs(EXITS) do
      items[#items + 1] = { e[2], function() filter.exit = e[1]; v.table.offset = 0; refresh() end, e[1] == filter.exit }
    end
    showMenu(b, items)
  end
  v.fExit.Update = function(self)
    self:SetLabel(exitLabel())
    setEdges(self, filter.exit and C.golddim or C.line2)
    local c = filter.exit and C.text or C.muted
    self.label:SetTextColor(c[1], c[2], c[3])
  end
  v.fExit.tip = { "Exit", "Only the recipes sold this way." }
  v.fExit:SetPoint("LEFT", v.fStar, "RIGHT", 6, 0)
  -- the Rarity filter (2.44, Josh, 2026-12-26): the product's rarity, in the game's colours
  local RARITIES = { { nil, "All rarities" }, { 1, "Common" }, { 2, "Uncommon" }, { 3, "Rare" }, { 4, "Epic" }, { 5, "Legendary" } }
  local function rarityColor(q)
    local c = q and ITEM_QUALITY_COLORS and ITEM_QUALITY_COLORS[q]
    return c and { c.r, c.g, c.b } or C.text
  end
  v.fRarity = button(v, "All rarities", nil, nil)
  v.fRarity:SetHeight(24)
  v.fRarity.onClick = function(b)
    local items = {}
    for _, e in ipairs(RARITIES) do
      local on = e[1] == filter.quality
      items[#items + 1] = { (on or not e[1]) and e[2] or paint(e[2], rarityColor(e[1])),
        function() filter.quality = e[1]; v.table.offset = 0; refresh() end, on }
    end
    showMenu(b, items)
  end
  v.fRarity.Update = function(self)
    local label = RARITIES[1][2]
    for _, e in ipairs(RARITIES) do if e[1] == filter.quality then label = e[2] end end
    self:SetLabel(label)
    setEdges(self, filter.quality and C.golddim or C.line2)
    local c = filter.quality and rarityColor(filter.quality) or C.muted
    self.label:SetTextColor(c[1], c[2], c[3])
  end
  v.fRarity.tip = { "Rarity", "Only recipes whose product has this rarity." }
  v.fRarity:SetPoint("LEFT", v.fExit, "RIGHT", 6, 0)
  v.count = text(v, 12, "regular", C.muted, "RIGHT")
  v.count:SetPoint("RIGHT", v, "TOPRIGHT", -14, -22)
  local sort = M.settings()
  v.table = makeTable(v, CRAFT_COLS, {
    save = "crafts", rowH = 36,
    cell = craftCell, sub = craftSub, tip = craftTip,
    item = function(x) return x.product end,
    sortKey = function() return (M.settings()).key end,
    desc = function() return (M.settings()).desc end,
    onSort = function(key)
      local s = M.settings()
      if s.key == key then s.desc = not s.desc else s.key = key; s.desc = key ~= "name" end
      v.table.offset = 0
      refresh()
    end,
    star = function(x) return x.star end,
    dim = function(x) local k = M.knownFor(shownProfession(BavvbScanFavorites)) return k and k.matched > 0 and not x.known end,
    onStar = function(x) local _, _, stars = M.settings(); stars[x.rid] = not stars[x.rid] or nil; refresh() end,
    selected = function(x) return x.rid == state.sel end,
    addKey = function(x) return x.rid end,
    onAdd = function(x, n)
      local msg = M.queueAdd(x.rid, n, x.name)
      if x.rid == state.sel then state.note = msg end
      refresh()
    end,
    onClick = function(x, mouse)
      if mouse == "RightButton" then
        -- add its product to Stock (Josh, 2026-12-13: opening Blizzard's window from here glitched the window)
        if x.product and BavvbScanAddToStock then BavvbScanAddToStock(x.product, "c", x.name) end
      else
        state.sel = (state.sel ~= x.rid) and x.rid or nil -- a second click closes the panel
        state.note, state.addQty = nil, nil
      end
      refresh()
    end,
  })
  -- the queue at a glance along the bottom, one click to it (Josh, 2026-12-13)
  v.strip = CreateFrame("Button", nil, v)
  v.strip:SetPoint("BOTTOMLEFT"); v.strip:SetPoint("BOTTOMRIGHT")
  v.strip:SetHeight(34)
  v.strip:SetFrameLevel((v:GetFrameLevel() or 1) + 12)
  v.strip.bg = tex(v.strip, "BACKGROUND", { 0.090, 0.102, 0.125 }); v.strip.bg:SetAllPoints()
  local sl = tex(v.strip, "BORDER", C.line)
  sl:SetPoint("TOPLEFT"); sl:SetPoint("TOPRIGHT"); sl:SetHeight(1)
  v.strip.k = text(v.strip, 12, "medium", C.muted); v.strip.k:SetPoint("LEFT", 14, 0); v.strip.k:SetText("QUEUE")
  v.strip.t = text(v.strip, 13, "regular", C.text); v.strip.t:SetPoint("LEFT", v.strip.k, "RIGHT", 12, 0)
  v.strip.open = button(v.strip, "Open queue", nil, function() BavvbScanDB.bsfTab = "queue"; state.note = nil; refresh() end)
  v.strip.open:SetHeight(24)
  v.strip.open:SetPoint("RIGHT", -10, 0)
  v.strip:SetScript("OnClick", function() BavvbScanDB.bsfTab = "queue"; state.note = nil; refresh() end)
  v.strip:SetScript("OnEnter", function(self) self.bg:SetColorTexture(0.110, 0.125, 0.153) end)
  v.strip:SetScript("OnLeave", function(self) self.bg:SetColorTexture(0.090, 0.102, 0.125) end)
  v.detail = makeDetail(v)
  v.detail:SetFrameLevel((v:GetFrameLevel() or 1) + 10)
  v.detail:SetPoint("TOPRIGHT", v, "TOPRIGHT", 0, -42)
  v.detail:SetPoint("BOTTOMRIGHT", v.strip, "TOPRIGHT", 0, 0)
  v.table:SetPoint("TOPLEFT", 6, -46)
  v.table:SetPoint("BOTTOMRIGHT", -6, 6)
  function v.Update(self, fav)
    for _, c in ipairs({ self.fProfit, self.fKnown, self.fStar, self.fExit, self.fRarity }) do c:Update() end
    local prof = shownProfession(fav)
    local s, f = M.settings()
    local items, _, loading = M.craftRows(fav, prof, { search = state.search, profitable = f.profitable, unknown = f.unknown, starOnly = state.starOnly, exit = f.exit, quality = f.quality, sort = s, keep = state.sel })
    -- the detail panel beside the list while the selected recipe is in it
    local sel
    for _, x in ipairs(items) do if x.rid == state.sel then sel = x end end
    self.table:ClearAllPoints()
    self.table:SetPoint("TOPLEFT", 6, -46)
    if sel then
      self.detail:Show()
      self.detail:Set(sel)
      self.table:SetPoint("BOTTOMRIGHT", self.detail, "BOTTOMLEFT", -6, 6)
    else
      self.detail:Hide()
      self.table:SetPoint("BOTTOMRIGHT", self.strip, "TOPRIGHT", -6, 6)
    end
    -- the strip: recipes, crafts and the queue's profit (inventory where cheaper, as on the Queue tab)
    local shop = BavvbScanShop()
    if #shop.recipes == 0 then
      self.strip.t:SetText(paint("empty: click a recipe, then Add to queue", C.faint))
      self.strip.open:Hide()
    else
      local crafts = 0
      for _, e in ipairs(shop.recipes) do crafts = crafts + e.count end
      local q = M.queueTotals(fav)
      self.strip.t:SetText(#shop.recipes .. (#shop.recipes == 1 and " recipe · " or " recipes · ") .. crafts .. (crafts == 1 and " craft" or " crafts")
        .. paint("   ·   ", C.faint) .. "Profit " .. profit(q.profit)
        .. ((q.cost > 0) and paint("  " .. pct(q.profit / q.cost), q.profit >= 0 and C.pos or C.neg) or ""))
      self.strip.open:Show()
    end
    self.table:SetItems(items, state.search ~= "" and "No recipe matches the search." or f.quality and "No recipe of this rarity with these filters." or (f.profitable and "Nothing profitable right now." or "No recipes."))
    if sel and state.follow then self.table:ShowSelected() end
    state.follow = nil
    self.count:SetText(#items .. (#items == 1 and " recipe" or " recipes") .. (loading > 0 and (" · " .. loading .. " loading") or ""))
    -- a narrow window: the search box gives way, so the filters and the count don't overlap
    local used = 14 + 10 + 4 * 6 + 10 + (self.count:GetStringWidth() or 0) + 14
    for _, c in ipairs({ self.fProfit, self.fKnown, self.fStar, self.fExit, self.fRarity }) do used = used + (c:GetWidth() or 0) end
    self.search:SetWidth(math.max(90, math.min(220, (self:GetWidth() or 0) - used)))
    return prof
  end
  return v
end

-- ---------- the Queue tab (step 4): Queue and Shopping in one ----------
-- Josh, 2026-12-12: the numbers he trades on weren't clear at a glance, and he went back and forth between Queue and
-- Shopping. Top: Revenue / Your cost / Profit for the whole queue (inventory where cheaper, as the hover's two
-- versions), market and worst case under them. Then the recipes (crafts − n +, cost, revenue, profit, Keep %, move,
-- remove) and the reagents (a dot: in bags / get from your inventory / buy; Need, In bags, Get, Buy, Each, Max price;
-- vendor items marked). Footer: Make Auctionator list, Craft next (the running order is Crafting.lua's), Clear.
-- Figures from Model.lua (queueTotals = shopping + checkList + session + what inventory saves).

local function vendorPrice(fav, id) return ((fav.items or {})[id] or {}).vendor end
-- Restock (2.45): the button on the Queue and Stock tabs. The other account counts the crafted goods and their reagents
-- first (a second or two), then the crafts are queued (Model.lua). When it can't be asked, the counts' age is shown
-- and a second press within 10 s uses them as they are. Shift-click: the full shortfall, no profit limit, and then the
-- Auctionator list as shift-click Make list makes it (2.46, Josh 2026-12-31), without its question about the margin.
local function whenText(t) return (date("%m-%d", t) ~= date("%m-%d", time()) and (date("%m-%d", t) .. " ") or "") .. M.clock(t) end
local function restockClick()
  if state.restocking then return end
  local full = (IsShiftKeyDown and IsShiftKeyDown()) and true or nil
  local function note(msg) state.qnote, state.snote = msg, msg; refresh() end
  local function go()
    local ok, head, lines = pcall(M.restock, full)
    if not ok then head, lines = paint("Restock failed: " .. tostring(head), C.neg), {} end
    M.say(head)
    for _, l in ipairs(lines) do M.say("  " .. l) end
    if ok and full then
      local fine, msg, _, made = pcall(M.makeList, true, true)
      if not fine then msg = paint("The Auctionator list failed: " .. tostring(msg), C.neg) end
      M.say(msg)
      head = head .. " " .. (fine and made and paint("List updated: " .. made .. (made == 1 and " item." or " items."), C.pos) or msg)
    end
    note(head)
    if BavvbScanFavRefresh then BavvbScanFavRefresh() end
  end
  if state.restockArmed or not BavvbScanQuickSync then state.restockArmed = nil; go(); return end
  state.restocking = true
  note("Restock: checking the other account's stock and queue...")
  BavvbScanQuickSync(function(ok, why)
    state.restocking = nil
    if ok then go(); return end
    local at = BavvbScanSyncState().stockAt
    local arm = {}
    state.restockArmed = arm
    C_Timer.After(10, function() if state.restockArmed == arm then state.restockArmed = nil end end)
    note(paint(BavvbScanSyncWhy(why) .. (at and ("; its counts are from " .. whenText(at)) or "; no counts from it yet")
      .. (full and ". Shift-click" or ". Press") .. " Restock again to go by them.", C.amber))
  end)
end
local RESTOCK_TIP = { "Restock", "Tops every crafted good up to its target: target less what both accounts hold and have queued. Asks the other account for fresh counts first. Most profitable first, and only the crafts that keep your Keep %. Shift-click: the full shortfall, no profit limit, and the Auctionator list is remade for the whole queue at full amounts." }

-- the Queue's recipe row hover: "missing" = what the bags lack for the queued count (2.32); "money" = the old statement
local QUEUE_ROW_TIP = "missing"

local function makeQueue(parent)
  local v = CreateFrame("Frame", nil, parent)
  v:SetAllPoints()
  -- footer
  v.foot = CreateFrame("Frame", nil, v)
  v.foot:SetPoint("BOTTOMLEFT"); v.foot:SetPoint("BOTTOMRIGHT")
  v.foot:SetHeight(54)
  v.foot.bg = tex(v.foot, "BACKGROUND", { 0.090, 0.102, 0.125 })
  v.foot.bg:SetAllPoints()
  local fl = tex(v.foot, "BORDER", C.line)
  fl:SetPoint("TOPLEFT"); fl:SetPoint("TOPRIGHT"); fl:SetHeight(1)
  v.make = button(v.foot, "Make Auctionator list", "primary", function()
    local msg, asked = M.makeList(state.makeArmed, IsShiftKeyDown and IsShiftKeyDown() or nil)
    state.qnote = msg
    if asked then
      state.makeArmed = true
      C_Timer.After(5, function() state.makeArmed = nil end)
    else state.makeArmed = nil end
    if msg then M.say(msg) end
    refresh()
  end)
  v.make:SetHeight(30)
  v.back = button(v.foot, "Back to Crafts", "ghost", function() BavvbScanDB.bsfTab = "crafts"; refresh() end)
  v.back:SetHeight(30)
  v.back:SetPoint("LEFT", 14, 0)
  v.make:SetPoint("LEFT", v.back, "RIGHT", 8, 0)
  v.make.tip = function() return { "Make Auctionator list", "Everything the queue still has to buy (Buy), each at most its max price and only as many as were listed under it in the last prices; plus what Stock is short of when that's on in Settings. Shift-click: every queue line at its full Buy amount (no cut)." } end
  v.clear = button(v.foot, "Clear", "ghost", function()
    if not state.clearArmed then
      state.clearArmed = true
      C_Timer.After(3, function() state.clearArmed = nil; refresh() end)
    else
      state.clearArmed = nil
      BavvbScanShop().recipes = {}
      state.qnote = nil
    end
    refresh()
  end)
  v.clear:SetHeight(30)
  v.clear:SetPoint("RIGHT", -14, 0)
  v.note = text(v.foot, 12, "regular", C.muted)
  v.restock = button(v.foot, "Restock", nil, restockClick)
  v.restock:SetHeight(30)
  v.restock:SetPoint("RIGHT", v.clear, "LEFT", -8, 0)
  v.restock.tip = RESTOCK_TIP
  v.note:SetPoint("LEFT", v.make, "RIGHT", 12, 0)
  v.note:SetPoint("RIGHT", v.restock, "LEFT", -12, 0)

  -- a recipe's card beside the queue (2.32, Josh 2026-12-14: Details opens it here, without leaving the Queue)
  v.card = makeDetail(v, function() state.qcard = nil; refresh() end)
  v.card.inQueue = true
  v.card:SetFrameLevel((v:GetFrameLevel() or 1) + 10)
  v.card:SetPoint("TOPRIGHT", v, "TOPRIGHT", 0, 0)
  v.card:SetPoint("BOTTOMRIGHT", v.foot, "TOPRIGHT", 0, 0)
  -- the scrolling body
  v.view = CreateFrame("Frame", nil, v)
  v.view:SetPoint("TOPLEFT"); v.view:SetPoint("BOTTOMRIGHT", v.foot, "TOPRIGHT")
  if v.view.SetClipsChildren then v.view:SetClipsChildren(true) end
  v.view:EnableMouseWheel(true)
  v.scroll = 0
  v.content = CreateFrame("Frame", nil, v.view)
  v.content:SetPoint("TOPLEFT", 0, 0); v.content:SetPoint("TOPRIGHT", 0, 0)
  v.content:SetHeight(10)
  v.view:SetScript("OnMouseWheel", function(_, d)
    local max = math.max(0, (v.content:GetHeight() or 0) - (v.view:GetHeight() or 0))
    v.scroll = math.max(0, math.min(max, v.scroll - d * 40))
    v.content:ClearAllPoints()
    v.content:SetPoint("TOPLEFT", 0, v.scroll); v.content:SetPoint("TOPRIGHT", 0, v.scroll)
  end)
  local c = v.content

  -- cards
  v.cards = {}
  for i = 1, 3 do
    local b = CreateFrame("Frame", nil, c)
    b:SetHeight(84)
    b.bg = tex(b, "BACKGROUND", C.panel)
    b.bg:SetAllPoints()
    border(b, C.line)
    b.k = text(b, 12, "regular", C.muted)
    b.k:SetPoint("TOPLEFT", 12, -10)
    b.v = text(b, 24, "semi", C.text)
    b.v:SetPoint("TOPLEFT", b.k, "BOTTOMLEFT", 0, -6)
    b.s = text(b, 12, "regular", C.muted)
    b.s:SetPoint("TOPLEFT", b.v, "BOTTOMLEFT", 0, -6) -- under the figure, so they can't overlap (Josh, 2026-12-13)
    v.cards[i] = b
  end
  v.under = text(c, 12, "regular", C.muted)
  -- Craft next, big, under the reagents (Josh, 2026-12-13): the same order as the BATCH DONE
  -- notice's button (one click = one batch of the next recipe your bags allow); greyed with the reason when nothing can
  -- be made, "Crafting ... n left" while a batch runs. Under it: this batch's and the whole queue's time.
  v.craft = button(c, "Craft next", "primary", function() if BavvbScanCraftNextNow then BavvbScanCraftNextNow() end; refresh() end)
  v.craft:SetHeight(52)
  -- while a batch runs the button is a progress bar (2.32, Josh 2026-12-14): the fill = this craft's cast, the thin
  -- strip at the bottom = the whole batch
  v.craft.fill = tex(v.craft, "BORDER", C.gold, 0.30)
  v.craft.fill:SetPoint("TOPLEFT", 1, -1); v.craft.fill:SetPoint("BOTTOMLEFT", 1, 1); v.craft.fill:SetWidth(1); v.craft.fill:Hide()
  v.craft.strip = tex(v.craft, "ARTWORK", C.gold)
  v.craft.strip:SetPoint("BOTTOMLEFT", 1, 1); v.craft.strip:SetHeight(4); v.craft.strip:SetWidth(1); v.craft.strip:Hide()
  local function progress(self)
    local busy = BavvbScanCraftBusy and BavvbScanCraftBusy()
    if not busy then
      self.fill:Hide(); self.strip:Hide(); self:SetScript("OnUpdate", nil)
      return
    end
    local p = 0
    if UnitCastingInfo then
      local _, _, _, startMS, endMS = UnitCastingInfo("player")
      if startMS and endMS and endMS > startMS then
        p = math.max(0, math.min(1, (GetTime() * 1000 - startMS) / (endMS - startMS)))
      end
    end
    local w = math.max(1, (self:GetWidth() or 2) - 2)
    local total = math.max(1, busy.total or 1)
    local done = math.max(0, total - (busy.left or total))
    self.fill:SetWidth(math.max(1, w * p)); self.fill:Show()
    self.strip:SetWidth(math.max(1, w * math.min(1, (done + p) / total))); self.strip:Show()
  end
  v.craft.progress = progress
  setFont(v.craft.label, "semi", 18)
  v.craftTimes = text(c, 12, "regular", C.muted, "CENTER")
  v.empty = text(c, 13, "regular", C.muted, "CENTER")
  if v.empty.SetWordWrap then v.empty:SetWordWrap(true) end

  local function section(label)
    local f = text(c, 11, "medium", C.muted)
    f:SetText(label)
    return f
  end
  v.rTitle = section("RECIPES")
  v.gTitle = section("REAGENTS")
  v.legend = text(c, 12, "regular", C.muted)
  v.legend:SetText(paint("●", C.pos) .. " in your bags     " .. paint("●", C.amber) .. " get from your inventory     " .. paint("●", C.neg) .. " buy")

  -- column headers (right to left from the row's right edge; the name takes the rest)
  local RCOLS = { { "At margin", 120 }, { "Crafts", 104 }, { "Cost", 88 }, { "Revenue", 88 }, { "Profit", 88 }, { "Keep", 56 }, { "", 84 } }
  local function colX(cols, i) local x = 0; for k = i + 1, #cols do x = x + cols[k][2] end; return x end -- distance from the right
  local function header(cols, first)
    local h = CreateFrame("Frame", nil, c)
    h:SetHeight(24)
    h.cells = {}
    local f = text(h, 12, "medium", C.muted)
    f:SetPoint("LEFT", 8, 0)
    f:SetText(first)
    for i, col in ipairs(cols) do
      local t = text(h, 12, "medium", C.muted, "CENTER")
      t:SetPoint("RIGHT", h, "RIGHT", -colX(cols, i), 0)
      t:SetWidth(col[2])
      t:SetText(col[1])
    end
    local ln = tex(h, "BORDER", C.line)
    ln:SetPoint("BOTTOMLEFT"); ln:SetPoint("BOTTOMRIGHT"); ln:SetHeight(1)
    return h
  end
  v.rHead = header(RCOLS, "Recipe")

  local function cell(row, cols, i)
    local t = text(row, 13, "regular", C.text, "CENTER")
    t:SetPoint("RIGHT", row, "RIGHT", -colX(cols, i), 0)
    t:SetWidth(cols[i][2])
    return t
  end
  v.rRows, v.gRows = {}, {}
  local function recipeRow(i)
    local r = v.rRows[i]
    if r then return r end
    r = CreateFrame("Button", nil, c)
    r:SetHeight(32)
    r.bg = tex(r, "BACKGROUND", C.hover); r.bg:SetAllPoints(); r.bg:SetAlpha(0)
    -- zebra stripes instead of lines between rows (Josh, 2026-12-13: rows were hard to follow)
    r.stripe = tex(r, "BACKGROUND", { 1, 1, 1 }, 0.035)
    r.stripe:SetDrawLayer("BACKGROUND", -1)
    r.stripe:SetAllPoints(); r.stripe:Hide()
    r.name = text(r, 13, "regular", C.text)
    r.name:SetPoint("LEFT", 8, 0)
    r.name:SetPoint("RIGHT", r, "RIGHT", -(colX(RCOLS, 0) + 76), 0)
    -- Details: the recipe's card on the Crafts tab (2.32, Josh 2026-12-14: from a "good for N" row to its unit prices)
    r.card = button(r, "Details", "ghost", nil, 64); r.card:SetHeight(22)
    r.card:SetPoint("RIGHT", r, "RIGHT", -(colX(RCOLS, 0) + 8), 0)
    r.card.tip = { "Details", "Shows this recipe's card beside the queue (click again to hide): unit prices, price bands, good for N. The card shows the recipe on its own; here, recipes above it use shared stock first." }
    -- crafts: − n +; the number is a box to type into (Josh, 2026-12-13): Enter or clicking away sets it, Escape keeps
    -- the old count, anything under 1 is ignored (× removes a recipe)
    r.minus = button(r, "-", nil, nil, 24); r.minus:SetHeight(22)
    r.count = box(r, 40, function() return r.qcount and tostring(r.qcount) or "" end, function(t)
      local n = tonumber(t)
      if r.qrid and n and n >= 1 and math.floor(n) ~= r.qcount then M.queueSet(r.qrid, math.floor(n)); refresh() end
    end, true)
    r.count:SetJustifyH("CENTER"); r.count:SetTextInsets(2, 2, 0, 0); r.count:SetHeight(22)
    r.plus = button(r, "+", nil, nil, 24); r.plus:SetHeight(22)
    local cx = colX(RCOLS, 2)
    r.plus:SetPoint("RIGHT", r, "RIGHT", -(cx + 10), 0)
    r.count:SetPoint("RIGHT", r.plus, "LEFT", -2, 0)
    r.minus:SetPoint("RIGHT", r.count, "LEFT", -2, 0)
    -- good for N at the margin (2.32, Josh 2026-12-14): click = set the count to N; hover = the steps
    r.good = button(r, "", "ghost", nil, 114); r.good:SetHeight(22)
    r.good:SetPoint("RIGHT", r, "RIGHT", -(colX(RCOLS, 1) + 3), 0)
    r.cost, r.rev, r.profit = cell(r, RCOLS, 3), cell(r, RCOLS, 4), cell(r, RCOLS, 5)
    r.keep = button(r, "10%", "ghost", nil, 50); r.keep:SetHeight(22)
    r.keep:SetPoint("RIGHT", r, "RIGHT", -(colX(RCOLS, 6) + 3), 0)
    r.up = button(r, "▲", "ghost", nil, 24); r.up:SetHeight(22)
    r.down = button(r, "▼", "ghost", nil, 24); r.down:SetHeight(22)
    r.del = button(r, "×", "ghost", nil, 24); r.del:SetHeight(22)
    r.del:SetPoint("RIGHT", r, "RIGHT", -4, 0)
    r.down:SetPoint("RIGHT", r.del, "LEFT", -2, 0)
    r.up:SetPoint("RIGHT", r.down, "LEFT", -2, 0)
    r:SetScript("OnEnter", function(self) self.bg:SetAlpha(1); if self.tip then showTip(self, self.tip) end end)
    r:SetScript("OnLeave", function(self) self.bg:SetAlpha(0); hideTip() end)
    v.rRows[i] = r
    return r
  end
  -- the reagents as a list and a detail panel (Josh, 2026-12-13, picked from three mock-ups): the list grouped by what to
  -- do (To buy, To get, Ready) with Get (amber) and Buy (red) apart; the detail works the sum down: Need, minus what's in
  -- your bags, minus what to get (and from where), equals what to buy, times its price; then Market against Yours (the
  -- cheaper green), and the max price.
  local DET_W = 300
  local function reagentRow(i)
    local r = v.gRows[i]
    if r then return r end
    r = CreateFrame("Button", nil, c)
    r:SetHeight(30)
    r.bg = tex(r, "BACKGROUND", C.hover); r.bg:SetAllPoints(); r.bg:SetAlpha(0)
    r.mark = tex(r, "ARTWORK", C.gold)
    r.mark:SetPoint("TOPLEFT"); r.mark:SetPoint("BOTTOMLEFT"); r.mark:SetWidth(2); r.mark:Hide()
    -- zebra stripes instead of lines between rows (Josh, 2026-12-13: rows were hard to follow)
    r.stripe = tex(r, "BACKGROUND", { 1, 1, 1 }, 0.035)
    r.stripe:SetDrawLayer("BACKGROUND", -1)
    r.stripe:SetAllPoints(); r.stripe:Hide()
    r.dot = tex(r, "ARTWORK", C.pos)
    r.dot:SetSize(8, 8); r.dot:SetPoint("LEFT", 8, 0)
    r.icon = iconButton(r, 22)
    r.icon:SetPoint("LEFT", 22, 0)
    r.name = text(r, 13, "regular", C.text)
    r.name:SetPoint("LEFT", r.icon, "RIGHT", 8, 0)
    r.name:SetWidth(150)
    -- what buying it costs (amount x price), in a column right after the names (Josh, 2026-12-13: "like this");
    -- blank when not buying
    r.cost = text(r, 13, "regular", C.text, "LEFT")
    r.cost:SetPoint("LEFT", r, "LEFT", 214, 0); r.cost:SetWidth(90)
    -- ready: the units needed that are in your bags already (blue; Josh, 2026-12-13)
    r.ready = text(r, 13, "semi", C.blue, "CENTER")
    r.ready:SetPoint("RIGHT", r, "RIGHT", -112, 0); r.ready:SetWidth(56)
    r.get = text(r, 13, "semi", C.amber, "CENTER") -- get: amber; buy: red (Josh kept these, 2026-12-13)
    r.get:SetPoint("RIGHT", r, "RIGHT", -56, 0); r.get:SetWidth(56)
    r.buy = text(r, 13, "semi", C.neg, "CENTER")
    r.buy:SetPoint("RIGHT", r, "RIGHT", 0, 0); r.buy:SetWidth(56)
    r:SetScript("OnEnter", function(self) if not self.isSel then self.bg:SetAlpha(1) end end)
    r:SetScript("OnLeave", function(self) if not self.isSel then self.bg:SetAlpha(0) end end)
    r:SetScript("OnClick", function(self) state.gsel = self.item; refresh() end)
    v.gRows[i] = r
    return r
  end
  v.gGroups = {}
  local function groupLabel(i)
    local f = v.gGroups[i]
    if not f then f = text(c, 11, "medium", C.muted); v.gGroups[i] = f end
    return f
  end
  v.gListHead = CreateFrame("Frame", nil, c)
  v.gListHead:SetHeight(22)
  do
    local a = text(v.gListHead, 12, "medium", C.muted); a:SetPoint("LEFT", 8, 0); a:SetText("Reagent")
    local cst = text(v.gListHead, 12, "medium", C.muted, "LEFT"); cst:SetPoint("LEFT", 214, 0); cst:SetWidth(90); cst:SetText("Cost")
    local rd = text(v.gListHead, 12, "medium", C.muted, "CENTER"); rd:SetPoint("RIGHT", -112, 0); rd:SetWidth(56); rd:SetText("Ready")
    local g = text(v.gListHead, 12, "medium", C.muted, "CENTER"); g:SetPoint("RIGHT", -56, 0); g:SetWidth(56); g:SetText("Get")
    local b = text(v.gListHead, 12, "medium", C.muted, "CENTER"); b:SetPoint("RIGHT", 0, 0); b:SetWidth(56); b:SetText("Buy")
    local ln = tex(v.gListHead, "BORDER", C.line)
    ln:SetPoint("BOTTOMLEFT"); ln:SetPoint("BOTTOMRIGHT"); ln:SetHeight(1)
  end
  -- the detail panel: a small statement (pooled text, rules)
  v.gDet = CreateFrame("Frame", nil, c)
  v.gDet:SetWidth(DET_W)
  v.gDet.bg = tex(v.gDet, "BACKGROUND", { 0.090, 0.102, 0.125 })
  v.gDet.bg:SetAllPoints()
  border(v.gDet, C.line)
  v.gDet.icon = iconButton(v.gDet, 26)
  v.gDet.icon:SetPoint("TOPLEFT", 12, -12)
  v.gDet.name = text(v.gDet, 14, "semi", C.text)
  v.gDet.name:SetPoint("LEFT", v.gDet.icon, "RIGHT", 8, 0)
  v.gDet.name:SetPoint("RIGHT", v.gDet, "RIGHT", -96, 0)
  -- the selected reagent at its full Buy amount on the Auctionator list (2.32, Josh 2026-12-14: the cut used old prices)
  v.gFull = button(v.gDet, "List all", "ghost", nil)
  v.gFull:SetHeight(22)
  v.gFull:SetPoint("TOPRIGHT", v.gDet, "TOPRIGHT", -8, -14)
  v.gDet.L, v.gDet.R, v.gDet.rules = {}, {}, {}
  -- lines: { left, right, color, bold } / { rule = true, double } / { gap = true }; returns the panel's height
  function v.gDet.Fill(self, lines)
    for _, f in ipairs(self.L) do f:Hide() end
    for _, f in ipairs(self.R) do f:Hide() end
    for _, r in ipairs(self.rules) do r:Hide() end
    if self.band then self.band:Hide() end
    local nL, nR = 0, 0
    local y = -48
    for _, l in ipairs(lines) do
      if l.rule then
        nR = nR + 1
        local r = self.rules[nR] or tex(self, "ARTWORK", C.line2)
        self.rules[nR] = r
        r:ClearAllPoints()
        r:SetPoint("TOPLEFT", 12, y - 3); r:SetPoint("TOPRIGHT", -12, y - 3); r:SetHeight(l.double and 2 or 1)
        r:Show()
        y = y - 9
      elseif l.gap then y = y - 6
      elseif l.band then
        -- a total on a lighter band, bold and a size larger
        self.band = self.band or tex(self, "BORDER", { 0.133, 0.153, 0.192 })
        self.band:ClearAllPoints()
        self.band:SetPoint("TOPLEFT", 6, y + 2); self.band:SetPoint("TOPRIGHT", -6, y + 2); self.band:SetHeight(28)
        self.band:Show()
        nL = nL + 1
        local a = self.L[nL]
        if not a then a = text(self, 13, "regular", C.text); self.L[nL] = a end
        local b = self.R[nL]
        if not b then b = text(self, 13, "regular", C.text, "RIGHT"); self.R[nL] = b end
        setFont(a, "semi", 15); setFont(b, "semi", 15)
        a:SetTextColor(C.text[1], C.text[2], C.text[3]); b:SetTextColor(C.text[1], C.text[2], C.text[3])
        a:ClearAllPoints(); a:SetPoint("TOPLEFT", 12, y - 4); a:SetWidth(DET_W - 120)
        b:ClearAllPoints(); b:SetPoint("TOPRIGHT", -12, y - 4); b:SetWidth(130)
        a:SetText(l[1] or ""); b:SetText(l[2] or "")
        a:Show(); b:Show()
        y = y - 34
      else
        nL = nL + 1
        local a = self.L[nL]
        if not a then a = text(self, 13, "regular", C.text); self.L[nL] = a end
        local b = self.R[nL]
        if not b then b = text(self, 13, "regular", C.text, "RIGHT"); self.R[nL] = b end
        local col = l.color or C.text
        setFont(a, l.bold and "semi" or "regular", l.small and 12 or 13); setFont(b, l.bold and "semi" or "regular", l.small and 12 or 13)
        a:SetTextColor(col[1], col[2], col[3]); b:SetTextColor(col[1], col[2], col[3])
        a:ClearAllPoints(); a:SetPoint("TOPLEFT", 12 + (l.indent or 0), y); a:SetWidth(DET_W - 120)
        b:ClearAllPoints(); b:SetPoint("TOPRIGHT", -12, y); b:SetWidth(110)
        a:SetText(l[1] or ""); b:SetText(l[2] or "")
        a:Show(); b:Show()
        y = y - (l.small and 17 or 20)
      end
    end
    self:SetHeight(-y + 10)
    return -y + 10
  end
  local function zero(n, col) return (n or 0) > 0 and (col and paint(tostring(n), col) or tostring(n)) or paint("0", C.faint) end

  function v.Update(self, fav)
    local shop = BavvbScanShop()
    -- the card, when a row's Details opened one (and that recipe is still queued)
    local still = false
    for _, e in ipairs(shop.recipes) do if e.id == state.qcard then still = true end end
    if not still then state.qcard = nil end
    self.view:ClearAllPoints()
    self.view:SetPoint("TOPLEFT")
    if state.qcard and fav.recipes[state.qcard] then
      self.card:Show()
      self.card:Set(M.craftItem(fav, state.qcard))
      self.view:SetPoint("BOTTOMRIGHT", self.foot, "TOPRIGHT", -DETAIL_W, 0)
    else
      self.card:Hide()
      self.view:SetPoint("BOTTOMRIGHT", self.foot, "TOPRIGHT")
    end
    local w = self.view:GetWidth() or 700
    local cw = math.floor((w - 28 - 20) / 3)
    local y = -14
    -- figures
    local q = M.queueTotals(fav)
    local labels = { "REVENUE", "YOUR COST", "PROFIT" }
    local values = { money(q.revenue), money(q.cost), profit(q.profit) }
    local subs = { "after the 5% AH cut", "your stock at what you paid, the rest at depth",
      (q.cost > 0 and (paint(pct(q.profit / q.cost), q.profit >= 0 and C.pos or C.neg) .. " return") or "") }
    for i, b in ipairs(self.cards) do
      b:ClearAllPoints()
      b:SetPoint("TOPLEFT", c, "TOPLEFT", 14 + (i - 1) * (cw + 10), y)
      b:SetWidth(cw)
      b.k:SetText(labels[i]); b.v:SetText(values[i]); b.s:SetText(subs[i])
    end
    setEdges(self.cards[3], q.profit >= 0 and { 0.22, 0.42, 0.27 } or { 0.45, 0.22, 0.22 })
    y = y - 94
    self.under:ClearAllPoints()
    self.under:SetPoint("TOPLEFT", c, "TOPLEFT", 16, y)
    self.under:SetText("Profit if you bought it all " .. profit(q.marketProfit) .. "      "
      .. "Worst case, paying every max price " .. profit(q.worst)
      .. (q.unpriced > 0 and paint("      " .. q.unpriced .. " unpriced left out", C.amber) or ""))
    y = y - 26
    if #shop.recipes == 0 then
      for _, f in ipairs({ self.rTitle, self.rHead, self.gTitle, self.gListHead, self.gDet, self.legend, self.under, self.craft, self.craftTimes }) do f:Hide() end
      for _, f in ipairs(self.gGroups) do f:Hide() end
      for _, b in ipairs(self.cards) do b:Hide() end
      for _, r in ipairs(self.rRows) do r:Hide() end
      for _, r in ipairs(self.gRows) do r:Hide() end
      self.empty:ClearAllPoints()
      self.empty:SetPoint("TOP", c, "TOP", 0, -60)
      self.empty:SetWidth(w - 80)
      self.empty:SetText("The queue is empty: add recipes from Crafts (click one, then Add to queue)."
        .. (BavvbScanDB.listStock ~= false and "\n\nMake Auctionator list still buys what Stock is short of." or ""))
      self.empty:Show()
    else
      self.empty:Hide()
      for _, f in ipairs({ self.rTitle, self.rHead, self.gTitle, self.gListHead, self.legend, self.under, self.craft, self.craftTimes }) do f:Show() end
      for _, b in ipairs(self.cards) do b:Show() end
      -- recipes
      self.rTitle:ClearAllPoints(); self.rTitle:SetPoint("TOPLEFT", c, "TOPLEFT", 16, y)
      y = y - 18
      self.rHead:ClearAllPoints(); self.rHead:SetPoint("TOPLEFT", c, "TOPLEFT", 8, y); self.rHead:SetPoint("RIGHT", c, "RIGHT", -8, 0)
      y = y - 26
      local check = q.check
      for i, e in ipairs(shop.recipes) do
        local r = recipeRow(i)
        r:ClearAllPoints()
        r:SetPoint("TOPLEFT", c, "TOPLEFT", 8, y); r:SetPoint("RIGHT", c, "RIGHT", -8, 0)
        local rec = fav.recipes[e.id]
        local ck = check.recipes[e.id]
        local name = (rec and rec.name) or ("recipe " .. e.id)
        local qc = rec and rec.product and qualityColor(rec.product)
        r.name:SetText(qc and paint(name, qc) or name) -- rarity colour only; under its Keep % shows on the Keep cell
        r.qrid, r.qcount = e.id, e.count
        r.count:Update()
        if i % 2 == 0 then r.stripe:Show() else r.stripe:Hide() end
        local rid, n = e.id, e.count
        r.minus.onClick = function() M.queueSet(rid, math.max(1, n - 1)); refresh() end
        r.plus.onClick = function() M.queueSet(rid, n + 1); refresh() end
        -- its queued crafts walked one by one (2.32): stock at what you paid, the rest at depth; the rows add up to the cards
        local w = ck and ck.walk
        local cost = w and w.cost
        local prof = (cost and ck.value) and (n * ck.value - cost) or nil
        r.good:SetLabel(goodText(w, n))
        local gn = w and w.n
        r.good.onClick = (gn and gn >= 1 and gn < n) and function() M.queueSet(rid, gn); refresh() end or nil
        r.good.tip = w and w.n ~= nil and function()
          local t = stepLines(fav, w, w.parts, name .. ": craft by craft", ck.pct)
          if gn and gn >= 1 and gn < n then t[#t + 1] = "Click to set the queue to " .. gn .. "." end
          return t
        end or nil
        r.cost:SetText(cost and money(cost) or money(nil))
        r.rev:SetText(ck and ck.value and money(n * ck.value) or money(nil))
        r.profit:SetText(prof and profit(prof) or money(nil))
        local own = shop.retBy[rid]
        r.keep:SetLabel(M.pctText(ck and ck.pct or own or shop.ret))
        local kc = (ck and ck.flagged) and C.neg or (own and C.text or C.muted) -- red: under its Keep %
        r.keep.label:SetTextColor(kc[1], kc[2], kc[3])
        r.keep.onClick = function() if BavvbScanAskReturn then BavvbScanAskReturn(rid, name) end end
        r.keep.tip = { "Keep at least", ((ck and ck.flagged) and "Under it now: no max prices for this recipe. " or "") .. "Click to set this recipe's own %." }
        r.up.onClick = function() M.queueMove(rid, -1); refresh() end
        r.down.onClick = function() M.queueMove(rid, 1); refresh() end
        r.del.onClick = function() M.queueRemove(rid); refresh() end
        -- the row's hover (2.32, Josh 2026-12-14): what the bags are missing for the whole queued count. The money
        -- statement it showed before is kept: set QUEUE_ROW_TIP = "money" to go back.
        local t = { { name, qc } }
        if QUEUE_ROW_TIP ~= "money" and rec then
          local Core = BavvbScanFavCore
          local can = Core.canMake(fav, rid, M.bagCount)
          t[#t + 1] = { "Can craft now", paint(tostring(math.min(can, n)), can >= n and C.pos or (can > 0 and C.amber or C.neg)) .. paint(" of " .. n, C.faint) }
          local miss = {}
          for _, g in ipairs(rec.reagents) do
            local need = g[2] * n
            local bags = M.bagCount(g[1])
            if bags < need then
              local elsewhere = math.max(0, M.stockCount(g[1]) - bags)
              miss[#miss + 1] = { itemNameOf(fav, g[1]) .. paint("  " .. bags .. " / " .. M.qtyText(need), C.faint)
                .. ((fav.inter and fav.inter[g[1]]) and paint("  crafted", C.faint) or ""),
                paint(M.qtyText(need - bags), C.neg) .. (elsewhere > 0 and paint("  (" .. elsewhere .. " elsewhere)", C.amber) or "") }
            end
          end
          t[#t + 1] = { gap = true }
          if #miss == 0 then t[#t + 1] = paint("Your bags hold every reagent for all " .. n .. ".", C.pos)
          else
            t[#t + 1] = { paint("MISSING FROM YOUR BAGS", C.muted), paint("have / need", C.faint) }
            for _, m in ipairs(miss) do t[#t + 1] = m end
          end
          t[#t + 1] = "Click to craft this recipe (a missing crafted reagent first)."
        elseif ck then
          t[#t + 1] = { "Sells for" .. paint("  " .. n .. " x " .. money(ck.value), C.faint), money(ck.value and n * ck.value) }
          t[#t + 1] = { "Your cost", cost and (MINUS() .. money(cost)) or money(nil) }
          t[#t + 1] = { "Profit" .. (cost and prof and cost > 0 and paint("   " .. pct(prof / cost), prof >= 0 and C.pos or C.neg) or ""), profit(prof), total = true }
          if w and w.crafts[n] and w.crafts[n].cost then t[#t + 1] = { "Last craft costs", money(w.crafts[n].cost), dim = true } end
          if ck.cost then t[#t + 1] = { "If you bought it all", MINUS() .. money(n * ck.cost), dim = true } end
          if ck.flagged then t[#t + 1] = "Not even the next craft keeps its Keep %: it sets no max prices, and Make list asks before including it." end
          if w and w.worst and ck.value then t[#t + 1] = { "Worst case", profit(n * ck.value - w.worst), dim = true } end
        end
        r.tip = t
        r:SetScript("OnClick", function() if BavvbScanCraftRecipeNow then BavvbScanCraftRecipeNow(rid) end; refresh() end)
        r.card.onClick = function()
          state.qcard = (state.qcard ~= rid) and rid or nil -- again: closes it
          refresh()
        end
        r.card:SetLabel(state.qcard == rid and "Hide" or "Details")
        r:Show()
        y = y - 32
      end
      for i = #shop.recipes + 1, #self.rRows do self.rRows[i]:Hide() end
      -- reagents: the list (grouped) beside the detail panel
      y = y - 14
      self.gTitle:ClearAllPoints(); self.gTitle:SetPoint("TOPLEFT", c, "TOPLEFT", 16, y)
      self.legend:ClearAllPoints(); self.legend:SetPoint("TOPRIGHT", c, "TOPRIGHT", -16, y)
      y = y - 20
      local top = y
      local lines = {}
      for _, l in ipairs(q.need.buy) do
        local get = l.get or 0
        lines[#lines + 1] = { l = l, vendor = false, get = get, buy = l.buy or 0, bags = math.max(0, (l.held or 0) - get) }
      end
      for _, l in ipairs(q.need.vendor) do
        local bags = math.min(M.bagCount(l.item), l.need)
        local get = math.max(0, math.min(M.mailCount(l.item), l.need - bags))
        lines[#lines + 1] = { l = l, vendor = true, get = get, buy = l.buy or 0, bags = bags }
      end
      local function rank(x) if x.buy > 0 then return 1 elseif x.get > 0 then return 2 end return 3 end
      table.sort(lines, function(a, b) if rank(a) ~= rank(b) then return rank(a) < rank(b) end return (a.l.name or "") < (b.l.name or "") end)
      local sel
      for _, x in ipairs(lines) do if x.l.item == state.gsel then sel = x end end
      sel = sel or lines[1]
      state.gsel = sel and sel.l.item
      -- the list
      self.gListHead:ClearAllPoints()
      self.gListHead:SetPoint("TOPLEFT", c, "TOPLEFT", 8, y); self.gListHead:SetPoint("RIGHT", c, "RIGHT", -(DET_W + 22), 0)
      y = y - 24
      local GROUPS = { "TO BUY", "TO GET", "READY (in your bags)" }
      local n, ng, lastRank = 0, 0, nil
      for _, x in ipairs(lines) do
        local rk = rank(x)
        if rk ~= lastRank then
          ng = ng + 1
          local g = groupLabel(ng)
          g:ClearAllPoints(); g:SetPoint("TOPLEFT", c, "TOPLEFT", 16, y - 8)
          g:SetText(GROUPS[rk]); g:Show()
          y = y - 26
          lastRank = rk
          state.stripeN = 0
        end
        n = n + 1
        state.stripeN = (state.stripeN or 0) + 1
        local r = reagentRow(n)
        r:ClearAllPoints()
        r:SetPoint("TOPLEFT", c, "TOPLEFT", 8, y); r:SetPoint("RIGHT", c, "RIGHT", -(DET_W + 22), 0)
        local l = x.l
        local dc = x.buy > 0 and C.neg or (x.get > 0 and C.amber or C.pos)
        r.dot:SetColorTexture(dc[1], dc[2], dc[3])
        r.icon:SetItem(l.item)
        r.name:SetText((l.name or "?") .. (x.vendor and paint("  vendor", C.faint) or ""))
        r.ready:SetText(x.bags > 0 and tostring(x.bags) or "")
        local each = x.vendor and vendorPrice(fav, l.item) or (q.depth[l.item] and q.depth[l.item].each) or q.res.book.price(l.item).reagent
        r.cost:SetText((x.buy > 0 and each) and money(x.buy * each) or "")
        r.get:SetText(x.get > 0 and tostring(x.get) or "")
        r.buy:SetText(x.buy > 0 and tostring(x.buy) or "")
        r.item = l.item
        if state.stripeN % 2 == 0 then r.stripe:Show() else r.stripe:Hide() end
        r.isSel = (sel == x)
        r.bg:SetColorTexture((r.isSel and C.sel or C.hover)[1], (r.isSel and C.sel or C.hover)[2], (r.isSel and C.sel or C.hover)[3])
        r.bg:SetAlpha(r.isSel and 1 or 0)
        if r.isSel then r.mark:Show() else r.mark:Hide() end
        r:Show()
        y = y - 30
      end
      for i = n + 1, #self.gRows do self.gRows[i]:Hide() end
      for i = ng + 1, #self.gGroups do self.gGroups[i]:Hide() end
      -- the detail: the sum, then Market against Yours, the max price
      local det = self.gDet
      det:ClearAllPoints()
      det:SetPoint("TOPRIGHT", c, "TOPRIGHT", -12, top)
      local dh = 0
      if sel then
        local l = sel.l
        det.icon:SetItem(l.item)
        local qc = qualityColor(l.item)
        det.name:SetText(l.name or "?")
        det.name:SetTextColor((qc or C.text)[1], (qc or C.text)[2], (qc or C.text)[3])
        local d = q.depth[l.item]
        local now = q.res.book.price(l.item).reagent
        if not sel.vendor and sel.buy > 0 then
          local item = l.item
          self.gFull:SetLabel("List all " .. sel.buy)
          self.gFull.tip = { "List all " .. sel.buy, "Remakes the Auctionator list with " .. (l.name or "this reagent") .. " at its full Buy amount (not cut to what the last prices had under the max price); the max price stays. Click it again in Auctionator." }
          self.gFull.onClick = function()
            local msg, asked = M.makeList(state.makeArmed, item)
            state.qnote = msg
            if asked then
              state.makeArmed = true
              C_Timer.After(5, function() state.makeArmed = nil end)
            else state.makeArmed = nil end
            if msg then M.say(msg) end
            refresh()
          end
          self.gFull:Show()
        else self.gFull:Hide() end
        local out = {}
        out[#out + 1] = { "Need", tostring(l.need) }
        out[#out + 1] = { "− In your bags", tostring(sel.bags), color = sel.bags > 0 and C.blue or C.muted }
        out[#out + 1] = { "− Get", tostring(sel.get), color = sel.get > 0 and C.amber or C.muted }
        if sel.get > 0 then
          if sel.vendor then out[#out + 1] = { "Mail", tostring(sel.get), color = C.muted, small = true, indent = 12 }
          else
            local w2 = l.where or {}
            local mail = math.min(M.mailCount(l.item), w2.here or 0)
            for _, p in ipairs({ { "Other Account", w2.partner }, { "Other Characters", w2.alts }, { "Mail", mail }, { "Bank", (w2.here or 0) - mail } }) do
              if (p[2] or 0) > 0 then out[#out + 1] = { p[1], tostring(p[2]), color = C.muted, small = true, indent = 12 } end
            end
          end
        end
        if not sel.vendor and ((l.where or {}).reserved or 0) > 0 then -- 2.38: not counted as yours
          out[#out + 1] = { "Kept for other account's queue", tostring(l.where.reserved), color = C.muted, small = true }
        end
        out[#out + 1] = { rule = true, double = true }
        out[#out + 1] = { sel.vendor and "= Buy (vendor)" or "= Buy", tostring(sel.buy), color = sel.buy > 0 and C.neg or C.muted, bold = true }
        local each = sel.vendor and vendorPrice(fav, l.item) or (d and d.each) or now
        if sel.buy > 0 and each then
          out[#out + 1] = { "", "× " .. money(math.floor(each + 0.5)) } -- the unit price beside its ×, under the amount (Josh, 2026-12-13)
          out[#out + 1] = { "Cost", money(sel.buy * each), band = true } -- the line the eye lands on (Josh, 2026-12-13)
        end
        if not sel.vendor then
          -- Market against Yours: the cheaper green (Josh, 2026-12-13), the other grey
          local market = (sel.buy > 0 and d and d.each) or now
          local yours
          if BavvbScanLots and BavvbScanBookCore and BavvbScanBookCore.heldPaid then
            local hp = BavvbScanBookCore.heldPaid(BavvbScanLots(l.item, q.res.faction), M.stockCount(l.item), now)
            if hp.units > 0 then yours = hp.cost / hp.units end
          end
          local mGreen = market and yours and market < yours
          local yGreen = market and yours and yours < market
          out[#out + 1] = { rule = true }
          out[#out + 1] = { "Market", money(market and math.floor(market + 0.5)), color = mGreen and C.pos or C.muted }
          out[#out + 1] = { "Yours", yours and money(math.floor(yours + 0.5)) or paint("—", C.faint), color = yGreen and C.pos or C.muted }
          local cap = q.check.caps[l.item]
          if sel.buy > 0 and cap then out[#out + 1] = { "Max price", money(cap), color = C.muted } end
          if d and sel.buy > 0 and d.short > 0 then out[#out + 1] = { "Only " .. d.listed .. " listed", "", color = C.neg, small = true } end
          -- its price bands: your units, then the listings, against the max price (2.32)
          out[#out + 1] = { rule = true }
          for _, b in ipairs(M.bandsFor(q.res, l.item, cap)) do
            if b.fixed then
              out[#out + 1] = { "AH price (no listings)", money(b.fixed), color = b.over and C.faint or C.muted, small = true }
            elseif b.stock then
              out[#out + 1] = { units(b.units) .. " in stock (paid)", moneyRange(b.lo, b.hi), color = C.muted, small = true }
            else
              out[#out + 1] = { b.more and ("then " .. units(b.units) .. " more") or ("AH: " .. units(b.units)), moneyRange(b.lo, b.hi), color = b.over and C.faint or C.muted, small = true }
              if b.cut then out[#out + 1] = { "your max price falls here", "", color = C.gold, small = true, indent = 12 } end
            end
          end
        end
        dh = det:Fill(out)
        det:Show()
      else det:Hide() end
      y = math.min(y, top - dh) - 6
      -- the big Craft next
      y = y - 14
      self.craft:ClearAllPoints()
      self.craft:SetPoint("TOPLEFT", c, "TOPLEFT", 14, y); self.craft:SetPoint("RIGHT", c, "RIGHT", -14, 0)
      y = y - 58
      self.craftTimes:ClearAllPoints()
      self.craftTimes:SetPoint("TOPLEFT", c, "TOPLEFT", 14, y); self.craftTimes:SetPoint("RIGHT", c, "RIGHT", -14, 0)
      y = y - 22
    end
    c:SetHeight(-y + 20)
    -- footer: Craft next, the times, the last message
    local busy, nx, why = nil, nil, nil
    if BavvbScanCraftStatus then busy, nx, why = BavvbScanCraftStatus() end
    local function label(t) self.craft.label:SetText(t) end -- the button keeps its full width
    if busy then
      label("Crafting " .. busy.name .. "...  " .. busy.left .. " left"); self.craft:Disable()
      local acc = 0
      self.craft:SetScript("OnUpdate", function(b, el) acc = acc + (el or 0); if acc >= 0.05 then acc = 0; b:progress() end end)
      self.craft:progress()
    elseif nx then
      label("Craft next:  " .. nx.name .. "  x" .. nx.n .. (nx.n < nx.count and (" of " .. nx.count) or "") .. (nx.sub and ("  (for " .. nx.forName .. ")") or ""))
      self.craft:Enable()
    else
      label(why and (why:gsub("|c%x%x%x%x%x%x%x%x", ""):gsub("|r", ""):gsub("^%l", string.upper)) or "Craft next")
      self.craft:Disable()
    end
    local ready = nx and not busy
    self.craft.bg:SetColorTexture((ready and C.gold or C.raise)[1], (ready and C.gold or C.raise)[2], (ready and C.gold or C.raise)[3])
    setEdges(self.craft, ready and C.gold or C.line2)
    local tc = ready and C.ink or (busy and C.text or C.muted)
    self.craft.label:SetTextColor(tc[1], tc[2], tc[3])
    if not busy then self.craft:progress() end
    self.craft.style = ready and "primary" or nil -- its hover colour
    do
      local a, b = nil, nil
      if BavvbScanCraftTimes then a, b = BavvbScanCraftTimes() end
      self.craftTimes:SetText(table.concat({ a or "", b or "" }, (a and b) and "     ·     " or ""))
    end
    self.craft.tip = function()
      local a, b = nil, nil
      if BavvbScanCraftTimes then a, b = BavvbScanCraftTimes() end
      local t = { "Craft next", "One click starts one order: the first queued recipe of the open profession that your bags allow (a missing crafted reagent is made first)." }
      if a then t[#t + 1] = { a, "" } end
      if b then t[#t + 1] = { b, "" } end
      return t
    end
    self.clear:SetLabel(state.clearArmed and "Sure?" or "Clear")
    if #shop.recipes == 0 then self.clear:Disable() else self.clear:Enable() end
    self.note:SetText(state.qnote or "")
  end
  return v
end

-- ---------- price chart (Stock tab, Josh 2026-12-13) ----------
-- The selected material's hourly cheapest 15% on this faction's house (FavCore.history), as Forever Market's Price
-- history: one line in the faction's colour, breaking where an hour had no listings; a dashed line at the 7-day price
-- (= the row's 7-day avg); ranges 3d / 7d / 14d / 30d (remembered); hover = time and price. Price only (Josh: no units).
local FACTION_COLOR = { Alliance = { 0.239, 0.541, 0.941 }, Horde = { 0.878, 0.325, 0.247 } } -- Market's #3d8af0 / #e0533f
local CHART_RANGES = { 3, 7, 14, 30 }
local dateText = date or (os and os.date)
local timeOf = time or (os and os.time)
local function makeChart(parent)
  local ch = CreateFrame("Frame", nil, parent)
  ch:SetHeight(250)
  ch.bg = tex(ch, "BACKGROUND", C.panel); ch.bg:SetAllPoints()
  ch.title = text(ch, 13, "semi", C.text); ch.title:SetPoint("TOPLEFT", 14, -12)
  ch.sub = text(ch, 12, "regular", C.muted); ch.sub:SetPoint("LEFT", ch.title, "RIGHT", 10, 0)
  ch.ranges = {}
  for i = #CHART_RANGES, 1, -1 do
    local d = CHART_RANGES[i]
    local b = button(ch, d .. "d", "ghost", function() BavvbScanDB.bsfChartDays = d; refresh() end, 40)
    b:SetHeight(22)
    if i == #CHART_RANGES then b:SetPoint("TOPRIGHT", -10, -8) else b:SetPoint("RIGHT", ch.ranges[i + 1], "LEFT", -4, 0) end
    ch.ranges[i] = b
  end
  ch.plot = CreateFrame("Frame", nil, ch)
  ch.plot:SetPoint("TOPLEFT", 78, -42); ch.plot:SetPoint("BOTTOMRIGHT", -18, 28)
  ch.empty = text(ch, 13, "regular", C.faint, "CENTER"); ch.empty:SetPoint("CENTER", ch.plot, "CENTER")
  ch.lines, ch.grid, ch.ylab, ch.xlab = {}, {}, {}, {}
  local function pool(list, make, i) local o = list[i]; if not o then o = make(); list[i] = o end; o:Show(); return o end
  local function line(i)
    return pool(ch.lines, function()
      local l = ch.plot:CreateLine(nil, "ARTWORK")
      l:SetThickness(2)
      return l
    end, i)
  end
  ch.vline = tex(ch.plot, "OVERLAY", C.line2); ch.vline:SetWidth(1); ch.vline:Hide()
  ch.dot = tex(ch.plot, "OVERLAY", C.text); ch.dot:SetSize(6, 6); ch.dot:Hide()
  ch.readout = text(ch, 12, "medium", C.text, "RIGHT"); ch.readout:SetPoint("RIGHT", ch.ranges[1], "LEFT", -14, 0)
  ch.refLabel = text(ch.plot, 11, "regular", C.muted, "RIGHT")

  -- hover: the nearest hour with a price
  ch.plot:EnableMouse(true)
  local function hover()
    local s = ch.drawn
    if not s or not s.pts or #s.pts == 0 then return end
    local x = GetCursorPosition() / (ch.plot:GetEffectiveScale() or 1) - (ch.plot:GetLeft() or 0)
    local best, bd
    for _, p in ipairs(s.pts) do
      if p[2] then
        local d = math.abs(s.xOf(p[1]) - x)
        if not bd or d < bd then best, bd = p, d end
      end
    end
    if not best then return end
    local px, py = s.xOf(best[1]), s.yOf(best[2])
    ch.vline:ClearAllPoints(); ch.vline:SetPoint("TOPLEFT", ch.plot, "TOPLEFT", px, 0); ch.vline:SetPoint("BOTTOMLEFT", ch.plot, "BOTTOMLEFT", px, 0); ch.vline:Show()
    ch.dot:ClearAllPoints(); ch.dot:SetPoint("CENTER", ch.plot, "BOTTOMLEFT", px, py); ch.dot:Show()
    ch.readout:SetText(paint(dateText("%a %d %b %H:%M", best[1]), C.muted) .. "   " .. money(best[2]))
  end
  ch.plot:SetScript("OnEnter", function(self) self:SetScript("OnUpdate", hover) end)
  ch.plot:SetScript("OnLeave", function(self) self:SetScript("OnUpdate", nil); ch.vline:Hide(); ch.dot:Hide(); ch.readout:SetText("") end)

  -- name: the item's name (coloured); hist: FavCore.history; ref: the 7-day price or nil; faction: for the colour
  function ch.Draw(self, name, hist, ref, faction, days)
    for i, d in ipairs(CHART_RANGES) do
      local b = self.ranges[i]
      local on, avail = d == days, (not hist) or d <= (hist.days or 7)
      local c = on and C.gold or (avail and C.muted or C.faint)
      b.label:SetTextColor(c[1], c[2], c[3])
      b.tip = (not avail) and { d .. " days", "Only " .. (hist and hist.days or 7) .. " days of history for this item in the hourly price file. Items on the Stock tab get 30 days from the next hourly sync." } or nil
    end
    self.title:SetText(name or "")
    self.sub:SetText((faction or "?") .. " · cheapest 15% per unit, hourly")
    self.readout:SetText("")
    local pts = hist and hist.points or {}
    local lo, hi
    for _, p in ipairs(pts) do if p[2] then lo = math.min(lo or p[2], p[2]); hi = math.max(hi or p[2], p[2]) end end
    if ref then lo = math.min(lo or ref, ref); hi = math.max(hi or ref, ref) end
    local W, H = self.plot:GetWidth() or 0, self.plot:GetHeight() or 0
    local key = table.concat({ tostring(name), tostring(hist and hist.to), #pts, tostring(ref), tostring(days), math.floor(W), math.floor(H) }, "|")
    if key == self.key then return end
    self.key = key
    for _, o in ipairs(self.lines) do o:Hide() end
    for _, o in ipairs(self.grid) do o:Hide() end
    for _, o in ipairs(self.ylab) do o:Hide() end
    for _, o in ipairs(self.xlab) do o:Hide() end
    self.refLabel:Hide()
    if not lo or #pts == 0 or W <= 0 or H <= 0 then
      self.drawn = nil
      self.empty:SetText(hist and "No prices in this range." or "No price history for this item in the hourly price file yet.")
      self.empty:Show()
      return
    end
    self.empty:Hide()
    if hi == lo then lo, hi = lo * 0.95, hi * 1.05 end
    local pad = (hi - lo) * 0.08
    lo, hi = math.max(0, lo - pad), hi + pad
    local t0, t1 = hist.from, hist.to
    local function xOf(t) return (t - t0) / math.max(1, t1 - t0) * W end
    local function yOf(v) return (v - lo) / (hi - lo) * H end
    self.drawn = { pts = pts, xOf = xOf, yOf = yOf }
    -- grid and price labels: four steps
    for k = 0, 3 do
      local v = lo + (hi - lo) * k / 3
      local g = pool(self.grid, function() return tex(self.plot, "BACKGROUND", C.rowline) end, k + 1)
      g:ClearAllPoints(); g:SetPoint("BOTTOMLEFT", self.plot, "BOTTOMLEFT", 0, yOf(v)); g:SetPoint("BOTTOMRIGHT", self.plot, "BOTTOMRIGHT", 0, yOf(v)); g:SetHeight(1)
      local l = pool(self.ylab, function() return text(self, 11, "regular", C.muted, "RIGHT") end, k + 1)
      l:ClearAllPoints(); l:SetPoint("RIGHT", self.plot, "BOTTOMLEFT", -8, yOf(v)); l:SetText(money(v))
    end
    -- day labels at local midnights, every 1 / 1 / 2 / 5 days
    local step = days <= 7 and 1 or (days <= 14 and 2 or 5)
    local d0 = dateText("*t", t0)
    local mid = timeOf({ year = d0.year, month = d0.month, day = d0.day, hour = 0, min = 0, sec = 0 }) + 86400
    local n, k = 0, 0
    while mid <= t1 and k < 62 do -- 62: a hard stop, whatever the clock functions do
      if k % step == 0 then
        n = n + 1
        local l = pool(self.xlab, function() return text(self, 11, "regular", C.muted, "CENTER") end, n)
        l:ClearAllPoints(); l:SetPoint("TOP", self.plot, "BOTTOMLEFT", xOf(mid), -6); l:SetText(dateText("%d %b", mid))
        local g = pool(self.grid, function() return tex(self.plot, "BACKGROUND", C.rowline) end, 4 + n)
        g:ClearAllPoints(); g:SetPoint("BOTTOMLEFT", self.plot, "BOTTOMLEFT", xOf(mid), 0); g:SetPoint("TOPLEFT", self.plot, "TOPLEFT", xOf(mid), 0); g:SetWidth(1)
      end
      k = k + 1
      -- the next local midnight: a day on, snapped back to midnight (a clock change makes a day 23 or 25 hours)
      local dt = dateText("*t", mid + 86400 + 7200)
      mid = timeOf({ year = dt.year, month = dt.month, day = dt.day, hour = 0, min = 0, sec = 0 })
    end
    -- the 7-day price, dashed
    local nl = 0
    if ref then
      local y, x = yOf(ref), 0
      while x < W do
        nl = nl + 1
        local l = line(nl)
        l:SetThickness(1); l:SetColorTexture(C.muted[1], C.muted[2], C.muted[3], 0.8)
        l:SetStartPoint("BOTTOMLEFT", self.plot, x, y); l:SetEndPoint("BOTTOMLEFT", self.plot, math.min(W, x + 6), y)
        x = x + 11
      end
      self.refLabel:ClearAllPoints(); self.refLabel:SetPoint("BOTTOMRIGHT", self.plot, "BOTTOMRIGHT", -2, y + 3)
      self.refLabel:SetText("7-day " .. money(ref)); self.refLabel:Show()
    end
    -- the price line, broken where an hour had no price
    local fc = FACTION_COLOR[faction] or C.blue
    local prev
    for _, p in ipairs(pts) do
      if p[2] and prev and prev[2] then
        nl = nl + 1
        local l = line(nl)
        l:SetThickness(2); l:SetColorTexture(fc[1], fc[2], fc[3], 1)
        l:SetStartPoint("BOTTOMLEFT", self.plot, xOf(prev[1]), yOf(prev[2])); l:SetEndPoint("BOTTOMLEFT", self.plot, xOf(p[1]), yOf(p[2]))
      end
      prev = p
    end
  end
  return ch
end

-- ---------- the Stock tab (step 5) ----------
-- The Stock tab (2.19's targets): crafted goods (target, held, to craft, cover − n +; Restock)
-- and materials (target, grey when it comes from the covers; held; to buy; 7-day avg = the most Make list pays; held value; to
-- fill; a total). Targets: click to change (Crafting.lua's dialog: blank = from the covers, 0 removes it); Add
-- material: shift-click an item or type its name. Counts across both accounts (the common pool); the lines come from
-- Model.lua's stockLines (the queue's own needs don't count as stock).
local function makeStock(parent)
  local v = CreateFrame("Frame", nil, parent)
  v:SetAllPoints()
  -- the footer, as the Queue's (Josh, 2026-12-13): Back to Crafts, Make Auctionator list (it includes what Stock is
  -- short of), the message; Restock and Add material on the right
  v.foot = CreateFrame("Frame", nil, v)
  v.foot:SetPoint("BOTTOMLEFT"); v.foot:SetPoint("BOTTOMRIGHT")
  v.foot:SetHeight(54)
  v.foot.bg = tex(v.foot, "BACKGROUND", { 0.090, 0.102, 0.125 }); v.foot.bg:SetAllPoints()
  local fl = tex(v.foot, "BORDER", C.line)
  fl:SetPoint("TOPLEFT"); fl:SetPoint("TOPRIGHT"); fl:SetHeight(1)
  v.back = button(v.foot, "Back to Crafts", "ghost", function() BavvbScanDB.bsfTab = "crafts"; refresh() end)
  v.back:SetHeight(30)
  v.back:SetPoint("LEFT", 14, 0)
  v.make = button(v.foot, "Make Auctionator list", "primary", function()
    local msg, asked = M.makeList(state.makeArmed, IsShiftKeyDown and IsShiftKeyDown() or nil)
    state.snote = msg
    if asked then state.makeArmed = true; C_Timer.After(5, function() state.makeArmed = nil end) else state.makeArmed = nil end
    if msg then M.say(msg) end
    refresh()
  end)
  v.make:SetHeight(30)
  v.make:SetPoint("LEFT", v.back, "RIGHT", 8, 0)
  v.make.tip = function() return { "Make Auctionator list", "What the queue still has to buy, plus what Stock is short of (when that's on in Settings). Queue items at most their max price; Stock items at most their average 7-day price." } end
  v.raw = button(v.foot, "Raw list", "ghost", function()
    local msg = M.rawList()
    state.snote = msg
    if msg then M.say(msg) end
    refresh()
  end)
  v.raw:SetHeight(30)
  v.raw:SetPoint("LEFT", v.make, "RIGHT", 8, 0)
  v.raw.tip = function() return { "Raw Auctionator list", "Every material short of its target, at the full shortfall, with no max prices: you choose what to pay. A separate list from Make list's, named \"" .. BavvbScanShop().name .. " raw\"." } end
  v.addBtn = button(v.foot, "Add material", nil, function() if BavvbScanAskMaterial then BavvbScanAskMaterial() end end)
  v.addBtn:SetHeight(30)
  v.addBtn:SetPoint("RIGHT", -14, 0)
  v.addBtn.tip = { "Add material", "Shift-click the item (bags, a recipe, the auction house) or type its name; then its target." }
  v.queueBtn = button(v.foot, "Restock", nil, restockClick)
  v.queueBtn:SetHeight(30)
  v.queueBtn:SetPoint("RIGHT", v.addBtn, "LEFT", -8, 0)
  v.queueBtn.tip = RESTOCK_TIP
  v.note = text(v.foot, 12, "regular", C.muted)
  v.note:SetPoint("LEFT", v.raw, "RIGHT", 12, 0)
  v.note:SetPoint("RIGHT", v.queueBtn, "LEFT", -12, 0)
  v.view = CreateFrame("Frame", nil, v)
  v.view:SetPoint("TOPLEFT"); v.view:SetPoint("BOTTOMRIGHT", v.foot, "TOPRIGHT")
  if v.view.SetClipsChildren then v.view:SetClipsChildren(true) end
  v.view:EnableMouseWheel(true)
  v.scroll = 0
  v.content = CreateFrame("Frame", nil, v.view)
  v.content:SetPoint("TOPLEFT"); v.content:SetPoint("TOPRIGHT")
  v.content:SetHeight(10)
  v.view:SetScript("OnMouseWheel", function(_, d)
    local max = math.max(0, (v.content:GetHeight() or 0) - (v.view:GetHeight() or 0))
    v.scroll = math.max(0, math.min(max, v.scroll - d * 40))
    v.content:ClearAllPoints()
    v.content:SetPoint("TOPLEFT", 0, v.scroll); v.content:SetPoint("TOPRIGHT", 0, v.scroll)
  end)
  local c = v.content
  local CC = { { "Target", 70 }, { "Held", 64 }, { "To craft", 70 }, { "Cover (crafts)", 110 } }
  local MC = { { "Target", 64 }, { "Held", 64 }, { "To buy", 64 }, { "7-day avg", 84 }, { "Held value", 90 }, { "To fill", 90 } }
  local function colX(cols, i) local x = 0; for k = i + 1, #cols do x = x + cols[k][2] end; return x end
  local function header(cols)
    local h = CreateFrame("Frame", nil, c)
    h:SetHeight(24)
    local f = text(h, 12, "medium", C.muted); f:SetPoint("LEFT", 8, 0); f:SetText("Item")
    for i, col in ipairs(cols) do
      local t = text(h, 12, "medium", C.muted, "CENTER")
      t:SetPoint("RIGHT", h, "RIGHT", -colX(cols, i), 0); t:SetWidth(col[2]); t:SetText(col[1])
    end
    local ln = tex(h, "BORDER", C.line)
    ln:SetPoint("BOTTOMLEFT"); ln:SetPoint("BOTTOMRIGHT"); ln:SetHeight(1)
    return h
  end
  local function title(label)
    local f = text(c, 11, "medium", C.muted)
    f:SetText(label)
    return f
  end
  v.cTitle, v.mTitle = title("CRAFTED GOODS"), title("MATERIALS")
  v.cHint = text(c, 12, "regular", C.faint); v.cHint:SetText("right-click a recipe in Crafts to add one")
  v.mHint = text(c, 12, "regular", C.faint); v.mHint:SetText("both accounts · what's short goes on the Auctionator list · click one for its price history")
  v.cHead, v.mHead = header(CC), header(MC)
  v.cRows, v.mRows = {}, {}
  local function cell(r, cols, i)
    local t = text(r, 13, "regular", C.text, "CENTER")
    t:SetPoint("RIGHT", r, "RIGHT", -colX(cols, i), 0); t:SetWidth(cols[i][2])
    return t
  end
  local function baseRow(cols)
    local r = CreateFrame("Button", nil, c)
    r:SetHeight(30)
    r.bg = tex(r, "BACKGROUND", C.hover); r.bg:SetAllPoints(); r.bg:SetAlpha(0)
    r.stripe = tex(r, "BACKGROUND", { 1, 1, 1 }, 0.035)
    r.stripe:SetDrawLayer("BACKGROUND", -1)
    r.stripe:SetAllPoints(); r.stripe:Hide()
    r.icon = iconButton(r, 22)
    r.icon:SetPoint("LEFT", 8, 0)
    r.name = text(r, 13, "regular", C.text)
    r.name:SetPoint("LEFT", r.icon, "RIGHT", 8, 0)
    r.name:SetPoint("RIGHT", r, "RIGHT", -(colX(cols, 0) + 6), 0)
    -- the target: a number you click to change
    r.target = button(r, "0", "ghost", nil, cols[1][2] - 12)
    r.target:SetHeight(22)
    r.target:SetPoint("RIGHT", r, "RIGHT", -(colX(cols, 1) + 6), 0)
    r:SetScript("OnEnter", function(self) self.bg:SetAlpha(1); if self.tip then showTip(self, self.tip) end end)
    r:SetScript("OnLeave", function(self) if not self.isSel then self.bg:SetAlpha(0) end; hideTip() end)
    return r
  end
  local function craftedRow(i)
    local r = v.cRows[i]
    if r then return r end
    r = baseRow(CC)
    r.held, r.short = cell(r, CC, 2), cell(r, CC, 3)
    r.minus = button(r, "-", nil, nil, 24); r.minus:SetHeight(22)
    r.count = text(r, 13, "regular", C.text, "CENTER"); r.count:SetWidth(36)
    r.plus = button(r, "+", nil, nil, 24); r.plus:SetHeight(22)
    r.plus:SetPoint("RIGHT", r, "RIGHT", -12, 0)
    r.count:SetPoint("RIGHT", r.plus, "LEFT", -2, 0)
    r.minus:SetPoint("RIGHT", r.count, "LEFT", -2, 0)
    v.cRows[i] = r
    return r
  end
  local function materialRow(i)
    local r = v.mRows[i]
    if r then return r end
    r = baseRow(MC)
    r.held, r.short, r.max, r.value, r.fill = cell(r, MC, 2), cell(r, MC, 3), cell(r, MC, 4), cell(r, MC, 5), cell(r, MC, 6)
    -- click: its price history in the chart below (the Queue's selected-row look: gold mark, darker band)
    r.mark = tex(r, "ARTWORK", C.gold)
    r.mark:SetPoint("TOPLEFT"); r.mark:SetPoint("BOTTOMLEFT"); r.mark:SetWidth(2); r.mark:Hide()
    r:SetScript("OnClick", function(self) state.ssel = self.item; refresh() end)
    v.mRows[i] = r
    return r
  end
  v.total = CreateFrame("Frame", nil, c)
  v.total:SetHeight(30)
  v.total.band = tex(v.total, "BACKGROUND", { 0.133, 0.153, 0.192 }); v.total.band:SetAllPoints()
  v.total.k = text(v.total, 14, "semi", C.text); v.total.k:SetPoint("LEFT", 12, 0); v.total.k:SetText("Total")
  v.total.value = cell(v.total, MC, 5); v.total.fill = cell(v.total, MC, 6)
  setFont(v.total.value, "semi", 14); setFont(v.total.fill, "semi", 14)
  v.total.note = text(v.total, 12, "regular", C.muted); v.total.note:SetPoint("LEFT", v.total.k, "RIGHT", 12, 0)
  v.empty1 = text(c, 13, "regular", C.faint); v.empty2 = text(c, 13, "regular", C.faint)
  v.chart = makeChart(c)

  function v.Update(self, fav)
    local res = M.prices(fav)
    local need
    if #BavvbScanShop().recipes > 0 then local _, _, n = M.shopping(fav, res); need = n end
    local lines = M.stockLines(fav, need)
    local week = function(id) return Core.week(BavvbScanApi, res.faction, id) end
    local y = -14
    -- crafted goods
    self.cTitle:ClearAllPoints(); self.cTitle:SetPoint("TOPLEFT", c, "TOPLEFT", 16, y - 6)
    self.cHint:ClearAllPoints(); self.cHint:SetPoint("LEFT", self.cTitle, "RIGHT", 10, 0)
    y = y - 32
    self.cHead:ClearAllPoints(); self.cHead:SetPoint("TOPLEFT", c, "TOPLEFT", 8, y); self.cHead:SetPoint("RIGHT", c, "RIGHT", -8, 0)
    y = y - 26
    for i, l in ipairs(lines.c) do
      local r = craftedRow(i)
      r:ClearAllPoints(); r:SetPoint("TOPLEFT", c, "TOPLEFT", 8, y); r:SetPoint("RIGHT", c, "RIGHT", -8, 0)
      if i % 2 == 0 then r.stripe:Show() else r.stripe:Hide() end
      r.icon:SetItem(l.id)
      local qc = qualityColor(l.id)
      r.name:SetText(qc and paint(l.name, qc) or l.name)
      local id, name = l.id, l.name
      r.target:SetLabel(tostring(l.target))
      r.target.onClick = function() if BavvbScanAskTarget then BavvbScanAskTarget(id, "c", name) end end
      r.target.tip = { "Target", "Click to change it (0 or blank removes it)." }
      r.held:SetText(tostring(l.held))
      r.short:SetText(l.short > 0 and paint(tostring(l.short), C.neg) or "")
      r.count:SetText(tostring(l.cover or 0))
      r.minus.onClick = function() if (l.cover or 0) > 0 then M.stepCover(id, -1); refresh() end end
      r.plus.onClick = function() M.stepCover(id, 1); refresh() end
      local queued = l.free - l.held - (l.theirs or 0)
      local t = { { name, qc }, { "Target", tostring(l.target) }, { "Held (both accounts)", tostring(l.held) } }
      if queued > 0 then t[#t + 1] = { "Queued", tostring(queued) } end
      if (l.theirs or 0) > 0 then t[#t + 1] = { "Queued on the other account", tostring(l.theirs) } end
      t[#t + 1] = { "To craft", tostring(l.short), total = true }
      t[#t + 1] = { "Cover", (l.cover or 0) .. " crafts' worth of materials", dim = true }
      r.tip = t
      r:Show()
      y = y - 30
    end
    for i = #lines.c + 1, #self.cRows do self.cRows[i]:Hide() end
    self.empty1:ClearAllPoints()
    if #lines.c == 0 then self.empty1:SetPoint("TOPLEFT", c, "TOPLEFT", 16, y - 6); self.empty1:SetText("No crafted goods yet: right-click a recipe in Crafts."); self.empty1:Show(); y = y - 30
    else self.empty1:Hide() end
    -- materials
    y = y - 20
    self.mTitle:ClearAllPoints(); self.mTitle:SetPoint("TOPLEFT", c, "TOPLEFT", 16, y - 6)
    self.mHint:ClearAllPoints(); self.mHint:SetPoint("LEFT", self.mTitle, "RIGHT", 10, 0)
    y = y - 32
    self.mHead:ClearAllPoints(); self.mHead:SetPoint("TOPLEFT", c, "TOPLEFT", 8, y); self.mHead:SetPoint("RIGHT", c, "RIGHT", -8, 0)
    y = y - 26
    local heldValue, fillCost, unpriced = 0, 0, 0
    local selLine
    for _, l in ipairs(lines.m) do if l.id == state.ssel then selLine = l end end
    selLine = selLine or lines.m[1]
    state.ssel = selLine and selLine.id
    for i, l in ipairs(lines.m) do
      local r = materialRow(i)
      r:ClearAllPoints(); r:SetPoint("TOPLEFT", c, "TOPLEFT", 8, y); r:SetPoint("RIGHT", c, "RIGHT", -8, 0)
      if i % 2 == 0 then r.stripe:Show() else r.stripe:Hide() end
      r.icon:SetItem(l.id)
      local qc = qualityColor(l.id)
      r.name:SetText(qc and paint(l.name, qc) or l.name)
      local id, name = l.id, l.name
      local w = week(id)
      local hv, fc = w and l.held * w or nil, w and l.short * w or nil
      if w then heldValue, fillCost = heldValue + hv, fillCost + fc else unpriced = unpriced + 1 end
      r.target:SetLabel(tostring(l.target))
      local tc = l.auto and C.muted or C.text -- grey: from the covers; white: your own
      r.target.label:SetTextColor(tc[1], tc[2], tc[3])
      r.target.onClick = function() if BavvbScanAskTarget then BavvbScanAskTarget(id, "m", name) end end
      r.target.tip = { "Target", "Click to change it: a number of your own, blank = from the covers, 0 removes it." }
      r.held:SetText(l.held >= l.target and paint(tostring(l.held), C.pos) or tostring(l.held)) -- green: target met (Josh, 2026-12-13)
      r.short:SetText(l.short > 0 and paint(tostring(l.short), C.neg) or "")
      r.max:SetText(w and money(w) or paint("none", C.faint))
      r.value:SetText((hv and hv > 0) and money(hv) or "")
      r.fill:SetText((fc and fc > 0) and money(fc) or "")
      local t = { { name, qc }, { "Target" .. (l.auto and "  (from the covers)" or ""), tostring(l.target) } }
      for _, part in ipairs(l.parts or {}) do t[#t + 1] = { "   " .. part.name .. "  x" .. part.cover, tostring(part.units), dim = true } end
      t[#t + 1] = { "Held (both accounts)", tostring(l.held) }
      if l.free ~= l.held then t[#t + 1] = { "Used by the queue", tostring(l.held - l.free), dim = true } end
      t[#t + 1] = { "To buy", tostring(l.short), total = true }
      t[#t + 1] = { "Average 7-day price (most it buys at)", w and money(w) or "none" }
      if l.short > 0 and not w then t[#t + 1] = paint("No 7-day price: not put on the list.", C.neg) end
      r.tip = t
      r.item = id
      r.isSel = (l == selLine)
      local bc = r.isSel and C.sel or C.hover
      r.bg:SetColorTexture(bc[1], bc[2], bc[3]); r.bg:SetAlpha(r.isSel and 1 or 0)
      if r.isSel then r.mark:Show() else r.mark:Hide() end
      r:Show()
      y = y - 30
    end
    for i = #lines.m + 1, #self.mRows do self.mRows[i]:Hide() end
    self.empty2:ClearAllPoints()
    if #lines.m == 0 then
      self.empty2:SetPoint("TOPLEFT", c, "TOPLEFT", 16, y - 6); self.empty2:SetText("No materials yet: Add material, above."); self.empty2:Show()
      self.total:Hide(); y = y - 30
    else
      self.empty2:Hide()
      self.total:ClearAllPoints(); self.total:SetPoint("TOPLEFT", c, "TOPLEFT", 8, y - 4); self.total:SetPoint("RIGHT", c, "RIGHT", -8, 0)
      self.total.value:SetText(money(heldValue))
      self.total.fill:SetText(fillCost > 0 and money(fillCost) or "")
      self.total.note:SetText(unpriced > 0 and (unpriced .. " without a 7-day price left out") or "")
      self.total:Show()
      y = y - 38
    end
    -- the selected material's price history
    if selLine then
      local days = BavvbScanDB.bsfChartDays or 7
      local qc = qualityColor(selLine.id)
      self.chart:ClearAllPoints(); self.chart:SetPoint("TOPLEFT", c, "TOPLEFT", 8, y - 8); self.chart:SetPoint("RIGHT", c, "RIGHT", -8, 0)
      self.chart:Show()
      self.chart:Draw(qc and paint(selLine.name, qc) or selLine.name, Core.history(BavvbScanApi, res.faction, selLine.id, days),
        week(selLine.id), res.faction, days)
      y = y - 266
    else self.chart:Hide() end
    self.note:SetText(state.snote or "")
    c:SetHeight(-y + 30)
  end
  return v
end

local function makePlaceholder(parent, what)
  local v = CreateFrame("Frame", nil, parent)
  v:SetAllPoints()
  local t = text(v, 13, "regular", C.muted, "CENTER")
  t:SetPoint("CENTER")
  t:SetText(what)
  function v.Update() end
  return v
end

-- the settings panel (behind the gear)
local function makeSettings(parent)
  local d = CreateFrame("Frame", nil, parent)
  d:SetPoint("TOPRIGHT"); d:SetPoint("BOTTOMRIGHT")
  d:SetWidth(310)
  d:SetFrameLevel((parent:GetFrameLevel() or 1) + 20)
  d:EnableMouse(true)
  d.bg = tex(d, "BACKGROUND", { 0.098, 0.110, 0.137 })
  d.bg:SetAllPoints()
  local edge = tex(d, "BORDER", C.line2)
  edge:SetPoint("TOPLEFT"); edge:SetPoint("BOTTOMLEFT"); edge:SetWidth(1)
  local title = text(d, 14, "semi", C.text)
  title:SetPoint("TOPLEFT", 16, -16)
  title:SetText("Settings")
  local close = button(d, "×", "ghost", function() d:Hide() end, 28)
  close:SetPoint("TOPRIGHT", -10, -10)
  local y = -48
  d.controls = {}
  local function row(label, control, desc)
    local l = text(d, 13, "regular", C.text)
    l:SetPoint("TOPLEFT", 16, y - 4)
    l:SetText(label)
    if control then control:SetPoint("TOPRIGHT", d, "TOPRIGHT", -16, y); d.controls[#d.controls + 1] = control end
    local h = 30
    if desc then
      local t = text(d, 12, "regular", C.muted)
      if t.SetWordWrap then t:SetWordWrap(true) end
      t:SetPoint("TOPLEFT", 16, y - 28)
      t:SetWidth(278)
      t:SetText(desc)
      h = h + math.max(14, (t:GetStringHeight() or 28)) + 6
    end
    local sep = tex(d, "BORDER", C.line)
    sep:SetPoint("TOPLEFT", 16, y - h - 4); sep:SetPoint("TOPRIGHT", -16, y - h - 4); sep:SetHeight(1)
    y = y - h - 14
  end
  local keep = box(d, 56, function() return (M.pctText(BavvbScanShop().ret):gsub("%%", "")) end,
    function(t) local n = M.parsePct(t); if n then BavvbScanShop().ret = n; refresh() end end, true)
  row("Keep at least (%)", keep, "Return on cost after the AH cut. Max prices keep every queued recipe at or above it.")
  row("Crafted reagents", segmented(d, { { "make", "Make" }, { "buy", "Buy" } },
    function() return BavvbScanShop().buyMade and "buy" or "make" end,
    function(k) BavvbScanShop().buyMade = (k == "buy") or nil; refresh() end),
    "Make: craft a reagent (bars, oils) when that's cheaper than buying it. Buy: never craft one.")
  row("Add Stock shortfall to the list", toggle(d, function() return BavvbScanDB.listStock ~= false end,
    function(on) if on then BavvbScanDB.listStock = nil else BavvbScanDB.listStock = false end; refresh() end),
    "Make Auctionator list also buys what the Stock tab is short of, at the 7-day price at most.")
  row("Auctionator list name", box(d, 130, function() return BavvbScanShop().name end,
    function(t) t = (t or ""):gsub("^%s+", ""):gsub("%s+$", ""); BavvbScanShop().name = t ~= "" and t or M.DEFAULT_LIST end))
  row("Game item tooltips on rows", toggle(d, function() return BavvbScanDB.itemTips and true or false end,
    function(on) BavvbScanDB.itemTips = on or nil end), "Hovering a row shows the game's tooltip for the item it makes.")
  row("Open professions in BSF", toggle(d, hideBlizz, function(on)
      BavvbScanDB.bsfHideBlizz = (not on) and false or nil
      if on and hostOpen() then blizzAway() elseif not on then blizzBack() end
    end),
    "On: a profession opens in BSF and Blizzard's window stays out of sight (still open: crafting needs it). Off: Blizzard's window, with a BSF button to switch. The title bar's Blizzard window button switches too; the choice is kept.")
  d.sync = text(d, 12, "regular", C.muted)
  d.sync:SetPoint("TOPLEFT", 16, y - 4)
  d.sync:SetWidth(278)
  if d.sync.SetWordWrap then d.sync:SetWordWrap(true) end
  function d.Update(self)
    for _, c in ipairs(self.controls) do if c.Update then c:Update() end end
    local on = BavvbScanSyncOnline and BavvbScanSyncOnline() or {}
    self.sync:SetText("Sync: " .. (#on > 0 and (table.concat(on, ", ") .. " online") or "the other account isn't online") .. ". /bsf sync for details.")
  end
  d:Hide()
  return d
end

local TABS = { { "crafts", "Crafts" }, { "queue", "Queue" }, { "stock", "Stock" } }

local function save()
  if not win then return end
  local d = db()
  d.x, d.y = win:GetLeft(), win:GetTop()
  d.w = win:GetWidth()
  if not d.min then d.h = win:GetHeight() end -- minimized: keep the full height for the restore
end

local function makeWindow()
  if win then return win end
  local f = CreateFrame("Frame", "BavvbScanBSFWindow", UIParent)
  f:Hide() -- a new frame starts shown in the game: hidden until asked for (2.30 fix: /bsf hid it again at once)
  local d = db()
  f:SetSize(d.w or W, d.h or H)
  if d.x and d.y then f:SetPoint("TOPLEFT", UIParent, "BOTTOMLEFT", d.x, d.y) else f:SetPoint("CENTER") end
  f:SetFrameStrata("HIGH")
  f:SetClampedToScreen(true)
  f:EnableMouse(true)
  f:SetMovable(true)
  f:SetResizable(true)
  if f.SetResizeBounds then f:SetResizeBounds(640, 440, 1800, 1200) elseif f.SetMinResize then f:SetMinResize(640, 440) end
  f.bg = tex(f, "BACKGROUND", C.win, 0.98)
  f.bg:SetAllPoints()
  border(f, C.line2)
  if UISpecialFrames then table.insert(UISpecialFrames, "BavvbScanBSFWindow") end -- Escape closes it

  -- title bar (drag to move)
  local bar = CreateFrame("Frame", nil, f)
  bar:SetPoint("TOPLEFT"); bar:SetPoint("TOPRIGHT")
  bar:SetHeight(44)
  bar:EnableMouse(true)
  bar:RegisterForDrag("LeftButton")
  bar:SetScript("OnDragStart", function() f:StartMoving() end)
  bar:SetScript("OnDragStop", function() f:StopMovingOrSizing(); save() end)
  local brand = text(bar, 12, "semi", C.gold)
  brand:SetPoint("LEFT", 16, 0)
  brand:SetText("BSF")
  f.prof = button(bar, "Profession", nil, function(b)
    local fav = BavvbScanFavorites
    if not fav or not fav.recipes then return end
    local cur, items = shownProfession(fav), {}
    for _, p in ipairs(professions(fav)) do
      items[#items + 1] = { p, function()
        state.prof, BavvbScanDB.bsfProf, state.sel = p, p, nil
        if win then win.views.crafts.table.offset = 0 end
        refresh()
      end, p == cur }
    end
    showMenu(b, items)
  end)
  f.prof:SetPoint("LEFT", brand, "RIGHT", 12, 0)
  f.prof.label:ClearAllPoints()
  f.prof.label:SetPoint("LEFT", 12, 0)
  f.prof.arrow = symbol(f.prof, 10, C.muted)
  f.prof.arrow:SetPoint("RIGHT", -10, 0)
  f.prof.arrow:SetText("▼")
  function f.prof.SetLabel(self, t)
    self.label:SetText(t)
    self:SetWidth((self.label:GetStringWidth() or 80) + 40)
  end
  f.fresh = text(bar, 12, "regular", C.muted)
  f.fresh:SetPoint("LEFT", f.prof, "RIGHT", 12, 0)
  f.close = button(bar, "×", "ghost", function() f:Hide() end, 30)
  f.close:SetPoint("RIGHT", -10, 0)
  -- minimize (2.32, Josh 2026-12-14): BSF folds to its title bar where it is; again = back to full size (remembered)
  f.min = button(bar, MINUS(), "ghost", function() f:SetMinimized(not db().min) end, 30)
  f.min:SetPoint("RIGHT", f.close, "LEFT", -2, 0)
  f.min.tip = function() return { db().min and "Restore" or "Minimize", db().min and "Back to full size." or "Fold BSF to its title bar." } end
  f.gear = button(bar, "Settings", "ghost", function() if f.settings:IsShown() then f.settings:Hide() else f.settings:Update(); f.settings:Show() end end)
  f.gear:SetPoint("RIGHT", f.min, "LEFT", -4, 0)
    f.blizz = button(bar, "Blizzard window", "ghost", function()
    if not hostOpen() then return end
    BavvbScanDB.bsfHideBlizz = false -- remembered: professions open in Blizzard's window until its BSF button
    blizzBack()
    state.swapping = true
    f:Hide()
    state.swapping = nil
  end)
  f.blizz:SetPoint("RIGHT", f.gear, "LEFT", -6, 0)
  -- Sync (2.45, Josh 2026-12-30: "force sync"): both accounts count everything afresh and send it
  f.sync = button(bar, "Sync", "ghost", function()
    if not BavvbScanSyncNow or BavvbScanSyncState().running == "full" then return end
    BavvbScanSyncNow(function(ok, why)
      M.say(ok and paint("Synced: both accounts have each other's fresh counts.", C.pos) or paint(BavvbScanSyncWhy(why) .. ": not synced.", C.neg))
      refresh()
    end)
    refresh()
  end)
  f.sync:SetPoint("RIGHT", f.blizz, "LEFT", -6, 0)
  f.sync.tip = function()
    local st = BavvbScanSyncState and BavvbScanSyncState() or {}
    local t = { "Sync", "Both accounts count their stock afresh and send everything to each other, queues included. The other account must be logged in on John or Simone." }
    if st.last and not st.last.ok then t[#t + 1] = paint(BavvbScanSyncWhy(st.last.why) .. " (" .. M.clock(st.last.t) .. ").", C.neg) end
    if st.stockAt then t[#t + 1] = "Last word on the other account's stock: " .. whenText(st.stockAt) .. "." end
    return t
  end
  f.fresh:SetPoint("RIGHT", f.sync, "LEFT", -8, 0)
  if f.fresh.SetWordWrap then f.fresh:SetWordWrap(false) end
  f.blizz.tip = function() return { "Blizzard window", hostOpen() and "Switch to Blizzard's profession window (remembered). Its BSF button switches back." or "Open a profession first." } end

  -- tabs
  local tabs = CreateFrame("Frame", nil, f)
  f.tabsFrame = tabs
  tabs:SetPoint("TOPLEFT", 0, -44); tabs:SetPoint("TOPRIGHT", 0, -44)
  tabs:SetHeight(34)
  local tl = tex(tabs, "BORDER", C.line)
  tl:SetPoint("BOTTOMLEFT"); tl:SetPoint("BOTTOMRIGHT"); tl:SetHeight(1)
  f.tabs = {}
  local x = 12
  for i, tb in ipairs(TABS) do
    local b = CreateFrame("Button", nil, tabs)
    b.key = tb[1]
    b.label = text(b, 13, "medium", C.muted, "CENTER")
    b.label:SetPoint("CENTER", 0, 1)
    b.label:SetText(tb[2])
    b.line = tex(b, "ARTWORK", C.gold)
    b.line:SetPoint("BOTTOMLEFT", 0, 0); b.line:SetPoint("BOTTOMRIGHT", 0, 0); b.line:SetHeight(2)
    b:SetSize((b.label:GetStringWidth() or 50) + 30, 34)
    b:SetPoint("BOTTOMLEFT", x, 0)
    x = x + ((b.label:GetStringWidth() or 50) + 30) + 2
    b:SetScript("OnClick", function() BavvbScanDB.bsfTab = b.key; refresh() end)
    f.tabs[i] = b
  end

  -- the views
  local body = CreateFrame("Frame", nil, f)
  body:SetPoint("TOPLEFT", 0, -78); body:SetPoint("BOTTOMRIGHT", 0, 0)
  f.body = body
  f.views = {
    crafts = makeCrafts(body),
    queue = makeQueue(body),
    stock = makeStock(body),
  }
  f.settings = makeSettings(body)

  -- resize grip
  local grip = CreateFrame("Button", nil, f)
  grip:SetSize(16, 16)
  grip:SetPoint("BOTTOMRIGHT", -2, 2)
  grip:SetFrameLevel((f:GetFrameLevel() or 1) + 60) -- above the detail panel (Josh, 2026-12-13: it covered the corner)
  grip:SetNormalTexture("Interface\\ChatFrame\\UI-ChatIM-SizeGrabber-Up")
  grip:SetHighlightTexture("Interface\\ChatFrame\\UI-ChatIM-SizeGrabber-Highlight")
  grip:SetPushedTexture("Interface\\ChatFrame\\UI-ChatIM-SizeGrabber-Down")
  grip:SetScript("OnMouseDown", function() f:StartSizing("BOTTOMRIGHT") end)
  grip:SetScript("OnMouseUp", function() f:StopMovingOrSizing(); save(); refresh() end)
  -- and the bottom-left corner (2.32, Josh 2026-12-14): the grip mirrored
  local grip2 = CreateFrame("Button", nil, f)
  grip2:SetSize(16, 16)
  grip2:SetPoint("BOTTOMLEFT", 2, 2)
  grip2:SetFrameLevel((f:GetFrameLevel() or 1) + 60)
  for _, k in ipairs({ "Normal", "Highlight", "Pushed" }) do
    grip2["Set" .. k .. "Texture"](grip2, "Interface\\ChatFrame\\UI-ChatIM-SizeGrabber-" .. (k == "Normal" and "Up" or k == "Pushed" and "Down" or "Highlight"))
    local t = grip2["Get" .. k .. "Texture"] and grip2["Get" .. k .. "Texture"](grip2)
    if t and t.SetTexCoord then t:SetTexCoord(1, 0, 0, 1) end
  end
  grip2:SetScript("OnMouseDown", function() f:StartSizing("BOTTOMLEFT") end)
  grip2:SetScript("OnMouseUp", function() f:StopMovingOrSizing(); save(); refresh() end)
  f.grips = { grip, grip2 }
  function f.SetMinimized(self, on)
    local d = db()
    if on and not d.min then d.h = self:GetHeight() end
    d.min = on or nil
    local parts = { self.tabsFrame, self.body, grip, grip2 }
    for _, x in ipairs(parts) do if on then x:Hide() else x:Show() end end
    local left, top = self:GetLeft(), self:GetTop()
    self:SetHeight(on and 44 or (d.h or H))
    if left and top then -- keep the title bar where it is
      self:ClearAllPoints(); self:SetPoint("TOPLEFT", UIParent, "BOTTOMLEFT", left, top)
    end
    self.min:SetLabel(on and "+" or MINUS())
    save()
    if not on then refresh() end
  end
  if d.min then f:SetMinimized(true) end

  -- BSF is the profession's window while it has one (Josh, 2026-12-13: it should open and close with the profession):
  -- closing BSF closes the profession too, unless it was a swap to Blizzard's window
  f:SetScript("OnHide", function()
    hideTip(); hideMenu()
    local closeProfession = state.byProfession and not state.swapping and hostOpen() and hideBlizz()
    state.byProfession = nil
    blizzBack()
    if closeProfession then
      if C_TradeSkillUI and C_TradeSkillUI.CloseTradeSkill then pcall(C_TradeSkillUI.CloseTradeSkill)
      elseif HideUIPanel then pcall(HideUIPanel, host()) end
    end
  end)
  f:SetScript("OnShow", function() C_Timer.After(0, function() refresh() end) end) -- sizes settle a frame after showing
  win = f
  return f
end

refresh = function()
  if not win or not win:IsShown() then return end
  M.resetStock()
  local fav = BavvbScanFavorites
  local t = tab()
  for _, b in ipairs(win.tabs) do
    local on = b.key == t
    local c = on and C.text or C.muted
    b.label:SetTextColor(c[1], c[2], c[3])
    if on then b.line:Show() else b.line:Hide() end
    if b.key == "queue" then
      local n = 0
      for _, e in ipairs(BavvbScanShop().recipes) do n = n + e.count end
      b.label:SetText("Queue" .. (n > 0 and ("  " .. paint(tostring(n), C.gold)) or ""))
    end
  end
  for key, v in pairs(win.views) do if key == t then v:Show() else v:Hide() end end
  if not fav or fav.format ~= "bavvbfav" then
    win.prof:SetLabel("No recipe file")
    win.fresh:SetText(paint("In the shuffle app: File > Link game addon folder, then /reload.", C.amber))
    return
  end
  local prof = shownProfession(fav)
  win.prof:SetLabel(prof or "?")
  local view = win.views[t]
  if not db().min then view:Update(fav) end -- minimized: nothing to draw
  -- freshness: scan, hourly data, the other account
  local res = M.prices(fav)
  local parts = {}
  parts[#parts + 1] = res.book.scanTime and ("Scan " .. paint(M.clock(res.book.scanTime), C.text)) or paint("No scan on this faction", C.amber)
  if res.book.apiTime then parts[#parts + 1] = "Hourly " .. paint(M.clock(res.book.apiTime), C.text) end
  local on = BavvbScanSyncOnline and BavvbScanSyncOnline() or {}
  if #on > 0 then parts[#parts + 1] = paint("●", C.pos) .. " " .. table.concat(on, ", ") end
  local mism = BavvbScanRecipeMismatches and BavvbScanRecipeMismatches() or 0
  if mism > 0 then parts[#parts + 1] = paint("! " .. mism .. " recipes differ: /bsf mismatches", C.amber) end
  win.fresh:SetText(table.concat(parts, "   "))
  local sy = BavvbScanSyncState and BavvbScanSyncState() or {}
  win.sync:SetLabel(sy.running == "full" and "Syncing..." or not sy.last and "Sync"
    or sy.last.ok and ("Synced " .. M.clock(sy.last.t)) or paint("Sync failed", C.neg))
  local open = hostOpen()
  win.blizz:SetLabel(open and (hostPoints and "Blizzard window" or "Hide Blizzard window") or "Blizzard window")
  win.blizz.label:SetTextColor((open and C.text or C.faint)[1], (open and C.text or C.faint)[2], (open and C.text or C.faint)[3])
  if win.settings:IsShown() then win.settings:Update() end
end
BavvbScanBSFRefresh = function() refresh() end

-- everything that changes the queue or stock (Crafting.lua, MailStock.lua, the sync, a scan) redraws BSF
if BavvbScanFavRefresh then
  local old = BavvbScanFavRefresh
  BavvbScanFavRefresh = function(...) old(...); refresh() end
end

-- /bsf opens BSF, a second /bsf closes it (2.31: BSF is the only crafting window; the old one is gone)
function BavvbScanBSFToggle()
  local f = makeWindow()
  if f:IsShown() then f:Hide() return end
  f:Show()
  if hostOpen() and hideBlizz() then blizzAway() end
  refresh()
end

-- The BSF button on Blizzard's profession window (like TSM's): switches professions back to BSF (remembered).
local function blizzButton()
  local h = host()
  if not h then return end
  if not h.bsfButton then
    local b = button(h, "BSF", "primary", function()
      BavvbScanDB.bsfHideBlizz = nil
      local f = makeWindow()
      if not f:IsShown() then state.byProfession = true end
      f:Show()
      blizzAway()
      refresh()
    end)
    b:SetHeight(20)
    b:SetFrameLevel((h:GetFrameLevel() or 1) + 10)
    b:SetPoint("TOPRIGHT", h, "TOPRIGHT", -110, -1) -- left of TSM's button (Josh, 2026-12-13)
    b.tip = { "BSF", "Open professions in BSF (remembered). BSF's Blizzard window button switches back." }
    h.bsfButton = b
  end
  h.bsfButton:Show()
end

-- a profession opened: BSF takes Blizzard's window's place, unless Blizzard's window was the last one chosen
local function professionShown()
  blizzButton()
  M.readKnown()
  state.prof = M.professionName() -- the profession that opened is the one shown
  if not hideBlizz() then refresh() return end -- Blizzard's window, as chosen last
  local f = makeWindow()
  state.sel = nil
  if not f:IsShown() then state.byProfession = true end -- opened by the profession: it closes with it
  f:Show()
  if hideBlizz() then blizzAway() end
  refresh()
end

-- BSF takes over the moment Blizzard's window shows, in the same frame (Josh, 2026-12-13: waiting for TRADE_SKILL_SHOW
-- and a tenth of a second showed Blizzard's window first; TSM doesn't). The profession's name and known recipes
-- settle a moment later (TRADE_SKILL_SHOW, below), which redraws BSF.
local function hookHost()
  local h = host()
  if not h or h.bsfHooked then return end
  h.bsfHooked = true
  h:HookScript("OnShow", function()
    if BavvbScanDB and hideBlizz() then pcall(professionShown) end
  end)
end
hookHost()

local ev = CreateFrame("Frame")
local pending, bagsPending, settleGen, itemsPending = false, false, 0, false
ev:SetScript("OnEvent", function(_, event, arg)
  if event == "ADDON_LOADED" then
    if arg == "Blizzard_Professions" then hookHost() end
  elseif event == "TRADE_SKILL_SHOW" then
    hookHost()
    if not pending then
      pending = true
      C_Timer.After(0.1, function() pending = false; professionShown() end)
    end
  elseif event == "TRADE_SKILL_CLOSE" then
    blizzBack()
    -- the profession closed (its hotkey, Escape, walking away): BSF closes with it when the profession opened it
    if win and win:IsShown() and state.byProfession then win:Hide() else refresh() end
  elseif event == "ITEM_DATA_LOAD_RESULT" then
    -- a rarity the filter was waiting for (arg = item ID); many arrive together, so one redraw for the batch
    if M.qualityLoaded(arg) and not itemsPending then
      itemsPending = true
      C_Timer.After(0.3, function() itemsPending = false; refresh() end)
    end
  elseif event == "BAG_UPDATE_DELAYED" then
    if win and win:IsShown() and not bagsPending then
      bagsPending = true
      C_Timer.After(0.5, function() bagsPending = false; refresh() end)
    end
    -- and once more after the counts have settled (Josh, 2026-12-13: the Queue's bag counts lagged during a crafting
    -- session): counts read in the first second can be TSM's old ones, so PriceSource.lua empties its held cache again
    -- a second after the change; without a redraw after that, BSF kept the old counts until the next bag change.
    -- Only the last bag change of a run of crafts gets this redraw.
    settleGen = settleGen + 1
    local gen = settleGen
    C_Timer.After(1.2, function() if gen == settleGen then refresh() end end)
  end
end)
for _, e in ipairs({ "ADDON_LOADED", "TRADE_SKILL_SHOW", "TRADE_SKILL_CLOSE", "BAG_UPDATE_DELAYED", "ITEM_DATA_LOAD_RESULT" }) do pcall(ev.RegisterEvent, ev, e) end

-- for the tests
BavvbScanBSF = { money = money, profit = profit, window = function() return win end, state = state }
