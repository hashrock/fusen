import Foundation
import Testing
@testable import FusenCore

@Test func roundTrip() throws {
    var board = Board(id: "t", name: "Test")
    board.blocks = [Block(id: "a", text: "A"), Block(id: "b", text: "B", color: .pink)]
    board.connect("a", "b")
    let decoded = try BoardStore.decode(BoardStore.encode(board))
    #expect(decoded == board)
}

@Test func lenientDecode() throws {
    let json = #"{"id":"t","blocks":[{"id":"a","text":"hi","color":"nope"}]}"#
    let board = try BoardStore.decode(Data(json.utf8))
    #expect(board.name == "t")
    #expect(board.blocks[0].color == .yellow)
    #expect(board.blocks[0].width == Block.defaultWidth)
}

@Test func removeBlockRemovesEdges() {
    var board = Board(id: "t", name: "t", blocks: [Block(id: "a"), Block(id: "b"), Block(id: "c")])
    board.connect("a", "b")
    board.connect("b", "c")
    board.removeBlock("b")
    #expect(board.edges.isEmpty)
    #expect(board.connect("a", "a") == nil)
}

@Test func githubRef() {
    let pr = GitHubRef("https://github.com/hashrock/fusen/pull/12")
    #expect(pr?.isPull == true)
    #expect(pr?.short == "fusen#12")
    let short = GitHubRef("hashrock/fusen#3")
    #expect(short?.url.absoluteString == "https://github.com/hashrock/fusen/issues/3")
    #expect(GitHubRef("not a ref") == nil)
}

@Test func storeUpdate() throws {
    let dir = FileManager.default.temporaryDirectory.appendingPathComponent("fusen-test-\(makeID())")
    defer { try? FileManager.default.removeItem(at: dir) }
    let store = BoardStore(root: dir)
    let id = try store.update("default") { b -> String in
        let blk = Block(text: "x")
        b.blocks.append(blk)
        return blk.id
    }
    #expect(try store.load("default").block(id)?.text == "x")
    #expect(store.listBoardIDs() == ["default"])
    #expect(throws: BoardStoreError.self) { try store.load("../etc") }
}

@Test func edgeSides() {
    let a = CGRect(x: 0, y: 0, width: 100, height: 50)
    let right = CGRect(x: 300, y: 10, width: 100, height: 50)
    let below = CGRect(x: 20, y: 300, width: 100, height: 50)
    #expect(Edge(from: "a", to: "b").resolvedSides(from: a, to: right) == (.right, .left))
    #expect(Edge(from: "a", to: "b").resolvedSides(from: a, to: below) == (.bottom, .top))
    // 片側だけ指定したら、もう片方は近い接続点
    #expect(Edge(from: "a", to: "b", fromSide: .bottom).resolvedSides(from: a, to: right).to == .left)
    #expect(Side.nearestEdge(of: a, to: CGPoint(x: 50, y: 45)) == .bottom)

    var board = Board(id: "t", name: "t", blocks: [Block(id: "a"), Block(id: "b")])
    board.connect("a", "b")
    board.connect("a", "b", fromSide: .top)
    #expect(board.edges.count == 1)
    #expect(board.edges[0].fromSide == .top)

    let c = EdgeCurve(start: .zero, startNormal: CGVector(dx: 1, dy: 0), end: CGPoint(x: 200, y: 0), endNormal: CGVector(dx: -1, dy: 0))
    #expect(abs(c.endAngle) < 0.001)
}

@Test func groupsAndTasks() throws {
    var board = Board(id: "t", name: "t", blocks: [
        Block(id: "a", x: 0, y: 0), Block(id: "b", x: 200, y: 0), Block(id: "c", x: 1000, y: 0),
    ])
    let g0 = board.group(["a", "b"], title: "G")
    let g = try #require(g0)
    #expect(Set(board.members(of: g.id).map(\.id)) == ["a", "b"])
    #expect(board.parentGroup(of: "a")?.id == g.id)
    #expect(board.parentGroup(of: "c") == nil)
    let outer0 = board.group([g.id, "c"], title: "Outer")
    let outer = try #require(outer0)
    #expect(board.parentGroup(of: g.id)?.id == outer.id)
    #expect(board.parentGroup(of: "a")?.id == g.id) // 一番小さいグループ
    #expect(Set(board.children(of: nil).map(\.id)) == [outer.id])

    let h = board.block("a")!.height
    let t0 = board.addTask("x", to: "a")
    let t = try #require(t0)
    #expect(board.block("a")!.height == h + Board.taskRowHeight)
    let none = board.addTask("x", to: g.id)
    #expect(none == nil) // グループには付かない
    board.removeTask(t.id, from: "a")
    #expect(board.block("a")!.tasks.isEmpty)
    #expect(board.block("a")!.height == h)
}

