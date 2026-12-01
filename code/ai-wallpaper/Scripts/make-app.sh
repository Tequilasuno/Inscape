#!/bin/bash
# 把 SwiftPM 构建产物组装成可双击的 .app（本地开发用，不签名不沙盒）
set -euo pipefail

cd "$(dirname "$0")/.."
CONFIG="${1:-debug}"

swift build -c "$CONFIG"

APP="build/AIWallpaper.app"
BIN=".build/$CONFIG/AIWallpaper"
BUNDLE=".build/$CONFIG/AIWallpaper_AIWallpaper.bundle"

rm -rf "$APP"
mkdir -p "$APP/Contents/MacOS" "$APP/Contents/Resources"

cp "$BIN" "$APP/Contents/MacOS/AIWallpaper"
# SwiftPM 资源 bundle（种子库图片）
cp -R "$BUNDLE" "$APP/Contents/Resources/"
# Core ML 超分模型：预编译为 mlmodelc（用 MLModel.compileModel，Command Line Tools 即可，无需 Xcode 的 coremlc）
if [ -d "Models/RealESRGAN-anime6B.mlpackage" ]; then
    swift -e '
import CoreML
import Foundation
let src = URL(fileURLWithPath: "Models/RealESRGAN-anime6B.mlpackage")
let dst = URL(fileURLWithPath: "'"$APP"'/Contents/Resources/RealESRGAN-anime6B.mlmodelc")
let compiled = try MLModel.compileModel(at: src)
try? FileManager.default.removeItem(at: dst)
try FileManager.default.copyItem(at: compiled, to: dst)
print("✓ 超分模型已编译打包")
' 2>/dev/null || echo "⚠ 超分模型编译失败（运行时将回退现场编译）"
fi

cat > "$APP/Contents/Info.plist" <<'PLIST'
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0">
<dict>
    <key>CFBundleExecutable</key><string>AIWallpaper</string>
    <key>CFBundleIdentifier</key><string>local.aiwallpaper.uishell</string>
    <key>CFBundleName</key><string>AIWallpaper</string>
    <key>CFBundleDisplayName</key><string>AI 壁纸</string>
    <key>CFBundlePackageType</key><string>APPL</string>
    <key>CFBundleShortVersionString</key><string>0.1.0</string>
    <key>CFBundleVersion</key><string>1</string>
    <key>LSMinimumSystemVersion</key><string>14.0</string>
    <key>LSUIElement</key><true/>
    <key>NSHighResolutionCapable</key><true/>
</dict>
</plist>
PLIST

echo "✓ 已生成 $APP"
