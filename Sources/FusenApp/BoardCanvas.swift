import AppKit
import FusenCore
import SwiftUI

/// 無限キャンバス。
/// - 背景ドラッグ / 中クリックドラッグ / トラックパッドの2本指スクロール: パン
/// - マウスホイール / ピンチ / ⌘+スクロール: ズーム
/// - 背景ダブルクリック: ブロック追加
struct BoardCanvas: View {
    @Bindable var model: BoardModel
    @State private var panStart: CGSize?
    @State private var linkDrag: LinkDrag?
    @FocusState private var focused: Bool

    struct LinkDrag: Equatable {
        var from: String
        /// キャンバス（ビュー）座標
        var point: CGPoint
    }

    var body: some View {
        GeometryReader { geo in
            ZStack(alignment: .topLeading) {
                GridBackground(pan: model.pan, zoom: model.zoom)
                    .contentShape(Rectangle())
                    .gesture(panGesture)
                    .onTapGesture(count: 2, coordinateSpace: .named("canvas")) { loc in
                        let id = model.addBlock(centeredAt: model.toBoard(loc))
                        // 同じクリックで下の選択解除（simultaneousGesture）も走るので、その後に選択・編集を始める
                        DispatchQueue.main.async {
                            model.selection = [id]
                            model.editingID = id
                        }
                    }
                    .simultaneousGesture(TapGesture().onEnded {
                        model.selection = []
                        model.editingID = nil
                        focused = true
                    })

                EdgeLayer(model: model, linkDrag: linkDrag)
                    .allowsHitTesting(false)

                ForEach(model.board.blocks) { block in
                    BlockView(
                        model: model,
                        block: block,
                        onSelect: { focused = true },
                        onLinkDrag: { linkDrag = LinkDrag(from: block.id, point: $0) },
                        onLinkEnd: { endLink(from: block.id, at: $0) }
                    )
                }
            }
            .coordinateSpace(.named("canvas"))
            .background(CanvasEventCatcher(model: model))
            .clipped()
            .overlay(alignment: .bottomTrailing) { ZoomIndicator(model: model).padding(10) }
            .onAppear { model.viewSize = geo.size }
            .onChange(of: geo.size) { _, s in model.viewSize = s }
        }
        .focusable()
        .focusEffectDisabled()
        .focused($focused)
        .onDeleteCommand { model.deleteSelection() }
        .onAppear { focused = true }
    }

    private var panGesture: some Gesture {
        DragGesture(minimumDistance: 2)
            .onChanged { v in
                if panStart == nil { panStart = model.pan }
                guard let s = panStart else { return }
                model.pan = CGSize(width: s.width + v.translation.width, height: s.height + v.translation.height)
            }
            .onEnded { _ in panStart = nil }
    }

    private func endLink(from: String, at point: CGPoint) {
        linkDrag = nil
        if let target = model.block(atView: point), target.id != from {
            model.connect(from, target.id)
        }
    }
}

extension Block {
    var frame: CGRect { CGRect(x: x, y: y, width: width, height: height) }
}

// MARK: - ズーム表示

struct ZoomIndicator: View {
    let model: BoardModel

    var body: some View {
        HStack(spacing: 0) {
            Button { model.zoomBy(1 / 1.25) } label: { Image(systemName: "minus").frame(width: 22, height: 22) }
            Button { model.resetZoom() } label: {
                Text("\(Int((model.zoom * 100).rounded()))%")
                    .monospacedDigit()
                    .frame(minWidth: 44, minHeight: 22)
            }
            .help("100% に戻す（⌘0）")
            Button { model.zoomBy(1.25) } label: { Image(systemName: "plus").frame(width: 22, height: 22) }
        }
        .buttonStyle(.plain)
        .font(.system(size: 11, weight: .medium))
        .foregroundStyle(.secondary)
        .padding(.horizontal, 4)
        .background(.regularMaterial, in: Capsule())
        .overlay(Capsule().strokeBorder(Color.primary.opacity(0.1)))
    }
}

// MARK: - マウス・トラックパッドのイベント

