"""Accepting an export: checksum, chain continuity, binding to the install key,
and placing each new battle into a match together with other players' uploads."""
import json

from .codec import ExportError, lua_hash, parse_export, parse_record
from .store import now

MAX_LINES = 3000
MATCH_WINDOW = 300          # seconds between two players' "match ended" times
LEFT_WINDOW = 3600          # a leaver's record may join a match that ends up to an hour later


def _flags(r, prev):
    f = []
    if r["endAt"] is not None and r["enterAt"] is not None and r["endAt"] < r["enterAt"]:
        f.append("ends_before_start")
    if prev and r["enterAt"] is not None and prev.get("endAt") is not None and r["enterAt"] < prev["endAt"] - 60:
        f.append("overlaps_previous")
    me = next((x for x in r["score"] if x["g"] == r["guid"]), None)
    if r["res"] in ("win", "loss") and me is None:
        f.append("no_own_row")
    if r["res"] == "win" and r["winner"] != r["team"]:
        f.append("win_but_other_winner")
    if r["hk0"] is not None and r["hk1"] is not None:
        if r["hk1"] < r["hk0"]:
            f.append("hk_went_down")
        elif me and me.get("hk") is not None and me["hk"] > r["hk1"] - r["hk0"] + 2:
            f.append("hk_more_than_counter")
    return f


def _keys(r):
    return {x["g"] for x in r["score"]}


def _find_match(conn, r):
    """Same battleground, close end times and mostly the same players."""
    mine = _keys(r) | {r["guid"]}
    if r["res"] == "left" or r["endAt"] is None:
        lo, hi = (r["enterAt"] or 0) - 600, (r["enterAt"] or 0) + LEFT_WINDOW
        rows = conn.execute("select id from matches where map=? and end_at between ? and ?", (r["map"], lo, hi)).fetchall()
        for m in rows:
            for o in conn.execute("select data from records where match_id=?", (m["id"],)):
                od = json.loads(o["data"])
                if r["guid"] in _keys(od) or r["guid"] in od["left"]:
                    return m["id"]
        return None
    rows = conn.execute("select id from matches where map=? and abs(end_at-?)<=?",
                        (r["map"], r["endAt"], MATCH_WINDOW)).fetchall()
    best, best_overlap = None, 0.0
    for m in rows:
        theirs = set()
        for o in conn.execute("select data from records where match_id=?", (m["id"],)):
            od = json.loads(o["data"])
            theirs |= _keys(od) | {od["guid"]}
        if not theirs:
            continue
        overlap = len(mine & theirs) / max(1, min(len(mine), len(theirs)))
        if overlap > best_overlap:
            best, best_overlap = m["id"], overlap
    return best if best_overlap >= 0.5 else None


def _adopt_leavers(conn, mid, r):
    """A leaver may have uploaded before anyone else, so his record sits in a
    match of its own. Move it into this match if he is on this scoreboard."""
    mine = _keys(r) | set(r["left"])
    lo, hi = (r["enterAt"] or r["endAt"]) - LEFT_WINDOW, r["endAt"]
    for m in conn.execute("select id from matches where map=? and id!=? and end_at between ? and ?",
                          (r["map"], mid, lo, hi)).fetchall():
        rows = conn.execute("select id, data from records where match_id=?", (m["id"],)).fetchall()
        if rows and all(json.loads(x["data"])["res"] == "left" and json.loads(x["data"])["guid"] in mine for x in rows):
            conn.execute("update records set match_id=? where match_id=?", (mid, m["id"]))
            conn.execute("delete from matches where id=?", (m["id"],))


def _place(conn, r):
    mid = _find_match(conn, r)
    end = r["endAt"] or r["enterAt"] or 0
    if mid is None:
        cur = conn.execute("insert into matches(map, map_name, start_at, end_at) values(?,?,?,?)",
                           (r["map"], r["mapName"], r["enterAt"], end))
        mid = cur.lastrowid
        if r["res"] != "left" and r["endAt"]:
            _adopt_leavers(conn, mid, r)
        return mid
    if r["res"] != "left" and r["endAt"]:
        _adopt_leavers(conn, mid, r)
    if r["res"] != "left" and r["endAt"]:
        conn.execute("update matches set end_at=?, start_at=min(coalesce(start_at,?),?) where id=? and "
                     "(select count(*) from records where match_id=? and res!='left')=0",
                     (r["endAt"], r["enterAt"], r["enterAt"], mid, mid))
    return mid


