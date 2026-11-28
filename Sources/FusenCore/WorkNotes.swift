import Foundation

/// work-notes のフォルダ（`~/work-notes/YYYY-MM-DD-<slug>`）にある `task.json`。
/// 書くのは work-notes CLI。こちらは読むだけで、知らない項目は無視する。
public struct WorkNote: Equatable, Sendable {
    public enum Status: Equatable, Sendable {
        case active, done, dropped
        case other(String)

        init(_ raw: String) {
            switch raw {
            case "active": self = .active
            case "done": self = .done
            case "dropped": self = .dropped
            default: self = .other(raw)
            }
        }

        public var label: String {
            switch self {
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

    public static let knownWhats = ["review", "simplify", "test", "check", "understood"]

    public var title: String
    public var status: Status
    public var next: String
    public var records: [Record]

    public init(title: String = "", status: Status = .active, next: String = "", records: [Record] = []) {
        self.title = title
        self.status = status
        self.next = next
        self.records = records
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
        return WorkNote(
            title: json["title"] as? String ?? "",
            status: Status(json["status"] as? String ?? "active"),
            next: json["next"] as? String ?? "",
            records: records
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

    /// フォルダリンクの target から task.json の場所を出す
    public static func taskFile(forFolder target: String) -> URL {
        URL(fileURLWithPath: (target as NSString).expandingTildeInPath, isDirectory: true)
            .appendingPathComponent("task.json")
    }
}
