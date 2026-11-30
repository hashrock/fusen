import CoreGraphics
import Foundation

/// 図 ⇄ Markdown アウトライン。`fusen show` が書き出し、`fusen apply` が読む（往復できる）。
///
///     - バックエンド/ {id=cceb46fd}
///       - API {id=c87be00a color=blue}
///         - [ ] 認証 {id=7f558df8}
///         - → DB "読み書き" {id=0fa4188c}
///         - link: cli/cli#1 {id=08bb5628}
///       - DB
///
/// - 箇条書きの入れ子が所属（字下げ 2 スペース）。末尾 `/` か子にノートを持つ項目はグループ
/// - `[ ]` `[x]` はタスク、`→ 名前|#id "ラベル"` は矢印、`link: 先 "表示名"` はリンク
/// - 末尾 `{id=… color=… pin top}` は属性。id があれば既存の要素を更新し、なければ作る
/// - 箇条書き以外の行（見出しや空行）は無視する
public enum Outline {
    public struct Item: Equatable {
        public enum Kind: Equatable {
            case note, group
            /// work-notes のカード。text は読み先のフォルダ
            case card
            case task(done: Bool)
            case edge(target: String, label: String?)
            case link(target: String, title: String?)
        }

        public var kind: Kind
        public var text: String
        public var attrs: [String: String]
        public var children: [Item]
        public var line: Int

        var id: String? { attrs["id"] }
        var isNode: Bool { kind == .note || kind == .group || kind == .card }
    }

    public struct Summary: Equatable, Sendable {
        public var created: [String] = []
        public var updated: [String] = []
        public var edges = 0
        public var tasks = 0
        public var links = 0

        public var description: String {
            var parts = ["created \(created.count)", "updated \(updated.count)"]
            if tasks > 0 { parts.append("tasks \(tasks)") }
            if edges > 0 { parts.append("edges \(edges)") }
            if links > 0 { parts.append("links \(links)") }
            return parts.joined(separator: ", ")
        }
    }

    // MARK: - 書き出し

    public static func render(_ b: Board) -> String {
        var lines = ["# \(b.name)"]
        func targetRef(_ id: String) -> String {
            guard let t = b.block(id) else { return "#\(id)" }
            let sameName = b.blocks.filter { $0.text == t.text }.count
            return sameName == 1 && !t.text.isEmpty && !t.text.contains("\"") && !t.text.hasPrefix("#") ? escape(t.text) : "#\(id)"
        }
        func attrs(_ pairs: [(String, String?)]) -> String {
            let tokens = pairs.compactMap { k, v -> String? in
                guard let v else { return nil }
                return v.isEmpty ? k : "\(k)=\(v)"
            }
            return " {" + tokens.joined(separator: " ") + "}"
        }
        func render(_ blk: Block, depth: Int) {
            let pad = String(repeating: "  ", count: depth)
            let inner = String(repeating: "  ", count: depth + 1)
            if blk.isCard, let src = blk.source {
                // カード: 件名と現状は task.json から（> の行は apply では読まない）
                let note = WorkNotes.readNote(folder: src)
                let title = (note?.title).map { $0.isEmpty ? blk.text : $0 } ?? blk.text
                lines.append(pad + "- card: " + src + " \"" + escape(title).replacingOccurrences(of: "\"", with: "'") + "\"" + attrs([
                    ("id", blk.id),
                    ("color", blk.color == .yellow ? nil : blk.color.rawValue),
                    ("pin", blk.pinned ? "" : nil),
                    ("top", blk.alwaysOnTop ? "" : nil),
                ]))
                if let n = note {
                    var parts = [n.status.label]
                    if !n.todos.isEmpty { parts.append("todos \(n.todos.filter(\.done).count)/\(n.todos.count)") }
                    if !n.next.isEmpty { parts.append("next: " + escape(n.next)) }
                    lines.append(inner + "> " + parts.joined(separator: " · "))
                } else {
                    lines.append(inner + "> task.json を読めません")
                }
                for e in b.edges where e.from == blk.id {
                    let label = e.label.map { " \"\($0)\"" } ?? ""
                    lines.append(inner + "- → " + targetRef(e.to) + label + attrs([
                        ("id", e.id), ("from", e.fromSide?.rawValue), ("to", e.toSide?.rawValue),
                    ]))
                }
                return
            }
            var text = escape(blk.text)
            let ambiguous = !blk.isGroup && (text.hasSuffix("/") || text.hasPrefix("[") || text.hasPrefix("→") || text.hasPrefix("->") || text.hasPrefix("link:"))
            if blk.isGroup { text += "/" }
            let defaultColor: BlockColor = blk.isGroup ? .gray : .yellow
            lines.append(pad + "- " + text + attrs([
                ("id", blk.id),
                ("kind", ambiguous ? "note" : nil),
                ("color", blk.color == defaultColor ? nil : blk.color.rawValue),
                ("pin", blk.pinned ? "" : nil),
                ("top", blk.alwaysOnTop ? "" : nil),
                ("start", blk.due == nil ? nil : blk.start),
                ("due", blk.due),
                ("started", blk.due == nil ? nil : blk.started),
            ]))
            for t in blk.tasks {
                lines.append(inner + "- [\(t.done ? "x" : " ")] " + escape(t.text) + attrs([("id", t.id)]))
            }
            for e in b.edges where e.from == blk.id {
                let label = e.label.map { " \"\($0)\"" } ?? ""
                lines.append(inner + "- → " + targetRef(e.to) + label + attrs([
                    ("id", e.id), ("from", e.fromSide?.rawValue), ("to", e.toSide?.rawValue),
                ]))
            }
            for l in blk.links {
                let title = l.title.map { " \"\($0)\"" } ?? ""
                let target = BlockLink.Kind.prefixed(l)
                lines.append(inner + "- link: " + target + title + attrs([("id", l.id)]))
            }
            for child in b.children(of: blk.id) { render(child, depth: depth + 1) }
        }
        for top in b.children(of: nil) { render(top, depth: 0) }
        return lines.joined(separator: "\n")
    }

