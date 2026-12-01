import CoreGraphics
import Foundation

/// 8桁の短いID。CLI で人間や AI が扱いやすいよう短くしている。
public func makeID() -> String {
    String(UUID().uuidString.replacingOccurrences(of: "-", with: "").prefix(8)).lowercased()
}

// MARK: - Board

public struct Board: Codable, Equatable, Sendable {
    public var id: String
    public var name: String
    public var blocks: [Block]
    public var edges: [Edge]
    /// 1: グループの所属を位置で判定（旧） / 2: Block.parent に記録
    public var version: Int

    public static let currentVersion = 2

    public init(id: String, name: String, blocks: [Block] = [], edges: [Edge] = []) {
        self.id = id
        self.name = name
        self.blocks = blocks
        self.edges = edges
        version = Self.currentVersion
    }

    enum CodingKeys: String, CodingKey { case id, name, blocks, edges, version }

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        id = try c.decodeIfPresent(String.self, forKey: .id) ?? ""
        name = try c.decodeIfPresent(String.self, forKey: .name) ?? id
        blocks = try c.decodeIfPresent([Block].self, forKey: .blocks) ?? []
        edges = try c.decodeIfPresent([Edge].self, forKey: .edges) ?? []
        version = try c.decodeIfPresent(Int.self, forKey: .version) ?? 1
        migrate()
    }

    /// 旧形式（位置で所属を判定）から、親を記録する形式へ移す
    mutating func migrate() {
        guard version < 2 else { return }
        let snapshot = self
        for i in blocks.indices {
            blocks[i].parent = snapshot.geometricParent(of: blocks[i].id)?.id
        }
        version = 2
    }

    public func index(of blockID: String) -> Int? {
        blocks.firstIndex { $0.id == blockID }
    }

    public func block(_ id: String) -> Block? {
        blocks.first { $0.id == id }
    }

    /// ブロックと、それにつながる接続を消す。グループの子は一つ上の親に移す。
    public mutating func removeBlock(_ id: String) {
        let parent = parentGroup(of: id)?.id
        for i in blocks.indices where blocks[i].parent == id { blocks[i].parent = parent }
        blocks.removeAll { $0.id == id }
        edges.removeAll { $0.from == id || $0.to == id }
    }

    /// グループなら中身ごと消す
    public mutating func removeBlockDeep(_ id: String) {
        for d in descendants(of: id) { removeBlock(d.id) }
        removeBlock(id)
    }

    /// 接続を追加する。同じ向きの接続が既にあればそれを返す。
    /// 同じ向きの接続が既にあれば、指定された辺・ラベルで更新してそれを返す。
    @discardableResult
    public mutating func connect(_ from: String, _ to: String, label: String? = nil,
                                 fromSide: Side? = nil, toSide: Side? = nil) -> Edge? {
        guard from != to, block(from) != nil, block(to) != nil else { return nil }
        if let i = edges.firstIndex(where: { $0.from == from && $0.to == to }) {
            if let fromSide { edges[i].fromSide = fromSide }
            if let toSide { edges[i].toSide = toSide }
            if let label { edges[i].label = label }
            return edges[i]
        }
        let edge = Edge(from: from, to: to, label: label, fromSide: fromSide, toSide: toSide)
        edges.append(edge)
        return edge
    }

    /// 矢印の曲線。frame でブロックの矩形を変換できる（画面座標で当たり判定するときなど）
    public func curve(for edge: Edge, frame: (Block) -> CGRect = { $0.frame }, minHandle: CGFloat = 30) -> EdgeCurve? {
        guard let from = block(edge.from), let to = block(edge.to) else { return nil }
        let a = frame(from), b = frame(to)
        let sides = edge.resolvedSides(from: a, to: b)
        return EdgeCurve(start: sides.from.point(in: a), startNormal: sides.from.normal,
                         end: sides.to.point(in: b), endNormal: sides.to.normal, minHandle: minHandle)
    }

    /// p から tolerance 以内にある矢印（手前に描かれる後のものを優先）
    public func edge(at p: CGPoint, tolerance: CGFloat = 6, frame: (Block) -> CGRect = { $0.frame },
                     minHandle: CGFloat = 30) -> Edge? {
        var best: (edge: Edge, d: CGFloat)?
        for e in edges.reversed() {
            guard let c = curve(for: e, frame: frame, minHandle: minHandle) else { continue }
            let d = c.distance(to: p)
            if d <= tolerance, d < (best?.d ?? .infinity) { best = (e, d) }
        }
        return best?.edge
    }

    /// 矢印の向きを逆にする（出入りの辺も入れ替える）。逆向きの矢印が既にあれば何もしない
    @discardableResult
    public mutating func reverseEdge(_ id: String) -> Bool {
        guard let i = edges.firstIndex(where: { $0.id == id }) else { return false }
        let e = edges[i]
        guard !edges.contains(where: { $0.from == e.to && $0.to == e.from }) else { return false }
        edges[i].from = e.to
        edges[i].to = e.from
        edges[i].fromSide = e.toSide
        edges[i].toSide = e.fromSide
        return true
    }

    /// 座標指定なしで追加するときの置き場所（最後のノートの右隣）。
    public func nextFreePosition() -> (x: Double, y: Double) {
        guard let last = blocks.last(where: { !$0.isGroup }) ?? blocks.last else { return (80, 80) }
        return (last.x + last.width + 40, last.y)
    }

    // MARK: グループ（包含関係）
    // 所属は Block.parent に記録する（並び順は blocks 配列の順）。
    // キャンバスで動かしたときだけ、落とした位置から親を決め直す（geometricParent）。

    /// 直接の親グループ（親が消えていたりグループでなければ nil）
    public func parentGroup(of id: String) -> Block? {
        guard let p = block(id)?.parent, let g = block(p), g.isGroup, g.id != id else { return nil }
        return g
    }

    /// 直下の子（nil ならトップレベル）。blocks の順
    public func children(of groupID: String?) -> [Block] {
        blocks.filter { parentGroup(of: $0.id)?.id == groupID }
    }

    /// 子孫（入れ子の中身も含む）
    public func descendants(of id: String) -> [Block] {
        var result: [Block] = []
        var queue = [id]
        var seen: Set<String> = [id]
        while let cur = queue.popLast() {
            for c in children(of: cur) where !seen.contains(c.id) {
                seen.insert(c.id)
                result.append(c)
                queue.append(c.id)
            }
        }
        return result
    }

    /// 互換用: グループの中身（子孫）
    public func members(of groupID: String) -> [Block] {
        descendants(of: groupID)
    }

    /// 祖先の数（トップレベルは 0）
    public func depth(of id: String) -> Int {
        var d = 0
        var cur = parentGroup(of: id)
        var seen: Set<String> = []
        while let g = cur, !seen.contains(g.id) {
            seen.insert(g.id)
            d += 1
            cur = parentGroup(of: g.id)
        }
        return d
    }

    /// 位置から見た親: 中心を含み、自分より大きい一番小さいグループ（excluding は候補から外す）
    public func geometricParent(of id: String, excluding: Set<String> = []) -> Block? {
        guard let b = block(id) else { return nil }
        return blocks
            .filter { $0.isGroup && $0.id != id && !excluding.contains($0.id) && $0.area > b.area && $0.frame.contains(b.center) }
            .min { $0.area < $1.area }
    }

    /// 親を変える。自分の子孫の下には入れない。並び順は親の末尾。
    @discardableResult
    public mutating func setParent(_ id: String, to parent: String?) -> Bool {
        guard let i = index(of: id) else { return false }
        if let p = parent {
            guard let g = block(p), g.isGroup, p != id,
                  !descendants(of: id).contains(where: { $0.id == p }) else { return false }
        }
        var b = blocks.remove(at: i)
        b.parent = parent
        blocks.append(b)
        return true
    }

    /// id を target の直前に移す（target と同じ親になる）。親が変わったら true を返す。
    @discardableResult
    public mutating func moveBlock(_ id: String, before target: String) -> Bool? {
        guard id != target, block(target) != nil, let i = index(of: id) else { return nil }
        let newParent = parentGroup(of: target)?.id
        if let p = newParent, p == id || descendants(of: id).contains(where: { $0.id == p }) { return nil }
        let changed = parentGroup(of: id)?.id != newParent
        var b = blocks.remove(at: i)
        b.parent = newParent
        blocks.insert(b, at: index(of: target)!)
        return changed
    }

    /// タスクを別のノート（または同じノートの中）へ移す。before の直前、nil なら末尾。
    @discardableResult
    public mutating func moveTask(_ taskID: String, to blockID: String, before: String? = nil) -> Bool {
        guard let src = blocks.firstIndex(where: { $0.tasks.contains { $0.id == taskID } }),
              let dst = index(of: blockID), !blocks[dst].isGroup, before != taskID else { return false }
        let task = blocks[src].tasks.first { $0.id == taskID }!
        blocks[src].tasks.removeAll { $0.id == taskID }
        if src != dst {
            blocks[src].height = max(60, blocks[src].height - Self.taskRowHeight)
            blocks[dst].height += Self.taskRowHeight
        }
        if let before, let j = blocks[dst].tasks.firstIndex(where: { $0.id == before }) {
            blocks[dst].tasks.insert(task, at: j)
        } else {
            blocks[dst].tasks.append(task)
        }
        return true
    }

    /// ids の要素を囲むグループを作る。新しいグループは共通の親の下に入る。
    @discardableResult
    public mutating func group(_ ids: [String], title: String, color: BlockColor = .gray, padding: Double = 24) -> Block? {
        // 選んだものの子孫は、祖先と一緒に動くので外す
        let picked = blocks.filter { ids.contains($0.id) }
        let targets = picked.filter { t in !picked.contains { $0.id != t.id && descendants(of: $0.id).contains { $0.id == t.id } } }
        guard let first = targets.first else { return nil }
        let bounds = targets.dropFirst().reduce(first.frame) { $0.union($1.frame) }
        let parents = Set(targets.map { parentGroup(of: $0.id)?.id ?? "" })
        let commonParent = parents.count == 1 ? parentGroup(of: first.id)?.id : nil
        let titleBand = 28.0
        var g = Block(text: title,
                      x: bounds.minX - padding, y: bounds.minY - padding - titleBand,
                      width: bounds.width + padding * 2, height: bounds.height + padding * 2 + titleBand,
                      color: color, kind: .group)
        g.parent = commonParent
        let insertAt = targets.compactMap { t in index(of: t.id) }.min() ?? blocks.count
        blocks.insert(g, at: insertAt)
        for t in targets { if let i = index(of: t.id) { blocks[i].parent = g.id } }
        return g
    }

    // MARK: リンク

    /// work-notes の要約 1 行ぶんの高さ。task.json のあるフォルダをノートにリンク・解除するとき増減する
    public static let workNoteRowHeight = 22.0

    /// ノートなら、task.json のあるフォルダのリンクで要約 1 行ぶん高さを伸ばす
    @discardableResult
    public mutating func addLink(_ link: BlockLink, to blockID: String) -> BlockLink? {
        guard let i = index(of: blockID) else { return nil }
        blocks[i].links.append(link)
        if !blocks[i].isGroup, WorkNotes.hasTask(link) { blocks[i].height += Self.workNoteRowHeight }
        return link
    }

    public mutating func removeLink(_ linkID: String, from blockID: String) {
        guard let i = index(of: blockID), let j = blocks[i].links.firstIndex(where: { $0.id == linkID }) else { return }
        let link = blocks[i].links.remove(at: j)
        if !blocks[i].isGroup, WorkNotes.hasTask(link) {
            blocks[i].height = max(60, blocks[i].height - Self.workNoteRowHeight)
        }
    }

    // MARK: タスク

    /// タスク1行ぶんの高さ。追加・削除でノートの高さを増減する
    public static let taskRowHeight = 22.0

    @discardableResult
    public mutating func addTask(_ text: String, to blockID: String, after taskID: String? = nil, done: Bool = false) -> TaskItem? {
        guard let i = index(of: blockID), blocks[i].kind == .note else { return nil }
        let task = TaskItem(text: text, done: done)
        if let taskID, let j = blocks[i].tasks.firstIndex(where: { $0.id == taskID }) {
            blocks[i].tasks.insert(task, at: j + 1)
        } else {
            blocks[i].tasks.append(task)
        }
        blocks[i].height += Self.taskRowHeight
        return task
    }

    public mutating func removeTask(_ taskID: String, from blockID: String) {
        guard let i = index(of: blockID), blocks[i].tasks.contains(where: { $0.id == taskID }) else { return }
        blocks[i].tasks.removeAll { $0.id == taskID }
        blocks[i].height = max(60, blocks[i].height - Self.taskRowHeight)
    }
}

