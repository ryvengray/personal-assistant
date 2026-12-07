import AppKit
import Carbon.HIToolbox
import Foundation

@main
struct WhiteboardChecks {
    @MainActor static func main() async throws {
        _ = NSApplication.shared

        // 1. Default shortcut check: option+b -> board
        precondition(ShortcutDefinition.defaultWhiteboard.keyCode == UInt32(kVK_ANSI_B), "Default whiteboard key must be B")
        precondition(ShortcutDefinition.defaultWhiteboard.modifiers == UInt32(optionKey), "Default whiteboard modifiers must be Option")
        precondition(ShortcutDefinition.defaultWhiteboard.prefill == "board", "Default whiteboard prefill must be board")
        precondition(ShortcutDefinition.defaultWhiteboard.displayText == "⌥B", "Display text must be ⌥B")

        let tempDir = URL(fileURLWithPath: NSTemporaryDirectory())
            .appendingPathComponent("whiteboard-check-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: tempDir, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: tempDir) }

        let persistenceURL = tempDir.appendingPathComponent("whiteboard.json")
        let wb = WhiteboardStore(persistenceURL: persistenceURL)

        // 2. Empty refresh should not create junk history
        precondition(!wb.refreshAndArchive(), "Refreshing an empty board should be a no-op")
        precondition(wb.history.isEmpty)

        // 3. Text mode edit + refresh saves to history & resets current page
        wb.updateText("SELECT * FROM orders WHERE id = 42;")
        precondition(wb.currentPage.hasText)
        precondition(wb.refreshAndArchive(), "Refreshing a non-empty board should archive it")
        precondition(wb.history.count == 1, "Expected 1 history item after first refresh")
        precondition(wb.history[0].text == "SELECT * FROM orders WHERE id = 42;")
        precondition(wb.currentPage.isEmpty, "Current page should be empty after refresh")
        precondition(wb.currentPage.mode == .text, "Mode should be preserved after refresh")

        // 4. Draw mode strokes, undo/redo, eraser, and refresh
        wb.setMode(.draw)
        let stroke1 = WhiteboardStroke(
            points: [WhiteboardPoint(x: 10, y: 10), WhiteboardPoint(x: 100, y: 10)],
            color: .sky,
            lineWidth: 4
        )
        let stroke2 = WhiteboardStroke(
            points: [WhiteboardPoint(x: 10, y: 80), WhiteboardPoint(x: 100, y: 80)],
            color: .mint,
            lineWidth: 4
        )
        wb.appendStroke(stroke1)
        wb.appendStroke(stroke2)
        precondition(wb.currentPage.strokes.count == 2)
        precondition(wb.canUndoStroke)

        wb.undoStroke()
        precondition(wb.currentPage.strokes.count == 1)
        precondition(wb.canRedoStroke)

        wb.redoStroke()
        precondition(wb.currentPage.strokes.count == 2)

        // Erase stroke1 near (50, 10)
        wb.eraseStrokes(at: CGPoint(x: 50, y: 10), radius: 12)
        precondition(wb.currentPage.strokes.count == 1 && wb.currentPage.strokes[0].id == stroke2.id)

        precondition(wb.refreshAndArchive(), "Refreshing drawing board should archive it")
        precondition(wb.history.count == 2)
        precondition(wb.history[0].hasDrawing && wb.history[0].strokes.count == 1)
        precondition(wb.currentPage.mode == .draw)

        // 5. Selecting history auto-saves current unsaved draft so nothing is lost
        wb.setMode(.text)
        wb.updateText("Unsaved draft before switching")
        let oldest = wb.history[1]
        wb.selectHistory(oldest)
        precondition(wb.history.count == 3, "Unsaved draft must be archived before loading selected history")
        precondition(wb.currentPage.id == oldest.id)
        precondition(wb.activeHistoryID == oldest.id)

        // 6. Filtering and deleting history
        precondition(wb.filteredHistory(for: "SELECT").count == 1)
        wb.deleteHistory(oldest)
        precondition(wb.history.count == 2)
        precondition(wb.activeHistoryID == nil)

        // 7. Persistence round-trip
        let reloaded = WhiteboardStore(persistenceURL: persistenceURL)
        precondition(reloaded.history.count == 2, "Reloaded history count mismatch: \(reloaded.history.count)")
        precondition(reloaded.currentPage.text == "SELECT * FROM orders WHERE id = 42;")

        // 8. AssistantStore routing for whiteboard tool
        let assistant = AssistantStore(registerShortcuts: false, whiteboard: wb)
        assistant.query = "board "
        precondition(assistant.isWhiteboardToolActive && assistant.hasResultPanel && assistant.results.isEmpty)
        assistant.query = "白板"
        precondition(assistant.results.contains { if case .tool(let t) = $0 { return t.kind == .whiteboard }; return false })

        print("PASS: whiteboard default shortcut, text & draw modes, undo/redo/eraser, refresh-archive, drawer history selection & deletion, persistence, and launcher routing")
    }
}
