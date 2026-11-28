#!/bin/zsh
# build/Fusen.app を作る。
#
#   scripts/bundle.sh                 手元用（このマシンのアーキテクチャ、アドホック署名）
#   UNIVERSAL=1 SIGN_IDENTITY="Developer ID Application: …" scripts/bundle.sh
#                                     配布用（arm64 + x86_64、Developer ID + Hardened Runtime）
#
# バージョンは Sources/FusenCLI/main.swift の fusenVersion から取る。
set -euo pipefail
cd "$(dirname "$0")/.."

VERSION=$(sed -n 's/^let fusenVersion = "\(.*\)"/\1/p' Sources/FusenCLI/main.swift)
[ -n "$VERSION" ] || { echo "fusenVersion が見つかりません" >&2; exit 1; }
SIGN_IDENTITY="${SIGN_IDENTITY:--}"

ARGS=(-c release)
[ "${UNIVERSAL:-0}" = 1 ] && ARGS+=(--arch arm64 --arch x86_64)
swift build "${ARGS[@]}"
BIN=$(swift build "${ARGS[@]}" --show-bin-path)

APP=build/Fusen.app
rm -rf "$APP"
mkdir -p "$APP/Contents/MacOS" "$APP/Contents/Resources" "$APP/Contents/Helpers"
cp "$BIN/FusenApp" "$APP/Contents/MacOS/Fusen"
# CLI は Helpers に同梱（MacOS/Fusen と大文字小文字違いで衝突するため）。設定画面からリンクできる
cp "$BIN/fusen" "$APP/Contents/Helpers/fusen"
# アイコンを描き直すとき: swift scripts/make-icon.swift → iconutil で Assets/AppIcon.icns を更新
cp Assets/AppIcon.icns "$APP/Contents/Resources/AppIcon.icns"
cat > "$APP/Contents/Info.plist" <<PLIST
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0">
<dict>
  <key>CFBundleName</key><string>Fusen</string>
  <key>CFBundleDisplayName</key><string>Fusen</string>
  <key>CFBundleIdentifier</key><string>com.hashrock.fusen</string>
  <key>CFBundleExecutable</key><string>Fusen</string>
  <key>CFBundleIconFile</key><string>AppIcon</string>
  <key>CFBundlePackageType</key><string>APPL</string>
  <key>CFBundleShortVersionString</key><string>$VERSION</string>
  <key>CFBundleVersion</key><string>$VERSION</string>
  <key>LSMinimumSystemVersion</key><string>14.0</string>
  <key>LSApplicationCategoryType</key><string>public.app-category.productivity</string>
  <key>NSHighResolutionCapable</key><true/>
</dict>
</plist>
PLIST

# 中身（CLI）から先に署名する
if [ "$SIGN_IDENTITY" = "-" ]; then
  codesign --force --sign - "$APP/Contents/Helpers/fusen"
  codesign --force --sign - "$APP"
else
  codesign --force --options runtime --timestamp --sign "$SIGN_IDENTITY" "$APP/Contents/Helpers/fusen"
  codesign --force --options runtime --timestamp --sign "$SIGN_IDENTITY" "$APP"
fi
codesign --verify --deep --strict "$APP"
echo "built $APP ($VERSION)"
