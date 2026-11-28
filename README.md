# Fusen

付箋アプリ＋ブロック図エディタ（macOS / SwiftUI）。

- ボード上にブロック（付箋）を置き、上下左右の接続点どうしを曲線の矢印でつなぐ
- ブロックにタスク（チェックリスト）を持たせられる
- グループ（タイトル付きの枠）で包含関係を表せる。入れ子可、動かすと中身も動く。左のアウトラインでツリーとして編集できる
- 自動レイアウト（グループの中を整列、矢印は左→右）
- 図は 1 つの JSON ファイル。タブで複数開ける（⌘T 新規 / ⌘O 開く / ドロップで開く）
- ブロックをピン留めすると、デスクトップに付箋として残る（全Spaces表示・最前面も可）
- ブロックに GitHub Issue/PR・ローカルフォルダ・herdr ターミナル・URL を紐付けられる
- CLI `fusen` から操作できる。`fusen --skill` でエージェント向けの使い方を出力

## ダウンロード

**[Fusen 0.1.0 をダウンロード](https://github.com/hashrock/fusen/releases/download/v0.1.0/Fusen-0.1.0.zip)**
（[リリース一覧](https://github.com/hashrock/fusen/releases/latest)）

展開して `Fusen.app` をアプリケーションフォルダへ。Developer ID 署名と公証済み。
CLI は アプリの「設定… > コマンドライン」から `~/.local/bin/fusen` にインストールできる。

動作環境: macOS 14 以降（Apple Silicon / Intel）

## 構成

```
Sources/
  FusenCore/   モデル・JSON保存・操作（Tools）。アプリと CLI で共有
  FusenApp/    SwiftUI アプリ本体 + 付箋ウィンドウ（NSPanel）
  FusenCLI/    CLI `fusen`（サブコマンド・--skill）
```

データは図ごとの JSON ファイル。新規作成したものは `~/.fusen/boards/{id}.json`（`FUSEN_HOME` で変更可）。
開いているタブの一覧は `~/.fusen/open.json` に書き出され、`fusen ls` で確認できる。
アプリと CLI は同じファイルを読み書きし、アプリはディレクトリ監視で外部変更を取り込む。

## 使い方

```sh
swift run FusenApp       # 開発用に起動
./scripts/bundle.sh      # build/Fusen.app を作成
./scripts/install.sh     # 上に加えて ~/.local/bin/fusen をリンク
```

CLI はアプリの「設定… > コマンドライン」（または アプリメニュー > コマンドラインツールをインストール…）からもインストールできる。

```sh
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
| ⌘L / 右クリック | タスクを追加（Enter で次のタスク） |
| ⌘G / ⇧⌘N | 選択をグループで囲む / 新しいグループ |
| グループの中をダブルクリック | そこにノートを追加 |
| 付箋の閉じるボタン | ピン留め解除（ブロックは残る） |

## CLI

動詞は 8 つ。対象は ID（ブロック・タスク・矢印・リンク共通）かブロックの名前で指す。

```sh
fusen ls                                  # 図の一覧と開いているドキュメント
fusen show                                # アウトライン（apply にそのまま渡せる）
fusen apply < outline.md                  # アウトラインで作成・更新（座標は自動）
fusen add "キャッシュ" --in バックエンド     # --in がノートならタスクになる
fusen set 認証 --done                      # ブロック・タスク・矢印どれでも
fusen rm <ref>... [--deep]
fusen connect Web API --label 呼ぶ
fusen layout [<group>]
fusen --skill                             # エージェント向けの使い方
```

## リリース

```sh
scripts/release.sh               # ユニバーサルビルド → Developer ID 署名 → 公証 → staple → dist/Fusen-<版>.zip
scripts/release.sh --no-notarize # 署名と zip だけ
```

版は `Sources/FusenCLI/main.swift` の `fusenVersion`。公証はキーチェーンのプロファイル
（既定 `nanovid`、`NOTARY_PROFILE` で変更）を使う。
