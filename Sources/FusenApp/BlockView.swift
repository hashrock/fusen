import FusenCore
import SwiftUI

struct BlockView: View {
    let model: BoardModel
    let block: Block
    let pan: CGSize
    let onSelect: () -> Void
    let onLinkDrag: (CGPoint) -> Void
    let onLinkEnd: (CGPoint) -> Void

    @State private var moveStart: CGPoint?
    @State private var sizeStart: CGSize?
    @State private var draft = ""
    @FocusState private var textFocused: Bool

    private var isSelected: Bool { model.selection.contains(block.id) }
    private var isEditing: Bool { model.editingID == block.id }

    var body: some View {
        content
            .frame(width: block.width, height: block.height, alignment: .topLeading)
            .background(RoundedRectangle(cornerRadius: 8, style: .continuous).fill(block.color.fill))
            .overlay(
                RoundedRectangle(cornerRadius: 8, style: .continuous)
                    .strokeBorder(isSelected ? Color.accentColor : Color.black.opacity(0.12),
                                  lineWidth: isSelected ? 2 : 1)
            )
            .shadow(color: .black.opacity(0.12), radius: 3, y: 1)
            .overlay(alignment: .topTrailing) {
                if block.pinned {
                    Image(systemName: block.alwaysOnTop ? "pin.circle.fill" : "pin.fill")
                        .font(.system(size: 10))
                        .foregroundStyle(Color.black.opacity(0.5))
                        .padding(6)
                        .help(block.alwaysOnTop ? "デスクトップに表示中（最前面）" : "デスクトップに表示中")
                }
            }
            .overlay(alignment: .bottomTrailing) {
                if isSelected && !isEditing { resizeHandle }
            }
            .overlay(alignment: .trailing) {
                if isSelected && !isEditing { connectHandle.offset(x: 10) }
            }
            .environment(\.colorScheme, .light)
            .contentShape(Rectangle())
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
            .contextMenu { BlockMenu(model: model, block: block) }
            .onChange(of: isEditing) { was, now in
                // 編集終了時（Enter・Esc・他所をクリック・別ブロックを編集）にテキストを確定
                if was && !now && draft != block.text {
                    let text = draft
                    model.updateBlock(block.id) { $0.text = text }
                }
            }
            // position は最後に。先に付けるとジェスチャーがキャンバス全体に広がる。
            .position(x: block.x + block.width / 2 + pan.width,
                      y: block.y + block.height / 2 + pan.height)
    }

    @ViewBuilder private var content: some View {
        VStack(alignment: .leading, spacing: 6) {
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
            LinkChips(links: block.links)
        }
        .font(.system(size: 13))
        .padding(10)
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
                    $0.x = (s.x + v.translation.width).rounded()
                    $0.y = (s.y + v.translation.height).rounded()
                }
            }
            .onEnded { _ in moveStart = nil }
    }

    private var connectHandle: some View {
        Circle()
            .fill(Color.accentColor)
            .frame(width: 12, height: 12)
            .overlay(Circle().stroke(.white, lineWidth: 2))
            .padding(4)
            .contentShape(Circle())
            .gesture(
                DragGesture(minimumDistance: 1, coordinateSpace: .named("canvas"))
                    .onChanged { onLinkDrag($0.location) }
                    .onEnded { onLinkEnd($0.location) }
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
                            $0.width = max(80, s.width + v.translation.width).rounded()
                            $0.height = max(44, s.height + v.translation.height).rounded()
                        }
                    }
                    .onEnded { _ in sizeStart = nil }
            )
            .padding(2)
    }
}

// MARK: - 右クリックメニュー

struct BlockMenu: View {
    let model: BoardModel
    let block: Block

    var body: some View {
        Button(block.pinned ? "デスクトップから外す" : "デスクトップにピン留め") {
            model.togglePin(block.id)
        }
        if block.pinned {
            Button(block.alwaysOnTop ? "最前面表示をやめる" : "常に最前面に表示") {
                model.updateBlock(block.id) { $0.alwaysOnTop.toggle() }
            }
        }
        Menu("色") {
            ForEach(BlockColor.allCases, id: \.self) { c in
                Button(c.label) { model.updateBlock(block.id) { $0.color = c } }
            }
        }

        Divider()

        Menu("リンクを追加") {
            Button("GitHub Issue / PR…") { model.linkPrompt = .init(blockID: block.id, kind: .github) }
            Button("フォルダ…") {
                if let path = LinkActions.pickFolder() {
                    model.addLink(to: block.id, kind: .folder, target: path)
                }
            }
            Button("herdr ターミナル…") { model.linkPrompt = .init(blockID: block.id, kind: .herdr) }
            Button("URL…") { model.linkPrompt = .init(blockID: block.id, kind: .url) }
        }
        if !block.links.isEmpty {
            Menu("リンクを開く") {
                ForEach(block.links) { l in Button(l.displayName) { LinkActions.open(l) } }
            }
            Menu("リンクを削除") {
                ForEach(block.links) { l in
                    Button(l.displayName) { model.removeLink(blockID: block.id, linkID: l.id) }
                }
            }
        }

        let edges = model.board.edges.filter { $0.from == block.id || $0.to == block.id }
        if !edges.isEmpty {
            Menu("接続を解除") {
                ForEach(edges) { e in
                    Button(edgeTitle(e)) { model.removeEdge(e.id) }
                }
            }
        }

        Divider()

        Button("削除", role: .destructive) { model.delete([block.id]) }
    }

    private func edgeTitle(_ e: FusenCore.Edge) -> String {
        let outgoing = e.from == block.id
        let otherID = outgoing ? e.to : e.from
        let text = model.board.block(otherID)?.text ?? otherID
        let short = text.split(separator: "\n").first.map(String.init) ?? otherID
        return (outgoing ? "→ " : "← ") + String(short.prefix(24))
    }
}

// MARK: - リンク表示

struct LinkChips: View {
    let links: [BlockLink]

    var body: some View {
        if !links.isEmpty {
            HStack(spacing: 4) {
                ForEach(links) { link in
                    Button { LinkActions.open(link) } label: {
                        Label(link.displayName, systemImage: link.kind.symbol)
                            .labelStyle(.titleAndIcon)
                            .font(.system(size: 10, weight: .medium))
                            .lineLimit(1)
                            .padding(.horizontal, 6)
                            .padding(.vertical, 2)
                            .background(Capsule().fill(Color.black.opacity(0.08)))
                            .foregroundStyle(Color.black.opacity(0.75))
                    }
                    .buttonStyle(.plain)
                    .help(link.kind == .herdr ? "クリックで `hc attach \(link.target)` をコピー" : link.target)
                }
            }
        }
    }
}
