local ADDON, ns = ...
local L = ns.L

local FORMAT = 1        -- record format version (field "v")
local STALE = 600       -- seconds outside the battleground before a battle counts as left
local SCORE_TRIES = 15  -- one per second after the match ends

local db, chr           -- account data, this character's log
local queues            -- queue snapshots by battlefield index (kept in chr)

------------------------------------------------------------------ helpers

local function now() return GetServerTime() end

local function secret(v)
  return issecretvalue ~= nil and issecretvalue(v) or false
end

local function clean(v)
  if secret(v) then return nil end
  return v
end

local function say(s)
  DEFAULT_CHAT_FRAME:AddMessage("|cffe3b85cBG Rating|r: " .. s)
end

local function inPvP()
  local _, kind = IsInInstance()
  return kind == "pvp"
end

local function mapId()
  local name, _, _, _, _, _, _, id = GetInstanceInfo()
  return id, name
end

local function lifetimeHK()
  if not GetPVPLifetimeStats then return nil end
  local ok, hk = pcall(GetPVPLifetimeStats)
  if ok then return clean(hk) end
end

local function maxBF()
  return GetMaxBattlefieldID and GetMaxBattlefieldID() or 3
end

-- Who is in my own (home) group right now. Battleground raid members are not
-- part of the home group, so this is the group I queued with.
local function groupSnapshot()
  local home = LE_PARTY_CATEGORY_HOME
  if not IsInGroup(home) then return false, {} end
  local me = UnitGUID("player")
  local list, n = {}, GetNumGroupMembers(home) or 0
  local raid = IsInRaid(home)
  for i = 1, raid and n or n - 1 do
    local g = clean(UnitGUID((raid and "raid" or "party") .. i))
    if g and g ~= me then list[#list + 1] = g end
  end
  table.sort(list)
  return true, list
end

------------------------------------------------------------------ queue

local function onQueueStatus()
  for i = 1, maxBF() do
    local status, mapName, _, _, _, _, _, _, asGroup = GetBattlefieldStatus(i)
    if status == "queued" then
      local q = queues[i]
      if not q or q.map ~= mapName then
        local grp, party = groupSnapshot()
        queues[i] = {
          at = now(), map = mapName, grp = grp, party = party, hk = lifetimeHK(),
          asGrp = type(asGroup) == "boolean" and asGroup or nil,
        }
        if (grp or queues[i].asGrp) and ns.OnGroupQueue then ns.OnGroupQueue(queues[i]) end
      end
    elseif status == "none" or status == nil then
      queues[i] = nil
    end
  end
  if ns.RefreshUI then ns.RefreshUI() end
end
function ns.GetQueues() return queues end

local function activeQueue()
  for i = 1, maxBF() do
    local status, mapName = GetBattlefieldStatus(i)
    if status == "active" then return queues[i], mapName, i end
  end
end

------------------------------------------------------------------ scoreboard

local function myTeam(p)
  for _, r in ipairs(p.score or {}) do
    if r.g == p.guid and r.t ~= nil then return r.t end
  end
  if p.fac == "Horde" then return 0 elseif p.fac == "Alliance" then return 1 end
end

-- Reads the final scoreboard. Values are secret while the match is active,
-- so this only succeeds after the match has ended.
local function readScore(p)
  if SetBattlefieldScoreFaction then pcall(SetBattlefieldScoreFaction, nil) end
  local n = clean(GetNumBattlefieldScores and GetNumBattlefieldScores() or 0)
  if not n or n == 0 then return false end
  local out, mine, partial = {}, false, false
  for i = 1, n do
    local s = C_PvP.GetScoreInfo(i)
    if s then
      if secret(s.honorableKills) or secret(s.damageDone) then return false end
      local g, name = clean(s.guid), clean(s.name)
      if g or name then
        out[#out + 1] = {
          g = g or ("name:" .. name), n = name, t = clean(s.faction),
          kb = clean(s.killingBlows), hk = clean(s.honorableKills),
          d = clean(s.deaths), dmg = clean(s.damageDone), heal = clean(s.healingDone),
          hon = clean(s.honorGained), cls = clean(s.classToken),
        }
        if g == p.guid then mine = true end
      else
        partial = true
      end
    end
  end
  if not mine then return false end
  table.sort(out, function(a, b) return a.g < b.g end)
  p.score, p.partial = out, partial or nil
  return true
end

-- Names and GUIDs seen during the match (only those that are not secret).
-- Anyone seen but missing from the final scoreboard left early.
local function snapshotSeen(p)
  local n = clean(GetNumBattlefieldScores and GetNumBattlefieldScores() or 0)
  if not n then return end
  for i = 1, n do
    local s = C_PvP.GetScoreInfo(i)
    local g = s and clean(s.guid)
    if g then p.seen[g] = true end
  end
end

------------------------------------------------------------------ log

local RES_TEXT = {
  win = "RES_WIN", loss = "RES_LOSS", left = "RES_LEFT", draw = "RES_DRAW", unknown = "RES_UNKNOWN",
}

local function queueText(r)
  if r.qGrp == nil and r.qAsGrp == nil then return L.QUEUE_UNKNOWN end
  if r.qGrp or r.qAsGrp then return L.GROUP end
  return L.SOLO
end

local function finalize(p, forced)
  if p.done then return end
  p.done = true
  p.endAt = p.endAt or now()
  p.hk1 = lifetimeHK()

  local res = forced
  if not res then
    p.team = myTeam(p)
    if p.winner == nil and C_PvP.GetActiveMatchWinner then
      p.winner = clean(C_PvP.GetActiveMatchWinner())
    end
    if p.winner == nil or p.team == nil then res = "unknown"
    elseif p.winner == 255 then res = "draw"
    elseif p.winner == p.team then res = "win"
    else res = "loss" end
  end
  p.res = res

  local left = {}
  if p.score then
    local final = {}
    for _, r in ipairs(p.score) do final[r.g] = true end
    for g in pairs(p.seen or {}) do
      if not final[g] then left[#left + 1] = g end
    end
    table.sort(left)
  end

  local rec = {}
  for _, k in ipairs(ns.FIELDS) do rec[k] = p[k] end
  rec.left = left
  rec.v = FORMAT
  rec.seq = chr.seq + 1
  rec.prev = chr.head
  rec.hash = ns.Hash(db.key .. "|" .. ns.Canon(rec))

  chr.recs[#chr.recs + 1] = rec
  chr.seq, chr.head, chr.pending = rec.seq, rec.hash, nil
  say(L.RECORDED:format(rec.mapName or "?", L[RES_TEXT[res]], queueText(rec), rec.seq))
  if ns.OnRecorded then ns.OnRecorded(rec) end
end
ns.Finalize = finalize

local function beginMatch()
  local id, instName = mapId()
  local q, bfName = activeQueue()
  local p = chr.pending
  if p then
    local newQueue = q and q.at and p.enterAt and q.at > p.enterAt
    local fresh = not p.leftAt or now() - p.leftAt < STALE
    if p.map == id and fresh and not newQueue and not p.endAt then
      p.leftAt = nil            -- reconnect or /reload inside the same battle
      return
    end
    finalize(p, p.endAt and nil or "left")
  end
  for i, v in pairs(queues) do if v == q then queues[i] = nil end end
  local name, realm = UnitFullName("player")
  chr.pending = {
    guid = UnitGUID("player"), name = name, realm = realm or GetNormalizedRealmName(),
    fac = UnitFactionGroup("player"), lvl = UnitLevel("player"),
    map = id, mapName = bfName or instName,
    qAt = q and q.at, qGrp = q and q.grp, qAsGrp = q and q.asGrp, party = q and q.party or {},
    enterAt = now(), lastSeen = now(), hk0 = lifetimeHK() or (q and q.hk), seen = {},
  }
end

local function checkStale()
  local p = chr and chr.pending
  if p and p.leftAt and not inPvP() and now() - p.leftAt >= STALE then
    finalize(p, "left")
  end
end
ns.CheckStale = checkStale

local function leftInstance()
  local p = chr.pending
  if not p then return end
  if p.endAt then return finalize(p) end   -- match ended, scoreboard may be gone
  p.leftAt = p.leftAt or p.lastSeen or now()
  C_Timer.After(STALE + 5, checkStale)
  checkStale()
end

local tries = 0
local function tryScore()
  local p = chr.pending
  if not p or p.done then return end
  if p.winner == nil and C_PvP.GetActiveMatchWinner then
    p.winner = clean(C_PvP.GetActiveMatchWinner())   -- the event value may have been secret
  end
  if (readScore(p) and p.winner ~= nil) or tries >= SCORE_TRIES then return finalize(p) end
  tries = tries + 1
  if RequestBattlefieldScoreData then RequestBattlefieldScoreData() end
  C_Timer.After(1, tryScore)
end

local function matchComplete(winner, duration)
  local p = chr.pending
  if not p or p.endAt then return end
  p.winner, p.dur, p.endAt = clean(winner), clean(duration), now()
  tries = 0
  if RequestBattlefieldScoreData then RequestBattlefieldScoreData() end
  C_Timer.After(1, tryScore)
end

------------------------------------------------------------------ checks

function ns.CheckLog(c)
  local prev = nil
  for i, r in ipairs(c.recs) do
    if r.seq ~= i or r.prev ~= prev or ns.Hash(db.key .. "|" .. ns.Canon(r)) ~= r.hash then
      return false, i
    end
    prev = r.hash
  end
  return true, #c.recs
end

------------------------------------------------------------------ events

local f = CreateFrame("Frame")
local function on(event, ...)
  if event == "ADDON_LOADED" then
    if ... ~= ADDON then return end
    ForeverBGRatingDB = ForeverBGRatingDB or {}
    db = ForeverBGRatingDB
    db.key = db.key or ns.NewKey()
    db.chars = db.chars or {}
    ns.db = db
  elseif event == "PLAYER_LOGIN" then
    local name, realm = UnitFullName("player")
    local id = name .. "-" .. (realm or GetNormalizedRealmName() or "")
    db.chars[id] = db.chars[id] or { seq = 0, recs = {}, exported = 0 }
    chr = db.chars[id]
    chr.queues = chr.queues or {}
    queues = chr.queues
    ns.chr, ns.charId = chr, id
    if ns.InitMinimap then ns.InitMinimap() end
    C_Timer.NewTicker(30, function()
      local p = chr.pending
      if p and inPvP() and not p.endAt then
        p.lastSeen = now()
        snapshotSeen(p)
      end
    end)
  elseif not chr then
    return
  elseif event == "UPDATE_BATTLEFIELD_STATUS" then
    onQueueStatus()
  elseif event == "PLAYER_ENTERING_WORLD" then
    onQueueStatus()
    if inPvP() then beginMatch() else leftInstance() end
    if ns.RefreshUI then ns.RefreshUI() end
  elseif event == "PVP_MATCH_COMPLETE" then
    matchComplete(...)
  elseif event == "PLAYER_LOGOUT" then
    local p = chr.pending
    if p and inPvP() then p.lastSeen = now() end
    -- ready-made export for the desktop uploader (the game writes this file on logout and /reload)
    db.exports = db.exports or {}
    if #chr.recs > 0 then db.exports[ns.charId] = ns.ExportText(chr, 1) end
  end
end
f:SetScript("OnEvent", function(_, event, ...) on(event, ...) end)
for _, e in ipairs({ "ADDON_LOADED", "PLAYER_LOGIN", "UPDATE_BATTLEFIELD_STATUS",
  "PLAYER_ENTERING_WORLD", "PVP_MATCH_COMPLETE", "PLAYER_LOGOUT" }) do
  f:RegisterEvent(e)
end
ns.OnEvent = on

------------------------------------------------------------------ slash

local function summary()
  local w, l, lf = 0, 0, 0
  for _, r in ipairs(chr.recs) do
    if r.res == "win" then w = w + 1 elseif r.res == "loss" then l = l + 1 elseif r.res == "left" then lf = lf + 1 end
  end
  say(L.SUMMARY:format(ns.charId, w, l, lf, #chr.recs - (chr.exported or 0)))
  if chr.pending and not chr.pending.done then say(L.IN_PROGRESS:format(chr.pending.mapName or "?")) end
end

local function last()
  for i = #chr.recs, math.max(1, #chr.recs - 4), -1 do
    local r = chr.recs[i]
    say(("#%d %s %s, %s"):format(r.seq, date("%d.%m %H:%M", r.enterAt), r.mapName or "?", L[RES_TEXT[r.res]]))
  end
end

SLASH_FOREVERBGRATING1 = "/bgr"
SlashCmdList.FOREVERBGRATING = function(msg)
  if not chr then return end
  msg = (msg or ""):lower()
  if msg == "" then ns.ToggleMain()
  elseif msg == "summary" then summary()
  elseif msg == "minimap" then ns.ToggleMinimap()
  elseif msg == "last" then last()
  elseif msg == "check" then
    local ok, n = ns.CheckLog(chr)
    say(ok and L.CHAIN_OK:format(n) or L.CHAIN_BAD:format(n))
  elseif msg == "export" or msg == "export all" then
    ns.Export(msg == "export all")
  else say(L.HELP) end
end
