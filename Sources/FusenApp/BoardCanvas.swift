import FusenCore
import SwiftUI

/// 無限キャンバス。背景ドラッグでパン、背景ダブルクリックでブロック追加。
struct BoardCanvas: View {
    @Bindable var model: BoardModel
    @State private var pan: CGSize = .zero
    @State private var panStart: CGSize?
    @State private var linkDrag: LinkDrag?
    @State private var viewSize: CGSize = .zero
    @FocusState private var focused: Bool

    struct LinkDrag: Equatable {
        var from: String
        /// キャンバス（ビュー）座標
        var point: CGPoint
    }

    var body: some View {
        GeometryReader { geo in
            ZStack(alignment: .topLeading) {
                GridBackground(pan: pan)
                    .contentShape(Rectangle())
                    .gesture(panGesture)
                    .onTapGesture(count: 2, coordinateSpace: .named("canvas")) { loc in
                        let id = model.addBlock(centeredAt: toBoard(loc))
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

                EdgeLayer(board: model.board, pan: pan, linkDrag: linkDrag)
                    .allowsHitTesting(false)

                ForEach(model.board.blocks) { block in
                    BlockView(
                        model: model,
                        block: block,
                        pan: pan,
                        onSelect: { focused = true },
                        onLinkDrag: { linkDrag = LinkDrag(from: block.id, point: $0) },
                        onLinkEnd: { endLink(from: block.id, at: $0) }
                    )
                }
            }
            .coordinateSpace(.named("canvas"))
            .clipped()
            .onAppear { viewSize = geo.size; updateCenter() }
            .onChange(of: geo.size) { _, s in viewSize = s; updateCenter() }
            .onChange(of: pan) { _, _ in updateCenter() }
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
                if panStart == nil { panStart = pan }
                guard let s = panStart else { return }
                pan = CGSize(width: s.width + v.translation.width, height: s.height + v.translation.height)
            }
            .onEnded { _ in panStart = nil }
    }

    private func toBoard(_ p: CGPoint) -> CGPoint {
        CGPoint(x: p.x - pan.width, y: p.y - pan.height)
    }

    private func updateCenter() {
        model.visibleCenter = toBoard(CGPoint(x: viewSize.width / 2, y: viewSize.height / 2))
    }

    private func endLink(from: String, at point: CGPoint) {
        linkDrag = nil
        let p = toBoard(point)
        if let target = model.board.blocks.last(where: { $0.id != from && $0.frame.contains(p) }) {
            model.connect(from, target.id)
        }
    }
}

extension Block {
    var frame: CGRect { CGRect(x: x, y: y, width: width, height: height) }
}

// MARK: - 接続線

struct EdgeLayer: View {
    let board: Board
    let pan: CGSize
    let linkDrag: BoardCanvas.LinkDrag?

    var body: some View {
        Canvas { ctx, _ in
            let rects = Dictionary(
                board.blocks.map { ($0.id, $0.frame.offsetBy(dx: pan.width, dy: pan.height)) },
                uniquingKeysWith: { a, _ in a }
            )
            let color = Color.primary.opacity(0.55)
            for edge in board.edges {
                guard let a = rects[edge.from], let b = rects[edge.to] else { continue }
                let p1 = boundaryPoint(of: a, toward: CGPoint(x: b.midX, y: b.midY))
                let p2 = boundaryPoint(of: b, toward: CGPoint(x: a.midX, y: a.midY))
                drawArrow(ctx, from: p1, to: p2, color: color, dashed: false)
                if let label = edge.label, !label.isEmpty {
                    let mid = CGPoint(x: (p1.x + p2.x) / 2, y: (p1.y + p2.y) / 2 - 8)
                    ctx.draw(Text(label).font(.caption).foregroundStyle(.secondary), at: mid)
                }
            }
            if let d = linkDrag, let a = rects[d.from] {
                let p1 = boundaryPoint(of: a, toward: d.point)
                drawArrow(ctx, from: p1, to: d.point, color: .accentColor, dashed: true)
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

    private func drawArrow(_ ctx: GraphicsContext, from p1: CGPoint, to p2: CGPoint, color: Color, dashed: Bool) {
        var line = Path()
        line.move(to: p1)
        line.addLine(to: p2)
        ctx.stroke(line, with: .color(color),
                   style: StrokeStyle(lineWidth: 1.5, lineCap: .round, dash: dashed ? [5, 4] : []))

        let angle = atan2(p2.y - p1.y, p2.x - p1.x)
        let len: CGFloat = 10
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

    var body: some View {
        Canvas { ctx, size in
            let step: CGFloat = 24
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
