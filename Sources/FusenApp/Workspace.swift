import AppKit
import FusenCore
import Observation
import UniformTypeIdentifiers

/// 開いているドキュメント（図の JSON ファイル）とタブの状態。
/// 開いている一覧は UserDefaults と ~/.fusen/open.json（CLI 向け）に書き出す。
@MainActor
@Observable
final class Workspace {
    private(set) var documents: [BoardModel] = []
    var currentID: String? {
        didSet { if oldValue != currentID { persist() } }
    }
    /// アウトライン（ツリー）サイドバーを出すか
    var showOutline: Bool = UserDefaults.standard.object(forKey: "showOutline") as? Bool ?? true {
        didSet { UserDefaults.standard.set(showOutline, forKey: "showOutline") }
    }
    /// タブの名前変更中のドキュメント
    var renaming: BoardModel?
    var errorMessage: String?

    @ObservationIgnored private var stickies: [String: StickyManager] = [:]
    @ObservationIgnored private let store = BoardStore()
    private static let openKey = "openDocuments"
    private static let currentKey = "currentDocument"

    var current: BoardModel? {
        documents.first { $0.id == currentID } ?? documents.first
    }

    /// 前回開いていたドキュメントを開き直す。なければ default ボード。
    func restore() {
        let paths = UserDefaults.standard.stringArray(forKey: Self.openKey) ?? []
        for p in paths where FileManager.default.fileExists(atPath: p) {
            open(URL(fileURLWithPath: p), select: false)
        }
        if documents.isEmpty {
            open(store.fileURL(for: "default"), select: false)
        }
        let saved = UserDefaults.standard.string(forKey: Self.currentKey)
        currentID = documents.first { $0.id == saved }?.id ?? documents.first?.id
        persist()
    }

    @discardableResult
    func open(_ url: URL, select: Bool = true) -> Bool {
        let url = url.standardizedFileURL
        if let existing = documents.first(where: { $0.id == url.path }) {
            if select { currentID = existing.id }
            return true
        }
        do {
            let model = try BoardModel(url: url, store: store)
            model.openDocuments = { [weak self] urls in self?.openDropped(urls) ?? false }
            documents.append(model)
            stickies[model.id] = StickyManager(model: model) { [weak self, weak model] blockID in
                guard let self, let model else { return }
                self.showInBoard(model, blockID)
            }
            if select { currentID = model.id }
            persist()
            return true
        } catch {
            errorMessage = "\(url.lastPathComponent) を開けませんでした: \(error.localizedDescription)"
            return false
        }
    }

    /// ~/.fusen/boards に新しい図を作って開く
    func newDocument() {
        let existing = Set(store.listBoardIDs())
        var n = 1
        while existing.contains("untitled-\(n)") { n += 1 }
        let url = store.fileURL(for: "untitled-\(n)")
        do {
            try store.save(Board(id: "untitled-\(n)", name: "無題 \(n)"), to: url)
        } catch {
            errorMessage = "作成できませんでした: \(error.localizedDescription)"
            return
        }
        open(url)
    }

    func showOpenPanel() {
        let panel = NSOpenPanel()
        panel.allowedContentTypes = [.json]
        panel.allowsMultipleSelection = true
        panel.directoryURL = store.boardsDirectory
        guard panel.runModal() == .OK else { return }
        for url in panel.urls { open(url) }
    }

    /// ドロップされたファイルを開く（.json 以外は無視）
    func openDropped(_ urls: [URL]) -> Bool {
        let jsons = urls.filter { $0.pathExtension.lowercased() == "json" }
        guard !jsons.isEmpty else { return false }
        for url in jsons { open(url) }
        return true
    }

    func close(_ id: String) {
        guard let i = documents.firstIndex(where: { $0.id == id }) else { return }
        documents[i].saveNow()
        stickies[id]?.closeAll()
        stickies[id] = nil
        documents.remove(at: i)
        if currentID == id {
            currentID = documents.indices.contains(i) ? documents[i].id : documents.last?.id
        }
        persist()
    }

    /// メインウィンドウを開く（ContentView が覚えさせる。閉じていても開き直せる）
    @ObservationIgnored var openMainWindow: (() -> Void)?

    /// 付箋から: その図のタブに切り替えてノートを選び、見える位置まで動かす
    func showInBoard(_ model: BoardModel, _ blockID: String) {
        currentID = model.id
        model.selection = [blockID]
        model.editingID = nil
        openMainWindow?()
        NSApp.activate(ignoringOtherApps: true)
        // キャンバスの大きさが決まってからスクロールする
        DispatchQueue.main.async { model.reveal(blockID) }
    }

    func closeCurrent() {
        if let id = current?.id { close(id) }
    }

    func selectNext(_ offset: Int) {
        guard let cur = current, let i = documents.firstIndex(where: { $0 === cur }), !documents.isEmpty else { return }
        currentID = documents[(i + offset + documents.count) % documents.count].id
    }

    func saveAll() {
        documents.forEach { $0.saveNow() }
    }

    func persist() {
        UserDefaults.standard.set(documents.map(\.id), forKey: Self.openKey)
        UserDefaults.standard.set(currentID, forKey: Self.currentKey)
        store.writeOpenDocuments(documents.map { .init(path: $0.id, name: $0.board.name) })
    }
}
