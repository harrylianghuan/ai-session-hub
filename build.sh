#!/bin/bash
# AI Session Hub 一键构建脚本(需要 Xcode Command Line Tools 的 swiftc)
set -e
cd "$(dirname "$0")"

echo "[1/4] 编译 Swift 前端(universal: arm64 + x86_64)..."
mkdir -p build
swiftc -O -parse-as-library -target arm64-apple-macos13.0 -o build/AISessionHub-arm64 main.swift
swiftc -O -parse-as-library -target x86_64-apple-macos13.0 -o build/AISessionHub-x86_64 main.swift
lipo -create -output AISessionHub build/AISessionHub-arm64 build/AISessionHub-x86_64

echo "[2/4] 组装 .app bundle(自包含:后端脚本一并打包)..."
mkdir -p AISessionHub.app/Contents/MacOS AISessionHub.app/Contents/Resources/icons
cp AISessionHub AISessionHub.app/Contents/MacOS/
cp ai_sessions.py AISessionHub.app/Contents/Resources/
cp resources/icons/*.svg AISessionHub.app/Contents/Resources/icons/
cp docs/app-icon.svg AISessionHub.app/Contents/Resources/icons/app-logo.svg
cp resources/AppIcon.icns AISessionHub.app/Contents/Resources/

cat > AISessionHub.app/Contents/Info.plist <<'EOF'
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0">
<dict>
    <key>CFBundleName</key><string>AI Session Hub</string>
    <key>CFBundleDisplayName</key><string>AI Session Hub</string>
    <key>CFBundleIdentifier</key><string>local.aisessionhub.app</string>
    <key>CFBundleExecutable</key><string>AISessionHub</string>
    <key>CFBundleIconFile</key><string>AppIcon</string>
    <key>CFBundlePackageType</key><string>APPL</string>
    <key>CFBundleShortVersionString</key><string>1.0</string>
    <key>LSMinimumSystemVersion</key><string>13.0</string>
    <key>NSHighResolutionCapable</key><true/>
</dict>
</plist>
EOF

echo "[3/4] Ad-hoc 签名..."
codesign --force -s - AISessionHub.app

echo "[4/4] 完成 ✅  运行: open AISessionHub.app"
