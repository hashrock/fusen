import FusenCore
import SwiftUI

struct BlockView: View {
    let model: BoardModel
    let block: Block
    let onSelect: () -> Void
    let onLinkDrag: (Side, CGPoint) -> Void
    let onLinkEnd: (Side, CGPoint) -> Void

    @State private var moveStart: CGPoint?
    @State private var sizeStart: CGSize?
    @State private var draft = ""
    @FocusState private var textFocused: Bool
    @State private var hovering = false

    private var isSelected: Bool { model.selection.contains(block.id) }
    private var isEditing: Bool { model.editingID == block.id }
    private var showPorts: Bool { (isSelected || hovering) && !isEditing }
    /// ズーム倍率。サイズ・文字・余白にこれを掛けて描く（scaleEffect だと編集中の TextField が追従しないため）
    private var z: CGFloat { model.zoom }
    private var viewFrame: CGRect { model.toView(block.frame) }

    var body: some View {
        content
            .frame(width: viewFrame.width, height: viewFrame.height, alignment: .topLeading)
            .background(RoundedRectangle(cornerRadius: 8 * z, style: .continuous).fill(block.color.fill))
            .overlay(
                RoundedRectangle(cornerRadius: 8 * z, style: .continuous)
                    .strokeBorder(isSelected ? Color.accentColor : Color.black.opacity(0.12),
                                  lineWidth: isSelected ? 2 : 1)
            )
            .shadow(color: .black.opacity(0.12), radius: 3, y: 1)
            // 当たり判定はカード本体に。ハンドルの overlay より後ろで付けるとはみ出し部分がクリックを受けない
            .contentShape(RoundedRectangle(cornerRadius: 8 * z, style: .continuous))
            .overlay(alignment: .topTrailing) {
                if block.pinned {
                    Image(systemName: block.alwaysOnTop ? "pin.circle.fill" : "pin.fill")
                        .font(.system(size: 10 * z))
                        .foregroundStyle(Color.black.opacity(0.5))
                        .padding(6 * z)
                        .help(block.alwaysOnTop ? "デスクトップに表示中（最前面）" : "デスクトップに表示中")
                }
            }
            .overlay(alignment: .bottomTrailing) {
                if isSelected && !isEditing { resizeHandle }
            }
            // 接続点（上下左右）。選択中かホバー中に出す
            .overlay(alignment: .top) { if showPorts { portHandle(.top).offset(y: -12) } }
            .overlay(alignment: .trailing) { if showPorts { portHandle(.right).offset(x: 12) } }
            .overlay(alignment: .bottom) { if showPorts { portHandle(.bottom).offset(y: 12) } }
            .overlay(alignment: .leading) { if showPorts { portHandle(.left).offset(x: -12) } }
            .onHover { hovering = $0 }
            .environment(\.colorScheme, .light)
            .gesture(moveGesture, including: isEditing ? .subviews : .all)
            .onTapGesture(count: 2) {
                model.selection = [block.id]
                model.editingID = block.id
            }
            // onTapGesture だとダブルクリック判定の待ち（約0.5秒）が入るので、同時認識で即座に選択する
            .simultaneousGesture(TapGesture().onEnded {
                if model.editingID != block.id { model.editingID = nil }
                model.selection = [block.id]
                onSelect()
            })
            .onChange(of: isEditing) { was, now in
                // 編集終了時（Enter・Esc・他所をクリック・別ブロックを編集）にテキストを確定
                if was && !now && draft != block.text {
                    let text = draft
                    model.updateBlock(block.id) { $0.text = text }
                }
            }
            // position は最後に。先に付けるとジェスチャーがキャンバス全体に広がる。
            .position(x: viewFrame.midX, y: viewFrame.midY)
    }

    @ViewBuilder private var content: some View {
        VStack(alignment: .leading, spacing: 6 * z) {
            if isEditing {
                TextField("テキスト", text: $draft, axis: .vertical)
                    .textFieldStyle(.plain)
                    .focused($textFocused)
                    .onSubmit(endEditing)
                    .onExitCommand(perform: endEditing)
                    .onAppear {
                        draft = block.text
                        textFocused = true
                    }
            } else {
                Text(block.text.isEmpty ? "ダブルクリックで編集" : block.text)
                    .foregroundStyle(block.text.isEmpty ? Color.black.opacity(0.3) : Color.black.opacity(0.85))
                    .frame(maxWidth: .infinity, alignment: .leading)
            }
            Spacer(minLength: 0)
            LinkChips(links: block.links, scale: z)
        }
        .font(.system(size: 13 * z))
        .padding(10 * z)
    }

