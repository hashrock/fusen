import Foundation
import FusenCore

// 最小限の MCP（stdio / 改行区切り JSON-RPC 2.0）サーバー。`fusen mcp` で起動する。
// ボードJSONを直接編集し、起動中のアプリはファイル監視で変更を取り込む。
enum MCPServer {
    static func run(store: BoardStore) -> Never {
        while let line = readLine() {
            guard !line.isEmpty,
                  let obj = try? JSONSerialization.jsonObject(with: Data(line.utf8)),
                  let msg = obj as? [String: Any]
            else { continue }
            handle(msg, store: store)
        }
        exit(0)
    }

    private static func handle(_ msg: [String: Any], store: BoardStore) {
        let method = msg["method"] as? String ?? ""
        let params = msg["params"] as? [String: Any] ?? [:]
        guard let id = msg["id"] else { return } // 通知には返信しない

        switch method {
        case "initialize":
            reply(id, result: [
                "protocolVersion": params["protocolVersion"] as? String ?? "2025-06-18",
                "capabilities": ["tools": [String: Any]()],
                "serverInfo": ["name": "fusen", "version": fusenVersion],
                "instructions": """
                Fusen は付箋つきブロック図エディタ。ボードはブロック（付箋）と接続（矢印）からなる。
                編集の前に read_board で現在の内容とIDを確認すること。座標はボード上の左上基準（px）。
                pinned=true のブロックは本人のデスクトップに付箋として表示される。頼まれたときだけ pin する。
                詳しい使い方は `fusen --skill`。
                """,
            ])
        case "ping":
            reply(id, result: [:])
        case "tools/list":
            reply(id, result: ["tools": Tools.definitions])
        case "tools/call":
            let name = params["name"] as? String ?? ""
            let args = Args(raw: params["arguments"] as? [String: Any] ?? [:])
            do {
                let text = try Tools.call(name, args, store: store)
                reply(id, result: ["content": [["type": "text", "text": text]]])
            } catch {
                let message = (error as? LocalizedError)?.errorDescription ?? "\(error)"
                reply(id, result: ["content": [["type": "text", "text": message]], "isError": true])
            }
        default:
            write(["jsonrpc": "2.0", "id": id, "error": ["code": -32601, "message": "Method not found: \(method)"]])
        }
    }

    private static func reply(_ id: Any, result: [String: Any]) {
        write(["jsonrpc": "2.0", "id": id, "result": result])
    }

    private static func write(_ object: [String: Any]) {
        guard let data = try? JSONSerialization.data(withJSONObject: object, options: [.withoutEscapingSlashes]) else { return }
        FileHandle.standardOutput.write(data)
        FileHandle.standardOutput.write(Data("\n".utf8))
    }
}
