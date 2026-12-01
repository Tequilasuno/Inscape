#!/bin/bash
# 实验室引导流程 M1 无界面自测（规格 实验室引导流程规格.md §11）
# 用法：bash Scripts/labflow-selftest.sh [输出目录]
# 用回归测试图（田园小红帽 16:9）+ 种子库 seed-03（3:2）驱动 LabController，逐条断言并输出离屏截图。
# 测试会备份 / 恢复你的当前实验室工程与磁盘配置。
set -uo pipefail
cd "$(dirname "$0")/.."

OUT="${1:-build/labflow-selftest}"
mkdir -p "$OUT"
WIDE="$PWD/../../build-greenscreen-spike/v4-像素效果对比/meadow_comp.jpg"
TALL="$PWD/Sources/AIWallpaper/Resources/SeedLibrary/seed-03.png"
HALF="$HOME/Library/Application Support/AIWallpaper/Library/分层测试-天空半身.jpg"   # 半身人物（Vision 找不到腰）

bash Scripts/make-app.sh >/dev/null 2>&1 || { echo "构建失败"; exit 2; }

AIWALLPAPER_LABFLOW_SELFTEST="$WIDE" AIWALLPAPER_LABFLOW_SELFTEST_TALL="$TALL" AIWALLPAPER_LABFLOW_SELFTEST_HALF="$HALF" \
    AIWALLPAPER_LABFLOW_OUT="$OUT" \
    build/AIWallpaper.app/Contents/MacOS/AIWallpaper > "$OUT/log.txt" 2>&1 &
PID=$!
for _ in $(seq 1 240); do kill -0 "$PID" 2>/dev/null || break; sleep 1; done
kill "$PID" 2>/dev/null
wait "$PID"
CODE=$?
grep -E "PASS|FAIL|配方|自测结束|Fatal|\[LabFlow\]" "$OUT/log.txt"
# 着色器编译失败时 SpriteKit 只打日志、画面照常（静止），测试会「假通过」→ 单独拦截
if grep -q "SKShader failed to compile" "$OUT/log.txt"; then
    echo "FAIL  有着色器编译失败（见 $OUT/log.txt 搜 SKShader failed）"
    CODE=1
fi
echo "exit=$CODE  截图与日志：$OUT"
exit "$CODE"
