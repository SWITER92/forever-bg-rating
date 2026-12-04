-- Checksum for the battle log.
-- This is a tamper-evidence speed bump, not cryptography: the code is public,
-- so anyone determined can recompute it. Real verification happens on the site
-- (other players' uploads and Blizzard's official counters).
local _, ns = ...

local bxor = bit.bxor
local TWO32 = 4294967296
local HEX = "0123456789abcdef"

-- FNV-1a, 32 bit. h * 16777619 is split as h*403 + (h mod 256)*2^24
-- so every intermediate stays exact in a Lua double.
local function fnv(h, s)
  for i = 1, #s do
    h = bxor(h, s:byte(i))
    if h < 0 then h = h + TWO32 end
    h = (h * 403 + (h % 256) * 16777216) % TWO32
  end
  return h
end

local function hex8(n)
  local t = {}
  for i = 8, 1, -1 do
    local d = n % 16
    t[i] = HEX:sub(d + 1, d + 1)
    n = (n - d) / 16
  end
  return table.concat(t)
end

local PEPPER = string.char(102, 98, 114, 58, 99, 97, 109, 101, 108, 111, 116, 58, 49)

function ns.Hash(s)
  local a = fnv(2166136261, PEPPER .. s)
  local b = fnv(1335831723, hex8(a) .. s)
  return hex8(a) .. hex8(b)
end

-- Install key: random digits mixed with clocks, so two installs never share one
-- even if the random generator happens to start the same way.
function ns.NewKey()
  local t = {}
  for i = 1, 16 do
    local d = math.random(0, 15)
    t[i] = HEX:sub(d + 1, d + 1)
  end
  local salt = table.concat({
    tostring(GetServerTime and GetServerTime() or 0),
    tostring(GetTime and GetTime() or 0),
    tostring(debugprofilestop and debugprofilestop() or 0),
    tostring({}),
  }, ":")
  return ns.Hash(table.concat(t) .. salt)
end
