import AppKit
import Combine
import Foundation
import SwiftUI

enum WhiteboardMode: String, Codable, CaseIterable, Identifiable {
    case text
    case draw

    var id: Self { self }

    var title: String {
        switch self {
        case .text: return "文字"
        case .draw: return "涂鸦"
        }
    }

    var symbol: String {
        switch self {
        case .text: return "doc.text"
        case .draw: return "scribble"
        }
    }
}

enum WhiteboardDrawTool: String, CaseIterable, Identifiable {
    case pen
    case eraser

    var id: Self { self }
}

enum WhiteboardStrokeColor: String, Codable, CaseIterable, Identifiable {
    case snow
    case sky
    case mint
    case amber
    case coral
    case lavender

    var id: Self { self }

    var label: String {
        switch self {
        case .snow: return "白色"
        case .sky: return "天蓝"
        case .mint: return "薄荷绿"
        case .amber: return "琥珀黄"
        case .coral: return "珊瑚红"
        case .lavender: return "薰衣草紫"
        }
    }

    var color: Color {
        switch self {
        case .snow: return Color(red: 0.94, green: 0.96, blue: 0.99)
        case .sky: return Color(red: 0.42, green: 0.76, blue: 1.00)
        case .mint: return Color(red: 0.36, green: 0.89, blue: 0.67)
        case .amber: return Color(red: 0.99, green: 0.80, blue: 0.40)
        case .coral: return Color(red: 1.00, green: 0.48, blue: 0.48)
        case .lavender: return Color(red: 0.78, green: 0.63, blue: 1.00)
        }
    }

    var nsColor: NSColor {
        switch self {
        case .snow: return NSColor(red: 0.94, green: 0.96, blue: 0.99, alpha: 1)
        case .sky: return NSColor(red: 0.42, green: 0.76, blue: 1.00, alpha: 1)
        case .mint: return NSColor(red: 0.36, green: 0.89, blue: 0.67, alpha: 1)
        case .amber: return NSColor(red: 0.99, green: 0.80, blue: 0.40, alpha: 1)
        case .coral: return NSColor(red: 1.00, green: 0.48, blue: 0.48, alpha: 1)
        case .lavender: return NSColor(red: 0.78, green: 0.63, blue: 1.00, alpha: 1)
        }
    }
}

struct WhiteboardPoint: Codable, Hashable {
    var x: CGFloat
    var y: CGFloat

    init(x: CGFloat, y: CGFloat) {
        self.x = x
        self.y = y
    }

    init(_ point: CGPoint) {
        self.x = point.x
        self.y = point.y
    }

    var cgPoint: CGPoint { CGPoint(x: x, y: y) }
}

struct WhiteboardStroke: Identifiable, Codable, Hashable {
    let id: UUID
    var points: [WhiteboardPoint]
    var color: WhiteboardStrokeColor
    var lineWidth: CGFloat

    init(
        id: UUID = UUID(),
        points: [WhiteboardPoint],
        color: WhiteboardStrokeColor,
        lineWidth: CGFloat
    ) {
        self.id = id
        self.points = points
        self.color = color
        self.lineWidth = lineWidth
    }

    func intersects(point: CGPoint, radius: CGFloat) -> Bool {
        guard !points.isEmpty else { return false }
        let threshold = radius + lineWidth * 0.5
        let thresholdSq = threshold * threshold
        if points.count == 1 {
            let p = points[0].cgPoint
            let dx = p.x - point.x
            let dy = p.y - point.y
            return dx * dx + dy * dy <= thresholdSq
        }
        for i in 0..<(points.count - 1) {
            let a = points[i].cgPoint
            let b = points[i + 1].cgPoint
            if Self.distanceSquared(from: point, toSegmentA: a, b: b) <= thresholdSq {
                return true
            }
        }
        return false
    }

