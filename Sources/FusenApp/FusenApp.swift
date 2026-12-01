import AppKit
import SwiftUI

@main
struct FusenApp: App {
    @NSApplicationDelegateAdaptor(AppDelegate.self) private var appDelegate

    var body: some Scene {
        Window("Fusen", id: "main") {
            ContentView(workspace: appDelegate.workspace)
                .frame(minWidth: 600, minHeight: 400)
        }
        .defaultSize(width: 1000, height: 700)
        .commands { BoardCommands(workspace: appDelegate.workspace) }

        MenuBarExtra("Fusen", systemImage: "note.text") {
            MenuContent()
        }

        Settings {
            SettingsView()
        }
    }
}

@MainActor
final class AppDelegate: NSObject, NSApplicationDelegate {
    let workspace = Workspace()

    func applicationDidFinishLaunching(_ notification: Notification) {
        // swift run で起動したときもDockに出て前面に来るように
        NSApp.setActivationPolicy(.regular)
        NSApp.activate(ignoringOtherApps: true)
        workspace.restore()
    }

    /// メインウィンドウを閉じても付箋は残す
    func applicationShouldTerminateAfterLastWindowClosed(_ sender: NSApplication) -> Bool { false }

    /// 未保存のドキュメントがあれば保存するか聞く
    func applicationShouldTerminate(_ sender: NSApplication) -> NSApplication.TerminateReply {
        workspace.confirmTermination() ? .terminateNow : .terminateCancel
    }

    func applicationWillTerminate(_ notification: Notification) {
        workspace.flushAutosaves()
    }

    /// Dock アイコンへのドロップ / 「このアプリで開く」
    func application(_ application: NSApplication, open urls: [URL]) {
        _ = workspace.openDropped(urls)
    }
}

struct MenuContent: View {
    @Environment(\.openWindow) private var openWindow

    var body: some View {
        Button("ボードを開く") {
            openWindow(id: "main")
            NSApp.activate(ignoringOtherApps: true)
        }
        SettingsLink { Text("設定…") }
        Divider()
        Button("Fusen を終了") { NSApp.terminate(nil) }
            .keyboardShortcut("q")
    }
}

struct BoardCommands: Commands {
    let workspace: Workspace
    @Environment(\.openSettings) private var openSettings

    private var model: BoardModel? { workspace.current }
    private var noSelection: Bool { model?.selection.isEmpty ?? true }

    var body: some Commands {
        CommandGroup(after: .appSettings) {
            Button("コマンドラインツールをインストール…") {
                openSettings()
                NSApp.activate(ignoringOtherApps: true)
            }
        }
        CommandGroup(replacing: .newItem) {
            Button("新しいブロック") { model?.addBlockAtCenter() }
                .keyboardShortcut("n")
                .disabled(model == nil)
            Button("新しいグループ") { model?.addGroupAtCenter() }
                .keyboardShortcut("n", modifiers: [.command, .shift])
                .disabled(model == nil)
            Divider()
            Button("新しいドキュメント") { workspace.newDocument() }
                .keyboardShortcut("t")
            Button("開く…") { workspace.showOpenPanel() }
                .keyboardShortcut("o")
        }
        CommandGroup(replacing: .saveItem) {
            Button("タブを閉じる") { workspace.closeCurrent() }
                .keyboardShortcut("w")
                .disabled(model == nil)
            Divider()
            Button("保存") { if let model { workspace.save(model) } }
                .keyboardShortcut("s")
                .disabled(model == nil || model?.autosaves == true)
            Button("別名で保存…") { if let model { workspace.saveAs(model) } }
                .keyboardShortcut("s", modifiers: [.command, .shift])
                .disabled(model == nil || model?.autosaves == true)
            Button("保存した状態に戻す") { model?.revertToSaved() }
                .disabled(model?.isDirty != true || model?.isUntitled == true)
            Divider()
            Button("Finder で表示") {
                if let url = model?.url { NSWorkspace.shared.activateFileViewerSelecting([url]) }
            }
            .disabled(model?.url == nil)
        }
        CommandGroup(after: .toolbar) {
            Button("拡大") { model?.zoomBy(1.25) }
                .keyboardShortcut("=", modifiers: .command)
            Button("縮小") { model?.zoomBy(1 / 1.25) }
                .keyboardShortcut("-", modifiers: .command)
            Button("100%") { model?.resetZoom() }
                .keyboardShortcut("0", modifiers: .command)
            Divider()
            Button(workspace.showOutline ? "アウトラインを隠す" : "アウトラインを表示") { workspace.showOutline.toggle() }
                .keyboardShortcut("s", modifiers: [.command, .option])
            Button("自動レイアウト") { model?.autoLayout(nil) }
                .keyboardShortcut("l", modifiers: [.command, .shift])
                .disabled(model == nil)
            Divider()
            Button("次のタブ") { workspace.selectNext(1) }
                .keyboardShortcut("]", modifiers: [.command, .shift])
            Button("前のタブ") { workspace.selectNext(-1) }
                .keyboardShortcut("[", modifiers: [.command, .shift])
            Divider()
        }
        CommandGroup(after: .pasteboard) {
            Divider()
            Button("削除") { model?.deleteSelection() }
                .keyboardShortcut(.delete, modifiers: .command)
                .disabled((noSelection && model?.selectedEdge == nil) || model?.editingID != nil)
            Button("タスクを追加") {
                if let model, let id = model.selection.first, model.board.block(id)?.isGroup == false {
                    model.addTask(to: id)
                }
            }
            .keyboardShortcut("l")
            .disabled(model?.selection.count != 1)
            Button("グループ化") { model?.groupSelection() }
                .keyboardShortcut("g")
                .disabled(noSelection)
            Button("ピン留めを切り替え") {
                guard let model else { return }
                for id in model.selection { model.togglePin(id) }
            }
            .keyboardShortcut("p", modifiers: [.command, .shift])
            .disabled(noSelection)
        }
    }
}
