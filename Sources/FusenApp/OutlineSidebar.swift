import AppKit
import FusenCore
import SwiftUI
import UniformTypeIdentifiers

/// 図の木構造（グループ → ノート → タスク）を編集するサイドバー。キャンバスと選択を共有する。
struct OutlineSidebar: View {
    let model: BoardModel
    @ViewState private var collapsed: Set<String> = []
    @ViewState private var renamingID: String?
    @ViewState private var dropTarget: String?

    struct Row: Identifiable {
        enum Kind { case group, note, task, card }
        let id: String
        let kind: Kind
        let depth: Int
        let title: String
        let hasChildren: Bool
        /// タスクなら持ち主のノート
        let owner: String?
        let done: Bool
        let color: BlockColor
        let progress: String?
    }

    private var rows: [Row] {
        let board = model.board
        var result: [Row] = []
        func add(_ b: Block, depth: Int) {
            let kids = board.children(of: b.id)
            let hasChildren = !kids.isEmpty || !b.tasks.isEmpty
            let note = b.isCard ? b.source.flatMap { WorkNoteStore.shared.note(for: $0) } : nil
            let progress: String? = b.isCard
                ? note.flatMap { $0.todos.isEmpty ? $0.status.label : "\($0.todos.filter(\.done).count)/\($0.todos.count)" }
                : (b.tasks.isEmpty ? nil : "\(b.tasks.filter(\.done).count)/\(b.tasks.count)")
            result.append(Row(
                id: b.id, kind: b.isGroup ? .group : (b.isCard ? .card : .note), depth: depth,
                title: note.map { $0.title.isEmpty ? b.text : $0.title } ?? b.text,
                hasChildren: hasChildren, owner: nil, done: note?.status.isClosed ?? false, color: b.color,
                progress: progress
            ))
            guard !collapsed.contains(b.id) else { return }
            for t in b.tasks {
                result.append(Row(id: t.id, kind: .task, depth: depth + 1, title: t.text, hasChildren: false,
                                  owner: b.id, done: t.done, color: b.color, progress: nil))
            }
            for k in kids { add(k, depth: depth + 1) }
        }
        for top in board.children(of: nil) { add(top, depth: 0) }
        return result
    }

    var body: some View {
        VStack(spacing: 0) {
            HStack {
                Text("アウトライン").font(.system(size: 11, weight: .semibold)).foregroundStyle(.secondary)
                Spacer()
                Button { collapsed = [] } label: { Image(systemName: "chevron.down.2") }
                    .help("すべて展開")
                Button { collapsed = Set(model.board.blocks.map(\.id)) } label: { Image(systemName: "chevron.up.2") }
                    .help("すべて折りたたむ")
            }
            .buttonStyle(.plain)
            .padding(.horizontal, 10)
            .frame(height: 28)

            ScrollView {
                LazyVStack(alignment: .leading, spacing: 0) {
                    ForEach(rows) { row in
                        OutlineRow(model: model, row: row,
                                   isCollapsed: collapsed.contains(row.id),
                                   isRenaming: renamingID == row.id,
                                   isDropTarget: dropTarget == row.id,
                                   toggle: { toggle(row.id) },
                                   startRename: { renamingID = row.id },
                                   endRename: { renamingID = nil })
                            .draggable(row.id)
                            .dropDestination(for: String.self) { ids, _ in
                                drop(ids, on: row)
                            } isTargeted: { dropTarget = $0 ? row.id : (dropTarget == row.id ? nil : dropTarget) }
                    }
                    // 余白へのドロップ = トップレベルの末尾へ
                    Color.clear
                        .frame(height: 80)
                        .contentShape(Rectangle())
                        .onTapGesture { model.selection = [] }
                        .dropDestination(for: String.self) { ids, _ in
                            model.moveToTopLevel(ids)
                            return true
                        }
                }
                .padding(.vertical, 4)
            }
        }
        .background(Color(nsColor: .controlBackgroundColor))
        .onDeleteCommand { if renamingID == nil { model.deleteSelection() } }
    }

    private func toggle(_ id: String) {
        if collapsed.contains(id) { collapsed.remove(id) } else { collapsed.insert(id) }
    }

    /// グループの上: その中へ / ノートの上: そのノートの前へ（タスクならそのノートへ） / タスクの上: その前へ
    private func drop(_ ids: [String], on row: Row) -> Bool {
        var ok = false
        for id in ids where id != row.id {
            ok = model.outlineMove(id, onto: row.id, kind: row.kind, owner: row.owner) || ok
        }
        if ok, row.kind == .group { collapsed.remove(row.id) }
        return ok
    }
}

struct OutlineRow: View {
    let model: BoardModel
    let row: OutlineSidebar.Row
    let isCollapsed: Bool
    let isRenaming: Bool
    let isDropTarget: Bool
    let toggle: () -> Void
    let startRename: () -> Void
    let endRename: () -> Void

    @ViewState private var draft = ""
    @FocusState private var focused: Bool