    static func escape(_ s: String) -> String {
        s.replacingOccurrences(of: "\n", with: "\\n")
    }

    static func unescape(_ s: String) -> String {
        s.replacingOccurrences(of: "\\n", with: "\n")
    }

    // MARK: - 読み込み

    public static func parse(_ text: String) throws -> [Item] {
        final class Node {
            var item: Item
            var children: [Node] = []
            init(_ item: Item) { self.item = item }
            func build() -> Item {
                var i = item
                i.children = children.map { $0.build() }
                return i
            }
        }
        let root = Node(Item(kind: .group, text: "", attrs: [:], children: [], line: 0))
        var stack: [(indent: Int, node: Node)] = []

        for (n, raw) in text.components(separatedBy: .newlines).enumerated() {
            let lineNo = n + 1
            let expanded = raw.replacingOccurrences(of: "\t", with: "  ")
            let indent = expanded.prefix { $0 == " " }.count
            var body = expanded.dropFirst(indent)
            guard let bullet = body.first, "-*+".contains(bullet),
                  body.dropFirst().first == " " else { continue }
            body = body.dropFirst(2)
            let item = try parseItem(String(body).trimmingCharacters(in: .whitespaces), line: lineNo)
            while let top = stack.last, top.indent >= indent { stack.removeLast() }
            let node = Node(item)
            (stack.last?.node ?? root).children.append(node)
            stack.append((indent, node))
        }
        return root.build().children.map(normalize)
    }

    /// 子にノート・グループを持つノートはグループとして扱う
    static func normalize(_ item: Item) -> Item {
        var i = item
        i.children = i.children.map(normalize)
        if i.kind == .note, i.attrs["kind"] != "note", i.children.contains(where: \.isNode) {
            i.kind = .group
        }
        return i
    }

