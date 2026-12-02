import FusenCore
import SwiftUI

/// フォルダリンク先の `task.json`（work-notes）を読んでメモリに持つ。
/// 作りは GitHubStatusStore と同じで、表示中のビューが `watch` している間はフォルダを
/// DirectoryWatcher で監視する。work-notes CLI は一時ファイルから rename して書くので、
/// フォルダへの書き込み・リネームを合図に読み直す。
@MainActor
@Observable
final class WorkNoteStore {
    static let shared = WorkNoteStore()

    enum Entry: Equatable {
        case loaded(WorkNote, Date)
        /// task.json が無い（ただのフォルダ）
        case missing(Date)
        case failed(String, Date)

        var date: Date {
            switch self {
            case .loaded(_, let d), .missing(let d), .failed(_, let d): return d
            }
        }

        var note: WorkNote? {
            if case .loaded(let n, _) = self { return n }
            return nil
        }
    }

    /// 監視できなかったとき（フォルダがまだ無いなど）に読み直す間隔
    static let maxAge: TimeInterval = 60

    private(set) var entries: [String: Entry] = [:]
    @ObservationIgnored private var inFlight: Set<String> = []
    /// 読んでいる間に変更が来たもの。読み終わったらもう一度読む
    @ObservationIgnored private var dirty: Set<String> = []
    @ObservationIgnored private var watchers: [String: DirectoryWatcher] = [:]
    /// task.json そのもの（その場で上書きされるとフォルダには変化が出ないため）
    @ObservationIgnored private var fileWatchers: [String: FileWatcher] = [:]
    /// 読めなくなった時刻（書きかけの間は前の表示を残す）と、読み直しを予約済みか
    @ObservationIgnored private var failingSince: [String: Date] = [:]
    @ObservationIgnored private var retryScheduled: Set<String> = []
    /// これより長く読めなければ「読めません」と出す
    static let partialWriteGrace: TimeInterval = 5
    @ObservationIgnored private var watchCounts: [String: Int] = [:]

    static func key(_ target: String) -> String {
        URL(fileURLWithPath: (target as NSString).expandingTildeInPath).standardizedFileURL.path
    }

    func entry(for target: String) -> Entry? {
        entries[Self.key(target)]
    }

    func note(for target: String) -> WorkNote? {
        entry(for: target)?.note
    }

    /// 古ければ読み直す
    func ensure(_ target: String, force: Bool = false) {
        let key = Self.key(target)
        if !force, let e = entries[key], Date().timeIntervalSince(e.date) < Self.maxAge { return }
        guard !inFlight.contains(key) else {
            if force { dirty.insert(key) }
            return
        }
        inFlight.insert(key)
        Task.detached {
            let result = Self.read(folder: key)
            await MainActor.run {
                self.inFlight.remove(key)
                // エージェントが書いている途中で読めなかったら、前の表示のまま少し待って読み直す
                let since = self.failingSince[key] ?? Date()
                if case .failed = result, case .loaded? = self.entries[key],
                   Date().timeIntervalSince(since) < Self.partialWriteGrace {
                    self.failingSince[key] = since
                    if !self.retryScheduled.contains(key) {
                        self.retryScheduled.insert(key)
                        DispatchQueue.main.asyncAfter(deadline: .now() + 0.3) {
                            self.retryScheduled.remove(key)
                            self.ensure(key, force: true)
                        }
                    }
                } else {
                    self.failingSince[key] = nil
                    if self.entries[key] != result { self.entries[key] = result }
                }
                // rename で差し替わると監視していたファイルが変わるので、付け直す
                self.attachFileWatcher(key)
                if self.dirty.remove(key) != nil { self.ensure(key, force: true) }
            }
        }
    }

    /// 表示を始めたときに呼ぶ。`unwatch` と対にする。
    func watch(_ target: String) {
        let key = Self.key(target)
        watchCounts[key, default: 0] += 1
        attachWatcher(key)
        ensure(key)
    }

