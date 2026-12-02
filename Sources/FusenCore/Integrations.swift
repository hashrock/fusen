import Foundation

// ノートから外の道具（work-notes・herdr）の入れ物を作る。アプリと CLI で共有する。

extension WorkNotes {
    /// 件名からフォルダ名の slug を作る（英数字だけ。なければ fallback）
    public static func slug(from title: String, fallback: String) -> String {
        var words: [String] = []
        var current = ""
        for ch in title.lowercased() {
            if ch.isASCII && (ch.isLetter || ch.isNumber) {
                current.append(ch)
            } else if !current.isEmpty {
                words.append(current)
                current = ""
            }
        }
        if !current.isEmpty { words.append(current) }
        var slug = ""
        for w in words where slug.count + w.count < 40 {
            slug += (slug.isEmpty ? "" : "-") + w
        }
        return slug.isEmpty ? fallback : slug
    }

    /// `work-notes new` と同じ形で件を作る（日付つきのフォルダ・task.json・context.md）。フォルダを ~ 付きで返す
    /// todos は task.json の todos にそのまま入れる項目（{"text", "done"} など）
    public static func create(slug: String, title: String, body: String = "", links: [String] = [], todos: [Any] = [],
                              root: URL = rootDirectory(), now: Date = Date()) throws -> String {
        let f = DateFormatter()
        f.locale = Locale(identifier: "en_US_POSIX")
        f.dateFormat = "yyyy-MM-dd"
        let dir = root.appendingPathComponent("\(f.string(from: now))-\(slug)", isDirectory: true)
        let fm = FileManager.default
        if fm.fileExists(atPath: dir.path) { throw ToolError("もうあります: \(dir.path)") }
        try fm.createDirectory(at: dir, withIntermediateDirectories: true)
        var task: [String: Any] = ["title": title, "status": "active", "next": "", "records": [Any]()]
        if !body.isEmpty { task["body"] = body }
        if !links.isEmpty { task["links"] = links }
        if !todos.isEmpty { task["todos"] = todos }
        var data = try JSONSerialization.data(withJSONObject: task, options: [.prettyPrinted, .sortedKeys, .withoutEscapingSlashes])
        data.append(0x0A)
        try data.write(to: dir.appendingPathComponent("task.json"), options: .atomic)
        try Data("# \(title)\n".utf8).write(to: dir.appendingPathComponent("context.md"))
        return (dir.path as NSString).abbreviatingWithTildeInPath
    }
}

public enum Herdr {
    /// herdr-app の場所。Finder から起動したアプリは PATH が短いので、よくある場所も探す
    public static func appExecutable() -> String? {
        let fm = FileManager.default
        let home = fm.homeDirectoryForCurrentUser.path
        let path = (ProcessInfo.processInfo.environment["PATH"] ?? "").split(separator: ":").map { "\($0)/herdr-app" }
        let candidates = path + ["\(home)/.local/bin/herdr-app", "/opt/homebrew/bin/herdr-app", "/usr/local/bin/herdr-app",
                                 "/Applications/Herdr.app/Contents/MacOS/Herdr"]
        return candidates.first { fm.isExecutableFile(atPath: $0) }
    }

    /// herdr のウィンドウに space を作る（folder がターミナルの作業場所）。できたターミナルの ID を返す
    public static func newSpace(name: String, folder: String) throws -> String {
        guard let exe = appExecutable() else { throw ToolError("herdr-app が見つかりません") }
        let dir = (folder as NSString).expandingTildeInPath
        var isDir: ObjCBool = false
        guard FileManager.default.fileExists(atPath: dir, isDirectory: &isDir), isDir.boolValue else {
            throw ToolError("フォルダがありません: \(folder)")
        }
        let p = Process()
        p.executableURL = URL(fileURLWithPath: exe)
        p.arguments = ["do", "space.new", "--name", name, "--folder", dir]
        let out = Pipe(), err = Pipe()
        p.standardOutput = out
        p.standardError = err
        try p.run()
        let data = out.fileHandleForReading.readDataToEndOfFile()
        let errData = err.fileHandleForReading.readDataToEndOfFile()
        p.waitUntilExit()
        let json = (try? JSONSerialization.jsonObject(with: data)) as? [String: Any]
        if let msg = json?["error"] as? String { throw ToolError("herdr: \(msg)") }
        guard p.terminationStatus == 0, let terminal = json?["terminal"] as? String else {
            let msg = String(decoding: errData.isEmpty ? data : errData, as: UTF8.self).trimmingCharacters(in: .whitespacesAndNewlines)
            throw ToolError("herdr の space を作れませんでした" + (msg.isEmpty ? "" : ": \(msg)"))
        }
        return terminal
    }
}

