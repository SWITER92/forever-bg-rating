"""Reading a character's battleground counters from the Blizzard armory.

The armory's PvP page carries the character and its counters as JSON in
`var characterProfileInitialState = {...};`: for every battleground the number
of games, wins and losses. These counters are kept by the game itself, so they
cannot be faked by a player.

WoW Forever characters have a first name and a surname instead of a realm, and
the page address is .../armory/character/<name>-<surname>/pvp.
"""

import json
import re
import unicodedata
import urllib.error
import urllib.parse
import urllib.request

BASE = "https://worldofwarcraft.blizzard.com/en-gb/forever/{region}/armory/character/{slug}/pvp"
UA = "Mozilla/5.0 (Windows NT 10.0; Win64; x64) AppleWebKit/537.36 (KHTML, like Gecko) Chrome/131.0 Safari/537.36"
MARK = "var characterProfileInitialState = "

BG_RU = {
    "Warsong Gulch": "Ущелье Песни Войны",
    "Arathi Basin": "Низина Арати",
    "Alterac Valley": "Альтеракская долина",
    "Darkspear Islands": "Острова Черного Копья",
}
CLASS = {  # enum: (Russian name, class colour)
    "WARRIOR": ("Воин", "#C69B6D"), "PALADIN": ("Паладин", "#F48CBA"), "HUNTER": ("Охотник", "#AAD372"),
    "ROGUE": ("Разбойник", "#FFF468"), "PRIEST": ("Жрец", "#FFFFFF"), "SHAMAN": ("Шаман", "#0070DD"),
    "MAGE": ("Маг", "#3FC7EB"), "WARLOCK": ("Чернокнижник", "#8788EE"), "DRUID": ("Друид", "#FF7C0A"),
    "DEATHKNIGHT": ("Рыцарь смерти", "#C41E3A"), "MONK": ("Монах", "#00FF98"),
    "DEMONHUNTER": ("Охотник на демонов", "#A330C9"), "EVOKER": ("Пробудитель", "#33937F"),
}


class NotFound(Exception):
    pass


class Unavailable(Exception):
    pass


def slug_of(name, surname):
    s = f"{name}-{surname}".strip().lower()
    return unicodedata.normalize("NFC", s)


def parse_query(q):
    """'Switer Legolas', 'Switer-Legolas', an armory or Check PvP link -> (name, surname, region)."""
    q = (q or "").strip()
    region = "eu"
    m = re.search(r"armory/character/([^/?#]+)", q)
    if m:
        rm = re.search(r"/forever/(eu|us)/", q)
        region = rm.group(1) if rm else region
        part = urllib.parse.unquote(m.group(1))
        if "-" in part:
            n, s = part.split("-", 1)
            return n, s, region
    m = re.search(r"check-pvp\.fr/(eu|us)/([^/?#]+)/([^/?#]+)", q)
    if m:
        return urllib.parse.unquote(m.group(3)), urllib.parse.unquote(m.group(2)), m.group(1)
    parts = [p for p in re.split(r"[\s\-]+", q) if p]
    if len(parts) != 2:
        return None
    return parts[0], parts[1], region


def parse_page(html):
    i = html.find(MARK)
    if i < 0:
        raise NotFound()
    try:
        state, _ = json.JSONDecoder().raw_decode(html[i + len(MARK):])
    except ValueError:
        raise Unavailable("bad page")
    c = state.get("character") or {}
    if not c.get("name"):
        raise NotFound()
    pvp = state.get("pvp") or {}
    bgs = {}
    for b in pvp.get("battlegrounds") or []:
        name = b.get("name") or "?"
        bgs[name] = {"g": int(b.get("games") or 0), "w": int(b.get("winCount") or 0), "l": int(b.get("lossCount") or 0)}
    enum = ((c.get("class") or {}).get("enum") or "").upper()
    cls_ru, cc = CLASS.get(enum, ((c.get("class") or {}).get("name") or "", "#ECE3CF"))
    fac = ((c.get("faction") or {}).get("enum") or "").upper()
    upd = (c.get("lastUpdatedTimestamp") or {}).get("epoch")
    return {
        "name": c.get("name"), "surname": c.get("surname") or "",
        "slug": c.get("slug") or slug_of(c.get("name"), c.get("surname") or ""),
        "level": c.get("level"), "cls": cls_ru, "cc": cc,
        "faction": "H" if fac == "HORDE" else "A" if fac == "ALLIANCE" else "",
        "guild": (c.get("guild") or {}).get("name"),
        "race": (c.get("race") or {}).get("name"),
        "bgs": bgs,
        "hk": ((pvp.get("honorableKills") or {}).get("value")),
        "updated": int(upd / 1000) if upd else None,
    }


def fetch(name, surname, region="eu", timeout=15):
    slug = urllib.parse.quote(slug_of(name, surname))
    url = BASE.format(region=region, slug=slug)
    req = urllib.request.Request(url, headers={"User-Agent": UA, "Accept-Language": "en-GB,en;q=0.8"})
    try:
        with urllib.request.urlopen(req, timeout=timeout) as r:
            html = r.read().decode("utf-8", "replace")
    except urllib.error.HTTPError as e:
        # the armory answers 404 or 500 for a character it does not know
        if e.code in (404, 500):
            raise NotFound()
        raise Unavailable(f"http {e.code}")
    except (urllib.error.URLError, TimeoutError, OSError) as e:
        raise Unavailable(str(e))
    return parse_page(html)
