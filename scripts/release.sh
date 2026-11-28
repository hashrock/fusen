#!/bin/zsh
# 配布用のビルドを作り、公証して dist/Fusen-<版>.zip を置く。
#
#   scripts/release.sh               署名・公証・staple まで
#   scripts/release.sh --no-notarize 署名と zip だけ
#
# 公証の資格情報はキーチェーンのプロファイルを使う（既定: nanovid と共用）。
#   xcrun notarytool store-credentials <名前> --apple-id <Apple ID> --team-id 5WLLZHK49R --password <App 用パスワード>
set -euo pipefail
cd "$(dirname "$0")/.."

IDENTITY="${SIGN_IDENTITY:-Developer ID Application: YU IWAI (5WLLZHK49R)}"
PROFILE="${NOTARY_PROFILE:-nanovid}"
NOTARIZE=1
[ "${1:-}" = "--no-notarize" ] && NOTARIZE=0

UNIVERSAL=1 SIGN_IDENTITY="$IDENTITY" ./scripts/bundle.sh
APP=build/Fusen.app
VERSION=$(/usr/libexec/PlistBuddy -c "Print :CFBundleShortVersionString" "$APP/Contents/Info.plist")

echo
echo "署名:"
codesign -dv --verbose=2 "$APP" 2>&1 | grep -E "Authority=Developer ID|Timestamp=|flags=" | sed 's/^/  /'
echo "アーキテクチャ: $(lipo -archs "$APP/Contents/MacOS/Fusen") / CLI: $(lipo -archs "$APP/Contents/Helpers/fusen")"

mkdir -p dist
ZIP="dist/Fusen-$VERSION.zip"
rm -f "$ZIP"
ditto -c -k --keepParent "$APP" "$ZIP"

if [ "$NOTARIZE" = 1 ]; then
  echo
  echo "公証に送っています（数分かかります）…"
  xcrun notarytool submit "$ZIP" --keychain-profile "$PROFILE" --wait
  xcrun stapler staple "$APP"
  # staple した app で固め直す
  rm -f "$ZIP"
  ditto -c -k --keepParent "$APP" "$ZIP"
  echo
  echo "Gatekeeper:"
  spctl --assess --type execute --verbose "$APP" 2>&1 | sed 's/^/  /'
fi

echo
echo "できました: $ZIP ($(du -h "$ZIP" | cut -f1))"
