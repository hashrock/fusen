import AppKit
import Foundation
import FusenCore
import Observation

/// 1つの図（JSON ファイル1つ）の状態。外部（CLI）からの書き込みは監視して取り込む。
/// default ボードは変更を少し遅らせて自動保存する。ほかは一般的なエディタと同じく ⌘S で保存し、
/// 新規（無題）のうちはファイルを持たない。
@MainActor
@Observable
final class BoardModel: Identifiable {
    struct LinkPrompt: Equatable {
        let blockID: String
        let kind: BlockLink.Kind
    }

    /// ファイルの場所。新規（無題）のうちは nil
    private(set) var url: URL?
    /// タブ・付箋の識別用。別名で保存して場所が変わっても変えない
    nonisolated let id: String = UUID().uuidString
    /// 変更を自動保存するか（default ボード）。false なら ⌘S で保存する
    let autosaves: Bool
    /// 保存していない変更がある（自動保存しないドキュメントのみ）
    private(set) var isDirty = false
    /// 未保存の変更があるうちに、ファイルが外部で書き換わった
    var externalChangePending = false

    private(set) var board: Board
    var selection: Set<String> = []
    /// 選択中の矢印（ブロックを選ぶと外れる）
    var selectedEdge: String?
    var editingID: String?
    /// 次に編集を始めるノートのどこにカーソルを置くか
    var editCursor: EditCursor = .end
    var linkPrompt: LinkPrompt?
    /// 期限のカレンダーを開いているノート
    var deadlinePopover: DeadlinePopover?
    /// 範囲選択中の矩形（ビュー座標）
    var marquee: CGRect?
    @ObservationIgnored private var marqueeBase: Set<String> = []

    /// ⇧ か ⌘ を押しているか（選択に足す・外す）
    static var additiveModifier: Bool {
        !NSEvent.modifierFlags.intersection([.shift, .command]).isEmpty
    }

    /// クリックでの選択。⇧ / ⌘ を押していれば足したり外したりする
    func click(_ id: String) {
        if editingID != id { editingID = nil }
        selectedEdge = nil
        if Self.additiveModifier {
            if selection.contains(id) { selection.remove(id) } else { selection.insert(id) }
        } else {
            selection = [id]
        }
    }

    /// 範囲選択。ノートは枠にかかれば、グループは枠に収まれば選ぶ。⇧ / ⌘ なら今の選択に足す。
    func marqueeChanged(from a: CGPoint, to b: CGPoint) {
        if marquee == nil {
            marqueeBase = Self.additiveModifier ? selection : []
            editingID = nil
            selectedEdge = nil
            }
        let r = CGRect(x: min(a.x, b.x), y: min(a.y, b.y), width: abs(b.x - a.x), height: abs(b.y - a.y))
        marquee = r
        var hits = Set<String>()
        for blk in board.blocks {
            let f = toView(blk.frame)
            if blk.isGroup ? r.contains(f) : r.intersects(f) { hits.insert(blk.id) }
        }
        selection = marqueeBase.union(hits)
    }

    func marqueeEnded() {
        marquee = nil
    }

    func selectAll() {
        editingID = nil
        selectedEdge = nil
        selection = Set(board.blocks.map(\.id))
    }

    // MARK: ビューポート（保存しない表示状態）。ビュー座標 = ボード座標 × zoom + pan

    var pan: CGSize = .zero
    /// 表示上の倍率（100% = 1）
    var zoom: CGFloat = 1
    /// 100% のときに実際に描く倍率。図の座標 1 を画面の 1.25pt で描くと文字が読みやすい
    static let baseScale: CGFloat = 1.25
    /// 実際に描く倍率（座標変換・描画はこちらを使う）
    var scale: CGFloat { zoom * Self.baseScale }
    /// キャンバスの表示サイズ。キャンバスが更新する。
    @ObservationIgnored var viewSize = CGSize(width: 800, height: 600)
    static let zoomRange: ClosedRange<CGFloat> = 0.2...4

