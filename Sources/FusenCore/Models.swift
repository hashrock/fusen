import CoreGraphics
import Foundation

/// 8桁の短いID。MCP経由で人間やAIが扱いやすいよう短くしている。
public func makeID() -> String {
    String(UUID().uuidString.replacingOccurrences(of: "-", with: "").prefix(8)).lowercased()
}

// MARK: - Board

public struct Board: Codable, Equatable, Sendable {
    public var id: String
    public var name: String
    public var blocks: [Block]
    public var edges: [Edge]

    public init(id: String, name: String, blocks: [Block] = [], edges: [Edge] = []) {
        self.id = id
        self.name = name
        self.blocks = blocks
        self.edges = edges
    }

    enum CodingKeys: String, CodingKey { case id, name, blocks, edges }

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        id = try c.decode(String.self, forKey: .id)
        name = try c.decodeIfPresent(String.self, forKey: .name) ?? id
        blocks = try c.decodeIfPresent([Block].self, forKey: .blocks) ?? []
        edges = try c.decodeIfPresent([Edge].self, forKey: .edges) ?? []
    }

    public func index(of blockID: String) -> Int? {
        blocks.firstIndex { $0.id == blockID }
    }

    public func block(_ id: String) -> Block? {
        blocks.first { $0.id == id }
    }

    /// ブロックと、それにつながる接続をまとめて消す。
    public mutating func removeBlock(_ id: String) {
        blocks.removeAll { $0.id == id }
        edges.removeAll { $0.from == id || $0.to == id }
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

    /// 座標指定なしで追加するときの置き場所（最後のブロックの右隣）。
    public func nextFreePosition() -> (x: Double, y: Double) {
        guard let last = blocks.last else { return (80, 80) }
        return (last.x + last.width + 40, last.y)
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

    public init(
        id: String = makeID(),
        text: String = "",
        x: Double = 0,
        y: Double = 0,
        width: Double = 160,
        height: Double = 100,
        color: BlockColor = .yellow,
        pinned: Bool = false,
        alwaysOnTop: Bool = false,
        stickyFrame: Rect? = nil,
        links: [BlockLink] = []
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
    }

    enum CodingKeys: String, CodingKey {
        case id, text, x, y, width, height, color, pinned, alwaysOnTop, stickyFrame, links
    }

    /// 手書きやMCPで書かれたJSONでも読めるよう、欠けたキーはデフォルト値で埋める。
    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        id = try c.decode(String.self, forKey: .id)
        text = try c.decodeIfPresent(String.self, forKey: .text) ?? ""
        x = try c.decodeIfPresent(Double.self, forKey: .x) ?? 0
        y = try c.decodeIfPresent(Double.self, forKey: .y) ?? 0
        width = try c.decodeIfPresent(Double.self, forKey: .width) ?? 160
        height = try c.decodeIfPresent(Double.self, forKey: .height) ?? 100
        color = (try? c.decodeIfPresent(BlockColor.self, forKey: .color)) ?? .yellow
        pinned = try c.decodeIfPresent(Bool.self, forKey: .pinned) ?? false
        alwaysOnTop = try c.decodeIfPresent(Bool.self, forKey: .alwaysOnTop) ?? false
        stickyFrame = try c.decodeIfPresent(Rect.self, forKey: .stickyFrame)
        links = try c.decodeIfPresent([BlockLink].self, forKey: .links) ?? []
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
        /// ローカルフォルダ（~/worknotes/{pj} など）
        case folder
        /// herdr のターミナル
        case herdr
        /// その他のURL
        case url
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
        case .folder: return (target as NSString).lastPathComponent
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
