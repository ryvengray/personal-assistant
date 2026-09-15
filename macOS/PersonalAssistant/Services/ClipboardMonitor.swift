import AppKit
import Combine

enum ClipboardContent: Identifiable, Codable {
    case text(String)
    case image(data: Data, type: NSPasteboard.PasteboardType)

    var id: String { fingerprint }

    var fingerprint: String {
        switch self {
        case .text(let text): return "text:\(text.hashValue):\(text.utf8.count)"
        case .image(let data, let type): return "image:\(type.rawValue):\(data.hashValue):\(data.count)"
        }
    }

    var preview: String {
        switch self {
        case .text(let text):
            return text.replacingOccurrences(of: "\\s+", with: " ", options: .regularExpression)
                .trimmingCharacters(in: .whitespacesAndNewlines)
        case .image: return "图片"
        }
    }

    var characterCount: Int? {
        if case .text(let text) = self { return text.count }
        return nil
    }

    func matches(_ query: String) -> Bool {
        switch self {
        case .text(let text):
            return text.localizedCaseInsensitiveContains(query)
        case .image(_, let type):
            return "图片 \(type.rawValue)".localizedCaseInsensitiveContains(query)
        }
    }

    var image: NSImage? {
        if case .image(let data, _) = self { return NSImage(data: data) }
        return nil
    }

    private enum CodingKeys: String, CodingKey { case kind, text, data, type }
    private enum Kind: String, Codable { case text, image }

    init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        switch try container.decode(Kind.self, forKey: .kind) {
        case .text:
            self = .text(try container.decode(String.self, forKey: .text))
        case .image:
            self = .image(
                data: try container.decode(Data.self, forKey: .data),
                type: .init(try container.decode(String.self, forKey: .type))
            )
        }
    }

    func encode(to encoder: Encoder) throws {
        var container = encoder.container(keyedBy: CodingKeys.self)
        switch self {
        case .text(let text):
            try container.encode(Kind.text, forKey: .kind)
            try container.encode(text, forKey: .text)
        case .image(let data, let type):
            try container.encode(Kind.image, forKey: .kind)
            try container.encode(data, forKey: .data)
            try container.encode(type.rawValue, forKey: .type)
        }
    }
}

struct ClipboardEntry: Identifiable, Codable {
    let id: UUID
    let content: ClipboardContent
    let capturedAt: Date

    init(id: UUID = UUID(), content: ClipboardContent, capturedAt: Date = Date()) {
        self.id = id
        self.content = content
        self.capturedAt = capturedAt
    }

    var preview: String { content.preview }
    var characterCount: Int? { content.characterCount }
    var isImage: Bool { if case .image = content { return true }; return false }
}

@MainActor
final class ClipboardMonitor: ObservableObject {
    @Published private(set) var entries: [ClipboardEntry] = []
    @Published private(set) var copiedEntryID: ClipboardEntry.ID?
    @Published var persistenceEnabled: Bool { didSet { updatePersistenceEnabled() } }
    @Published var retentionDays: Int { didSet { updateRetentionDays() } }
    @Published var maximumEntries: Int { didSet { updateMaximumEntries() } }

    private let pasteboard: NSPasteboard
    private var lastChangeCount: Int
    private var timer: Timer?
    private let persistenceURL: URL?
    private let defaults: UserDefaults

    private static let persistenceEnabledKey = "clipboardPersistenceEnabled"
    private static let retentionDaysKey = "clipboardRetentionDays"
    private static let maximumEntriesKey = "clipboardMaximumEntries"

    init(pasteboard: NSPasteboard = .general, maximumEntries: Int? = nil, automaticallyMonitor: Bool = true,
         persistenceURL: URL? = ClipboardMonitor.defaultPersistenceURL, defaults: UserDefaults = .standard) {
        self.pasteboard = pasteboard
        self.lastChangeCount = pasteboard.changeCount
        self.persistenceURL = persistenceURL
        self.defaults = defaults
        self.persistenceEnabled = defaults.object(forKey: Self.persistenceEnabledKey) as? Bool ?? true
        self.retentionDays = max(1, defaults.object(forKey: Self.retentionDaysKey) as? Int ?? 30)
        self.maximumEntries = max(1, maximumEntries ?? (defaults.object(forKey: Self.maximumEntriesKey) as? Int ?? 50))
        loadPersistedEntries()
        pruneEntries()
        persistEntries()
        captureCurrentContent()
        if automaticallyMonitor {
            timer = Timer.scheduledTimer(withTimeInterval: 0.35, repeats: true) { [weak self] _ in
                Task { @MainActor in self?.poll() }
            }
        }
    }

