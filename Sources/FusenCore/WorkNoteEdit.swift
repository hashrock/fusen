import Foundation

// work-notes の task.json を fusen から書き換える。知らない項目（work-notes が足したもの）は残す。

extension WorkNotes {
    /// task.json をオブジェクトとして読む
    public static func readJSON(folder: String) throws -> [String: Any] {
        let url = taskFile(forFolder: folder)
        guard let data = try? Data(contentsOf: url) else { throw ToolError("\(folder) に task.json がありません") }
        guard let json = try JSONSerialization.jsonObject(with: data) as? [String: Any] else {
            throw ToolError("task.json がオブジェクトではありません")
        }
        return json
    }

    /// task.json を書く（`work-notes new` と同じ整形）
    public static func writeJSON(_ json: [String: Any], folder: String) throws {
        var data = try JSONSerialization.data(withJSONObject: json, options: [.prettyPrinted, .sortedKeys, .withoutEscapingSlashes])
        data.append(0x0A)
        try data.write(to: taskFile(forFolder: folder), options: .atomic)
    }

    /// 読んで、書き換えて、書く
    public static func edit(folder: String, _ body: (inout [String: Any]) throws -> Void) throws {
        var json = try readJSON(folder: folder)
        try body(&json)
        try writeJSON(json, folder: folder)
    }

    /// 件名・本文・やることを書き換える。やることは同じ文のものから元の項目（知らないキー）を引き継ぐ
    public static func setContent(folder: String, title: String, body: String, todos: [WorkNote.Todo]) throws {
        try edit(folder: folder) { json in
            json["title"] = title
            if body.isEmpty { json.removeValue(forKey: "body") } else { json["body"] = body }
            var old = (json["todos"] as? [Any] ?? []).compactMap { $0 as? [String: Any] }
            json["todos"] = todos.map { t -> [String: Any] in
                var item: [String: Any] = [:]
                if let i = old.firstIndex(where: { $0["text"] as? String == t.text }) {
                    item = old.remove(at: i)
                }
                item["text"] = t.text
                item["done"] = t.done
                return item
            }
        }
    }

    /// index 番目（0 始まり）のやることを済み / 未済みにする
    public static func setTodo(folder: String, index: Int, done: Bool) throws {
        try edit(folder: folder) { json in
            var todos = json["todos"] as? [Any] ?? []
            guard todos.indices.contains(index), var item = todos[index] as? [String: Any] else {
                throw ToolError("やることの \(index + 1) 番目がありません")
            }
            item["done"] = done
            todos[index] = item
            json["todos"] = todos
        }
    }

    /// status を変える（planned / active / done / dropped）
    public static func setStatus(folder: String, status: String) throws {
        try edit(folder: folder) { $0["status"] = status }
    }

    /// 期限を書く（due が nil なら外す）。着手予定日は Board.setDeadline と同じ決め方
    public static func setDeadline(folder: String, due: String?, start: String?, today: Date = Date()) throws {
        try edit(folder: folder) { json in
            json["due"] = due
            json["start"] = Deadline.start(start, due: due, today: today)
        }
    }

    /// プロジェクトのフォルダを書く（nil なら外す）
    public static func setProject(folder: String, path: String?) throws {
        try edit(folder: folder) { $0["project"] = path.map(Board.projectPath) }
    }

    /// やることの一部を新しい件に移す。新しい件のフォルダを ~ 付きで返す。
    /// indexes は 0 始まり。元の task.json からは消え、同じ項目のまま新しい件に入る
    public static func split(folder: String, todos indexes: [Int], title: String, slug: String? = nil,
                             root: URL = rootDirectory(), now: Date = Date()) throws -> String {
        let title = title.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !title.isEmpty else { throw ToolError("新しいカードの件名を指定してください") }
        var json = try readJSON(folder: folder)
        let todos = json["todos"] as? [Any] ?? []
        let picked = Set(indexes)
        guard !picked.isEmpty else { throw ToolError("移すやることを指定してください（例: --todos 2,3）") }
        if let bad = picked.sorted().first(where: { !todos.indices.contains($0) }) {
            throw ToolError("やることの \(bad + 1) 番目がありません（\(todos.count) 個）")
        }
        let moving = todos.indices.filter { picked.contains($0) }.map { todos[$0] }
        let newFolder = try create(slug: slug ?? self.slug(from: title, fallback: "split-\(makeID())"),
                                   title: title, todos: moving, root: root, now: now)
        json["todos"] = todos.indices.filter { !picked.contains($0) }.map { todos[$0] }
        try writeJSON(json, folder: folder)
        return newFolder
    }
}

/// カードを編集するときの Markdown。1 行目が件名、続く行が本文、`- [ ] 文` の行がやること
public enum WorkNoteMarkdown {
    public static func compose(_ note: WorkNote) -> String {
        var lines = [note.title]
        if !note.body.isEmpty { lines.append(note.body) }
        lines += note.todos.map { "- [\($0.done ? "x" : " ")] \($0.text)" }
        return lines.joined(separator: "\n")
    }

    public static func parse(_ markdown: String) -> (title: String, body: String, todos: [WorkNote.Todo]) {
        let (text, tasks) = NoteMarkdown.parse(markdown)
        var lines = text.split(separator: "\n", omittingEmptySubsequences: false)
        while let first = lines.first, first.trimmingCharacters(in: .whitespaces).isEmpty { lines.removeFirst() }
        let title = lines.first.map { $0.trimmingCharacters(in: .whitespaces) } ?? ""
        let body = lines.dropFirst().joined(separator: "\n").trimmingCharacters(in: .whitespacesAndNewlines)
        return (title, body, tasks.map { WorkNote.Todo(text: $0.text, done: $0.done) })
    }
}

extension Board {
    /// カードのやることの一部を新しい work-notes の件に移し、その件のカードを右隣に置いて矢印でつなぐ。
    /// 新しい件は root（省略時は元の件と同じ場所）に作る。新しいカードを返す
    @discardableResult
    public mutating func splitCard(_ id: String, todos indexes: [Int], title: String, slug: String? = nil,
                                   root: URL? = nil) throws -> Block {
        guard let card = block(id), card.isCard, let source = card.source else {
            throw ToolError("分割できるのは work-notes のカードです")
        }
        let sourceURL = URL(fileURLWithPath: (source as NSString).expandingTildeInPath, isDirectory: true)
        let folder = try WorkNotes.split(folder: source, todos: indexes, title: title, slug: slug,
                                         root: root ?? sourceURL.deletingLastPathComponent())
        var made = Block.card(source: folder, parent: card.parent)
        made.color = card.color
        made.x = card.x + card.width + 80
        made.y = card.y
        made.width = card.width
        made.height = WorkNotes.cardHeight(WorkNotes.readNote(folder: folder), width: card.width)
        blocks.append(made)
        if let i = index(of: id) {
            blocks[i].height = WorkNotes.cardHeight(WorkNotes.readNote(folder: source), width: blocks[i].width)
        }
        if let parent = card.parent, block(parent)?.isGroup == true { Layout.growMakingRoom(&self, group: parent) }
        connect(id, made.id)
        return made
    }
}
