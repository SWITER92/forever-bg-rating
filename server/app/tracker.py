"""The rating, built from the Blizzard armory counters.

A player adds a character on the site. From that moment the site looks at the
character's armory page every so often; every new win or loss since the last
look changes the rating. Games played before the character was added count in
its profile but not in the rating.

Rating: everybody starts at 1500. Every game moves it like a game of Elo
against an opponent rated 1500: a win adds K*(1-E), a loss takes K*E, where E
is the chance to win at the current rating. The rating settles where the
expected result matches the real one, so it reflects how often a player wins
over many games. K is 40 for the first 10 games, then 24.
"""

import json
import threading
import time

from . import armory

START, K_NEW, K_OLD, CALIB = 1500.0, 40, 24, 10
EVERY = 30 * 60          # how often a character is looked at
EVERY_BROKEN = 6 * 3600  # after the armory stopped finding it
GAP = 4                  # seconds between two requests to the armory
REFRESH_COOLDOWN = 120   # a player may ask for a fresh look this often

SCHEMA = """
create table if not exists tracked (
  id          text primary key,          -- region/slug, e.g. eu/switer-legolas
  region      text not null,
  name        text not null, surname text not null,
  cls text, cc text, faction text, level integer, guild text, race text,
  added_at    integer not null,
  base        text not null,             -- counters when added, per battleground
  cur         text not null,             -- counters at the last look
  hk          integer,
  rating      real not null default 1500,
  games       integer not null default 0, -- games counted in the rating
  wins        integer not null default 0,
  losses      integer not null default 0,
  checked_at  integer, ok_at integer, blz_at integer,
  fails       integer not null default 0,
  want_at     integer not null default 0   -- asked for a fresh look
);
create table if not exists changes (
  id     integer primary key autoincrement,
  tid    text not null references tracked(id),
  at     integer not null,
  w      integer not null, l integer not null,
  d      real not null, r real not null,
  maps   text                               -- per battleground: new wins and losses
);
create index if not exists ch_tid on changes(tid, at);
create index if not exists ch_at on changes(at);
"""


def init(conn):
    conn.executescript(SCHEMA)


def expect(r):
    return 1.0 / (1.0 + 10 ** ((START - r) / 400.0))


def interleave(w, l):
    """Spread wins among losses (the armory does not say in which order they came)."""
    out, n = [], w + l
    for i in range(n):
        out.append(1 if round((i + 1) * w / n) > round(i * w / n) else 0)
    return out


def apply_games(rating, games, w, l):
    for s in interleave(w, l):
        k = K_NEW if games < CALIB else K_OLD
        rating += k * (s - expect(rating))
        games += 1
    return rating, games


def tid_of(region, name, surname):
    return f"{region}/{armory.slug_of(name, surname)}"


def add(conn, data, region):
    """Start tracking a character read from the armory. Returns its id."""
    tid = f"{region}/{data['slug']}"
    now = int(time.time())
    row = conn.execute("select id from tracked where id=?", (tid,)).fetchone()
    if row:
        update(conn, tid, data)
        return tid, False
    counters = json.dumps(data["bgs"], ensure_ascii=False)
    conn.execute(
        """insert into tracked(id,region,name,surname,cls,cc,faction,level,guild,race,added_at,base,cur,hk,
           rating,checked_at,ok_at,blz_at) values(?,?,?,?,?,?,?,?,?,?,?,?,?,?,?,?,?,?)""",
        (tid, region, data["name"], data["surname"], data["cls"], data["cc"], data["faction"], data["level"],
         data["guild"], data["race"], now, counters, counters, data["hk"], START, now, now, data["updated"]))
    return tid, True


def update(conn, tid, data):
    """Fold a fresh look at the armory into the rating."""
    now = int(time.time())
    t = conn.execute("select * from tracked where id=?", (tid,)).fetchone()
    if not t:
        return None
    cur = json.loads(t["cur"])
    base = json.loads(t["base"])
    w = l = 0
    maps = {}
    for name, c in data["bgs"].items():
        p = cur.get(name, {"g": 0, "w": 0, "l": 0})
        dw, dl = c["w"] - p["w"], c["l"] - p["l"]
        if dw < 0 or dl < 0:
            # counters went down (a reset on Blizzard's side): start this map over
            base[name] = c
            continue
        if dw or dl:
            maps[name] = [dw, dl]
            w += dw
            l += dl
    rating, games = t["rating"], t["games"]
    if w or l:
        before = rating
        rating, games = apply_games(rating, games, w, l)
        conn.execute("insert into changes(tid,at,w,l,d,r,maps) values(?,?,?,?,?,?,?)",
                     (tid, now, w, l, rating - before, rating, json.dumps(maps, ensure_ascii=False)))
    conn.execute(
        """update tracked set cur=?, base=?, rating=?, games=?, wins=wins+?, losses=losses+?, hk=?, level=?, guild=?,
           cls=?, cc=?, faction=?, checked_at=?, ok_at=?, blz_at=?, fails=0 where id=?""",
        (json.dumps(data["bgs"], ensure_ascii=False), json.dumps(base, ensure_ascii=False), rating, games, w, l,
         data["hk"], data["level"], data["guild"], data["cls"], data["cc"], data["faction"], now, now,
         data["updated"], tid))
    return {"w": w, "l": l}


def failed(conn, tid):
    conn.execute("update tracked set checked_at=?, fails=fails+1 where id=?", (int(time.time()), tid))


