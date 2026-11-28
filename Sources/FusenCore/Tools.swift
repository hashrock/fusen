import CoreGraphics
import Foundation

// CLI と MCP で共有する操作。どちらも同じ 8 つの動詞を持つ:
//   ls（list_boards） show（read_board） apply（apply_outline） add set rm（remove） connect layout
// 対象は ID（ブロック・タスク・矢印・リンク共通）か、ブロックの名前で指す。
// 引数は JSON 由来（NSNumber / Bool / 配列）でも CLI 由来（文字列）でも受け付ける。

public struct ToolError: Error, LocalizedError {
    public let message: String
    public init(_ message: String) { self.message = message }
    public var errorDescription: String? { message }
}

public struct Args {
    public let raw: [String: Any]

    public init(raw: [String: Any]) { self.raw = raw }

    public func string(_ key: String) -> String? { raw[key] as? String }

    /// 配列、またはカンマ区切りの文字列
    public func strings(_ key: String) -> [String] {
        if let a = raw[key] as? [Any] { return a.compactMap { $0 as? String } }
        if let s = raw[key] as? String {
            return s.split(separator: ",").map { $0.trimmingCharacters(in: .whitespaces) }.filter { !$0.isEmpty }
        }
        return []
    }

    public func bool(_ key: String) throws -> Bool? {
        guard let v = raw[key] else { return nil }
        if let b = v as? Bool { return b }
        switch (v as? String)?.lowercased() {
        case "true", "yes", "1", "on", "": return true
        case "false", "no", "0", "off": return false
        default: throw ToolError("\(key) は true / false で指定してください")
        }
    }

    /// "x,y" か [x, y]
    public func pair(_ key: String) throws -> (Double, Double)? {
        guard raw[key] != nil else { return nil }
        let parts: [Double?]
        if let a = raw[key] as? [Any] {
            parts = a.map { ($0 as? NSNumber)?.doubleValue }
        } else if let s = raw[key] as? String {
            parts = s.split(separator: ",").map { Double($0.trimmingCharacters(in: .whitespaces)) }
        } else {
            parts = []
        }
        guard parts.count == 2, let a = parts[0], let b = parts[1] else {
            throw ToolError("\(key) は \"数,数\" で指定してください")
        }
        return (a, b)
    }

    public var board: String { string("board") ?? "default" }

    public func require(_ key: String) throws -> String {
        guard let v = string(key), !v.isEmpty else { throw ToolError("引数 \(key) が必要です") }
        return v
    }

    public func color() throws -> BlockColor? {
        guard let s = string("color") else { return nil }
        guard let c = BlockColor(rawValue: s) else {
            throw ToolError("color は \(BlockColor.allCases.map(\.rawValue).joined(separator: ", ")) のいずれか")
        }
        return c
    }

    public func sides() throws -> (Side?, Side?) {
        let s = strings("sides")
        guard !s.isEmpty else { return (nil, nil) }
        guard s.count == 2 else { throw ToolError("sides は \"出る辺,入る辺\"（例 right,left）") }
        func side(_ v: String) throws -> Side? {
            if v == "auto" || v == "-" { return nil }
            guard let x = Side(rawValue: v) else { throw ToolError("辺は top / right / bottom / left / auto") }
            return x
        }
        return (try side(s[0]), try side(s[1]))
    }
}

public enum Tools {
    // MARK: 定義（MCP の tools/list）

