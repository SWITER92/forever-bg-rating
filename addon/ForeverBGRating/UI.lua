-- In-game windows in the style of the app and the site: dark stone panels with
-- gold-edged frames, gold Morpheus titles like the game's own journal, Friz
-- numbers, and battleground plates.
local _, ns = ...
local L = ns.L

local function hex(h, a)
  return { tonumber(h:sub(1, 2), 16) / 255, tonumber(h:sub(3, 4), 16) / 255, tonumber(h:sub(5, 6), 16) / 255, a or 1 }
end

-- Same tokens as the app and the site.
local C = {
  stone = hex("0d0a08"), panel = hex("19140f"), panel2 = hex("120e0a"), well = hex("0b0907"),
  black = hex("000000"), edge = hex("6b5226"), edgeIn = hex("120d08"), bronze = hex("3b2c17"),
  rule = hex("8a6a2e"), line = hex("2a2016"), stripe = hex("ffffff", 0.025),
  gold = hex("ffd24a"), gold2 = hex("c9a24a"),
  ink = hex("ece3cf"), ink2 = hex("b9ad95"), ink3 = hex("857a66"),
  win = hex("5cc46a"), loss = hex("e5493d"), warn = hex("e19a5e"),
  ally = hex("4f8fe8"), horde = hex("e5493d"),
  btnTop = hex("2c2118"), red = hex("4a150f"), redHi = hex("62201a"),
}
-- older names other files may use
C.ok, C.bad, C.ink3 = C.win, C.loss, C.ink3
ns.C = C

-- Friz Quadrata for text and numbers, Morpheus for titles (both in the
-- client's own language variant, taken from the game's font objects).
local FRIZ = STANDARD_TEXT_FONT or "Fonts\\FRIZQT__.TTF"
local function morpheus()
  local f = QuestTitleFont and QuestTitleFont.GetFont and QuestTitleFont:GetFont()
  return f or "Fonts\\MORPHEUS.TTF"
end

local W, PAD = 460, 20
local RESC = { win = "win", loss = "loss", left = "warn", draw = "ink3", unknown = "ink3" }

------------------------------------------------------------------ helpers

local function rgb(c) return c[1], c[2], c[3], c[4] or 1 end

local function code(c)
  return ("|cff%02x%02x%02x"):format(c[1] * 255 + 0.5, c[2] * 255 + 0.5, c[3] * 255 + 0.5)
end

local function tex(parent, c, layer, sub)
  local t = parent:CreateTexture(nil, layer or "BACKGROUND", nil, sub)
  t:SetColorTexture(rgb(c))
  return t
end

local function txt(parent, size, c, justify, serif)
  local f = parent:CreateFontString(nil, "OVERLAY")
  f:SetFont(serif and morpheus() or FRIZ, size, "")
  f:SetTextColor(rgb(c))
  f:SetShadowColor(0, 0, 0, 1)
  f:SetShadowOffset(1, -1)
  f:SetJustifyH(justify or "LEFT")
  f:SetWordWrap(false)
  return f
end

-- The gold-edged frame of the app: black outline, gold line, dark line,
-- bronze line, then the panel. Sublevels keep the rings in order.
local function frame(parent, body, layer)
  local f = CreateFrame("Frame", nil, parent)
  layer = layer or "BACKGROUND"
  local rings = { C.black, C.edge, C.edgeIn, C.bronze }
  for i, c in ipairs(rings) do
    local t = tex(f, c, layer, i - 8)
    t:SetPoint("TOPLEFT", i - 1, -(i - 1))
    t:SetPoint("BOTTOMRIGHT", -(i - 1), i - 1)
  end
  local b = tex(f, body or C.panel, layer, -3)
  b:SetPoint("TOPLEFT", 4, -4)
  b:SetPoint("BOTTOMRIGHT", -4, 4)
  -- a faint lighter band at the top, like the gradient on the site
  local g = tex(f, hex("ffffff", 0.025), layer, -2)
  g:SetPoint("TOPLEFT", 4, -4)
  g:SetPoint("TOPRIGHT", -4, -4)
  g:SetHeight(18)
  f.body = b
  return f
end

