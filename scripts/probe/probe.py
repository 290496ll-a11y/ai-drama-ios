"""Probe lvguo-core over its C ABI and dump real action responses as JSON.

usage: python -I probe.py <dll> <data_dir> <out_dir> [actions...]
"""
import ctypes
import json
import os
import sys
import time
import urllib.request

dll_path, data_dir, out_dir = sys.argv[1], sys.argv[2], sys.argv[3]
only = set(sys.argv[4:])
os.makedirs(data_dir, exist_ok=True)
os.makedirs(out_dir, exist_ok=True)

lib = ctypes.CDLL(dll_path)
lib.lvguo_init.argtypes = [ctypes.c_char_p]
lib.lvguo_init.restype = ctypes.c_void_p
lib.lvguo_call.argtypes = [ctypes.c_char_p, ctypes.c_char_p]
lib.lvguo_call.restype = ctypes.c_void_p
lib.lvguo_start_http.argtypes = [ctypes.c_char_p] * 3
lib.lvguo_start_http.restype = ctypes.c_void_p
lib.lvguo_free.argtypes = [ctypes.c_void_p]


def take(p):
    if not p:
        return None
    raw = ctypes.string_at(p).decode("utf-8", "replace")
    lib.lvguo_free(p)
    return json.loads(raw)


def call(action, params=None):
    t = time.time()
    p = lib.lvguo_call(action.encode(), json.dumps(params or {}, ensure_ascii=False).encode())
    res = take(p)
    dt = time.time() - t
    if res is None:
        res = {"ok": False, "error": "null pointer"}
    return res, dt


def save(name, res, dt):
    path = os.path.join(out_dir, name + ".json")
    with open(path, "w", encoding="utf-8") as f:
        json.dump(res, f, ensure_ascii=False, indent=1)
    status = "ok" if res.get("ok") else "ERR"
    size = os.path.getsize(path)
    err = res.get("error", "")
    print(f"[{status}] {name:<28} {dt:6.2f}s  {size:>8}B  {err[:160]}", flush=True)
    return res


init = take(lib.lvguo_init(json.dumps({"dataDir": data_dir, "hostKind": "phone"}).encode()))
print("init:", json.dumps(init, ensure_ascii=False)[:300], flush=True)
http = take(lib.lvguo_start_http(b"127.0.0.1:0", None,
             b'{"desktop":false,"download":false,"nativePlayer":false,"gpuShaders":false,"coreUpdate":false}'))
print("http:", json.dumps(http, ensure_ascii=False)[:300], flush=True)

want = lambda n: not only or n in only
D = {}

if want("core.info"):
    D["core.info"], dt = call("core.info"); save("core.info", D["core.info"], dt)
if want("home"):
    D["home"], dt = call("home"); save("home", D["home"], dt)
home = D.get("home", {}).get("data", {})
fy = home.get("forYou", {})
if want("foryou2") and fy.get("more"):
    D["foryou2"], dt = call("foryou", {"channel": "16", "offset": fy.get("next", 0),
                                        "cell": home.get("cell", ""), "session": home.get("session", "")})
    save("foryou2", D["foryou2"], dt)

for board in ["ranklist_hot_sc", "ranklist_hot_play_sc", "ranklist_new_rank_sc"]:
    if want("rank"):
        r, dt = call("rank", {"board": board}); save("rank_" + board, r, dt); D.setdefault("ranks", []).append(r)

if want("rankcandidates"):
    for board in ["ranklist_reserve_sc", "ranklist_hot_search_sc", "ranklist_follow_sc", "ranklist_must_see_sc",
                  "ranklist_favorite_sc", "ranklist_collect_sc", "ranklist_new_sc", "ranklist_rank_sc",
                  "ranklist_zhuigen_sc", "ranklist_subscribe_sc", "ranklist_bookmark_sc", "ranklist_reputation_sc"]:
        r, dt = call("rank", {"board": board}); save("cand_" + board, r, dt)

if want("category.options"):
    D["category.options"], dt = call("category.options", {"type": "all"}); save("category.options", D["category.options"], dt)
opts = D.get("category.options", {}).get("data", {})
boards = opts.get("boards", [])
first_board = boards[0]["id"] if boards else "ranklist_hot_sc"
if want("category.list"):
    D["category.list"], dt = call("category.list", {"type": "all", "board": first_board, "selected": {}, "offset": 0})
    save("category.list", D["category.list"], dt)
cl = D.get("category.list", {}).get("data", {})
if want("category.list2") and cl.get("more"):
    r, dt = call("category.list", {"type": "all", "board": first_board, "selected": {}, "offset": cl.get("next", 0),
                                   "session": cl.get("session", "")})
    save("category.list2", r, dt)

if want("search"):
    D["search"], dt = call("search", {"q": "霸总", "page": 1}); save("search", D["search"], dt)
if want("search2"):
    r, dt = call("search", {"q": "霸总", "page": 2}); save("search2", r, dt)
if want("suggest"):
    r, dt = call("suggest", {"q": "霸总"}); save("suggest", r, dt)

items = (fy.get("items") or (D.get("ranks") or [{}])[0].get("data", {}).get("items") or [])
sid = items[0]["id"] if items else ""
print("sample seriesId:", sid, flush=True)
if sid:
    if want("detail"):
        D["detail"], dt = call("detail", {"id": sid}); save("detail", D["detail"], dt)
    if want("seasons"):
        r, dt = call("seasons", {"id": sid}); save("seasons", r, dt)
    eps = D.get("detail", {}).get("data", {}).get("detail", {}).get("episodes", [])
    vid = eps[0]["vid"] if eps else ""
    if vid:
        if want("danmaku"):
            r, dt = call("danmaku", {"id": sid, "vid": vid, "count": 90}); save("danmaku", r, dt)
        if want("danmaku_all"):
            r, dt = call("danmaku", {"id": sid, "vid": vid, "all": True}); save("danmaku_all", r, dt)
        if want("play"):
            D["play"], dt = call("play", {"vid": vid, "q": "720p"}); save("play", D["play"], dt)
        mu = D.get("play", {}).get("data", {}).get("mediaUrl", "")
        if mu and want("media"):
            full = mu if mu.startswith("http") else (D["core.info"]["data"].get("mediaBaseUrl", "") + mu)
            print("media url:", full[:140], flush=True)
            try:
                req = urllib.request.Request(full, headers={"Range": "bytes=0-65535"})
                t = time.time()
                with urllib.request.urlopen(req, timeout=60) as resp:
                    head = resp.read(65536)
                    info = {"status": resp.status, "headers": dict(resp.headers), "firstBytesHex": head[:32].hex(),
                            "elapsed": round(time.time() - t, 2), "len": len(head)}
                save("media", {"ok": True, "data": info}, time.time() - t)
            except Exception as e:
                save("media", {"ok": False, "error": repr(e)}, 0)

for name, params in [("history.list", {"limit": 100}), ("favorites.list", {}), ("me", {}), ("reservations.list", {"online": False})]:
    if want(name.split(".")[0]):
        r, dt = call(name, params); save(name, r, dt)
print("done", flush=True)