/// SwiftUI のジェスチャーで扱えない入力（ホイール・ピンチ・中クリック・右クリック）を拾う。
/// キャンバスの背面に置き、自身はクリックを受けない。
struct CanvasEventCatcher: NSViewRepresentable {
    let model: BoardModel

    func makeNSView(context: Context) -> CatcherView {
        let view = CatcherView()
        view.model = model
        return view
    }

    func updateNSView(_ view: CatcherView, context: Context) {
        view.model = model
    }

    final class CatcherView: NSView {
        weak var model: BoardModel?
        private var monitor: Any?
        private var middleDragLast: CGPoint?

        override var isFlipped: Bool { true }
        override func hitTest(_ point: NSPoint) -> NSView? { nil }

        override func viewDidMoveToWindow() {
            super.viewDidMoveToWindow()
            if let monitor {
                NSEvent.removeMonitor(monitor)
                self.monitor = nil
            }
            guard window != nil else { return }
            monitor = NSEvent.addLocalMonitorForEvents(matching: [
                .scrollWheel, .magnify, .rightMouseDown, .leftMouseDown,
                .otherMouseDown, .otherMouseDragged, .otherMouseUp,
            ]) { [weak self] event in
                guard let self else { return event }
                return MainActor.assumeIsolated { self.handle(event) }
            }
        }

        deinit {
            if let monitor { NSEvent.removeMonitor(monitor) }
        }

        @MainActor
        private func handle(_ event: NSEvent) -> NSEvent? {
            guard let model, event.window === window else { return event }
            let p = convert(event.locationInWindow, from: nil)
            let inside = bounds.contains(p)

            switch event.type {
            case .scrollWheel:
                guard inside else { return event }
                if event.hasPreciseScrollingDeltas && !event.modifierFlags.contains(.command) {
                    // トラックパッド・Magic Mouse の2本指スクロールはパン
                    model.panBy(event.scrollingDeltaX, event.scrollingDeltaY)
                } else {
                    // マウスホイール（または ⌘+スクロール）はズーム。ナチュラルスクロール設定によらず向きを揃え、
                    // マウスホイールは設定（AppSettings.invertWheelZoom）で反転できる
                    var dy = event.scrollingDeltaY
                    if event.isDirectionInvertedFromDevice { dy = -dy }
                    if !event.hasPreciseScrollingDeltas {
                        dy = UserDefaults.standard.bool(forKey: AppSettings.invertWheelZoom) ? dy : -dy
                    }
                    let factor = event.hasPreciseScrollingDeltas ? pow(1.01, dy) : pow(1.1, dy)
                    model.zoomBy(factor, around: p)
                }
                return nil

            case .magnify:
                guard inside else { return event }
                model.zoomBy(1 + event.magnification, around: p)
                return nil

            case .otherMouseDown:
                guard inside, event.buttonNumber == 2 else { return event }
                middleDragLast = p
                NSCursor.closedHand.push()
                return nil

            case .otherMouseDragged:
                guard let last = middleDragLast else { return event }
                model.panBy(p.x - last.x, p.y - last.y)
                middleDragLast = p
                return nil

            case .otherMouseUp:
                guard middleDragLast != nil else { return event }
                middleDragLast = nil
                NSCursor.pop()
                return nil

            case .rightMouseDown:
                guard inside else { return event }
                showContextMenu(at: p, event: event, model: model)
                return nil

            case .leftMouseDown where event.modifierFlags.contains(.control):
                // control+クリック = 右クリック
                guard inside else { return event }
                showContextMenu(at: p, event: event, model: model)
                return nil

            default:
                return event
            }
        }

        /// 先に選択して描画を確定させてから、元のイベントでメニューを出す
        /// （メニュー表示中は SwiftUI の再描画が止まるため）
        @MainActor
        private func showContextMenu(at p: CGPoint, event: NSEvent, model: BoardModel) {
            let menu: NSMenu
            if let block = model.block(atView: p) {
                model.selectBlock(atView: p)
                menu = ContextMenus.forBlock(block, model: model)
            } else {
                menu = ContextMenus.forCanvas(at: model.toBoard(p), model: model)
            }
            window?.contentView?.layoutSubtreeIfNeeded()
            window?.displayIfNeeded()
            NSMenu.popUpContextMenu(menu, with: event, for: self)
        }
    }
}

