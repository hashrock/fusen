import AppKit
import FusenCore
import SwiftUI

/// GitHub Issue / PR の状態
struct GitHubItemStatus: Equatable {
    enum State: Equatable {
        case open, draft, merged, closed
        /// Issue: 完了でクローズ
        case completed
        /// Issue: 対応しないでクローズ
        case notPlanned
    }

    var isPull: Bool
    var state: State
    var title: String

    var label: String {
        switch state {
        case .open: return "Open"
        case .draft: return "Draft"
        case .merged: return "Merged"
        case .closed: return "Closed"
        case .completed: return "Closed (completed)"
        case .notPlanned: return "Closed (not planned)"
        }
    }

    var symbol: String {
        if isPull {
            switch state {
            case .merged: return "arrow.triangle.merge"
            case .closed: return "xmark.circle"
            default: return "arrow.triangle.pull"
            }
        }
        switch state {
        case .completed, .closed, .merged: return "checkmark.circle"
        case .notPlanned: return "slash.circle"
        default: return "smallcircle.filled.circle"
        }
    }

    /// GitHub の配色に合わせる
    var color: Color {
        switch state {
        case .open: return Color(red: 0.10, green: 0.50, blue: 0.22)
        case .draft, .notPlanned: return Color(red: 0.43, green: 0.47, blue: 0.51)
        case .merged, .completed: return Color(red: 0.51, green: 0.31, blue: 0.87)
        case .closed: return isPull ? Color(red: 0.81, green: 0.13, blue: 0.18) : Color(red: 0.51, green: 0.31, blue: 0.87)
        }
    }
}

/// `gh api` で Issue / PR の状態を取ってきてメモリに持つ。表示中のチップが定期的に `ensure` を呼ぶ。
@MainActor
@Observable
final class GitHubStatusStore {
    static let shared = GitHubStatusStore()

    enum Entry: Equatable {
        case loaded(GitHubItemStatus, Date)
        case failed(String, Date)

        var date: Date {
            switch self {
            case .loaded(_, let d), .failed(_, let d): return d
            }
        }
    }

    /// 取得結果をこの秒数だけ使い回す
    static let maxAge: TimeInterval = 300

    private(set) var entries: [String: Entry] = [:]
    @ObservationIgnored private var inFlight: Set<String> = []

    static func key(_ ref: GitHubRef) -> String {
        "\(ref.owner)/\(ref.repo)#\(ref.number)".lowercased()
    }

    func entry(for ref: GitHubRef) -> Entry? {
        entries[Self.key(ref)]
    }

    /// 古ければ取り直す
    func ensure(_ ref: GitHubRef, force: Bool = false) {
        let key = Self.key(ref)
        if !force, let e = entries[key], Date().timeIntervalSince(e.date) < Self.maxAge { return }
        guard !inFlight.contains(key) else { return }
        inFlight.insert(key)
        Task.detached {
            let result = Self.fetch(ref)
            await MainActor.run {
                self.inFlight.remove(key)
                switch result {
                case .success(let s): self.entries[key] = .loaded(s, Date())
                case .failure(let e): self.entries[key] = .failed(e.message, Date())
                }
            }
        }
    }

    // MARK: gh 呼び出し

    nonisolated private static func fetch(_ ref: GitHubRef) -> Result<GitHubItemStatus, ToolError> {
        guard let gh = ghPath else {
            return .failure(ToolError("gh コマンドが見つかりません（brew install gh）"))
        }
        let p = Process()
        p.executableURL = URL(fileURLWithPath: gh)
        // issues エンドポイントは PR も返す（pull_request.merged_at と draft つき）
        p.arguments = ["api", "repos/\(ref.owner)/\(ref.repo)/issues/\(ref.number)"]
        let out = Pipe(), err = Pipe()
        p.standardOutput = out
        p.standardError = err
        p.standardInput = FileHandle.nullDevice
        do { try p.run() } catch { return .failure(ToolError("gh を実行できません: \(error.localizedDescription)")) }
        let data = out.fileHandleForReading.readDataToEndOfFile()
        let errData = err.fileHandleForReading.readDataToEndOfFile()
        p.waitUntilExit()
        guard p.terminationStatus == 0 else {
            let msg = String(decoding: errData, as: UTF8.self).trimmingCharacters(in: .whitespacesAndNewlines)
            return .failure(ToolError(msg.isEmpty ? "gh api が失敗しました" : msg))
        }
        guard let json = try? JSONSerialization.jsonObject(with: data) as? [String: Any] else {
            return .failure(ToolError("gh api の応答を読めませんでした"))
        }
        return .success(parse(json))
    }

    nonisolated static func parse(_ json: [String: Any]) -> GitHubItemStatus {
        let pr = json["pull_request"] as? [String: Any]
        let isPull = pr != nil
        let open = (json["state"] as? String) == "open"
        let state: GitHubItemStatus.State
        if isPull {
            if open {
                state = (json["draft"] as? Bool) == true ? .draft : .open
            } else {
                state = pr?["merged_at"] is String ? .merged : .closed
            }
        } else if open {
            state = .open
        } else {
            state = (json["state_reason"] as? String) == "not_planned" ? .notPlanned : .completed
        }
        return GitHubItemStatus(isPull: isPull, state: state, title: json["title"] as? String ?? "")
    }

    /// GUI アプリは PATH が最小限なので、よくある場所とログインシェルから gh を探す
    nonisolated static let ghPath: String? = {
        let fm = FileManager.default
        for c in ["/opt/homebrew/bin/gh", "/usr/local/bin/gh", "/usr/bin/gh"] where fm.isExecutableFile(atPath: c) {
            return c
        }
        let p = Process()
        p.executableURL = URL(fileURLWithPath: ProcessInfo.processInfo.environment["SHELL"] ?? "/bin/zsh")
        p.arguments = ["-lc", "command -v gh"]
        let out = Pipe()
        p.standardOutput = out
        p.standardError = FileHandle.nullDevice
        guard (try? p.run()) != nil else { return nil }
        let path = String(decoding: out.fileHandleForReading.readDataToEndOfFile(), as: UTF8.self)
            .trimmingCharacters(in: .whitespacesAndNewlines)
        p.waitUntilExit()
        return fm.isExecutableFile(atPath: path) ? path : nil
    }()
}