    func toBoard(_ p: CGPoint) -> CGPoint {
        CGPoint(x: (p.x - pan.width) / scale, y: (p.y - pan.height) / scale)
    }

    func toView(_ r: CGRect) -> CGRect {
        CGRect(x: r.minX * scale + pan.width, y: r.minY * scale + pan.height,
               width: r.width * scale, height: r.height * scale)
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
        pan = CGSize(width: anchor.x - b.x * scale, height: anchor.y - b.y * scale)
    }

    func resetZoom() {
        zoomBy(1 / zoom)
    }

    func panBy(_ dx: CGFloat, _ dy: CGFloat) {
        pan = CGSize(width: pan.width + dx, height: pan.height + dy)
    }

    // MARK: 描画順・当たり判定

    /// 背面から描くグループ（親が奥、子が手前）
    var groupsBackToFront: [Block] {
        let board = board
        let depth = Dictionary(board.blocks.filter(\.isGroup).map { ($0.id, board.depth(of: $0.id)) },
                               uniquingKeysWith: { a, _ in a })
        return board.blocks.filter(\.isGroup).sorted {
            (depth[$0.id] ?? 0, -$0.area) < (depth[$1.id] ?? 0, -$1.area)
        }
    }

    var notes: [Block] {
        board.blocks.filter { !$0.isGroup }
    }

    /// 手前から順に当たり判定する候補（ノート → 小さいグループ → 大きいグループ）
    private var hitOrder: [Block] {
        notes.reversed() + groupsBackToFront.reversed()
    }

    /// ビュー座標 p にある一番手前のブロック
    func block(atView p: CGPoint) -> Block? {
        let b = toBoard(p)
        return hitOrder.first { $0.frame.contains(b) }
    }

    /// 右クリック時など: そのブロックが未選択なら選択する
    func selectBlock(atView p: CGPoint) {
        guard let blk = block(atView: p) else { return }
        if editingID != blk.id { editingID = nil }
        selectedEdge = nil
        if !selection.contains(blk.id) { selection = [blk.id] }
    }

    /// ビュー座標 p にある矢印。ノートとその接続点の近くは除く（ノートのクリック・接続のドラッグを優先する）
    func edge(atView p: CGPoint) -> FusenCore.Edge? {
        let nearNote = notes.contains { toView($0.frame).insetBy(dx: -20, dy: -20).contains(p) }
        guard !nearNote else { return nil }
        return board.edge(at: p, tolerance: 6, frame: { self.toView($0.frame) }, minHandle: 30 * scale)
    }

    /// 矢印を選ぶ（ブロックの選択と編集は外す）
    func selectEdge(_ id: String) {
        editingID = nil
        selection = []
        selectedEdge = id
    }

    /// 接続ドラッグ中、ビュー座標 p の下（少し外側まで含む）にあるブロックと、入る辺
    func portTarget(atView p: CGPoint, excluding id: String) -> (block: Block, side: Side)? {
        let margin: CGFloat = 16
        guard let blk = hitOrder.first(where: {
            $0.id != id && toView($0.frame).insetBy(dx: -margin, dy: -margin).contains(p)
        }) else { return nil }
        return (blk, Side.nearestEdge(of: toView(blk.frame), to: p))
    }

    /// ボードが変わるたびに呼ばれる（付箋ウィンドウの同期用）
    @ObservationIgnored var onBoardChanged: ((Board) -> Void)?

    @ObservationIgnored private let store: BoardStore
    @ObservationIgnored private var lastWritten: Data?
    @ObservationIgnored private var pendingSave: Task<Void, Never>?
    @ObservationIgnored private var watcher: DirectoryWatcher?

    /// ファイルを開く（なければ作る）。読めない JSON なら throw する。
    init(url: URL, store: BoardStore = BoardStore(), autosaves: Bool) throws {
        let url = url.standardizedFileURL
        self.url = url
        self.store = store
        self.autosaves = autosaves
        board = try store.loadOrCreate(at: url)
        lastWritten = try? Data(contentsOf: url)
        startWatching()
    }

