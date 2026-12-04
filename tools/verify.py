"""Site-side check of a Forever BG Rating export.

Usage:  python verify.py export.txt [--prev <hash of last accepted record>]

The addon's checksum only proves the text was not edited by hand. It is not
cryptography: the addon code is public. The checks that actually decide whether
a battle counts live on the site: agreement with other players' uploads and
with Blizzard's official counters (wins per battleground, honorable kills).
This script does the per-file part: checksum, chain, and internal consistency.
"""
import json
import re
import sys

FIELDS = ["v", "seq", "prev", "guid", "name", "realm", "fac", "lvl",
          "map", "mapName", "qAt", "qGrp", "qAsGrp", "party",
          "enterAt", "endAt", "dur", "winner", "team", "res",
          "hk0", "hk1", "score", "left", "partial"]
ROW = ["g", "n", "t", "kb", "hk", "d", "dmg", "heal", "hon", "cls"]
INTS = {"v", "seq", "lvl", "map", "qAt", "enterAt", "endAt", "dur", "winner",
        "team", "hk0", "hk1", "t", "kb", "hk", "d", "dmg", "heal", "hon"}
BOOLS = {"qGrp", "qAsGrp", "partial"}
PEPPER = bytes([102, 98, 114, 58, 99, 97, 109, 101, 108, 111, 116, 58, 49])


def fnv(h, data):
    for b in data:
        h ^= b
        h = (h * 16777619) & 0xFFFFFFFF
    return h


def lua_hash(s):
    data = s.encode("utf-8")
    a = fnv(2166136261, PEPPER + data)
    b = fnv(1335831723, f"{a:08x}".encode() + data)
    return f"{a:08x}{b:08x}"


def dec(s):
    return re.sub(r"%([0-9A-F]{2})", lambda m: chr(int(m.group(1), 16)), s)


def val(k, s):
    if s == "":
        return None
    if k in BOOLS:
        return s == "1"
    if k in INTS:
        return int(s)
    return dec(s)


def parse(canon):
    parts = canon.split("|")
    if len(parts) != len(FIELDS):
        raise ValueError(f"expected {len(FIELDS)} fields, got {len(parts)}")
    r = {}
    for k, s in zip(FIELDS, parts):
        if k in ("party", "left"):
            r[k] = [dec(x) for x in s.split(",")] if s else []
        elif k == "score":
            rows = []
            for row in (s.split(";") if s else []):
                cells = row.split(",")
                rows.append({rk: val(rk, c) for rk, c in zip(ROW, cells)})
            r[k] = rows
        else:
            r[k] = val(k, s)
    return r


def check(text, prev_head=None):
    text = text.replace("\r", "").strip()
    if text.startswith("FBR1~"):          # addon 0.2.3+: "~" stands for "|"
        text = text.replace("~", "|")
    lines = [l for l in text.split("\n") if l.strip()]
    head = lines[0].split("|")
    if len(head) != 3 or head[0] != "FBR1":
        return {"ok": False, "error": "not a Forever BG Rating export"}
    key, char = head[1], dec(head[2])
    out = {"ok": True, "character": char, "installKey": key, "battles": [], "problems": [], "notes": []}
    prev, last = prev_head, None
    hk_gap = 0
    for i, line in enumerate(lines[1:], 1):
        canon, _, h = line.rpartition("#")
        try:
            r = parse(canon)
        except ValueError as e:
            out["problems"].append(f"line {i}: {e}")
            out["ok"] = False
            break
        n = r["seq"]
        if lua_hash(key + "|" + canon) != h:
            out["problems"].append(f"battle #{n}: checksum does not match, the text was edited")
            out["ok"] = False
            break
        if i == 1 and prev_head is None:
            prev = r["prev"]
        if r["prev"] != prev:
            out["problems"].append(f"battle #{n}: does not follow the previous record (a battle was removed or the log was rebuilt)")
            out["ok"] = False
            break
        if last and n != last["seq"] + 1:
            out["problems"].append(f"battle #{n}: numbering jumps from #{last['seq']}")
            out["ok"] = False
            break

        flags = []
        if r["endAt"] is not None and r["enterAt"] is not None and r["endAt"] < r["enterAt"]:
            flags.append("ends before it starts")
        if last and r["enterAt"] is not None and last["endAt"] is not None and r["enterAt"] < last["endAt"] - 60:
            flags.append("overlaps the previous battle")
        if r["dur"] is not None and r["endAt"] and r["enterAt"] and r["dur"] > r["endAt"] - r["enterAt"] + 180:
            flags.append("match duration longer than time spent inside")
        me = next((x for x in r["score"] if x["g"] == r["guid"]), None)
        if r["res"] in ("win", "loss") and me is None:
            flags.append("result without the player's own scoreboard row")
        if r["res"] == "win" and r["winner"] != r["team"]:
            flags.append("marked as win but winner is the other team")
        if r["hk0"] is not None and r["hk1"] is not None:
            if r["hk1"] < r["hk0"]:
                flags.append("lifetime honorable kills went down")
            elif me and me.get("hk") is not None and me["hk"] > r["hk1"] - r["hk0"] + 2:
                flags.append("more honorable kills in the scoreboard than the lifetime counter grew")
        if last and last["hk1"] is not None and r["hk0"] is not None:
            if r["hk0"] < last["hk1"]:
                flags.append("lifetime honorable kills went down between battles")
            else:
                hk_gap += r["hk0"] - last["hk1"]

        if r["qAt"] is None:
            queue = "unknown"
        elif r["qGrp"] or r["qAsGrp"]:
            queue = "group"
        else:
            queue = "solo"
        out["battles"].append({
            "seq": n, "map": r["map"], "mapName": r["mapName"], "res": r["res"], "queue": queue,
            "players": len(r["score"]), "leftEarly": len(r["left"]), "flags": flags,
        })
        prev, last = h, r

    out["head"] = prev
    out["hkOutsideBattles"] = hk_gap
    out["notes"].append(
        "hkOutsideBattles: honorable kills gained between recorded battles. The site compares "
        "this with the armory's world/battleground split: battleground kills that no uploaded "
        "battle explains mean battles are missing from the log.")
    return out


if __name__ == "__main__":
    args = sys.argv[1:]
    prev = None
    if "--prev" in args:
        i = args.index("--prev")
        prev = args[i + 1]
        del args[i:i + 2]
    text = open(args[0], encoding="utf-8").read()
    print(json.dumps(check(text, prev), ensure_ascii=False, indent=2))
