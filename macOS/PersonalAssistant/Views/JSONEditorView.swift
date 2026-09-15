import SwiftUI

struct JSONEditorView: View {
    @Environment(\.dismiss) private var dismiss
    @State private var text: String
    @State private var error: String?

    init(text: String) { _text = State(initialValue: text) }

    var body: some View {
        VStack(spacing: 0) {
            HStack { Text("JSON 查看与编辑").font(.headline); Spacer(); Button("美化") { prettify() }; Button("压缩") { compact() }; Button("关闭") { dismiss() } }
                .padding()
            Divider()
            TextEditor(text: $text).font(.system(.body, design: .monospaced)).padding(8)
        }
        .frame(minWidth: 720, minHeight: 520)
        .alert("JSON 格式不正确", isPresented: Binding(get: { error != nil }, set: { if !$0 { error = nil } })) { Button("好", role: .cancel) {} } message: { Text(error ?? "") }
    }

    private func prettify() { transform([.prettyPrinted, .sortedKeys]) }
    private func compact() { transform([]) }
    private func transform(_ options: JSONSerialization.WritingOptions) {
        do {
            let data = try JSONSerialization.jsonObject(with: Data(text.utf8))
            text = String(data: try JSONSerialization.data(withJSONObject: data, options: options), encoding: .utf8) ?? text
        } catch { self.error = error.localizedDescription }
    }
}
