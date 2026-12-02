import CoreGraphics
import Foundation

// CLI の操作。10 の動詞: ls（list_boards） show（read_board） apply（apply_outline） add set rm（remove） connect new split layout
// 対象は ID（ブロック・タスク・矢印・リンク共通）か、ブロックの名前で指す。
// 引数は文字列（CLI）でも NSNumber / Bool / 配列でも受け付ける。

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
            if let src = a.string("card") {
                // work-notes のフォルダをカードとして置く
                let at = try a.pair("at")
                return try store.update(a.board) { b -> String in
                    let parent = try a.string("in").map { try b.resolveBlock($0) }
                    if let p = parent, b.block(p)?.isGroup != true { throw ToolError("カードはグループの中かトップレベルに置けます") }
                    guard FileManager.default.fileExists(atPath: WorkNotes.taskFile(forFolder: WorkNotes.cardSource(src)).path) else {
                        throw ToolError("\(src) に task.json がありません（work-notes path <slug> でフォルダを確かめる）")
                    }
                    var card = Block.card(source: src, parent: parent)
                    if let c = try a.color() { card.color = c }
                    if let (x, y) = at {
                        card.x = x; card.y = y
                        b.blocks.append(card)
                    } else if parent == nil {
                        let pos = b.nextFreePosition()
                        card.x = pos.x; card.y = pos.y
                        b.blocks.append(card)
                    } else {
                        b.blocks.append(card)
                        Layout.place(&b, ids: [card.id], in: parent)
                    }
                    return "added card \(card.id)"
                }
            }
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
            let project = a.string("project")
            let dueArg = try a.string("due").map(Self.deadlineArg), startArg = try a.string("start").map(Self.deadlineArg)
            // --started（値なし = 今日）/ --started 12/1 / --started false
            let startedArg = try a.string("started").map { v -> String? in
                v == "true" ? Deadline.string(Date()) : try Self.deadlineArg(v)
            }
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
                        if let link {
                            b.addLink(BlockLink(kind: .detect(link), target: BlockLink.Kind.normalize(link)), to: id)
                        }
                        // カードの期限・着手・プロジェクトは task.json に書く
                        let card = b.blocks[i].isCard ? b.blocks[i].source : nil
                        if let project {
                            if project == "true" { throw ToolError("--project にはフォルダを渡してください（外すときは --project false）") }
                            // "" や false で外す
                            let path = project == "false" || project.isEmpty ? nil : project
                            if let card { try WorkNotes.setProject(folder: card, path: path) } else { b.setProject(path, of: id) }
                        }
                        if dueArg != nil || startArg != nil {
                            guard let blk = b.block(id), !blk.isGroup else { throw ToolError("\(ref) はグループなので期限を付けられません") }
                            let note = try card.map { try WorkNote.parse(Data(contentsOf: WorkNotes.taskFile(forFolder: $0))) }
                            let due = dueArg ?? (note.map { $0.due } ?? blk.due)
                            if due == nil, startArg != nil { throw ToolError("\(ref) には期限がありません。--due も指定してください") }
                            let start = startArg ?? (note.map { $0.start } ?? blk.start)
                            if let card { try WorkNotes.setDeadline(folder: card, due: due, start: start) } else { b.setDeadline(due: due, start: start, of: id) }
                        }
                        if let startedArg {
                            if let card {
                                try WorkNotes.setStatus(folder: card, status: startedArg == nil ? "planned" : "active")
                            } else {
                                guard b.block(id)?.due != nil else { throw ToolError("\(ref) には期限がありません（着手は期限のあるノートに付ける）") }
                                b.setStarted(startedArg, of: id)
                            }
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
                        b.removeLink(linkID, from: blockID)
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

        case "new":
            // ノートから外の入れ物を作る: work-note（work-notes の件）/ space（herdr の space）
            let what = try a.require("what")
            return try store.update(a.board) { b -> String in
                let id = try b.resolveBlock(try a.require("ref"))
                switch what {
                case "work-note", "worknote", "work-notes":
                    return "created work-note \(try b.createWorkNote(for: id, slug: a.string("slug")))"
                case "space":
                    return "created herdr space (terminal \(try b.createSpace(for: id)))"
                default:
                    throw ToolError("new の後は work-note か space")
                }
            }

        case "split":
            // work-notes のカードのやることの一部を、新しい件のカードに移す
            let todos = try a.strings("todos").map { s -> Int in
                guard let n = Int(s), n >= 1 else { throw ToolError("--todos は 1 から数えた番号（例: --todos 2,3）") }
                return n - 1
            }
            let title = try a.require("title")
            return try store.update(a.board) { b -> String in
                let id = try b.resolveBlock(try a.require("ref"))
                let made = try b.splitCard(id, todos: todos, title: title, slug: a.string("slug"))
                return "split \(id) → card \(made.id) (\(made.source ?? ""))"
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

    /// --due / --start の値。false か空で外す（nil）
    static func deadlineArg(_ v: String) throws -> String? {
        if v == "false" || v.isEmpty { return nil }
        if v == "true" { throw ToolError("日付を渡してください（例: 12/20, 2026-12-20, +7。外すときは false）") }
        guard let d = Deadline.parse(v) else { throw ToolError("\(v) を日付として読めません（例: 12/20, 2026-12-20, +7）") }
        return d
    }
}