    /// 新規（無題）。最初の保存で場所を決める
    init(untitled name: String, store: BoardStore = BoardStore()) {
        url = nil
        self.store = store
        autosaves = false
        board = Board(id: "", name: name)
    }

    var isUntitled: Bool { url == nil }

    private func startWatching() {
        guard let url else { watcher = nil; return }
        watcher = DirectoryWatcher(url: url.deletingLastPathComponent()) { [weak self] in
            self?.reloadIfChangedExternally()
        }
    }

    // MARK: - 変更

    /// markDirty: false は、開くたびに作り直せる変更（カードの高さ合わせなど）。
    /// 自動保存しないドキュメントでも「編集済み」にしない（次に保存したときに一緒に書く）
    func mutate(markDirty: Bool = true, _ body: (inout Board) -> Void) {
        var next = board
        body(&next)
        guard next != board else { return }
        board = next
        onBoardChanged?(next)
        if autosaves { scheduleSave() } else if markDirty { isDirty = true }
    }

    func updateBlock(_ id: String, _ body: (inout Block) -> Void) {
        mutate { b in
            if let i = b.index(of: id) { body(&b.blocks[i]) }
        }
    }

    func rename(_ name: String) {
        let n = name.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !n.isEmpty else { return }
        mutate { $0.name = n }
    }

    /// 置いた位置にあるグループの子として追加する
    @discardableResult
    func addBlock(centeredAt p: CGPoint, text: String = "") -> String {
        insert(Block(text: text, x: (p.x - Block.defaultWidth / 2).rounded(), y: (p.y - Block.defaultHeight / 2).rounded()))
    }

    @discardableResult
    func insert(_ block: Block) -> String {
        mutate { b in
            b.blocks.append(block)
            let parent = b.geometricParent(of: block.id)?.id
            b.setParent(block.id, to: parent)
        }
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
        guard editingID == nil else { return }
        if let e = selectedEdge {
            removeEdge(e)
            return
        }
        guard !selection.isEmpty else { return }
        delete(selection)
    }

    /// 移動の開始: 動かす要素と開始位置。選択中のものを掴んだら選択全体、グループなら中身も一緒に動かす。
    func moveTargets(grabbing id: String) -> [String: CGPoint] {
        let ids = selection.contains(id) ? selection : [id]
        var result: [String: CGPoint] = [:]
        for i in ids {
            guard let b = board.block(i) else { continue }
            result[i] = CGPoint(x: b.x, y: b.y)
            if b.isGroup {
                for m in board.members(of: i) { result[m.id] = CGPoint(x: m.x, y: m.y) }
            }
        }
        return result
    }

    /// 移動の終わり: 落とした位置から親を決め直す（一緒に動いた子孫はそのまま）
    func finishMove(_ starts: [String: CGPoint]) {
        let moved = Set(starts.keys)
        mutate { b in
            // 動かしたものの中で一番上のもの（親が一緒に動いていないもの）だけ
            let roots = moved.filter { id in b.parentGroup(of: id).map { !moved.contains($0.id) } ?? true }
            for id in roots {
                let exclude = Set(b.descendants(of: id).map(\.id)).union(moved)
                let newParent = b.geometricParent(of: id, excluding: exclude)?.id
                if b.parentGroup(of: id)?.id != newParent {
                    b.setParent(id, to: newParent)
                }
            }
        }
    }

    func move(_ starts: [String: CGPoint], by d: CGSize) {
        mutate { b in
            for (id, s) in starts {
                guard let i = b.index(of: id) else { continue }
                b.blocks[i].x = (s.x + d.width).rounded()
                b.blocks[i].y = (s.y + d.height).rounded()
            }
        }
    }

    // MARK: グループ