    public static var definitions: [[String: Any]] {
        let board: [String: Any] = ["type": "string", "description": "図の指定: ボードID（~/.fusen/boards）か JSON ファイルの絶対パス。省略時 default"]
        let color: [String: Any] = ["type": "string", "enum": BlockColor.allCases.map(\.rawValue)]
        let refs: [String: Any] = ["type": "array", "items": ["type": "string"], "description": "対象の ID か名前（複数可）"]
        let pair: [String: Any] = ["type": "array", "items": ["type": "number"], "minItems": 2, "maxItems": 2]
        func str(_ d: String) -> [String: Any] { ["type": "string", "description": d] }
        func bool(_ d: String) -> [String: Any] { ["type": "boolean", "description": d] }

        return [
            tool("list_boards", "図の一覧と、アプリで開いているドキュメント（パス）を返す。", [:]),
            tool("read_board", "図をアウトライン（apply_outline にそのまま渡せる Markdown）で返す。json なら座標まで含む生データ。", [
                "board": board,
                "format": ["type": "string", "enum": ["outline", "json"], "description": "既定 outline"],
            ]),
            tool("apply_outline", """
                Markdown のアウトラインを図に反映する。図をまとめて作るときはこれを使う。
                書式: 箇条書きの入れ子が所属（字下げ2スペース）。末尾 / か、子にノートを持つ項目はグループ。
                `- [ ] 文` `- [x] 文` はタスク、`- → 名前 "ラベル"` は矢印（先は名前か #id）、`- link: URL/パス/owner/repo#1/herdr:名前` はリンク。
                末尾 {id=… color=blue pin} は属性。id 付きは既存の要素を更新・移動し、id なしは新しく作る。書かれていない要素は消さない。
                座標は新しく入った要素だけ自動で決まる。
                """, [
                "board": board,
                "outline": str("Markdown アウトライン"),
                "into": str("このグループ（ID か名前）の中に入れる"),
            ], required: ["outline"]),
            tool("add", "要素を1つ追加して ID を返す。in がグループならその中、ノートならタスクとして追加。座標は省略すると自動。", [
                "board": board,
                "text": str("本文・タイトル・タスク"),
                "in": str("親（グループかノート）の ID か名前"),
                "group": bool("グループとして作る"),
                "color": color,
                "pinned": bool("デスクトップに付箋として表示"),
                "at": pair, "size": pair,
            ], required: ["text"]),
            tool("set", "要素を変更する。ブロック: text color pinned always_on_top in at size link。タスク: text done。矢印: label。", [
                "board": board,
                "refs": refs,
                "text": str("本文・タイトル"),
                "in": str("移動先のグループ（ID か名前）。トップレベルへは \"/\""),
                "color": color,
                "pinned": bool("デスクトップに付箋として表示"),
                "always_on_top": bool("付箋を最前面に"),
                "done": bool("タスクの完了"),
                "label": str("矢印のラベル"),
                "link": str("リンクを追加: URL・パス・owner/repo#123・herdr:名前"),
                "at": pair, "size": pair,
            ], required: ["refs"]),
            tool("remove", "要素を消す（ブロック・タスク・矢印・リンク）。グループは中身を残す（deep で中身ごと）。", [
                "board": board, "refs": refs, "deep": bool("グループの中身も消す"),
            ], required: ["refs"]),
            tool("connect", "矢印を引く（同じ向きの矢印が既にあれば更新）。", [
                "board": board,
                "from": str("始点の ID か名前"), "to": str("終点の ID か名前"),
                "label": str("ラベル"),
                "sides": ["type": "array", "items": ["type": "string", "enum": Side.allCases.map(\.rawValue) + ["auto"]],
                          "description": "[出る辺, 入る辺]。省略時は自動"],
            ], required: ["from", "to"]),
            tool("layout", "自動レイアウトで並べ直す。ref がグループならその中だけ、省略で図全体。", [
                "board": board, "ref": str("グループの ID か名前"),
            ]),
        ]
    }

    private static func tool(_ name: String, _ description: String, _ props: [String: Any], required: [String] = []) -> [String: Any] {
        ["name": name, "description": description,
         "inputSchema": ["type": "object", "properties": props, "required": required]]
    }

    // MARK: 実行

