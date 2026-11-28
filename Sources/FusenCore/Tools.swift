import Foundation

// CLI（fusen add など）と MCP（tools/call）で共有する操作。
// 引数は JSON 由来（NSNumber / Bool）でも CLI 由来（文字列）でも受け付ける。

public struct ToolError: Error, LocalizedError {
    public let message: String
    public init(_ message: String) { self.message = message }
    public var errorDescription: String? { message }
}

public struct Args {
    public let raw: [String: Any]

    public init(raw: [String: Any]) { self.raw = raw }

    public func string(_ key: String) -> String? { raw[key] as? String }

    public func double(_ key: String) throws -> Double? {
        guard let v = raw[key] else { return nil }
        if let n = v as? NSNumber { return n.doubleValue }
        if let s = v as? String, let d = Double(s) { return d }
        throw ToolError("\(key) は数値で指定してください")
    }

    public func bool(_ key: String) throws -> Bool? {
        guard let v = raw[key] else { return nil }
        if let b = v as? Bool { return b }
        switch (v as? String)?.lowercased() {
        case "true", "yes", "1", "on": return true
        case "false", "no", "0", "off": return false
        default: throw ToolError("\(key) は true / false で指定してください")
        }
    }

    public var board: String { string("board") ?? "default" }

    public func require(_ key: String) throws -> String {
        guard let v = string(key), !v.isEmpty else { throw ToolError("引数 \(key) が必要です") }
        return v
    }

    public func side(_ key: String) throws -> Side? {
        guard let s = string(key) else { return nil }
        guard let v = Side(rawValue: s) else {
            throw ToolError("\(key) は \(Side.allCases.map(\.rawValue).joined(separator: ", ")) のいずれか")
        }
        return v
    }

    public func color() throws -> BlockColor? {
        guard let s = string("color") else { return nil }
        guard let c = BlockColor(rawValue: s) else {
            throw ToolError("color は \(BlockColor.allCases.map(\.rawValue).joined(separator: ", ")) のいずれか")
        }
        return c
    }
}

public enum Tools {
    // MARK: 定義（MCP の tools/list）