    deinit { timer?.invalidate() }

    func poll() {
        guard pasteboard.changeCount != lastChangeCount else { return }
        lastChangeCount = pasteboard.changeCount
        captureCurrentContent()
    }

    func copy(_ entry: ClipboardEntry) {
        pasteboard.clearContents()
        switch entry.content {
        case .text(let text):
            pasteboard.setString(text, forType: .string)
        case .image(let data, let type):
            pasteboard.setData(data, forType: type)
        }
        lastChangeCount = pasteboard.changeCount
        copiedEntryID = entry.id
        Task { [weak self] in
            do { try await Task.sleep(for: .seconds(1.35)) } catch { return }
            self?.copiedEntryID = nil
        }
    }

    func clearHistory() {
        entries.removeAll()
        if let persistenceURL { try? FileManager.default.removeItem(at: persistenceURL) }
    }

    private func captureCurrentContent() {
        let content: ClipboardContent?
        let imageTypes: [NSPasteboard.PasteboardType] = [
            .png,
            .tiff,
            .init("public.jpeg"),
            .init("com.compuserve.gif"),
            .init("public.heic")
        ]
        if let type = pasteboard.availableType(from: imageTypes),
                  let data = pasteboard.data(forType: type), !data.isEmpty {
            content = .image(data: data, type: type)
        } else if let text = pasteboard.string(forType: .string), !text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
            content = .text(text)
        } else {
            content = nil
        }
        guard let content, entries.first?.content.fingerprint != content.fingerprint else { return }
        entries.insert(.init(content: content, capturedAt: Date()), at: 0)
        pruneEntries()
        persistEntries()
    }

    private func updatePersistenceEnabled() {
        defaults.set(persistenceEnabled, forKey: Self.persistenceEnabledKey)
        if persistenceEnabled { persistEntries() }
        else if let persistenceURL { try? FileManager.default.removeItem(at: persistenceURL) }
    }

    private func updateRetentionDays() {
        let normalized = min(max(retentionDays, 1), 3650)
        if retentionDays != normalized {
            retentionDays = normalized
            return
        }
        defaults.set(retentionDays, forKey: Self.retentionDaysKey)
        pruneEntries()
        persistEntries()
    }

    private func updateMaximumEntries() {
        let normalized = min(max(maximumEntries, 1), 500)
        if maximumEntries != normalized {
            maximumEntries = normalized
            return
        }
        defaults.set(maximumEntries, forKey: Self.maximumEntriesKey)
        pruneEntries()
        persistEntries()
    }

    private func pruneEntries() {
        let earliest = Calendar.current.date(byAdding: .day, value: -retentionDays, to: Date()) ?? .distantPast
        entries.removeAll { $0.capturedAt < earliest }
        if entries.count > maximumEntries { entries.removeLast(entries.count - maximumEntries) }
    }

    private func loadPersistedEntries() {
        guard persistenceEnabled, let persistenceURL,
              let data = try? Data(contentsOf: persistenceURL),
              let decoded = try? JSONDecoder().decode([ClipboardEntry].self, from: data) else { return }
        entries = decoded.sorted { $0.capturedAt > $1.capturedAt }
    }

    private func persistEntries() {
        guard persistenceEnabled, let persistenceURL,
              let data = try? JSONEncoder().encode(entries) else { return }
        do {
            try FileManager.default.createDirectory(at: persistenceURL.deletingLastPathComponent(), withIntermediateDirectories: true)
            try data.write(to: persistenceURL, options: .atomic)
        } catch {
            // Clipboard capture should never disrupt the launcher if disk I/O fails.
        }
    }

    nonisolated private static var defaultPersistenceURL: URL? {
        guard let base = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask).first else { return nil }
        return base.appendingPathComponent("PersonalAssistant", isDirectory: true)
            .appendingPathComponent("clipboard-history.json")
    }
}
