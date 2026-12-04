import json
import os
import sqlite3
import time

SCHEMA = """
create table if not exists characters (
  char_id     text primary key,          -- Name-Realm as the addon writes it
  guid        text not null,
  install_key text not null,             -- bound on first upload (until Battle.net login)
  head_seq    integer not null default 0,
  head_hash   text,
  name        text, realm text, faction text, cls text,
  created_at  integer, updated_at integer
);
create table if not exists matches (
  id       integer primary key autoincrement,
  map      integer, map_name text,
  start_at integer, end_at integer
);
create table if not exists records (
  id          integer primary key autoincrement,
  char_id     text not null references characters(char_id),
  seq         integer not null,
  hash        text not null,
  canon       text not null,
  match_id    integer references matches(id),
  map         integer, enter_at integer, end_at integer,
  res         text, winner integer, team integer,
  data        text not null,              -- parsed record as JSON
  flags       text,
  received_at integer,
  unique(char_id, seq)
);
create index if not exists rec_match on records(match_id);
create index if not exists match_time on matches(map, end_at);
"""


def connect(path=None):
    path = path or os.environ.get("DB_PATH", "/data/rating.db")
    os.makedirs(os.path.dirname(path) or ".", exist_ok=True)
    conn = sqlite3.connect(path, check_same_thread=False, isolation_level=None)
    conn.row_factory = sqlite3.Row
    conn.execute("pragma journal_mode=wal")
    conn.execute("pragma foreign_keys=on")
    conn.executescript(SCHEMA)
    return conn


def now():
    return int(time.time())


def load_all(conn):
    chars = {r["char_id"]: dict(r) for r in conn.execute("select * from characters")}
    recs = []
    for r in conn.execute("select r.*, c.install_key from records r join characters c using(char_id)"):
        d = json.loads(r["data"])
        d.update(char_id=r["char_id"], match_id=r["match_id"], install_key=r["install_key"],
                 flags=json.loads(r["flags"] or "[]"))
        recs.append(d)
    matches = {m["id"]: dict(m) for m in conn.execute("select * from matches")}
    return chars, recs, matches