extension Herdr {
    /// herdr のウィンドウでそのターミナルを表示する
    public static func focus(terminal: String) -> Bool {
        guard let exe = appExecutable() else { return false }
        let p = Process()
        p.executableURL = URL(fileURLWithPath: exe)
        p.arguments = ["do", "agent.focus", "--terminal", terminal]
        p.standardOutput = FileHandle.nullDevice
        p.standardError = FileHandle.nullDevice
        guard (try? p.run()) != nil else { return false }
        p.waitUntilExit()
        return p.terminationStatus == 0
    }
}

extension Block {
    /// 1 行目（件名として使う）
    public var titleLine: String {
        text.split(separator: "\n", omittingEmptySubsequences: true).first.map {
            String($0).trimmingCharacters(in: .whitespaces)
        } ?? ""
    }

    /// 紐付けたプロジェクトのフォルダ
    public var project: String? { links.first { $0.kind == .project }?.target }
}

extension Board {
    /// プロジェクトのフォルダを紐付ける（1 つだけ。前のは置き換える）。nil なら外す
    public mutating func setProject(_ path: String?, of blockID: String) {
        guard let i = index(of: blockID) else { return }
        blocks[i].links.removeAll { $0.kind == .project }
        if let path, !path.isEmpty {
            blocks[i].links.insert(BlockLink(kind: .project, target: Self.projectPath(path)), at: 0)
        }
    }

    /// プロジェクトのフォルダを ~ で短くした形にする
    static func projectPath(_ path: String) -> String {
        (URL(fileURLWithPath: (path as NSString).expandingTildeInPath).standardizedFileURL.path as NSString)
            .abbreviatingWithTildeInPath
    }

    /// 紐付けたプロジェクトのフォルダ。カードは task.json の project
    public func project(of blockID: String) -> String? {
        guard let b = block(blockID) else { return nil }
        return b.isCard ? b.source.flatMap(WorkNotes.readNote)?.project : b.project
    }

    /// ノートから work-notes の件を作ってフォルダをリンクする。件名は 1 行目、残りは本文
    public mutating func createWorkNote(for blockID: String, slug: String? = nil, root: URL = WorkNotes.rootDirectory()) throws -> String {
        guard let b = block(blockID), !b.isGroup, !b.isCard else { throw ToolError("work-note はノートから作れます") }
        let title = b.titleLine.isEmpty ? "無題" : b.titleLine
        let body = b.text.split(separator: "\n", omittingEmptySubsequences: false).dropFirst()
            .joined(separator: "\n").trimmingCharacters(in: .whitespacesAndNewlines)
        let folder = try WorkNotes.create(slug: slug ?? WorkNotes.slug(from: title, fallback: "note-\(b.id)"),
                                          title: title, body: body, links: b.project.map { [$0] } ?? [], root: root)
        addLink(BlockLink(kind: .folder, target: folder), to: blockID)
        return folder
    }

    /// 紐付けたプロジェクトのフォルダで herdr の space を作り、そのターミナルをリンクする
    public mutating func createSpace(for blockID: String) throws -> String {
        guard let b = block(blockID) else { throw ToolError("ブロックがありません") }
        guard let project = project(of: blockID) else {
            throw ToolError("先にプロジェクトのフォルダを紐付けてください（fusen set <ref> --project <フォルダ>）")
        }
        let name = b.titleLine.isEmpty ? (project as NSString).lastPathComponent : String(b.titleLine.prefix(40))
        let terminal = try Herdr.newSpace(name: name, folder: project)
        addLink(BlockLink(kind: .herdr, target: terminal, title: name), to: blockID)
        return terminal
    }
}
