-- In-game windows in the style of the rating site (graphite cards, honour gold
-- accent, faction colours only for factions).
local _, ns = ...
local L = ns.L

local function hex(h, a)
  return { tonumber(h:sub(1, 2), 16) / 255, tonumber(h:sub(3, 4), 16) / 255, tonumber(h:sub(5, 6), 16) / 255, a or 1 }
end

-- Same tokens as the site's dark theme.
local C = {
  bg = hex("111214"), card = hex("1a1b1e"), raised = hex("24262a"),
  line = hex("2a2b2e"), line2 = hex("3b3c3f"),
  ink = hex("f2f2f0"), ink2 = hex("b7b7b6"), ink3 = hex("959594"),
  gold = hex("e3b85c"), ally = hex("729ef2"), horde = hex("f06e63"),
  ok = hex("76c194"), warn = hex("e19a5e"), bad = hex("f07c70"),
}
ns.C = C

local FONT = STANDARD_TEXT_FONT or "Fonts\\FRIZQT__.TTF"
local W, PAD = 460, 18
local RESC = { win = "ok", loss = "bad", left = "warn", draw = "ink3", unknown = "ink3" }

------------------------------------------------------------------ helpers

local function rgb(c) return c[1], c[2], c[3], c[4] or 1 end

local function code(c)
  return ("|cff%02x%02x%02x"):format(c[1] * 255 + 0.5, c[2] * 255 + 0.5, c[3] * 255 + 0.5)
end

local function tex(parent, c, layer)
  local t = parent:CreateTexture(nil, layer or "BACKGROUND")
  t:SetColorTexture(rgb(c))
  return t
end

local function txt(parent, size, c, justify)
  local f = parent:CreateFontString(nil, "OVERLAY")
  f:SetFont(FONT, size, "")
  f:SetTextColor(rgb(c))
  f:SetJustifyH(justify or "LEFT")
  f:SetWordWrap(false)
  return f
end

-- Flat card: 1px border, filled body.
local function card(parent, fill, border)
  local f = CreateFrame("Frame", nil, parent)
  tex(f, border or C.line):SetAllPoints()
  local body = tex(f, fill or C.card, "BORDER")
  body:SetPoint("TOPLEFT", 1, -1)
  body:SetPoint("BOTTOMRIGHT", -1, 1)
  f.body = body
  return f
end

local function button(parent, label, primary, w)
  local b = CreateFrame("Button", nil, parent)
  b:SetSize(w or 120, 32)
  tex(b, primary and C.gold or C.line2):SetAllPoints()
  local body = tex(b, primary and C.gold or C.raised, "BORDER")
  body:SetPoint("TOPLEFT", 1, -1)
  body:SetPoint("BOTTOMRIGHT", -1, 1)
  local hl = b:CreateTexture(nil, "HIGHLIGHT")
  hl:SetAllPoints()
  hl:SetColorTexture(1, 1, 1, 0.08)
  local t = txt(b, 13, primary and C.bg or C.ink, "CENTER")
  t:SetPoint("CENTER")
  t:SetText(label)
  b.label = t
  return b
end

local function closeButton(parent)
  local x = CreateFrame("Button", nil, parent)
  x:SetSize(32, 32)
  x:SetPoint("TOPRIGHT", -8, -8)
  local t = txt(x, 20, C.ink3, "CENTER")
  t:SetPoint("CENTER")
  t:SetText("×")
  x:SetScript("OnEnter", function() t:SetTextColor(rgb(C.ink)) end)
  x:SetScript("OnLeave", function() t:SetTextColor(rgb(C.ink3)) end)
  x:SetScript("OnClick", function() parent:Hide() end)
  return x
end

local function window(name, w, h, savedKey)
  local f = CreateFrame("Frame", name, UIParent)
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
  tex(f, C.line2):SetAllPoints()
  local body = tex(f, C.bg, "BORDER")
  body:SetPoint("TOPLEFT", 1, -1)
  body:SetPoint("BOTTOMRIGHT", -1, 1)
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
      return C.ok, L.ST_SOLO:format(map or "?"), L.ST_RATED
    end
  end
  return C.ink3, L.ST_IDLE, ""
end

------------------------------------------------------------------ main window

local main
local MAP_ROWS, RECENT_ROWS = 4, 6