@Test func pathBoards() throws {
    let dir = FileManager.default.temporaryDirectory.appendingPathComponent("fusen-test-\(makeID())")
    defer { try? FileManager.default.removeItem(at: dir) }
    let store = BoardStore(root: dir.appendingPathComponent("home"))
    let path = dir.appendingPathComponent("docs/plan.json").path
    try store.update(path) { $0.blocks.append(Block(id: "a", text: "hi")) }
    let b = try store.load(at: URL(fileURLWithPath: path))
    #expect(b.name == "plan")
    #expect(b.block("a")?.text == "hi")
    #expect(try store.url(for: "default") == store.fileURL(for: "default"))
}

@Test func migrateGeometricGroups() throws {
    // 旧形式（version なし、parent なし）は位置から親を決める
    let json = #"""
    {"id":"t","blocks":[
      {"id":"g","kind":"group","x":0,"y":0,"width":400,"height":300},
      {"id":"a","x":20,"y":40},
      {"id":"b","x":800,"y":0}
    ]}
    """#
    let board = try BoardStore.decode(Data(json.utf8))
    #expect(board.version == Board.currentVersion)
    #expect(board.parentGroup(of: "a")?.id == "g")
    #expect(board.parentGroup(of: "b") == nil)
}

@Test func outlineApplyAndRoundTrip() throws {
    var board = Board(id: "t", name: "t")
    let items = try Outline.parse("""
    # 見出しは無視
    - バックエンド/
      - API {color=blue}
        - [ ] 認証
        - [x] レート制限
        - → DB "読み書き"
        - link: owner/repo#1
        - link: herdr:dev
      - DB
    - Web
      - → API
    """)
    let summary = try Outline.apply(items, to: &board)
    #expect(summary.created.count == 4)
    let api = try board.resolveBlock("API")
    let backend = try board.resolveBlock("バックエンド")
    #expect(board.parentGroup(of: api)?.id == backend)
    #expect(board.block(api)?.tasks.map(\.done) == [false, true])
    #expect(board.block(api)?.links.map(\.kind) == [.github, .herdr])
    #expect(board.edges.count == 2)
    #expect(board.edges.first { $0.from == api }?.label == "読み書き")

    // 重ならない
    let notes = board.blocks
    for x in notes { for y in notes where x.id < y.id {
        let related = board.descendants(of: x.id).contains { $0.id == y.id } || board.descendants(of: y.id).contains { $0.id == x.id }
        if !related { #expect(!x.frame.intersects(y.frame), "\(x.text) と \(y.text) が重なっている") }
    } }
    // グループは中身を囲む
    for d in board.descendants(of: backend) { #expect(board.block(backend)!.frame.contains(d.frame)) }

    // 往復しても変わらない
    let before = board
    try Outline.apply(try Outline.parse(Outline.render(board)), to: &board)
    #expect(board == before)

    // 自分の中には入れられない
    #expect(throws: ToolError.self) {
        try Outline.apply(try Outline.parse("- x/ {id=\(backend)}\n  - x/ {id=\(backend)}"), to: &board)
    }
}

@Test func resolveRefs() throws {
    var board = Board(id: "t", name: "t")
    try Outline.apply(try Outline.parse("- A\n  - [ ] t1\n- B\n- B"), to: &board)
    #expect(throws: ToolError.self) { try board.resolveBlock("B") }   // 同名が複数
    guard case .task = try board.resolve("t1") else { Issue.record("task"); return }
    let a = try board.resolveBlock("A")
    #expect(try board.resolve("#" + a) == .block(a))
}

@Test func placeMakesRoom() throws {
    var board = Board(id: "t", name: "t")
    try Outline.apply(try Outline.parse("- 外/\n  - 内/\n    - a\n  - 下"), to: &board)
    let inner = try board.resolveBlock("内"), below = try board.resolveBlock("下")
    // 内が下の上にある配置にしておく
    let innerFrame = board.block(inner)!.frame
    if board.block(below)!.y < innerFrame.maxY { Layout.shift(&board, below, dx: 0, dy: innerFrame.maxY + 24 - board.block(below)!.y) }
    // 内に 3 つ足すと内が下に伸びる → 下がずれて重ならない
    try Outline.apply(try Outline.parse("- b\n- c\n- d"), to: &board, into: inner)
    #expect(!board.block(inner)!.frame.intersects(board.block(below)!.frame))
    let outer = try board.resolveBlock("外")
    #expect(board.block(outer)!.frame.contains(board.block(below)!.frame))
}

@Test func workNoteParse() throws {
    let json = """
    {"title":"t","status":"done","next":"PR を待つ","extra":{"x":1},
     "records":[{"at":"2026-11-28T10:00:00+09:00","what":"test","text":"a"},
                {"at":"2026-11-28T09:00:00+09:00","what":"review","text":"b"},
                {"at":"2026-11-28T11:00:00+09:00","what":"test","text":"c"},
                {"at":"2026-11-28T12:00:00+09:00","what":"bench","text":"d"},
                {"at":"2026-11-28T13:00:00+09:00","what":"understood","text":"e","by":"me"},
                {"text":"what が無いものは捨てる"}, 3]}
    """
    let n = try WorkNote.parse(Data(json.utf8))
    #expect(n.title == "t")
    #expect(n.status == .done && n.status.isClosed)
    #expect(n.next == "PR を待つ")
    #expect(n.records.count == 5)
    let badges = n.badges
    #expect(badges.map(\.what) == ["review", "test", "understood", "bench"])
    #expect(badges[1].count == 2 && badges[1].latest.text == "c")

    // 欠けた項目・型違いは空として読む
    let empty = try WorkNote.parse(Data(#"{"status":3,"records":null}"#.utf8))
    #expect(empty == WorkNote())
    #expect(WorkNote.Status("dropped").isClosed)
    #expect(!WorkNote.Status("active").isClosed)
    #expect(throws: (any Error).self) { try WorkNote.parse(Data("[]".utf8)) }
    #expect(throws: (any Error).self) { try WorkNote.parse(Data("{".utf8)) }
}

@Test func workNotesRootDirectory() {
    let home = URL(fileURLWithPath: "/Users/x", isDirectory: true)
    #expect(WorkNotes.rootDirectory(environment: [:], home: home).path == "/Users/x/work-notes")
    #expect(WorkNotes.rootDirectory(environment: ["WORK_NOTES_DIR": ""], home: home).path == "/Users/x/work-notes")
    #expect(WorkNotes.rootDirectory(environment: ["WORK_NOTES_DIR": "/tmp/wn"], home: home).path == "/tmp/wn")
    #expect(WorkNotes.taskFile(forFolder: "/a/2026-11-28-x").path == "/a/2026-11-28-x/task.json")
}

@Test func workNoteLinkGrowsNote() throws {
    let dir = FileManager.default.temporaryDirectory.appendingPathComponent("wn-\(UUID().uuidString)")
    let withTask = dir.appendingPathComponent("2026-11-28-a"), plain = dir.appendingPathComponent("plain")
    try FileManager.default.createDirectory(at: withTask, withIntermediateDirectories: true)
    try FileManager.default.createDirectory(at: plain, withIntermediateDirectories: true)
    try Data(#"{"title":"a","status":"active","next":"","records":[]}"#.utf8).write(to: withTask.appendingPathComponent("task.json"))
    defer { try? FileManager.default.removeItem(at: dir) }

    var board = Board(id: "t", name: "t")
    try Outline.apply(try Outline.parse("- n\n- g/"), to: &board)
    let n = try board.resolveBlock("n"), g = try board.resolveBlock("g")
    let h0 = board.block(n)!.height, gh0 = board.block(g)!.height

    // task.json の無いフォルダや URL では伸びない
    board.addLink(BlockLink(kind: .folder, target: plain.path), to: n)
    board.addLink(BlockLink(kind: .url, target: "https://example.com"), to: n)
    #expect(board.block(n)!.height == h0)

    let l = board.addLink(BlockLink(kind: .folder, target: withTask.path), to: n)!
    #expect(board.block(n)!.height == h0 + Board.workNoteRowHeight)
    board.removeLink(l.id, from: n)
    #expect(board.block(n)!.height == h0)
    #expect(board.block(n)!.links.count == 2)

    // グループは要約を出さないので伸ばさない
    board.addLink(BlockLink(kind: .folder, target: withTask.path), to: g)
    #expect(board.block(g)!.height == gh0)

    // outline の link: 行も同じ
    try Outline.apply(try Outline.parse("- n {id=\(n)}\n  - link: \(withTask.path)"), to: &board)
    #expect(board.block(n)!.height == h0 + Board.workNoteRowHeight)
}

@Test func workNoteCard() throws {
    let dir = FileManager.default.temporaryDirectory.appendingPathComponent("wn-card-\(UUID().uuidString)/2026-11-28-fix")
    try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
    defer { try? FileManager.default.removeItem(at: dir.deletingLastPathComponent()) }
    let json = #"{"title":"直す","status":"active","next":"PR","body":"本文","todos":[{"text":"a","done":true},{"text":"b"}],"links":["o/r#1",""],"records":[],"extra":1}"#
    try Data(json.utf8).write(to: dir.appendingPathComponent("task.json"))

    let note = try #require(WorkNotes.readNote(folder: dir.path))
    #expect(note.body == "本文")
    #expect(note.todos == [.init(text: "a", done: true), .init(text: "b", done: false)])
    #expect(note.links == ["o/r#1"])
    // やることが増えると高い
    var more = note
    more.todos.append(.init(text: "c", done: false))
    #expect(WorkNotes.cardHeight(more, width: 240) > WorkNotes.cardHeight(note, width: 240))
    // task.json のパスを渡してもフォルダになる
    #expect(WorkNotes.cardSource(dir.appendingPathComponent("task.json").path) == WorkNotes.cardSource(dir.path))

    // アウトラインで置ける・往復しても変わらない・タスクは付かない
    var board = Board(id: "t", name: "t")
    try Outline.apply(try Outline.parse("- G/\n  - card: \(dir.path)\n    - → x\n  - x"), to: &board)
    let card = try #require(board.blocks.first { $0.isCard })
    #expect(card.text == "直す")
    #expect(board.parentGroup(of: card.id)?.text == "G")
    #expect(board.edges.count == 1)
    let rendered = Outline.render(board)
    #expect(rendered.contains("- card: "))
    #expect(rendered.contains("> active · todos 1/2 · next: PR"))
    let before = board
    try Outline.apply(try Outline.parse(rendered), to: &board)
    #expect(board == before)
    let t0 = board.addTask("x", to: card.id)
    #expect(t0 == nil)
    #expect(throws: ToolError.self) { try Outline.apply(try Outline.parse("- card: /nonexistent/dir"), to: &board) }
}

@Test func noteMarkdown() throws {
    let tasks = [TaskItem(id: "t1", text: "認証"), TaskItem(id: "t2", text: "レート制限", done: true)]
    let md = NoteMarkdown.compose(text: "API\nメモ", tasks: tasks)
    #expect(md == "API\nメモ\n- [ ] 認証\n- [x] レート制限")
    let (text, back) = NoteMarkdown.parse(md, existing: tasks)
    #expect(text == "API\nメモ")
    #expect(back == tasks)

    // 文を直しても位置で ID を引き継ぐ。並べ替えは文で引き継ぐ。空のタスクは捨てる
    let edited = NoteMarkdown.parse("API\n- [x] レート制限\n- [ ] 認証する\n- [ ] \n[ ] 新しい\n* [X] 星", existing: tasks)
    #expect(edited.tasks.map(\.id).prefix(2) == ["t2", "t1"])
    #expect(edited.tasks.map(\.text) == ["レート制限", "認証する", "新しい", "星"])
    #expect(edited.tasks.map(\.done) == [true, false, false, true])
    // タスクに見えない文は本文のまま
    #expect(NoteMarkdown.parse("[x]y\n- [a] b\n-[ ] c").tasks.isEmpty)

    var board = Board(id: "t", name: "t", blocks: [Block(id: "a", text: "A")])
    let h = board.blocks[0].height
    let changed = board.setNoteMarkdown("A\n- [ ] x\n- [ ] y", of: "a")
    #expect(changed)
    #expect(board.blocks[0].height == h + 2 * Board.taskRowHeight)
    let again = board.setNoteMarkdown("A\n- [ ] x\n- [ ] y", of: "a")
    #expect(!again)
}

@Test func projectAndWorkNote() throws {
    let root = FileManager.default.temporaryDirectory.appendingPathComponent("wn-\(makeID())")
    defer { try? FileManager.default.removeItem(at: root) }
    var board = Board(id: "t", name: "t", blocks: [Block(id: "a", text: "Fix login 画面\n詳しく")])
    board.setProject("/tmp/../tmp/repo", of: "a")
    board.setProject("/tmp/repo", of: "a")
    #expect(board.blocks[0].links.filter { $0.kind == .project }.count == 1)
    #expect(board.blocks[0].project == "/tmp/repo")

    // アウトラインで往復する
    let rendered = Outline.render(board)
    #expect(rendered.contains("link: project:/tmp/repo"))
    let before = board
    try Outline.apply(try Outline.parse(rendered), to: &board)
    #expect(board == before)

    #expect(WorkNotes.slug(from: "Fix login 画面", fallback: "x") == "fix-login")
    #expect(WorkNotes.slug(from: "ログイン", fallback: "note-a") == "note-a")
    let folder = try board.createWorkNote(for: "a", root: root)
    #expect(folder.hasSuffix("-fix-login"))
    let note = try #require(WorkNotes.readNote(folder: folder))
    #expect(note.title == "Fix login 画面")
    #expect(note.body == "詳しく")
    #expect(note.links == ["/tmp/repo"])
    #expect(board.blocks[0].links.contains { $0.kind == .folder && $0.target == folder })
    var copy = board
    #expect(throws: ToolError.self) { try copy.createWorkNote(for: "a", root: root) }

    board.setProject(nil, of: "a")
    #expect(board.blocks[0].project == nil)
    copy = board
    #expect(throws: ToolError.self) { try copy.createSpace(for: "a") }
}

@Test func deadline() throws {
    let today = try #require(Deadline.date("2026-11-30"))
    #expect(Deadline.parse("12/20", today: today) == "2026-12-20")
    #expect(Deadline.parse("1/5", today: today) == "2027-01-05")
    #expect(Deadline.parse("2026-12-03", today: today) == "2026-12-03")
    #expect(Deadline.parse("+7", today: today) == "2026-12-07")
    #expect(Deadline.parse("today", today: today) == "2026-11-30")
    #expect(Deadline.parse("2/30", today: today) == nil)
    #expect(Deadline.parse("あした", today: today) == nil)

    var board = Board(id: "t", name: "t", blocks: [Block(id: "a", text: "API", height: 100, tasks: [TaskItem(text: "x")])])
    let changed = board.setDeadline(due: "2026-12-20", start: "2026-11-25", of: "a", today: today)
    #expect(changed)
    #expect(board.blocks[0].height == 100 + Board.deadlineRowHeight)
    let s = try #require(board.blocks[0].deadline(today: today))
    #expect(s.daysLeft == 20)
    #expect(abs(s.progress - 0.2) < 0.001)
    #expect(!s.isNear && !s.isOverdue)
    // 着手していなければ遅れ、着手を記録すると残り日数
    #expect(s.phase == .notStarted(late: 5))
    #expect(s.remainingLabel == "未着手 · 5 日遅れ")
    board.setStarted("2026-11-26", of: "a")
    #expect(board.blocks[0].deadline(today: today)?.remainingLabel == "あと 20 日")
    board.setStarted(nil, of: "a")
    board.setDeadline(due: "2026-12-20", start: "2026-12-02", of: "a", today: today)
    #expect(board.blocks[0].deadline(today: today)?.phase == .waiting(2))
    // タスクを 1 つ済みにしても着手扱い
    board.blocks[0].tasks.append(TaskItem(text: "y", done: true))
    #expect(board.blocks[0].deadline(today: today)?.phase == .running)
    board.blocks[0].tasks.removeLast()

    // 開始日を省くと今日
    board.setDeadline(due: "2026-11-27", start: nil, of: "a", today: today)
    #expect(board.blocks[0].start == "2026-11-27") // 期限より後にはしない
    let late = try #require(board.blocks[0].deadline(today: today))
    #expect(late.isOverdue && late.remainingLabel == "3 日超過")
    board.blocks[0].tasks[0].done = true
    #expect(board.blocks[0].deadline(today: today)?.remainingLabel == "完了")

    // アウトラインで往復し、due= で外す
    board.setDeadline(due: "2026-12-03", start: "2026-11-10", of: "a", today: today)
    board.setStarted("2026-11-12", of: "a")
    let rendered = Outline.render(board)
    #expect(rendered.contains("start=2026-11-10 due=2026-12-03 started=2026-11-12"))
    let before = board
    try Outline.apply(try Outline.parse(rendered), to: &board)
    #expect(board == before)
    #expect(board.blocks[0].deadline(today: today)?.isNear == true)
    try Outline.apply(try Outline.parse("- API {id=a due=}"), to: &board)
    #expect(board.blocks[0].due == nil && board.blocks[0].start == nil && board.blocks[0].started == nil)
    #expect(board.blocks[0].height == 100)
}

@Test func workNoteCardEdit() throws {
    let root = FileManager.default.temporaryDirectory.appendingPathComponent("wn-edit-\(UUID().uuidString)")
    let dir = root.appendingPathComponent("2026-11-28-fix")
    try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
    defer { try? FileManager.default.removeItem(at: root) }
    let json = #"{"title":"直す","status":"active","next":"PR","body":"本文","todos":[{"text":"a","done":true,"id":"x1"},{"text":"b"}],"records":[],"extra":1}"#
    try Data(json.utf8).write(to: dir.appendingPathComponent("task.json"))

    // Markdown との往復
    let note = try #require(WorkNotes.readNote(folder: dir.path))
    let md = WorkNoteMarkdown.compose(note)
    #expect(md == "直す\n本文\n- [x] a\n- [ ] b")
    let parsed = WorkNoteMarkdown.parse(md)
    #expect(parsed.title == "直す" && parsed.body == "本文" && parsed.todos == note.todos)

    // 書き換えても知らない項目は残る。同じ文のやることは元の項目を引き継ぐ
    let edited = WorkNoteMarkdown.parse("直した\n\n新しい本文\n- [x] a\n- [ ] c")
    try WorkNotes.setContent(folder: dir.path, title: edited.title, body: edited.body, todos: edited.todos)
    let raw = try WorkNotes.readJSON(folder: dir.path)
    #expect(raw["extra"] as? Int == 1)
    #expect(raw["next"] as? String == "PR")
    let todos = try #require(raw["todos"] as? [[String: Any]])
    #expect(todos.count == 2)
    #expect(todos[0]["id"] as? String == "x1")
    let after = try #require(WorkNotes.readNote(folder: dir.path))
    #expect(after.title == "直した")
    #expect(after.body == "新しい本文")
    #expect(after.todos == [.init(text: "a", done: true), .init(text: "c", done: false)])

    try WorkNotes.setTodo(folder: dir.path, index: 1, done: true)
    #expect(WorkNotes.readNote(folder: dir.path)?.todos[1].done == true)
    #expect(throws: ToolError.self) { try WorkNotes.setTodo(folder: dir.path, index: 5, done: true) }
    try WorkNotes.setStatus(folder: dir.path, status: "done")
    #expect(WorkNotes.readNote(folder: dir.path)?.status == .done)
}

@Test func workNoteCardSchedule() throws {
    let root = FileManager.default.temporaryDirectory.appendingPathComponent("wn-sched-\(UUID().uuidString)")
    let dir = root.appendingPathComponent("2026-11-28-fix")
    try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
    defer { try? FileManager.default.removeItem(at: root) }
    try Data(#"{"title":"直す","status":"planned","todos":[{"text":"a"}]}"#.utf8).write(to: dir.appendingPathComponent("task.json"))
    let store = BoardStore(root: root.appendingPathComponent("home"))
    let card = try store.update("default") { b -> String in
        let c = Block.card(source: dir.path)
        b.blocks.append(c)
        return c.id
    }

    // CLI の set は、カードの期限・着手・プロジェクトを盤面ではなく task.json に書く
    func set(_ args: [String: Any]) throws {
        _ = try Tools.call("set", Args(raw: ["board": "default", "refs": card].merging(args) { $1 }), store: store)
    }
    try set(["due": "2026-12-20", "start": "2026-12-01", "project": "/tmp/repo"])
    #expect(try store.load("default").block(card)?.due == nil)
    var note = try #require(WorkNotes.readNote(folder: dir.path))
    #expect(note.due == "2026-12-20" && note.start == "2026-12-01" && note.project == "/tmp/repo")

    // planned のうちは未着手。着手すると active、取り消すと planned
    let today = try #require(Deadline.date("2026-12-03"))
    #expect(note.deadline(today: today)?.phase == .notStarted(late: 2))
    try set(["started": "true"])
    note = try #require(WorkNotes.readNote(folder: dir.path))
    #expect(note.status == .active && note.deadline(today: today)?.phase == .running)
    try set(["started": "false", "due": "false"])
    note = try #require(WorkNotes.readNote(folder: dir.path))
    #expect(note.status == .planned && note.due == nil && note.start == nil)
}

@Test func workNoteCardSplit() throws {
    let root = FileManager.default.temporaryDirectory.appendingPathComponent("wn-split-\(UUID().uuidString)")
    let dir = root.appendingPathComponent("2026-11-28-fix")
    try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
    defer { try? FileManager.default.removeItem(at: root) }
    let json = #"{"title":"直す","status":"active","todos":[{"text":"editor"},{"text":"publish","done":true,"id":"p"},{"text":"docs"}]}"#
    try Data(json.utf8).write(to: dir.appendingPathComponent("task.json"))

    var board = Board(id: "t", name: "t")
    var card = Block.card(source: dir.path)
    card.id = "c"
    board.blocks.append(card)
    var copy = board
    #expect(throws: ToolError.self) { try copy.splitCard("c", todos: [], title: "x") }
    #expect(throws: ToolError.self) { try copy.splitCard("c", todos: [9], title: "x") }
    #expect(throws: ToolError.self) { try copy.splitCard("c", todos: [1], title: " ") }

    let made = try board.splitCard("c", todos: [1, 2], title: "[publish] 公開")
    // 元の件からは消え、新しい件に同じ項目で入る（同じ場所に作る）
    #expect(WorkNotes.readNote(folder: dir.path)?.todos == [.init(text: "editor", done: false)])
    let src = try #require(made.source)
    let moved = try #require(WorkNotes.readNote(folder: src))
    #expect(moved.title == "[publish] 公開")
    #expect(moved.todos == [.init(text: "publish", done: true), .init(text: "docs", done: false)])
    let raw = try WorkNotes.readJSON(folder: src)
    #expect((raw["todos"] as? [[String: Any]])?.first?["id"] as? String == "p")
    #expect(URL(fileURLWithPath: (src as NSString).expandingTildeInPath).deletingLastPathComponent().standardizedFileURL.path
            == root.standardizedFileURL.path)
    // 右隣に置いて矢印でつなぐ
    #expect(made.isCard)
    #expect(made.x > board.block("c")!.x)
    #expect(board.edges.contains { $0.from == "c" && $0.to == made.id })
}

@Test func edgeHitAndReverse() {
    var board = Board(id: "t", name: "t", blocks: [
        Block(id: "a", x: 0, y: 0, width: 100, height: 100),
        Block(id: "b", x: 300, y: 0, width: 100, height: 100),
    ])
    let e = board.connect("a", "b")!
    // 右の辺の中点 (100,50) から左の辺の中点 (300,50) へ
    #expect(board.edge(at: CGPoint(x: 200, y: 52))?.id == e.id)
    #expect(board.edge(at: CGPoint(x: 200, y: 90)) == nil)
    // 拡大した座標でも当たる
    let scaled = board.edge(at: CGPoint(x: 400, y: 104), frame: {
        CGRect(x: $0.x * 2, y: $0.y * 2, width: $0.width * 2, height: $0.height * 2)
    }, minHandle: 60)
    #expect(scaled?.id == e.id)

    board.edges[0].fromSide = .right
    let reversed = board.reverseEdge(e.id)
    #expect(reversed)
    #expect(board.edges[0].from == "b" && board.edges[0].to == "a")
    #expect(board.edges[0].toSide == .right && board.edges[0].fromSide == nil)
    // 逆向きが既にあれば反転しない
    board.connect("a", "b")
    let reversedAgain = board.reverseEdge(e.id)
    #expect(!reversedAgain)
}
