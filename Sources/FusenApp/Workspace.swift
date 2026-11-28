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

    /// 自動保存する default ボードのファイル
    var defaultBoardURL: URL { store.fileURL(for: "default").standardizedFileURL }

    /// 前回開いていたドキュメントを開き直す。なければ default ボード。
    func restore() {
        let paths = UserDefaults.standard.stringArray(forKey: Self.openKey) ?? []
        for p in paths where FileManager.default.fileExists(atPath: p) {
            open(URL(fileURLWithPath: p), select: false)
        }
        if documents.isEmpty {
            open(defaultBoardURL, select: false)
        }
        // 以前は ID にパスを入れていたので、パスで覚える
        let saved = UserDefaults.standard.string(forKey: Self.currentKey)
        currentID = documents.first { $0.url?.path == saved }?.id ?? documents.first?.id
        persist()
    }

    func document(at url: URL) -> BoardModel? {
        let path = url.standardizedFileURL.path
        return documents.first { $0.url?.path == path }
    }

    @discardableResult
    func open(_ url: URL, select: Bool = true) -> Bool {
        let url = url.standardizedFileURL
        if let existing = document(at: url) {
            if select { currentID = existing.id }
            return true
        }
        do {
            add(try BoardModel(url: url, store: store, autosaves: url == defaultBoardURL), select: select)
            return true
        } catch {
            errorMessage = "\(url.lastPathComponent) を開けませんでした: \(error.localizedDescription)"
            return false
        }
    }

    private func add(_ model: BoardModel, select: Bool) {
        model.openDocuments = { [weak self] urls in self?.openDropped(urls) ?? false }
        documents.append(model)
        stickies[model.id] = StickyManager(model: model) { [weak self, weak model] blockID in
            guard let self, let model else { return }
            self.showInBoard(model, blockID)
        }
        if select { currentID = model.id }
        persist()
    }

    /// 新しい図（無題）を開く。ファイルは最初の保存で作る
    func newDocument() {
        let names = Set(documents.map(\.board.name))
        var n = 1
        while names.contains("無題 \(n)") { n += 1 }
        add(BoardModel(untitled: "無題 \(n)", store: store), select: true)
    }

    func showOpenPanel() {
        let panel = NSOpenPanel()
        panel.allowedContentTypes = [.json]
        panel.allowsMultipleSelection = true
        panel.directoryURL = current?.url?.deletingLastPathComponent() ?? store.boardsDirectory
        guard panel.runModal() == .OK else { return }
        for url in panel.urls { open(url) }
    }

    // MARK: 保存

    /// 保存する。無題なら場所を聞く。保存できたら true
    @discardableResult
    func save(_ model: BoardModel) -> Bool {
        if model.isUntitled { return saveAs(model) }
        do {
            try model.save()
            return true
        } catch {
            errorMessage = "保存できませんでした: \(error.localizedDescription)"
            return false
        }
    }

    /// 別名で保存する（default ボードは場所を変えない）
    @discardableResult
    func saveAs(_ model: BoardModel) -> Bool {
        guard !model.autosaves else { return save(model) }
        let panel = NSSavePanel()
        panel.allowedContentTypes = [.json]
        panel.canCreateDirectories = true
        panel.nameFieldStringValue = (model.url?.lastPathComponent) ?? Self.fileName(for: model.board.name)
        panel.directoryURL = model.url?.deletingLastPathComponent() ?? store.boardsDirectory
        guard panel.runModal() == .OK, let url = panel.url else { return false }
        if let other = document(at: url), other !== model {
            errorMessage = "\(url.lastPathComponent) は別のタブで開いています"
            return false
        }
        if url.standardizedFileURL == defaultBoardURL {
            errorMessage = "default ボードには保存できません"
            return false
        }
        do {
            try model.save(to: url)
            persist()
            return true
        } catch {
            errorMessage = "保存できませんでした: \(error.localizedDescription)"
            return false
        }
    }

    /// 名前からファイル名を作る（パスに使えない文字は - に）
    static func fileName(for name: String) -> String {
        let bad = CharacterSet(charactersIn: "/:\\").union(.newlines)
        let stem = name.components(separatedBy: bad).joined(separator: "-").trimmingCharacters(in: .whitespaces)
        return (stem.isEmpty ? "untitled" : stem) + ".json"
    }

    /// 未保存の変更があれば、保存するか聞く。閉じてよければ true
    func confirmDiscard(_ model: BoardModel) -> Bool {
        guard model.isDirty else { return true }
        currentID = model.id
        let alert = NSAlert()
        alert.messageText = "「\(model.board.name)」への変更を保存しますか？"
        alert.informativeText = "保存しないと、変更は失われます。"
        alert.addButton(withTitle: "保存")
        alert.addButton(withTitle: "キャンセル")
        alert.addButton(withTitle: "保存しない")
        switch alert.runModal() {
        case .alertFirstButtonReturn: return save(model)
        case .alertThirdButtonReturn: return true
        default: return false
        }
    }

    /// 終了前に、未保存のドキュメントを 1 つずつ確認する。やめるなら false
    func confirmTermination() -> Bool {
        documents.filter(\.isDirty).allSatisfy { confirmDiscard($0) }
    }

    /// ドロップされたファイルを開く（.json 以外は無視）
    func openDropped(_ urls: [URL]) -> Bool {
        let jsons = urls.filter { $0.pathExtension.lowercased() == "json" }
        guard !jsons.isEmpty else { return false }
        for url in jsons { open(url) }
        return true
    }

    func close(_ id: String) {
        guard let i = documents.firstIndex(where: { $0.id == id }), confirmDiscard(documents[i]) else { return }
        documents[i].flushAutosave()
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

    /// 終了時: 自動保存の待ちを書き出す（自動保存しないものは confirmTermination で確認済み）
    func flushAutosaves() {
        documents.forEach { $0.flushAutosave() }
    }

    /// 開いている一覧を書き出す。無題（ファイルなし）は含めない
    func persist() {
        let saved = documents.filter { $0.url != nil }
        UserDefaults.standard.set(saved.map { $0.url!.path }, forKey: Self.openKey)
        UserDefaults.standard.set(current?.url?.path, forKey: Self.currentKey)
        store.writeOpenDocuments(saved.map { .init(path: $0.url!.path, name: $0.board.name) })
    }
}