    static func parseItem(_ s: String, line: Int) throws -> Item {
        var body = s
        var attrs: [String: String] = [:]
        // 末尾の {…} を属性として読む
        if body.hasSuffix("}"), let open = body.range(of: " {", options: .backwards) ?? (body.hasPrefix("{") ? body.range(of: "{") : nil) {
            let inside = body[open.upperBound...].dropLast()
            for token in inside.split(separator: " ") {
                if token.hasPrefix("#") {
                    attrs["id"] = String(token.dropFirst())
                } else if let eq = token.firstIndex(of: "=") {
                    attrs[String(token[..<eq])] = String(token[token.index(after: eq)...])
                } else {
                    attrs[String(token)] = ""
                }
            }
            body = String(body[..<open.lowerBound]).trimmingCharacters(in: .whitespaces)
        }

        func splitQuoted(_ s: String) -> (String, String?) {
            // 末尾の "…" をラベル・表示名として切り出す
            guard s.hasSuffix("\""), let q = s.dropLast().lastIndex(of: "\""), q > s.startIndex else { return (s, nil) }
            let main = s[..<q].trimmingCharacters(in: .whitespaces)
            let quoted = String(s[s.index(after: q)..<s.index(before: s.endIndex)])
            return (main, quoted)
        }

        var kind: Item.Kind
        var text = body
        let forced = attrs["kind"]
        if forced == nil, body.hasPrefix("[ ] ") || body.hasPrefix("[x] ") || body.hasPrefix("[X] ") || body == "[ ]" {
            kind = .task(done: body.hasPrefix("[x]") || body.hasPrefix("[X]"))
            text = String(body.dropFirst(3)).trimmingCharacters(in: .whitespaces)
        } else if forced == nil, body.hasPrefix("→") || body.hasPrefix("->") {
            let rest = body.hasPrefix("→") ? body.dropFirst() : body.dropFirst(2)
            let (target, label) = splitQuoted(rest.trimmingCharacters(in: .whitespaces))
            guard !target.isEmpty else { throw ToolError("\(line) 行目: 矢印の先がありません") }
            kind = .edge(target: unescape(target), label: label)
            text = ""
        } else if forced == nil, body.hasPrefix("card:") {
            let (source, _) = splitQuoted(body.dropFirst(5).trimmingCharacters(in: .whitespaces))
            guard !source.isEmpty else { throw ToolError("\(line) 行目: card: の後にフォルダを書いてください") }
            kind = .card
            text = source
        } else if forced == nil, body.hasPrefix("link:") {
            let (target, title) = splitQuoted(body.dropFirst(5).trimmingCharacters(in: .whitespaces))
            guard !target.isEmpty else { throw ToolError("\(line) 行目: リンク先がありません") }
            kind = .link(target: target, title: title)
            text = ""
        } else if forced == "group" || (forced == nil && body.count > 1 && body.hasSuffix("/")) {
            kind = .group
            if body.hasSuffix("/") { text = String(body.dropLast()).trimmingCharacters(in: .whitespaces) }
        } else {
            kind = .note
        }
        return Item(kind: kind, text: unescape(text), attrs: attrs, children: [], line: line)
    }

    // MARK: - 適用

