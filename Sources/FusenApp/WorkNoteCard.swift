import AppKit
import FusenCore
import SwiftUI

/// work-notes の task.json 1 つを表すカードの中身。
/// 表示している間は task.json を監視し、件名と高さをボードに反映する。
/// やることはクリックで済みにでき、ダブルクリックで件名・本文・やることを編集できる（task.json に書く）。
struct WorkNoteCardContent: View {
    let model: BoardModel
    let block: Block
    var scale: CGFloat = 1
    var place: DeadlinePlace = .board

    private var note: WorkNote? {
        block.source.flatMap { WorkNoteStore.shared.note(for: $0) }
    }

    var body: some View {
        let note = note
        VStack(alignment: .leading, spacing: 4 * scale) {
            HStack(spacing: 5 * scale) {
                if let note { WorkNoteStatusBadge(status: note.status, scale: scale) }
                Text(title(note))
                    .font(.system(size: 13 * scale, weight: .semibold))
                    .foregroundStyle(Color.black.opacity(0.85))
                    .lineLimit(1)
                    .truncationMode(.tail)
            }
            .frame(height: 24 * scale, alignment: .leading)
            .help(block.source ?? "")

            if let note {
                if !note.body.isEmpty {
                    Text(note.body)
                        .font(.system(size: 12 * scale))
                        .foregroundStyle(Color.black.opacity(0.72))
                        .lineLimit(4)
                        .fixedSize(horizontal: false, vertical: true)
                }
                ForEach(Array(note.todos.enumerated()), id: \.offset) { i, todo in
                    HStack(spacing: 5 * scale) {
                        Button { model.toggleCardTodo(i, of: block.id) } label: {
                            Image(systemName: todo.done ? "checkmark.square.fill" : "square")
                                .foregroundStyle(todo.done ? Color(red: 0.10, green: 0.50, blue: 0.22) : Color.black.opacity(0.5))
                                .contentShape(Rectangle())
                        }
                        .buttonStyle(.plain)
                        .help(todo.done ? "未完了に戻す" : "完了にする")
                        Text(todo.text)
                            .strikethrough(todo.done)
                            .foregroundStyle(Color.black.opacity(todo.done ? 0.4 : 0.85))
                            .lineLimit(1)
                    }
                    .font(.system(size: 12 * scale))
                    .frame(height: 20 * scale)
                }
                if !note.next.isEmpty {
                    HStack(spacing: 4 * scale) {
                        Image(systemName: "arrow.turn.down.right")
                        Text(note.next).lineLimit(1).truncationMode(.tail)
                    }
                    .font(.system(size: 11 * scale))
                    .foregroundStyle(Color.black.opacity(0.6))
                    .frame(height: 18 * scale)
                    .help("next: \(note.next)")
                }
                if !note.records.isEmpty {
                    ViewThatFits(in: .horizontal) {
                        badgeRow(note, compact: false)
                        badgeRow(note, compact: true)
                    }
                    .frame(height: 20 * scale)
                }
            } else {
                Text("task.json を読めません")
                    .font(.system(size: 11 * scale))
                    .foregroundStyle(Color.black.opacity(0.45))
            }
            Spacer(minLength: 0)
            LinkChips(links: chipLinks(note), scale: scale)
            DeadlineFooter(model: model, block: block, scale: scale, place: place)
        }
        .padding(10 * scale)
        .opacity(note?.status.isClosed == true ? 0.5 : 1)
        .modifier(WorkNoteWatch(target: block.source))
        .onAppear { model.syncCard(block.id, note: note) }
        .onChange(of: note) { _, n in model.syncCard(block.id, note: n) }
        .onChange(of: block.width) { _, _ in model.syncCard(block.id, note: note) }
    }

    private func title(_ note: WorkNote?) -> String {
        if let t = note?.title, !t.isEmpty { return t }
        return block.text
    }