// MARK: - Block

public enum BlockColor: String, Codable, CaseIterable, Sendable {
    case yellow, pink, blue, green, purple, gray
}

public struct Rect: Codable, Equatable, Sendable {
    public var x: Double
    public var y: Double
    public var width: Double
    public var height: Double

    public init(x: Double, y: Double, width: Double, height: Double) {
        self.x = x
        self.y = y
        self.width = width
        self.height = height
    }
}

public struct Block: Codable, Equatable, Identifiable, Sendable {
    public var id: String
    public var text: String
    /// ボード上の左上座標とサイズ
    public var x: Double
    public var y: Double
    public var width: Double
    public var height: Double
    public var color: BlockColor
    /// true のときデスクトップに付箋として表示する
    public var pinned: Bool
    /// 付箋を常に最前面にする
    public var alwaysOnTop: Bool
    /// デスクトップ上の付箋ウィンドウの位置（スクリーン座標）
    public var stickyFrame: Rect?
    public var links: [BlockLink]
    /// note: 付箋 / group: 中に置いた要素を囲む枠（text はタイトル）
    public var kind: BlockKind
    public var tasks: [TaskItem]
    /// 親グループの ID（nil ならトップレベル）
    public var parent: String?
    /// カードの読み先（work-notes のフォルダ。~ 可）
    public var source: String?
    /// 期限の開始日と完了予定日（"yyyy-MM-dd"）
    public var start: String?
    public var due: String?
    /// 着手した日（"yyyy-MM-dd"）。nil でもタスクを 1 つ済みにしていれば着手済みとみなす
    public var started: String?