    /// アウトラインを図に反映する。id のある要素は更新・移動、ない要素は作る。書かれていない要素は消さない。
    /// 座標は新しく入った要素だけ自動で決める（既存の要素の位置は変えない）。
    @discardableResult
    public static func apply(_ items: [Item], to board: inout Board, into container: String? = nil) throws -> Summary {
        if let c = container, board.block(c)?.isGroup != true {
            throw ToolError("\(c) はグループではありません")
        }
        var summary = Summary()
        let wasEmpty = board.blocks.isEmpty
        var created: Set<String> = []
        /// 親が変わった・新しく入った要素（親ごと）
        var incoming: [String: [String]] = [:]
        var pendingEdges: [(from: String, item: Item)] = []
        let rootKey = "\u{0}"

        func color(_ item: Item) throws -> BlockColor? {
            guard let c = item.attrs["color"] else { return nil }
            guard let v = BlockColor(rawValue: c) else {
                throw ToolError("\(item.line) 行目: color は \(BlockColor.allCases.map(\.rawValue).joined(separator: ", ")) のいずれか")
            }
            return v
        }

        func visit(_ items: [Item], parent: String?) throws {
            for item in items {
                switch item.kind {
                case .note, .group, .card:
                    let isGroup = item.kind == .group
                    let isCard = item.kind == .card
                    if isCard && !FileManager.default.fileExists(atPath: WorkNotes.taskFile(forFolder: WorkNotes.cardSource(item.text)).path) {
                        throw ToolError("\(item.line) 行目: \(item.text) に task.json がありません")
                    }
                    let id: String
                    if let existing = item.id, let i = board.index(of: existing) {
                        id = existing
                        if isCard {
                            board.blocks[i].kind = .card
                            board.blocks[i].source = WorkNotes.cardSource(item.text)
                        } else {
                            board.blocks[i].kind = isGroup ? .group : .note
                            if !item.text.isEmpty && board.blocks[i].text != item.text { board.blocks[i].text = item.text }
                        }
                        if let c = try color(item) { board.blocks[i].color = c }
                        if item.attrs["pin"] != nil { board.blocks[i].pinned = true }
                        if item.attrs["top"] != nil { board.blocks[i].alwaysOnTop = true }
                        let oldParent = board.parentGroup(of: id)?.id
                        guard board.setParent(id, to: parent) else {
                            throw ToolError("\(item.line) 行目: \(id) を自分の中には入れられません")
                        }
                        if oldParent != parent { incoming[parent ?? rootKey, default: []].append(id) }
                        summary.updated.append(id)
                    } else {
                        if let missing = item.id { throw ToolError("\(item.line) 行目: id=\(missing) が見つかりません（新しく作るなら id を外す）") }
                        var b = isCard
                            ? Block.card(source: item.text, parent: parent)
                            : Block(text: item.text, color: isGroup ? .gray : .yellow, kind: isGroup ? .group : .note, parent: parent)
                        if let c = try color(item) { b.color = c }
                        if isGroup { b.width = Layout.emptyGroup.width; b.height = Layout.emptyGroup.height }
                        b.pinned = item.attrs["pin"] != nil
                        b.alwaysOnTop = item.attrs["top"] != nil
                        board.blocks.append(b)
                        id = b.id
                        created.insert(id)
                        summary.created.append(id)
                        incoming[parent ?? rootKey, default: []].append(id)
                    }
                    // 期限 {due=… start=…}（due= で外す）
                    if let due = item.attrs["due"], board.block(id)?.kind == .note {
                        let d = due.isEmpty ? nil : Deadline.parse(due)
                        if !due.isEmpty && d == nil { throw ToolError("\(item.line) 行目: due=\(due) を日付として読めません") }
                        let s = item.attrs["start"].flatMap { Deadline.parse($0) } ?? board.block(id)?.start
                        board.setDeadline(due: d, start: s, of: id)
                    }
                    if let st = item.attrs["started"], board.block(id)?.due != nil {
                        let d = st.isEmpty ? nil : Deadline.parse(st)
                        if !st.isEmpty && d == nil { throw ToolError("\(item.line) 行目: started=\(st) を日付として読めません") }
                        board.setStarted(d, of: id)
                    }
                    // 子
                    let nodeChildren = item.children.filter(\.isNode)
                    if !nodeChildren.isEmpty && board.block(id)?.isGroup != true {
                        throw ToolError("\(item.line) 行目: ノートの下にノートは置けません（グループにするなら末尾に /）")
                    }
                    for child in item.children where !child.isNode {
                        switch child.kind {
                        case .task(let done):
                            guard board.block(id)?.kind == .note else {
                                throw ToolError("\(child.line) 行目: タスクはノートにだけ付けられます（カードのやることは work-notes todo で）")
                            }
                            if let tid = child.id, let i = board.index(of: id), let j = board.blocks[i].tasks.firstIndex(where: { $0.id == tid }) {
                                if !child.text.isEmpty { board.blocks[i].tasks[j].text = child.text }
                                board.blocks[i].tasks[j].done = done
                            } else {
                                board.addTask(child.text, to: id, done: done)
                                summary.tasks += 1
                            }
                        case .edge:
                            pendingEdges.append((id, child))
                        case .link(let target, let title):
                            guard let i = board.index(of: id) else { continue }
                            if let lid = child.id, let j = board.blocks[i].links.firstIndex(where: { $0.id == lid }) {
                                board.blocks[i].links[j].kind = .detect(target)
                                board.blocks[i].links[j].target = BlockLink.Kind.normalize(target)
                                if let title { board.blocks[i].links[j].title = title }
                            } else if !board.blocks[i].links.contains(where: { $0.target == BlockLink.Kind.normalize(target) }) {
                                board.addLink(BlockLink(kind: BlockLink.Kind.detect(target),
                                                        target: BlockLink.Kind.normalize(target), title: title), to: id)
                                summary.links += 1
                            }
                        default:
                            break
                        }
                    }
                    try visit(nodeChildren, parent: id)

                default:
                    throw ToolError("\(item.line) 行目: タスク・矢印・リンクはノートの下に書いてください")
                }
            }
        }

        try visit(items, parent: container)

        // 矢印（名前は今回作ったものを優先して解決）
        for (from, item) in pendingEdges {
            guard case .edge(let target, let label) = item.kind else { continue }
            // id 付きの既存の矢印は、先の名前が変わって見つからなくても今の先を保つ
            if let eid = item.id, let i = board.edges.firstIndex(where: { $0.id == eid }) {
                if let to = try? board.resolveBlock(target, prefer: created, line: item.line), to != from {
                    board.edges[i].to = to
                }
                board.edges[i].from = from
                board.edges[i].label = label
                if let f = item.attrs["from"].flatMap(Side.init(rawValue:)) { board.edges[i].fromSide = f }
                if let t = item.attrs["to"].flatMap(Side.init(rawValue:)) { board.edges[i].toSide = t }
                continue
            }
            let to = try board.resolveBlock(target, prefer: created, line: item.line)
            guard let e = board.connect(from, to, label: label,
                                        fromSide: item.attrs["from"].flatMap(Side.init(rawValue:)),
                                        toSide: item.attrs["to"].flatMap(Side.init(rawValue:))) else {
                throw ToolError("\(item.line) 行目: 自分自身には矢印を引けません")
            }
            _ = e
            summary.edges += 1
        }

        // 配置: 新しく入った要素だけ。新しいグループの中身は、そのグループと一緒に並ぶ。
        if wasEmpty && container == nil {
            Layout.layout(&board)
        } else {
            for (key, ids) in incoming {
                let parent = key == rootKey ? nil : key
                if let p = parent, created.contains(p) { continue }
                Layout.place(&board, ids: ids, in: parent)
            }
        }
        return summary
    }
}

