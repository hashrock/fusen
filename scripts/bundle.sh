#!/bin/zsh
# リリースビルドして build/Fusen.app を作る（/Applications にコピーして使える）
set -euo pipefail
cd "$(dirname "$0")/.."
swift build -c release
APP=build/Fusen.app
rm -rf "$APP"
mkdir -p "$APP/Contents/MacOS" "$APP/Contents/Resources"
cp .build/release/Fusen "$APP/Contents/MacOS/Fusen"
# アイコンを描き直すとき: swift scripts/make-icon.swift → iconutil で Assets/AppIcon.icns を更新
cp Assets/AppIcon.icns "$APP/Contents/Resources/AppIcon.icns"
cat > "$APP/Contents/Info.plist" <<PLIST
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0">
<dict>
  <key>CFBundleName</key><string>Fusen</string>
  <key>CFBundleIdentifier</key><string>local.fusen</string>
  <key>CFBundleExecutable</key><string>Fusen</string>
  <key>CFBundleIconFile</key><string>AppIcon</string>
  <key>CFBundlePackageType</key><string>APPL</string>
  <key>CFBundleShortVersionString</key><string>0.1.0</string>
  <key>LSMinimumSystemVersion</key><string>14.0</string>
  <key>NSHighResolutionCapable</key><true/>
</dict>
</plist>
PLIST
codesign --force --sign - "$APP"
echo "built $APP"
echo "MCP: $(pwd)/.build/release/fusen-mcp"
