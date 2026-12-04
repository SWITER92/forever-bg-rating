-- Canonical one-line form of a battle record. The hash is taken over this
-- exact text, and the export sends this exact text, so the site never has to
-- re-encode anything to check it. Field order must never change within a
-- format version (v).
local _, ns = ...

local floor = math.floor

ns.FIELDS = {
  "v", "seq", "prev", "guid", "name", "realm", "fac", "lvl",
  "map", "mapName", "qAt", "qGrp", "qAsGrp", "party",
  "enterAt", "endAt", "dur", "winner", "team", "res",
  "hk0", "hk1", "score", "left", "partial",
}
ns.ROW = { "g", "n", "t", "kb", "hk", "d", "dmg", "heal", "hon", "cls" }

local function esc(c)
  return string.format("%%%02X", c:byte())
end

local function enc(v)
  local t = type(v)
  if v == nil then return "" end
  if t == "boolean" then return v and "1" or "0" end
  if t == "number" then return tostring(floor(v + 0.5)) end
  return (tostring(v):gsub("[%%|;,#~\r\n]", esc))
end
ns.Enc = enc

local function list(v)
  local t = {}
  for i, x in ipairs(v or {}) do t[i] = enc(x) end
  return table.concat(t, ",")
end

local function rows(v)
  local out = {}
  for i, row in ipairs(v or {}) do
    local c = {}
    for j, k in ipairs(ns.ROW) do c[j] = enc(row[k]) end
    out[i] = table.concat(c, ",")
  end
  return table.concat(out, ";")
end

function ns.Canon(r)
  local out = {}
  for i, k in ipairs(ns.FIELDS) do
    if k == "party" or k == "left" then
      out[i] = list(r[k])
    elseif k == "score" then
      out[i] = rows(r[k])
    else
      out[i] = enc(r[k])
    end
  end
  return table.concat(out, "|")
end
