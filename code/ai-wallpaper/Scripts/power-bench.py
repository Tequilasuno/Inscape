#!/usr/bin/env python3
# 耗电基准：ioreg 电池功率 A/B 对照（须电池供电）。状态：基线 → 超分批处理 → 桌面动效
import re, subprocess, time, json, os, uuid, glob

APP = "/Users/tequilasuno/claude/AI情景壁纸/code/ai-wallpaper/build/AIWallpaper.app"
OPT = os.path.expanduser("~/Library/Application Support/AIWallpaper/Optimized")
PROJ = os.path.expanduser("~/Library/Application Support/AIWallpaper/DynamicProjects")

def watts():
    out = subprocess.run(["ioreg", "-rn", "AppleSmartBattery"], capture_output=True, text=True).stdout
    a = v = None
    ma = re.search(r'^\s*"Amperage" = (\d+)$', out, re.M)
    mv = re.search(r'^\s*"Voltage" = (\d+)$', out, re.M)
    a = int(ma.group(1)) if ma else None
    v = int(mv.group(1)) if mv else None
    if a is None or v is None: return None
    if a > 2**63: a -= 2**64          # 无符号回绕（放电为负）
    return abs(a) * v / 1e6           # mA*mV -> W

def sample(name, seconds=60, interval=5):
    vals = []
    for _ in range(seconds // interval):
        w = watts()
        if w: vals.append(w)
        time.sleep(interval)
    avg = sum(vals) / len(vals)
    print(f"[{name}] 平均 {avg:.2f} W（{len(vals)} 采样，min {min(vals):.2f} max {max(vals):.2f}）", flush=True)
    return avg

def relaunch(wait=8):
    subprocess.run(["pkill", "-f", "AIWallpaper"], capture_output=True)
    time.sleep(2)
    subprocess.run(["open", APP])
    time.sleep(wait)

# ── S0 基线：应用运行、无动效桌面、无批处理 ──
if os.path.exists(f"{PROJ}/_currentDesktop.json"): os.remove(f"{PROJ}/_currentDesktop.json")
relaunch(10)
base = sample("S0 基线（应用空闲）")

# ── S1 超分批处理：删 2 张副本触发重建（upscaleOnBattery 已开） ──
copies = sorted(glob.glob(f"{OPT}/*.heic"))[:2]
for c in copies:
    os.remove(c)
    n = c.replace(".heic", ".note.txt")
    if os.path.exists(n): os.remove(n)
relaunch(6)   # 启动即开始超分
ups = sample("S1 超分进行中")
# 等超分收尾，避免污染下一状态
for _ in range(24):
    if len(glob.glob(f"{OPT}/*.heic")) >= 7: break
    time.sleep(5)

# ── S2 桌面动效：手工构造工程触发自动恢复 ──
img = sorted(glob.glob(f"{OPT}/*.heic"))[0]
cfg = {"version": 3, "name": "耗电基准", "layers": [{
    "id": str(uuid.uuid4()).upper(), "imagePath": img,
    "effects": [{"id": str(uuid.uuid4()).upper(), "kind": "waterWaves", "params": {}}],
    "tracks": [], "parallaxDepth": 0.4}]}
os.makedirs(PROJ, exist_ok=True)
json.dump(cfg, open(f"{PROJ}/_currentDesktop.json", "w"))
relaunch(10)
dyn = sample("S2 桌面动效播放（30fps 全屏+视差）")

# ── 清理：撤下动效，恢复静态 ──
os.remove(f"{PROJ}/_currentDesktop.json")
relaunch(5)

print(json.dumps({"base": round(base, 2), "upscale": round(ups, 2), "dynamic": round(dyn, 2),
                  "d_upscale": round(ups - base, 2), "d_dynamic": round(dyn - base, 2)}, ensure_ascii=False), flush=True)