    public static func call(_ name: String, _ a: Args, store: BoardStore) throws -> String {
        switch name {
        case "list_boards":
            var lines = store.listBoardIDs().map { id -> String in
                guard let b = try? store.load(id) else { return id }
                return "\(id)\t\(b.name)\t\(b.blocks.count) blocks"
            }
            if lines.isEmpty { lines = ["（ボードなし。default は初回操作時に作られる）"] }
            let open = store.openDocuments()
            if !open.isEmpty {
                lines.append("")
                lines.append("アプリで開いているドキュメント（board にパスを渡す）:")
                lines += open.map { "\($0.path)\t\($0.name)" }
            }
            return lines.joined(separator: "\n")

        case "read_board":
            let b = try store.loadOrCreate(at: store.url(for: a.board))
            if a.string("format") == "json" {
                return String(decoding: try BoardStore.encode(b), as: UTF8.self)
            }
            return Outline.render(b)

        case "apply_outline":
            let items = try Outline.parse(try a.require("outline"))
            guard !items.isEmpty else { throw ToolError("箇条書きの行がありません（- で始まる行を書く）") }
            let summary = try store.update(a.board) { b -> Outline.Summary in
                let into = try a.string("into").map { try b.resolveBlock($0) }
                return try Outline.apply(items, to: &b, into: into)
            }
            return summary.description + (summary.created.isEmpty ? "" : "\nnew: " + summary.created.joined(separator: " "))

        case "add":
            let text = a.string("text") ?? ""
            let asGroup = try a.bool("group") ?? false
            let color = try a.color()
            let at = try a.pair("at"), size = try a.pair("size")
            let pinned = try a.bool("pinned")
            return try store.update(a.board) { b -> String in
                let parent = try a.string("in").map { try b.resolveBlock($0) }
                if let p = parent, b.block(p)?.isGroup == false {
                    // ノートの中 = タスク
                    if asGroup { throw ToolError("ノートの中にグループは作れません") }
                    guard let t = b.addTask(text, to: p) else { throw ToolError("タスクを追加できません") }
                    return "added task \(t.id)"
                }
                var blk = Block(text: text, color: color ?? (asGroup ? .gray : .yellow),
                                kind: asGroup ? .group : .note, parent: parent)
                if asGroup { blk.width = Layout.emptyGroup.width; blk.height = Layout.emptyGroup.height }
                if let (w, h) = size { blk.width = w; blk.height = h }
                if let pinned { blk.pinned = pinned }
                if let (x, y) = at {
                    blk.x = x; blk.y = y
                    b.blocks.append(blk)
                } else if parent == nil {
                    let pos = b.nextFreePosition()
                    blk.x = pos.x; blk.y = pos.y
                    b.blocks.append(blk)
                } else {
                    b.blocks.append(blk)
                    Layout.place(&b, ids: [blk.id], in: parent)
                }
                return "added \(asGroup ? "group" : "note") \(blk.id)"
            }

        case "set":
            let refs = a.strings("refs")
            guard !refs.isEmpty else { throw ToolError("対象（refs）を指定してください") }
            let color = try a.color()
            let at = try a.pair("at"), size = try a.pair("size")
            let pinned = try a.bool("pinned"), top = try a.bool("always_on_top"), done = try a.bool("done")
            let text = a.string("text"), label = a.string("label"), link = a.string("link"), into = a.string("in")
            return try store.update(a.board) { b -> String in
                let target: String?? = try into.map { $0 == "/" || $0 == "root" ? nil : try b.resolveBlock($0) }
                var moved: [String] = []
                var done_: [String] = []
                for ref in refs {
                    switch try b.resolve(ref) {
                    case .block(let id):
                        guard let i = b.index(of: id) else { continue }
                        if done != nil || label != nil { throw ToolError("\(ref) はブロックです（done はタスク、label は矢印に使う）") }
                        if let text { b.blocks[i].text = text }
                        if let color { b.blocks[i].color = color }
                        if let pinned { b.blocks[i].pinned = pinned }
                        if let top { b.blocks[i].alwaysOnTop = top }
                        if let (x, y) = at { Layout.shift(&b, id, dx: x - b.blocks[i].x, dy: y - b.blocks[i].y) }
                        if let (w, h) = size, let j = b.index(of: id) { b.blocks[j].width = w; b.blocks[j].height = h }
                        if let link, let j = b.index(of: id) {
                            b.blocks[j].links.append(BlockLink(kind: .detect(link), target: BlockLink.Kind.normalize(link)))
                        }
                        if let target {
                            if b.parentGroup(of: id)?.id != target {
                                guard b.setParent(id, to: target) else {
                                    throw ToolError("\(ref) をそこには入れられません（自分の中には入れられない）")
                                }
                                moved.append(id)
                            }
                        }
                        done_.append(id)
                    case .task(let blockID, let taskID):
                        guard let i = b.index(of: blockID), let j = b.blocks[i].tasks.firstIndex(where: { $0.id == taskID }) else { continue }
                        if let text { b.blocks[i].tasks[j].text = text }
                        if let done { b.blocks[i].tasks[j].done = done }
                        done_.append(taskID)
                    case .edge(let id):
                        guard let i = b.edges.firstIndex(where: { $0.id == id }) else { continue }
                        if let l = label ?? text { b.edges[i].label = l.isEmpty ? nil : l }
                        done_.append(id)
                    case .link(let blockID, let linkID):
                        guard let i = b.index(of: blockID), let j = b.blocks[i].links.firstIndex(where: { $0.id == linkID }) else { continue }
                        if let t = text { b.blocks[i].links[j].title = t }
                        done_.append(linkID)
                    }
                }
                if let target, !moved.isEmpty {
                    if at == nil {
                        Layout.place(&b, ids: moved, in: target)
                    }
                }
                return "updated \(done_.joined(separator: " "))"
            }

        case "remove":
            let refs = a.strings("refs")
            guard !refs.isEmpty else { throw ToolError("対象（refs）を指定してください") }
            let deep = try a.bool("deep") ?? false
            return try store.update(a.board) { b -> String in
                var removed: [String] = []
                for ref in refs {
                    switch try b.resolve(ref) {
                    case .block(let id):
                        if deep { b.removeBlockDeep(id) } else { b.removeBlock(id) }
                        removed.append(id)
                    case .task(let blockID, let taskID):
                        b.removeTask(taskID, from: blockID)
                        removed.append(taskID)
                    case .edge(let id):
                        b.edges.removeAll { $0.id == id }
                        removed.append(id)
                    case .link(let blockID, let linkID):
                        if let i = b.index(of: blockID) { b.blocks[i].links.removeAll { $0.id == linkID } }
                        removed.append(linkID)
                    }
                }
                return "removed \(removed.joined(separator: " "))"
            }

        case "connect":
            let (fs, ts) = try a.sides()
            return try store.update(a.board) { b -> String in
                let from = try b.resolveBlock(try a.require("from")), to = try b.resolveBlock(try a.require("to"))
                guard let e = b.connect(from, to, label: a.string("label"), fromSide: fs, toSide: ts) else {
                    throw ToolError("自分自身には矢印を引けません")
                }
                return "connected \(from) → \(to) (edge \(e.id))"
            }

        case "layout":
            return try store.update(a.board) { b -> String in
                let target = try a.string("ref").map { try b.resolveBlock($0) }
                if let t = target, b.block(t)?.isGroup != true { throw ToolError("layout の対象はグループです") }
                Layout.layout(&b, container: target)
                return target.map { "laid out \($0)" } ?? "laid out board"
            }

        default:
            throw ToolError("unknown tool: \(name)")
        }
    }
}
