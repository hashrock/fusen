import AppKit
import SwiftUI

/// アプリに同梱した CLI `fusen` を PATH 上のディレクトリにシンボリックリンクする。
@MainActor
@Observable
final class CLIInstaller {
    enum Status: Equatable {
        case notInstalled
        case installed
        /// 別の fusen を指すリンク（開発ビルドなど）
        case linkedElsewhere(String)
        /// リンク先が存在しない（アプリを移動した等）
        case broken(String)
        /// リンクではない普通のファイルがある
        case occupied
    }

    private static let directoryKey = "cliLinkDirectory"

    var linkDirectory: URL {
        didSet { UserDefaults.standard.set(linkDirectory.path, forKey: Self.directoryKey); refresh() }
    }
    private(set) var status: Status = .notInstalled
    private(set) var message: String?
    /// ログインシェルの PATH にリンク先ディレクトリが含まれるか（nil = 未確認）
    private(set) var directoryInPath: Bool?

    init() {
        let saved = UserDefaults.standard.string(forKey: Self.directoryKey)
        linkDirectory = saved.map { URL(fileURLWithPath: $0, isDirectory: true) }
            ?? FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent(".local/bin", isDirectory: true)
        refresh()
    }

    var linkURL: URL { linkDirectory.appendingPathComponent("fusen") }

    /// 同梱の CLI。.app なら Contents/Helpers、`swift run` なら実行ファイルと同じディレクトリ。
    var bundledCLI: URL? {
        let fm = FileManager.default
        let bundle = Bundle.main.bundleURL
        if bundle.pathExtension == "app" {
            let helper = bundle.appendingPathComponent("Contents/Helpers/fusen")
            return fm.isExecutableFile(atPath: helper.path) ? helper : nil
        }
        // .app でないとき（swift run）。Contents/MacOS/Fusen と大文字小文字で取り違えないよう .app では見ない
        guard let sibling = Bundle.main.executableURL?.deletingLastPathComponent().appendingPathComponent("fusen"),
              fm.isExecutableFile(atPath: sibling.path) else { return nil }
        return sibling
    }

    func refresh() {
        let fm = FileManager.default
        let path = linkURL.path
        if let dest = try? fm.destinationOfSymbolicLink(atPath: path) {
            let resolved = URL(fileURLWithPath: dest, relativeTo: linkDirectory).standardizedFileURL.path
            if resolved == bundledCLI?.standardizedFileURL.path {
                status = .installed
            } else if !fm.fileExists(atPath: resolved) {
                status = .broken(resolved)
            } else {
                status = .linkedElsewhere(resolved)
            }
        } else if fm.fileExists(atPath: path) {
            status = .occupied
        } else {
            status = .notInstalled
        }
    }

    func install() {
        let fm = FileManager.default
        guard let source = bundledCLI else {
            message = "アプリに同梱された fusen が見つかりません（scripts/bundle.sh でビルドした .app から実行してください）"
            return
        }
        do {
            try fm.createDirectory(at: linkDirectory, withIntermediateDirectories: true)
            if (try? fm.destinationOfSymbolicLink(atPath: linkURL.path)) != nil {
                try fm.removeItem(at: linkURL)
            } else if fm.fileExists(atPath: linkURL.path) {
                message = "\(display(linkURL)) にリンクではないファイルがあります。退けてから再度お試しください"
                return
            }
            try fm.createSymbolicLink(at: linkURL, withDestinationURL: source)
            message = "インストールしました"
        } catch {
            message = "インストールできませんでした: \(error.localizedDescription)"
        }
        refresh()
        checkPath()
    }

    func uninstall() {
        guard (try? FileManager.default.destinationOfSymbolicLink(atPath: linkURL.path)) != nil else { return }
        do {
            try FileManager.default.removeItem(at: linkURL)
            message = "アンインストールしました"
        } catch {
            message = "削除できませんでした: \(error.localizedDescription)"
        }
        refresh()
    }

    func chooseDirectory() {
        let panel = NSOpenPanel()
        panel.canChooseDirectories = true
        panel.canChooseFiles = false
        panel.canCreateDirectories = true
        panel.directoryURL = linkDirectory
        panel.prompt = "選択"
        if panel.runModal() == .OK, let url = panel.url {
            linkDirectory = url
            checkPath()
        }
    }

    /// ログインシェルの PATH を調べる（GUI アプリの環境変数はシェルと違うため）
    func checkPath() {
        let dir = linkDirectory.standardizedFileURL.path
        let shell = ProcessInfo.processInfo.environment["SHELL"] ?? "/bin/zsh"
        directoryInPath = nil
        Task.detached {
            let found = Self.loginShellPath(shell: shell)?.contains { entry in
                URL(fileURLWithPath: (entry as NSString).expandingTildeInPath).standardizedFileURL.path == dir
            }
            await MainActor.run { self.directoryInPath = found }
        }
    }

