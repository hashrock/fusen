import AppKit
import FusenCore
import SwiftUI

/// pinned なブロックをデスクトップ上の付箋ウィンドウ（NSPanel）として表示する。
@MainActor
final class StickyManager: NSObject, NSWindowDelegate {
    private let model: BoardModel
    private var panels: [String: NSPanel] = [:]
    /// 付箋の「ボードで表示」
    private let showInBoard: (String) -> Void

    init(model: BoardModel, showInBoard: @escaping (String) -> Void) {
        self.model = model
        self.showInBoard = showInBoard
        super.init()
        model.onBoardChanged = { [weak self] board in self?.sync(board) }
        sync(model.board)
    }

    /// ドキュメントを閉じたとき
    func closeAll() {
        for (_, panel) in panels {
            panel.delegate = nil
            panel.close()
        }
        panels = [:]
        model.onBoardChanged = nil
    }

    func sync(_ board: Board) {
        let pinned = Dictionary(
            board.blocks.filter(\.pinned).map { ($0.id, $0) },
            uniquingKeysWith: { a, _ in a }
        )

        for (id, panel) in panels where pinned[id] == nil {
            panel.delegate = nil
            panel.close()
            panels[id] = nil
        }

        for (id, block) in pinned {
            let panel = panels[id] ?? makePanel(for: block)
            let level: NSWindow.Level = block.alwaysOnTop ? .floating : .normal
            if panel.level != level { panel.level = level }
            if panel.backgroundColor != block.color.nsColor { panel.backgroundColor = block.color.nsColor }
            if let f = block.stickyFrame?.cgRect, f != panel.frame {
                panel.setFrame(f, display: true)
            }
        }
    }

    private func makePanel(for block: Block) -> NSPanel {
        let frame = block.stickyFrame?.cgRect ?? defaultFrame(for: block)
        let panel = StickyPanel(
            contentRect: frame,
            styleMask: [.titled, .closable, .resizable, .fullSizeContentView, .nonactivatingPanel],
            backing: .buffered,
            defer: false
        )
        panel.setFrame(frame, display: false)
        panel.titleVisibility = .hidden
        panel.titlebarAppearsTransparent = true
        panel.isMovableByWindowBackground = true
        panel.standardWindowButton(.miniaturizeButton)?.isHidden = true
        panel.standardWindowButton(.zoomButton)?.isHidden = true
        // 全デスクトップ（Spaces）とフルスクリーンアプリの上にも出す
        panel.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary]
        panel.hidesOnDeactivate = false
        panel.isReleasedWhenClosed = false
        panel.becomesKeyOnlyIfNeeded = true
        panel.minSize = NSSize(width: 140, height: 90)

        let id = block.id
        let hosting = StickyHostingView(rootView: StickyView(model: model, blockID: id,
                                                         showInBoard: { [weak self] in self?.showInBoard(id) }))
        hosting.sizingOptions = []
        panel.contentView = hosting
        // ボタンはタイトルバーの部品として置く（中身に重ねると、アプリが前面にないときクリックが届かない）
        let toolbar = StickyHostingView(rootView: StickyToolbar(model: model, blockID: id,
                                                                showInBoard: { [weak self] in self?.showInBoard(id) }))
        toolbar.frame = NSRect(x: 0, y: 0, width: 80, height: 28)
        let accessory = NSTitlebarAccessoryViewController()
        accessory.layoutAttribute = .trailing
        accessory.view = toolbar
        panel.addTitlebarAccessoryViewController(accessory)
        panel.delegate = self
        panel.orderFrontRegardless()
        panels[block.id] = panel