    private func badgeRow(_ note: WorkNote, compact: Bool) -> some View {
        let badges = note.badges.sorted { a, b in (a.what == "understood" ? 0 : 1) < (b.what == "understood" ? 0 : 1) }
        return HStack(spacing: 3 * scale) {
            ForEach(badges, id: \.what) { WorkNoteRecordBadge(badge: $0, scale: scale, compact: compact) }
        }
    }

    /// フォルダ（クリックで開く）と task.json の links。ID は表示のたびに変わらないよう固定する
    private func chipLinks(_ note: WorkNote?) -> [BlockLink] {
        var result: [BlockLink] = []
        if let src = block.source {
            result.append(BlockLink(id: "card-folder", kind: .folder, target: src, title: "フォルダ"))
        }
        for (i, l) in (note?.links ?? []).enumerated() {
            result.append(BlockLink(id: "card-link-\(i)", kind: .detect(l), target: BlockLink.Kind.normalize(l)))
        }
        return result + block.links
    }
}

enum WorkNoteCardActions {
    /// context.md があればそれを、なければフォルダを開く
    @MainActor
    static func open(_ source: String?, contextFirst: Bool = true) {
        guard let source else { return }
        let folder = URL(fileURLWithPath: (source as NSString).expandingTildeInPath, isDirectory: true)
        let context = folder.appendingPathComponent("context.md")
        if contextFirst, FileManager.default.fileExists(atPath: context.path) {
            NSWorkspace.shared.open(context)
        } else {
            NSWorkspace.shared.open(folder)
        }
    }

    /// カードを分ける: 新しい件名と、移すやること（0 始まり）を聞く
    @MainActor
    static func askSplit(_ note: WorkNote) -> (title: String, todos: [Int])? {
        let alert = NSAlert()
        alert.messageText = "カードを分割"
        alert.informativeText = "選んだやることを新しい work-notes の件に移し、2 枚目のカードを矢印でつなぎます。"
        alert.addButton(withTitle: "分割")
        alert.addButton(withTitle: "キャンセル")

        let width: CGFloat = 320
        let field = NSTextField(string: note.title)
        field.placeholderString = "新しいカードの件名"
        field.frame.size.width = width
        let boxes = note.todos.map { todo -> NSButton in
            let b = NSButton(checkboxWithTitle: todo.text, target: nil, action: nil)
            b.lineBreakMode = .byTruncatingTail
            b.toolTip = todo.text
            return b
        }
        let stack = NSStackView(views: [field, NSTextField(labelWithString: "移すやること:")] + boxes)
        stack.orientation = .vertical
        stack.alignment = .leading
        stack.spacing = 6
        stack.translatesAutoresizingMaskIntoConstraints = false
        field.widthAnchor.constraint(equalToConstant: width).isActive = true
        for b in boxes { b.widthAnchor.constraint(lessThanOrEqualToConstant: width).isActive = true }
        stack.frame.size = stack.fittingSize
        alert.accessoryView = stack
        alert.window.initialFirstResponder = field

        while alert.runModal() == .alertFirstButtonReturn {
            let title = field.stringValue.trimmingCharacters(in: .whitespacesAndNewlines)
            let picked = boxes.indices.filter { boxes[$0].state == .on }
            if !title.isEmpty, !picked.isEmpty { return (title, picked) }
            NSSound.beep()
        }
        return nil
    }

    /// work-notes のフォルダを選ぶ
    @MainActor
    static func pickFolder() -> String? {
        let panel = NSOpenPanel()
        panel.canChooseDirectories = true
        panel.canChooseFiles = false
        panel.prompt = "カードにする"
        panel.message = "task.json のある work-notes のフォルダを選んでください"
        let root = WorkNotes.rootDirectory()
        if FileManager.default.fileExists(atPath: root.path) { panel.directoryURL = root }
        guard panel.runModal() == .OK, let url = panel.url else { return nil }
        return url.path
    }
}
