let helpText = """
fusen: 付箋つきブロック図（Fusen）を操作する。引数なしでアプリを開く。

Usage:
  fusen                                  アプリを開く
  fusen ls                               ボード一覧
  fusen show [--json]                    ボードの中身（IDつき）
  fusen add <text> [--color c] [--x n --y n] [--w n --h n] [--pin]
  fusen set <id> [--text t] [--color c] [--x n] [--y n] [--w n] [--h n]
                 [--pin [true|false]] [--top [true|false]]
  fusen rm <id>                          ブロックと、つながる矢印を削除
  fusen group <title> [id...]            グループ（枠）を追加。id を渡すとそれらを囲む
  fusen task add <id> <text>             ノートにタスクを追加
  fusen task done|undone|rm <id> <task-id>
  fusen connect <from> <to> [--label l] [--from-side s] [--to-side s]
                                         矢印を追加（s: top/right/bottom/left、省略時は自動）
  fusen disconnect <edge-id> | <from> <to>
  fusen link <id> <github|folder|herdr|url> <target> [--title t]
  fusen unlink <id> <link-id>
  fusen mcp                              MCP サーバー（stdio）
  fusen --skill                          Agent Skill: エージェント向けの使い方
  fusen --version

すべてのコマンドは --board でボードを選べる（既定 default）。ID（~/.fusen/boards/<id>.json）か、
図の JSON ファイルのパスを渡す。アプリで開いているドキュメントのパスは fusen ls で分かる。
起動中のアプリは変更を即反映する。
"""

let skillText = #"""
# fusen: 付箋つきブロック図

Fusen は macOS の付箋アプリ兼ブロック図エディタ。ボード上のブロック（付箋）を矢印でつなぐ。
ブロックを pin すると、その人のデスクトップに付箋として表示される。
図は 1 つの JSON ファイル。アプリはタブで複数の図を開ける。CLI・MCP・アプリは同じファイルを
読み書きし、起動中のアプリは変更をすぐ画面に反映する。アプリが起動していなくても CLI は使える。
全コマンドは `--board` で図を選ぶ: ID（`~/.fusen/boards/<id>.json`）か JSON ファイルのパス。
省略時は `default`。本人が「今開いている図」と言ったら `fusen ls` でパスを確かめる。

## 見てから触る

```sh
fusen ls              # ボード一覧と、アプリで開いているドキュメントのパス
fusen show --board ~/notes/plan.json
fusen show            # ブロック・タスク・リンク・矢印を ID つきで（グループの中身は字下げ）
fusen show --json     # 座標や付箋の位置まで含む生データ
```

ブロック・矢印・リンクは 8 桁の ID で指定する。推測せず `show` で確かめる。
引数なしの `fusen` はアプリを開いて前面に出す。頼まれない限り実行しない。

## ブロック

```sh
fusen add "API 設計" --color blue
fusen add "レビュー待ち" --x 400 --y 80 --w 200 --h 120
fusen set <id> --text "API 設計（済）" --color green
fusen rm <id>         # つながる矢印も消える
```

- 座標はボード上の左上基準（px）。省略すると最後のブロックの右隣に置く。既定サイズは 160x100。
- 図を組むときは重ならないよう、横に並べるなら x を 200 ずつ、縦なら y を 140 ずつずらす。
- 色: yellow（既定） pink blue green purple gray。状態を色で表すと見やすい
  （例: 進行中 blue、完了 green、ブロック中 pink）。
- 改行を入れるときは `$'1行目\n2行目'`。

## グループ（包含関係）

```sh
fusen group "フロントエンド" <id> <id>        # それらを囲む枠を作る
fusen group "未分類" --x 0 --y 400 --w 400 --h 300
fusen set <group-id> --text "新しい名前"
```

グループはタイトル付きの枠。枠の中にある要素がそのグループに含まれる（位置で決まる）。
入れ子にでき、アプリでグループを動かすと中身も動く。中に足すときは枠内の座標に add する。
`fusen rm <group-id>` は枠だけ消して中身は残す。グループも矢印でつなげる。

## タスク

```sh
fusen task add <id> "テストを書く"
fusen task done <id> <task-id>       # 完了。undone で戻す、rm で削除
```

タスクはノートの中のチェックリスト。`show` に `[x]` / `[ ]` とタスク ID が出る。

## 矢印

```sh
fusen connect <from> <to> --label "次"
fusen connect <from> <to> --from-side bottom --to-side top   # 縦につなぐ
fusen disconnect <edge-id>        # または fusen disconnect <from> <to>
```

矢印はブロックの上下左右の接続点どうしを曲線で結ぶ。辺（top/right/bottom/left）を省略すると
位置関係から自動で選ぶ。既存の接続に connect し直すと辺・ラベルを更新できる。

## 紐付け

```sh
fusen link <id> github owner/repo#12          # Issue / PR の URL でも可
fusen link <id> folder ~/worknotes/<pj>
fusen link <id> herdr <terminal>              # hc のターミナル名 / ID
fusen link <id> url https://example.com --title "仕様"
fusen unlink <id> <link-id>
```

AI の作業メモは `~/worknotes/<pj>` に置かれている。作業に対応するブロックにはそのフォルダや
PR を紐付けておくと、本人がクリックで開ける。

## デスクトップの付箋（pin）

```sh
fusen set <id> --pin              # デスクトップに出す
fusen set <id> --pin --top        # 常に最前面
fusen set <id> --pin false        # 外す（ブロックはボードに残る）
```

pin した付箋は本人の画面に直接出る。頼まれたとき、または本人が今すぐ見るべきもの
（レビュー依頼、判断待ち、作業がブロックしている等）だけにし、片付いたら外す。
`--top` はさらに強い割り込みなので、明示的に頼まれたときだけ使う。

## MCP

同じ操作は MCP でもできる（`claude mcp add fusen -- fusen mcp`）。
ツール: list_boards read_board add_block update_block delete_block add_group add_task update_task remove_task
connect disconnect add_link remove_link
"""#
