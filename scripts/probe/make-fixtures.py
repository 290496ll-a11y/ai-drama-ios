"""Build bundled fixtures from captured probe output.

usage: python -I make_fixtures.py <probe_out_dir> <fixtures_dir>
"""
import json, os, sys, shutil

src, dst = sys.argv[1], sys.argv[2]
os.makedirs(dst, exist_ok=True)
for f in os.listdir(dst):
    os.remove(os.path.join(dst, f))

def load(name):
    with open(os.path.join(src, name + ".json"), encoding="utf-8") as fh:
        return json.load(fh)

def write(name, obj):
    with open(os.path.join(dst, name + ".json"), "w", encoding="utf-8", newline="\n") as fh:
        json.dump(obj, fh, ensure_ascii=False, indent=1)
    print("wrote", name + ".json")

SAMPLE_VIDEO = "https://commondatastorage.googleapis.com/gtv-videos-bucket/sample/ForBiggerBlazes.mp4"

home = load("home")
history = load("history_after")
# 首页带一条"继续观看"，用来展示断点续播的卡片样式
home["data"]["continue"] = history["data"]["items"][:1]
write("home", home)
write("history", history)

foryou = load("foryou2")
foryou["data"]["page"]["more"] = True
write("foryou", foryou)

for fid, srcname in [
    ("ranklist_hot_sc", "rank_ranklist_hot_sc"), ("ranklist_hot_play_sc", "rank_ranklist_hot_play_sc"),
    ("ranklist_new_rank_sc", "rank_ranklist_new_rank_sc"), ("ranklist_hot_search_sc", "cand_ranklist_hot_search_sc"),
    ("ranklist_prestige", "board_ranklist_prestige"), ("ranklist_subscribe", "board_ranklist_subscribe"),
    ("ranklist_chase_update", "board_ranklist_chase_update"), ("ranklist_must_watch", "board_ranklist_must_watch"),
    ("ranklist_followed", "board_ranklist_followed"),
]:
    write("rank_" + fid, load(srcname))
p2 = load("rank_hot_p2")
p2["data"]["more"] = True
write("rank_more", p2)

write("category.options", load("category.options"))
write("category.list", load("category.list"))
write("category.list_more", load("category.list2"))
write("search", load("search_总裁"))
search2 = load("search_重生")
search2["data"]["page"] = 2
search2["data"]["more"] = False
write("search_more", search2)
write("suggest", load("suggest"))

detail = load("detail")
write("detail", detail)

play = load("play")
play["data"]["mediaUrl"] = SAMPLE_VIDEO
play["data"]["width"] = 1280
play["data"]["height"] = 720
write("play", play)

# 弹幕样本：未登录设备拿到的真实弹幕很稀，这里用真实文案铺一条 15 秒的演示时间轴，专供截图检查排版
real = ["现实生活中有这样的人吗", "[捂脸]", "无接触事故[捂脸]", "掉了捡不起来么[笑哭]", "这一下你完了", "申浩男好会演"]
extra = ["前方高能预警", "男主的眼神绝了[赞]", "这配乐也太带感了", "哈哈哈哈笑死我了[笑哭]", "编剧脑洞真大", "女主这身衣服好看",
         "看哭了[快哭了]", "有人和我一样二刷吗", "这就完了？[没看够]", "导演出来加鸡腿[鼓掌]", "反派演得让人牙痒痒[怒]", "求更新[求爆更]",
         "这台词我记小本本上了[学会了]", "[吃瓜]", "特写镜头很到位", "声音也好听", "每日追更打卡", "[赞][赞][赞]", "剧情节奏很紧凑"]
items = []
texts = (real + extra) * 3
for i in range(46):
    items.append({"id": "700000000000%04d" % i, "text": texts[i % len(texts)], "offsetMs": 300 + i * 290,
                  "likes": (i * 7) % 120, "plusOnes": i % 5, "liked": False, "isMine": False,
                  "color": "#FFFFFF" if i % 9 else "#FFD36E", "mode": "scroll", "createdAt": 1795000000})
write("danmaku", {"ok": True, "data": {"items": items, "startMs": 0, "endMs": 15000, "total": len(items),
                                        "hasMore": False, "cursor": "", "nextMs": 0}})

write("empty_items", {"ok": True, "data": {"items": []}})
write("ok", {"ok": True, "data": {"ok": True}})
write("me", load("me"))
write("core.info", {"ok": True, "data": {"abiVersion": 1, "appVersion": "1.1.1", "capabilities": {"desktop": False, "download": False,
     "nativePlayer": False, "gpuShaders": False, "coreUpdate": False, "coreVersion": "1.1.1", "target": "fixture"},
     "dataDir": "", "mediaBaseUrl": "http://127.0.0.1:1", "target": "fixture", "version": "1.1.1"}})

# 脱敏检查：不应残留任何登录或取流凭据
bad = []
for f in os.listdir(dst):
    text = open(os.path.join(dst, f), encoding="utf-8").read()
    for needle in ["base64", "sessionid=", "passport", "token\"", "/media/"]:
        if needle in text:
            bad.append((f, needle))
print("sensitive check:", bad or "clean")
print("total size:", sum(os.path.getsize(os.path.join(dst, f)) for f in os.listdir(dst)), "bytes")