    func unwatch(_ target: String) {
        let key = Self.key(target)
        let n = (watchCounts[key] ?? 1) - 1
        if n <= 0 {
            watchCounts[key] = nil
            watchers[key] = nil
            fileWatchers[key] = nil
        } else {
            watchCounts[key] = n
        }
    }

    /// 監視が付いていなければ付ける（フォルダが後から作られた場合のため、定期的にも呼ぶ）
    func refresh(_ target: String) {
        let key = Self.key(target)
        if watchers[key] == nil { attachWatcher(key) }
        ensure(key, force: watchers[key] == nil)
    }

    private func attachWatcher(_ key: String) {
        guard watchers[key] == nil, watchCounts[key] != nil else { return }
        watchers[key] = DirectoryWatcher(url: URL(fileURLWithPath: key, isDirectory: true)) { [weak self] in
            self?.ensure(key, force: true)
        }
        attachFileWatcher(key)
    }

    /// task.json を直接見張る。今のファイル（inode）が監視中のものと違えば付け直す
    private func attachFileWatcher(_ key: String) {
        guard watchCounts[key] != nil else { return }
        let path = WorkNotes.taskFile(forFolder: key).path
        let inode = (try? FileManager.default.attributesOfItem(atPath: path)[.systemFileNumber]) as? UInt64
        if let w = fileWatchers[key], w.inode == inode { return }
        fileWatchers[key] = inode == nil ? nil : FileWatcher(path: path, inode: inode) { [weak self] in
            self?.ensure(key, force: true)
        }
    }

    nonisolated private static func read(folder: String) -> Entry {
        let url = WorkNotes.taskFile(forFolder: folder)
        guard FileManager.default.fileExists(atPath: url.path) else { return .missing(Date()) }
        do {
            return .loaded(try WorkNote.parse(Data(contentsOf: url)), Date())
        } catch {
            return .failed(error.localizedDescription, Date())
        }
    }
}

// MARK: - 表示

/// ブロック内に出す work-notes の要約（status・next・記録のバッジ）
struct WorkNoteSummaries: View {
    let links: [BlockLink]
    var scale: CGFloat = 1

    var body: some View {
        let folders = links.filter { $0.kind == .folder }
        if !folders.isEmpty {
            VStack(alignment: .leading, spacing: 4 * scale) {
                ForEach(folders) { WorkNoteSummary(link: $0, scale: scale) }
            }
        }
    }
}

struct WorkNoteSummary: View {
    let link: BlockLink
    let scale: CGFloat

    // 監視は同じリンクのチップ（LinkChip）が受け持つ
    var body: some View {
        if let note = WorkNoteStore.shared.note(for: link.target) {
            content(note)
        }
    }

    /// 1 行に収める（ノートの高さは Board.workNoteRowHeight ぶんしか伸ばさない）。
    /// 幅が足りないときは、バッジを短い表記に → status を点だけに、の順で詰める。
    /// next は残った幅にだけ出す。understood はいちばん大事なので先頭に置き、削らない。
    private func content(_ note: WorkNote) -> some View {
        let badges = note.badges.sorted { a, b in (a.what == "understood" ? 0 : 1) < (b.what == "understood" ? 0 : 1) }
        return ViewThatFits(in: .horizontal) {
            row(note, badges, compactBadges: false, compactStatus: false)
            row(note, badges, compactBadges: true, compactStatus: false)
            row(note, badges, compactBadges: true, compactStatus: true)
        }
        .frame(height: 16 * scale)
        .opacity(note.status.isClosed ? 0.45 : 1)
    }