    private func endEditing() {
        if model.editingID == block.id { model.editingID = nil }
    }

    private var moveGesture: some Gesture {
        DragGesture(minimumDistance: 3, coordinateSpace: .named("canvas"))
            .onChanged { v in
                if moveStart == nil {
                    moveStart = CGPoint(x: block.x, y: block.y)
                    if !isSelected { model.selection = [block.id] }
                    onSelect()
                }
                guard let s = moveStart else { return }
                model.updateBlock(block.id) {
                    $0.x = (s.x + v.translation.width / z).rounded()
                    $0.y = (s.y + v.translation.height / z).rounded()
                }
            }
            .onEnded { _ in moveStart = nil }
    }

    private func portHandle(_ side: Side) -> some View {
        Circle()
            .fill(Color.accentColor)
            .frame(width: 10, height: 10)
            .overlay(Circle().stroke(.white, lineWidth: 2))
            .padding(7)
            .contentShape(Rectangle())
            .gesture(
                DragGesture(minimumDistance: 1, coordinateSpace: .named("canvas"))
                    .onChanged { onLinkDrag(side, $0.location) }
                    .onEnded { onLinkEnd(side, $0.location) }
            )
            .help("ドラッグして別のブロックに接続")
    }

    private var resizeHandle: some View {
        Image(systemName: "arrow.down.right")
            .font(.system(size: 8, weight: .bold))
            .foregroundStyle(Color.black.opacity(0.4))
            .frame(width: 14, height: 14)
            .contentShape(Rectangle())
            .gesture(
                DragGesture(minimumDistance: 1, coordinateSpace: .named("canvas"))
                    .onChanged { v in
                        if sizeStart == nil { sizeStart = CGSize(width: block.width, height: block.height) }
                        guard let s = sizeStart else { return }
                        model.updateBlock(block.id) {
                            $0.width = max(80, s.width + v.translation.width / z).rounded()
                            $0.height = max(44, s.height + v.translation.height / z).rounded()
                        }
                    }
                    .onEnded { _ in sizeStart = nil }
            )
            .padding(2)
    }
}

// MARK: - リンク表示

struct LinkChips: View {
    let links: [BlockLink]
    var scale: CGFloat = 1

    var body: some View {
        if !links.isEmpty {
            HStack(spacing: 4 * scale) {
                ForEach(links) { LinkChip(link: $0, scale: scale) }
            }
        }
    }
}

struct LinkChip: View {
    let link: BlockLink
    let scale: CGFloat

    private var ref: GitHubRef? { link.kind == .github ? GitHubRef(link.target) : nil }

    private var entry: GitHubStatusStore.Entry? {
        ref.flatMap { GitHubStatusStore.shared.entry(for: $0) }
    }

    private var status: GitHubItemStatus? {
        if case .loaded(let s, _)? = entry { return s }
        return nil
    }

    var body: some View {
        Button { LinkActions.open(link) } label: {
            Label(link.displayName, systemImage: status?.symbol ?? link.kind.symbol)
                .labelStyle(.titleAndIcon)
                .font(.system(size: 10 * scale, weight: .medium))
                .lineLimit(1)
                .padding(.horizontal, 6 * scale)
                .padding(.vertical, 2 * scale)
                .background(Capsule().fill(status.map { $0.color.opacity(0.16) } ?? Color.black.opacity(0.08)))
                .foregroundStyle(status?.color ?? Color.black.opacity(0.75))
        }
        .buttonStyle(.plain)
        .help(helpText)
        .task(id: link.target) {
            // 表示中は定期的に状態を確認する（実際の取得は GitHubStatusStore.maxAge ごと）
            guard let ref else { return }
            while !Task.isCancelled {
                GitHubStatusStore.shared.ensure(ref)
                try? await Task.sleep(for: .seconds(60))
            }
        }
    }

    private var helpText: String {
        switch link.kind {
        case .herdr:
            return "クリックで `hc attach \(link.target)` をコピー"
        case .github:
            switch entry {
            case .loaded(let s, _)?: return "\(s.isPull ? "PR" : "Issue") \(s.label): \(s.title)\n\(link.target)"
            case .failed(let msg, _)?: return "状態を取得できませんでした: \(msg)\n\(link.target)"
            case nil: return link.target
            }
        default:
            return link.target
        }
    }
}
