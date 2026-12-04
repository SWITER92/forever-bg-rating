"""Rebuilds the whole ladder from stored uploads. Same rules as the prototype:
confirmation by other players, solo queue only, leavers lose, AFK winners get
nothing, uploads that disagree with the others earn strikes."""
import time
from collections import defaultdict

from .store import load_all

START, K_CAL, K, CAL_GAMES = 1500, 40, 24, 10
PATTERN_WINDOW, PATTERN_HITS = 4 * 3600, 3
# Repeats only flag a battle for review: with few people queueing at night the
# same solo players honestly meet again and again. Groups are excluded by the
# addon's own group mark. Set PATTERN_EXCLUDE=1 to exclude on repeats too.
import os
PATTERN_EXCLUDE = os.environ.get("PATTERN_EXCLUDE", "0") == "1"
STRIKES_TO_FREEZE = 3

CLASSES = {
    "WARRIOR": ("Воин", "#C69B6D"), "PALADIN": ("Паладин", "#F48CBA"), "HUNTER": ("Охотник", "#AAD372"),
    "ROGUE": ("Разбойник", "#FFF468"), "PRIEST": ("Жрец", "#FFFFFF"), "SHAMAN": ("Шаман", "#0070DD"),
    "MAGE": ("Маг", "#3FC7EB"), "WARLOCK": ("Чернокнижник", "#8788EE"), "DRUID": ("Друид", "#FF7C0A"),
}
FAC_TEAM = {"Horde": 0, "Alliance": 1}


def _side(team):
    return "A" if team == 1 else "H"


