import AppKit
import FusenCore
import SwiftUI

struct ContentView: View {
    @Bindable var workspace: Workspace
    @ViewState private var dropTargeted = false
    @Environment(\.openWindow) private var openWindow

    var body: some View {
        VStack(spacing: 0) {
            TabBar(workspace: workspace)
            Divider()
            if let model = workspace.current {
                HStack(spacing: 0) {
                    if workspace.showOutline {
                        OutlineSidebar(model: model)
                            .frame(width: 240)
                        Divider()
                    }
                    DocumentView(model: model)
                }
                .id(model.id)
            } else {
                EmptyState(workspace: workspace)
            }
        }
        .navigationTitle(workspace.current.map { $0.isDirty ? "\($0.board.name) — 編集済み" : $0.board.name } ?? "Fusen")
        .onAppear { workspace.openMainWindow = { openWindow(id: "main") } }
        .toolbar {
            ToolbarItem(placement: .navigation) {
                Button { workspace.showOutline.toggle() } label: {
                    Label("アウトライン", systemImage: "sidebar.left")
                }
                .help("アウトラインを表示/隠す（⌥⌘S）")
            }
            ToolbarItemGroup {
                Button { workspace.current?.autoLayout(nil) } label: {
                    Label("自動レイアウト", systemImage: "square.grid.3x1.below.line.grid.1x2")
                }
                .help("自動レイアウト（⇧⌘L）")
                .disabled(workspace.current == nil)
                Button { workspace.current?.addBlockAtCenter() } label: {
                    Label("ブロック追加", systemImage: "plus.square")
                }
                .help("ブロック追加（⌘N）")
                .disabled(workspace.current == nil)
                Button { workspace.current?.addGroupAtCenter() } label: {
                    Label("グループ追加", systemImage: "rectangle.dashed")
                }
                .help("グループ追加（⇧⌘N）。選択中のものを囲むなら ⌘G")
                .disabled(workspace.current == nil)
            }
        }
        // Finder から JSON をドロップして開く
        .dropDestination(for: URL.self) { urls, _ in
            workspace.openDropped(urls)
        } isTargeted: { dropTargeted = $0 }
        .overlay {
            if dropTargeted {
                RoundedRectangle(cornerRadius: 8)
                    .strokeBorder(Color.accentColor, lineWidth: 3)
                    .background(Color.accentColor.opacity(0.06))
                    .overlay(Text("ドロップして開く").font(.title3.weight(.medium)).foregroundStyle(Color.accentColor))
                    .padding(4)
                    .allowsHitTesting(false)
            }
        }
        .alert("開けませんでした", isPresented: Binding(
            get: { workspace.errorMessage != nil },
            set: { if !$0 { workspace.errorMessage = nil } }
        )) {
            Button("OK") {}
        } message: {
            Text(workspace.errorMessage ?? "")
        }
        .sheet(item: $workspace.renaming) { model in
            RenameSheet(name: model.board.name) { name in
                model.rename(name)
                workspace.persist()
            }
        }
    }
}

/// 1つのドキュメントのキャンバスと、ドキュメントごとのダイアログ
struct DocumentView: View {
    @Bindable var model: BoardModel
    @ViewState private var linkInput = ""

    var body: some View {
        BoardCanvas(model: model)
            .alert(
                "「\(model.board.name)」が外部で変更されました",
                isPresented: $model.externalChangePending
            ) {
                Button("読み直す（自分の変更を捨てる）", role: .destructive) { model.revertToSaved() }
                Button("自分の変更を残す", role: .cancel) {}
            } message: {
                Text("保存していない変更があります。残すと、次に保存したときにファイルを上書きします。")
            }
            .alert(
                promptTitle,
                isPresented: Binding(
                    get: { model.linkPrompt != nil },
                    set: { if !$0 { model.linkPrompt = nil } }
                )
            ) {
                TextField(promptPlaceholder, text: $linkInput)
                Button("追加") {
                    if let p = model.linkPrompt {
                        model.addLink(to: p.blockID, kind: p.kind, target: linkInput)
                    }
                    linkInput = ""
                }
                Button("キャンセル", role: .cancel) { linkInput = "" }
            }
    }

    private var promptTitle: String {
        switch model.linkPrompt?.kind {
        case .github: return "GitHub Issue / PR を紐付け"
        case .herdr: return "herdr のターミナルを紐付け"
        default: return "URL を紐付け"
        }
    }

