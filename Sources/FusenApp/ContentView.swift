import FusenCore
import SwiftUI

struct ContentView: View {
    @Bindable var model: BoardModel
    @State private var linkInput = ""

    var body: some View {
        BoardCanvas(model: model)
            .navigationTitle(model.board.name)
            .toolbar {
                ToolbarItem {
                    Button { model.addBlockAtCenter() } label: {
                        Label("ブロック追加", systemImage: "plus.square")
                    }
                    .help("ブロック追加（⌘N）")
                }
            }
            .alert(
                promptTitle,
                isPresented: Binding(
                    get: { model.linkPrompt != nil },
                    set: { if !$0 { model.linkPrompt = nil } }
                )
            ) {
                TextField(promptPlaceholder, text: $linkInput)
                Button("追加") {
                    if let p = model.linkPrompt {
                        model.addLink(to: p.blockID, kind: p.kind, target: linkInput)
                    }
                    linkInput = ""
                }
                Button("キャンセル", role: .cancel) { linkInput = "" }
            }
    }

    private var promptTitle: String {
        switch model.linkPrompt?.kind {
        case .github: return "GitHub Issue / PR を紐付け"
        case .herdr: return "herdr のターミナルを紐付け"
        default: return "URL を紐付け"
        }
    }

    private var promptPlaceholder: String {
        switch model.linkPrompt?.kind {
        case .github: return "owner/repo#123 または URL"
        case .herdr: return "ターミナル名 / ID"
        default: return "https://…"
        }
    }
}