    /// 選択中のノート・グループを囲むグループを作る
    func groupSelection() {
        let ids = Array(selection)
        guard !ids.isEmpty else { return }
        var created: Block?
        mutate { created = $0.group(ids, title: "グループ") }
        if let g = created {
            selection = [g.id]
            editingID = g.id
        }
    }

    func addGroupAtCenter() {
        let c = visibleCenter
        addGroup(centeredAt: c)
    }

    func addGroup(centeredAt c: CGPoint) {
        let g = Block(text: "グループ", x: (c.x - 160).rounded(), y: (c.y - 120).rounded(),
                      width: 320, height: 240, color: .gray, kind: .group)
        insert(g)
        selection = [g.id]
        editingID = g.id
    }

    /// グループと中身をまとめて消す
    func deleteGroupWithMembers(_ id: String) {
        let ids = Set(board.members(of: id).map(\.id) + [id])
        delete(ids)
    }

    // MARK: ツリー（サイドバー）からの操作

    /// サイドバーでのドロップ。グループの上ならその中へ、ノートの上ならその前へ（タスクはそのノートへ）、
    /// タスクの上ならその前へ。
    @discardableResult
    func outlineMove(_ id: String, onto target: String, kind: OutlineSidebar.Row.Kind, owner: String?) -> Bool {
        var ok = false
        let isTask = board.blocks.contains { $0.tasks.contains { $0.id == id } }
        mutate { b in
            if isTask {
                switch kind {
                case .note: ok = b.moveTask(id, to: target)
                case .task: if let owner { ok = b.moveTask(id, to: owner, before: target) }
                case .group, .card: ok = false
                }
                return
            }
            switch kind {
            case .group:
                guard b.parentGroup(of: id)?.id != target else { return }
                ok = b.setParent(id, to: target)
                if ok { Layout.place(&b, ids: [id], in: target) }
            case .note, .card:
                guard let changed = b.moveBlock(id, before: target) else { return }
                ok = true
                if changed { Layout.place(&b, ids: [id], in: b.parentGroup(of: target)?.id) }
            case .task:
                ok = false
            }
        }
        return ok
    }

    func moveToTopLevel(_ ids: [String]) {
        mutate { b in
            let moving = ids.filter { b.block($0) != nil && b.parentGroup(of: $0) != nil }
            for id in moving { b.setParent(id, to: nil) }
            Layout.place(&b, ids: moving, in: nil)
        }
    }

    func addNote(in group: String) {
        var created: String?
        mutate { b in
            let n = Block(text: "", parent: group)
            b.blocks.append(n)
            Layout.place(&b, ids: [n.id], in: group)
            created = n.id
        }
        if let id = created {
            selection = [id]
            editingID = id
            reveal(id)
        }
    }

    /// キャンバスの外にあれば、中央に来るようにスクロールする
    func reveal(_ id: String) {
        guard let b = board.block(id) else { return }
        let r = toView(b.frame)
        let visible = CGRect(origin: .zero, size: viewSize).insetBy(dx: 20, dy: 20)
        guard !visible.contains(r) else { return }
        pan = CGSize(width: viewSize.width / 2 - b.center.x * scale, height: viewSize.height / 2 - b.center.y * scale)
    }

    // MARK: work-notes のカード

    /// JSON 以外のドロップをタブで開く（Workspace が入れる）
    @ObservationIgnored var openDocuments: (([URL]) -> Bool)?

    @discardableResult
    func addCard(source: String, centeredAt p: CGPoint) -> String {
        var card = Block.card(source: source)
        card.x = (p.x - card.width / 2).rounded()
        card.y = (p.y - card.height / 2).rounded()
        let id = insert(card)
        selection = [id]
        return id
    }

