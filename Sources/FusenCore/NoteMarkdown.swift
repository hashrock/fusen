import Foundation

/// ノートの本文とタスクを 1 つの Markdown として編集するための変換。
/// `- [ ] 文` / `- [x] 文` の行がタスク、それ以外の行が本文。タスクは本文の後ろに並ぶ。
public enum NoteMarkdown {
    public static func compose(text: String, tasks: [TaskItem]) -> String {
        let lines = tasks.map { "- [\($0.done ? "x" : " ")] \($0.text)" }
        if lines.isEmpty { return text }
        if text.isEmpty { return lines.joined(separator: "\n") }
        return text + "\n" + lines.joined(separator: "\n")
    }

    /// 1 行がタスクなら（done, 文）。`- [ ]` `* [x]` `[ ]` `- []` を受け付ける
    public static func task(in line: Substring) -> (done: Bool, text: String)? {
        var s = line.drop { $0 == " " || $0 == "\t" }
        if let f = s.first, "-*+".contains(f) {
            s = s.dropFirst()
            guard s.first == " " else { return nil }
            s = s.drop { $0 == " " }
        }
        guard s.first == "[" else { return nil }
        s = s.dropFirst()
        var done = false
        if let c = s.first, c == "x" || c == "X" || c == " " {
            done = c != " "
            s = s.dropFirst()
        }
        guard s.first == "]" else { return nil }
        s = s.dropFirst()
        // `[ ]` の直後は空白か行末（`[x]y` のような普通の文はタスクにしない）
        guard s.isEmpty || s.first == " " else { return nil }
        return (done, String(s.drop { $0 == " " }))
    }

    /// Markdown を本文とタスクに分ける。既存のタスクの ID は、同じ文 → 同じ位置の順で引き継ぐ。
    /// 文が空のタスクは捨てる。
    public static func parse(_ markdown: String, existing: [TaskItem] = []) -> (text: String, tasks: [TaskItem]) {
        var textLines: [Substring] = []
        var parsed: [(done: Bool, text: String)] = []
        for line in markdown.split(separator: "\n", omittingEmptySubsequences: false) {
            if let t = task(in: line) {
                let body = t.text.trimmingCharacters(in: .whitespaces)
                if !body.isEmpty { parsed.append((t.done, body)) }
            } else {
                textLines.append(line)
            }
        }
        while let last = textLines.last, last.trimmingCharacters(in: .whitespaces).isEmpty { textLines.removeLast() }
        let text = textLines.joined(separator: "\n")

        var used = Set<String>()
        var ids = [String?](repeating: nil, count: parsed.count)
        for (i, p) in parsed.enumerated() {
            if let m = existing.first(where: { $0.text == p.text && !used.contains($0.id) }) {
                ids[i] = m.id
                used.insert(m.id)
            }
        }
        // 文が変わったものは、残った既存のタスクを順に引き継ぐ（1 つ直しただけで ID が変わらないように）
        var rest = existing.filter { !used.contains($0.id) }.makeIterator()
        for i in parsed.indices where ids[i] == nil {
            ids[i] = rest.next()?.id
        }
        let tasks = parsed.enumerated().map { i, p in TaskItem(id: ids[i] ?? makeID(), text: p.text, done: p.done) }
        return (text, tasks)
    }
}

extension Board {
    /// ノートを Markdown で書き換える。タスクが増減したぶん高さも増減する。変わったら true
    @discardableResult
    public mutating func setNoteMarkdown(_ markdown: String, of blockID: String) -> Bool {
        guard let i = index(of: blockID), blocks[i].kind == .note else { return false }
        let (text, tasks) = NoteMarkdown.parse(markdown, existing: blocks[i].tasks)
        guard text != blocks[i].text || tasks != blocks[i].tasks else { return false }
        let delta = Double(tasks.count - blocks[i].tasks.count) * Self.taskRowHeight
        blocks[i].text = text
        blocks[i].tasks = tasks
        blocks[i].height = max(60, blocks[i].height + delta)
        return true
    }
}