    public init(
        id: String = makeID(),
        text: String = "",
        x: Double = 0,
        y: Double = 0,
        width: Double = Block.defaultWidth,
        height: Double = Block.defaultHeight,
        color: BlockColor = .yellow,
        pinned: Bool = false,
        alwaysOnTop: Bool = false,
        stickyFrame: Rect? = nil,
        links: [BlockLink] = [],
        kind: BlockKind = .note,
        tasks: [TaskItem] = [],
        parent: String? = nil,
        source: String? = nil
    ) {
        self.id = id
        self.text = text
        self.x = x
        self.y = y
        self.width = width
        self.height = height
        self.color = color
        self.pinned = pinned
        self.alwaysOnTop = alwaysOnTop
        self.stickyFrame = stickyFrame
        self.links = links
        self.kind = kind
        self.tasks = tasks
        self.parent = parent
        self.source = source
    }

    enum CodingKeys: String, CodingKey {
        case id, text, x, y, width, height, color, pinned, alwaysOnTop, stickyFrame, links, kind, tasks, parent, source, start, due, started
    }

    /// 手書きや CLI で書かれた JSONでも読めるよう、欠けたキーはデフォルト値で埋める。
    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        id = try c.decode(String.self, forKey: .id)
        text = try c.decodeIfPresent(String.self, forKey: .text) ?? ""
        x = try c.decodeIfPresent(Double.self, forKey: .x) ?? 0
        y = try c.decodeIfPresent(Double.self, forKey: .y) ?? 0
        width = try c.decodeIfPresent(Double.self, forKey: .width) ?? Block.defaultWidth
        height = try c.decodeIfPresent(Double.self, forKey: .height) ?? Block.defaultHeight
        color = (try? c.decodeIfPresent(BlockColor.self, forKey: .color)) ?? .yellow
        pinned = try c.decodeIfPresent(Bool.self, forKey: .pinned) ?? false
        alwaysOnTop = try c.decodeIfPresent(Bool.self, forKey: .alwaysOnTop) ?? false
        stickyFrame = try c.decodeIfPresent(Rect.self, forKey: .stickyFrame)
        links = try c.decodeIfPresent([BlockLink].self, forKey: .links) ?? []
        kind = (try? c.decodeIfPresent(BlockKind.self, forKey: .kind)) ?? .note
        tasks = try c.decodeIfPresent([TaskItem].self, forKey: .tasks) ?? []
        parent = try c.decodeIfPresent(String.self, forKey: .parent)
        source = try c.decodeIfPresent(String.self, forKey: .source)
        start = try c.decodeIfPresent(String.self, forKey: .start)
        due = try c.decodeIfPresent(String.self, forKey: .due)
        started = try c.decodeIfPresent(String.self, forKey: .started)
    }

    /// 新しいノートの大きさ（work-notes の要約やタスクが 1 行に収まる幅）
    public static let defaultWidth = 240.0
    public static let defaultHeight = 120.0

    public var frame: CGRect { CGRect(x: x, y: y, width: width, height: height) }
    public var center: CGPoint { CGPoint(x: x + width / 2, y: y + height / 2) }
    public var area: Double { width * height }
    public var isGroup: Bool { kind == .group }
    public var isCard: Bool { kind == .card }

    /// work-notes のフォルダからカードを作る（件名と高さは task.json から）
    public static func card(source: String, parent: String? = nil) -> Block {
        let src = WorkNotes.cardSource(source)
        let note = WorkNotes.readNote(folder: src)
        return Block(text: note?.title ?? (src as NSString).lastPathComponent,
                     height: WorkNotes.cardHeight(note, width: defaultWidth),
                     kind: .card, parent: parent, source: src)
    }
}

