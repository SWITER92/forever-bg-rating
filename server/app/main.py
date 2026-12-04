import os
import threading
import time
from collections import defaultdict, deque

from fastapi import FastAPI, HTTPException, Request
from fastapi.responses import FileResponse, JSONResponse
from fastapi.staticfiles import StaticFiles

from . import engine, ingest, store

MODE = os.environ.get("CONFIRM_MODE", "beta")          # beta: one upload confirms a battle; strict: rules from the site
MAX_BODY = 3 * 1024 * 1024
RATE = int(os.environ.get("UPLOADS_PER_10MIN", "20"))
STATIC = os.path.join(os.path.dirname(__file__), "..", "static")

app = FastAPI(docs_url=None, redoc_url=None, openapi_url=None)
conn = store.connect()
lock = threading.Lock()
state = engine.build(conn, MODE)
hits = defaultdict(deque)


def client_ip(req: Request):
    # uvicorn already replaces this with the real address when the request came
    # through a trusted proxy (FORWARDED_ALLOW_IPS); a header from anyone else is ignored
    return (req.client.host if req.client else None) or "?"


@app.get("/api/snapshot")
def snapshot():
    s = state
    return {"mode": s["mode"], "stats": s["stats"], "players": s["players"], "feed": s["feed"][:400]}


@app.get("/api/player/{key}")
def player(key: str):
    p = engine.profile(state, key)
    if not p:
        raise HTTPException(404)
    return p


@app.post("/api/upload")
async def upload(req: Request):
    global state
    ip = client_ip(req)
    q = hits[ip]
    t = time.time()
    while q and q[0] < t - 600:
        q.popleft()
    if len(q) >= RATE:
        return JSONResponse({"ok": False, "code": "rate"}, status_code=429)
    q.append(t)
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
        p = next((x for x in state["players"] if x["id"] == res["character"]), None)
        res["player"] = p and {"g": p["g"], "r": p["r"], "w": p["w"], "l": p["l"], "rank": p.get("rank")}
    return res


@app.get("/download/ForeverBGRating.zip")
def addon():
    path = os.path.join(STATIC, "ForeverBGRating.zip")
    if not os.path.exists(path):
        raise HTTPException(404)
    return FileResponse(path, filename="ForeverBGRating.zip")


@app.get("/")
def index():
    return FileResponse(os.path.join(STATIC, "index.html"), headers={"Cache-Control": "no-cache"})


app.mount("/static", StaticFiles(directory=STATIC), name="static")
