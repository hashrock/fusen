import AppKit
import SwiftUI

@main
struct FusenApp: App {
    @NSApplicationDelegateAdaptor(AppDelegate.self) private var appDelegate

    var body: some Scene {
        Window("Fusen", id: "main") {
            ContentView(model: appDelegate.model)
                .frame(minWidth: 600, minHeight: 400)
        }
        .defaultSize(width: 1000, height: 700)
        .commands { BoardCommands(model: appDelegate.model) }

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
    let model = BoardModel()
    private var stickies: StickyManager?

    func applicationDidFinishLaunching(_ notification: Notification) {
        // swift run で起動したときもDockに出て前面に来るように
        NSApp.setActivationPolicy(.regular)
        NSApp.activate(ignoringOtherApps: true)
        stickies = StickyManager(model: model)
    }

    /// メインウィンドウを閉じても付箋は残す
    func applicationShouldTerminateAfterLastWindowClosed(_ sender: NSApplication) -> Bool { false }

    func applicationWillTerminate(_ notification: Notification) {
        model.saveNow()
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
    let model: BoardModel
    @Environment(\.openSettings) private var openSettings

    var body: some Commands {
        CommandGroup(after: .appSettings) {
            Button("コマンドラインツールをインストール…") {
                openSettings()
                NSApp.activate(ignoringOtherApps: true)
            }
        }
        CommandGroup(replacing: .newItem) {
            Button("新しいブロック") { model.addBlockAtCenter() }
                .keyboardShortcut("n")
        }
        CommandGroup(after: .toolbar) {
            Button("拡大") { model.zoomBy(1.25) }
                .keyboardShortcut("=", modifiers: .command)
            Button("縮小") { model.zoomBy(1 / 1.25) }
                .keyboardShortcut("-", modifiers: .command)
            Button("100%") { model.resetZoom() }
                .keyboardShortcut("0", modifiers: .command)
            Divider()
        }
        CommandGroup(after: .pasteboard) {
            Divider()
            Button("ブロックを削除") { model.deleteSelection() }
                .keyboardShortcut(.delete, modifiers: .command)
                .disabled(model.selection.isEmpty || model.editingID != nil)
            Button("ピン留めを切り替え") {
                for id in model.selection { model.togglePin(id) }
            }
            .keyboardShortcut("p", modifiers: [.command, .shift])
            .disabled(model.selection.isEmpty)
        }
    }
}
