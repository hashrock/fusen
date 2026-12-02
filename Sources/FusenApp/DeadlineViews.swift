import FusenCore
import SwiftUI

/// 期限のカレンダーをどこで開いているか（ボードと付箋に同じノートが出ているので区別する）
enum DeadlinePlace: Equatable {
    case board, sticky
}

struct DeadlinePopover: Equatable {
    let blockID: String
    let place: DeadlinePlace
}

/// ノートの下に出す期限の行: 「11/25 → 12/20  あと 20 日」と経過率のバー。クリックでカレンダー
struct DeadlineFooter: View {
    let model: BoardModel
    let block: Block
    var scale: CGFloat = 1
    let place: DeadlinePlace

    var body: some View {
        // 日付が変わったら表示を進める
        TimelineView(.periodic(from: .now, by: 600)) { ctx in
            if let s = model.deadline(of: block.id, today: ctx.date) {
                content(s)
                    .onTapGesture { model.deadlinePopover = DeadlinePopover(blockID: block.id, place: place) }
                    .help(helpText(s))
            }
        }
        .popover(isPresented: presented, arrowEdge: .bottom) {
            DeadlineEditor(model: model, blockID: block.id)
        }
    }

    private var presented: Binding<Bool> {
        Binding(
            get: { model.deadlinePopover == DeadlinePopover(blockID: block.id, place: place) },
            set: { if !$0, model.deadlinePopover?.blockID == block.id { model.deadlinePopover = nil } }
        )
    }

    private func helpText(_ s: DeadlineStatus) -> String {
        var lines = ["クリックで期限を変更", "着手予定 \(Self.format(s.start)) ・ 完了予定 \(Self.format(s.due))"]
        if let st = block.started.flatMap(Deadline.date) {
            lines.append("着手 \(Self.format(st)) ・ 経過 \(Int((s.progress * 100).rounded()))%")
        } else if s.started {
            lines.append("\(block.isCard ? "着手済み" : "タスクを済みにしたので着手扱い") ・ 経過 \(Int((s.progress * 100).rounded()))%")
        }
        return lines.joined(separator: "\n")
    }

    private static let orange = Color(red: 0.70, green: 0.23, blue: 0.04)

    private func content(_ s: DeadlineStatus) -> some View {
        let accent = Self.color(s)
        return VStack(alignment: .leading, spacing: 4 * scale) {
            DashedLine()
                .stroke(Color.black.opacity(0.25), style: StrokeStyle(lineWidth: 1, dash: [3 * scale, 3 * scale]))
                .frame(height: 1)
            HStack(spacing: 4 * scale) {
                switch s.phase {
                case .waiting(let n):
                    Text("\(Self.format(s.start)) 着手予定 · \(n) 日後")
                        .foregroundStyle(Color.black.opacity(0.45))
                    Spacer(minLength: 0)
                    startButton(prominent: false)
                case .notStarted(let late):
                    Text(late == 0 ? "今日着手予定 · \(Self.format(s.due)) まで" : "未着手 · \(late) 日遅れ")
                        .fontWeight(late == 0 ? .regular : .bold)
                        .foregroundStyle(late == 0 ? Color.black.opacity(0.6) : Self.orange)
                    Spacer(minLength: 0)
                    startButton(prominent: late > 0)
                default:
                    Text("\(Self.format(s.start)) → \(Self.format(s.due))")
                        .foregroundStyle(Color.black.opacity(0.6))
                    Spacer(minLength: 0)
                    Text(s.remainingLabel)
                        .fontWeight(.bold)
                        .foregroundStyle(s.finished || !(s.isNear || s.isOverdue) ? Color.black.opacity(0.6) : accent)
                }
            }
            .font(.system(size: 11 * scale))
            .lineLimit(1)
            GeometryReader { geo in
                ZStack(alignment: .leading) {
                    Capsule().fill(Color.black.opacity(0.12))
                    Capsule().fill(s.started || s.isOverdue || s.finished ? accent : Self.orange.opacity(0.35))
                        .frame(width: geo.size.width * (s.isOverdue ? 1 : s.progress))
                }
            }
            .frame(height: 4 * scale)
        }
        .padding(.top, 2 * scale)
        .opacity(s.finished ? 0.55 : 1)
        .contentShape(Rectangle())
    }