    private static func distanceSquared(from p: CGPoint, toSegmentA a: CGPoint, b: CGPoint) -> CGFloat {
        let abx = b.x - a.x
        let aby = b.y - a.y
        let lengthSq = abx * abx + aby * aby
        guard lengthSq > 0.0001 else {
            let dx = p.x - a.x
            let dy = p.y - a.y
            return dx * dx + dy * dy
        }
        let t = max(0, min(1, ((p.x - a.x) * abx + (p.y - a.y) * aby) / lengthSq))
        let projX = a.x + t * abx
        let projY = a.y + t * aby
        let dx = p.x - projX
        let dy = p.y - projY
        return dx * dx + dy * dy
    }
}

struct WhiteboardPage: Identifiable, Codable, Equatable {
    let id: UUID
    var text: String
    var strokes: [WhiteboardStroke]
    var mode: WhiteboardMode
    let createdAt: Date
    var updatedAt: Date

    init(
        id: UUID = UUID(),
        text: String = "",
        strokes: [WhiteboardStroke] = [],
        mode: WhiteboardMode = .text,
        createdAt: Date = Date(),
        updatedAt: Date = Date()
    ) {
        self.id = id
        self.text = text
        self.strokes = strokes
        self.mode = mode
        self.createdAt = createdAt
        self.updatedAt = updatedAt
    }

    var hasText: Bool {
        !text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
    }

    var hasDrawing: Bool {
        !strokes.isEmpty
    }

    var isEmpty: Bool {
        !hasText && !hasDrawing
    }

    var previewTitle: String {
        if hasText {
            let firstNonEmptyLine = text
                .components(separatedBy: .newlines)
                .map { $0.trimmingCharacters(in: .whitespaces) }
                .first { !$0.isEmpty } ?? ""
            return firstNonEmptyLine
        }
        if hasDrawing {
            return "涂鸦画板（\(strokes.count) 笔）"
        }
        return "空白白板"
    }

    var previewSnippet: String {
        let lines = text
            .components(separatedBy: .newlines)
            .map { $0.trimmingCharacters(in: .whitespaces) }
            .filter { !$0.isEmpty }
        if lines.count >= 2 {
            return lines.dropFirst().prefix(2).joined(separator: " ")
        }
        return ""
    }

    var contentBadgeText: String {
        switch (hasText, hasDrawing) {
        case (true, true): return "文字 · 涂鸦"
        case (true, false): return "文字"
        case (false, true): return "涂鸦"
        case (false, false): return "空白"
        }
    }

    func matches(_ query: String) -> Bool {
        let key = query.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !key.isEmpty else { return true }
        if text.localizedCaseInsensitiveContains(key) { return true }
        if contentBadgeText.localizedCaseInsensitiveContains(key) { return true }
        if hasDrawing && ("涂鸦 draw sketch".localizedCaseInsensitiveContains(key)) { return true }
        return false
    }
}

private struct WhiteboardPersistedState: Codable {
    var currentPage: WhiteboardPage
    var history: [WhiteboardPage]
    var isMonospacedText: Bool?
}

@MainActor
final class WhiteboardStore: ObservableObject {
    @Published var currentPage: WhiteboardPage
    @Published private(set) var history: [WhiteboardPage] = []
    @Published var activeHistoryID: UUID?
    @Published var isDrawerOpen: Bool = false
    @Published var isMonospacedText: Bool = false {
        didSet { scheduleSave() }
    }

    // Drawing tool state
    @Published var drawTool: WhiteboardDrawTool = .pen
    @Published var strokeColor: WhiteboardStrokeColor = .snow
    @Published var strokeWidth: CGFloat = 3.5

    // Feedback state
    @Published private(set) var toastMessage: String?
    @Published private(set) var copiedFeedback = false

    // Stroke undo / redo stacks for current page
    private var strokeUndoStack: [[WhiteboardStroke]] = []
    private var strokeRedoStack: [[WhiteboardStroke]] = []
    private let maxUndoSteps = 50
    private let maxHistoryCount = 100

    private let persistenceURL: URL?
    private var saveTask: Task<Void, Never>?
    private var toastTask: Task<Void, Never>?
    private var copyFeedbackTask: Task<Void, Never>?

    init(persistenceURL: URL? = WhiteboardStore.defaultPersistenceURL) {
        self.persistenceURL = persistenceURL
        self.currentPage = WhiteboardPage()
        loadPersistedState()
    }

