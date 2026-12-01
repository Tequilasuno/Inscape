#!/bin/bash
# WE 壁纸复刻对比：渲染我们的版本 → 和录屏比 10 项功能指标 → 输出 report.md / 并排对比.mp4 / 运动热力图
# 用法：bash Scripts/we-replica.sh <壁纸目录（含 unpacked/ we_assets/）> <录屏.mp4> [输出目录] [秒数]
set -uo pipefail
cd "$(dirname "$0")/.."
DIR="$1"; REF="$2"; OUT="${3:-build/we-replica/$(basename "$DIR")}"; SECS="${4:-30}"
mkdir -p "$OUT"
bash Scripts/make-app.sh release >/dev/null 2>&1 || { echo "构建失败"; exit 2; }
AIWALLPAPER_WE_REPLICA="$DIR" AIWALLPAPER_WE_REF="$REF" AIWALLPAPER_WE_OUT="$OUT" AIWALLPAPER_WE_SECONDS="$SECS" \
    build/AIWallpaper.app/Contents/MacOS/AIWallpaper > "$OUT/log.txt" 2>&1 &
PID=$!
for _ in $(seq 1 900); do kill -0 "$PID" 2>/dev/null || break; sleep 1; done
kill "$PID" 2>/dev/null
wait "$PID"
grep -E "录屏|PASS|FAIL|暂不支持|渲染|抽帧|位移|功能准确率|SKShader|Error|error" "$OUT/log.txt" | grep -v "^$" | head -40
echo "输出：$OUT"