// MARK: - 参照の解決

extension Board {
    public enum Ref: Equatable {
        case block(String)
        case task(block: String, task: String)
        case edge(String)
        case link(block: String, link: String)
    }

    /// ID（# は省略可）か、ブロックの名前（完全一致で一つに決まるとき）で要素を探す
    public func resolve(_ ref: String) throws -> Ref {
        let key = ref.hasPrefix("#") ? String(ref.dropFirst()) : ref
        if block(key) != nil { return .block(key) }
        if edges.contains(where: { $0.id == key }) { return .edge(key) }
        for b in blocks {
            if b.tasks.contains(where: { $0.id == key }) { return .task(block: b.id, task: key) }
            if b.links.contains(where: { $0.id == key }) { return .link(block: b.id, link: key) }
        }
        if let id = try? resolveBlock(ref) { return .block(id) }
        // タスクも名前で引ける（一つに決まるとき）
        let tasks = blocks.flatMap { b in b.tasks.filter { $0.text == key }.map { (b.id, $0.id) } }
        if tasks.count == 1 { return .task(block: tasks[0].0, task: tasks[0].1) }
        if tasks.count > 1 {
            throw ToolError("タスク「\(key)」が \(tasks.count) 個あります。ID で指定してください: \(tasks.map(\.1).joined(separator: " "))")
        }
        return .block(try resolveBlock(ref))
    }

    /// ブロックを ID か名前で探す
    public func resolveBlock(_ ref: String, prefer: Set<String> = [], line: Int? = nil) throws -> String {
        let at = line.map { "\($0) 行目: " } ?? ""
        if ref.hasPrefix("#") {
            let id = String(ref.dropFirst())
            guard block(id) != nil else { throw ToolError("\(at)\(ref) が見つかりません") }
            return id
        }
        if block(ref) != nil { return ref }
        let matches = blocks.filter { $0.text == ref }
        if matches.count == 1 { return matches[0].id }
        let preferred = matches.filter { prefer.contains($0.id) }
        if preferred.count == 1 { return preferred[0].id }
        if matches.isEmpty { throw ToolError("\(at)「\(ref)」が見つかりません") }
        throw ToolError("\(at)「\(ref)」が \(matches.count) 個あります。#id で指定してください: \(matches.map { "#" + $0.id }.joined(separator: " "))")
    }
}

extension BlockLink.Kind {
    /// リンク先の書き方から種類を決める
    public static func detect(_ target: String) -> BlockLink.Kind {
        if target.hasPrefix("herdr:") { return .herdr }
        if target.hasPrefix("project:") { return .project }
        if GitHubRef(target) != nil { return .github }
        if target.hasPrefix("http://") || target.hasPrefix("https://") { return .url }
        if target.hasPrefix("/") || target.hasPrefix("~") || target.hasPrefix(".") { return .folder }
        return .url
    }

    public static func normalize(_ target: String) -> String {
        if target.hasPrefix("herdr:") { return String(target.dropFirst(6)) }
        if target.hasPrefix("project:") { return String(target.dropFirst(8)) }
        return target
    }

    /// アウトラインに書く形（detect で同じ種類に戻る）
    public static func prefixed(_ link: BlockLink) -> String {
        switch link.kind {
        case .herdr: return "herdr:" + link.target
        case .project: return "project:" + link.target
        default: return link.target
        }
    }
}