// MARK: - 接続線

struct EdgeLayer: View {
    let model: BoardModel
    let linkDrag: BoardCanvas.LinkDrag?

    var body: some View {
        let board = model.board
        let rects = Dictionary(
            board.blocks.map { ($0.id, model.toView($0.frame)) },
            uniquingKeysWith: { a, _ in a }
        )
        let zoom = model.zoom
        Canvas { ctx, _ in
            let color = Color.primary.opacity(0.55)
            for edge in board.edges {
                guard let a = rects[edge.from], let b = rects[edge.to] else { continue }
                let p1 = boundaryPoint(of: a, toward: CGPoint(x: b.midX, y: b.midY))
                let p2 = boundaryPoint(of: b, toward: CGPoint(x: a.midX, y: a.midY))
                drawArrow(ctx, from: p1, to: p2, color: color, dashed: false, zoom: zoom)
                if let label = edge.label, !label.isEmpty {
                    let mid = CGPoint(x: (p1.x + p2.x) / 2, y: (p1.y + p2.y) / 2 - 8 * zoom)
                    ctx.draw(Text(label).font(.system(size: 11 * zoom)).foregroundStyle(.secondary), at: mid)
                }
            }
            if let d = linkDrag, let a = rects[d.from] {
                let p1 = boundaryPoint(of: a, toward: d.point)
                drawArrow(ctx, from: p1, to: d.point, color: .accentColor, dashed: true, zoom: zoom)
            }
        }
    }

    /// 矩形の中心から p へ向かう線と、矩形の辺との交点
    private func boundaryPoint(of r: CGRect, toward p: CGPoint) -> CGPoint {
        let c = CGPoint(x: r.midX, y: r.midY)
        let dx = p.x - c.x, dy = p.y - c.y
        if dx == 0 && dy == 0 { return c }
        let sx = dx != 0 ? (r.width / 2) / abs(dx) : .infinity
        let sy = dy != 0 ? (r.height / 2) / abs(dy) : .infinity
        let s = min(sx, sy)
        return CGPoint(x: c.x + dx * s, y: c.y + dy * s)
    }

    private func drawArrow(_ ctx: GraphicsContext, from p1: CGPoint, to p2: CGPoint,
                           color: Color, dashed: Bool, zoom: CGFloat) {
        let scale = min(max(zoom, 0.5), 2)
        var line = Path()
        line.move(to: p1)
        line.addLine(to: p2)
        ctx.stroke(line, with: .color(color),
                   style: StrokeStyle(lineWidth: 1.5 * scale, lineCap: .round, dash: dashed ? [5, 4] : []))

        let angle = atan2(p2.y - p1.y, p2.x - p1.x)
        let len: CGFloat = 10 * scale
        let spread = CGFloat.pi / 7
        var head = Path()
        head.move(to: p2)
        head.addLine(to: CGPoint(x: p2.x - len * cos(angle - spread), y: p2.y - len * sin(angle - spread)))
        head.addLine(to: CGPoint(x: p2.x - len * cos(angle + spread), y: p2.y - len * sin(angle + spread)))
        head.closeSubpath()
        ctx.fill(head, with: .color(color))
    }
}

// MARK: - 背景

struct GridBackground: View {
    let pan: CGSize
    let zoom: CGFloat

    var body: some View {
        Canvas { ctx, size in
            // 縮小しすぎてドットが詰まらないよう、間隔が 12pt 未満なら間引く
            var step: CGFloat = 24 * zoom
            while step < 12 { step *= 2 }
            let ox = pan.width.truncatingRemainder(dividingBy: step)
            let oy = pan.height.truncatingRemainder(dividingBy: step)
            var dots = Path()
            var x = ox
            while x < size.width {
                var y = oy
                while y < size.height {
                    dots.addEllipse(in: CGRect(x: x - 1, y: y - 1, width: 2, height: 2))
                    y += step
                }
                x += step
            }
            ctx.fill(dots, with: .color(Color.gray.opacity(0.35)))
        }
        .background(Color(nsColor: .textBackgroundColor))
    }
}
