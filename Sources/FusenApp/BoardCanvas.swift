import AppKit
import FusenCore
import SwiftUI

/// 無限キャンバス。
/// - 背景ドラッグ / 中クリックドラッグ / トラックパッドの2本指スクロール: パン
/// - マウスホイール / ピンチ / ⌘+スクロール: ズーム
/// - 背景ダブルクリック: ブロック追加
/// - 矢印をクリック: 選択（Delete で削除）/ ダブルクリック: ラベルを編集 / 右クリック: メニュー
struct BoardCanvas: View {
    @Bindable var model: BoardModel
    @ViewState private var linkDrag: LinkDrag?
    @FocusState private var focused: Bool

    struct LinkDrag: Equatable {
        var from: String
        var fromSide: Side
        /// キャンバス（ビュー）座標
        var point: CGPoint
    }

    var body: some View {
        GeometryReader { geo in
            ZStack(alignment: .topLeading) {
                GridBackground(pan: model.pan, zoom: model.scale)
                    .contentShape(Rectangle())
                    .gesture(marqueeGesture(model))
                    .onTapGesture(count: 2, coordinateSpace: .named("canvas")) { loc in
                        let id = model.addBlock(centeredAt: model.toBoard(loc))
                        // 同じクリックで下の選択解除（simultaneousGesture）も走るので、その後に選択・編集を始める
                        DispatchQueue.main.async {
                            model.selection = [id]
                            model.editingID = id
                        }
                    }
                    .simultaneousGesture(TapGesture().onEnded {
                        if !BoardModel.additiveModifier { model.selection = [] }
                        model.editingID = nil
                        focused = true
                    })

                // 描画順: グループ（大きいものほど奥）→ 矢印 → ノート
                ForEach(model.groupsBackToFront) { block in
                    BlockView(
                        model: model,
                        block: block,
                        onSelect: { focused = true },
                        onLinkDrag: { side, p in linkDrag = LinkDrag(from: block.id, fromSide: side, point: p) },
                        onLinkEnd: { side, p in endLink(from: block.id, side: side, at: p) }
                    )
                }

                EdgeLayer(model: model, linkDrag: nil)
                    .allowsHitTesting(false)

                ForEach(model.notes) { block in
                    BlockView(
                        model: model,
                        block: block,
                        onSelect: { focused = true },
                        onLinkDrag: { side, p in linkDrag = LinkDrag(from: block.id, fromSide: side, point: p) },
                        onLinkEnd: { side, p in endLink(from: block.id, side: side, at: p) }
                    )
                }

                // 接続ドラッグ中のプレビューは、吸着先の接続点が隠れないようカードより上に描く
                // （ドラッグ中にビュー構造を変えると描画が遅れるので、常に置いておく）
                EdgeLayer(model: model, linkDrag: linkDrag, previewOnly: true)
                    .allowsHitTesting(false)

                // 範囲選択の矩形（ドラッグ中にビュー構造を変えないよう常に置く）
                Canvas { ctx, _ in
                    guard let r = model.marquee else { return }
                    ctx.fill(Path(r), with: .color(Color.accentColor.opacity(0.08)))
                    ctx.stroke(Path(r), with: .color(Color.accentColor.opacity(0.8)), lineWidth: 1)
                }
                .allowsHitTesting(false)
            }
            .coordinateSpace(.named("canvas"))
            // work-notes のフォルダ（か task.json）をドロップしたらカードに。ほかの JSON はタブで開く
            .dropDestination(for: URL.self) { urls, loc in model.handleDrop(urls, at: loc) }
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


    private func endLink(from: String, side: Side, at point: CGPoint) {
        linkDrag = nil
        if let target = model.portTarget(atView: point, excluding: from) {
            model.connect(from, target.block.id, fromSide: side, toSide: target.side)
        }
    }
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
                .otherMouseDown, .otherMouseDragged, .otherMouseUp, .keyDown,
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

            case .keyDown:
                // 文字入力中（フィールドエディタが最初の応答者）は横取りしない
                guard !(window?.firstResponder is NSTextView) else { return event }
                if event.charactersIgnoringModifiers == "a", event.modifierFlags.contains(.command) {
                    model.selectAll()
                    return nil
                }
                if event.keyCode == 53, !model.selection.isEmpty || model.selectedEdge != nil {   // Esc
                    model.selection = []
                    model.selectedEdge = nil
                    return nil
                }
                // 矢印を選んでいれば Delete / Backspace で消す（矢印のクリックではキャンバスにフォーカスが移らないので、ここで拾う）
                if event.keyCode == 51 || event.keyCode == 117, let e = model.selectedEdge, model.editingID == nil {
                    model.removeEdge(e)
                    return nil
                }
                return event

            case .leftMouseDown where event.modifierFlags.contains(.control):
                // control+クリック = 右クリック
                guard inside else { return event }
                showContextMenu(at: p, event: event, model: model)
                return nil

            case .leftMouseDown:
                guard inside else { return event }
                // 矢印の上なら選ぶ（ダブルクリックでラベルを編集）。それ以外のクリックでは矢印の選択を外す
                guard let edge = model.edge(atView: p) else {
                    model.selectedEdge = nil
                    return event
                }
                model.selectEdge(edge.id)
                if event.clickCount >= 2 { EdgeActions.editLabel(edge.id, model: model) }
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
            let hit = model.block(atView: p)
            if hit?.isGroup != false, let edge = model.edge(atView: p) {
                // ノートより奥・グループより手前に描いている矢印
                model.selectEdge(edge.id)
                menu = ContextMenus.forEdge(edge, model: model)
            } else if let block = hit {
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

/// 矢印。ブロックの上下左右の接続点どうしを3次ベジェで結ぶ。
struct EdgeLayer: View {
    let model: BoardModel
    let linkDrag: BoardCanvas.LinkDrag?
    var previewOnly = false

    var body: some View {
        let board = model.board
        let rects = Dictionary(
            board.blocks.map { ($0.id, model.toView($0.frame)) },
            uniquingKeysWith: { a, _ in a }
        )
        let zoom = model.scale
        let selectedEdge = model.selectedEdge
        let target = linkDrag.flatMap { model.portTarget(atView: $0.point, excluding: $0.from) }
        Canvas { ctx, _ in
            let color = Color.primary.opacity(0.55)
            for edge in previewOnly ? [] : board.edges {
                guard let a = rects[edge.from], let b = rects[edge.to] else { continue }
                let sides = edge.resolvedSides(from: a, to: b)
                let curve = EdgeCurve(start: sides.from.point(in: a), startNormal: sides.from.normal,
                                      end: sides.to.point(in: b), endNormal: sides.to.normal,
                                      minHandle: 30 * zoom)
                let selected = edge.id == selectedEdge
                drawArrow(ctx, curve, color: selected ? .accentColor : color, dashed: false, zoom: zoom,
                          width: selected ? 2.5 : 1.5)
                if let label = edge.label, !label.isEmpty {
                    let mid = curve.point(at: 0.5)
                    let text = ctx.resolve(Text(label).font(.system(size: 11 * zoom)).foregroundStyle(.secondary))
                    let size = text.measure(in: CGSize(width: 400, height: 100))
                    let bg = CGRect(x: mid.x - size.width / 2 - 4, y: mid.y - size.height / 2 - 1,
                                    width: size.width + 8, height: size.height + 2)
                    ctx.fill(Path(roundedRect: bg, cornerRadius: 4), with: .color(Color(nsColor: .textBackgroundColor)))
                    ctx.draw(text, at: mid)
                }
            }

            // 接続ドラッグ中のプレビュー
            if let d = linkDrag, let a = rects[d.from] {
                let start = d.fromSide.point(in: a)
                let curve: EdgeCurve
                if let t = target, let b = rects[t.block.id] {
                    // 接続先の候補ブロックの接続点を表示し、入る辺に吸着させる
                    for side in Side.allCases {
                        let p = side.point(in: b)
                        let r: CGFloat = side == t.side ? 6 : 4
                        ctx.fill(Path(ellipseIn: CGRect(x: p.x - r, y: p.y - r, width: r * 2, height: r * 2)),
                                 with: .color(side == t.side ? .accentColor : .accentColor.opacity(0.4)))
                    }
                    curve = EdgeCurve(start: start, startNormal: d.fromSide.normal,
                                      end: t.side.point(in: b), endNormal: t.side.normal, minHandle: 30 * zoom)
                } else {
                    curve = EdgeCurve(start: start, startNormal: d.fromSide.normal,
                                      end: d.point, endNormal: nil, minHandle: 30 * zoom)
                }
                drawArrow(ctx, curve, color: .accentColor, dashed: true, zoom: zoom)
            }
        }
    }

    private func drawArrow(_ ctx: GraphicsContext, _ c: EdgeCurve, color: Color, dashed: Bool, zoom: CGFloat,
                           width: CGFloat = 1.5) {
        let scale = min(max(zoom, 0.5), 2)
        let len: CGFloat = 10 * scale
        let angle = c.endAngle
        // 線は矢じりの根元までにして、先端が太らないようにする
        let base = CGPoint(x: c.end.x - cos(angle) * len * 0.8, y: c.end.y - sin(angle) * len * 0.8)
        var line = Path()
        line.move(to: c.start)
        line.addCurve(to: base, control1: c.control1, control2: c.control2)
        ctx.stroke(line, with: .color(color),
                   style: StrokeStyle(lineWidth: width * scale, lineCap: .round, dash: dashed ? [5, 4] : []))

        let spread = CGFloat.pi / 7
        var head = Path()
        head.move(to: c.end)
        head.addLine(to: CGPoint(x: c.end.x - len * cos(angle - spread), y: c.end.y - len * sin(angle - spread)))
        head.addLine(to: CGPoint(x: c.end.x - len * cos(angle + spread), y: c.end.y - len * sin(angle + spread)))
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

/// 範囲選択のドラッグ（キャンバスの背景とグループの中の空いた所で使う）
@MainActor
func marqueeGesture(_ model: BoardModel) -> some Gesture {
    DragGesture(minimumDistance: 3, coordinateSpace: .named("canvas"))
        .onChanged { model.marqueeChanged(from: $0.startLocation, to: $0.location) }
        .onEnded { _ in model.marqueeEnded() }
}