public enum BlockKind: String, Codable, Sendable {
    case note, group
    /// work-notes の task.json 1 つを表すカード。中身は source のフォルダから読む
    case card
}

public struct TaskItem: Codable, Equatable, Identifiable, Sendable {
    public var id: String
    public var text: String
    public var done: Bool

    public init(id: String = makeID(), text: String, done: Bool = false) {
        self.id = id
        self.text = text
        self.done = done
    }

    enum CodingKeys: String, CodingKey { case id, text, done }

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        id = try c.decodeIfPresent(String.self, forKey: .id) ?? makeID()
        text = try c.decodeIfPresent(String.self, forKey: .text) ?? ""
        done = try c.decodeIfPresent(Bool.self, forKey: .done) ?? false
    }
}

// MARK: - Edge

public struct Edge: Codable, Equatable, Identifiable, Sendable {
    public var id: String
    public var from: String
    public var to: String
    public var label: String?
    /// 矢印が出る辺。nil なら位置関係から自動で決める
    public var fromSide: Side?
    /// 矢印が入る辺。nil なら位置関係から自動で決める
    public var toSide: Side?

    public init(id: String = makeID(), from: String, to: String, label: String? = nil,
                fromSide: Side? = nil, toSide: Side? = nil) {
        self.id = id
        self.from = from
        self.to = to
        self.label = label
        self.fromSide = fromSide
        self.toSide = toSide
    }

