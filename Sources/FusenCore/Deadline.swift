import Foundation

/// ノートの期限（開始日〜完了予定日）。日付は "yyyy-MM-dd"（ローカル時刻の日付）で持つ。
public enum Deadline {
    static var calendar: Calendar {
        var c = Calendar(identifier: .gregorian)
        c.timeZone = .current
        return c
    }

    public static func string(_ date: Date) -> String {
        let c = calendar.dateComponents([.year, .month, .day], from: date)
        return String(format: "%04d-%02d-%02d", c.year ?? 0, c.month ?? 0, c.day ?? 0)
    }

    public static func date(_ s: String) -> Date? {
        let parts = s.split(separator: "-").compactMap { Int($0) }
        guard parts.count == 3 else { return nil }
        return calendar.date(from: DateComponents(year: parts[0], month: parts[1], day: parts[2]))
    }

    /// 入力を "yyyy-MM-dd" にする。受け付けるもの: 2026-12-20 / 2026/12/20 / 12/20 / 12-20 / +7（7 日後）/ today / 今日 / tomorrow / 明日。
    /// 年を省いたら、今日から見て半年以上前になるなら来年とみなす。
    public static func parse(_ input: String, today: Date = Date()) -> String? {
        let s = input.trimmingCharacters(in: .whitespaces).lowercased()
        let cal = calendar
        let base = cal.startOfDay(for: today)
        switch s {
        case "today", "今日": return string(base)
        case "tomorrow", "明日": return cal.date(byAdding: .day, value: 1, to: base).map(string)
        default: break
        }
        if s.hasPrefix("+"), let n = Int(s.dropFirst()) {
            return cal.date(byAdding: .day, value: n, to: base).map(string)
        }
        let nums = s.split(whereSeparator: { $0 == "-" || $0 == "/" || $0 == "." }).map { Int($0) }
        guard nums.allSatisfy({ $0 != nil }) else { return nil }
        let n = nums.compactMap { $0 }
        var comps: DateComponents
        switch n.count {
        case 3: comps = DateComponents(year: n[0], month: n[1], day: n[2])
        case 2: comps = DateComponents(year: cal.component(.year, from: base), month: n[0], day: n[1])
        default: return nil
        }
        guard let m = comps.month, (1...12).contains(m), let d = comps.day, (1...31).contains(d),
              var date = cal.date(from: comps),
              cal.component(.day, from: date) == d else { return nil }
        if n.count == 2, let halfYearAgo = cal.date(byAdding: .month, value: -6, to: base), date < halfYearAgo {
            date = cal.date(byAdding: .year, value: 1, to: date) ?? date
        }
        return string(date)
    }

    /// 日付どうしの日数差（b - a）
    static func days(from a: Date, to b: Date) -> Int {
        let cal = calendar
        return cal.dateComponents([.day], from: cal.startOfDay(for: a), to: cal.startOfDay(for: b)).day ?? 0
    }
}

/// 表示用に計算した期限の状態
public struct DeadlineStatus: Equatable, Sendable {
    public var start: Date
    public var due: Date
    /// 経過率（0〜1）
    public var progress: Double
    /// 期限までの日数（今日が期限なら 0、過ぎたら負）
    public var daysLeft: Int
    /// タスクがすべて終わっている
    public var finished: Bool
    /// 着手済み（着手を記録したか、タスクを 1 つでも済みにした）
    public var started: Bool
    /// 着手予定日までの日数（今日なら 0、過ぎたら負）
    public var daysToStart: Int

    /// 表示の段階
    public enum Phase: Equatable, Sendable {
        case finished
        case overdue
        /// 着手予定日より前（あと何日）
        case waiting(Int)
        /// 着手予定日を過ぎて未着手（今日が予定日なら 0）
        case notStarted(late: Int)
        case running
    }

    public var phase: Phase {
        if finished { return .finished }
        if isOverdue { return .overdue }
        if !started { return daysToStart > 0 ? .waiting(daysToStart) : .notStarted(late: -daysToStart) }
        return .running
    }

