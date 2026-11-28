import Foundation
import FusenCore
import Observation

/// 1枚のボードの状態。変更は少し遅らせてJSONに保存し、外部（MCP）からの書き込みは監視して取り込む。
@MainActor
@Observable
final class BoardModel {
    struct LinkPrompt: Equatable {
        let blockID: String
        let kind: BlockLink.Kind
    }

    private(set) var board: Board
    var selection: Set<String> = []
    var editingID: String?
    var linkPrompt: LinkPrompt?

    // MARK: ビューポート（保存しない表示状態）。ビュー座標 = ボード座標 × zoom + pan

    var pan: CGSize = .zero
    var zoom: CGFloat = 1
    /// キャンバスの表示サイズ。キャンバスが更新する。
    @ObservationIgnored var viewSize = CGSize(width: 800, height: 600)
    static let zoomRange: ClosedRange<CGFloat> = 0.2...4

    func toBoard(_ p: CGPoint) -> CGPoint {
        CGPoint(x: (p.x - pan.width) / zoom, y: (p.y - pan.height) / zoom)
    }

    func toView(_ r: CGRect) -> CGRect {
        CGRect(x: r.minX * zoom + pan.width, y: r.minY * zoom + pan.height,
               width: r.width * zoom, height: r.height * zoom)
    }

    /// 「新しいブロック」を置く位置（ボード座標）
    var visibleCenter: CGPoint {
        toBoard(CGPoint(x: viewSize.width / 2, y: viewSize.height / 2))
    }

    /// p（ビュー座標、省略時は中央）を固定してズームする
    func zoomBy(_ factor: CGFloat, around p: CGPoint? = nil) {
        let anchor = p ?? CGPoint(x: viewSize.width / 2, y: viewSize.height / 2)
        let b = toBoard(anchor)
        let z = min(max(zoom * factor, Self.zoomRange.lowerBound), Self.zoomRange.upperBound)
        guard z != zoom else { return }
        zoom = z
        pan = CGSize(width: anchor.x - b.x * z, height: anchor.y - b.y * z)
    }

    func resetZoom() {
        zoomBy(1 / zoom)
    }

    func panBy(_ dx: CGFloat, _ dy: CGFloat) {
        pan = CGSize(width: pan.width + dx, height: pan.height + dy)
    }

    /// ビュー座標 p にある一番手前のブロック
    func block(atView p: CGPoint) -> Block? {
        let b = toBoard(p)
        return board.blocks.last { CGRect(x: $0.x, y: $0.y, width: $0.width, height: $0.height).contains(b) }
    }

    /// 右クリック時など: そのブロックが未選択なら選択する
    func selectBlock(atView p: CGPoint) {
        guard let blk = block(atView: p) else { return }
        if editingID != blk.id { editingID = nil }
        if !selection.contains(blk.id) { selection = [blk.id] }
    }
    /// ボードが変わるたびに呼ばれる（付箋ウィンドウの同期用）
    @ObservationIgnored var onBoardChanged: ((Board) -> Void)?

    @ObservationIgnored private let store: BoardStore
    @ObservationIgnored private var lastWritten: Data?
    @ObservationIgnored private var pendingSave: Task<Void, Never>?
    @ObservationIgnored private var watcher: DirectoryWatcher?

    init(boardID: String = "default", store: BoardStore = BoardStore()) {
        self.store = store
        do {
            board = try store.loadOrCreate(boardID, name: "Default")
        } catch {
            NSLog("Fusen: failed to load board \(boardID): \(error)")
            board = Board(id: boardID, name: "Default")
        }
        lastWritten = try? Data(contentsOf: store.fileURL(for: boardID))
        try? store.ensureDirectories()
        watcher = DirectoryWatcher(url: store.boardsDirectory) { [weak self] in
            self?.reloadIfChangedExternally()
        }
    }

    // MARK: - 変更

    func mutate(_ body: (inout Board) -> Void) {
        var next = board
        body(&next)
        guard next != board else { return }
        board = next
        onBoardChanged?(next)
        scheduleSave()
    }

