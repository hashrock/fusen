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
  fusen connect <from> <to> [--label l] [--from-side s] [--to-side s]
                                         矢印を追加（s: top/right/bottom/left、省略時は自動）
  fusen disconnect <edge-id> | <from> <to>
  fusen link <id> <github|folder|herdr|url> <target> [--title t]
  fusen unlink <id> <link-id>
  fusen mcp                              MCP サーバー（stdio）
  fusen --skill                          Agent Skill: エージェント向けの使い方
  fusen --version

すべてのコマンドは --board <id> でボードを選べる（既定 default）。
データ: ~/.fusen/boards/<id>.json（FUSEN_HOME で変更）。起動中のアプリは変更を即反映する。
"""

let skillText = #"""
# fusen: 付箋つきブロック図

Fusen は macOS の付箋アプリ兼ブロック図エディタ。ボード上のブロック（付箋）を矢印でつなぐ。
ブロックを pin すると、その人のデスクトップに付箋として表示される。
データは `~/.fusen/boards/<board>.json`（`FUSEN_HOME` で変更）。CLI・MCP・アプリは同じファイルを
読み書きし、起動中のアプリは変更をすぐ画面に反映する。アプリが起動していなくても CLI は使える。
全コマンドは `--board <id>` でボードを選べる（既定 `default`）。

## 見てから触る

```sh
fusen ls              # ボード一覧
fusen show            # ブロック・リンク・矢印を ID つきで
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
ツール: list_boards read_board add_block update_block delete_block connect disconnect add_link remove_link
"""#