    public static var definitions: [[String: Any]] {
        let board: [String: Any] = ["type": "string", "description": "ボードID（~/.fusen/boards）または図の JSON ファイルの絶対パス。省略時 default"]
        let color: [String: Any] = ["type": "string", "enum": BlockColor.allCases.map(\.rawValue)]
        let side: [String: Any] = ["type": "string", "enum": Side.allCases.map(\.rawValue), "description": "接続点の辺"]
        func str(_ d: String) -> [String: Any] { ["type": "string", "description": d] }
        func num(_ d: String) -> [String: Any] { ["type": "number", "description": d] }
        func bool(_ d: String) -> [String: Any] { ["type": "boolean", "description": d] }

        return [
            tool("list_boards", "ボードの一覧と、アプリで開いているドキュメント（パス）を返す。", [:]),
            tool("read_board", "ボードの全ブロック・接続・リンクをIDつきで返す。編集前に必ず読む。", [
                "board": board,
                "format": ["type": "string", "enum": ["outline", "json"], "description": "既定 outline"],
            ]),
            tool("add_block", "ブロック（付箋）を追加し、そのIDを返す。座標を省略すると最後のブロックの右隣に置く。", [
                "board": board,
                "text": str("本文"),
                "x": num("左上X"), "y": num("左上Y"),
                "width": num("幅（既定160）"), "height": num("高さ（既定100）"),
                "color": color,
                "pinned": bool("true でデスクトップに付箋として表示"),
            ], required: ["text"]),
            tool("update_block", "ブロックを更新する。指定したフィールドだけ変わる。", [
                "board": board,
                "id": str("ブロックID"),
                "text": str("本文"),
                "x": num("左上X"), "y": num("左上Y"),
                "width": num("幅"), "height": num("高さ"),
                "color": color,
                "pinned": bool("デスクトップに表示するか"),
                "always_on_top": bool("付箋を最前面に固定するか"),
            ], required: ["id"]),
            tool("add_group", "グループ（タイトル付きの枠）を追加し、IDを返す。block_ids を渡すとそれらを囲む大きさにする。枠の中にある要素がグループに含まれる（位置で決まる）。", [
                "board": board,
                "title": str("タイトル"),
                "block_ids": ["type": "array", "items": ["type": "string"], "description": "囲むブロックのID"],
                "x": num("左上X（block_ids なしのとき）"), "y": num("左上Y"),
                "width": num("幅（既定320）"), "height": num("高さ（既定240）"),
                "color": color,
            ], required: ["title"]),
            tool("add_task", "ノートにタスク（チェックリストの項目）を追加し、タスクIDを返す。", [
                "board": board, "block_id": str("ブロックID"), "text": str("タスク"), "done": bool("完了済みか"),
            ], required: ["block_id", "text"]),
            tool("update_task", "タスクの文言・完了状態を変える。", [
                "board": board, "block_id": str("ブロックID"), "task_id": str("タスクID"),
                "text": str("タスク"), "done": bool("完了したか"),
            ], required: ["block_id", "task_id"]),
            tool("remove_task", "タスクを削除する。", [
                "board": board, "block_id": str("ブロックID"), "task_id": str("タスクID"),
            ], required: ["block_id", "task_id"]),
            tool("delete_block", "ブロックと、それにつながる接続を削除する。グループを消しても中身は残る。", [
                "board": board, "id": str("ブロックID"),
            ], required: ["id"]),
            tool("connect", "ブロック間に矢印（from → to）を追加し、接続IDを返す。辺を省略すると位置関係から自動で選ぶ。同じ向きの接続が既にあれば辺・ラベルを更新する。", [
                "board": board, "from": str("始点ブロックID"), "to": str("終点ブロックID"), "label": str("矢印のラベル"),
                "from_side": side, "to_side": side,
            ], required: ["from", "to"]),
            tool("disconnect", "接続を削除する。edge_id か from/to の組で指定。", [
                "board": board, "edge_id": str("接続ID"), "from": str("始点ブロックID"), "to": str("終点ブロックID"),
            ]),
            tool("add_link", "ブロックに GitHub Issue/PR・ローカルフォルダ・herdr ターミナル・URL を紐付ける。", [
                "board": board,
                "block_id": str("ブロックID"),
                "kind": ["type": "string", "enum": BlockLink.Kind.allCases.map(\.rawValue)],
                "target": str("github: URL か owner/repo#123、folder: パス（~可）、herdr: ターミナル名/ID、url: URL"),
                "title": str("表示名（省略可）"),
            ], required: ["block_id", "kind", "target"]),
            tool("remove_link", "ブロックからリンクを外す。", [
                "board": board, "block_id": str("ブロックID"), "link_id": str("リンクID"),
            ], required: ["block_id", "link_id"]),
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
                return "\(id)\t\(b.name)\t\(b.blocks.count) blocks, \(b.edges.count) edges"
            }
            if lines.isEmpty { lines = ["（ボードなし。default は初回操作時に作られる）"] }
            let open = store.openDocuments()
            if !open.isEmpty {
                lines.append("")
                lines.append("アプリで開いているドキュメント（--board / board にパスを渡す）:")
                lines += open.map { "\($0.path)\t\($0.name)" }
            }
            return lines.joined(separator: "\n")

        case "read_board":
            let b = try store.loadOrCreate(at: store.url(for: a.board))
            if a.string("format") == "json" {
                return String(decoding: try BoardStore.encode(b), as: UTF8.self)
            }
            return outline(b)

        case "add_block":
            let text = a.string("text") ?? ""
            let color = try a.color()
            let x = try a.double("x"), y = try a.double("y")
            let w = try a.double("width"), h = try a.double("height")
            let pinned = try a.bool("pinned")
            let id = try store.update(a.board) { b -> String in
                let pos = b.nextFreePosition()
                var blk = Block(text: text, x: x ?? pos.x, y: y ?? pos.y)
                if let w { blk.width = w }
                if let h { blk.height = h }
                if let color { blk.color = color }
                if let pinned { blk.pinned = pinned }
                b.blocks.append(blk)
                return blk.id
            }
            return "added block \(id)"

        case "update_block":
            let id = try a.require("id")
            let color = try a.color()
            let x = try a.double("x"), y = try a.double("y")
            let w = try a.double("width"), h = try a.double("height")
            let pinned = try a.bool("pinned"), top = try a.bool("always_on_top")
            try store.update(a.board) { b in
                guard let i = b.index(of: id) else { throw ToolError("ブロック \(id) が見つかりません") }
                if let v = a.string("text") { b.blocks[i].text = v }
                if let x { b.blocks[i].x = x }
                if let y { b.blocks[i].y = y }
                if let w { b.blocks[i].width = w }
                if let h { b.blocks[i].height = h }
                if let color { b.blocks[i].color = color }
                if let pinned { b.blocks[i].pinned = pinned }
                if let top { b.blocks[i].alwaysOnTop = top }
            }
            return "updated block \(id)"

        case "add_group":
            let title = try a.require("title")
            let color = try a.color() ?? .gray
            let ids = (a.raw["block_ids"] as? [Any])?.compactMap { $0 as? String }
                ?? a.string("block_ids")?.split(separator: ",").map { String($0).trimmingCharacters(in: .whitespaces) }
                ?? []
            let x = try a.double("x"), y = try a.double("y")
            let w = try a.double("width"), h = try a.double("height")
            let id = try store.update(a.board) { b -> String in
                if !ids.isEmpty {
                    let missing = ids.filter { b.block($0) == nil }
                    if !missing.isEmpty { throw ToolError("ブロックが見つかりません: \(missing.joined(separator: ", "))") }
                    return b.group(ids, title: title, color: color)!.id
                }
                let pos = b.nextFreePosition()
                let g = Block(text: title, x: x ?? pos.x, y: y ?? pos.y, width: w ?? 320, height: h ?? 240,
                              color: color, kind: .group)
                b.blocks.insert(g, at: 0)
                return g.id
            }
            return "added group \(id)"

        case "add_task":
            let blockID = try a.require("block_id"), text = try a.require("text")
            let done = try a.bool("done") ?? false
            let task = try store.update(a.board) { b -> TaskItem in
                guard let blk = b.block(blockID) else { throw ToolError("ブロック \(blockID) が見つかりません") }
                if blk.isGroup { throw ToolError("グループにはタスクを追加できません") }
                return b.addTask(text, to: blockID, done: done)!
            }
            return "added task \(task.id) to \(blockID)"

        case "update_task":
            let blockID = try a.require("block_id"), taskID = try a.require("task_id")
            let done = try a.bool("done")
            try store.update(a.board) { b in
                guard let i = b.index(of: blockID) else { throw ToolError("ブロック \(blockID) が見つかりません") }
                guard let j = b.blocks[i].tasks.firstIndex(where: { $0.id == taskID }) else {
                    throw ToolError("タスク \(taskID) が見つかりません")
                }
                if let t = a.string("text") { b.blocks[i].tasks[j].text = t }
                if let done { b.blocks[i].tasks[j].done = done }
            }
            return "updated task \(taskID)"

        case "remove_task":
            let blockID = try a.require("block_id"), taskID = try a.require("task_id")
            try store.update(a.board) { b in
                guard b.block(blockID) != nil else { throw ToolError("ブロック \(blockID) が見つかりません") }
                b.removeTask(taskID, from: blockID)
            }
            return "removed task \(taskID)"

        case "delete_block":
            let id = try a.require("id")
            try store.update(a.board) { b in
                guard b.block(id) != nil else { throw ToolError("ブロック \(id) が見つかりません") }
                b.removeBlock(id)
            }
            return "deleted block \(id)"

        case "connect":
            let from = try a.require("from"), to = try a.require("to")
            let fromSide = try a.side("from_side"), toSide = try a.side("to_side")
            let edge = try store.update(a.board) { b -> Edge in
                guard let e = b.connect(from, to, label: a.string("label"), fromSide: fromSide, toSide: toSide) else {
                    throw ToolError("接続できません（ブロックIDを確認。自分自身には接続不可）")
                }
                return e
            }
            return "connected \(from) → \(to) (edge \(edge.id))"

        case "disconnect":
            let removed = try store.update(a.board) { b -> Int in
                let before = b.edges.count
                if let eid = a.string("edge_id") {
                    b.edges.removeAll { $0.id == eid }
                } else if let from = a.string("from"), let to = a.string("to") {
                    b.edges.removeAll { $0.from == from && $0.to == to }
                } else {
                    throw ToolError("edge_id または from/to を指定してください")
                }
                return before - b.edges.count
            }
            return "removed \(removed) edge(s)"

        case "add_link":
            let blockID = try a.require("block_id")
            guard let kind = BlockLink.Kind(rawValue: try a.require("kind")) else {
                throw ToolError("kind は \(BlockLink.Kind.allCases.map(\.rawValue).joined(separator: ", ")) のいずれか")
            }
            let link = BlockLink(kind: kind, target: try a.require("target"), title: a.string("title"))
            try store.update(a.board) { b in
                guard let i = b.index(of: blockID) else { throw ToolError("ブロック \(blockID) が見つかりません") }
                b.blocks[i].links.append(link)
            }
            return "added link \(link.id) to \(blockID)"

        case "remove_link":
            let blockID = try a.require("block_id"), linkID = try a.require("link_id")
            try store.update(a.board) { b in
                guard let i = b.index(of: blockID) else { throw ToolError("ブロック \(blockID) が見つかりません") }
                b.blocks[i].links.removeAll { $0.id == linkID }
            }
            return "removed link \(linkID)"

        default:
            throw ToolError("unknown tool: \(name)")
        }
    }

    // MARK: 表示

    /// 人間とエージェント向けの読みやすいボード表示（IDつき）。グループの中身は字下げして表示する。
    public static func outline(_ b: Board) -> String {
        func oneLine(_ s: String) -> String {
            s.isEmpty ? "(空)" : s.replacingOccurrences(of: "\n", with: " / ")
        }
        var lines = ["\(b.name) — \(b.blocks.filter { !$0.isGroup }.count) notes, \(b.blocks.filter(\.isGroup).count) groups, \(b.edges.count) edges"]

        func render(_ blk: Block, depth: Int) {
            let pad = String(repeating: "  ", count: depth)
            var flags = [blk.color.rawValue, "\(Int(blk.x)),\(Int(blk.y)) \(Int(blk.width))x\(Int(blk.height))"]
            if blk.pinned { flags.append(blk.alwaysOnTop ? "pinned, top" : "pinned") }
            if blk.isGroup {
                lines.append("\(pad)▣ [\(blk.id)] \(oneLine(blk.text))  (group, \(flags.joined(separator: ", ")))")
            } else {
                let progress = blk.tasks.isEmpty ? "" : " \(blk.tasks.filter(\.done).count)/\(blk.tasks.count)"
                lines.append("\(pad)[\(blk.id)] \(oneLine(blk.text))\(progress)  (\(flags.joined(separator: ", ")))")
                for t in blk.tasks {
                    lines.append("\(pad)    [\(t.done ? "x" : " ")] \(oneLine(t.text))  (task \(t.id))")
                }
            }
            for l in blk.links {
                lines.append("\(pad)    link [\(l.id)] \(l.kind.rawValue): \(l.target)\(l.title.map { " 「\($0)」" } ?? "")")
            }
            if blk.isGroup {
                for child in b.children(of: blk.id) { render(child, depth: depth + 1) }
            }
        }
        for top in b.children(of: nil) { render(top, depth: 0) }

        if !b.edges.isEmpty {
            lines.append("edges:")
            for e in b.edges {
                let from = b.block(e.from).map { oneLine($0.text) } ?? "?"
                let to = b.block(e.to).map { oneLine($0.text) } ?? "?"
                let label = e.label.map { " 「\($0)」" } ?? ""
                let fs = e.fromSide.map { " (\($0.rawValue))" } ?? ""
                let ts = e.toSide.map { " (\($0.rawValue))" } ?? ""
                lines.append("  [\(e.id)] \(e.from) \(from)\(fs) → \(e.to) \(to)\(ts)\(label)")
            }
        }
        return lines.joined(separator: "\n")
    }
}