    func updateBlock(_ id: String, _ body: (inout Block) -> Void) {
        mutate { b in
            if let i = b.index(of: id) { body(&b.blocks[i]) }
        }
    }

    @discardableResult
    func addBlock(centeredAt p: CGPoint, text: String = "") -> String {
        let block = Block(text: text, x: (p.x - 80).rounded(), y: (p.y - 50).rounded())
        mutate { $0.blocks.append(block) }
        return block.id
    }

    func addBlockAtCenter() {
        let id = addBlock(centeredAt: visibleCenter)
        selection = [id]
        editingID = id
    }

    func delete(_ ids: Set<String>) {
        mutate { b in ids.forEach { b.removeBlock($0) } }
        selection.subtract(ids)
        if let e = editingID, ids.contains(e) { editingID = nil }
    }

    func deleteSelection() {
        guard editingID == nil, !selection.isEmpty else { return }
        delete(selection)
    }

    func connect(_ from: String, _ to: String, fromSide: Side? = nil, toSide: Side? = nil) {
        mutate { _ = $0.connect(from, to, fromSide: fromSide, toSide: toSide) }
    }

    /// 接続ドラッグ中、ビュー座標 p の下（少し外側まで含む）にあるブロックと、入る辺
    func portTarget(atView p: CGPoint, excluding id: String) -> (block: Block, side: Side)? {
        let margin: CGFloat = 16
        guard let blk = board.blocks.last(where: {
            $0.id != id && toView($0.frame).insetBy(dx: -margin, dy: -margin).contains(p)
        }) else { return nil }
        return (blk, Side.nearestEdge(of: toView(blk.frame), to: p))
    }

    func removeEdge(_ id: String) {
        mutate { $0.edges.removeAll { $0.id == id } }
    }

    func togglePin(_ id: String) {
        updateBlock(id) { $0.pinned.toggle() }
    }

    func addLink(to blockID: String, kind: BlockLink.Kind, target: String) {
        let t = target.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !t.isEmpty else { return }
        updateBlock(blockID) { $0.links.append(BlockLink(kind: kind, target: t)) }
    }

    func removeLink(blockID: String, linkID: String) {
        updateBlock(blockID) { $0.links.removeAll { $0.id == linkID } }
    }

    // MARK: - 保存・監視

    private func scheduleSave() {
        pendingSave?.cancel()
        pendingSave = Task { @MainActor [weak self] in
            try? await Task.sleep(for: .milliseconds(300))
            guard !Task.isCancelled else { return }
            self?.saveNow()
        }
    }

    func saveNow() {
        pendingSave?.cancel()
        pendingSave = nil
        do {
            lastWritten = try store.save(board)
        } catch {
            NSLog("Fusen: save failed: \(error)")
        }
    }

    private func reloadIfChangedExternally() {
        // 未保存のローカル変更があるときはローカルを優先（直後に上書き保存される）
        guard pendingSave == nil else { return }
        guard let data = try? Data(contentsOf: store.fileURL(for: board.id)),
              data != lastWritten,
              let next = try? BoardStore.decode(data)
        else { return }
        lastWritten = data
        guard next != board else { return }
        board = next
        selection = selection.filter { next.block($0) != nil }
        if let e = editingID, next.block(e) == nil { editingID = nil }
        onBoardChanged?(next)
    }
}

/// ディレクトリ内の変更（アトミック書き込みによるリネームを含む）を通知する。
final class DirectoryWatcher {
    private let source: DispatchSourceFileSystemObject

    init?(url: URL, onChange: @escaping @MainActor () -> Void) {
        let fd = open(url.path, O_EVTONLY)
        guard fd >= 0 else { return nil }
        source = DispatchSource.makeFileSystemObjectSource(
            fileDescriptor: fd, eventMask: [.write, .rename, .delete], queue: .main
        )
        source.setEventHandler { MainActor.assumeIsolated { onChange() } }
        source.setCancelHandler { close(fd) }
        source.resume()
    }

    deinit { source.cancel() }
}