def due(conn, limit=1):
    now = int(time.time())
    return [r["id"] for r in conn.execute(
        """select id from tracked
           where want_at > coalesce(checked_at,0)
              or coalesce(checked_at,0) < ? - (case when fails >= 3 then ? else ? end)
           order by (want_at > coalesce(checked_at,0)) desc, coalesce(checked_at,0) limit ?""",
        (now, EVERY_BROKEN, EVERY, limit))]


def ask_refresh(conn, tid):
    t = conn.execute("select checked_at, want_at from tracked where id=?", (tid,)).fetchone()
    if not t:
        return "unknown"
    now = int(time.time())
    if now - (t["checked_at"] or 0) < REFRESH_COOLDOWN:
        return "fresh"
    conn.execute("update tracked set want_at=? where id=?", (now, tid))
    return "queued"


class Poller(threading.Thread):
    """Looks at one character every few seconds, oldest first."""

    def __init__(self, conn, lock, on_change):
        super().__init__(daemon=True)
        self.conn, self.lock, self.on_change = conn, lock, on_change

    def run(self):
        while True:
            try:
                ids = due(self.conn)
                if not ids:
                    time.sleep(10)
                    continue
                tid = ids[0]
                t = self.conn.execute("select region,name,surname from tracked where id=?", (tid,)).fetchone()
                try:
                    data = armory.fetch(t["name"], t["surname"], t["region"])
                except (armory.NotFound, armory.Unavailable):
                    with self.lock:
                        failed(self.conn, tid)
                else:
                    with self.lock:
                        ch = update(self.conn, tid, data)
                    if ch and (ch["w"] or ch["l"]):
                        self.on_change()
            except Exception as e:  # never let the loop die
                print("poller:", e, flush=True)
            time.sleep(GAP)


# ---------------------------------------------------------------- views

def _player(t, rank_of, d7):
    return {
        "g": t["id"], "n": f'{t["name"]} {t["surname"]}'.strip(), "name": t["name"], "surname": t["surname"],
        "cls": t["cls"], "cc": t["cc"], "f": t["faction"], "lvl": t["level"], "guild": t["guild"],
        "r": round(t["rating"]), "w": t["wins"], "l": t["losses"], "g_": t["games"],
        "d7": round(d7.get(t["id"], 0)), "rank": rank_of.get(t["id"]),
        "region": t["region"], "checked": t["checked_at"], "blz": t["blz_at"],
    }


def snapshot(conn):
    rows = conn.execute("select * from tracked").fetchall()
    week = int(time.time()) - 7 * 86400
    d7 = {r["tid"]: r["s"] for r in conn.execute("select tid, sum(d) s from changes where at>? group by tid", (week,))}
    ranked = sorted((t for t in rows if t["games"] >= CALIB), key=lambda t: -t["rating"])
    rank_of = {t["id"]: i + 1 for i, t in enumerate(ranked)}
    players = [_player(t, rank_of, d7) for t in rows]
    names = {t["id"]: t for t in rows}
    feed = []
    for c in conn.execute("select * from changes order by at desc, id desc limit 200"):
        t = names.get(c["tid"])
        if not t:
            continue
        feed.append({"t": c["at"], "g": t["id"], "n": f'{t["name"]} {t["surname"]}', "cc": t["cc"], "f": t["faction"],
                     "w": c["w"], "l": c["l"], "d": round(c["d"]), "r": round(c["r"]),
                     "maps": {armory.BG_RU.get(k, k): v for k, v in json.loads(c["maps"] or "{}").items()}})
    stats = {"tracked": len(rows), "ranked": len(ranked), "games": sum(t["games"] for t in rows),
             "top": round(ranked[0]["rating"]) if ranked else None}
    return {"players": players, "feed": feed, "stats": stats}


def profile(conn, tid):
    t = conn.execute("select * from tracked where id=?", (tid,)).fetchone()
    if not t:
        return None
    snap_rank = conn.execute("select id from tracked where games>=? order by rating desc", (CALIB,)).fetchall()
    rank_of = {r["id"]: i + 1 for i, r in enumerate(snap_rank)}
    week = int(time.time()) - 7 * 86400
    d7 = {r["tid"]: r["s"] for r in conn.execute("select tid, sum(d) s from changes where tid=? and at>? group by tid", (tid, week))}
    p = _player(t, rank_of, d7)
    cur, base = json.loads(t["cur"]), json.loads(t["base"])
    maps = []
    for name, c in sorted(cur.items(), key=lambda kv: -kv[1]["g"]):
        b = base.get(name, {"w": 0, "l": 0})
        maps.append({"name": armory.BG_RU.get(name, name), "g": c["g"], "w": c["w"], "l": c["l"],
                     "nw": c["w"] - b["w"], "nl": c["l"] - b["l"]})
    hist = []
    for c in conn.execute("select * from changes where tid=? order by at desc, id desc limit 300", (tid,)):
        hist.append({"t": c["at"], "w": c["w"], "l": c["l"], "d": round(c["d"]), "r": round(c["r"]),
                     "maps": {armory.BG_RU.get(k, k): v for k, v in json.loads(c["maps"] or "{}").items()}})
    return {**p, "added": t["added_at"], "hk": t["hk"], "race": t["race"], "maps": maps, "hist": hist,
            "fails": t["fails"]}
