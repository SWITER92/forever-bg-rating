"""Reads the addon's export: FBR1 header + one canonical line per battle.
Must stay in step with the addon's Codec.lua and Hash.lua."""
import re

FIELDS = ["v", "seq", "prev", "guid", "name", "realm", "fac", "lvl",
          "map", "mapName", "qAt", "qGrp", "qAsGrp", "party",
          "enterAt", "endAt", "dur", "winner", "team", "res",
          "hk0", "hk1", "score", "left", "partial"]
ROW = ["g", "n", "t", "kb", "hk", "d", "dmg", "heal", "hon", "cls"]
INTS = {"v", "seq", "lvl", "map", "qAt", "enterAt", "endAt", "dur", "winner",
        "team", "hk0", "hk1", "t", "kb", "hk", "d", "dmg", "heal", "hon"}
BOOLS = {"qGrp", "qAsGrp", "partial"}
RESULTS = {"win", "loss", "left", "draw", "unknown"}
PEPPER = bytes([102, 98, 114, 58, 99, 97, 109, 101, 108, 111, 116, 58, 49])


class ExportError(ValueError):
    pass


def _fnv(h, data):
    for b in data:
        h ^= b
        h = (h * 16777619) & 0xFFFFFFFF
    return h


def lua_hash(s: str) -> str:
    data = s.encode("utf-8")
    a = _fnv(2166136261, PEPPER + data)
    b = _fnv(1335831723, f"{a:08x}".encode() + data)
    return f"{a:08x}{b:08x}"


def dec(s):
    return re.sub(r"%([0-9A-F]{2})", lambda m: chr(int(m.group(1), 16)), s)


def _val(k, s):
    if s == "":
        return None
    if k in BOOLS:
        return s == "1"
    if k in INTS:
        try:
            return int(s)
        except ValueError:
            raise ExportError(f"field {k} is not a number: {s[:40]!r}")
    return dec(s)


def parse_record(canon: str) -> dict:
    parts = canon.split("|")
    if len(parts) != len(FIELDS):
        raise ExportError(f"wrong number of fields: {len(parts)} instead of {len(FIELDS)}")
    r = {}
    for k, s in zip(FIELDS, parts):
        if k in ("party", "left"):
            r[k] = [dec(x) for x in s.split(",")] if s else []
        elif k == "score":
            rows = []
            for row in (s.split(";") if s else []):
                cells = row.split(",")
                if len(cells) != len(ROW):
                    raise ExportError(f"bad scoreboard row ({len(cells)} cells): {row[:80]}")
                rows.append({rk: _val(rk, c) for rk, c in zip(ROW, cells)})
            r[k] = rows
        else:
            r[k] = _val(k, s)
    if r["seq"] is None or r["guid"] is None:
        raise ExportError("record without number or character")
    if r["res"] not in RESULTS:
        raise ExportError(f"unknown result: {r['res']!r}")
    return r


def parse_export(text: str):
    text = text.replace("\r", "").strip().lstrip("\ufeff")
    # addon 0.2.3+ ships "~" instead of "|" (the game's edit box eats "|")
    if text.startswith("FBR1~"):
        text = text.replace("~", "|")
    lines = [l.strip() for l in text.split("\n") if l.strip()]
    if not lines:
        raise ExportError("empty")
    head = lines[0].split("|")
    if len(head) != 3 or head[0] != "FBR1" or not re.fullmatch(r"[0-9a-f]{16}", head[1]):
        raise ExportError("not an export")
    out = []
    for line in lines[1:]:
        canon, sep, h = line.rpartition("#")
        if not sep or not re.fullmatch(r"[0-9a-f]{16}", h):
            raise ExportError("line without checksum")
        out.append((canon, h))
    return head[1], dec(head[2]), out
