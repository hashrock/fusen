import AppKit
import FusenCore
import SwiftUI

/// ノートの本文とタスクを 1 枚で書く入力欄。`- [ ] 文` の行がタスクになる。
/// - Enter: タスクの行なら次のタスクを始める（空のタスクで Enter ならタスクをやめる）
/// - 空のタスクで Backspace: その行を消して上の行の末尾へ
/// - `[ ]` をクリック: 済み / 未完了を切り替える
/// - Esc / ⌘Enter: onDone（ボードでは編集を終える）
struct NoteEditor: NSViewRepresentable {
    @Binding var text: String
    var fontSize: CGFloat = 13
    /// 最初のフォーカスで置くカーソル位置（nil なら末尾）
    var initialCursor: Int? = nil
    var focusOnAppear = false
    var scrolls = true
    /// ウィンドウがキーでなくなったら入力を終える（付箋: ほかのアプリをクリックしたら表示に戻す）
    var endsOnWindowResign = false
    var placeholder = ""
    var onFocusChange: (Bool) -> Void = { _ in }
    var onDone: () -> Void = {}

    func makeCoordinator() -> Coordinator { Coordinator(self) }

    func makeNSView(context: Context) -> NSScrollView {
        let scroll = NSScrollView()
        scroll.drawsBackground = false
        scroll.hasVerticalScroller = false
        scroll.hasHorizontalScroller = false
        scroll.borderType = .noBorder
        scroll.verticalScrollElasticity = scrolls ? .automatic : .none

        let tv = ChecklistTextView()
        tv.isRichText = false
        tv.allowsUndo = true
        tv.drawsBackground = false
        tv.isAutomaticQuoteSubstitutionEnabled = false
        tv.isAutomaticDashSubstitutionEnabled = false
        tv.isAutomaticTextReplacementEnabled = false
        tv.textContainerInset = .zero
        tv.textContainer?.lineFragmentPadding = 0
        tv.textContainer?.widthTracksTextView = true
        tv.isVerticallyResizable = true
        tv.isHorizontallyResizable = false
        tv.autoresizingMask = [.width]
        tv.minSize = .zero
        tv.maxSize = NSSize(width: CGFloat.greatestFiniteMagnitude, height: .greatestFiniteMagnitude)
        tv.delegate = context.coordinator
        tv.placeholder = placeholder
        tv.endsOnWindowResign = endsOnWindowResign
        tv.onFocusChange = { f in context.coordinator.parent.onFocusChange(f) }
        tv.string = text
        tv.baseSize = fontSize
        tv.restyle()
        scroll.documentView = tv

        if focusOnAppear {
            let cursor = initialCursor
            DispatchQueue.main.async {
                guard let window = tv.window else { return }
                window.makeFirstResponder(tv)
                let n = (tv.string as NSString).length
                tv.setSelectedRange(NSRange(location: min(cursor ?? n, n), length: 0))
                tv.scrollRangeToVisible(tv.selectedRange())
            }
        }
        return scroll
    }

    func updateNSView(_ scroll: NSScrollView, context: Context) {
        context.coordinator.parent = self
        guard let tv = scroll.documentView as? ChecklistTextView else { return }
        tv.placeholder = placeholder
        if tv.string != text {
            let sel = tv.selectedRange()
            tv.string = text
            let n = (text as NSString).length
            tv.setSelectedRange(NSRange(location: min(sel.location, n), length: 0))
            tv.restyle()
        }
        if tv.baseSize != fontSize {
            tv.baseSize = fontSize
            tv.restyle()
        }
    }

    final class Coordinator: NSObject, NSTextViewDelegate {
        var parent: NoteEditor
        init(_ parent: NoteEditor) { self.parent = parent }

        func textDidChange(_ notification: Notification) {
            guard let tv = notification.object as? ChecklistTextView else { return }
            tv.restyle()
            if parent.text != tv.string { parent.text = tv.string }
        }

        func textView(_ textView: NSTextView, doCommandBy selector: Selector) -> Bool {
            guard let tv = textView as? ChecklistTextView else { return false }
            switch selector {
            case #selector(NSResponder.cancelOperation(_:)):
                parent.onDone()
                return true
            case #selector(NSResponder.insertNewline(_:)):
                if NSApp.currentEvent?.modifierFlags.contains(.command) == true {
                    parent.onDone()
                    return true
                }
                return tv.continueList()
            case #selector(NSResponder.deleteBackward(_:)):
                return tv.deleteEmptyTask()
            default:
                return false
            }
        }
    }
}