local function build()
  main = window("ForeverBGRatingMain", W, 700, "main")
  main:Hide()   -- new frames start shown; the toggle below decides

  main.title = txt(main, 24, C.ink)
  main.title:SetPoint("TOPLEFT", PAD, -18)
  main.title:SetText(L.UI_TITLE)
  main.who = txt(main, 12, C.ink3)
  main.who:SetPoint("TOPLEFT", PAD, -50)

  -- status pill
  local st = card(main, C.raised, C.line)
  st:SetPoint("TOPLEFT", PAD, -74)
  st:SetPoint("TOPRIGHT", -PAD, -74)
  st:SetHeight(34)
  main.dot = tex(st, C.ok, "ARTWORK")
  main.dot:SetSize(8, 8)
  main.dot:SetPoint("LEFT", 12, 0)
  main.statusR = txt(st, 12, C.ok, "RIGHT")
  main.statusR:SetPoint("RIGHT", -12, 0)
  main.status = txt(st, 12, C.ink2)
  main.status:SetPoint("LEFT", 28, 0)
  main.status:SetPoint("RIGHT", main.statusR, "LEFT", -10, 0)

  -- figure cards with a coloured bar along the bottom, like the site
  main.tiles = {}
  local tw = (W - 2 * PAD - 3 * 8) / 4
  local labels = { L.T_WIN, L.T_LOSS, L.T_LEFT, L.T_RATE }
  local bars = { C.ok, C.bad, C.warn }
  for i = 1, 4 do
    local t = card(main)
    t:SetSize(tw, 66)
    t:SetPoint("TOPLEFT", PAD + (i - 1) * (tw + 8), -120)
    t.lab = txt(t, 11, C.ink3)
    t.lab:SetPoint("TOPLEFT", 10, -10)
    t.lab:SetText(labels[i])
    t.num = txt(t, 22, C.ink)
    t.num:SetPoint("TOPLEFT", 10, -28)
    if bars[i] then
      local b = tex(t, bars[i], "ARTWORK")
      b:SetPoint("BOTTOMLEFT", 1, 1)
      b:SetPoint("BOTTOMRIGHT", -1, 1)
      b:SetHeight(3)
    else
      local a = tex(t, C.ally, "ARTWORK")
      a:SetPoint("BOTTOMLEFT", 1, 1)
      a:SetPoint("BOTTOMRIGHT", t, "BOTTOM", 0, 1)
      a:SetHeight(3)
      local h = tex(t, C.horde, "ARTWORK")
      h:SetPoint("BOTTOMLEFT", t, "BOTTOM", 0, 1)
      h:SetPoint("BOTTOMRIGHT", -1, 1)
      h:SetHeight(3)
    end
    main.tiles[i] = t
  end
  main.note = txt(main, 11, C.ink3)
  main.note:SetPoint("TOPLEFT", PAD, -196)
  main.note:SetPoint("RIGHT", -PAD, 0)

  -- by battleground
  local h1 = txt(main, 14, C.ink)
  h1:SetPoint("TOPLEFT", PAD, -224)
  h1:SetText(L.SEC_MAPS)
  local mc = card(main)
  mc:SetPoint("TOPLEFT", PAD, -246)
  mc:SetPoint("TOPRIGHT", -PAD, -246)
  mc:SetHeight(MAP_ROWS * 34 + 12)
  main.maps = {}
  local inner = W - 2 * PAD - 28
  for i = 1, MAP_ROWS do
    local r = CreateFrame("Frame", nil, mc)
    r:SetPoint("TOPLEFT", 14, -8 - (i - 1) * 34)
    r:SetPoint("TOPRIGHT", -14, -8 - (i - 1) * 34)
    r:SetHeight(30)
    r.name = txt(r, 12, C.ink)
    r.name:SetPoint("TOPLEFT", 0, -3)
    r.val = txt(r, 12, C.ink2, "RIGHT")
    r.val:SetPoint("TOPRIGHT", 0, -3)
    r.track = tex(r, C.raised, "ARTWORK")
    r.track:SetPoint("BOTTOMLEFT", 0, 4)
    r.track:SetPoint("BOTTOMRIGHT", 0, 4)
    r.track:SetHeight(4)
    r.fill = tex(r, C.ok, "OVERLAY")
    r.fill:SetPoint("BOTTOMLEFT", 0, 4)
    r.fill:SetHeight(4)
    r.full = inner
    main.maps[i] = r
  end
  main.mapsEmpty = txt(mc, 12, C.ink3, "CENTER")
  main.mapsEmpty:SetPoint("CENTER")
  main.mapsEmpty:SetText(L.EMPTY_MAPS)

  -- recent battles
  local h2 = txt(main, 14, C.ink)
  h2:SetPoint("TOPLEFT", PAD, -408)
  h2:SetText(L.SEC_RECENT)
  local rc = card(main)
  rc:SetPoint("TOPLEFT", PAD, -430)
  rc:SetPoint("TOPRIGHT", -PAD, -430)
  rc:SetHeight(RECENT_ROWS * 32 + 2)
  main.recent = {}
  for i = 1, RECENT_ROWS do
    local r = CreateFrame("Frame", nil, rc)
    r:SetPoint("TOPLEFT", 1, -1 - (i - 1) * 32)
    r:SetPoint("TOPRIGHT", -1, -1 - (i - 1) * 32)
    r:SetHeight(32)
    r.bar = tex(r, C.ok, "ARTWORK")
    r.bar:SetPoint("TOPLEFT", 0, -6)
    r.bar:SetPoint("BOTTOMLEFT", 0, 6)
    r.bar:SetWidth(3)
    r.date = txt(r, 11, C.ink3)
    r.date:SetPoint("LEFT", 13, 0)
    r.map = txt(r, 12, C.ink)
    r.map:SetPoint("LEFT", 94, 0)
    r.tag = txt(r, 11, C.ink3, "RIGHT")
    r.tag:SetPoint("RIGHT", -12, 0)
    r.tag:SetWidth(52)
    r.res = txt(r, 12, C.ok, "RIGHT")
    r.res:SetPoint("RIGHT", r.tag, "LEFT", -8, 0)
    if i < RECENT_ROWS then
      local sep = tex(r, C.line, "ARTWORK")
      sep:SetPoint("BOTTOMLEFT", 12, 0)
      sep:SetPoint("BOTTOMRIGHT", -12, 0)
      sep:SetHeight(1)
    end
    main.recent[i] = r
  end
  main.recentEmpty = txt(rc, 12, C.ink3, "CENTER")
  main.recentEmpty:SetPoint("CENTER")
  main.recentEmpty:SetText(L.EMPTY_RECENT)

  -- footer
  local sep = tex(main, C.line, "ARTWORK")
  sep:SetPoint("BOTTOMLEFT", 1, 60)
  sep:SetPoint("BOTTOMRIGHT", -1, 60)
  sep:SetHeight(1)
  main.chainDot = tex(main, C.ok, "ARTWORK")
  main.chainDot:SetSize(8, 8)
  main.chainDot:SetPoint("BOTTOMLEFT", PAD, 37)
  main.chain = txt(main, 12, C.ink2)
  main.chain:SetPoint("LEFT", main.chainDot, "RIGHT", 8, 0)
  main.chainSub = txt(main, 11, C.ink3)
  main.chainSub:SetPoint("BOTTOMLEFT", PAD + 16, 14)
  local ex = button(main, L.BTN_EXPORT, true, 112)
  ex:SetPoint("BOTTOMRIGHT", -PAD, 14)
  ex:SetScript("OnClick", function() ns.Export(false, true) end)
  local ck = button(main, L.BTN_CHECK, false, 100)
  ck:SetPoint("RIGHT", ex, "LEFT", -8, 0)
  ck:SetScript("OnClick", function()
    local ok, n = ns.CheckLog(ns.chr)
    DEFAULT_CHAT_FRAME:AddMessage("|cffe3b85cBG Rating|r: " .. (ok and L.CHAIN_OK:format(n) or L.CHAIN_BAD:format(n)))
    ns.RefreshUI()
  end)
