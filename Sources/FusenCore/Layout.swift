import CoreGraphics
import Foundation

/// 自動レイアウト。
/// - グループの中身はグループの中で並べ、枠を中身に合わせる（入れ子も再帰的に）
/// - 兄弟の間に矢印があれば左→右の層に並べる（子孫どうしの矢印も兄弟の間の矢印とみなす）
/// - 矢印がなければグリッドに並べる
public enum Layout {
    public static let padding = 24.0
    public static let titleBand = 28.0
    static let layerGap = 72.0
    static let gap = 24.0
    static let emptyGroup = CGSize(width: 240, height: 140)

    /// container の中身を並べ直す。nil ならボード全体。
    public static func layout(_ board: inout Board, container: String? = nil) {
        if let c = container, let g = board.block(c), g.isGroup {
            arrange(&board, ids: board.children(of: c).map(\.id), origin: contentOrigin(of: g))
            fit(&board, group: c)
            if let p = board.parentGroup(of: c)?.id { growMakingRoom(&board, group: p) }
        } else {
            let origin = CGPoint(x: 80, y: 80)
            arrange(&board, ids: board.children(of: nil).map(\.id), origin: origin)
        }
    }

    /// 新しく入ってきた兄弟 ids を、container の既存の中身の下に並べる（既存のものは動かさない）
    public static func place(_ board: inout Board, ids: [String], in container: String?) {
        guard !ids.isEmpty else { return }
        let incoming = Set(ids)
        let others = board.children(of: container).filter { !incoming.contains($0.id) }
        var origin: CGPoint
        if let c = container, let g = board.block(c) {
            origin = contentOrigin(of: g)
        } else {
            origin = CGPoint(x: 80, y: 80)
        }
        if let first = others.first {
            let bounds = others.dropFirst().reduce(first.frame) { $0.union($1.frame) }
            origin = CGPoint(x: container == nil ? bounds.minX : origin.x, y: bounds.maxY + (container == nil ? 80 : gap))
        }
        arrange(&board, ids: ids, origin: origin)
        if let c = container {
            growMakingRoom(&board, group: c)
        }
    }

    /// グループを中身に合わせて広げ、広がった分だけ下・右の兄弟をずらす。祖先にも同じことをする。
    public static func growMakingRoom(_ board: inout Board, group id: String) {
        var cur: String? = id
        var seen: Set<String> = []
        while let gid = cur, !seen.contains(gid), let before = board.block(gid)?.frame {
            seen.insert(gid)
            grow(&board, group: gid)
            guard let after = board.block(gid)?.frame else { break }
            let dw = after.maxX - before.maxX, dh = after.maxY - before.maxY
            if dw > 0 || dh > 0 {
                for s in board.children(of: board.parentGroup(of: gid)?.id) where s.id != gid {
                    let f = s.frame
                    if dh > 0, f.minY >= before.maxY - 1, f.maxX > after.minX, f.minX < after.maxX {
                        shift(&board, s.id, dx: 0, dy: dh)
                    } else if dw > 0, f.minX >= before.maxX - 1, f.maxY > after.minY, f.minY < after.maxY {
                        shift(&board, s.id, dx: dw, dy: 0)
                    }
                }
            }
            cur = board.parentGroup(of: gid)?.id
        }
    }

    /// 兄弟 ids を origin から並べる。グループは中身も並べてから大きさを決める。
    public static func arrange(_ board: inout Board, ids: [String], origin: CGPoint) {
        // 1. グループの中身を並べて大きさを確定する
        for id in ids {
            guard let g = board.block(id), g.isGroup else { continue }
            arrange(&board, ids: board.children(of: id).map(\.id), origin: contentOrigin(of: g))
            fit(&board, group: id)
        }
        // 2. 兄弟どうしの相対位置
        let rel = relativePositions(board, ids)
        // 3. 中身ごと平行移動
        for id in ids {
            guard let b = board.block(id), let r = rel[id] else { continue }
            shift(&board, id, dx: origin.x + r.x - b.x, dy: origin.y + r.y - b.y)
        }
    }

    // MARK: - 内部

    static func contentOrigin(of g: Block) -> CGPoint {
        CGPoint(x: g.x + padding, y: g.y + padding + titleBand)
    }

    /// id とその子孫を動かす
    static func shift(_ board: inout Board, _ id: String, dx: Double, dy: Double) {
        guard dx != 0 || dy != 0 else { return }
        for target in [id] + board.descendants(of: id).map(\.id) {
            if let i = board.index(of: target) {
                board.blocks[i].x = (board.blocks[i].x + dx).rounded()
                board.blocks[i].y = (board.blocks[i].y + dy).rounded()
            }
        }
    }

    /// 枠を中身にぴったり合わせる（中身は contentOrigin から並んでいる前提）
    static func fit(_ board: inout Board, group id: String) {
        guard let i = board.index(of: id) else { return }
        let kids = board.children(of: id)
        guard let first = kids.first else {
            board.blocks[i].width = max(board.blocks[i].width, emptyGroup.width)
            board.blocks[i].height = max(board.blocks[i].height, emptyGroup.height)
            return
        }
        let bounds = kids.dropFirst().reduce(first.frame) { $0.union($1.frame) }
        board.blocks[i].width = max(160, (bounds.maxX + padding - board.blocks[i].x).rounded())
        board.blocks[i].height = max(100, (bounds.maxY + padding - board.blocks[i].y).rounded())
    }

