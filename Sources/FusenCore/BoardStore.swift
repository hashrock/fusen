import Foundation

public enum BoardStoreError: Error, LocalizedError {
    case invalidBoardID(String)

    public var errorDescription: String? {
        switch self {
        case .invalidBoardID(let id): return "不正なボードID: \(id)（英数字・-・_ のみ）"
        }
    }
}

/// ボードを `~/.fusen/boards/{id}.json` に保存する。
/// アプリと MCP サーバーの両方がこのファイルを直接読み書きし、アプリはディレクトリ監視で変更を拾う。
/// 環境変数 `FUSEN_HOME` で保存先を変えられる。
public struct BoardStore: Sendable {
    public let root: URL

    public init(root: URL? = nil) {
        if let root {
            self.root = root
        } else if let env = ProcessInfo.processInfo.environment["FUSEN_HOME"], !env.isEmpty {
            self.root = URL(fileURLWithPath: (env as NSString).expandingTildeInPath, isDirectory: true)
        } else {
            self.root = FileManager.default.homeDirectoryForCurrentUser
                .appendingPathComponent(".fusen", isDirectory: true)
        }
    }

    public var boardsDirectory: URL {
        root.appendingPathComponent("boards", isDirectory: true)
    }

    public func fileURL(for id: String) -> URL {
        boardsDirectory.appendingPathComponent("\(id).json")
    }

    public func ensureDirectories() throws {
        try FileManager.default.createDirectory(at: boardsDirectory, withIntermediateDirectories: true)
    }

    public static func validate(_ id: String) throws {
        let ok = !id.isEmpty && id.unicodeScalars.allSatisfy {
            CharacterSet.alphanumerics.contains($0) || $0 == "-" || $0 == "_"
        }
        if !ok { throw BoardStoreError.invalidBoardID(id) }
    }

    /// ボードの指定（ID またはファイルパス）をファイルの場所に変換する。
    /// "/" を含むか ".json" で終わればパス（~ と相対パス可）、それ以外は boards ディレクトリのID。
    public func url(for ref: String) throws -> URL {
        if ref.contains("/") || ref.hasSuffix(".json") {
            return URL(fileURLWithPath: (ref as NSString).expandingTildeInPath).standardizedFileURL
        }
        try Self.validate(ref)
        return fileURL(for: ref)
    }

    public func load(at url: URL) throws -> Board {
        var board = try Self.decode(Data(contentsOf: url))
        if board.id.isEmpty { board.id = url.deletingPathExtension().lastPathComponent }
        return board
    }

    public func loadOrCreate(at url: URL, name: String? = nil) throws -> Board {
        if FileManager.default.fileExists(atPath: url.path) { return try load(at: url) }
        let stem = url.deletingPathExtension().lastPathComponent
        let board = Board(id: stem, name: name ?? stem)
        try save(board, to: url)
        return board
    }

    @discardableResult
    public func save(_ board: Board, to url: URL) throws -> Data {
        try FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
        let data = try Self.encode(board)
        try data.write(to: url, options: .atomic)
        return data
    }

    /// アプリで開いているドキュメントの一覧（アプリが書き出す）
    public var openDocumentsFile: URL { root.appendingPathComponent("open.json") }

    public struct OpenDocument: Codable, Sendable {
        public var path: String
        public var name: String
        public init(path: String, name: String) { self.path = path; self.name = name }
    }

    public func openDocuments() -> [OpenDocument] {
        guard let data = try? Data(contentsOf: openDocumentsFile) else { return [] }
        return (try? JSONDecoder().decode([OpenDocument].self, from: data)) ?? []
    }

    public func writeOpenDocuments(_ docs: [OpenDocument]) {
        try? FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.prettyPrinted, .withoutEscapingSlashes]
        try? encoder.encode(docs).write(to: openDocumentsFile, options: .atomic)
    }

    public func listBoardIDs() -> [String] {
        let files = (try? FileManager.default.contentsOfDirectory(at: boardsDirectory, includingPropertiesForKeys: nil)) ?? []
        return files
            .filter { $0.pathExtension == "json" }
            .map { $0.deletingPathExtension().lastPathComponent }
            .sorted()
    }

    public func load(_ id: String) throws -> Board {
        try Self.validate(id)
        return try Self.decode(Data(contentsOf: fileURL(for: id)))
    }

    public func loadOrCreate(_ id: String, name: String? = nil) throws -> Board {
        try Self.validate(id)
        if FileManager.default.fileExists(atPath: fileURL(for: id).path) {
            return try load(id)
        }
        let board = Board(id: id, name: name ?? id)
        try save(board)
        return board
    }

    /// アトミックに書き込み、書いたバイト列を返す（アプリ側で自分の書き込みを見分けるため）。
    @discardableResult
    public func save(_ board: Board) throws -> Data {
        try Self.validate(board.id)
        try ensureDirectories()
        let data = try Self.encode(board)
        try data.write(to: fileURL(for: board.id), options: .atomic)
        return data
    }

    /// 読み込み → 変更 → 保存。ref はボードID またはファイルパス。
    @discardableResult
    public func update<T>(_ ref: String, _ body: (inout Board) throws -> T) throws -> T {
        let url = try url(for: ref)
        var board = try loadOrCreate(at: url)
        let result = try body(&board)
        try save(board, to: url)
        return result
    }

    public static func encode(_ board: Board) throws -> Data {
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys, .withoutEscapingSlashes]
        return try encoder.encode(board)
    }

    public static func decode(_ data: Data) throws -> Board {
        try JSONDecoder().decode(Board.self, from: data)
    }
}
