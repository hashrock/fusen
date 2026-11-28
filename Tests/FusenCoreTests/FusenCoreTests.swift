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
    #expect(board.blocks[0].width == 160)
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
