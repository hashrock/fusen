import Foundation
import FusenCore

let fusenVersion = "0.1.0"
let store = BoardStore()

func fail(_ message: String) -> Never {
    FileHandle.standardError.write(Data("fusen: \(message)\n".utf8))
    exit(1)
}

/// `--key value` / `--key=value` / 値なし `--flag`（= true）を読む
struct Parsed {
    var positional: [String] = []
    var options: [String: String] = [:]

    /// CLI のオプション名 → ツール引数名
    static let aliases: [String: String] = [
        "board": "board", "text": "text", "color": "color",
        "x": "x", "y": "y", "w": "width", "width": "width", "h": "height", "height": "height",
        "pin": "pinned", "top": "always_on_top",
        "label": "label", "title": "title", "json": "json",
        "from-side": "from_side", "to-side": "to_side",
    ]

    init(_ args: ArraySlice<String>) {
        let args = Array(args)
        var i = 0
        while i < args.count {
            let a = args[i]
            if a.hasPrefix("--"), a.count > 2 {
                var key = String(a.dropFirst(2))
                var value = "true"
                if let eq = key.firstIndex(of: "=") {
                    value = String(key[key.index(after: eq)...])
                    key = String(key[..<eq])
                } else if i + 1 < args.count, !args[i + 1].hasPrefix("--") {
                    value = args[i + 1]
                    i += 1
                }
                guard let name = Parsed.aliases[key] else { fail("不明なオプション --\(key)（fusen --help）") }
                options[name] = value
            } else {
                positional.append(a)
            }
            i += 1
        }
    }

    func arg(_ i: Int, _ name: String) -> String {
        guard i < positional.count else { fail("\(name) を指定してください（fusen --help）") }
        return positional[i]
    }
}

func run(_ tool: String, _ p: Parsed, _ extra: [String: Any] = [:]) -> Never {
    var raw: [String: Any] = p.options
    raw.removeValue(forKey: "json")
    raw.merge(extra) { _, new in new }
    do {
        print(try Tools.call(tool, Args(raw: raw), store: store))
        exit(0)
    } catch {
        fail((error as? LocalizedError)?.errorDescription ?? "\(error)")
    }
}

func openApp() -> Never {
    let p = Process()
    p.executableURL = URL(fileURLWithPath: "/usr/bin/open")
    p.arguments = ["-b", "local.fusen"]
    p.standardError = FileHandle.nullDevice
    do { try p.run() } catch { fail("open を実行できません: \(error)") }
    p.waitUntilExit()
    if p.terminationStatus != 0 {
        fail("Fusen.app が見つかりません。scripts/bundle.sh でビルドして一度開いてください")
    }
    exit(0)
}

let argv = CommandLine.arguments.dropFirst()
let command = argv.first
let p = Parsed(argv.dropFirst())

switch command {
case nil:
    openApp()
case "--skill", "skill":
    print(skillText)
case "--help", "-h", "help":
    print(helpText)
case "--version", "-v", "version":
    print(fusenVersion)
case "mcp":
    MCPServer.run(store: store)
case "ls":
    run("list_boards", p)
case "show":
    run("read_board", p, ["format": p.options["json"] == "true" ? "json" : "outline"])
case "add":
    run("add_block", p, ["text": p.arg(0, "テキスト")])
case "set":
    run("update_block", p, ["id": p.arg(0, "ブロックID")])
case "rm":
    run("delete_block", p, ["id": p.arg(0, "ブロックID")])
case "connect":
    run("connect", p, ["from": p.arg(0, "始点ブロックID"), "to": p.arg(1, "終点ブロックID")])
case "disconnect":
    if p.positional.count >= 2 {
        run("disconnect", p, ["from": p.positional[0], "to": p.positional[1]])
    }
    run("disconnect", p, ["edge_id": p.arg(0, "接続ID")])
case "group":
    // fusen group <title> [block-id...]
    run("add_group", p, ["title": p.arg(0, "タイトル"), "block_ids": Array(p.positional.dropFirst())])
case "task":
    // fusen task add|done|undone|rm ...
    switch p.arg(0, "サブコマンド（add / done / undone / rm）") {
    case "add": run("add_task", p, ["block_id": p.arg(1, "ブロックID"), "text": p.arg(2, "タスク")])
    case "done": run("update_task", p, ["block_id": p.arg(1, "ブロックID"), "task_id": p.arg(2, "タスクID"), "done": true])
    case "undone": run("update_task", p, ["block_id": p.arg(1, "ブロックID"), "task_id": p.arg(2, "タスクID"), "done": false])
    case "rm": run("remove_task", p, ["block_id": p.arg(1, "ブロックID"), "task_id": p.arg(2, "タスクID")])
    case let other: fail("不明なサブコマンド task \(other)（add / done / undone / rm）")
    }
case "link":
    run("add_link", p, ["block_id": p.arg(0, "ブロックID"), "kind": p.arg(1, "種類"), "target": p.arg(2, "リンク先")])
case "unlink":
    run("remove_link", p, ["block_id": p.arg(0, "ブロックID"), "link_id": p.arg(1, "リンクID")])
case let other?:
    fail("不明なコマンド \(other)（fusen --help）")
}