    private var promptPlaceholder: String {
        switch model.linkPrompt?.kind {
        case .github: return "owner/repo#123 または URL"
        case .herdr: return "ターミナル名 / ID"
        default: return "https://…"
        }
    }
}

// MARK: - タブ

struct TabBar: View {
    @Bindable var workspace: Workspace

    var body: some View {
        HStack(spacing: 0) {
            ScrollView(.horizontal, showsIndicators: false) {
                HStack(spacing: 1) {
                    ForEach(workspace.documents) { doc in
                        TabItem(workspace: workspace, model: doc, isCurrent: doc.id == workspace.current?.id)
                    }
                }
            }
            Button { workspace.newDocument() } label: {
                Image(systemName: "plus").frame(width: 28, height: 28)
            }
            .buttonStyle(.plain)
            .help("新しいドキュメント（⌘T）")
            .padding(.horizontal, 4)
        }
        .frame(height: 30)
        .background(Color(nsColor: .windowBackgroundColor))
    }
}

struct TabItem: View {
    let workspace: Workspace
    let model: BoardModel
    let isCurrent: Bool
    @ViewState private var hovering = false

    var body: some View {
        HStack(spacing: 4) {
            Button { workspace.close(model.id) } label: {
                Image(systemName: "xmark")
                    .font(.system(size: 9, weight: .semibold))
                    .frame(width: 16, height: 16)
                    .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .opacity(hovering || isCurrent ? 1 : 0)
            .help("タブを閉じる（⌘W）")

            Text(model.board.name)
                .font(.system(size: 12, weight: isCurrent ? .semibold : .regular))
                .lineLimit(1)
                .truncationMode(.middle)
            if model.isDirty {
                Circle().fill(Color.secondary).frame(width: 6, height: 6)
                    .help("保存していない変更があります（⌘S で保存）")
            }
        }
        .padding(.leading, 6)
        .padding(.trailing, 12)
        .frame(minWidth: 100, maxWidth: 220, maxHeight: .infinity, alignment: .leading)
        .background(isCurrent ? Color(nsColor: .textBackgroundColor) : Color.primary.opacity(hovering ? 0.06 : 0.0))
        .overlay(alignment: .bottom) {
            if isCurrent { Rectangle().fill(Color.accentColor).frame(height: 2) }
        }
        .contentShape(Rectangle())
        .onTapGesture { workspace.currentID = model.id }
        .onHover { hovering = $0 }
        .help(model.url?.path ?? "未保存（⌘S で保存）")
        .contextMenu {
            Button("名前を変更…") { workspace.renaming = model }
            if !model.autosaves {
                Button("保存") { workspace.save(model) }
                Button("別名で保存…") { workspace.saveAs(model) }
            }
            if let url = model.url {
                Button("Finder で表示") { NSWorkspace.shared.activateFileViewerSelecting([url]) }
                Button("パスをコピー") {
                    NSPasteboard.general.clearContents()
                    NSPasteboard.general.setString(url.path, forType: .string)
                }
            }
            Divider()
            Button("閉じる") { workspace.close(model.id) }
        }
    }
}

struct RenameSheet: View {
    @ViewState var name: String
    let onCommit: (String) -> Void
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            Text("名前を変更").font(.headline)
            TextField("名前", text: $name)
                .frame(width: 280)
                .onSubmit(commit)
            HStack {
                Spacer()
                Button("キャンセル", role: .cancel) { dismiss() }
                    .keyboardShortcut(.cancelAction)
                Button("変更", action: commit)
                    .keyboardShortcut(.defaultAction)
            }
        }
        .padding(20)
    }

    private func commit() {
        onCommit(name)
        dismiss()
    }
}

struct EmptyState: View {
    let workspace: Workspace

    var body: some View {
        VStack(spacing: 12) {
            Image(systemName: "rectangle.on.rectangle.angled")
                .font(.system(size: 40))
                .foregroundStyle(.tertiary)
            Text("開いているドキュメントはありません").foregroundStyle(.secondary)
            HStack {
                Button("新しいドキュメント") { workspace.newDocument() }
                Button("開く…") { workspace.showOpenPanel() }
            }
            Text("JSON ファイルをドロップしても開けます").font(.caption).foregroundStyle(.tertiary)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }
}