    /// 着手前だけ出す。遅れているときは塗りつぶして目立たせる
    private func startButton(prominent: Bool) -> some View {
        Button { model.markStarted(block.id) } label: {
            Text("着手する")
                .font(.system(size: 11 * scale, weight: prominent ? .semibold : .regular))
                .padding(.horizontal, 7 * scale)
                .padding(.vertical, 1 * scale)
                .foregroundStyle(prominent ? Color.white : Color.black.opacity(0.75))
                .background(Capsule().fill(prominent ? Self.orange : Color.white.opacity(0.5)))
                .overlay(Capsule().strokeBorder(prominent ? Self.orange : Color.black.opacity(0.3), lineWidth: 1))
                .contentShape(Capsule())
        }
        .buttonStyle(.plain)
        .help("今日を着手日として記録する（タスクを 1 つ済みにしても着手扱い）")
    }

    static func color(_ s: DeadlineStatus) -> Color {
        if s.finished { return Color.black.opacity(0.3) }
        if s.isOverdue { return Color(red: 0.73, green: 0.11, blue: 0.11) }
        if s.isNear { return Color(red: 0.76, green: 0.25, blue: 0.05) }
        return Color.black.opacity(0.45)
    }

    /// 今年なら 12/20、ほかの年なら 2027/1/5
    static func format(_ date: Date) -> String {
        let cal = Calendar.current
        let c = cal.dateComponents([.year, .month, .day], from: date)
        let m = c.month ?? 0, d = c.day ?? 0
        if c.year == cal.component(.year, from: Date()) { return "\(m)/\(d)" }
        return "\(c.year ?? 0)/\(m)/\(d)"
    }
}

private struct DashedLine: Shape {
    func path(in rect: CGRect) -> Path {
        var p = Path()
        p.move(to: CGPoint(x: rect.minX, y: rect.midY))
        p.addLine(to: CGPoint(x: rect.maxX, y: rect.midY))
        return p
    }
}

/// 期限のカレンダー。選んだらすぐノートに反映する
struct DeadlineEditor: View {
    let model: BoardModel
    let blockID: String
    /// 開いた時点でカレンダーにフォーカスを置く（置かないと選んでいる日が強調されない）
    @FocusState private var calendarFocused: Bool

    private var block: Block? { model.board.block(blockID) }

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            Text("完了予定日").font(.headline)
            DatePicker("完了予定日", selection: dueBinding, displayedComponents: .date)
                .datePickerStyle(.graphical)
                .labelsHidden()
                .focused($calendarFocused)
            HStack {
                Text("着手予定日")
                Spacer()
                DatePicker("着手予定日", selection: startBinding, in: ...(currentDue ?? .distantFuture), displayedComponents: .date)
                    .datePickerStyle(.field)
                    .labelsHidden()
            }
            HStack {
                if let st = block?.started.flatMap(Deadline.date) {
                    Text("\(DeadlineFooter.format(st)) に着手").foregroundStyle(.secondary)
                    Spacer()
                    Button("着手を取り消す") { model.setStarted(nil, of: blockID) }
                } else if block?.isCard == true, model.cardNote(blockID)?.status != .planned {
                    Text("着手済み").foregroundStyle(.secondary)
                    Spacer()
                    Button("着手を取り消す") { model.setStarted(nil, of: blockID) }
                } else if model.deadline(of: blockID)?.started == true {
                    Text("タスクを済みにしたので着手扱い").foregroundStyle(.secondary)
                } else {
                    Text("未着手").foregroundStyle(.secondary)
                    Spacer()
                    Button("着手する") { model.markStarted(blockID) }
                }
            }
            .font(.system(size: 12))
            Divider()
            HStack {
                Button("期限を外す", role: .destructive) {
                    model.deadlinePopover = nil
                    model.setDeadline(due: nil, start: nil, of: blockID)
                }
                Spacer()
                Button("閉じる") { model.deadlinePopover = nil }
                    .keyboardShortcut(.defaultAction)
            }
        }
        .padding(14)
        .frame(width: 250)
        .onAppear { DispatchQueue.main.async { calendarFocused = true } }
    }

    private var currentDue: Date? { model.deadlineDates(of: blockID).due.flatMap(Deadline.date) }
    private var currentStart: Date? { model.deadlineDates(of: blockID).start.flatMap(Deadline.date) }

    private var dueBinding: Binding<Date> {
        Binding(
            get: { currentDue ?? Date() },
            set: { model.setDeadline(due: $0, start: currentStart, of: blockID) }
        )
    }

    private var startBinding: Binding<Date> {
        Binding(
            get: { currentStart ?? currentDue ?? Date() },
            set: { model.setDeadline(due: currentDue ?? $0, start: $0, of: blockID) }
        )
    }
}
