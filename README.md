# Fusen

付箋アプリ＋ブロック図エディタ（macOS）。図はふつうの JSON ファイルで、CLI からも同じように読み書きできるので、AI エージェントに図を作らせたり、作業の状況をデスクトップの付箋で見張らせたりできる。

![Fusen のウィンドウ。左にアウトライン、右にグループで囲んだノートと矢印の図](docs/screenshot.png)

## ダウンロード

**[Fusen 0.7.0 をダウンロード](https://github.com/hashrock/fusen/releases/download/v0.7.0/Fusen-0.7.0.zip)**
（[リリース一覧](https://github.com/hashrock/fusen/releases/latest)）

展開して `Fusen.app` をアプリケーションフォルダへ。Developer ID 署名と公証済み。
動作環境: macOS 14 以降（Apple Silicon / Intel）

## できること

- **ブロック図**: ノート（付箋）を置き、上下左右の接続点どうしを曲線の矢印でつなぐ
- **グループ**: タイトル付きの枠で包含関係を表す。入れ子にでき、動かすと中身も動く
- **アウトライン**: 左のサイドバーで図をツリーとして編集。ドラッグで並べ替え・別のグループへ移動
- **自動レイアウト**: グループの中を整列し、矢印は左→右に流す
- **タスク**: ノートの中で `- [ ] 文` と書いた行がチェックリストになる。本文とタスクは 1 枚の入力欄で、カーソルで行き来して書ける
- **期限**: 着手予定日と完了予定日を付けると、ノートの下に期間・残り日数・経過率のバーが出る。期限が近いとオレンジ、過ぎると赤、タスクを全部終えると灰色。着手するまでは「着手する」ボタンが出て、予定日を過ぎても未着手ならオレンジで知らせる（タスクを 1 つ済みにしても着手扱い）。右クリックの「期限を設定…」か、日付の行・付箋のカレンダーボタンでカレンダーから選ぶ
- **紐付け**: GitHub の Issue / PR（状態を色で表示）、ローカルフォルダ、herdr のターミナル、URL
- **ノートから作業を始める**: 右クリックで work-notes の件を作る・プロジェクトのフォルダ（リポジトリ）を紐付ける・そのフォルダで herdr の space を作る
- **work-notes のカード**: [work-notes](https://github.com/hashrock/work-notes) の `task.json` 1 つがカード 1 枚になる。フォルダをボードにドロップするか `fusen add --card <フォルダ>` で置くと、件名・status・本文・やること・next・記録・リンクが出て、エージェントが書き換えるたびに追従する。ダブルクリックで件名・本文・やることを編集でき、やることはクリックで済みに、status は右クリックで変えられる（task.json に書く）。期限・着手・プロジェクトの紐付け・herdr の space・タスクの追加・付箋での編集もノートと同じに使え、期限とプロジェクトは task.json の `due` `start` `project` に、未着手は status `planned` で持つ。右クリックの「カードを分割…」か `fusen split` で、選んだやることを新しい件の 2 枚目のカードに移して矢印でつなぐ
- **デスクトップの付箋**: ノートをピン留めすると、デスクトップに出たままになる（全デスクトップ・最前面も可）
- **複数の図をタブで**: 図は 1 つの JSON ファイル。⌘T 新規、⌘O で開く、⌘S 保存、⇧⌘S 別名で保存、ドロップでも開ける。
  default ボード（`~/.fusen/boards/default.json`）だけは自動保存。ほかは一般的なエディタと同じで、新規は保存するまでファイルが無く、
  未保存の変更があればタブに ● が付き、閉じる・終了するときに保存するか聞く
- **CLI**: `fusen` コマンドで図を読み書き。`fusen --skill` がエージェント向けの使い方を出す

## 操作

| 操作 | |
|---|---|
| 背景をドラッグ | 範囲選択（⇧ / ⌘ で今の選択に足す） |
| クリック / ⇧・⌘ + クリック | 選択 / 選択に足す・外す |
| ⌘A / Esc | すべて選択 / 選択を外す |
| 中クリックでドラッグ | パン（トラックパッドは 2 本指スクロール） |
| ホイール / ピンチ / ⌘0 | ズーム / ズーム / 100% に戻す |
| 背景をダブルクリック / ⌘N | ノートを追加 |
| ノートをダブルクリック | 編集（本文とタスクを 1 枚で。Esc / ⌘Enter / 外をクリックで確定） |
| 編集中に `- [ ] 文` | タスク（Enter で次のタスク、空のタスクで Enter / Backspace でやめる。`[ ]` をクリックで済みに） |
| 接続点（上下左右の●）をドラッグ | 別のブロックへ矢印を引く |
| 矢印をクリック / ダブルクリック | 選択（Delete で削除、右クリックでラベル・向きの反転・削除）/ ラベルを編集 |
| グループのタイトルをドラッグ | グループを中身ごと移動 |
| グループの中をダブルクリック | そこにノートを追加 |
| ⌘G / ⇧⌘N | 選択をグループで囲む / 新しいグループ |
| ⌘L | タスクの行を足す |
| ⇧⌘P | デスクトップにピン留め（付箋の × で外す） |
| 付箋 | クリックしてそのまま書ける。右上のボタンでボードのそのノートを開く |
| ⇧⌘L / ⌥⌘S | 自動レイアウト / アウトラインの表示切り替え |
| Delete / ⌘⌫ | 削除 |
| 右クリック | 色・リンク・タスク・グループ化などのメニュー |

## CLI

アプリの「設定… > コマンドライン」から `~/.local/bin/fusen` にインストールできる。
動詞は 10。対象は ID（ブロック・タスク・矢印・リンク共通）か、ブロックの名前で指す。

```sh
fusen ls                                  # 図の一覧と、アプリで開いているドキュメント
fusen show                                # アウトライン（apply にそのまま渡せる）
fusen apply < outline.md                  # アウトラインで作成・更新（座標は自動）
fusen add "キャッシュ" --in バックエンド     # --in がノートならタスクになる
fusen add --card ~/work-notes/2026-11-28-fix-login   # work-notes の件をカードとして置く
fusen set 認証 --done                      # ブロック・タスク・矢印・リンクどれでも
fusen rm <ref>... [--deep]
fusen connect Web API --label 呼ぶ
fusen set 認証 --project ~/code/app       # 作業するリポジトリを紐付け
fusen set 認証 --due 12/20 --start 11/25  # 期限と着手予定日（省くと今日。外すのは --due false）
fusen set 認証 --started                  # 着手した（取り消すのは --started false）
fusen new work-note 認証                  # ノートから work-notes の件を作ってリンク
fusen new space 認証                      # 紐付けたフォルダで herdr の space を作る
fusen split <カード> --todos 6 --title "[publish] …"   # やることを新しい件のカードに分けて矢印でつなぐ
fusen layout [<group>]
fusen --skill                             # エージェント向けの使い方
```

アウトラインの書き方:

```markdown
- バックエンド/
  - API {color=blue}
    - [ ] 認証
    - → DB "読み書き"
    - link: owner/repo#12
  - DB
```

箇条書きの入れ子が所属、末尾 `/` がグループ、`[ ]` がタスク、`→` が矢印、`link:` がリンク。
`fusen show` の出力には `{id=…}` が付き、直して `apply` し直せる。

全コマンド `--board` で図を選ぶ: ID（`~/.fusen/boards/<id>.json`）か JSON ファイルのパス。
アプリは図のファイルを監視していて、CLI での変更はすぐ画面に出る。

## 開発

```
Sources/
  FusenCore/   モデル・JSON 保存・レイアウト・アウトライン・操作（アプリと CLI で共有）
  FusenApp/    SwiftUI のアプリ本体と付箋ウィンドウ（NSPanel）
  FusenCLI/    CLI `fusen`
```

```sh
swift run FusenApp       # 開発用に起動
swift test
./scripts/bundle.sh      # build/Fusen.app を作る
./scripts/install.sh     # 上に加えて ~/.local/bin/fusen をリンク
```

データは図ごとの JSON ファイル。新規作成したものは `~/.fusen/boards/<id>.json`（`FUSEN_HOME` で変更可）。
開いているタブの一覧は `~/.fusen/open.json` に書き出され、`fusen ls` に出る。

### リリース

```sh
scripts/release.sh               # ユニバーサルビルド → Developer ID 署名 → 公証 → staple → dist/Fusen-<版>.zip
scripts/release.sh --no-notarize # 署名と zip だけ
```

版は `Sources/FusenCLI/main.swift` の `fusenVersion`。公証はキーチェーンのプロファイル
（既定 `nanovid`、`NOTARY_PROFILE` で変更）を使う。
