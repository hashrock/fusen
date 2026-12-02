import AppKit
import FusenCore

/// 右クリックメニュー。SwiftUI の contextMenu は、右クリックで選択を変えたとき初回に反応しなかったり
/// メニュー表示中に選択表示が更新されなかったりするので、AppKit の NSMenu で自前で出す。
@MainActor
enum ContextMenus {
    static func forBlock(_ block: Block, model: BoardModel) -> NSMenu {
        let menu = NSMenu()
        let id = block.id

        if block.isGroup {
            menu.add("グループ名を編集") {
                model.selection = [id]
                model.editingID = id
            }
        } else if block.isCard {
            let note = model.cardNote(id)
            if let note {
                menu.add("編集") { model.beginEditing(id) }
                menu.add("タスクを追加") { model.addTask(to: id) }
                addDeadlineItems(menu, id: id, model: model)
                menu.submenu("status") { sub in
                    for s in ["planned", "active", "done", "dropped"] {
                        sub.add(s, checked: note.status.label == s) { model.setCardStatus(s, of: id) }
                    }
                }
                if !note.todos.isEmpty {
                    menu.add("カードを分割…") {
                        if let r = WorkNoteCardActions.askSplit(note) { model.splitCard(id, todos: r.todos, title: r.title) }
                    }
                }
            }
            menu.add("context.md を開く") { WorkNoteCardActions.open(block.source) }
            menu.add("フォルダを開く") { WorkNoteCardActions.open(block.source, contextFirst: false) }
            menu.add(block.pinned ? "デスクトップから外す" : "デスクトップにピン留め") { model.togglePin(id) }
        } else {
            menu.add("編集") { model.beginEditing(id) }
            menu.add("タスクを追加") { model.addTask(to: id) }
            addDeadlineItems(menu, id: id, model: model)
            menu.add(block.pinned ? "デスクトップから外す" : "デスクトップにピン留め") { model.togglePin(id) }
        }
        if block.pinned {
            menu.add("常に最前面に表示", checked: block.alwaysOnTop) {
                model.updateBlock(id) { $0.alwaysOnTop.toggle() }
            }
        }
        menu.submenu("色") { sub in
            for c in BlockColor.allCases {
                sub.add(c.label, checked: block.color == c) { model.updateBlock(id) { $0.color = c } }
            }
        }
        menu.addItem(.separator())

        menu.submenu("リンクを追加") { sub in
            sub.add("GitHub Issue / PR…") { model.linkPrompt = .init(blockID: id, kind: .github) }
            sub.add("フォルダ…") {
                if let path = LinkActions.pickFolder() { model.addLink(to: id, kind: .folder, target: path) }
            }
            sub.add("herdr ターミナル…") { model.linkPrompt = .init(blockID: id, kind: .herdr) }
            sub.add("URL…") { model.linkPrompt = .init(blockID: id, kind: .url) }
        }
        if !block.isGroup {
            menu.addItem(.separator())
            if !block.isCard { menu.add("work-note を作成") { model.createWorkNote(for: id) } }
            if let project = model.board.project(of: id) {
                menu.add("herdr の space を作成（\((project as NSString).lastPathComponent)）") { model.createSpace(for: id) }
                menu.add("プロジェクトのフォルダを変更…") {
                    if let path = LinkActions.pickProject() { model.setProject(path, of: id) }
                }
                menu.add("プロジェクトの紐付けを外す") { model.setProject(nil, of: id) }
            } else {
                menu.add("プロジェクトのフォルダを紐付け…") {
                    if let path = LinkActions.pickProject() { model.setProject(path, of: id) }
                }
            }
        }
        let githubRefs = block.links.filter { $0.kind == .github }.compactMap { GitHubRef($0.target) }
        if !githubRefs.isEmpty {
            menu.add("GitHub の状態を更新") {
                for ref in githubRefs { GitHubStatusStore.shared.ensure(ref, force: true) }
            }
        }
        if !block.links.isEmpty {
            menu.submenu("リンクを開く") { sub in
                for l in block.links { sub.add(l.displayName) { LinkActions.open(l) } }
            }
            menu.submenu("リンクを削除") { sub in
                for l in block.links { sub.add(l.displayName) { model.removeLink(blockID: id, linkID: l.id) } }
            }
        }

        let edges = model.board.edges.filter { $0.from == id || $0.to == id }
        if !edges.isEmpty {
            menu.submenu("接続を解除") { sub in
                for e in edges {
                    sub.add(edgeTitle(e, from: id, board: model.board)) { model.removeEdge(e.id) }
                }
            }
        }
        menu.addItem(.separator())

        // 複数選択中にその一つを右クリックしたら、選択中のものをまとめて扱う
        let targets = model.selection.contains(id) ? model.selection : [id]
        menu.add(targets.count > 1 ? "選択中の \(targets.count) 個をグループ化" : "グループで囲む") {
            model.selection = targets
            model.groupSelection()
        }
        menu.addItem(.separator())
        if block.isGroup {
            menu.add("中身を自動レイアウト") { model.autoLayout(id) }
        }
        if block.isGroup && targets.count == 1 {
            menu.add("グループを解除（中身は残す）") { model.delete([id]) }
            menu.add("グループと中身を削除") { model.deleteGroupWithMembers(id) }
        } else {
            menu.add(targets.count > 1 ? "選択中の \(targets.count) 個を削除" : "削除") { model.delete(targets) }
        }
        return menu
    }