    /// 実際に使う出入りの辺（未指定の側は自動）
    public func resolvedSides(from a: CGRect, to b: CGRect) -> (from: Side, to: Side) {
        switch (fromSide, toSide) {
        case let (f?, t?):
            return (f, t)
        case let (f?, nil):
            return (f, Side.nearest(in: b, to: f.point(in: a)))
        case let (nil, t?):
            return (Side.nearest(in: a, to: t.point(in: b)), t)
        case (nil, nil):
            let dx = b.midX - a.midX, dy = b.midY - a.midY
            if abs(dx) >= abs(dy) {
                return dx >= 0 ? (.right, .left) : (.left, .right)
            }
            return dy >= 0 ? (.bottom, .top) : (.top, .bottom)
        }
    }
}

/// ブロックの接続点（上下左右の辺の中点）
public enum Side: String, Codable, CaseIterable, Sendable {
    case top, right, bottom, left

    /// y は下向き（画面座標）
    public func point(in r: CGRect) -> CGPoint {
        switch self {
        case .top: return CGPoint(x: r.midX, y: r.minY)
        case .right: return CGPoint(x: r.maxX, y: r.midY)
        case .bottom: return CGPoint(x: r.midX, y: r.maxY)
        case .left: return CGPoint(x: r.minX, y: r.midY)
        }
    }