    var canUndoStroke: Bool { !strokeUndoStack.isEmpty }
    var canRedoStroke: Bool { !strokeRedoStack.isEmpty }

    func filteredHistory(for query: String?) -> [WhiteboardPage] {
        guard let query, !query.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else {
            return history
        }
        return history.filter { $0.matches(query) }
    }

    func setMode(_ mode: WhiteboardMode) {
        guard currentPage.mode != mode else { return }
        currentPage.mode = mode
        currentPage.updatedAt = Date()
        scheduleSave()
    }

    func updateText(_ newText: String) {
        guard currentPage.text != newText else { return }
        currentPage.text = newText
        currentPage.updatedAt = Date()
        syncActiveHistoryIfNeeded()
        scheduleSave()
    }

    func appendStroke(_ stroke: WhiteboardStroke) {
        guard !stroke.points.isEmpty else { return }
        pushUndoSnapshot()
        currentPage.strokes.append(stroke)
        currentPage.updatedAt = Date()
        syncActiveHistoryIfNeeded()
        scheduleSave()
    }

    func eraseStrokes(at point: CGPoint, radius: CGFloat = 14) {
        let indicesToRemove = currentPage.strokes.enumerated().compactMap { idx, stroke in
            stroke.intersects(point: point, radius: radius) ? idx : nil
        }
        guard !indicesToRemove.isEmpty else { return }
        pushUndoSnapshot()
        for idx in indicesToRemove.reversed() {
            currentPage.strokes.remove(at: idx)
        }
        currentPage.updatedAt = Date()
        syncActiveHistoryIfNeeded()
        scheduleSave()
    }

    func undoStroke() {
        guard let previous = strokeUndoStack.popLast() else { return }
        strokeRedoStack.append(currentPage.strokes)
        currentPage.strokes = previous
        currentPage.updatedAt = Date()
        syncActiveHistoryIfNeeded()
        scheduleSave()
    }

    func redoStroke() {
        guard let next = strokeRedoStack.popLast() else { return }
        strokeUndoStack.append(currentPage.strokes)
        currentPage.strokes = next
        currentPage.updatedAt = Date()
        syncActiveHistoryIfNeeded()
        scheduleSave()
    }

    func clearDrawing() {
        guard !currentPage.strokes.isEmpty else { return }
        pushUndoSnapshot()
        currentPage.strokes.removeAll()
        currentPage.updatedAt = Date()
        syncActiveHistoryIfNeeded()
        scheduleSave()
    }

    /// Saves the current non-empty board into history and starts a fresh blank board.
    @discardableResult
    func refreshAndArchive() -> Bool {
        let keepMode = currentPage.mode
        guard !currentPage.isEmpty else {
            showToast("当前白板已是空白")
            return false
        }

        archiveCurrentPage()
        currentPage = WhiteboardPage(mode: keepMode)
        activeHistoryID = nil
        strokeUndoStack.removeAll()
        strokeRedoStack.removeAll()
        persistImmediately()
        showToast("已保存到历史并刷新")
        return true
    }

    /// Loads a history page into the active canvas. If the current unsaved draft has content,
    /// archives it first so nothing is lost.
    func selectHistory(_ page: WhiteboardPage) {
        if activeHistoryID == page.id {
            return
        }
        if !currentPage.isEmpty {
            archiveCurrentPage()
        }
        currentPage = page
        activeHistoryID = page.id
        strokeUndoStack.removeAll()
        strokeRedoStack.removeAll()
        persistImmediately()
    }

    func deleteHistory(_ page: WhiteboardPage) {
        history.removeAll { $0.id == page.id }
        if activeHistoryID == page.id {
            activeHistoryID = nil
        }
        persistImmediately()
    }

    func clearAllHistory() {
        history.removeAll()
        activeHistoryID = nil
        persistImmediately()
    }