    /// カードの件名と高さを task.json に合わせる（変わったときだけ書く）
    func syncCard(_ id: String, note: WorkNote?) {
        guard let b = board.block(id), b.isCard, let note else { return }
        let height = WorkNotes.cardHeight(note, width: b.width)
        let title = note.title.isEmpty ? b.text : note.title
        guard abs(b.height - height) > 1 || b.text != title else { return }
        mutate(markDirty: false) { b in
            guard let i = b.index(of: id) else { return }
            b.blocks[i].height = height
            b.blocks[i].text = title
            // 伸びたら囲んでいるグループも広げる（下の要素は押し下げる）
            if let parent = b.parentGroup(of: id)?.id { Layout.growMakingRoom(&b, group: parent) }
        }
    }

    /// キャンバスへのドロップ: task.json のあるフォルダ（か task.json）はカードに、ほかの JSON はタブで開く
    func handleDrop(_ urls: [URL], at p: CGPoint) -> Bool {
        let fm = FileManager.default
        var others: [URL] = []
        var offset: CGFloat = 0
        for url in urls {
            let folder = url.lastPathComponent == "task.json" ? url.deletingLastPathComponent() : url
            if fm.fileExists(atPath: folder.appendingPathComponent("task.json").path) {
                addCard(source: folder.path, centeredAt: CGPoint(x: toBoard(p).x + offset, y: toBoard(p).y + offset))
                offset += 30
            } else {
                others.append(url)
            }
        }
        if !others.isEmpty { return openDocuments?(others) ?? false || offset > 0 }
        return offset > 0
    }

    /// カードの task.json（読めていなければ nil）
    func cardNote(_ id: String) -> WorkNote? {
        cardSource(id).flatMap { WorkNoteStore.shared.note(for: $0) }
    }

    /// カードなら task.json のあるフォルダ
    private func cardSource(_ id: String) -> String? {
        board.block(id).flatMap { $0.isCard ? $0.source : nil }
    }

    /// 編集した Markdown（1 行目が件名、`- [ ] 文` がやること）を task.json に書く
    func setCardMarkdown(_ markdown: String, of id: String) {
        guard let src = board.block(id)?.source else { return }
        let current = cardNote(id)
        let (parsedTitle, body, todos) = WorkNoteMarkdown.parse(markdown)
        let title = parsedTitle.isEmpty ? (current?.title ?? "") : parsedTitle
        guard title != current?.title || body != current?.body || todos != current?.todos else { return }
        writeCard(src) { try WorkNotes.setContent(folder: src, title: title, body: body, todos: todos) }
    }

    /// カードのやること（index 番目）の済み / 未済みを切り替える
    func toggleCardTodo(_ index: Int, of id: String) {
        guard let src = board.block(id)?.source, let todos = cardNote(id)?.todos, todos.indices.contains(index) else { return }
        let done = !todos[index].done
        writeCard(src) { try WorkNotes.setTodo(folder: src, index: index, done: done) }
    }

    func setCardStatus(_ status: String, of id: String) {
        guard let src = board.block(id)?.source else { return }
        writeCard(src) { try WorkNotes.setStatus(folder: src, status: status) }
    }

    /// カードのやることの一部を新しい work-notes の件に移し、2 枚目のカードを右隣に置いて矢印でつなぐ
    func splitCard(_ id: String, todos: [Int], title: String) {
        let src = board.block(id)?.source
        var made: Block?
        attempt { made = try $0.splitCard(id, todos: todos, title: title) }
        if let src { WorkNoteStore.shared.ensure(src, force: true) }
        if let made {
            selection = [made.id]
            reveal(made.id)
        }
    }

    private func writeCard(_ source: String, _ body: () throws -> Void) {
        do {
            try body()
        } catch {
            showError(error)
        }
        WorkNoteStore.shared.ensure(source, force: true)
    }

    func autoLayout(_ group: String?) {
        mutate { Layout.layout(&$0, container: group) }
    }

    // MARK: タスク

    /// ノートの編集を始める（本文とタスクを 1 枚で）
    func beginEditing(_ blockID: String, at cursor: EditCursor = .end) {
        selectedEdge = nil
        selection = [blockID]
        editCursor = cursor
        editingID = blockID
    }

