import Foundation
import FusenCore

// 最小限の MCP（stdio / 改行区切り JSON-RPC 2.0）サーバー。
// ボードJSONを直接編集し、起動中のアプリはファイル監視で変更を取り込む。

let store = BoardStore()

func write(_ object: [String: Any]) {
    guard let data = try? JSONSerialization.data(withJSONObject: object, options: [.withoutEscapingSlashes]) else { return }
    FileHandle.standardOutput.write(data)
    FileHandle.standardOutput.write(Data("\n".utf8))
}

func reply(_ id: Any, result: [String: Any]) {
    write(["jsonrpc": "2.0", "id": id, "result": result])
}

func replyError(_ id: Any, code: Int, message: String) {
    write(["jsonrpc": "2.0", "id": id, "error": ["code": code, "message": message]])
}

func handle(_ msg: [String: Any]) {
    let method = msg["method"] as? String ?? ""
    let params = msg["params"] as? [String: Any] ?? [:]
    guard let id = msg["id"] else { return } // 通知には返信しない

    switch method {
    case "initialize":
        reply(id, result: [
            "protocolVersion": params["protocolVersion"] as? String ?? "2025-06-18",
            "capabilities": ["tools": [String: Any]()],
            "serverInfo": ["name": "fusen", "version": "0.1.0"],
            "instructions": """
            Fusen は付箋つきブロック図エディタ。ボードはブロック（付箋）と接続（矢印）からなる。
            編集の前に read_board で現在の内容とIDを確認すること。座標はボード上の左上基準（px）。
            pinned=true のブロックはデスクトップに付箋として表示される。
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
            let text = try Tools.call(name, args)
            reply(id, result: ["content": [["type": "text", "text": text]]])
        } catch {
            let message = (error as? LocalizedError)?.errorDescription ?? "\(error)"
            reply(id, result: ["content": [["type": "text", "text": message]], "isError": true])
        }
    default:
        replyError(id, code: -32601, message: "Method not found: \(method)")
    }
}

while let line = readLine() {
    guard !line.isEmpty,
          let obj = try? JSONSerialization.jsonObject(with: Data(line.utf8)),
          let msg = obj as? [String: Any]
    else { continue }
    handle(msg)
}
