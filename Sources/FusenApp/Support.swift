import AppKit
import FusenCore
import SwiftUI

extension BlockColor {
    var nsColor: NSColor {
        switch self {
        case .yellow: return NSColor(srgbRed: 1.00, green: 0.93, blue: 0.58, alpha: 1)
        case .pink: return NSColor(srgbRed: 1.00, green: 0.80, blue: 0.85, alpha: 1)
        case .blue: return NSColor(srgbRed: 0.76, green: 0.88, blue: 1.00, alpha: 1)
        case .green: return NSColor(srgbRed: 0.78, green: 0.94, blue: 0.78, alpha: 1)
        case .purple: return NSColor(srgbRed: 0.88, green: 0.82, blue: 1.00, alpha: 1)
        case .gray: return NSColor(srgbRed: 0.90, green: 0.90, blue: 0.90, alpha: 1)
        }
    }

    var fill: Color { Color(nsColor: nsColor) }

    /// グループの枠線など、少し濃い色
    var strokeColor: Color { Color(nsColor: nsColor.blended(withFraction: 0.45, of: .black) ?? nsColor) }

    var label: String {
        switch self {
        case .yellow: return "黄"
        case .pink: return "ピンク"
        case .blue: return "青"
        case .green: return "緑"
        case .purple: return "紫"
        case .gray: return "グレー"
        }
    }
}

extension BlockLink.Kind {
    var symbol: String {
        switch self {
        case .github: return "chevron.left.forwardslash.chevron.right"
        case .folder: return "folder"
        case .herdr: return "terminal"
        case .url: return "link"
        case .project: return "shippingbox"
        }
    }
}

extension Rect {
    init(_ r: CGRect) {
        self.init(x: r.origin.x, y: r.origin.y, width: r.size.width, height: r.size.height)
    }

    var cgRect: CGRect { CGRect(x: x, y: y, width: width, height: height) }
}

@MainActor
enum LinkActions {
    static func open(_ link: BlockLink) {
        switch link.kind {
        case .github:
            if let url = GitHubRef(link.target)?.url ?? URL(string: link.target) {
                NSWorkspace.shared.open(url)
            }
        case .url:
            if let url = URL(string: link.target) { NSWorkspace.shared.open(url) }
        case .folder, .project:
            let path = (link.target as NSString).expandingTildeInPath
            NSWorkspace.shared.open(URL(fileURLWithPath: path, isDirectory: true))
        case .herdr:
            // herdr のウィンドウでそのターミナルを出す。herdr がなければ attach コマンドをコピーする
            if !Herdr.focus(terminal: link.target) {
                NSPasteboard.general.clearContents()
                NSPasteboard.general.setString("hc attach \(link.target)", forType: .string)
            }
        }
    }

    /// プロジェクト（リポジトリなど）のフォルダを選ぶ
    static func pickProject() -> String? {
        let panel = NSOpenPanel()
        panel.canChooseDirectories = true
        panel.canChooseFiles = false
        panel.allowsMultipleSelection = false
        panel.prompt = "紐付け"
        panel.message = "このノートで作業するプロジェクトのフォルダ（リポジトリなど）"
        let code = FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent("code")
        if FileManager.default.fileExists(atPath: code.path) { panel.directoryURL = code }
        guard panel.runModal() == .OK, let url = panel.url else { return nil }
        return url.path
    }

    static func pickFolder() -> String? {
        let panel = NSOpenPanel()
        panel.canChooseDirectories = true
        panel.canChooseFiles = false
        panel.allowsMultipleSelection = false
        panel.prompt = "紐付け"
        let workNotes = WorkNotes.rootDirectory()
        if FileManager.default.fileExists(atPath: workNotes.path) {
            panel.directoryURL = workNotes
        }
        guard panel.runModal() == .OK, let url = panel.url else { return nil }
        return (url.path as NSString).abbreviatingWithTildeInPath
    }
}

/// macOS 27 SDK の `@State` は Xcode にしか入っていないマクロに解決され、Command Line Tools ではビルドできない。
/// 同じ実体のプロパティラッパーを別名で使う。
typealias ViewState<Value> = SwiftUI.State<Value>
