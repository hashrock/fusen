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

    /// 読み込み → 変更 → 保存。
    @discardableResult
    public func update<T>(_ id: String, _ body: (inout Board) throws -> T) throws -> T {
        var board = try loadOrCreate(id)
        let result = try body(&board)
        try save(board)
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
