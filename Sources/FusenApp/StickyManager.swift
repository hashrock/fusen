import AppKit
import FusenCore
import SwiftUI

/// pinned なブロックをデスクトップ上の付箋ウィンドウ（NSPanel）として表示する。
@MainActor
final class StickyManager: NSObject, NSWindowDelegate {
    private let model: BoardModel
    private var panels: [String: NSPanel] = [:]

    init(model: BoardModel) {
        self.model = model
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
        let panel = NSPanel(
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

        let hosting = NSHostingView(rootView: StickyView(model: model, blockID: block.id))
        hosting.sizingOptions = []
        panel.contentView = hosting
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

struct StickyView: View {
    let model: BoardModel
    let blockID: String

    @State private var editing = false
    @State private var draft = ""
    @FocusState private var focused: Bool

    var body: some View {
        if let block = model.board.block(blockID) {
            VStack(alignment: .leading, spacing: 8) {
                if editing {
                    TextField("テキスト", text: $draft, axis: .vertical)
                        .textFieldStyle(.plain)
                        .focused($focused)
                        .onSubmit { commit() }
                        .onExitCommand { commit() }
                        .onChange(of: focused) { _, f in if !f { commit() } }
                } else {
                    Text(block.text.isEmpty ? " " : block.text)
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .contentShape(Rectangle())
                        .onTapGesture(count: 2) {
                            draft = block.text
                            editing = true
                            focused = true
                        }
                }
                if !block.tasks.isEmpty {
                    VStack(alignment: .leading, spacing: 2) {
                        ForEach(block.tasks) { task in
                            TaskRow(model: model, blockID: blockID, task: task, editable: false)
                        }
                    }
                }
                Spacer(minLength: 0)
                WorkNoteSummaries(links: block.links)
                LinkChips(links: block.links)
            }
            .font(.system(size: 14))
            .foregroundStyle(Color.black.opacity(0.85))
            .padding(.horizontal, 12)
            .padding(.bottom, 10)
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
            .background(block.color.fill.ignoresSafeArea())
            .overlay(alignment: .topTrailing) {
                Button {
                    model.updateBlock(blockID) { $0.alwaysOnTop.toggle() }
                } label: {
                    Image(systemName: block.alwaysOnTop ? "pin.circle.fill" : "pin.circle")
                        .font(.system(size: 13))
                        .foregroundStyle(Color.black.opacity(block.alwaysOnTop ? 0.7 : 0.35))
                }
                .buttonStyle(.plain)
                .help(block.alwaysOnTop ? "最前面表示をやめる" : "常に最前面に表示")
                .padding(.trailing, 8)
                .offset(y: -22)
            }
            .environment(\.colorScheme, .light)
        }
    }

    private func commit() {
        guard editing else { return }
        editing = false
        let text = draft
        model.updateBlock(blockID) { $0.text = text }
    }
}