    nonisolated private static func loginShellPath(shell: String) -> [String]? {
        let p = Process()
        p.executableURL = URL(fileURLWithPath: shell)
        p.arguments = ["-ilc", "printf '%s\\n' \"$PATH\""]
        let out = Pipe()
        p.standardOutput = out
        p.standardError = FileHandle.nullDevice
        p.standardInput = FileHandle.nullDevice
        guard (try? p.run()) != nil else { return nil }
        let deadline = Date().addingTimeInterval(5)
        while p.isRunning && Date() < deadline { usleep(50_000) }
        if p.isRunning { p.terminate(); return nil }
        let text = String(decoding: out.fileHandleForReading.readDataToEndOfFile(), as: UTF8.self)
        // シェルの起動時出力が混ざることがあるので最後の行だけ使う
        guard let last = text.split(separator: "\n").last else { return nil }
        return last.split(separator: ":").map(String.init)
    }

    func display(_ url: URL) -> String {
        (url.path as NSString).abbreviatingWithTildeInPath
    }
}

// MARK: - 設定画面

enum AppSettings {
    /// マウスホイールでのズーム方向を反転する
    static let invertWheelZoom = "invertWheelZoom"
}

struct SettingsView: View {
    var body: some View {
        TabView {
            CanvasSettingsView()
                .tabItem { Label("キャンバス", systemImage: "square.on.square") }
            CLIInstallView()
                .tabItem { Label("コマンドライン", systemImage: "terminal") }
        }
        .frame(width: 560)
    }
}

struct CanvasSettingsView: View {
    @AppStorage(AppSettings.invertWheelZoom) private var invertWheelZoom = false

    var body: some View {
        Form {
            Section {
                Toggle("マウスホイールのズーム方向を反転", isOn: $invertWheelZoom)
            } header: {
                Text("ズーム")
            } footer: {
                Text("トラックパッドはピンチでズーム、2本指スクロールでパンします。")
            }
        }
        .formStyle(.grouped)
    }
}

struct CLIInstallView: View {
    @State private var installer = CLIInstaller()

    var body: some View {
        Form {
            Section {
                LabeledContent("インストール先") {
                    HStack {
                        Text(installer.display(installer.linkURL))
                            .monospaced()
                            .textSelection(.enabled)
                        Button("変更…") { installer.chooseDirectory() }
                    }
                }
                LabeledContent("状態") { statusLabel }
                if let message = installer.message {
                    Text(message).font(.callout).foregroundStyle(.secondary)
                }
                HStack {
                    Spacer()
                    if canUninstall {
                        Button("アンインストール") { installer.uninstall() }
                    }
                    Button(installTitle) { installer.install() }
                        .buttonStyle(.borderedProminent)
                        .disabled(installer.status == .installed || installer.status == .occupied)
                }
            } header: {
                Text("fusen コマンド")
            } footer: {
                Text("ターミナルやエージェントから `fusen` でボードを操作できます。`fusen --skill` でエージェント向けの使い方を出力します。")
            }

            if installer.status == .installed, installer.directoryInPath == false {
                Section("PATH") {
                    Text("\(installer.display(installer.linkDirectory)) がシェルの PATH に含まれていません。~/.zshrc などに追加してください。")
                    CopyableCommand(text: "export PATH=\"\(installer.display(installer.linkDirectory).replacingOccurrences(of: "~", with: "$HOME")):$PATH\"")
                }
            }

            Section("Claude Code から使う") {
                Text("MCP サーバーとして登録:")
                CopyableCommand(text: "claude mcp add fusen -- fusen mcp")
            }
        }
        .formStyle(.grouped)
        .onAppear {
            installer.refresh()
            installer.checkPath()
        }
    }

    private var canUninstall: Bool {
        switch installer.status {
        case .installed, .linkedElsewhere, .broken: return true
        case .notInstalled, .occupied: return false
        }
    }

    private var installTitle: String {
        switch installer.status {
        case .notInstalled, .occupied: return "インストール"
        case .installed: return "インストール済み"
        case .linkedElsewhere, .broken: return "このアプリの fusen に置き換える"
        }
    }

    @ViewBuilder private var statusLabel: some View {
        switch installer.status {
        case .installed:
            Label("インストール済み", systemImage: "checkmark.circle.fill").foregroundStyle(.green)
        case .notInstalled:
            Label("未インストール", systemImage: "circle.dashed").foregroundStyle(.secondary)
        case .linkedElsewhere(let path):
            Label("別の fusen を指しています: \((path as NSString).abbreviatingWithTildeInPath)", systemImage: "arrow.triangle.branch")
                .foregroundStyle(.orange)
        case .broken(let path):
            Label("リンク切れ: \((path as NSString).abbreviatingWithTildeInPath)", systemImage: "exclamationmark.triangle.fill")
                .foregroundStyle(.orange)
        case .occupied:
            Label("リンクではないファイルがあります", systemImage: "exclamationmark.triangle.fill")
                .foregroundStyle(.red)
        }
    }
}

struct CopyableCommand: View {
    let text: String
    @State private var copied = false

    var body: some View {
        HStack {
            Text(text)
                .monospaced()
                .textSelection(.enabled)
                .frame(maxWidth: .infinity, alignment: .leading)
            Button(copied ? "コピーしました" : "コピー") {
                NSPasteboard.general.clearContents()
                NSPasteboard.general.setString(text, forType: .string)
                copied = true
            }
        }
    }
}