    static func forEdge(_ edge: FusenCore.Edge, model: BoardModel) -> NSMenu {
        let menu = NSMenu()
        let id = edge.id
        menu.add(edge.label?.isEmpty == false ? "ラベルを編集…" : "ラベルを付ける…") { EdgeActions.editLabel(id, model: model) }
        menu.add("向きを反転") { model.reverseEdge(id) }
        menu.addItem(.separator())
        menu.add("矢印を削除") { model.removeEdge(id) }
        return menu
    }

    static func forCanvas(at boardPoint: CGPoint, model: BoardModel) -> NSMenu {
        let menu = NSMenu()
        menu.add("ここにブロックを追加") {
            let id = model.addBlock(centeredAt: boardPoint)
            model.selection = [id]
            model.editingID = id
        }
        menu.add("ここにグループを追加") { model.addGroup(centeredAt: boardPoint) }
        menu.add("work-notes のカードを置く…") {
            if let src = WorkNoteCardActions.pickFolder() {
                if FileManager.default.fileExists(atPath: WorkNotes.taskFile(forFolder: src).path) {
                    model.addCard(source: src, centeredAt: boardPoint)
                } else {
                    NSSound.beep()
                }
            }
        }
        menu.addItem(.separator())
        menu.add("自動レイアウト") { model.autoLayout(nil) }
        menu.add("100% に戻す") { model.resetZoom() }
        return menu
    }

    private static func addDeadlineItems(_ menu: NSMenu, id: String, model: BoardModel) {
        let s = model.deadline(of: id)
        menu.add(s == nil ? "期限を設定…" : "期限を変更…") { model.editDeadline(id, place: .board) }
        if let s, !s.started, !s.finished {
            menu.add("着手する") { model.markStarted(id) }
        }
        if s != nil {
            menu.add("期限を外す") { model.setDeadline(due: nil, start: nil, of: id) }
        }
    }

    private static func edgeTitle(_ e: FusenCore.Edge, from id: String, board: Board) -> String {
        let outgoing = e.from == id
        let otherID = outgoing ? e.to : e.from
        let text = board.block(otherID)?.text ?? otherID
        let short = text.split(separator: "\n").first.map(String.init) ?? otherID
        return (outgoing ? "→ " : "← ") + String(short.prefix(24))
    }
}

@MainActor
enum EdgeActions {
    /// 矢印のラベルを聞いて付ける（空にすると外す）
    static func editLabel(_ id: String, model: BoardModel) {
        guard let edge = model.board.edges.first(where: { $0.id == id }) else { return }
        let alert = NSAlert()
        alert.messageText = "矢印のラベル"
        alert.informativeText = "空にするとラベルを外します。"
        alert.addButton(withTitle: "OK")
        alert.addButton(withTitle: "キャンセル")
        let field = NSTextField(string: edge.label ?? "")
        field.frame = NSRect(x: 0, y: 0, width: 260, height: 24)
        alert.accessoryView = field
        alert.window.initialFirstResponder = field
        guard alert.runModal() == .alertFirstButtonReturn else { return }
        model.setEdgeLabel(field.stringValue, of: id)
    }
}

/// クロージャで動く NSMenuItem 用のターゲット
private final class MenuAction: NSObject {
    let handler: () -> Void
    init(_ handler: @escaping () -> Void) { self.handler = handler }
    @objc func invoke() { handler() }
}

extension NSMenu {
    @discardableResult
    func add(_ title: String, checked: Bool = false, _ handler: @escaping () -> Void) -> NSMenuItem {
        let action = MenuAction(handler)
        let item = NSMenuItem(title: title, action: #selector(MenuAction.invoke), keyEquivalent: "")
        item.target = action
        item.representedObject = action // target は weak なので保持しておく
        item.state = checked ? .on : .off
        addItem(item)
        return item
    }

    func submenu(_ title: String, _ build: (NSMenu) -> Void) {
        let item = NSMenuItem(title: title, action: nil, keyEquivalent: "")
        let sub = NSMenu(title: title)
        build(sub)
        item.submenu = sub
        addItem(item)
    }
}
