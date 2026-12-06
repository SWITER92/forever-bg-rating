import os
import threading
import time
from collections import defaultdict, deque

from fastapi import FastAPI, HTTPException, Request
from fastapi.responses import FileResponse, JSONResponse

from fastapi.staticfiles import StaticFiles

from . import armory, engine, ingest, store, tracker

MODE = os.environ.get("CONFIRM_MODE", "beta")          # addon uploads: beta = one upload confirms a battle
MAX_BODY = 3 * 1024 * 1024
RATE = int(os.environ.get("UPLOADS_PER_10MIN", "20"))
ADDS = int(os.environ.get("ADDS_PER_10MIN", "15"))
POLL = os.environ.get("ARMORY_POLL", "1") == "1"
STATIC = os.path.join(os.path.dirname(__file__), "..", "static")

app = FastAPI(docs_url=None, redoc_url=None, openapi_url=None)
conn = store.connect()
tracker.init(conn)
lock = threading.Lock()
state = engine.build(conn, MODE)          # battles uploaded by the addon (optional, for details)
hits = defaultdict(deque)
snap = {"at": 0, "data": None}


def client_ip(req: Request):
    # uvicorn already replaces this with the real address when the request came
    # through a trusted proxy (FORWARDED_ALLOW_IPS); a header from anyone else is ignored
    return (req.client.host if req.client else None) or "?"


def limited(req, kind, n):
    q = hits[(kind, client_ip(req))]
    t = time.time()
    while q and q[0] < t - 600:
        q.popleft()
    if len(q) >= n:
        return True
    q.append(t)
    return False


def dirty():
    snap["at"] = 0


def track(name, surname, region="eu"):
    """Read a character from the armory and start tracking it. Returns (id, error code)."""
    try:
        data = armory.fetch(name, surname, region)
    except armory.NotFound:
        return None, "not_found"
    except armory.Unavailable:
        return None, "armory_down"
    with lock:
        tid, new = tracker.add(conn, data, region)
    dirty()
    return tid, None


if POLL:
    tracker.Poller(conn, lock, dirty).start()


@app.get("/api/snapshot")
def snapshot():
    if time.time() - snap["at"] > 15 or snap["data"] is None:
        with lock:
            snap["data"] = tracker.snapshot(conn)
        snap["at"] = time.time()
    return snap["data"]


@app.get("/api/player/{region}/{slug}")
def player(region: str, slug: str):
    tid = f"{region}/{slug.lower()}"
    with lock:
        p = tracker.profile(conn, tid)
    if not p:
        raise HTTPException(404)
    # battles the addon uploaded for this character, if the player uses it
    a = engine.profile(state, f'{p["name"]}-{p["surname"]}')
    if a:
        p["addon"] = [x for x in a["hist"] if x.get("st") != "wait"][:50]
    return p


@app.get("/api/player/{key}")
def player_by_name(key: str):
    """The desktop app asks by the addon's character id, e.g. Switer-Legolas."""
    name, _, surname = key.partition("-")
    return player("eu", armory.slug_of(name, surname))


@app.post("/api/track")
async def add(req: Request):
    if limited(req, "track", ADDS):
        return JSONResponse({"ok": False, "code": "rate"}, status_code=429)
    try:
        body = await req.json()
    except Exception:
        body = {}
    q = armory.parse_query(str(body.get("q", ""))[:200])
    if not q:
        return {"ok": False, "code": "bad_name"}
    tid, err = await _run(track, *q)
    if err:
        return {"ok": False, "code": err}
    return {"ok": True, "id": tid}


async def _run(fn, *a):
    import anyio
    return await anyio.to_thread.run_sync(lambda: fn(*a))


@app.post("/api/refresh/{region}/{slug}")
def refresh(region: str, slug: str, req: Request):
    if limited(req, "refresh", 30):
        return JSONResponse({"ok": False, "code": "rate"}, status_code=429)
    with lock:
        res = tracker.ask_refresh(conn, f"{region}/{slug.lower()}")
    return {"ok": res != "unknown", "code": res}


@app.post("/api/upload")
async def upload(req: Request):
    global state
    if limited(req, "upload", RATE):
        return JSONResponse({"ok": False, "code": "rate"}, status_code=429)
    body = await req.body()
    if len(body) > MAX_BODY:
        return JSONResponse({"ok": False, "code": "too_big"}, status_code=413)
    try:
        text = body.decode("utf-8")
    except UnicodeDecodeError:
        return {"ok": False, "code": "not_export"}
    with lock:
        res = ingest.accept(conn, text)
        if res.get("accepted"):
            state = engine.build(conn, MODE)
    if res["ok"]:
        # a player who uses the addon gets tracked in the rating too
        name, _, surname = (res.get("character") or "").partition("-")
        if name and surname:
            tid = tracker.tid_of("eu", name, surname)
            with lock:
                known = conn.execute("select 1 from tracked where id=?", (tid,)).fetchone()
            if not known:
                threading.Thread(target=track, args=(name, surname, "eu"), daemon=True).start()
            res["player"] = {"g": tid}
    return res


@app.get("/")
def index():
    return FileResponse(os.path.join(STATIC, "index.html"), headers={"Cache-Control": "no-cache"})


app.mount("/static", StaticFiles(directory=STATIC), name="static")