    func copyCurrentContent(canvasSize: CGSize = CGSize(width: 720, height: 420)) {
        switch currentPage.mode {
        case .text:
            guard !currentPage.text.isEmpty else {
                showToast("暂无可复制的文字")
                return
            }
            NSPasteboard.general.clearContents()
            guard NSPasteboard.general.setString(currentPage.text, forType: .string) else { return }
            triggerCopyFeedback("已复制文字")
        case .draw:
            guard !currentPage.strokes.isEmpty else {
                showToast("暂无可复制的涂鸦")
                return
            }
            guard let pngData = renderDrawingPNG(strokes: currentPage.strokes, size: canvasSize) else { return }
            NSPasteboard.general.clearContents()
            guard NSPasteboard.general.setData(pngData, forType: .png) else { return }
            triggerCopyFeedback("已复制涂鸦图片")
        }
    }

    func copyHistoryItem(_ page: WhiteboardPage) {
        if page.hasText {
            NSPasteboard.general.clearContents()
            if NSPasteboard.general.setString(page.text, forType: .string) {
                showToast("已复制历史文字")
            }
        } else if page.hasDrawing, let data = renderDrawingPNG(strokes: page.strokes, size: CGSize(width: 720, height: 420)) {
            NSPasteboard.general.clearContents()
            if NSPasteboard.general.setData(data, forType: .png) {
                showToast("已复制历史涂鸦")
            }
        }
    }

    func pasteFromClipboardIntoText() {
        guard let str = NSPasteboard.general.string(forType: .string), !str.isEmpty else {
            showToast("剪贴板中没有文字")
            return
        }
        if currentPage.text.isEmpty {
            updateText(str)
        } else {
            let separator = currentPage.text.hasSuffix("\n") ? "" : "\n"
            updateText(currentPage.text + separator + str)
        }
        currentPage.mode = .text
        showToast("已粘贴剪贴板文字")
    }

    private func archiveCurrentPage() {
        var snapshot = currentPage
        snapshot.updatedAt = Date()
        if let activeID = activeHistoryID,
           let existingIndex = history.firstIndex(where: { $0.id == activeID }) {
            history.remove(at: existingIndex)
            history.insert(snapshot, at: 0)
        } else {
            history.insert(snapshot, at: 0)
        }
        if history.count > maxHistoryCount {
            history.removeLast(history.count - maxHistoryCount)
        }
    }

    private func syncActiveHistoryIfNeeded() {
        guard let activeID = activeHistoryID,
              let index = history.firstIndex(where: { $0.id == activeID }) else { return }
        history[index] = currentPage
    }

    private func pushUndoSnapshot() {
        strokeUndoStack.append(currentPage.strokes)
        if strokeUndoStack.count > maxUndoSteps {
            strokeUndoStack.removeFirst(strokeUndoStack.count - maxUndoSteps)
        }
        strokeRedoStack.removeAll()
    }

    private func triggerCopyFeedback(_ message: String) {
        copyFeedbackTask?.cancel()
        copiedFeedback = true
        showToast(message)
        copyFeedbackTask = Task { [weak self] in
            do { try await Task.sleep(for: .seconds(1.5)) } catch { return }
            self?.copiedFeedback = false
        }
    }

    func showToast(_ message: String) {
        toastTask?.cancel()
        toastMessage = message
        toastTask = Task { [weak self] in
            do { try await Task.sleep(for: .seconds(1.8)) } catch { return }
            self?.toastMessage = nil
        }
    }

    private func scheduleSave() {
        saveTask?.cancel()
        saveTask = Task { [weak self] in
            do { try await Task.sleep(for: .milliseconds(300)) } catch { return }
            self?.persistImmediately()
        }
    }

    func persistImmediately() {
        saveTask?.cancel()
        guard let persistenceURL else { return }
        let state = WhiteboardPersistedState(
            currentPage: currentPage,
            history: history,
            isMonospacedText: isMonospacedText
        )
        guard let data = try? JSONEncoder().encode(state) else { return }
        do {
            try FileManager.default.createDirectory(at: persistenceURL.deletingLastPathComponent(), withIntermediateDirectories: true)
            try data.write(to: persistenceURL, options: .atomic)
        } catch {
            // Disk I/O failure should never disrupt the whiteboard UX.
        }
    }

