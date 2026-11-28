import AppKit
import FusenCore
import SwiftUI

/// ボード上の要素。ノート（付箋）とグループ（タイトル付きの枠）の両方を描く。
struct BlockView: View {
    let model: BoardModel
    let block: Block
    let onSelect: () -> Void
    let onLinkDrag: (Side, CGPoint) -> Void
    let onLinkEnd: (Side, CGPoint) -> Void

    @State private var moveStarts: [String: CGPoint]?
    @State private var sizeStart: CGSize?
    @State private var draft = ""
    @FocusState private var textFocused: Bool
    @State private var hovering = false

    private var isSelected: Bool { model.selection.contains(block.id) }
    private var isEditing: Bool { model.editingID == block.id }
    private var showPorts: Bool { (isSelected || hovering) && !isEditing }
    /// ズーム倍率。サイズ・文字・余白にこれを掛けて描く（scaleEffect だと編集中の TextField が追従しないため）
    private var z: CGFloat { model.scale }
    private var viewFrame: CGRect { model.toView(block.frame) }
    private var radius: CGFloat { (block.isGroup ? 12 : 8) * z }
    /// グループのタイトル部分の高さ（ここをダブルクリックするとタイトル編集）
    private var titleBand: CGFloat { 30 * z }

    var body: some View {
        styled
            // 当たり判定は本体に。ハンドルの overlay より後ろで付けるとはみ出し部分がクリックを受けない
            .contentShape(RoundedRectangle(cornerRadius: radius, style: .continuous))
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
            // グループは中の空いた所で範囲選択、タイトル部分で移動（groupContent）
            .gesture(block.isGroup ? AnyGesture(marqueeGesture(model).map { _ in () }) : AnyGesture(moveGesture.map { _ in () }),
                     including: isEditing ? .subviews : .all)
            .onTapGesture(count: 2, coordinateSpace: .named("canvas")) { loc in doubleClick(at: loc) }
            // onTapGesture だとダブルクリック判定の待ち（約0.5秒）が入るので、同時認識で即座に選択する
            .simultaneousGesture(TapGesture().onEnded {
                model.click(block.id)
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

    @ViewBuilder private var styled: some View {
        if block.isGroup {
            groupContent
                .frame(width: viewFrame.width, height: viewFrame.height, alignment: .topLeading)
                .background(RoundedRectangle(cornerRadius: radius, style: .continuous)
                    .fill(block.color.fill.opacity(0.28)))
                .overlay(
                    RoundedRectangle(cornerRadius: radius, style: .continuous)
                        .strokeBorder(isSelected ? Color.accentColor : block.color.strokeColor,
                                      lineWidth: isSelected ? 2 : 1.5)
                )
        } else {
            noteContent
                .frame(width: viewFrame.width, height: viewFrame.height, alignment: .topLeading)
                .clipped()
                .background(RoundedRectangle(cornerRadius: radius, style: .continuous).fill(block.color.fill))
                .overlay(
                    RoundedRectangle(cornerRadius: radius, style: .continuous)
                        .strokeBorder(isSelected ? Color.accentColor : Color.black.opacity(0.12),
                                      lineWidth: isSelected ? 2 : 1)
                )
                .shadow(color: .black.opacity(0.12), radius: 3, y: 1)
                .environment(\.colorScheme, .light)
        }
    }

    private var groupContent: some View {
        HStack(spacing: 6 * z) {
            Image(systemName: "rectangle.dashed")
                .foregroundStyle(block.color.strokeColor)
            titleField(placeholder: "グループ名")
                .font(.system(size: 13 * z, weight: .semibold))
            Spacer(minLength: 0)
            LinkChips(links: block.links, scale: z)
        }
        .font(.system(size: 12 * z))
        .padding(.horizontal, 10 * z)
        .frame(height: titleBand)
        .contentShape(Rectangle())
        .gesture(moveGesture, including: isEditing ? .subviews : .all)
        .help("ドラッグで移動")
    }

    @ViewBuilder private var noteContent: some View {
        if block.isCard {
            WorkNoteCardContent(model: model, block: block, scale: z)
        } else {
            plainNoteContent
        }
    }

    private var plainNoteContent: some View {
        VStack(alignment: .leading, spacing: 6 * z) {
            titleField(placeholder: "ダブルクリックで編集")
            if !block.tasks.isEmpty {
                VStack(alignment: .leading, spacing: 2 * z) {
                    ForEach(block.tasks) { task in
                        TaskRow(model: model, blockID: block.id, task: task, scale: z,
                                editingID: Binding(get: { model.editingTaskID }, set: { model.editingTaskID = $0 }))
                    }
                }
            }
            Spacer(minLength: 0)
            WorkNoteSummaries(links: block.links, scale: z)
            LinkChips(links: block.links, scale: z)
        }
        .font(.system(size: 13 * z))
        .padding(10 * z)
    }

    @ViewBuilder private func titleField(placeholder: String) -> some View {
        if isEditing {
            TextField(block.isGroup ? "グループ名" : "テキスト", text: $draft, axis: block.isGroup ? .horizontal : .vertical)
                .textFieldStyle(.plain)
                .focused($textFocused)
                .onSubmit(endEditing)
                .onExitCommand(perform: endEditing)
                .onAppear {
                    draft = block.text
                    textFocused = true
                }
        } else {
            Text(block.text.isEmpty ? placeholder : block.text)
                .foregroundStyle(block.text.isEmpty ? Color.secondary.opacity(0.6) : (block.isGroup ? Color.primary : Color.black.opacity(0.85)))
                .lineLimit(block.isGroup ? 1 : nil)
                .frame(maxWidth: .infinity, alignment: .leading)
        }
    }

    private func endEditing() {
        if model.editingID == block.id { model.editingID = nil }
    }

    /// ノート: 本文を編集。グループ: タイトル部分なら名前を編集、それ以外ならそこにノートを追加。
    private func doubleClick(at loc: CGPoint) {
        // カードは fusen からは書き換えない。context.md（なければフォルダ）を開く
        if block.isCard {
            WorkNoteCardActions.open(block.source)
            return
        }
        if block.isGroup && loc.y - viewFrame.minY > titleBand {
            let id = model.addBlock(centeredAt: model.toBoard(loc))
            // 同じクリックでこのグループの選択（simultaneousGesture）も走るので、その後に選択・編集する
            DispatchQueue.main.async {
                model.selection = [id]
                model.editingID = id
            }
            return
        }
        model.selection = [block.id]
        model.editingID = block.id
    }

    private var moveGesture: some Gesture {
        DragGesture(minimumDistance: 3, coordinateSpace: .named("canvas"))
            .onChanged { v in
                if moveStarts == nil {
                    if !isSelected { model.click(block.id) }
                    moveStarts = model.moveTargets(grabbing: block.id)
                    onSelect()
                }
                guard let starts = moveStarts else { return }
                model.move(starts, by: CGSize(width: v.translation.width / z, height: v.translation.height / z))
            }
            .onEnded { _ in
                if let starts = moveStarts { model.finishMove(starts) }
                moveStarts = nil
            }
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
        let minSize = block.isGroup ? CGSize(width: 120, height: 80) : CGSize(width: 80, height: 44)
        return Image(systemName: "arrow.down.right")
            .font(.system(size: 8, weight: .bold))
            .foregroundStyle(Color.secondary)
            .frame(width: 14, height: 14)
            .contentShape(Rectangle())
            .gesture(
                DragGesture(minimumDistance: 1, coordinateSpace: .named("canvas"))
                    .onChanged { v in
                        if sizeStart == nil { sizeStart = CGSize(width: block.width, height: block.height) }
                        guard let s = sizeStart else { return }
                        model.updateBlock(block.id) {
                            $0.width = max(minSize.width, s.width + v.translation.width / z).rounded()
                            $0.height = max(minSize.height, s.height + v.translation.height / z).rounded()
                        }
                    }
                    .onEnded { _ in sizeStart = nil }
            )
            .padding(2)
    }
}

// MARK: - タスク

struct TaskRow: View {
    let model: BoardModel
    let blockID: String
    let task: TaskItem
    var scale: CGFloat = 1
    /// 編集中のタスク。ボードと付箋でそれぞれ持つ（同じタスクを両方で編集し合わないように）
    @Binding var editingID: String?

    @State private var draft = ""
    @FocusState private var focused: Bool

    private var isEditing: Bool { editingID == task.id }

    var body: some View {
        HStack(spacing: 5 * scale) {
            Button { model.toggleTask(task.id, in: blockID) } label: {
                Image(systemName: task.done ? "checkmark.square.fill" : "square")
                    .foregroundStyle(task.done ? Color(red: 0.10, green: 0.50, blue: 0.22) : Color.black.opacity(0.55))
                    .frame(width: 14 * scale, height: 14 * scale)
                    .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .help(task.done ? "未完了に戻す" : "完了にする")

            if isEditing {
                TextField("タスク", text: $draft)
                    .textFieldStyle(.plain)
                    .focused($focused)
                    // Enter で確定して次のタスクへ、Esc で確定して終了
                    .onSubmit { commit(addNext: true) }
                    .onExitCommand { commit(addNext: false) }
                    // 空のときの Backspace でタスクを消し、上のタスクへ
                    // （入力欄が Backspace を先に処理するので onKeyPress では届かない。キーを先回りして見る）
                    .background(EmptyBackspaceCatcher(isEmpty: draft.isEmpty) {
                        editingID = model.removeTaskReturningPrevious(task.id, in: blockID)
                    })
                    .onAppear {
                        draft = task.text
                        focused = true
                    }
                    .background(CursorToEnd())
                    .onChange(of: focused) { _, f in
                        if !f && editingID == task.id { commit(addNext: false) }
                    }
            } else {
                Text(task.text.isEmpty ? " " : task.text)
                    .strikethrough(task.done)
                    .foregroundStyle(Color.black.opacity(task.done ? 0.4 : 0.85))
                    .lineLimit(1)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .contentShape(Rectangle())
                    .onTapGesture(count: 2) { editingID = task.id }
            }
        }
        .font(.system(size: 12 * scale))
        .frame(height: 18 * scale)
    }

    private func commit(addNext: Bool) {
        if editingID == task.id { editingID = nil }
        if let next = model.commitTask(task.id, in: blockID, text: draft, addNext: addNext) {
            editingID = next
        }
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

    /// フォルダリンク先の task.json（work-notes）
    private var workNote: WorkNote? {
        link.kind == .folder ? WorkNoteStore.shared.note(for: link.target) : nil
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
                .opacity(workNote?.status.isClosed == true ? 0.45 : 1)
        }
        .buttonStyle(.plain)
        .help(helpText)
        .modifier(WorkNoteWatch(target: link.kind == .folder ? link.target : nil))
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
        case .folder:
            guard let n = workNote else { return link.target }
            var lines = [n.title.isEmpty ? link.displayName : n.title, "status: \(n.status.label)"]
            if !n.next.isEmpty { lines.append("next: \(n.next)") }
            lines.append(link.target)
            return lines.joined(separator: "\n")
        default:
            return link.target
        }
    }
}

/// フォーカスした入力欄は全選択になるので、カーソルを末尾に移す（続けて打てるように）。
/// 入力欄と同じウィンドウの、編集中のテキスト（フィールドエディタ）に直接指示する。
struct CursorToEnd: NSViewRepresentable {
    func makeNSView(context: Context) -> NSView { Probe() }
    func updateNSView(_ v: NSView, context: Context) {}

    final class Probe: NSView {
        override func hitTest(_ point: NSPoint) -> NSView? { nil }
        override func viewDidMoveToWindow() {
            super.viewDidMoveToWindow()
            // フォーカスが入るのを待ってから（2 回分の runloop）
            DispatchQueue.main.async { [weak self] in
                DispatchQueue.main.async {
                    guard let tv = self?.window?.firstResponder as? NSTextView else { return }
                    tv.setSelectedRange(NSRange(location: tv.string.utf16.count, length: 0))
                }
            }
        }
    }
}

/// 入力欄が空のときの Backspace を、入力欄より先に受け取る（同じウィンドウのキー入力だけ）
struct EmptyBackspaceCatcher: NSViewRepresentable {
    let isEmpty: Bool
    let action: () -> Void

    func makeNSView(context: Context) -> CatcherView {
        let v = CatcherView()
        v.isEmpty = isEmpty
        v.action = action
        return v
    }

    func updateNSView(_ v: CatcherView, context: Context) {
        v.isEmpty = isEmpty
        v.action = action
    }

    final class CatcherView: NSView {
        var isEmpty = false
        var action: () -> Void = {}
        private var monitor: Any?

        override func hitTest(_ point: NSPoint) -> NSView? { nil }

        override func viewDidMoveToWindow() {
            super.viewDidMoveToWindow()
            if let monitor { NSEvent.removeMonitor(monitor); self.monitor = nil }
            guard window != nil else { return }
            monitor = NSEvent.addLocalMonitorForEvents(matching: .keyDown) { [weak self] event in
                guard let self, event.window === self.window, self.isEmpty, event.keyCode == 51,
                      event.modifierFlags.intersection([.command, .option, .control, .shift]).isEmpty
                else { return event }
                MainActor.assumeIsolated { self.action() }
                return nil
            }
        }

        deinit { if let monitor { NSEvent.removeMonitor(monitor) } }
    }
}
