import json, os, sys, tempfile, random
os.environ["DB_PATH"] = tempfile.mktemp(suffix=".db"); os.environ["ARMORY_POLL"] = "0"
sys.path.insert(0, os.path.join(os.path.dirname(os.path.abspath(__file__)), ".."))
from app import armory, tracker

def page(name, surname, bgs, cls="HUNTER", fac="HORDE"):
    st = {"character": {"name": name, "surname": surname, "slug": f"{name}-{surname}".lower(), "level": 60,
          "class": {"enum": cls, "name": "Hunter"}, "faction": {"enum": fac}, "race": {"name": "Troll"},
          "guild": {"name": "ДримТим"}, "lastUpdatedTimestamp": {"epoch": 1796560824000}},
          "pvp": {"battlegrounds": [{"games": w + l, "winCount": w, "lossCount": l, "name": n} for n, (w, l) in bgs.items()],
                  "honorableKills": {"value": 2842}}, "supportedArmoryTabs": []}
    return "<html><script>var characterProfileInitialState = " + json.dumps(st, ensure_ascii=False) + ";\n</script></html>"

# parse
d = armory.parse_page(page("Switer", "Legolas", {"Warsong Gulch": (7, 8), "Arathi Basin": (18, 8)}))
assert d["slug"] == "switer-legolas" and d["bgs"]["Warsong Gulch"] == {"g": 15, "w": 7, "l": 8} and d["faction"] == "H" and d["cls"] == "Охотник", d
for q, want in [("Switer Legolas", ("Switer", "Legolas", "eu")), ("switer-legolas", ("switer", "legolas", "eu")),
                ("https://worldofwarcraft.blizzard.com/ru-ru/forever/eu/armory/character/switer-legolas/pvp", ("switer", "legolas", "eu")),
                ("https://forever.check-pvp.fr/eu/Legolas/Switer", ("Switer", "Legolas", "eu")), ("Switer", None)]:
    assert armory.parse_query(q) == want, (q, armory.parse_query(q))
try:
    armory.parse_page("<html>nothing</html>"); raise SystemExit("must fail")
except armory.NotFound:
    pass

# fake Blizzard
WORLD = {}
def fake_fetch(name, surname, region="eu", timeout=15):
    k = armory.slug_of(name, surname)
    if k not in WORLD: raise armory.NotFound()
    n, s, bgs, cls, fac = WORLD[k]
    return armory.parse_page(page(n, s, bgs, cls, fac))
armory.fetch = fake_fetch

from fastapi.testclient import TestClient
from app import main
c = TestClient(main.app)
WORLD["switer-legolas"] = ["Switer", "Legolas", {"Warsong Gulch": [7, 8], "Arathi Basin": [18, 8]}, "HUNTER", "HORDE"]
WORLD["anna-snow"] = ["Anna", "Snow", {"Warsong Gulch": [100, 50]}, "MAGE", "ALLIANCE"]
r = c.post("/api/track", json={"q": "Switer Legolas"}).json(); assert r == {"ok": True, "id": "eu/switer-legolas"}, r
assert c.post("/api/track", json={"q": "Nobody Here"}).json()["code"] == "not_found"
assert c.post("/api/track", json={"q": "Onlyone"}).json()["code"] == "bad_name"
c.post("/api/track", json={"q": "https://forever.check-pvp.fr/eu/Snow/Anna"})
s = c.get("/api/snapshot").json(); assert s["stats"]["tracked"] == 2 and all(p["r"] == 1500 and p["w"] == 0 for p in s["players"]), s

def poll_all():
    for tid in [r["id"] for r in main.conn.execute("select id from tracked")]:
        t = main.conn.execute("select name,surname,region from tracked where id=?", (tid,)).fetchone()
        tracker.update(main.conn, tid, armory.fetch(t["name"], t["surname"], t["region"]))
    main.dirty()

# Switer plays: 3 wins, 1 loss in WSG, 1 win AB; Anna: 0 wins 4 losses
WORLD["switer-legolas"][2]["Warsong Gulch"] = [10, 9]; WORLD["switer-legolas"][2]["Arathi Basin"] = [19, 8]
WORLD["anna-snow"][2]["Warsong Gulch"] = [100, 54]
poll_all()
s = c.get("/api/snapshot").json()
P = {p["g"]: p for p in s["players"]}
sw, an = P["eu/switer-legolas"], P["eu/anna-snow"]
assert (sw["w"], sw["l"], sw["g_"]) == (4, 1, 5) and sw["r"] > 1500 and an["r"] < 1500, (sw, an)
assert sw["rank"] is None  # calibration
print("after 5 games:", sw["r"], an["r"])
# 10+ games -> ranked; many games at 60% settle near 1570
random.seed(1)
for _ in range(60):
    w = WORLD["switer-legolas"][2]["Warsong Gulch"]
    if random.random() < 0.6: w[0] += 1
    else: w[1] += 1
    poll_all()
s = c.get("/api/snapshot").json(); P = {p["g"]: p for p in s["players"]}
print("switer after 65 games:", P["eu/switer-legolas"]["r"], "rank", P["eu/switer-legolas"]["rank"], "feed", len(s["feed"]), s["feed"][0])
assert P["eu/switer-legolas"]["rank"] == 1 and s["stats"]["ranked"] == 1
p = c.get("/api/player/eu/switer-legolas").json()
assert p["maps"][0]["name"] in ("Низина Арати", "Ущелье Песни Войны") and len(p["hist"]) >= 2, p["maps"]
assert c.get("/api/player/Switer-Legolas").json()["g"] == "eu/switer-legolas"
print("maps", p["maps"])
# counters going down (reset) do not break anything
WORLD["anna-snow"][2]["Warsong Gulch"] = [1, 1]; poll_all()
WORLD["anna-snow"][2]["Warsong Gulch"] = [2, 1]; poll_all()
a = c.get("/api/player/eu/anna-snow").json(); print("anna", a["r"], a["w"], a["l"])
assert (a["w"], a["l"]) == (1, 4)
# refresh cooldown
assert c.post("/api/refresh/eu/anna-snow").json()["code"] == "fresh"
main.conn.execute("update tracked set checked_at=0 where id='eu/anna-snow'")
assert c.post("/api/refresh/eu/anna-snow").json()["code"] == "queued"
assert tracker.due(main.conn)[0] == "eu/anna-snow"
print("ALL OK")