        if block.stickyFrame == nil {
            model.updateBlock(block.id) { $0.stickyFrame = Rect(frame) }
        }
        return panel
    }

    private func defaultFrame(for block: Block) -> CGRect {
        let screen = NSScreen.main?.visibleFrame ?? CGRect(x: 0, y: 0, width: 1440, height: 900)
        let w = max(block.width + 20, 200)
        let h = max(block.height + 40, 140)
        let cascade = CGFloat(panels.count % 8) * 24
        return CGRect(x: screen.maxX - w - 24 - cascade, y: screen.maxY - h - 24 - cascade, width: w, height: h)
    }

    private func blockID(for window: NSWindow) -> String? {
        panels.first { $0.value === window }?.key
    }

    // MARK: NSWindowDelegate

    func windowDidMove(_ notification: Notification) { storeFrame(notification) }
    func windowDidResize(_ notification: Notification) { storeFrame(notification) }

    private func storeFrame(_ notification: Notification) {
        guard let window = notification.object as? NSWindow, let id = blockID(for: window) else { return }
        let frame = Rect(window.frame)
        model.updateBlock(id) { $0.stickyFrame = frame }
    }

    /// 閉じるボタン = ピン留め解除（ブロック自体はボードに残る）
    func windowShouldClose(_ sender: NSWindow) -> Bool {
        if let id = blockID(for: sender) {
            model.updateBlock(id) { $0.pinned = false }
        }
        return false
    }
}

/// アプリが前面にないときも、最初のクリックで本文やタスクに書けるように、クリックの前にキーウィンドウになる。
/// nonactivatingPanel なのでアプリ自体は前面に出ない（使っているアプリの邪魔をしない）。
final class StickyPanel: NSPanel {
    override var canBecomeKey: Bool { true }

    override func sendEvent(_ event: NSEvent) {
        if event.type == .leftMouseDown, !isKeyWindow { makeKey() }
        super.sendEvent(event)
    }
}

/// ほかのアプリを使っているときも、付箋のボタンや本文が最初のクリックから反応するように
final class StickyHostingView<Content: View>: NSHostingView<Content> {
    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }
}

struct StickyView: View {
    let model: BoardModel
    let blockID: String
    let showInBoard: () -> Void

    @ViewState private var draft = ""
    @ViewState private var focused = false
    @ViewState private var editing = false
    @ViewState private var cursor: Int?

