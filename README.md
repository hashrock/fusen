# Fusen

付箋アプリ＋ブロック図エディタ（macOS / SwiftUI）。

- ボード上にブロック（付箋）を置き、矢印でつなぐ
- ブロックをピン留めすると、デスクトップに付箋として残る（全Spaces表示・最前面も可）
- ブロックに GitHub Issue/PR・ローカルフォルダ・herdr ターミナル・URL を紐付けられる
- MCP サーバー `fusen-mcp` から操作できる

## 構成

```
Sources/
  FusenCore/   モデルとJSON保存（アプリとMCPで共有）
  FusenApp/    SwiftUI アプリ本体 + 付箋ウィンドウ（NSPanel）
  FusenMCP/    stdio MCP サーバー
```

データは `~/.fusen/boards/{id}.json`（`FUSEN_HOME` で変更可）。
アプリと MCP は同じファイルを読み書きし、アプリはディレクトリ監視で外部変更を取り込む。

## 使い方

```sh
swift run Fusen          # 開発用に起動
./scripts/bundle.sh      # build/Fusen.app を作成
swift test
```

| 操作 | |
|---|---|
| 背景ダブルクリック / ⌘N | ブロック追加 |
| ブロックをダブルクリック | 編集（Enter / Esc で確定） |
| 背景ドラッグ | パン |
| 選択中ブロック右端の● をドラッグ | 別ブロックへ接続 |
| 右下ハンドル | リサイズ |
| Delete / ⌘⌫ | 削除 |
| ⇧⌘P / 右クリック | デスクトップにピン留め |
| 付箋の閉じるボタン | ピン留め解除（ブロックは残る） |

## MCP

```sh
swift build -c release
claude mcp add fusen -- "$(pwd)/.build/release/fusen-mcp"
```

ツール: `list_boards` `read_board` `add_block` `update_block` `delete_block` `connect` `disconnect` `add_link` `remove_link`