def build(conn, mode="beta", now=None):
    chars, recs, matches = load_all(conn)
    now = now or int(time.time())
    reg_by_guid = {c["guid"]: c for c in chars.values()}

    # everything we know about each character seen in any scoreboard
    info = {}
    for r in recs:
        for row in r["score"]:
            p = info.setdefault(row["g"], {"name": row["n"], "cls": row["cls"], "team": row["t"]})
            p["name"] = row["n"] or p["name"]
            p["cls"] = row["cls"] or p["cls"]
            if row["t"] is not None:
                p["team"] = row["t"]
    for c in chars.values():
        p = info.setdefault(c["guid"], {"name": c["name"], "cls": c["cls"], "team": FAC_TEAM.get(c["faction"])})
        p.update(name=c["name"], realm=c["realm"], char_id=c["char_id"])
        if c["cls"]:
            p["cls"] = c["cls"]
        if p.get("team") is None:
            p["team"] = FAC_TEAM.get(c["faction"])

    by_match = defaultdict(list)
    for r in recs:
        by_match[r["match_id"]].append(r)

    def mtime(mid):
        rs = by_match[mid]
        ends = [r["endAt"] for r in rs if r["endAt"] and r["res"] != "left"]
        return min(ends) if ends else max(r["endAt"] or r["enterAt"] or 0 for r in rs)

    rating = defaultdict(lambda: START)
    games, wins, losses = defaultdict(int), defaultdict(int), defaultdict(int)
    hist = defaultdict(list)
    strikes = defaultdict(int)
    pairs = defaultdict(list)
    feed = []
    st = defaultdict(int)

    for mid in sorted(by_match, key=mtime):
        rs = by_match[mid]
        m = matches.get(mid, {})
        t = mtime(mid)
        claims = [r for r in rs if r["res"] in ("win", "loss") and r["winner"] in (0, 1)]
        votes = defaultdict(int)
        for r in claims:
            votes[r["winner"]] += 1
        w = None
        if votes:
            top = max(votes.values())
            leaders = [k for k, v in votes.items() if v == top]
            w = leaders[0] if len(leaders) == 1 else None
        good = [r for r in claims if r["winner"] == w]
        bad = [r for r in claims if r["winner"] != w]
        for r in bad:
            strikes[r["char_id"]] += 1
        st["disp"] += len(bad)
        accounts = {r["install_key"] for r in good}
        sides = {r["team"] for r in good}
        leavers_only = not claims and any(r["res"] == "left" for r in rs)

        if claims and w is None:
            status = "disp"
        elif mode == "beta":
            status = "conf" if (accounts or leavers_only) else "one"
        elif len(accounts) >= 3 or (len(accounts) >= 2 and len(sides) == 2):
            status = "conf"
        else:
            status = "one" if len(accounts) < 2 and not leavers_only else "side"
            if leavers_only:
                status = "one"

        # roster: scoreboard rows, plus people who left
        roster = {}
        for r in rs:
            for row in r["score"]:
                roster.setdefault(row["g"], {"team": row["t"], "left": False, **{k: row.get(k) for k in ("kb", "hk", "d", "dmg", "heal")}})
        for r in rs:
            for g in r["left"]:
                if g not in roster:
                    roster[g] = {"team": info.get(g, {}).get("team"), "left": True}
            if r["res"] == "left":
                roster[r["guid"]] = {"team": FAC_TEAM.get(r["fac"], info.get(r["guid"], {}).get("team")), "left": True}
        roster = {g: e for g, e in roster.items() if e["team"] in (0, 1)}
        team_size = max([sum(1 for e in roster.values() if e["team"] == s) for s in (0, 1)] or [0])

        uploaders = {r["guid"] for r in rs}
        item = {"id": mid, "t": t, "map": m.get("map_name") or (rs[0]["mapName"]), "n": team_size,
                "w": _side(w) if w is not None else None, "st": status, "bad": len(bad),
                "cnt": {"A": sum(1 for r in rs if r["team"] == 1 or (r["team"] is None and r["fac"] == "Alliance")),
                        "H": sum(1 for r in rs if r["team"] == 0 or (r["team"] is None and r["fac"] == "Horde"))},
                "ch": []}

        if status != "conf":
            st["wait" if status != "disp" else "disp_matches"] += 1
            for g in roster:
                if g in reg_by_guid:
                    hist[g].append({"m": mid, "t": t, "map": item["map"], "st": "wait", "d": 0, "r": rating[g], "team": roster[g]["team"]})
            feed.append(item)
            continue
        st["conf"] += 1

        party = set()
        for r in rs:
            if r["qGrp"] or r["qAsGrp"]:
                party.add(r["guid"])
                party.update(r["party"])
        patt = set()
        for s in (0, 1):
            tm = sorted(g for g, e in roster.items() if e["team"] == s)
            for i in range(len(tm)):
                for j in range(i + 1, len(tm)):
                    a = pairs[(tm[i], tm[j])]
                    a.append(t)
                    while a and a[0] < t - PATTERN_WINDOW:
                        a.pop(0)
                    if len(a) >= PATTERN_HITS:
                        patt.update((tm[i], tm[j]))

        avg = {}
        for s in (0, 1):
            vals = [rating[g] for g, e in roster.items() if e["team"] == s]
            avg[s] = sum(vals) / len(vals) if vals else None

        changes = []
        for g, e in roster.items():
            own, opp = avg[e["team"]], avg[1 - e["team"]]
            E = 0.5 if own is None or opp is None else 1 / (1 + 10 ** ((opp - own) / 400))
            Kf = K_CAL if games[g] < CAL_GAMES else K
            won = w is not None and e["team"] == w and not e["left"]
            afk = (e.get("hk") or 0) == 0 and (e.get("dmg") or 0) + (e.get("heal") or 0) < 1000 and not e["left"]
            s, d = "ok", 0
            if g in party:
                s = "party"
            elif g in patt and PATTERN_EXCLUDE:
                s = "patt"
            elif afk and won:
                s = "afk"
            elif w is None and not e["left"]:
                s = "wait"
            else:
                d = round(Kf * ((1 if won else 0) - E))
                if e["left"]:
                    s = "left"
            changes.append((g, e, s, d, E, Kf, own, opp, won, g in patt and s != "patt"))
        for g, e, s, d, E, Kf, own, opp, won, review in changes:
            if s in ("ok", "left"):
                rating[g] += d
                games[g] += 1
                if won:
                    wins[g] += 1
                else:
                    losses[g] += 1
            if g in reg_by_guid:
                hist[g].append({"m": mid, "t": t, "map": item["map"], "st": s, "d": d, "r": rating[g], "team": e["team"],
                                "E": E, "K": Kf, "own": own, "opp": opp, "won": won, "review": review,
                                "hk": e.get("hk"), "de": e.get("d"), "dmg": e.get("dmg"), "heal": e.get("heal")})
                item["ch"].append({"g": g, "name": info.get(g, {}).get("name"), "side": _side(e["team"]), "s": s, "d": d})
                if review:
                    st["review"] += 1
                if s == "party":
                    st["party"] += 1
                elif s == "patt":
                    st["patt"] += 1
                elif s == "afk":
                    st["afk"] += 1
                elif s in ("ok", "left"):
                    st["rated"] += 1
                    if s == "left":
                        st["left"] += 1
                    if g not in uploaders:
                        st["other"] += 1
        feed.append(item)

    players = []
    for g, c in reg_by_guid.items():
        p = info.get(g, {})
        h = hist[g]
        old = next((x for x in reversed(h) if x["t"] <= now - 7 * 86400 and x["st"] != "wait"), None)
        frozen = strikes[c["char_id"]] >= STRIKES_TO_FREEZE
        cls = CLASSES.get(p.get("cls") or "", ("", "#9a9a9a"))
        players.append({"g": g, "id": c["char_id"], "n": c["name"], "realm": c["realm"], "f": _side(p.get("team")),
                        "cls": cls[0], "cc": cls[1], "r": rating[g], "g_": games[g], "w": wins[g], "l": losses[g],
                        "d7": rating[g] - (old["r"] if old else START), "frozen": frozen, "strikes": strikes[c["char_id"]]})
    ranked = sorted([p for p in players if p["g_"] >= CAL_GAMES and not p["frozen"]], key=lambda p: -p["r"])
    for i, p in enumerate(ranked):
        p["rank"] = i + 1

    stats = {k: st[k] for k in ("conf", "wait", "disp", "party", "patt", "review", "afk", "left", "rated", "other")}
    stats.update(ranked=len(ranked), registered=len(players), frozen=sum(p["frozen"] for p in players),
                 hidden=sum(1 for g in rating if games[g] > 0), not_conf=st["wait"] + st["disp_matches"],
                 matches=len(by_match))
    feed.reverse()
    return {"mode": mode, "stats": stats, "players": players, "feed": feed, "hist": hist, "info": info}


def profile(state, key):
    p = next((x for x in state["players"] if x["g"] == key or x["id"].lower() == key.lower()), None)
    if not p:
        return None
    h = state["hist"].get(p["g"], [])
    tot = [x for x in h if x["st"] != "wait"]
    n = len(tot) or 1
    avg = {k: round(sum((x.get(k) or 0) for x in tot) / n) for k in ("hk", "dmg", "heal")}
    return {**p, "hist": list(reversed(h)), "avg": avg}
