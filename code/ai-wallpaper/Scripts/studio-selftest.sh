#!/bin/bash
# 工作室全流程自测：上传 → 画面准备 → 拆分图层 → 动效与图层 → 应用；每页截图 + 成品 GIF
# 用法：bash Scripts/studio-selftest.sh <图片> [输出目录]
#   STUDIO_AI=1    适配走 AI 扩图（约 ¥0.13）、识别走真实视觉模型
#   STUDIO_APPLY=1 真的设到桌面、抓桌面层截图后立刻撤掉（不留在桌面上）
set -uo pipefail
cd "$(dirname "$0")/.."
IMG="$1"; OUT="${2:-build/studio-selftest}"
mkdir -p "$OUT"
bash Scripts/make-app.sh release >/dev/null 2>&1 || { echo "构建失败"; exit 2; }
AIWALLPAPER_STUDIO_AI="${STUDIO_AI:-0}" AIWALLPAPER_STUDIO_APPLY="${STUDIO_APPLY:-0}" \
AIWALLPAPER_STUDIO_SELFTEST="$IMG" AIWALLPAPER_STUDIO_OUT="$OUT" build/AIWallpaper.app/Contents/MacOS/AIWallpaper > "$OUT/log.txt" 2>&1
grep -E "PASS|FAIL|工作室自测|SKShader" "$OUT/log.txt"
echo "截图：$OUT"