    private var isSelected: Bool {
        row.kind == .task ? false : model.selection.contains(row.id)
    }

    var body: some View {
        HStack(spacing: 4) {
            Color.clear.frame(width: CGFloat(row.depth) * 14, height: 1)
            Button(action: toggle) {
                Image(systemName: isCollapsed ? "chevron.right" : "chevron.down")
                    .font(.system(size: 9, weight: .semibold))
                    .foregroundStyle(.secondary)
                    .frame(width: 12, height: 12)
                    .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .opacity(row.hasChildren ? 1 : 0)
            .disabled(!row.hasChildren)

            icon

            if isRenaming {
                TextField("", text: $draft)
                    .textFieldStyle(.plain)
                    .focused($focused)
                    .onAppear { draft = row.title; focused = true }
                    .onSubmit(commit)
                    .onExitCommand(perform: endRename)
                    .onChange(of: focused) { _, f in if !f { commit() } }
            } else {
                Text(row.title.isEmpty ? "（無題）" : row.title.replacingOccurrences(of: "\n", with: " "))
                    .lineLimit(1)
                    .truncationMode(.tail)
                    .strikethrough(row.kind == .task && row.done)
                    .foregroundStyle(row.title.isEmpty || (row.kind == .task && row.done) ? .secondary : .primary)
                    .fontWeight(row.kind == .group ? .semibold : .regular)
            }
            Spacer(minLength: 4)
            if let p = row.progress {
                Text(p).font(.system(size: 10)).monospacedDigit().foregroundStyle(.secondary)
            }
        }
        .font(.system(size: 12))
        .padding(.horizontal, 8)
        .frame(height: 22)
        .background(
            RoundedRectangle(cornerRadius: 4)
                .fill(isSelected ? Color.accentColor.opacity(0.22) : Color.clear)
                .padding(.horizontal, 4)
        )
        .overlay(
            RoundedRectangle(cornerRadius: 4)
                .strokeBorder(Color.accentColor, lineWidth: isDropTarget ? 1.5 : 0)
                .padding(.horizontal, 4)
        )
        .contentShape(Rectangle())
        .onTapGesture(count: 2) { startRename() }
        .simultaneousGesture(TapGesture().onEnded { select() })
        .contextMenu { menu }
    }

    @ViewBuilder private var icon: some View {
        switch row.kind {
        case .group:
            Image(systemName: "rectangle.dashed").foregroundStyle(row.color.strokeColor)
                .frame(width: 14)
        case .note:
            RoundedRectangle(cornerRadius: 2).fill(row.color.fill)
                .overlay(RoundedRectangle(cornerRadius: 2).strokeBorder(Color.black.opacity(0.15)))
                .frame(width: 11, height: 11)
                .frame(width: 14)
        case .card:
            Image(systemName: "doc.text").foregroundStyle(row.color.strokeColor)
                .frame(width: 14)
        case .task:
            Button {
                if let owner = row.owner { model.toggleTask(row.id, in: owner) }
            } label: {
                Image(systemName: row.done ? "checkmark.square.fill" : "square")
                    .foregroundStyle(row.done ? Color(red: 0.10, green: 0.50, blue: 0.22) : .secondary)
            }
            .buttonStyle(.plain)
            .frame(width: 14)
        }
    }

    @ViewBuilder private var menu: some View {
        Button("名前を変更") { startRename() }
        switch row.kind {
        case .note:
            Button("タスクを追加") { model.addTask(to: row.id) }
        case .group:
            Button("中にノートを追加") { model.addNote(in: row.id) }
            Button("中身を自動レイアウト") { model.autoLayout(row.id) }
        case .card:
            Button("context.md を開く") { WorkNoteCardActions.open(model.board.block(row.id)?.source) }
        case .task:
            EmptyView()
        }
        if row.kind != .task {
            Button("グループで囲む") {
                if !model.selection.contains(row.id) { model.selection = [row.id] }
                model.groupSelection()
            }
        }
        Divider()
        Button("削除") {
            if row.kind == .task, let owner = row.owner {
                model.removeTask(row.id, from: owner)
            } else {
                model.delete(model.selection.contains(row.id) ? model.selection : [row.id])
            }
        }
    }

    private func select() {
        let id = row.kind == .task ? (row.owner ?? row.id) : row.id
        if NSEvent.modifierFlags.contains(.command) {
            if model.selection.contains(id) { model.selection.remove(id) } else { model.selection.insert(id) }
        } else {
            model.selection = [id]
        }
        model.editingID = nil
        model.reveal(id)
    }

    private func commit() {
        guard isRenaming else { return }
        endRename()
        let text = draft
        if row.kind == .task, let owner = row.owner {
            model.updateBlock(owner) { b in
                if let j = b.tasks.firstIndex(where: { $0.id == row.id }) { b.tasks[j].text = text }
            }
        } else {
            model.updateBlock(row.id) { $0.text = text }
        }
    }
}
