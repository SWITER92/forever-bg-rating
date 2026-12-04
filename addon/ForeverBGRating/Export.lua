-- Builds the text the player pastes on the site:
--   FBR1~<install key>~<character id>
--   <canonical record with "~" for "|">#<hash>      (one line per battle)
local _, ns = ...
local L = ns.L

function ns.ExportText(c, from)
  local lines = { "FBR1|" .. ns.db.key .. "|" .. ns.Enc(ns.charId) }
  for i = from, #c.recs do
    local r = c.recs[i]
    lines[#lines + 1] = ns.Canon(r) .. "#" .. r.hash
  end
  -- The game's edit box treats "|" as a formatting escape (|c colour, |H link,
  -- |4 plural, |n newline...) and mangles the text on copy. Ship "~" instead;
  -- Enc escapes any real "~" in values, and the site turns "~" back into "|".
  return (table.concat(lines, "\n"):gsub("|", "~")), #lines - 1
end

-- all: whole log. fromWindow: the Export button; with nothing new it shows the
-- whole log instead of a chat message.
function ns.Export(all, fromWindow)
  local c = ns.chr
  if #c.recs == 0 then
    DEFAULT_CHAT_FRAME:AddMessage("|cffe3b85cBG Rating|r: " .. L.NOTHING_TO_EXPORT)
    return
  end
  local from = all and 1 or (c.exported or 0) + 1
  if from > #c.recs then
    if not fromWindow then
      DEFAULT_CHAT_FRAME:AddMessage("|cffe3b85cBG Rating|r: " .. L.NOTHING_TO_EXPORT)
      return
    end
    from = 1
  end
  local text = ns.ExportText(c, from)
  c.exported = #c.recs
  ns.ShowExport(text)
  ns.RefreshUI()
end