end

function ns.RefreshUI()
  if not main or not main:IsShown() then return end
  local c = ns.chr
  local horde = UnitFactionGroup("player") == "Horde"
  main.who:SetText(ns.charId .. ", " .. code(horde and C.horde or C.ally) .. (horde and L.HORDE or L.ALLIANCE) .. "|r")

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

  for i, r in ipairs(main.maps) do
    local m = s.order[i]
    if m then
      local d = s.maps[m]
      local n = d.w + d.l
      local rate = n > 0 and d.w / n or 0
      r.name:SetText(m)
      r.val:SetText(("%d-%d, %d%%"):format(d.w, d.l, math.floor(rate * 100 + 0.5)))
      r.fill:SetWidth(math.max(1, r.full * rate))
      r:Show()
    else
      r:Hide()
    end
  end
  main.mapsEmpty:SetShown(#s.order == 0)

  local n = #c.recs
  for i, r in ipairs(main.recent) do
    local rec = c.recs[n - i + 1]
    if rec then
      local rc = C[RESC[rec.res] or "ink3"]
      r.bar:SetColorTexture(rgb(rc))
      r.date:SetText(date("%d.%m %H:%M", rec.enterAt or 0))
      r.map:SetText(rec.mapName or "?")
      r.res:SetText(L["BIG_" .. rec.res] or rec.res)
      r.res:SetTextColor(rgb(rc))
      r.tag:SetText(solo(rec) and L.TAG_SOLO or L.TAG_GROUP)
      r:Show()
    else
      r:Hide()
    end
  end
  main.recentEmpty:SetShown(n == 0)

  local ok, at = ns.CheckLog(c)
  main.chainDot:SetColorTexture(rgb(ok and C.ok or C.bad))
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
  toast:SetSize(TW, 118)
  toast:SetPoint("TOP", 0, -120)
  toast:SetFrameStrata("DIALOG")
  tex(toast, C.line2):SetAllPoints()
  local body = tex(toast, C.card, "BORDER")
  body:SetPoint("TOPLEFT", 1, -1)
  body:SetPoint("BOTTOMRIGHT", -1, 1)
  toast.bar = tex(toast, C.ok, "ARTWORK")
  toast.bar:SetPoint("TOPLEFT", 1, -1)
  toast.bar:SetPoint("BOTTOMLEFT", 1, 1)
  toast.bar:SetWidth(4)
  toast.big = txt(toast, 22, C.ok)
  toast.big:SetPoint("TOPLEFT", 20, -14)
  toast.tag = txt(toast, 11, C.ink3, "RIGHT")
  toast.tag:SetPoint("TOPRIGHT", -16, -20)
  toast.l1 = txt(toast, 12, C.ink2)
  toast.l1:SetPoint("TOPLEFT", 20, -44)
  toast.l1:SetPoint("RIGHT", -16, 0)
  -- stat columns: value over label, like the site's figure cards
  local xs = { 20, 124, 210, 292, 380 }
  toast.cols = {}
  for i, x in ipairs(xs) do
    local v = txt(toast, 15, C.ink)
    v:SetPoint("TOPLEFT", x, -70)
    local l = txt(toast, 11, C.ink3)
    l:SetPoint("TOPLEFT", x, -92)
    toast.cols[i] = { v = v, l = l }
  end
  toast.note = txt(toast, 12, C.ink2)
  toast.note:SetPoint("TOPLEFT", 20, -68)
  toast.note:SetPoint("RIGHT", -16, 0)
  toast:SetScript("OnClick", function() toast:Hide(); ns.ToggleMain(true) end)
  toast:Hide()
end

-- cols: list of {value, label}; note: one line of text instead of columns
local function showToast(col, big, tag, l1, cols, note, secs)
  if not toast then buildToast() end
  toast.bar:SetColorTexture(rgb(col))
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
  toast:SetHeight(cols and 118 or 98)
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
    ex = window("ForeverBGRatingExport", 540, 380, "export")
    ex:SetFrameStrata("DIALOG")
    local t = txt(ex, 20, C.ink)
    t:SetPoint("TOPLEFT", PAD, -18)
    t:SetText(L.EXPORT_TITLE)
    local hint = txt(ex, 12, C.ink3)
    hint:SetPoint("TOPLEFT", PAD, -48)
    hint:SetPoint("RIGHT", -PAD, 0)
    hint:SetText(L.EXPORT_HINT)
    local box = card(ex)
    box:SetPoint("TOPLEFT", PAD, -72)
    box:SetPoint("BOTTOMRIGHT", -PAD, 62)
    local scroll = CreateFrame("ScrollFrame", nil, box, "UIPanelScrollFrameTemplate")
    scroll:SetPoint("TOPLEFT", 10, -10)
    scroll:SetPoint("BOTTOMRIGHT", -28, 10)
    local eb = CreateFrame("EditBox", nil, scroll)
    eb:SetMultiLine(true)
    eb:SetAutoFocus(false)
    eb:SetFont(FONT, 12, "")
    eb:SetTextColor(rgb(C.ink2))
    eb:SetWidth(540 - 2 * PAD - 40)
    eb:SetScript("OnEscapePressed", function() ex:Hide() end)
    scroll:SetScrollChild(eb)
    ex.box = eb
    local sel = button(ex, L.BTN_SELECT, true, 140)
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