    private func row(_ note: WorkNote, _ badges: [WorkNote.Badge], compactBadges: Bool, compactStatus: Bool) -> some View {
        HStack(spacing: 4 * scale) {
            WorkNoteStatusBadge(status: note.status, scale: scale, compact: compactStatus)
            ForEach(badges, id: \.what) { WorkNoteRecordBadge(badge: $0, scale: scale, compact: compactBadges) }
            // 理想幅 0: next の長さで表示の段階が変わらないようにし、残った幅にだけ出す
            Text(note.next)
                .font(.system(size: 11 * scale))
                .foregroundStyle(Color.black.opacity(0.7))
                .lineLimit(1)
                .truncationMode(.tail)
                .frame(minWidth: 0, idealWidth: 0, maxWidth: .infinity, alignment: .leading)
                .help(note.next.isEmpty ? "" : "next: \(note.next)")
        }
    }
}

struct WorkNoteStatusBadge: View {
    let status: WorkNote.Status
    let scale: CGFloat
    /// 色付きの点だけ
    var compact = false

    private var color: Color {
        switch status {
        case .planned: return Color(red: 0.15, green: 0.38, blue: 0.75)
        case .active: return Color(red: 0.10, green: 0.50, blue: 0.22)
        case .done: return Color(red: 0.51, green: 0.31, blue: 0.87)
        case .dropped, .other: return Color(red: 0.43, green: 0.47, blue: 0.51)
        }
    }

    var body: some View {
        if compact {
            Circle().fill(color).frame(width: 7 * scale, height: 7 * scale).help("status: \(status.label)")
        } else {
            label
        }
    }

    private var label: some View {
        Text(status.label)
            .font(.system(size: 9 * scale, weight: .semibold))
            .padding(.horizontal, 5 * scale)
            .padding(.vertical, 1 * scale)
            .background(Capsule().fill(color.opacity(0.16)))
            .foregroundStyle(color)
            .fixedSize()
    }
}

struct WorkNoteRecordBadge: View {
    let badge: WorkNote.Badge
    let scale: CGFloat
    /// 頭文字（understood は印だけ）
    var compact = false

    private var isUnderstood: Bool { badge.what == "understood" }

    var body: some View {
        HStack(spacing: 2 * scale) {
            if isUnderstood { Image(systemName: "checkmark.seal.fill") }
            if !(compact && isUnderstood) {
                let name = compact ? String(badge.what.prefix(1)).uppercased() : badge.what
                Text(badge.count > 1 ? "\(name)×\(badge.count)" : name)
            }
        }
        .font(.system(size: 9 * scale, weight: isUnderstood ? .bold : .medium))
        .padding(.horizontal, 5 * scale)
        .padding(.vertical, 1 * scale)
        .background(Capsule().fill(isUnderstood ? Color(red: 0.85, green: 0.45, blue: 0.0) : Color.black.opacity(0.07)))
        .foregroundStyle(isUnderstood ? Color.white : Color.black.opacity(0.65))
        .fixedSize()
        .help("\(badge.what)（\(badge.latest.at)）: \(badge.latest.text)")
    }
}

/// 表示している間、フォルダの task.json を監視する（target が nil なら何もしない）
struct WorkNoteWatch: ViewModifier {
    let target: String?

    func body(content: Content) -> some View {
        content.task(id: target) {
            guard let target else { return }
            let store = WorkNoteStore.shared
            store.watch(target)
            while !Task.isCancelled {
                try? await Task.sleep(for: .seconds(WorkNoteStore.maxAge))
                if !Task.isCancelled { store.refresh(target) }
            }
            store.unwatch(target)
        }
    }
}

/// 1 つのファイルの書き込み・置き換え・削除を知らせる
final class FileWatcher {
    let inode: UInt64?
    private let source: DispatchSourceFileSystemObject

    init?(path: String, inode: UInt64?, onChange: @escaping @MainActor () -> Void) {
        let fd = open(path, O_EVTONLY)
        guard fd >= 0 else { return nil }
        self.inode = inode
        source = DispatchSource.makeFileSystemObjectSource(
            fileDescriptor: fd, eventMask: [.write, .extend, .delete, .rename, .attrib], queue: .main
        )
        source.setEventHandler { MainActor.assumeIsolated { onChange() } }
        source.setCancelHandler { close(fd) }
        source.resume()
    }

    deinit { source.cancel() }
}