/// タスクの行の印（`- [ ] `）を薄く、済みの行を打ち消し線で描く NSTextView
final class ChecklistTextView: NSTextView {
    var baseSize: CGFloat = 13
    var placeholder = ""
    var onFocusChange: (Bool) -> Void = { _ in }
    var endsOnWindowResign = false
    private var resignObserver: Any?

    override func viewDidMoveToWindow() {
        super.viewDidMoveToWindow()
        if let o = resignObserver { NotificationCenter.default.removeObserver(o); resignObserver = nil }
        guard endsOnWindowResign, let window else { return }
        resignObserver = NotificationCenter.default.addObserver(
            forName: NSWindow.didResignKeyNotification, object: window, queue: .main
        ) { [weak self] _ in
            MainActor.assumeIsolated {
                guard let self, self.window?.firstResponder === self else { return }
                self.window?.makeFirstResponder(nil)
            }
        }
    }

    deinit { if let o = resignObserver { NotificationCenter.default.removeObserver(o) } }

    private var textColorMain: NSColor { NSColor.black.withAlphaComponent(0.85) }

    /// 行ごとの範囲（改行を含まない）
    private func lineRanges() -> [NSRange] {
        let s = string as NSString
        var result: [NSRange] = []
        var loc = 0
        repeat {
            let line = s.lineRange(for: NSRange(location: loc, length: 0))
            var r = line
            if r.length > 0, s.character(at: r.location + r.length - 1) == 0x0A { r.length -= 1 }
            result.append(r)
            loc = line.location + line.length
        } while loc < s.length
        if s.length > 0, s.character(at: s.length - 1) == 0x0A {
            result.append(NSRange(location: s.length, length: 0))
        }
        return result
    }

    /// タスクの行なら、印の範囲と `[ ]` の中の 1 文字の位置
    private func taskMarker(in r: NSRange) -> (marker: NSRange, box: Int, done: Bool)? {
        let s = string as NSString
        let line = s.substring(with: r)
        guard let t = NoteMarkdown.task(in: Substring(line)) else { return nil }
        let u = Array(line.utf16)
        guard let open = u.firstIndex(of: 0x5B) else { return nil } // [
        var end = open + 1
        if end < u.count, u[end] != 0x5D { end += 1 }               // 中の 1 文字
        end += 1                                                    // ]
        while end < u.count, u[end] == 0x20 { end += 1 }
        let box = u[open + 1] == 0x5D ? -1 : r.location + open + 1
        return (NSRange(location: r.location, length: end), box, t.done)
    }

    func restyle() {
        guard let storage = textStorage else { return }
        let font = NSFont.systemFont(ofSize: baseSize)
        let para = NSMutableParagraphStyle()
        para.lineSpacing = 2
        let base: [NSAttributedString.Key: Any] = [.font: font, .foregroundColor: textColorMain, .paragraphStyle: para]
        typingAttributes = base
        insertionPointColor = .black
        storage.beginEditing()
        storage.setAttributes(base, range: NSRange(location: 0, length: storage.length))
        for r in lineRanges() {
            guard let m = taskMarker(in: r) else { continue }
            storage.addAttributes([
                .foregroundColor: NSColor.black.withAlphaComponent(0.35),
                .font: NSFont.monospacedSystemFont(ofSize: baseSize * 0.92, weight: .medium),
            ], range: m.marker)
            if m.done {
                let rest = NSRange(location: m.marker.location + m.marker.length, length: r.length - m.marker.length)
                storage.addAttributes([
                    .strikethroughStyle: NSUnderlineStyle.single.rawValue,
                    .foregroundColor: NSColor.black.withAlphaComponent(0.4),
                ], range: rest)
            }
        }
        storage.endEditing()
    }

    private func currentLine() -> NSRange? {
        let sel = selectedRange()
        guard sel.length == 0 else { return nil }
        return lineRanges().first { sel.location >= $0.location && sel.location <= $0.location + $0.length }
    }

    private func replace(_ range: NSRange, with text: String, cursor: Int) {
        guard shouldChangeText(in: range, replacementString: text) else { return }
        textStorage?.replaceCharacters(in: range, with: text)
        didChangeText()
        setSelectedRange(NSRange(location: cursor, length: 0))
    }