    private func loadPersistedState() {
        guard let persistenceURL,
              let data = try? Data(contentsOf: persistenceURL),
              let state = try? JSONDecoder().decode(WhiteboardPersistedState.self, from: data) else { return }
        currentPage = state.currentPage
        history = state.history.sorted { $0.updatedAt > $1.updatedAt }
        isMonospacedText = state.isMonospacedText ?? false
    }

    private func renderDrawingPNG(strokes: [WhiteboardStroke], size: CGSize) -> Data? {
        let width = max(Int(size.width), 320)
        let height = max(Int(size.height), 240)
        guard let rep = NSBitmapImageRep(
            bitmapDataPlanes: nil,
            pixelsWide: width * 2,
            pixelsHigh: height * 2,
            bitsPerSample: 8,
            samplesPerPixel: 4,
            hasAlpha: true,
            isPlanar: false,
            colorSpaceName: .deviceRGB,
            bytesPerRow: 0,
            bitsPerPixel: 0
        ) else { return nil }
        rep.size = NSSize(width: width, height: height)

        NSGraphicsContext.saveGraphicsState()
        guard let context = NSGraphicsContext(bitmapImageRep: rep) else {
            NSGraphicsContext.restoreGraphicsState()
            return nil
        }
        NSGraphicsContext.current = context
        let cg = context.cgContext
        cg.setFillColor(NSColor(red: 0.06, green: 0.065, blue: 0.085, alpha: 1).cgColor)
        cg.fill(CGRect(x: 0, y: 0, width: width, height: height))

        // Flip Y for SwiftUI top-left coordinate system
        cg.translateBy(x: 0, y: CGFloat(height))
        cg.scaleBy(x: 1, y: -1)
        cg.setLineCap(.round)
        cg.setLineJoin(.round)

        for stroke in strokes where !stroke.points.isEmpty {
            cg.setStrokeColor(stroke.color.nsColor.cgColor)
            cg.setFillColor(stroke.color.nsColor.cgColor)
            cg.setLineWidth(stroke.lineWidth)
            if stroke.points.count == 1 {
                let p = stroke.points[0].cgPoint
                let r = stroke.lineWidth * 0.5
                cg.fillEllipse(in: CGRect(x: p.x - r, y: p.y - r, width: r * 2, height: r * 2))
            } else {
                cg.beginPath()
                cg.move(to: stroke.points[0].cgPoint)
                for i in 1..<stroke.points.count {
                    let prev = stroke.points[i - 1].cgPoint
                    let curr = stroke.points[i].cgPoint
                    let mid = CGPoint(x: (prev.x + curr.x) * 0.5, y: (prev.y + curr.y) * 0.5)
                    cg.addQuadCurve(to: mid, control: prev)
                }
                if let last = stroke.points.last?.cgPoint {
                    cg.addLine(to: last)
                }
                cg.strokePath()
            }
        }

        NSGraphicsContext.restoreGraphicsState()
        return rep.representation(using: .png, properties: [:])
    }

    static func relativeTimestamp(for date: Date, now: Date = Date()) -> String {
        let interval = now.timeIntervalSince(date)
        if interval < 60 { return "刚刚" }
        if interval < 3600 { return "\(Int(interval / 60)) 分钟前" }
        let calendar = Calendar.current
        if calendar.isDateInToday(date) {
            return "今天 " + timeFormatter.string(from: date)
        }
        if calendar.isDateInYesterday(date) {
            return "昨天 " + timeFormatter.string(from: date)
        }
        return dateFormatter.string(from: date)
    }

    private static let timeFormatter: DateFormatter = {
        let f = DateFormatter()
        f.dateFormat = "HH:mm"
        return f
    }()

    private static let dateFormatter: DateFormatter = {
        let f = DateFormatter()
        f.dateFormat = "MM/dd HH:mm"
        return f
    }()

    nonisolated private static var defaultPersistenceURL: URL? {
        guard let base = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask).first else { return nil }
        return base.appendingPathComponent("PersonalAssistant", isDirectory: true)
            .appendingPathComponent("whiteboard.json")
    }
}