    /// タスクを足す = 編集を始めて、末尾に新しい `- [ ] ` の行を置く
    func addTask(to blockID: String) {
        guard board.block(blockID)?.isGroup == false else { return }
        beginEditing(blockID, at: .newTask)
    }

    /// 編集した Markdown を本文とタスクに戻す
    func setNoteMarkdown(_ markdown: String, of blockID: String) {
        mutate { $0.setNoteMarkdown(markdown, of: blockID) }
    }

    func toggleTask(_ taskID: String, in blockID: String) {
        updateBlock(blockID) { b in
            if let j = b.tasks.firstIndex(where: { $0.id == taskID }) { b.tasks[j].done.toggle() }
        }
    }

    func removeTask(_ taskID: String, from blockID: String) {
        mutate { $0.removeTask(taskID, from: blockID) }
    }

    // MARK: 接続・リンク

    func connect(_ from: String, _ to: String, fromSide: Side? = nil, toSide: Side? = nil) {
        mutate { _ = $0.connect(from, to, fromSide: fromSide, toSide: toSide) }
    }

    func removeEdge(_ id: String) {
        mutate { $0.edges.removeAll { $0.id == id } }
        if selectedEdge == id { selectedEdge = nil }
    }

    func setEdgeLabel(_ label: String, of id: String) {
        let l = label.trimmingCharacters(in: .whitespacesAndNewlines)
        mutate { b in
            if let i = b.edges.firstIndex(where: { $0.id == id }) { b.edges[i].label = l.isEmpty ? nil : l }
        }
    }

    func reverseEdge(_ id: String) {
        mutate { $0.reverseEdge(id) }
    }

    func togglePin(_ id: String) {
        updateBlock(id) { $0.pinned.toggle() }
    }

    func addLink(to blockID: String, kind: BlockLink.Kind, target: String) {
        let t = target.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !t.isEmpty else { return }
        mutate { $0.addLink(BlockLink(kind: kind, target: t), to: blockID) }
    }

    func removeLink(blockID: String, linkID: String) {
        mutate { $0.removeLink(linkID, from: blockID) }
    }

    // MARK: work-notes・プロジェクト・herdr

    /// 失敗したら警告を出す操作
    func attempt(_ body: (inout Board) throws -> Void) {
        var next = board
        do {
            try body(&next)
        } catch {
            showError(error)
            return
        }
        mutate { $0 = next }
    }

    func showError(_ error: Error) {
        let alert = NSAlert()
        alert.messageText = (error as? LocalizedError)?.errorDescription ?? "\(error)"
        alert.runModal()
    }

    func createWorkNote(for blockID: String) {
        attempt { _ = try $0.createWorkNote(for: blockID) }
    }

    /// 期限の状態。カードは task.json から
    func deadline(of blockID: String, today: Date = Date()) -> DeadlineStatus? {
        guard let b = board.block(blockID) else { return nil }
        return b.isCard ? cardNote(blockID)?.deadline(today: today) : b.deadline(today: today)
    }

    /// 書いてある着手予定日と期限（"yyyy-MM-dd"）
    func deadlineDates(of blockID: String) -> (start: String?, due: String?) {
        guard let b = board.block(blockID) else { return (nil, nil) }
        if b.isCard { return (cardNote(blockID)?.start, cardNote(blockID)?.due) }
        return (b.start, b.due)
    }

    func setDeadline(due: Date?, start: Date?, of blockID: String) {
        let due = due.map(Deadline.string), start = start.map(Deadline.string)
        if let src = cardSource(blockID) {
            writeCard(src) { try WorkNotes.setDeadline(folder: src, due: due, start: start) }
        } else {
            mutate { $0.setDeadline(due: due, start: start, of: blockID) }
        }
    }

    func markStarted(_ blockID: String) {
        setStarted(Date(), of: blockID)
    }

    /// 着手を記録する（nil で取り消す）。カードは status を active / planned にする
    func setStarted(_ date: Date?, of blockID: String) {
        if cardSource(blockID) != nil {
            setCardStatus(date == nil ? "planned" : "active", of: blockID)
        } else {
            mutate { $0.setStarted(date.map(Deadline.string), of: blockID) }
        }
    }