-- Gold hairline that fades out at both ends.
local function rule(parent, y, inset, fromBottom)
  inset = inset or 16
  local parts = { 0.15, 0.55, 0.85, 0.55, 0.15 }
  local holder = CreateFrame("Frame", nil, parent)
  local a, b = fromBottom and "BOTTOMLEFT" or "TOPLEFT", fromBottom and "BOTTOMRIGHT" or "TOPRIGHT"
  holder:SetPoint(a, inset, y)
  holder:SetPoint(b, -inset, y)
  holder:SetHeight(1)
  local prev
  for i, a in ipairs(parts) do
    local t = tex(holder, { C.rule[1], C.rule[2], C.rule[3], a }, "ARTWORK")
    t:SetHeight(1)
    if i == 1 then t:SetPoint("LEFT") else t:SetPoint("LEFT", prev, "RIGHT") end
    t:SetWidth(((parent.w or W) - 2 * inset) / #parts)
    prev = t
  end
  return holder
end

local function button(parent, label, red, w)
  local b = CreateFrame("Button", nil, parent)
  b:SetSize(w or 120, 30)
  tex(b, C.black, "BACKGROUND", -8):SetAllPoints()
  local ring = tex(b, hex("7a5d2a"), "BACKGROUND", -7)
  ring:SetPoint("TOPLEFT", 1, -1)
  ring:SetPoint("BOTTOMRIGHT", -1, 1)
  local body = tex(b, red and C.red or C.btnTop, "BACKGROUND", -6)
  body:SetPoint("TOPLEFT", 2, -2)
  body:SetPoint("BOTTOMRIGHT", -2, 2)
  local shine = tex(b, hex("a8853f", 0.9), "BACKGROUND", -5)
  shine:SetPoint("TOPLEFT", 2, -2)
  shine:SetPoint("TOPRIGHT", -2, -2)
  shine:SetHeight(1)
  local low = tex(b, hex("000000", 0.35), "BACKGROUND", -4)
  low:SetPoint("BOTTOMLEFT", 2, 2)
  low:SetPoint("BOTTOMRIGHT", -2, 2)
  low:SetHeight(12)
  local hl = b:CreateTexture(nil, "HIGHLIGHT")
  hl:SetPoint("TOPLEFT", 2, -2)
  hl:SetPoint("BOTTOMRIGHT", -2, 2)
  hl:SetColorTexture(1, 0.82, 0.3, 0.12)
  local t = txt(b, 13, C.gold, "CENTER", true)
  t:SetPoint("CENTER", 0, 0)
  t:SetText(label)
  b.label = t
  return b
end

local function closeButton(parent)
  local x = CreateFrame("Button", nil, parent)
  x:SetSize(28, 28)
  x:SetPoint("TOPRIGHT", -10, -10)
  local t = txt(x, 20, C.gold2, "CENTER")
  t:SetPoint("CENTER")
  t:SetText("×")
  x:SetScript("OnEnter", function() t:SetTextColor(rgb(C.gold)) end)
  x:SetScript("OnLeave", function() t:SetTextColor(rgb(C.gold2)) end)
  x:SetScript("OnClick", function() parent:Hide() end)
  return x
end

local function window(name, w, h, savedKey)
  local f = CreateFrame("Frame", name, UIParent)
  f.w = w
  f:SetSize(w, h)
  f:SetFrameStrata("HIGH")
  f:SetClampedToScreen(true)
  f:SetMovable(true)
  f:EnableMouse(true)
  f:RegisterForDrag("LeftButton")
  f:SetScript("OnDragStart", f.StartMoving)
  f:SetScript("OnDragStop", function(self)
    self:StopMovingOrSizing()
    local p, _, rp, x, y = self:GetPoint()
    ns.db.ui = ns.db.ui or {}
    ns.db.ui[savedKey] = { p, rp, x, y }
  end)
  local pos = ns.db.ui and ns.db.ui[savedKey]
  if pos then f:SetPoint(pos[1], UIParent, pos[2], pos[3], pos[4]) else f:SetPoint("CENTER") end
  local rings = { C.black, C.edge, C.edgeIn, C.bronze }
  for i, c in ipairs(rings) do
    local t = tex(f, c, "BACKGROUND", i - 8)
    t:SetPoint("TOPLEFT", i - 1, -(i - 1))
    t:SetPoint("BOTTOMRIGHT", -(i - 1), i - 1)
  end
  local body = tex(f, C.stone, "BACKGROUND", -3)
  body:SetPoint("TOPLEFT", 4, -4)
  body:SetPoint("BOTTOMRIGHT", -4, 4)
  -- warm glow behind the title, like the light at the top of the site
  local glow = tex(f, hex("2a1d12", 0.85), "BACKGROUND", -2)
  glow:SetPoint("TOPLEFT", 4, -4)
  glow:SetPoint("TOPRIGHT", -4, -4)
  glow:SetHeight(56)
  local glow2 = tex(f, hex("2a1d12", 0.4), "BACKGROUND", -2)
  glow2:SetPoint("TOPLEFT", glow, "BOTTOMLEFT")
  glow2:SetPoint("TOPRIGHT", glow, "BOTTOMRIGHT")
  glow2:SetHeight(40)
  tinsert(UISpecialFrames, name)
  closeButton(f)
  return f
end

local function short(n)
  if not n then return "—" end
  if n >= 1e6 then return ("%.1f%s"):format(n / 1e6, L.MLN) end
  if n >= 1e4 then return ("%d%s"):format(math.floor(n / 1e3 + 0.5), L.THS) end
  if n >= 1e3 then return ("%.1f%s"):format(n / 1e3, L.THS) end
  return tostring(n)
end

------------------------------------------------------------------ data

local function solo(r) return not (r.qGrp or r.qAsGrp) end

local function myRow(r)
  for _, x in ipairs(r.score or {}) do
    if x.g == r.guid then return x end
  end
end

local function teamPlace(r, key)
  local me = myRow(r)
  if not me or not me[key] then return "?" end
  local place = 1
  for _, x in ipairs(r.score) do
    if x.t == me.t and x[key] and x[key] > me[key] then place = place + 1 end
  end
  return tostring(place)
end

local function stats(c)
  local s = { w = 0, l = 0, left = 0, grp = 0, maps = {}, order = {} }
  for _, r in ipairs(c.recs) do
    if solo(r) then
      local m = r.mapName or "?"
      local d = s.maps[m]
      if not d then d = { w = 0, l = 0 }; s.maps[m] = d; s.order[#s.order + 1] = m end
      if r.res == "win" then s.w, d.w = s.w + 1, d.w + 1
      elseif r.res == "loss" then s.l, d.l = s.l + 1, d.l + 1
      elseif r.res == "left" then s.left, d.l = s.left + 1, d.l + 1 end
    else
      s.grp = s.grp + 1
    end
  end
  table.sort(s.order, function(a, b)
    local x, y = s.maps[a], s.maps[b]
    return x.w + x.l > y.w + y.l
  end)
  return s
end

local function status()
  local p = ns.chr.pending
  local _, kind = IsInInstance()
  if p and not p.done and kind == "pvp" then return C.ally, L.ST_BATTLE:format(p.mapName or "?"), L.ST_BATTLE_R end
  local qs = ns.GetQueues()
  for i = 1, GetMaxBattlefieldID and GetMaxBattlefieldID() or 3 do
    local st, map = GetBattlefieldStatus(i)
    if st == "queued" or st == "confirm" then
      local q = qs[i]
      if q and (q.grp or q.asGrp) then return C.warn, L.ST_GROUP:format(map or "?"), L.ST_UNRATED end
      if st == "confirm" then return C.gold, L.ST_CONFIRM:format(map or "?"), L.ST_RATED end
      return C.win, L.ST_SOLO:format(map or "?"), L.ST_RATED
    end
  end
  return C.ink3, L.ST_IDLE, ""
end

local function classColor()
  local cls = UnitClass and select(2, UnitClass("player"))
  local c = cls and RAID_CLASS_COLORS and RAID_CLASS_COLORS[cls]
  if c then return { c.r, c.g, c.b, 1 } end
  return C.ink
end

------------------------------------------------------------------ main window

local main
local MAP_ROWS, RECENT_ROWS = 4, 5
local PLATE_H, PLATE_GAP, MAPS_TOP = 52, 6, -270
local RECENT_H = RECENT_ROWS * 26 + 36

local function build()
  main = window("ForeverBGRatingMain", W, 740, "main")
  main:Hide()   -- new frames start shown; the toggle below decides

  main.title = txt(main, 22, C.gold, "CENTER", true)
  main.title:SetPoint("TOP", 0, -18)
  main.title:SetText(L.UI_TITLE)
  rule(main, -52)

  -- character line
  main.name = txt(main, 20, C.ink, "LEFT", true)
  main.name:SetPoint("TOPLEFT", PAD + 2, -64)
  main.who = txt(main, 12, C.ink3)
  main.who:SetPoint("TOPLEFT", PAD + 2, -90)

  -- status bar
  local st = frame(main, C.panel2)
  st:SetPoint("TOPLEFT", PAD, -112)
  st:SetPoint("TOPRIGHT", -PAD, -112)
  st:SetHeight(32)
  main.dot = tex(st, C.win, "ARTWORK")
  main.dot:SetSize(8, 8)
  main.dot:SetPoint("LEFT", 14, 0)
  main.statusR = txt(st, 12, C.win, "RIGHT")
  main.statusR:SetPoint("RIGHT", -14, 0)
  main.status = txt(st, 12, C.ink2)
  main.status:SetPoint("LEFT", 30, 0)
  main.status:SetPoint("RIGHT", main.statusR, "LEFT", -10, 0)

  -- four plaques: label in gold over a big number
  main.tiles = {}
  local tw = (W - 2 * PAD - 3 * 8) / 4
  local labels = { L.T_WIN, L.T_LOSS, L.T_LEFT, L.T_RATE }
  local cols = { C.win, C.loss, C.ink, C.ink }
  for i = 1, 4 do
    local t = frame(main)
    t:SetSize(tw, 60)
    t:SetPoint("TOPLEFT", PAD + (i - 1) * (tw + 8), -154)
    t.lab = txt(t, 12, C.gold2, "CENTER", true)
    t.lab:SetPoint("TOP", 0, -10)
    t.lab:SetText(labels[i])
    t.num = txt(t, 22, cols[i], "CENTER")
    t.num:SetPoint("TOP", 0, -28)
    main.tiles[i] = t
  end
  main.note = txt(main, 11, C.ink3, "CENTER")
  main.note:SetPoint("TOPLEFT", PAD, -222)
  main.note:SetPoint("TOPRIGHT", -PAD, -222)

  -- battleground plates
  local h1 = txt(main, 17, C.gold, "LEFT", true)
  h1:SetPoint("TOPLEFT", PAD + 2, -244)
  h1:SetText(L.SEC_MAPS)
  main.maps = {}
  local top = MAPS_TOP
  for i = 1, MAP_ROWS do
    local p = frame(main)
    p:SetPoint("TOPLEFT", PAD, top - (i - 1) * (PLATE_H + PLATE_GAP))
    p:SetPoint("TOPRIGHT", -PAD, top - (i - 1) * (PLATE_H + PLATE_GAP))
    p:SetHeight(PLATE_H)
    p.name = txt(p, 16, C.gold, "LEFT", true)
    p.name:SetPoint("TOPLEFT", 14, -9)
    p.wl = txt(p, 16, C.ink, "RIGHT")
    p.wl:SetPoint("TOPRIGHT", -14, -9)
    p.sub = txt(p, 11, C.ink2)
    p.sub:SetPoint("BOTTOMLEFT", 14, 10)
    p.track = tex(p, C.line, "ARTWORK")
    p.track:SetPoint("BOTTOMRIGHT", -14, 12)
    p.track:SetSize(110, 4)
    p.fill = tex(p, C.gold2, "OVERLAY")
    p.fill:SetPoint("LEFT", p.track, "LEFT")
    p.fill:SetHeight(4)
    main.maps[i] = p
  end
  main.mapsEmpty = txt(main, 12, C.ink3, "CENTER")
  main.mapsEmpty:SetPoint("TOP", 0, top - 16)
  main.mapsEmpty:SetText(L.EMPTY_MAPS)

  -- recent battles: a small table
  local h2 = txt(main, 17, C.gold, "LEFT", true)
  h2:SetText(L.SEC_RECENT)
  local rc = frame(main, C.panel2)
  rc:SetHeight(RECENT_H)
  main.h2, main.rc = h2, rc
  local hd = { { L.COL_DATE, 14, "LEFT" }, { L.COL_MAP, 104, "LEFT" } }
  for _, d in ipairs(hd) do
    local t = txt(rc, 12, C.gold2, d[3], true)
    t:SetPoint("TOPLEFT", d[2], -10)
    t:SetText(d[1])
  end
  local hr = txt(rc, 12, C.gold2, "RIGHT", true)
  hr:SetPoint("TOPRIGHT", -14, -10)
  hr:SetText(L.COL_RES)
  local hl = tex(rc, hex("4a3920"), "ARTWORK")
  hl:SetPoint("TOPLEFT", 10, -30)
  hl:SetPoint("TOPRIGHT", -10, -30)
  hl:SetHeight(1)
  main.recent = {}
  for i = 1, RECENT_ROWS do
    local r = CreateFrame("Frame", nil, rc)
    r:SetPoint("TOPLEFT", 6, -32 - (i - 1) * 26)
    r:SetPoint("TOPRIGHT", -6, -32 - (i - 1) * 26)
    r:SetHeight(26)
    if i % 2 == 1 then tex(r, C.stripe, "BORDER"):SetAllPoints() end
    r.date = txt(r, 11, C.ink3)
    r.date:SetPoint("LEFT", 8, 0)
    r.map = txt(r, 12, hex("e9d7a8"))
    r.map:SetPoint("LEFT", 98, 0)
    r.res = txt(r, 12, C.win, "RIGHT")
    r.res:SetPoint("RIGHT", -8, 0)
    r.map:SetPoint("RIGHT", r.res, "LEFT", -8, 0)
    main.recent[i] = r
  end
  main.recentEmpty = txt(rc, 12, C.ink3, "CENTER")
  main.recentEmpty:SetPoint("CENTER", 0, -12)
  main.recentEmpty:SetText(L.EMPTY_RECENT)

  -- footer
  rule(main, 58, 16, true)
  main.chainDot = tex(main, C.win, "ARTWORK")
  main.chainDot:SetSize(8, 8)
  main.chainDot:SetPoint("BOTTOMLEFT", PAD + 2, 33)
  main.chain = txt(main, 12, C.ink2)
  main.chain:SetPoint("LEFT", main.chainDot, "RIGHT", 8, 0)
  main.chainSub = txt(main, 11, C.ink3)
  main.chainSub:SetPoint("BOTTOMLEFT", PAD + 18, 13)
  local ex = button(main, L.BTN_EXPORT, true, 112)
  ex:SetPoint("BOTTOMRIGHT", -PAD, 14)
  ex:SetScript("OnClick", function() ns.Export(false, true) end)
  local ck = button(main, L.BTN_CHECK, false, 100)
  ck:SetPoint("RIGHT", ex, "LEFT", -8, 0)
  ck:SetScript("OnClick", function()
    local ok, n = ns.CheckLog(ns.chr)
    DEFAULT_CHAT_FRAME:AddMessage("|cffffd24aBG Rating|r: " .. (ok and L.CHAIN_OK:format(n) or L.CHAIN_BAD:format(n)))
    ns.RefreshUI()
  end)
end

function ns.RefreshUI()
  if not main or not main:IsShown() then return end
  local c = ns.chr
  local horde = UnitFactionGroup("player") == "Horde"
  local name, realm = ns.charId:match("^(.-)%-(.+)$")
  main.name:SetText(name or ns.charId)
  main.name:SetTextColor(rgb(classColor()))
  main.who:SetText(code(horde and C.horde or C.ally) .. (horde and L.HORDE or L.ALLIANCE) .. "|r" .. (realm and (", " .. realm) or ""))

  local col, line, right = status()
  main.dot:SetColorTexture(rgb(col))
  main.status:SetText(line)
  main.statusR:SetText(right)
  main.statusR:SetTextColor(rgb(col))

  local s = stats(c)
  local total = s.w + s.l + s.left
  local vals = { s.w, s.l, s.left, total > 0 and (math.floor(s.w / total * 100 + 0.5) .. "%") or "—" }
  for i, t in ipairs(main.tiles) do t.num:SetText(vals[i]) end
  main.note:SetText(s.grp > 0 and L.NOTE_GRP:format(s.grp) or L.NOTE_SOLO)

  for i, p in ipairs(main.maps) do
    local m = s.order[i]
    if m then
      local d = s.maps[m]
      local n = d.w + d.l
      local rate = n > 0 and d.w / n or 0
      p.name:SetText(m)
      p.wl:SetText(code(C.win) .. d.w .. "|r" .. code(C.ink3) .. " – |r" .. code(C.loss) .. d.l .. "|r")
      p.sub:SetText(L.MAP_SUB:format(n, math.floor(rate * 100 + 0.5)))
      p.fill:SetWidth(math.max(1, 110 * rate))
      p:Show()
    else
      p:Hide()
    end
  end
  main.mapsEmpty:SetShown(#s.order == 0)

  -- the recent-battles table follows the plates that are actually shown
  local k = math.max(1, math.min(#s.order, MAP_ROWS))
  local rtop = MAPS_TOP - k * (PLATE_H + PLATE_GAP) - 8
  main.h2:ClearAllPoints()
  main.h2:SetPoint("TOPLEFT", PAD + 2, rtop)
  main.rc:ClearAllPoints()
  main.rc:SetPoint("TOPLEFT", PAD, rtop - 26)
  main.rc:SetPoint("TOPRIGHT", -PAD, rtop - 26)
  main:SetHeight(-rtop + 26 + RECENT_H + 14 + 64)

  local n = #c.recs
  for i, r in ipairs(main.recent) do
    local rec = c.recs[n - i + 1]
    if rec then
      local rc = C[RESC[rec.res] or "ink3"]
      r.date:SetText(date("%d.%m %H:%M", rec.enterAt or 0))
      r.map:SetText(rec.mapName or "?")
      r.res:SetText((L["BIG_" .. rec.res] or rec.res) .. (solo(rec) and "" or (code(C.ink3) .. ", " .. L.TAG_GROUP .. "|r")))
      r.res:SetTextColor(rgb(rc))
      r:Show()
    else
      r:Hide()
    end
  end
  main.recentEmpty:SetShown(n == 0)

  local ok, at = ns.CheckLog(c)
  main.chainDot:SetColorTexture(rgb(ok and C.win or C.loss))
  main.chain:SetText(ok and L.CHAIN_UI_OK or L.CHAIN_UI_BAD:format(at))
  main.chainSub:SetText(L.CHAIN_UI_PENDING:format(n - (c.exported or 0)))
end

function ns.ToggleMain(show)
  if not main then build() end
  if show or not main:IsShown() then
    main:Show()
    ns.RefreshUI()
  else
    main:Hide()
  end
end

------------------------------------------------------------------ toast

local toast, token = nil, 0
local TW = 460

local function buildToast()
  toast = CreateFrame("Button", "ForeverBGRatingToast", UIParent)
  toast.w = TW
  toast:SetSize(TW, 124)
  toast:SetPoint("TOP", 0, -120)
  toast:SetFrameStrata("DIALOG")
  local rings = { C.black, C.edge, C.edgeIn, C.bronze }
  for i, c in ipairs(rings) do
    local t = tex(toast, c, "BACKGROUND", i - 8)
    t:SetPoint("TOPLEFT", i - 1, -(i - 1))
    t:SetPoint("BOTTOMRIGHT", -(i - 1), i - 1)
  end
  local body = tex(toast, C.stone, "BACKGROUND", -3)
  body:SetPoint("TOPLEFT", 4, -4)
  body:SetPoint("BOTTOMRIGHT", -4, 4)
  toast.glow = tex(toast, C.win, "BACKGROUND", -2)
  toast.glow:SetPoint("TOPLEFT", 4, -4)
  toast.glow:SetPoint("TOPRIGHT", -4, -4)
  toast.glow:SetHeight(46)
  toast.big = txt(toast, 24, C.win, "LEFT", true)
  toast.big:SetPoint("TOPLEFT", 20, -14)
  toast.tag = txt(toast, 11, C.ink2, "RIGHT")
  toast.tag:SetPoint("TOPRIGHT", -18, -21)
  toast.l1 = txt(toast, 12, hex("e9d7a8"))
  toast.l1:SetPoint("TOPLEFT", 20, -50)
  toast.l1:SetPoint("RIGHT", -18, 0)
  -- stat columns: value over label
  local xs = { 20, 124, 210, 292, 380 }
  toast.cols = {}
  for i, x in ipairs(xs) do
    local v = txt(toast, 16, C.ink)
    v:SetPoint("TOPLEFT", x, -74)
    local l = txt(toast, 11, C.gold2, "LEFT", true)
    l:SetPoint("TOPLEFT", x, -96)
    toast.cols[i] = { v = v, l = l }
  end
  toast.note = txt(toast, 12, C.ink2)
  toast.note:SetPoint("TOPLEFT", 20, -74)
  toast.note:SetPoint("RIGHT", -18, 0)
  toast:SetScript("OnClick", function() toast:Hide(); ns.ToggleMain(true) end)
  toast:Hide()
end

-- cols: list of {value, label}; note: one line of text instead of columns
local function showToast(col, big, tag, l1, cols, note, secs)
  if not toast then buildToast() end
  toast.glow:SetColorTexture(col[1], col[2], col[3], 0.13)
  toast.big:SetText(big)
  toast.big:SetTextColor(rgb(col))
  toast.tag:SetText(tag or "")
  toast.l1:SetText(l1 or "")
  for i, c in ipairs(toast.cols) do
    local d = cols and cols[i]
    c.v:SetText(d and d[1] or "")
    c.l:SetText(d and d[2] or "")
  end
  toast.note:SetText(note or "")
  toast:SetHeight(cols and 124 or 104)
  toast:Show()
  token = token + 1
  local mine = token
  C_Timer.After(secs or 12, function() if token == mine then toast:Hide() end end)
end

function ns.OnRecorded(r)
  ns.RefreshUI()
  if main and main:IsShown() then return end   -- the open window already shows it
  local col = C[RESC[r.res] or "ink3"]
  local l1 = r.mapName or "?"
  if r.endAt and r.enterAt and r.endAt > r.enterAt then
    l1 = l1 .. ", " .. math.floor((r.endAt - r.enterAt) / 60 + 0.5) .. L.MIN
  end
  local me, cols, note = myRow(r), nil, nil
  if r.res == "left" then
    note = L.TOAST_LEFT
  elseif me then
    local heal = (me.heal or 0) > (me.dmg or 0)
    local key = heal and "heal" or "dmg"
    cols = {
      { short(me[key]), heal and L.C_HEAL or L.C_DMG },
      { L.C_PLACE:format(teamPlace(r, key)), L.C_TEAM },
      { me.kb or 0, L.C_KB }, { me.hk or 0, L.C_HK }, { me.d or 0, L.C_DEATHS },
    }
  else
    note = L.TOAST_NOSTATS
  end
  showToast(col, L["BIG_" .. r.res] or r.res, solo(r) and L.TAG_RATED or L.TAG_UNRATED, l1, cols, note)
end

function ns.OnGroupQueue(q)
  ns.RefreshUI()
  showToast(C.warn, L.BIG_GROUPQ, nil, L.GROUPQ_1:format(q.map or "?"), nil, L.GROUPQ_2, 10)
end

------------------------------------------------------------------ export window

local ex
function ns.ShowExport(text)
  if not ex then
    ex = window("ForeverBGRatingExport", 540, 390, "export")
    ex:SetFrameStrata("DIALOG")
    local t = txt(ex, 20, C.gold, "CENTER", true)
    t:SetPoint("TOP", 0, -18)
    t:SetText(L.EXPORT_TITLE)
    rule(ex, -50)
    local hint = txt(ex, 12, C.ink2, "CENTER")
    hint:SetPoint("TOPLEFT", PAD, -60)
    hint:SetPoint("TOPRIGHT", -PAD, -60)
    hint:SetText(L.EXPORT_HINT)
    local box = frame(ex, C.well)
    box:SetPoint("TOPLEFT", PAD, -84)
    box:SetPoint("BOTTOMRIGHT", -PAD, 60)
    local scroll = CreateFrame("ScrollFrame", nil, box, "UIPanelScrollFrameTemplate")
    scroll:SetPoint("TOPLEFT", 12, -12)
    scroll:SetPoint("BOTTOMRIGHT", -30, 12)
    local eb = CreateFrame("EditBox", nil, scroll)
    eb:SetMultiLine(true)
    eb:SetAutoFocus(false)
    eb:SetFont(FRIZ, 12, "")
    eb:SetTextColor(rgb(C.ink2))
    eb:SetWidth(540 - 2 * PAD - 44)
    eb:SetScript("OnEscapePressed", function() ex:Hide() end)
    scroll:SetScrollChild(eb)
    ex.box = eb
    local sel = button(ex, L.BTN_SELECT, true, 150)
    sel:SetPoint("BOTTOMRIGHT", -PAD, 16)
    sel:SetScript("OnClick", function() eb:SetFocus(); eb:HighlightText() end)
  end
  ex.box:SetText(text)
  ex:Show()
  ex.box:SetFocus()
  ex.box:HighlightText()
end

------------------------------------------------------------------ minimap button

local mm
local function placeMinimap()
  local a = math.rad(ns.db.ui.mmAngle or 200)
  local r = (Minimap:GetWidth() or 140) / 2 + 10
  mm:ClearAllPoints()
  mm:SetPoint("CENTER", Minimap, "CENTER", math.cos(a) * r, math.sin(a) * r)
end

function ns.InitMinimap()
  ns.db.ui = ns.db.ui or {}
  if mm or not Minimap then return end
  mm = CreateFrame("Button", "ForeverBGRatingMinimap", Minimap)
  mm:SetSize(31, 31)
  mm:SetFrameStrata("MEDIUM")
  mm:SetFrameLevel(8)
  mm:RegisterForClicks("LeftButtonUp", "RightButtonUp")
  mm:RegisterForDrag("LeftButton")
  local bg = mm:CreateTexture(nil, "BACKGROUND")
  bg:SetTexture("Interface\\Minimap\\UI-Minimap-Background")
  bg:SetSize(20, 20)
  bg:SetPoint("TOPLEFT", 7, -5)
  local icon = mm:CreateTexture(nil, "ARTWORK")
  icon:SetTexture("Interface\\Icons\\INV_BannerPVP_02")
  icon:SetSize(17, 17)
  icon:SetPoint("TOPLEFT", 7, -6)
  local border = mm:CreateTexture(nil, "OVERLAY")
  border:SetTexture("Interface\\Minimap\\MiniMap-TrackingBorder")
  border:SetSize(53, 53)
  border:SetPoint("TOPLEFT")
  mm:SetHighlightTexture("Interface\\Minimap\\UI-Minimap-ZoomButton-Highlight")

  mm:SetScript("OnClick", function(_, btn)
    if btn == "RightButton" then ns.Export(false, true) else ns.ToggleMain() end
  end)
  mm:SetScript("OnDragStart", function(self)
    self:SetScript("OnUpdate", function()
      local mx, my = Minimap:GetCenter()
      local px, py = GetCursorPosition()
      local s = Minimap:GetEffectiveScale()
      ns.db.ui.mmAngle = math.deg(math.atan2(py / s - my, px / s - mx))
      placeMinimap()
    end)
  end)
  mm:SetScript("OnDragStop", function(self) self:SetScript("OnUpdate", nil) end)
  mm:SetScript("OnEnter", function(self)
    GameTooltip:SetOwner(self, "ANCHOR_LEFT")
    GameTooltip:AddLine(L.UI_TITLE, C.gold[1], C.gold[2], C.gold[3])
    GameTooltip:AddLine(L.MM_LEFT, C.ink2[1], C.ink2[2], C.ink2[3])
    GameTooltip:AddLine(L.MM_RIGHT, C.ink2[1], C.ink2[2], C.ink2[3])
    GameTooltip:Show()
  end)
  mm:SetScript("OnLeave", function() GameTooltip:Hide() end)
  placeMinimap()
  mm:SetShown(not ns.db.ui.mmHidden)
end

function ns.ToggleMinimap()
  ns.db.ui.mmHidden = not ns.db.ui.mmHidden
  if mm then mm:SetShown(not ns.db.ui.mmHidden) end
end
