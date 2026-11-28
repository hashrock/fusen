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
        toolbar.frame = NSRect(x: 0, y: 0, width: 56, height: 28)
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

    @State private var draft = ""
    @State private var editingTask: String?
    @FocusState private var focused: Bool

    var body: some View {
        if let block = model.board.block(blockID), block.isCard {
            WorkNoteCardContent(model: model, block: block)
                .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
                .background(block.color.fill.ignoresSafeArea())
                .environment(\.colorScheme, .light)
        } else if let block = model.board.block(blockID) {
            VStack(alignment: .leading, spacing: 8) {
                // クリックしてそのまま書ける。打つたびにボードへ反映する
                ZStack(alignment: .topLeading) {
                    if draft.isEmpty && !focused {
                        Text("メモ…").foregroundStyle(Color.black.opacity(0.3)).padding(.leading, 5)
                    }
                    TextEditor(text: $draft)
                        .scrollContentBackground(.hidden)
                        .scrollIndicators(.never)
                        .focused($focused)
                        .onChange(of: draft) { _, t in
                            if t != block.text { model.updateBlock(blockID) { $0.text = t } }
                        }
                        .onExitCommand { focused = false }
                }
                .frame(maxWidth: .infinity, minHeight: 22, maxHeight: block.tasks.isEmpty ? .infinity : nil, alignment: .topLeading)
                .fixedSize(horizontal: false, vertical: !block.tasks.isEmpty)
                if !block.tasks.isEmpty {
                    VStack(alignment: .leading, spacing: 2) {
                        ForEach(block.tasks) { task in
                            TaskRow(model: model, blockID: blockID, task: task, editingID: $editingTask)
                        }
                    }
                    Spacer(minLength: 0)
                }
                WorkNoteSummaries(links: block.links)
                LinkChips(links: block.links)
            }
            .font(.system(size: 14))
            .foregroundStyle(Color.black.opacity(0.85))
            .padding(.horizontal, 12)
            .padding(.bottom, 10)
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
            .background(block.color.fill.ignoresSafeArea())
            .environment(\.colorScheme, .light)
            .onAppear { draft = block.text }
            // CLI やボードで書き換わったら、入力中でなければ取り込む
            .onChange(of: block.text) { _, t in if !focused && t != draft { draft = t } }
        }
    }
}

/// 付箋のタイトルバー右側: ボードで表示・最前面
struct StickyToolbar: View {
    let model: BoardModel
    let blockID: String
    let showInBoard: () -> Void

    var body: some View {
        let top = model.board.block(blockID)?.alwaysOnTop ?? false
        HStack(spacing: 8) {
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