    /// 期限のカレンダーを開く。期限がまだなければ、今日から 1 週間で付けてから開く
    func editDeadline(_ blockID: String, place: DeadlinePlace) {
        guard board.block(blockID)?.isGroup == false else { return }
        if deadlineDates(of: blockID).due == nil {
            let today = Date()
            setDeadline(due: Calendar.current.date(byAdding: .day, value: 7, to: today), start: today, of: blockID)
        }
        // 行が出てから開く（ビューができる前だと popover の付け先がない）
        DispatchQueue.main.async { self.deadlinePopover = DeadlinePopover(blockID: blockID, place: place) }
    }

    func setProject(_ path: String?, of blockID: String) {
        if let src = cardSource(blockID) {
            writeCard(src) { try WorkNotes.setProject(folder: src, path: path) }
        } else {
            mutate { $0.setProject(path, of: blockID) }
        }
    }

    func createSpace(for blockID: String) {
        attempt { _ = try $0.createSpace(for: blockID) }
    }

    // MARK: - 保存・監視

    private func scheduleSave() {
        pendingSave?.cancel()
        pendingSave = Task { @MainActor [weak self] in
            try? await Task.sleep(for: .milliseconds(300))
            guard !Task.isCancelled else { return }
            _ = try? self?.save()
        }
    }

    /// 自動保存の待ちがあればすぐ書く（自動保存しないドキュメントでは何もしない）
    func flushAutosave() {
        guard autosaves, pendingSave != nil else { return }
        try? save()
    }

    /// 今の場所に保存する。無題なら何もせず false（場所は Workspace が聞く）
    @discardableResult
    func save() throws -> Bool {
        pendingSave?.cancel()
        pendingSave = nil
        guard let url else { return false }
        do {
            lastWritten = try store.save(board, to: url)
        } catch {
            NSLog("Fusen: save failed: \(error)")
            throw error
        }
        isDirty = false
        externalChangePending = false
        return true
    }

    /// 別の場所に保存して、以後はそのファイルを編集する
    func save(to newURL: URL) throws {
        let newURL = newURL.standardizedFileURL
        var next = board
        next.id = newURL.deletingPathExtension().lastPathComponent
        lastWritten = try store.save(next, to: newURL)
        board = next
        url = newURL
        isDirty = false
        externalChangePending = false
        startWatching()
    }

    /// ローカルの変更を捨てて、ファイルの内容に戻す
    func revertToSaved() {
        guard let url, let data = try? Data(contentsOf: url), var next = try? BoardStore.decode(data) else { return }
        if next.id.isEmpty { next.id = url.deletingPathExtension().lastPathComponent }
        lastWritten = data
        isDirty = false
        externalChangePending = false
        replaceBoard(next)
    }

    private func reloadIfChangedExternally() {
        // 自動保存待ちのローカル変更があるときはローカルを優先（直後に上書き保存される）
        guard pendingSave == nil, let url else { return }
        guard let data = try? Data(contentsOf: url),
              data != lastWritten,
              var next = try? BoardStore.decode(data)
        else { return }
        if next.id.isEmpty { next.id = board.id }
        lastWritten = data
        // 未保存の変更があれば上書きせず、どちらを残すか聞く
        if isDirty {
            if next != board { externalChangePending = true }
            return
        }
        replaceBoard(next)
    }

    private func replaceBoard(_ next: Board) {
        guard next != board else { return }
        board = next
        selection = selection.filter { next.block($0) != nil }
        if let e = selectedEdge, !next.edges.contains(where: { $0.id == e }) { selectedEdge = nil }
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

/// ノートの編集を始めるときのカーソル位置
enum EditCursor: Equatable {
    case end
    /// そのタスクの行の末尾
    case task(String)
    /// 末尾に新しいタスクの行を足してそこへ
    case newTask
}