    public var isOverdue: Bool { daysLeft < 0 }
    /// 残りが 2 割を切った（または明日まで）
    public var isNear: Bool { !isOverdue && (progress >= 0.8 || daysLeft <= 1) }

    /// 「あと 20 日」「今日まで」「3 日超過」「完了」「2 日後」「今日着手」「未着手 · 3 日遅れ」
    public var remainingLabel: String {
        switch phase {
        case .finished: return "完了"
        case .overdue: return "\(-daysLeft) 日超過"
        case .waiting(let n): return "\(n) 日後"
        case .notStarted(let late): return late == 0 ? "今日着手" : "未着手 · \(late) 日遅れ"
        case .running: return daysLeft > 0 ? "あと \(daysLeft) 日" : "今日まで"
        }
    }
}

extension DeadlineStatus {
    /// 期限があれば今日時点の状態。開始日がなければ期限の日を開始日とみなす
    static func make(start: String?, due: String?, started: Bool, finished: Bool, today: Date) -> DeadlineStatus? {
        guard let dueDate = due.flatMap(Deadline.date) else { return nil }
        let startDate = start.flatMap(Deadline.date).map { min($0, dueDate) } ?? dueDate
        let total = Deadline.days(from: startDate, to: dueDate)
        let elapsed = Deadline.days(from: startDate, to: today)
        let left = Deadline.days(from: today, to: dueDate)
        let progress = total > 0 ? Double(elapsed) / Double(total) : (left <= 0 ? 1 : 0)
        return DeadlineStatus(start: startDate, due: dueDate, progress: min(1, max(0, progress)),
                              daysLeft: left, finished: finished, started: started,
                              daysToStart: Deadline.days(from: today, to: startDate))
    }
}

extension Deadline {
    /// 期限を付けるときの着手予定日: 省いたら今日、期限より後なら期限の日。期限を外すなら nil
    static func start(_ start: String?, due: String?, today: Date) -> String? {
        guard let due else { return nil }
        return min(start ?? string(today), due)
    }
}

extension Block {
    public func deadline(today: Date = Date()) -> DeadlineStatus? {
        .make(start: start, due: due, started: started != nil || tasks.contains(where: \.done),
              finished: !tasks.isEmpty && tasks.allSatisfy(\.done), today: today)
    }
}

extension WorkNote {
    /// 着手は status（planned 以外）か、やることを 1 つ済みにしたこと。終わった件か、やることを全部済みにしたら完了
    public func deadline(today: Date = Date()) -> DeadlineStatus? {
        .make(start: start, due: due, started: status != .planned || todos.contains(where: \.done),
              finished: status.isClosed || (!todos.isEmpty && todos.allSatisfy(\.done)), today: today)
    }
}

extension Board {
    /// 期限の行の高さ。期限を付け外ししたときノートの高さを増減する
    public static let deadlineRowHeight = 30.0

    /// 着手を記録する（nil で取り消す）
    @discardableResult
    public mutating func setStarted(_ date: String?, of blockID: String) -> Bool {
        guard let i = index(of: blockID), blocks[i].kind == .note, blocks[i].started != date else { return false }
        blocks[i].started = date
        return true
    }

    /// ノートの期限を設定する（due が nil なら外す）。開始日を省いたら今日にする。変わったら true
    @discardableResult
    public mutating func setDeadline(due: String?, start: String?, of blockID: String, today: Date = Date()) -> Bool {
        guard let i = index(of: blockID), blocks[i].kind == .note else { return false }
        let newStart = Deadline.start(start, due: due, today: today)
        guard blocks[i].due != due || blocks[i].start != newStart else { return false }
        let had = blocks[i].due != nil
        blocks[i].due = due
        blocks[i].start = newStart
        if due == nil { blocks[i].started = nil }
        if !had && due != nil { blocks[i].height += Self.deadlineRowHeight }
        if had && due == nil { blocks[i].height = max(60, blocks[i].height - Self.deadlineRowHeight) }
        return true
    }
}
