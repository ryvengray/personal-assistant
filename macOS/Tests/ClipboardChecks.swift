import AppKit

@main
struct ClipboardChecks {
    @MainActor static func main() {
        _ = NSApplication.shared
        let pasteboard = NSPasteboard.withUniqueName()
        let suiteName = "ClipboardChecks-\(UUID().uuidString)"
        let defaults = UserDefaults(suiteName: suiteName)!
        let persistenceURL = URL(fileURLWithPath: NSTemporaryDirectory())
            .appendingPathComponent("clipboard-check-\(UUID().uuidString).json")
        defer {
            try? FileManager.default.removeItem(at: persistenceURL)
            defaults.removePersistentDomain(forName: suiteName)
        }
        let monitor = ClipboardMonitor(pasteboard: pasteboard, maximumEntries: 3, automaticallyMonitor: false,
                                       persistenceURL: persistenceURL, defaults: defaults)

        let fullText = "这是完整的长文本：" + String(repeating: "用于验证预览不会影响复制内容。", count: 30)
        pasteboard.clearContents()
        pasteboard.declareTypes([.string], owner: nil)
        guard pasteboard.setString(fullText, forType: .string) else {
            print("SKIP: clipboard service is unavailable in this command-line session")
            return
        }
        monitor.poll()

        guard let textEntry = monitor.entries.first, case .text(let capturedText) = textEntry.content else {
            preconditionFailure("Text clipboard entry was not captured")
        }
        precondition(capturedText == fullText, "Clipboard history must retain the full text")
        monitor.copy(textEntry)
        precondition(pasteboard.string(forType: .string) == fullText, "Copy must restore the full text, not its preview")

        // A small valid PNG payload. The monitor stores and restores original
        // bytes so non-text entries do not lose fidelity either.
        let png = Data(base64Encoded: "iVBORw0KGgoAAAANSUhEUgAAAAEAAAABCAYAAAAfFcSJAAAADUlEQVQIHWP4z8DwHwAFgAI/ScL9kwAAAABJRU5ErkJggg==")!
        pasteboard.clearContents()
        pasteboard.declareTypes([.png], owner: nil)
        pasteboard.setData(png, forType: .png)
        monitor.poll()

        guard let imageEntry = monitor.entries.first, case .image(let capturedImage, let type) = imageEntry.content else {
            preconditionFailure("Image clipboard entry was not captured")
        }
        precondition(type == .png && capturedImage == png, "PNG data must be kept intact")
        monitor.copy(imageEntry)
        precondition(pasteboard.data(forType: .png) == png, "Copy must restore the original PNG bytes")

        print("PASS: full text and PNG clipboard history/copy")
    }
}
