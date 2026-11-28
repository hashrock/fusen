#!/bin/zsh
# アプリをビルドし、同梱の CLI `fusen` を ~/.local/bin にリンクする（アプリの設定画面からも可）
set -euo pipefail
cd "$(dirname "$0")/.."
./scripts/bundle.sh
BIN="${FUSEN_BIN_DIR:-$HOME/.local/bin}"
mkdir -p "$BIN"
ln -sf "$(pwd)/build/Fusen.app/Contents/Helpers/fusen" "$BIN/fusen"
echo "linked $BIN/fusen"