    var body: some View {
        if let block = model.board.block(blockID), block.isCard {
            Group {
                if editing {
                    // 件名・本文・やることを 1 枚で書き、書き終えたら task.json に書く
                    NoteEditor(text: $draft, fontSize: 14, focusOnAppear: true, endsOnWindowResign: true,
                               onFocusChange: { f in
                                   guard !f else { return }
                                   model.setCardMarkdown(draft, of: blockID)
                                   editing = false
                               },
                               onDone: { NSApp.keyWindow?.makeFirstResponder(nil) })
                        .padding(10)
                } else {
                    WorkNoteCardContent(model: model, block: block, place: .sticky)
                        .contentShape(Rectangle())
                        .onTapGesture {
                            guard let note = model.cardNote(blockID) else { return }
                            draft = WorkNoteMarkdown.compose(note)
                            editing = true
                        }
                }
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
            .background(block.color.fill.ignoresSafeArea())
            .environment(\.colorScheme, .light)
        } else if let block = model.board.block(blockID) {
            VStack(alignment: .leading, spacing: 8) {
                if editing {
                    // 本文とタスク（`- [ ] 文`）を 1 枚で書く。打つたびにボードへ反映する
                    NoteEditor(text: $draft, fontSize: 14, initialCursor: cursor, focusOnAppear: true,
                               endsOnWindowResign: true,
                               onFocusChange: { f in
                                   focused = f
                                   if !f {
                                       // 書き終えたら整えた形（空のタスクを除くなど）に戻して、チェックボックスの表示へ
                                       draft = markdown(of: model.board.block(blockID))
                                       editing = false
                                   }
                               },
                               onDone: { NSApp.keyWindow?.makeFirstResponder(nil) })
                        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
                        .onChange(of: draft) { _, md in
                            if focused { model.setNoteMarkdown(md, of: blockID) }
                        }
                } else {
                    rendered(block)
                }
                WorkNoteSummaries(links: block.links)
                LinkChips(links: block.links)
                DeadlineFooter(model: model, block: block, scale: 14.0 / 12.0, place: .sticky)
            }
            .padding(.horizontal, 12)
            .padding(.bottom, 10)
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
            .background(block.color.fill.ignoresSafeArea())
            .environment(\.colorScheme, .light)
            .onAppear { draft = markdown(of: block) }
            // CLI やボードで書き換わったら、入力中でなければ取り込む
            .onChange(of: markdown(of: block)) { _, md in if !focused && md != draft { draft = md } }
        }
    }

    /// 入力していないときの表示。クリックでそのまま書き始める（タスクの文ならその行から）
    private func rendered(_ block: Block) -> some View {
        VStack(alignment: .leading, spacing: 4) {
            if !block.text.isEmpty || block.tasks.isEmpty {
                Text(block.text.isEmpty ? "メモ…  （- [ ] でタスク）" : block.text)
                    .foregroundStyle(Color.black.opacity(block.text.isEmpty ? 0.3 : 0.85))
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .contentShape(Rectangle())
                    .onTapGesture { startEditing(at: (block.text as NSString).length) }
            }
            ForEach(block.tasks) { task in
                TaskRow(model: model, blockID: blockID, task: task, scale: 14.0 / 12.0, editTapCount: 1) {
                    startEditing(at: cursor(after: task.id, in: block))
                }
            }
            // 余白のクリックは末尾から
            Color.clear
                .frame(maxWidth: .infinity, maxHeight: .infinity)
                .contentShape(Rectangle())
                .onTapGesture { startEditing(at: nil) }
        }
        .font(.system(size: 14))
    }

    private func startEditing(at position: Int?) {
        draft = markdown(of: model.board.block(blockID))
        cursor = position
        editing = true
    }

    /// そのタスクの行の末尾の位置（UTF-16）
    private func cursor(after taskID: String, in block: Block) -> Int? {
        guard let i = block.tasks.firstIndex(where: { $0.id == taskID }) else { return nil }
        return (NoteMarkdown.compose(text: block.text, tasks: Array(block.tasks[...i])) as NSString).length
    }

    private func markdown(of block: Block?) -> String {
        guard let block else { return "" }
        return NoteMarkdown.compose(text: block.text, tasks: block.tasks)
    }
}

/// 付箋のタイトルバー右側: ボードで表示・最前面
struct StickyToolbar: View {
    let model: BoardModel
    let blockID: String
    let showInBoard: () -> Void

    var body: some View {
        let top = model.board.block(blockID)?.alwaysOnTop ?? false
        let hasDue = model.deadline(of: blockID) != nil
        HStack(spacing: 8) {
            Button { model.editDeadline(blockID, place: .sticky) } label: {
                Image(systemName: hasDue ? "calendar.badge.clock" : "calendar")
                    .font(.system(size: 12))
                    .foregroundStyle(Color.black.opacity(0.4))
            }
            .help(hasDue ? "期限を変更" : "期限を設定")
            Button(action: showInBoard) {
                Image(systemName: "rectangle.portrait.and.arrow.forward")
                    .font(.system(size: 12))
                    .foregroundStyle(Color.black.opacity(0.4))
            }
            .help("ボードで表示")
            Button {
                model.updateBlock(blockID) { $0.alwaysOnTop.toggle() }
            } label: {
                Image(systemName: top ? "pin.circle.fill" : "pin.circle")
                    .font(.system(size: 13))
                    .foregroundStyle(Color.black.opacity(top ? 0.7 : 0.35))
            }
            .help(top ? "最前面表示をやめる" : "常に最前面に表示")
        }
        .buttonStyle(.plain)
        .padding(.trailing, 8)
        .frame(maxHeight: .infinity)
    }
}
