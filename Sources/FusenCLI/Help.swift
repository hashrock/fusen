let helpText = """
fusen: 付箋つきブロック図（Fusen）を操作する。引数なしでアプリを開く。

Usage:
  fusen ls                         図の一覧と、アプリで開いているドキュメント
  fusen show [--json]              図をアウトラインで（apply にそのまま渡せる）
  fusen apply [file|-] [--into g]  アウトラインを反映（作成・更新。省略時は標準入力）
  fusen add <text> [--in p] [--group] [--color c] [--pin] [--at x,y] [--size w,h]
  fusen add --card <work-notes のフォルダ> [--in g]   task.json 1 つをカードとして置く
  fusen set <ref>... [--text t] [--in g|/] [--color c] [--pin [false]] [--top [false]]
                     [--done [false]] [--label l] [--link 先] [--project フォルダ|false]
                     [--due 日付|false] [--start 日付] [--started [日付|false]]
                     [--at x,y] [--size w,h]
  fusen rm <ref>... [--deep]       ブロック・タスク・矢印・リンクを消す
  fusen connect <from> <to> [--label l] [--sides right,left]
  fusen new work-note <ref> [--slug s]   ノートから work-notes の件を作ってリンクする
  fusen new space <ref>            紐付けたプロジェクトのフォルダで herdr の space を作る
  fusen split <カード> --todos 2,3 --title 件名 [--slug s]
                                   カードのやることを新しい work-notes の件に移し、2 枚目のカードを矢印でつなぐ
  fusen layout [<group>]           自動レイアウト（省略で図全体）
  fusen --skill                    Agent Skill: エージェント向けの使い方

<ref> は ID（ブロック・タスク・矢印・リンク共通）か、ブロックの名前。
--in の先がグループならその中に、ノートならタスクとして追加する。
全コマンド --board で図を選ぶ: ID（~/.fusen/boards/<id>.json）か JSON ファイルのパス。既定 default。
"""

let skillText = #"""
# fusen: 付箋つきブロック図

Fusen は macOS の付箋アプリ兼ブロック図エディタ。図は 1 つの JSON ファイルで、ノート（付箋）・
グループ（ノートやグループを入れる枠）・タスク（ノートの中のチェックリスト）・矢印・リンクからなる。
ノートを pin すると本人のデスクトップに付箋として表示される。
CLI とアプリは同じファイルを読み書きし、起動中のアプリは変更をすぐ反映する。
ただし default 以外のドキュメントは、アプリで保存していない変更があると上書きせず、どちらを残すかを本人に聞く。
保存していない新規ドキュメント（無題）はファイルが無いので CLI からは見えない。

全コマンドは `--board` で図を選ぶ: ID（`~/.fusen/boards/<id>.json`）か JSON ファイルのパス。省略時は
`default`。本人が「今開いている図」と言ったら `fusen ls` でパスを確かめる。

## 読む

```sh
fusen ls
fusen show                 # アウトライン（各要素に {id=…}）
fusen show --json          # 座標や付箋の位置まで含む生データ
```

## 図を作る・直す: apply

まとめて作るときは `apply` に Markdown のアウトラインを渡す。座標は書かなくてよい（自動で並ぶ）。

```sh
fusen apply <<'EOF'
- バックエンド/
  - API {color=blue}
    - [ ] 認証
    - [x] レート制限
    - → DB "読み書き"
    - link: owner/repo#12
  - DB
- Web
  - → API
EOF
```

- 箇条書きの入れ子が所属（字下げ 2 スペース）。末尾 `/` の項目はグループ（子にノートを持つ項目も
  グループになる）。グループは入れ子にできる。
- ノートの下の `- [ ] 文` / `- [x] 文` はタスク、`- → 先 "ラベル"` は矢印、`- link: 先` はリンク。
  矢印の先は名前か `#id`。リンク先は URL・パス・`owner/repo#123`・`herdr:ターミナル名`。
- 末尾の `{…}` は属性: `id=…` `color=yellow|pink|blue|green|purple|gray` `pin` `top`
  `due=2026-12-20` `start=2026-11-25` `started=2026-11-26`（期限・着手予定日・着手した日。`due=` で外す）。
- `{id=…}` のある行は既存の要素を更新・移動し、ない行は新しく作る。書かれていない要素は消えない。
  なので `fusen show` の出力を直して `apply` し直せる（消すときは `rm`）。