    /// 中身がはみ出していれば枠を広げる（縮めない）
    static func grow(_ board: inout Board, group id: String) {
        guard let i = board.index(of: id) else { return }
        let kids = board.children(of: id)
        guard let first = kids.first else { return }
        let bounds = kids.dropFirst().reduce(first.frame) { $0.union($1.frame) }
        board.blocks[i].width = max(board.blocks[i].width, (bounds.maxX + padding - board.blocks[i].x).rounded())
        board.blocks[i].height = max(board.blocks[i].height, (bounds.maxY + padding - board.blocks[i].y).rounded())
    }

    static func growAncestors(_ board: inout Board, of id: String) {
        var cur = board.parentGroup(of: id)
        var seen: Set<String> = []
        while let g = cur, !seen.contains(g.id) {
            seen.insert(g.id)
            grow(&board, group: g.id)
            cur = board.parentGroup(of: g.id)
        }
    }

    /// 兄弟の相対位置（左上 (0,0) 基準）
    static func relativePositions(_ board: Board, _ ids: [String]) -> [String: CGPoint] {
        let set = Set(ids)
        let sizes = Dictionary(ids.compactMap { id in board.block(id).map { (id, CGSize(width: $0.width, height: $0.height)) } },
                               uniquingKeysWith: { a, _ in a })
        let ids = ids.filter { sizes[$0] != nil }

        // 子孫の矢印を、この階層の兄弟の間の矢印に持ち上げる
        func lift(_ id: String) -> String? {
            var cur: String? = id
            var seen: Set<String> = []
            while let c = cur, !seen.contains(c) {
                if set.contains(c) { return c }
                seen.insert(c)
                cur = board.parentGroup(of: c)?.id
            }
            return nil
        }
        var succ: [String: [String]] = [:]
        for e in board.edges {
            if let a = lift(e.from), let b = lift(e.to), a != b, !(succ[a]?.contains(b) ?? false) {
                succ[a, default: []].append(b)
            }
        }

        if succ.isEmpty {
            return grid(ids, sizes)
        }
        return layered(ids, sizes, succ)
    }

    static func grid(_ ids: [String], _ sizes: [String: CGSize]) -> [String: CGPoint] {
        let n = ids.count
        guard n > 0 else { return [:] }
        let cols = n <= 4 ? n : Int(Double(n).squareRoot().rounded(.up))
        var colWidths = [Double](repeating: 0, count: cols)
        var rowHeights = [Double](repeating: 0, count: (n + cols - 1) / cols)
        for (k, id) in ids.enumerated() {
            colWidths[k % cols] = max(colWidths[k % cols], sizes[id]!.width)
            rowHeights[k / cols] = max(rowHeights[k / cols], sizes[id]!.height)
        }
        var result: [String: CGPoint] = [:]
        for (k, id) in ids.enumerated() {
            let x = colWidths[..<(k % cols)].reduce(0, +) + Double(k % cols) * gap
            let y = rowHeights[..<(k / cols)].reduce(0, +) + Double(k / cols) * gap
            result[id] = CGPoint(x: x, y: y)
        }
        return result
    }

    static func layered(_ ids: [String], _ sizes: [String: CGSize], _ succ: [String: [String]]) -> [String: CGPoint] {
        // 循環は DFS で見つけた逆向きの辺を無視して層を決める（最長経路）
        var visiting: Set<String> = [], done: Set<String> = []
        var post: [String] = []
        func dfs(_ n: String) {
            visiting.insert(n)
            for m in succ[n] ?? [] where !visiting.contains(m) && !done.contains(m) { dfs(m) }
            visiting.remove(n)
            done.insert(n)
            post.append(n)
        }
        for id in ids where !done.contains(id) { dfs(id) }
        let topo = Array(post.reversed())
        let rank = Dictionary(uniqueKeysWithValues: topo.enumerated().map { ($1, $0) })
        var layer: [String: Int] = [:]
        for n in topo {
            let l = layer[n] ?? 0
            layer[n] = l
            for m in succ[n] ?? [] where rank[m]! > rank[n]! {
                layer[m] = max(layer[m] ?? 0, l + 1)
            }
        }

        let layerCount = (layer.values.max() ?? 0) + 1
        var columns = [[String]](repeating: [], count: layerCount)
        for id in ids { columns[layer[id] ?? 0].append(id) }   // 層の中は元の順
        let widths = columns.map { $0.map { sizes[$0]!.width }.max() ?? 0 }
        let heights = columns.map { col in col.map { sizes[$0]!.height }.reduce(0, +) + Double(max(0, col.count - 1)) * gap }
        let tallest = heights.max() ?? 0

        var result: [String: CGPoint] = [:]
        var x = 0.0
        for (c, col) in columns.enumerated() {
            var y = (tallest - heights[c]) / 2   // 列を縦方向に中央寄せ
            for id in col {
                result[id] = CGPoint(x: x, y: y.rounded())
                y += sizes[id]!.height + gap
            }
            x += widths[c] + layerGap
        }
        return result
    }
}
