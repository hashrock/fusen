import Foundation

/// work-notes のフォルダ（`~/work-notes/YYYY-MM-DD-<slug>`）にある `task.json`。
/// 書くのは work-notes CLI。こちらは読むだけで、知らない項目は無視する。
public struct WorkNote: Equatable, Sendable {
    public enum Status: Equatable, Sendable {
        /// planned は未着手（期限の「着手する」で active にする）
        case planned, active, done, dropped
        case other(String)

        init(_ raw: String) {
            switch raw {
            case "planned": self = .planned
            case "active": self = .active
            case "done": self = .done
            case "dropped": self = .dropped
            default: self = .other(raw)
            }
        }

        public var label: String {
            switch self {
            case .planned: return "planned"
            case .active: return "active"
            case .done: return "done"
            case .dropped: return "dropped"
            case .other(let s): return s
            }
        }

        /// 終わった件（薄く表示する）
        public var isClosed: Bool { self == .done || self == .dropped }
    }

    public struct Record: Equatable, Sendable {
        public var at: String
        public var what: String
        public var text: String
    }

    /// `what` ごとの集計。並びは既知の種類（review simplify test check understood）が先、ほかは出てきた順。
    public struct Badge: Equatable, Sendable {
        public var what: String
        public var count: Int
        /// いちばん新しい記録
        public var latest: Record
    }

    public struct Todo: Equatable, Sendable {
        public var text: String
        public var done: Bool
    }

    public static let knownWhats = ["review", "simplify", "test", "check", "understood"]

    public var title: String
    public var status: Status
    public var next: String
    public var records: [Record]
    /// カードの本文（省略可）
    public var body: String
    /// カードのチェックリスト（省略可）
    public var todos: [Todo]
    /// 関連先: PR・Issue・URL・herdr:名前（省略可）
    public var links: [String]
    /// 期限（"yyyy-MM-dd"、省略可）
    public var start: String?
    public var due: String?
    /// 作業するリポジトリのフォルダ（省略可）
    public var project: String?

    public init(title: String = "", status: Status = .active, next: String = "", records: [Record] = [],
                body: String = "", todos: [Todo] = [], links: [String] = [],
                start: String? = nil, due: String? = nil, project: String? = nil) {
        self.title = title
        self.status = status
        self.next = next
        self.records = records
        self.body = body
        self.todos = todos
        self.links = links
        self.start = start
        self.due = due
        self.project = project
    }

    /// 型が違う項目や欠けた項目は空として読む。JSON のオブジェクトでなければ throw する。
    public static func parse(_ data: Data) throws -> WorkNote {
        guard let json = try JSONSerialization.jsonObject(with: data) as? [String: Any] else {
            throw ToolError("task.json がオブジェクトではありません")
        }
        let records = (json["records"] as? [Any] ?? []).compactMap { item -> Record? in
            guard let r = item as? [String: Any], let what = r["what"] as? String, !what.isEmpty else { return nil }
            return Record(at: r["at"] as? String ?? "", what: what, text: r["text"] as? String ?? "")
        }
        let todos = (json["todos"] as? [Any] ?? []).compactMap { item -> Todo? in
            guard let t = item as? [String: Any], let text = t["text"] as? String else { return nil }
            return Todo(text: text, done: t["done"] as? Bool ?? false)
        }
        return WorkNote(
            title: json["title"] as? String ?? "",
            status: Status(json["status"] as? String ?? "active"),
            next: json["next"] as? String ?? "",
            records: records,
            body: json["body"] as? String ?? "",
            todos: todos,
            links: (json["links"] as? [Any] ?? []).compactMap { $0 as? String }.filter { !$0.isEmpty },
            start: json["start"] as? String,
            due: json["due"] as? String,
            project: (json["project"] as? String).flatMap { $0.isEmpty ? nil : $0 }
        )
    }

    public var badges: [Badge] {
        var order: [String] = []
        var byWhat: [String: Badge] = [:]
        for r in records {
            if var b = byWhat[r.what] {
                b.count += 1
                if r.at >= b.latest.at { b.latest = r }
                byWhat[r.what] = b
            } else {
                order.append(r.what)
                byWhat[r.what] = Badge(what: r.what, count: 1, latest: r)
            }
        }
        let known = Self.knownWhats.filter { byWhat[$0] != nil }
        let rest = order.filter { !Self.knownWhats.contains($0) }
        return (known + rest).compactMap { byWhat[$0] }
    }
}

public enum WorkNotes {
    /// work-notes の置き場所。`WORK_NOTES_DIR` があればそれ、なければ `~/work-notes`。
    public static func rootDirectory(
        environment: [String: String] = ProcessInfo.processInfo.environment,
        home: URL = FileManager.default.homeDirectoryForCurrentUser
    ) -> URL {
        if let d = environment["WORK_NOTES_DIR"], !d.isEmpty {
            return URL(fileURLWithPath: (d as NSString).expandingTildeInPath, isDirectory: true)
        }
        return home.appendingPathComponent("work-notes", isDirectory: true)
    }

    /// work-notes のフォルダ（task.json がある）へのリンクか
    public static func hasTask(_ link: BlockLink) -> Bool {
        link.kind == .folder && FileManager.default.fileExists(atPath: taskFile(forFolder: link.target).path)
    }

    /// カードとして置くフォルダ。task.json のパスを渡されたらそのフォルダにし、~ で短くする
    public static func cardSource(_ path: String) -> String {
        var url = URL(fileURLWithPath: (path as NSString).expandingTildeInPath).standardizedFileURL
        if url.lastPathComponent == "task.json" { url.deleteLastPathComponent() }
        return (url.path as NSString).abbreviatingWithTildeInPath
    }

    public static func readNote(folder: String) -> WorkNote? {
        try? WorkNote.parse(Data(contentsOf: taskFile(forFolder: folder)))
    }

    /// カードの高さの見積もり（中身が収まるように）。表示側と同じ行の積み方で数える
    public static func cardHeight(_ note: WorkNote?, width: Double) -> Double {
        guard let note else { return 120 }
        let inner = max(80, width - 20)
        var h = 10.0 + 24          // 上の余白 + 見出し（status と件名）
        if !note.body.isEmpty {
            // 1 文字 13pt 前後で折り返すとみて、最大 4 行
            let lines = note.body.split(separator: "\n", omittingEmptySubsequences: false).reduce(0.0) { acc, line in
                acc + max(1, (Double(line.count) * 13 / inner).rounded(.up))
            }
            h += min(4, lines) * 17 + 4
        }
        h += Double(note.todos.count) * 20
        if !note.next.isEmpty { h += 18 }
        if !note.records.isEmpty { h += 20 }
        h += 24 + 10               // リンクのチップ + 下の余白
        if note.due != nil { h += Board.deadlineRowHeight }
        return h.rounded()
    }

    /// フォルダリンクの target から task.json の場所を出す
    public static func taskFile(forFolder target: String) -> URL {
        URL(fileURLWithPath: (target as NSString).expandingTildeInPath, isDirectory: true)
            .appendingPathComponent("task.json")
    }
}