- 既存のグループの中に足すときは `--into <グループ>`、またはそのグループの行（id 付き）の下に書く。
- 新しく入った要素だけ配置が決まる。全体を並べ直すなら `fusen layout`。

## 1 つずつ直す

```sh
fusen add "キャッシュ" --in バックエンド       # グループの中に追加（--in がノートならタスクになる）
fusen add "テストを書く" --in API              # API のタスク
fusen set <ref> --done                         # タスクを完了（--done false で戻す）
fusen set <ref> --text "新しい名前" --color green
fusen set <ref> <ref> --in フロント            # 別のグループへ移す（トップレベルへは --in /）
fusen set <ref> --link ~/work-notes/<dir>      # リンクを追加
fusen set <ref> --project ~/code/app           # 作業するプロジェクト（リポジトリ）を紐付け（外すのは false）
fusen set <ref> --due 12/20 [--start 11/25]   # 期限と着手予定日（省くと今日。外すのは --due false）
fusen set <ref> --started                      # 着手した（今日。取り消すのは --started false）
fusen connect Web API --label "呼ぶ"           # 矢印（同じ向きがあればラベル更新）
fusen rm <ref>...                              # 何でも消せる。グループは中身を残す（--deep で中身ごと）
fusen layout [<group>]
```

日付は `2026-12-20`・`12/20`・`+7`（7 日後）・`today` で書ける。期限のあるノートには
着手予定日からの経過率と残り日数が出て、期限が近いとオレンジ、過ぎると赤、タスクを全部終えると灰色になる。
着手するまでは「着手する」ボタンが出て、予定日を過ぎても未着手ならオレンジで知らせる。タスクを 1 つ済みにすると着手扱い。

`<ref>` は `show` の `{id=…}` の値か、ノート・グループの名前（同名が複数あるときは ID）。

## work-notes のカード

AI の作業メモは `~/work-notes/YYYY-MM-DD-<slug>`（`WORK_NOTES_DIR` があればその下）に置かれている。
その `task.json` 1 つがカード 1 枚になる。

```sh
fusen add --card "$(work-notes path fix-login)" [--in <グループ>]
```

カードには task.json の title・status・body・todos・next・記録・links が出て、task.json が書き換わる
たびに追従する。エージェントが中身を変えるのは work-notes の CLI（`work-notes next/todo/check/body/link/status`）。
アプリでは本人がカードをダブルクリックして件名・本文・やることを直したり、やることを済みにしたりできる（task.json に書く）。
カードへの `set --due / --start / --started / --project` も task.json（due・start・project、着手は status の planned → active）に書く。`show` ではカードが `- card: <フォルダ> "件名"` と、その下の `> status · todos · next`
の行で出る。アウトラインでも `- card: <フォルダ>` と書けば置ける（矢印は `→` を子に書く）。

1 枚のカードを 2 枚に分けるときは `split`。選んだやること（1 から数えた番号）だけを持つ work-notes の件と
カードを作り、元のカードの右に置いて矢印でつなぐ。元の task.json からそのやることは消える。

```sh
fusen split <カード> --todos 6 --title "[publish] …" [--slug publish-x]
```

既存のノートに要約 1 行を出すだけなら `fusen set <ref> --link <フォルダ>`。

## ノートから作業を始める

```sh
fusen new work-note <ref> [--slug fix-login]   # 1 行目を件名、残りを本文に work-notes の件を作り、ノートにリンク
fusen set <ref> --project ~/code/app           # 作業するリポジトリを紐付ける（ノートに 1 つ）
fusen new space <ref>                          # そのフォルダで herdr の space を作り、ターミナルをノートにリンク
```

`new space` は本人の herdr のウィンドウに space が出るので、頼まれたときだけ使う。
アウトラインではプロジェクトは `- link: project:<フォルダ>` と書く。

## デスクトップの付箋（pin）

```sh
fusen set <ref> --pin              # デスクトップに出す
fusen set <ref> --top              # 常に最前面
fusen set <ref> --pin false        # 外す（ノートは図に残る）
```

pin した付箋は本人の画面に直接出る。頼まれたとき、または本人が今すぐ見るべきもの
（レビュー依頼、判断待ち、作業がブロックしている等）だけにし、片付いたら外す。
`--top` はさらに強い割り込みなので、明示的に頼まれたときだけ使う。

"""#