    /// 外向きの単位ベクトル
    public var normal: CGVector {
        switch self {
        case .top: return CGVector(dx: 0, dy: -1)
        case .right: return CGVector(dx: 1, dy: 0)
        case .bottom: return CGVector(dx: 0, dy: 1)
        case .left: return CGVector(dx: -1, dy: 0)
        }
    }

    /// p に一番近い接続点の辺
    public static func nearest(in r: CGRect, to p: CGPoint) -> Side {
        allCases.min { a, b in
            let pa = a.point(in: r), pb = b.point(in: r)
            return hypot(pa.x - p.x, pa.y - p.y) < hypot(pb.x - p.x, pb.y - p.y)
        }!
    }

    /// p に一番近い「辺」（矩形の内側に落としたときに、どの辺寄りかで選ぶ）
    public static func nearestEdge(of r: CGRect, to p: CGPoint) -> Side {
        let d: [(Side, CGFloat)] = [
            (.top, abs(p.y - r.minY)), (.bottom, abs(r.maxY - p.y)),
            (.left, abs(p.x - r.minX)), (.right, abs(r.maxX - p.x)),
        ]
        return d.min { $0.1 < $1.1 }!.0
    }
}

/// 2つの接続点を結ぶ曲線（3次ベジェ）の制御点
public struct EdgeCurve: Equatable, Sendable {
    public var start: CGPoint
    public var control1: CGPoint
    public var control2: CGPoint
    public var end: CGPoint

    /// start から startNormal 方向に出て、end に endNormal の外側から入る曲線
    public init(start: CGPoint, startNormal: CGVector, end: CGPoint, endNormal: CGVector?, minHandle: CGFloat = 30) {
        let dist = hypot(end.x - start.x, end.y - start.y)
        let k = max(minHandle, min(dist * 0.45, minHandle * 5))
        self.start = start
        self.end = end
        control1 = CGPoint(x: start.x + startNormal.dx * k, y: start.y + startNormal.dy * k)
        if let n = endNormal {
            control2 = CGPoint(x: end.x + n.dx * k, y: end.y + n.dy * k)
        } else {
            control2 = CGPoint(x: (control1.x + end.x) / 2, y: (control1.y + end.y) / 2)
        }
    }

    public func point(at t: CGFloat) -> CGPoint {
        let u = 1 - t
        let a = u * u * u, b = 3 * u * u * t, c = 3 * u * t * t, d = t * t * t
        return CGPoint(x: a * start.x + b * control1.x + c * control2.x + d * end.x,
                       y: a * start.y + b * control1.y + c * control2.y + d * end.y)
    }