def accept(conn, text: str) -> dict:
    """Returns {ok, code, character, accepted, known, battles, flags}. Never raises on bad input."""
    try:
        key, char_id, lines = parse_export(text)
    except ExportError:
        return {"ok": False, "code": "not_export"}
    if not lines:
        return {"ok": False, "code": "empty", "character": char_id}
    if len(lines) > MAX_LINES:
        return {"ok": False, "code": "too_big", "character": char_id}

    parsed = []
    for i, (canon, h) in enumerate(lines, 1):
        try:
            r = parse_record(canon)
        except ExportError as e:
            return {"ok": False, "code": "bad_line", "character": char_id, "line": i, "detail": str(e)}
        if lua_hash(key + "|" + canon) != h:
            return {"ok": False, "code": "edited", "character": char_id, "seq": r["seq"]}
        parsed.append((canon, h, r))

    guid = parsed[0][2]["guid"]
    if any(r["guid"] != guid for _, _, r in parsed):
        return {"ok": False, "code": "mixed_characters", "character": char_id}
    name = parsed[0][2]["name"] or ""
    if not char_id.startswith(name + "-"):
        return {"ok": False, "code": "mixed_characters", "character": char_id}

    conn.execute("begin immediate")
    try:
        ch = conn.execute("select * from characters where char_id=?", (char_id,)).fetchone()
        if ch is None:
            if parsed[0][2]["seq"] != 1 or parsed[0][2]["prev"] is not None:
                conn.execute("rollback")
                return {"ok": False, "code": "need_full_log", "character": char_id}
            head_seq, head_hash = 0, None
        else:
            if ch["install_key"] != key:
                conn.execute("rollback")
                return {"ok": False, "code": "other_install", "character": char_id}
            if ch["guid"] != guid:
                conn.execute("rollback")
                return {"ok": False, "code": "mixed_characters", "character": char_id}
            head_seq, head_hash = ch["head_seq"], ch["head_hash"]

        known, new = 0, []
        expect_prev = None
        for i, (canon, h, r) in enumerate(parsed):
            if i > 0 and (r["seq"] != parsed[i - 1][2]["seq"] + 1 or r["prev"] != parsed[i - 1][1]):
                conn.execute("rollback")
                return {"ok": False, "code": "broken_chain", "character": char_id, "seq": r["seq"]}
            if r["seq"] <= head_seq:
                old = conn.execute("select hash from records where char_id=? and seq=?", (char_id, r["seq"])).fetchone()
                if not old or old["hash"] != h:
                    conn.execute("rollback")
                    return {"ok": False, "code": "rewritten", "character": char_id, "seq": r["seq"]}
                known += 1
                continue
            if r["seq"] == head_seq + 1 and r["prev"] != head_hash:
                conn.execute("rollback")
                return {"ok": False, "code": "rewritten" if head_seq else "broken_chain", "character": char_id, "seq": r["seq"]}
            if r["seq"] > head_seq + 1 and not new:
                conn.execute("rollback")
                return {"ok": False, "code": "gap", "character": char_id, "seq": head_seq + 1}
            new.append((canon, h, r))

        t = now()
        last = None
        if head_seq:
            row = conn.execute("select data from records where char_id=? and seq=?", (char_id, head_seq)).fetchone()
            last = json.loads(row["data"]) if row else None
        me_row = None
        if ch is None:
            first = parsed[0][2]
            conn.execute("insert into characters(char_id, guid, install_key, head_seq, head_hash, name, realm, faction, created_at, updated_at) "
                         "values(?,?,?,?,?,?,?,?,?,?)",
                         (char_id, guid, key, 0, None, first["name"], first["realm"], first["fac"], t, t))
        battles, all_flags = [], []
        for canon, h, r in new:
            fl = _flags(r, last)
            mid = _place(conn, r)
            conn.execute("insert into records(char_id, seq, hash, canon, match_id, map, enter_at, end_at, res, winner, team, data, flags, received_at) "
                         "values(?,?,?,?,?,?,?,?,?,?,?,?,?,?)",
                         (char_id, r["seq"], h, canon, mid, r["map"], r["enterAt"], r["endAt"], r["res"], r["winner"], r["team"],
                          json.dumps(r, ensure_ascii=False), json.dumps(fl), t))
            mine = next((x for x in r["score"] if x["g"] == guid), None)
            if mine and mine.get("cls"):
                me_row = mine
            battles.append({"seq": r["seq"], "map": r["mapName"], "res": r["res"],
                            "solo": not (r["qGrp"] or r["qAsGrp"]), "at": r["enterAt"], "flags": fl})
            all_flags += fl
            last = r
        if new:
            nr = new[-1][2]
            conn.execute("update characters set head_seq=?, head_hash=?, faction=?, updated_at=?, cls=coalesce(?, cls) where char_id=?",
                         (nr["seq"], new[-1][1], nr["fac"], t, me_row and me_row["cls"], char_id))
        conn.execute("commit")
    except Exception:
        conn.execute("rollback")
        raise
    return {"ok": True, "code": "ok", "character": char_id, "accepted": len(new), "known": known,
            "battles": battles, "flags": sorted(set(all_flags))}