    /// タスクの行で Enter: 次のタスクを始める。空のタスクならタスクをやめて普通の行にする
    func continueList() -> Bool {
        guard let r = currentLine(), let m = taskMarker(in: r) else { return false }
        let sel = selectedRange().location
        if m.marker.length == r.length {
            replace(r, with: "", cursor: r.location)
            return true
        }
        guard sel >= m.marker.location + m.marker.length else { return false }
        let insert = "\n- [ ] "
        replace(NSRange(location: sel, length: 0), with: insert, cursor: sel + (insert as NSString).length)
        return true
    }

    /// 空のタスクの末尾で Backspace: 行ごと消して上の行の末尾へ（先頭の行なら印だけ消す）
    func deleteEmptyTask() -> Bool {
        guard let r = currentLine(), let m = taskMarker(in: r), m.marker.length == r.length,
              selectedRange().location == r.location + r.length else { return false }
        if r.location > 0 {
            replace(NSRange(location: r.location - 1, length: r.length + 1), with: "", cursor: r.location - 1)
        } else {
            replace(r, with: "", cursor: 0)
        }
        return true
    }

    /// ⌘L: 今の行の下に新しいタスクの行を足す（メニューの「タスクを追加」より先に受ける）
    override func performKeyEquivalent(with event: NSEvent) -> Bool {
        guard window?.firstResponder === self,
              event.modifierFlags.intersection([.command, .shift, .option, .control]) == .command,
              event.charactersIgnoringModifiers == "l" else { return super.performKeyEquivalent(with: event) }
        let s = string as NSString
        let line = s.lineRange(for: NSRange(location: selectedRange().location, length: 0))
        var end = line.location + line.length
        if end > line.location, s.character(at: end - 1) == 0x0A { end -= 1 }
        let lineText = s.substring(with: NSRange(location: line.location, length: end - line.location))
        let insert = (lineText.isEmpty ? "" : "\n") + "- [ ] "
        replace(NSRange(location: end, length: 0), with: insert, cursor: end + (insert as NSString).length)
        return true
    }

    /// `[ ]` のクリックで済み / 未完了を切り替える
    override func mouseDown(with event: NSEvent) {
        let p = convert(event.locationInWindow, from: nil)
        if event.clickCount == 1, let lm = layoutManager, let tc = textContainer, !string.isEmpty {
            var frac: CGFloat = 0
            let glyph = lm.glyphIndex(for: NSPoint(x: p.x - textContainerOrigin.x, y: p.y - textContainerOrigin.y),
                                      in: tc, fractionOfDistanceThroughGlyph: &frac)
            let rect = lm.boundingRect(forGlyphRange: NSRange(location: glyph, length: 1), in: tc)
            let char = lm.characterIndexForGlyph(at: glyph)
            if rect.insetBy(dx: -2, dy: -2).contains(NSPoint(x: p.x - textContainerOrigin.x, y: p.y - textContainerOrigin.y)),
               let r = lineRanges().first(where: { char >= $0.location && char < $0.location + $0.length }),
               let m = taskMarker(in: r), char < m.marker.location + m.marker.length, m.box >= 0 {
                // 付箋は入力中の変更だけ保存するので、先にフォーカスを取る
                if window?.firstResponder !== self { window?.makeFirstResponder(self) }
                let sel = selectedRange()
                replace(NSRange(location: m.box, length: 1), with: m.done ? " " : "x", cursor: sel.location)
                setSelectedRange(sel)
                return
            }
        }
        super.mouseDown(with: event)
    }

    override func becomeFirstResponder() -> Bool {
        let ok = super.becomeFirstResponder()
        if ok { onFocusChange(true); needsDisplay = true }
        return ok
    }

    override func resignFirstResponder() -> Bool {
        let ok = super.resignFirstResponder()
        if ok { onFocusChange(false); needsDisplay = true }
        return ok
    }

    override func draw(_ dirtyRect: NSRect) {
        super.draw(dirtyRect)
        if string.isEmpty, !placeholder.isEmpty, window?.firstResponder !== self {
            (placeholder as NSString).draw(at: NSPoint(x: textContainerOrigin.x, y: textContainerOrigin.y), withAttributes: [
                .font: NSFont.systemFont(ofSize: baseSize),
                .foregroundColor: NSColor.black.withAlphaComponent(0.3),
            ])
        }
    }
}