    /// p から曲線までのおおよその距離（折れ線で近似）
    public func distance(to p: CGPoint, segments: Int = 32) -> CGFloat {
        var best = CGFloat.infinity
        var prev = start
        for i in 1...max(1, segments) {
            let cur = point(at: CGFloat(i) / CGFloat(max(1, segments)))
            best = min(best, Self.segmentDistance(p, prev, cur))
            prev = cur
        }
        return best
    }

    static func segmentDistance(_ p: CGPoint, _ a: CGPoint, _ b: CGPoint) -> CGFloat {
        let dx = b.x - a.x, dy = b.y - a.y
        let len2 = dx * dx + dy * dy
        let t = len2 > 0 ? min(max(((p.x - a.x) * dx + (p.y - a.y) * dy) / len2, 0), 1) : 0
        return hypot(p.x - (a.x + t * dx), p.y - (a.y + t * dy))
    }

    /// 終点での進行方向（矢じりの向き）
    public var endAngle: CGFloat {
        var from = control2
        if hypot(end.x - from.x, end.y - from.y) < 0.5 { from = control1 }
        return atan2(end.y - from.y, end.x - from.x)
    }
}

// MARK: - Link

public struct BlockLink: Codable, Equatable, Identifiable, Sendable {
    public enum Kind: String, Codable, CaseIterable, Sendable {
        /// GitHub Issue / PR（URL または owner/repo#123）
        case github
        /// ローカルフォルダ（~/work-notes/YYYY-MM-DD-<slug> など）
        case folder
        /// herdr のターミナル
        case herdr
        /// その他のURL
        case url
        /// 作業するプロジェクトのフォルダ（リポジトリなど）。herdr の space はここで開く
        case project
    }

    public var id: String
    public var kind: Kind
    public var target: String
    public var title: String?

    public init(id: String = makeID(), kind: Kind, target: String, title: String? = nil) {
        self.id = id
        self.kind = kind
        self.target = target
        self.title = title
    }

    public var displayName: String {
        if let title, !title.isEmpty { return title }
        switch kind {
        case .github: return GitHubRef(target)?.short ?? target
        case .folder, .project: return (target as NSString).lastPathComponent
        case .herdr: return target
        case .url: return URL(string: target)?.host ?? target
        }
    }
}

/// GitHub Issue / PR の参照。`https://github.com/o/r/pull/12` と `o/r#12` を受け付ける。
public struct GitHubRef: Equatable, Sendable {
    public var owner: String
    public var repo: String
    /// URLから読めた場合のみ確定。`o/r#12` 形式では nil。
    public var isPull: Bool?
    public var number: Int

    public init?(_ string: String) {
        let s = string.trimmingCharacters(in: .whitespacesAndNewlines)
        if let url = URL(string: s), url.host == "github.com" {
            let c = url.pathComponents.filter { $0 != "/" }
            guard c.count >= 4, c[2] == "pull" || c[2] == "issues", let n = Int(c[3]) else { return nil }
            owner = c[0]
            repo = c[1]
            isPull = c[2] == "pull"
            number = n
        } else {
            let parts = s.split(separator: "#")
            guard parts.count == 2, let n = Int(parts[1]) else { return nil }
            let ownerRepo = parts[0].split(separator: "/")
            guard ownerRepo.count == 2 else { return nil }
            owner = String(ownerRepo[0])
            repo = String(ownerRepo[1])
            isPull = nil
            number = n
        }
    }

    public var short: String { "\(repo)#\(number)" }

    /// issues の URL は PR なら GitHub 側でリダイレクトされる。
    public var url: URL {
        URL(string: "https://github.com/\(owner)/\(repo)/\(isPull == true ? "pull" : "issues")/\(number)")!
    }
}
