import Foundation
import FusenCore

struct ToolError: Error, LocalizedError {
    let message: String
    init(_ message: String) { self.message = message }
    var errorDescription: String? { message }
}

struct Args {
    let raw: [String: Any]

    func string(_ key: String) -> String? { raw[key] as? String }
    func double(_ key: String) -> Double? { (raw[key] as? NSNumber)?.doubleValue }
    func bool(_ key: String) -> Bool? { raw[key] as? Bool }
    var board: String { string("board") ?? "default" }

    func require(_ key: String) throws -> String {
        guard let v = string(key), !v.isEmpty else { throw ToolError("引数 \(key) が必要です") }
        return v
    }

    func color() throws -> BlockColor? {
        guard let s = string("color") else { return nil }
        guard let c = BlockColor(rawValue: s) else {
            throw ToolError("color は \(BlockColor.allCases.map(\.rawValue).joined(separator: ", ")) のいずれか")
        }
        return c
    }
}

enum Tools {
    // MARK: 定義

    static var definitions: [[String: Any]] {
        let board: [String: Any] = ["type": "string", "description": "ボードID（省略時 default）"]
        let color: [String: Any] = ["type": "string", "enum": BlockColor.allCases.map(\.rawValue)]
        func str(_ d: String) -> [String: Any] { ["type": "string", "description": d] }
        func num(_ d: String) -> [String: Any] { ["type": "number", "description": d] }
        func bool(_ d: String) -> [String: Any] { ["type": "boolean", "description": d] }

        return [
            tool("list_boards", "ボードの一覧を返す。", [:]),
            tool("read_board", "ボードの全ブロック・接続・リンクをJSONで返す。", ["board": board]),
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
            tool("delete_block", "ブロックと、それにつながる接続を削除する。", [
                "board": board, "id": str("ブロックID"),
            ], required: ["id"]),
            tool("connect", "ブロック間に矢印（from → to）を追加し、接続IDを返す。", [
                "board": board, "from": str("始点ブロックID"), "to": str("終点ブロックID"), "label": str("矢印のラベル"),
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

    static func call(_ name: String, _ a: Args) throws -> String {
        switch name {
        case "list_boards":
            let lines = store.listBoardIDs().map { id -> String in
                guard let b = try? store.load(id) else { return id }
                return "\(id)\t\(b.name)\t\(b.blocks.count) blocks, \(b.edges.count) edges"
            }
            return lines.isEmpty ? "（ボードなし。default は初回操作時に作られる）" : lines.joined(separator: "\n")

        case "read_board":
            let b = try store.loadOrCreate(a.board)
            return String(decoding: try BoardStore.encode(b), as: UTF8.self)

        case "add_block":
            let text = a.string("text") ?? ""
            let color = try a.color()
            let id = try store.update(a.board) { b -> String in
                let pos = b.nextFreePosition()
                var blk = Block(text: text, x: a.double("x") ?? pos.x, y: a.double("y") ?? pos.y)
                if let w = a.double("width") { blk.width = w }
                if let h = a.double("height") { blk.height = h }
                if let color { blk.color = color }
                if let p = a.bool("pinned") { blk.pinned = p }
                b.blocks.append(blk)
                return blk.id
            }
            return "added block \(id)"

        case "update_block":
            let id = try a.require("id")
            let color = try a.color()
            try store.update(a.board) { b in
                guard let i = b.index(of: id) else { throw ToolError("ブロック \(id) が見つかりません") }
                if let v = a.string("text") { b.blocks[i].text = v }
                if let v = a.double("x") { b.blocks[i].x = v }
                if let v = a.double("y") { b.blocks[i].y = v }
                if let v = a.double("width") { b.blocks[i].width = v }
                if let v = a.double("height") { b.blocks[i].height = v }
                if let color { b.blocks[i].color = color }
                if let v = a.bool("pinned") { b.blocks[i].pinned = v }
                if let v = a.bool("always_on_top") { b.blocks[i].alwaysOnTop = v }
            }
            return "updated block \(id)"

        case "delete_block":
            let id = try a.require("id")
            try store.update(a.board) { b in
                guard b.block(id) != nil else { throw ToolError("ブロック \(id) が見つかりません") }
                b.removeBlock(id)
            }
            return "deleted block \(id)"

        case "connect":
            let from = try a.require("from"), to = try a.require("to")
            let edge = try store.update(a.board) { b -> Edge in
                guard let e = b.connect(from, to, label: a.string("label")) else {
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
}
