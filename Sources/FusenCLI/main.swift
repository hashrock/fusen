import Foundation
import FusenCore

let fusenVersion = "0.7.0"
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
        "board": "board", "json": "json",
        "in": "in", "into": "into", "group": "group", "deep": "deep",
        "text": "text", "color": "color", "label": "label", "link": "link",
        "pin": "pinned", "top": "always_on_top", "done": "done",
        "at": "at", "size": "size", "sides": "sides", "card": "card",
        "project": "project", "slug": "slug",
        "due": "due", "start": "start", "started": "started",
        "todos": "todos", "title": "title",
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
    p.arguments = ["-b", "com.hashrock.fusen"]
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

/// 値なしで付けたオプション（--group など）は "true" になる
func flag(_ key: String) -> Bool { p.options[key] == "true" }

switch command {
case nil:
    openApp()
case "--skill", "skill":
    print(skillText)
case "--help", "-h", "help":
    print(helpText)
case "--version", "-v", "version":
    print(fusenVersion)
case "ls":
    run("list_boards", p)
case "show":
    run("read_board", p, ["format": flag("json") ? "json" : "outline"])
case "apply":
    // fusen apply [file|-]  アウトラインを反映（省略時は標準入力）
    let source = p.positional.first ?? "-"
    let text: String
    if source == "-" {
        text = String(decoding: FileHandle.standardInput.readDataToEndOfFile(), as: UTF8.self)
    } else {
        guard let t = try? String(contentsOfFile: (source as NSString).expandingTildeInPath, encoding: .utf8) else {
            fail("\(source) を読めません")
        }
        text = t
    }
    run("apply_outline", p, ["outline": text])
case "add":
    // --card <フォルダ> なら本文は task.json から
    run("add", p, p.options["card"] != nil ? [:] : ["text": p.arg(0, "テキスト")])
case "set":
    _ = p.arg(0, "対象の ID か名前")
    run("set", p, ["refs": p.positional])
case "rm":
    _ = p.arg(0, "対象の ID か名前")
    run("remove", p, ["refs": p.positional])
case "connect":
    run("connect", p, ["from": p.arg(0, "始点"), "to": p.arg(1, "終点")])
case "new":
    // fusen new work-note|space <ref>
    let what = p.arg(0, "work-note か space")
    run("new", p, ["what": what, "ref": p.arg(1, "対象の ID か名前")])
case "split":
    // fusen split <カード> --todos 2,3 --title "件名" [--slug s]
    run("split", p, ["ref": p.arg(0, "分けるカードの ID か名前")])
case "layout":
    run("layout", p, p.positional.first.map { ["ref": $0] } ?? [:])
case let other?:
    fail("不明なコマンド \(other)（fusen --help）")
}
