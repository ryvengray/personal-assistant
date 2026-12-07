import AppKit
import Combine
import Darwin
import Foundation
import SwiftUI

struct LocalScript: Identifiable, Codable, Hashable {
    let id: UUID
    var path: String
    let addedAt: Date
    var lastRunAt: Date?
    var lastExitCode: Int32?
    var isBuiltIn: Bool
    var summary: String?
    var keywords: [String]
    var builtInSource: String?

    private enum CodingKeys: String, CodingKey {
        case id, path, addedAt, lastRunAt, lastExitCode
    }

    init(
        id: UUID = UUID(),
        path: String,
        addedAt: Date = Date(),
        lastRunAt: Date? = nil,
        lastExitCode: Int32? = nil,
        isBuiltIn: Bool = false,
        summary: String? = nil,
        keywords: [String] = [],
        builtInSource: String? = nil
    ) {
        self.id = id
        self.path = isBuiltIn ? path : URL(fileURLWithPath: path).standardizedFileURL.path
        self.addedAt = addedAt
        self.lastRunAt = lastRunAt
        self.lastExitCode = lastExitCode
        self.isBuiltIn = isBuiltIn
        self.summary = summary
        self.keywords = keywords
        self.builtInSource = builtInSource
    }

    init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        id = try container.decode(UUID.self, forKey: .id)
        let rawPath = try container.decode(String.self, forKey: .path)
        path = URL(fileURLWithPath: rawPath).standardizedFileURL.path
        addedAt = try container.decode(Date.self, forKey: .addedAt)
        lastRunAt = try container.decodeIfPresent(Date.self, forKey: .lastRunAt)
        lastExitCode = try container.decodeIfPresent(Int32.self, forKey: .lastExitCode)
        isBuiltIn = false
        summary = nil
        keywords = []
        builtInSource = nil
    }

    var url: URL { URL(fileURLWithPath: path) }
    var fileName: String { url.lastPathComponent }
    var stem: String { url.deletingPathExtension().lastPathComponent }
    var displayTitle: String { isBuiltIn ? stem : fileName }
    var displayPath: String { (path as NSString).abbreviatingWithTildeInPath }
    var displaySubtitle: String { summary ?? displayPath }
    var fileExists: Bool { isBuiltIn || FileManager.default.fileExists(atPath: path) }

    func matchScore(_ query: String) -> Int? {
        let key = query.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        guard !key.isEmpty else { return nil }
        let lowerFileName = fileName.lowercased()
        let lowerStem = stem.lowercased()
        let lowerSubtitle = displaySubtitle.lowercased()
        let lowerKeywords = keywords.map { $0.lowercased() }
        if lowerFileName == key || lowerStem == key { return 0 }
        if lowerFileName.hasPrefix(key) || lowerStem.hasPrefix(key) || lowerKeywords.contains(key) { return 1 }
        if lowerFileName.contains(key) || lowerKeywords.contains(where: { $0.contains(key) }) { return 2 }
        if lowerSubtitle.contains(key) || displayPath.lowercased().contains(key) { return 3 }
        return nil
    }
}

enum ScriptLogStream: String, Equatable {
    case command
    case stdout
    case stderr
    case statusSuccess
    case statusFailure
    case statusStopped
}

enum ScriptLogLevel: Equatable {
    case normal
    case info
    case success
    case warning
    case error
    case debug
    case meta

    var accentColor: Color {
        switch self {
        case .normal: return Color.white.opacity(0.14)
        case .info: return Color(red: 0.44, green: 0.74, blue: 1.0)
        case .success: return Color(red: 0.34, green: 0.87, blue: 0.65)
        case .warning: return Color(red: 0.97, green: 0.78, blue: 0.42)
        case .error: return Color(red: 1.0, green: 0.46, blue: 0.46)
        case .debug: return Color(red: 0.56, green: 0.61, blue: 0.68)
        case .meta: return Color(red: 0.36, green: 0.84, blue: 0.89)
        }
    }

    var textColor: Color {
        switch self {
        case .normal: return Color(red: 0.90, green: 0.93, blue: 0.96)
        case .info: return Color(red: 0.53, green: 0.79, blue: 1.0)
        case .success: return Color(red: 0.39, green: 0.90, blue: 0.68)
        case .warning: return Color(red: 0.98, green: 0.81, blue: 0.46)
        case .error: return Color(red: 1.0, green: 0.54, blue: 0.52)
        case .debug: return Color(red: 0.58, green: 0.63, blue: 0.70)
        case .meta: return Color(red: 0.46, green: 0.86, blue: 0.92)
        }
    }

    var rowTint: Color {
        switch self {
        case .error: return Color(red: 1.0, green: 0.35, blue: 0.35).opacity(0.08)
        case .warning: return Color(red: 0.98, green: 0.76, blue: 0.32).opacity(0.06)
        case .success: return Color(red: 0.28, green: 0.85, blue: 0.62).opacity(0.06)
        case .meta: return Color(red: 0.35, green: 0.78, blue: 0.92).opacity(0.07)
        case .normal, .info, .debug: return .clear
        }
    }
}

struct ScriptLogLine: Identifiable {
    let id: UUID
    let timestamp: Date
    let stream: ScriptLogStream
    let level: ScriptLogLevel
    let plainText: String
    let attributedText: AttributedString

    init(
        id: UUID = UUID(),
        timestamp: Date = Date(),
        stream: ScriptLogStream,
        level: ScriptLogLevel,
        plainText: String,
        attributedText: AttributedString
    ) {
        self.id = id
        self.timestamp = timestamp
        self.stream = stream
        self.level = level
        self.plainText = plainText
        self.attributedText = attributedText
    }

    var formattedTime: String {
        Self.timeFormatter.string(from: timestamp)
    }

    private static let timeFormatter: DateFormatter = {
        let formatter = DateFormatter()
        formatter.dateFormat = "HH:mm:ss"
        return formatter
    }()
}

enum ScriptRunState: Equatable {
    case idle
    case running(scriptID: UUID, scriptName: String, startedAt: Date)
    case finished(scriptID: UUID, scriptName: String, exitCode: Int32, duration: TimeInterval, wasStopped: Bool)

    var isRunning: Bool {
        if case .running = self { return true }
        return false
    }
}

struct DetectedProcess: Identifiable, Equatable {
    let pid: String
    let processName: String?
    var id: String { pid }
}

struct ANSIStyleState: Equatable {
    var foreground: Color?
    var background: Color?
    var isBold = false
    var isDim = false
    var isItalic = false
    var isUnderlined = false

    mutating func reset() {
        foreground = nil
        background = nil
        isBold = false
        isDim = false
        isItalic = false
        isUnderlined = false
    }

    var hasExplicitStyle: Bool {
        foreground != nil || background != nil || isBold || isDim || isItalic || isUnderlined
    }
}

enum ANSILogParser {
    struct ParsedLine {
        let attributed: AttributedString
        let plainText: String
        let hasANSIColors: Bool
    }

    static func makeLogLine(
        rawLine: String,
        stream: ScriptLogStream,
        state: inout ANSIStyleState,
        timestamp: Date = Date()
    ) -> ScriptLogLine {
        let parsed = parse(rawLine, state: &state)
        let level = detectSemanticLevel(for: parsed.plainText, stream: stream)
        let styledText: AttributedString
        if parsed.hasANSIColors {
            styledText = parsed.attributed
        } else {
            var attributed = AttributedString(parsed.plainText)
            attributed.foregroundColor = level.textColor
            if stream == .command || stream == .statusSuccess || stream == .statusFailure || stream == .statusStopped {
                attributed.inlinePresentationIntent = .stronglyEmphasized
            }
            styledText = attributed
        }
        return ScriptLogLine(
            timestamp: timestamp,
            stream: stream,
            level: level,
            plainText: parsed.plainText,
            attributedText: styledText
        )
    }

    static func parse(_ input: String, state: inout ANSIStyleState) -> ParsedLine {
        var result = AttributedString()
        var plain = ""
        var hasANSIColors = state.hasExplicitStyle

        let scalars = Array(input.unicodeScalars)
        var index = 0
        var chunk = ""

        func flushChunk() {
            guard !chunk.isEmpty else { return }
            plain += chunk
            var segment = AttributedString(chunk)
            if let fg = state.foreground {
                segment.foregroundColor = state.isDim ? fg.opacity(0.68) : fg
            } else if state.isDim {
                segment.foregroundColor = ScriptLogLevel.debug.textColor
            } else {
                segment.foregroundColor = ScriptLogLevel.normal.textColor
            }
            if let bg = state.background {
                segment.backgroundColor = bg.opacity(0.32)
            }
            if state.isBold && state.isItalic {
                segment.inlinePresentationIntent = [.stronglyEmphasized, .emphasized]
            } else if state.isBold {
                segment.inlinePresentationIntent = .stronglyEmphasized
            } else if state.isItalic {
                segment.inlinePresentationIntent = .emphasized
            }
            if state.isUnderlined {
                segment.underlineStyle = .single
            }
            result.append(segment)
            chunk.removeAll(keepingCapacity: true)
        }

        while index < scalars.count {
            let scalar = scalars[index]
            if scalar.value == 0x1B, index + 1 < scalars.count {
                let next = scalars[index + 1]
                if next == "[" {
                    flushChunk()
                    index += 2
                    var params = ""
                    while index < scalars.count {
                        let current = scalars[index]
                        index += 1
                        if current.value >= 0x40 && current.value <= 0x7E {
                            if current == "m" {
                                applySGR(params, to: &state)
                                if state.hasExplicitStyle || !params.isEmpty {
                                    hasANSIColors = true
                                }
                            }
                            break
                        } else {
                            params.unicodeScalars.append(current)
                        }
                    }
                    continue
                } else if next == "]" {
                    // Strip OSC sequence (e.g., terminal title updates)
                    flushChunk()
                    index += 2
                    while index < scalars.count {
                        let current = scalars[index]
                        index += 1
                        if current.value == 0x07 { break }
                        if current.value == 0x1B, index < scalars.count, scalars[index] == "\\" {
                            index += 1
                            break
                        }
                    }
                    continue
                }
            }
            chunk.unicodeScalars.append(scalar)
            index += 1
        }
        flushChunk()

        return ParsedLine(attributed: result, plainText: plain, hasANSIColors: hasANSIColors)
    }

    static func detectSemanticLevel(for plainText: String, stream: ScriptLogStream) -> ScriptLogLevel {
        switch stream {
        case .command: return .meta
        case .statusSuccess: return .success
        case .statusFailure: return .error
        case .statusStopped: return .warning
        case .stderr: return .error
        case .stdout:
            break
        }

        let trimmed = plainText.trimmingCharacters(in: .whitespaces)
        if trimmed.isEmpty { return .normal }
        let lower = trimmed.lowercased()

        let errorMarkers = [
            "[error]", "[err]", "error:", "fatal:", "panic:", "exception:", "traceback",
            "failed", "failure", "❌", "✗", "✖", "错误", "失败"
        ]
        if errorMarkers.contains(where: { lower.contains($0) }) {
            return .error
        }

        let warningMarkers = [
            "[warn]", "[warning]", "warn:", "warning:", "deprecated", "⚠️", "警告"
        ]
        if warningMarkers.contains(where: { lower.contains($0) }) {
            return .warning
        }

        let successMarkers = [
            "[ok]", "[pass]", "[success]", "pass:", "passed", "succeeded", "success",
            "completed", "done!", "done.", "✓", "✔", "✅", "成功", "完成"
        ]
        if successMarkers.contains(where: { lower.contains($0) }) {
            return .success
        }

        let infoMarkers = [
            "[info]", "info:", "==>", ">>>", "step ", "starting", "running", "building", "正在", "开始"
        ]
        if infoMarkers.contains(where: { lower.contains($0) }) ||
            trimmed.hasPrefix("---") || trimmed.hasPrefix("===") {
            return .info
        }

        let debugMarkers = ["[debug]", "[trace]", "debug:", "trace:"]
        if debugMarkers.contains(where: { lower.contains($0) }) || trimmed.hasPrefix("+ ") || trimmed.hasPrefix("#") {
            return .debug
        }

        return .normal
    }

    private static func applySGR(_ paramString: String, to state: inout ANSIStyleState) {
        if paramString.isEmpty {
            state.reset()
            return
        }
        let codes = paramString.split(separator: ";", omittingEmptySubsequences: false).map { Int($0) ?? 0 }
        var i = 0
        while i < codes.count {
            let code = codes[i]
            switch code {
            case 0:
                state.reset()
            case 1:
                state.isBold = true
            case 2:
                state.isDim = true
            case 3:
                state.isItalic = true
            case 4:
                state.isUnderlined = true
            case 22:
                state.isBold = false
                state.isDim = false
            case 23:
                state.isItalic = false
            case 24:
                state.isUnderlined = false
            case 30...37:
                state.foreground = standardColor(code - 30, bright: false)
            case 39:
                state.foreground = nil
            case 40...47:
                state.background = standardColor(code - 40, bright: false)
            case 49:
                state.background = nil
            case 90...97:
                state.foreground = standardColor(code - 90, bright: true)
            case 100...107:
                state.background = standardColor(code - 100, bright: true)
            case 38, 48:
                let isForeground = (code == 38)
                if i + 2 < codes.count, codes[i + 1] == 5 {
                    let color = xterm256Color(codes[i + 2])
                    if isForeground { state.foreground = color } else { state.background = color }
                    i += 2
                } else if i + 4 < codes.count, codes[i + 1] == 2 {
                    let r = Double(min(max(codes[i + 2], 0), 255)) / 255.0
                    let g = Double(min(max(codes[i + 3], 0), 255)) / 255.0
                    let b = Double(min(max(codes[i + 4], 0), 255)) / 255.0
                    let color = Color(red: r, green: g, blue: b)
                    if isForeground { state.foreground = color } else { state.background = color }
                    i += 4
                }
            default:
                break
            }
            i += 1
        }
    }

    private static func standardColor(_ index: Int, bright: Bool) -> Color {
        if bright {
            switch index {
            case 0: return Color(red: 0.48, green: 0.53, blue: 0.60) // bright black / gray
            case 1: return Color(red: 1.00, green: 0.53, blue: 0.53) // bright red
            case 2: return Color(red: 0.48, green: 0.93, blue: 0.72) // bright green
            case 3: return Color(red: 0.99, green: 0.88, blue: 0.56) // bright yellow
            case 4: return Color(red: 0.55, green: 0.79, blue: 1.00) // bright blue
            case 5: return Color(red: 0.89, green: 0.76, blue: 1.00) // bright magenta
            case 6: return Color(red: 0.49, green: 0.90, blue: 0.93) // bright cyan
            default: return Color(red: 0.96, green: 0.98, blue: 1.00) // bright white
            }
        } else {
            switch index {
            case 0: return Color(red: 0.34, green: 0.38, blue: 0.45) // black
            case 1: return Color(red: 1.00, green: 0.42, blue: 0.42) // red
            case 2: return Color(red: 0.36, green: 0.88, blue: 0.66) // green
            case 3: return Color(red: 0.97, green: 0.79, blue: 0.43) // yellow
            case 4: return Color(red: 0.42, green: 0.71, blue: 1.00) // blue
            case 5: return Color(red: 0.82, green: 0.66, blue: 1.00) // magenta
            case 6: return Color(red: 0.34, green: 0.83, blue: 0.87) // cyan
            default: return Color(red: 0.88, green: 0.91, blue: 0.95) // white
            }
        }
    }

    private static func xterm256Color(_ index: Int) -> Color {
        let clamped = min(max(index, 0), 255)
        if clamped < 8 { return standardColor(clamped, bright: false) }
        if clamped < 16 { return standardColor(clamped - 8, bright: true) }
        if clamped >= 232 {
            let level = Double((clamped - 232) * 10 + 8) / 255.0
            return Color(red: level, green: level, blue: level)
        }
        let cube = clamped - 16
        let rIndex = cube / 36
        let gIndex = (cube % 36) / 6
        let bIndex = cube % 6
        let steps: [Double] = [0, 95, 135, 175, 215, 255]
        return Color(red: steps[rIndex] / 255.0, green: steps[gIndex] / 255.0, blue: steps[bIndex] / 255.0)
    }
}

enum ScriptArgumentParser {
    struct ParsedCommand: Equatable {
        let scriptQuery: String
        let arguments: [String]
    }

    static func parseCommand(_ input: String?) -> ParsedCommand {
        guard let input else { return ParsedCommand(scriptQuery: "", arguments: []) }
        let tokens = tokenize(input)
        guard let first = tokens.first else {
            return ParsedCommand(scriptQuery: "", arguments: [])
        }
        return ParsedCommand(scriptQuery: first, arguments: Array(tokens.dropFirst()))
    }

    /// Splits a command-line string into shell-style arguments, supporting
    /// single quotes, double quotes, and backslash escapes.
    static func tokenize(_ input: String) -> [String] {
        var tokens: [String] = []
        var current = ""
        var hasToken = false
        var inSingleQuote = false
        var inDoubleQuote = false
        var isEscaping = false

        for ch in input {
            if isEscaping {
                if inDoubleQuote {
                    if ch == "\"" || ch == "\\" || ch == "$" || ch == "`" {
                        current.append(ch)
                    } else {
                        current.append("\\")
                        current.append(ch)
                    }
                } else {
                    current.append(ch)
                }
                hasToken = true
                isEscaping = false
                continue
            }

            if inSingleQuote {
                if ch == "'" {
                    inSingleQuote = false
                } else {
                    current.append(ch)
                }
                hasToken = true
                continue
            }

            if inDoubleQuote {
                if ch == "\"" {
                    inDoubleQuote = false
                } else if ch == "\\" {
                    isEscaping = true
                } else {
                    current.append(ch)
                }
                hasToken = true
                continue
            }

            if ch == "\\" {
                isEscaping = true
                hasToken = true
            } else if ch == "'" {
                inSingleQuote = true
                hasToken = true
            } else if ch == "\"" {
                inDoubleQuote = true
                hasToken = true
            } else if ch.isWhitespace {
                if hasToken {
                    tokens.append(current)
                    current.removeAll(keepingCapacity: true)
                    hasToken = false
                }
            } else {
                current.append(ch)
                hasToken = true
            }
        }

        if isEscaping {
            current.append("\\")
            hasToken = true
        }
        if hasToken {
            tokens.append(current)
        }
        return tokens
    }

    static func formatForDisplay(_ arguments: [String]) -> String {
        arguments.map { arg in
            if arg.isEmpty { return "\"\"" }
            let needsQuotes = arg.contains { $0.isWhitespace || $0 == "\"" || $0 == "'" || $0 == "\\" }
            guard needsQuotes else { return arg }
            let escaped = arg
                .replacingOccurrences(of: "\\", with: "\\\\")
                .replacingOccurrences(of: "\"", with: "\\\"")
            return "\"\(escaped)\""
        }.joined(separator: " ")
    }
}

struct ScriptLaunchSpec: Equatable {
    let executablePath: String
    let arguments: [String]

    static func resolve(for script: LocalScript, arguments: [String] = []) -> ScriptLaunchSpec {
        if let source = script.builtInSource {
            return ScriptLaunchSpec(
                executablePath: "/bin/zsh",
                arguments: [
                    "-l", "-c",
                    "src=\"$1\"; name=\"$2\"; shift 2; exec /bin/bash -c \"$src\" \"$name\" \"$@\"",
                    "--", source, script.stem
                ] + arguments
            )
        }
        return resolve(for: script.url, arguments: arguments)
    }

    static func resolve(for url: URL, arguments: [String] = []) -> ScriptLaunchSpec {
        let path = url.standardizedFileURL.path
        let shebangParts = readShebang(at: url)
        let isExecutable = FileManager.default.isExecutableFile(atPath: path)

        // If directly executable with a shebang or binary header, invoke directly inside login shell so PATH is loaded.
        if isExecutable, shebangParts != nil || isBinaryFile(at: url) {
            return ScriptLaunchSpec(
                executablePath: "/bin/zsh",
                arguments: [
                    "-l", "-c",
                    "script=\"$1\"; shift; exec \"$script\" \"$@\"",
                    "--", path
                ] + arguments
            )
        }

        if let parts = shebangParts, let interpreter = parts.first {
            if parts.count >= 2 {
                return ScriptLaunchSpec(
                    executablePath: "/bin/zsh",
                    arguments: [
                        "-l", "-c",
                        "script=\"$1\"; interp=\"$2\"; arg=\"$3\"; shift 3; exec \"$interp\" \"$arg\" \"$script\" \"$@\"",
                        "--", path, interpreter, parts[1]
                    ] + arguments
                )
            } else {
                return ScriptLaunchSpec(
                    executablePath: "/bin/zsh",
                    arguments: [
                        "-l", "-c",
                        "script=\"$1\"; interp=\"$2\"; shift 2; exec \"$interp\" \"$script\" \"$@\"",
                        "--", path, interpreter
                    ] + arguments
                )
            }
        }

        let ext = url.pathExtension.lowercased()
        let interpreter: String
        switch ext {
        case "bash", "sh": interpreter = "/bin/bash"
        case "py": interpreter = "python3"
        case "rb": interpreter = "ruby"
        case "js", "mjs": interpreter = "node"
        default: interpreter = "/bin/zsh"
        }

        return ScriptLaunchSpec(
            executablePath: "/bin/zsh",
            arguments: [
                "-l", "-c",
                "script=\"$1\"; interp=\"$2\"; shift 2; exec \"$interp\" \"$script\" \"$@\"",
                "--", path, interpreter
            ] + arguments
        )
    }

    private static func readShebang(at url: URL) -> [String]? {
        guard let handle = try? FileHandle(forReadingFrom: url) else { return nil }
        defer { try? handle.close() }
        let data = handle.readData(ofLength: 256)
        guard data.count >= 2, data[0] == 0x23, data[1] == 0x21 else { return nil }
        guard let text = String(data: data, encoding: .utf8) else { return nil }
        let firstLine = text.split(whereSeparator: \.isNewline).first.map(String.init) ?? ""
        let trimmed = firstLine.dropFirst(2).trimmingCharacters(in: .whitespaces)
        guard !trimmed.isEmpty else { return nil }
        let parts = trimmed.split(maxSplits: 1, omittingEmptySubsequences: true, whereSeparator: \.isWhitespace).map(String.init)
        return parts.isEmpty ? nil : parts
    }

    private static func isBinaryFile(at url: URL) -> Bool {
        guard let handle = try? FileHandle(forReadingFrom: url) else { return false }
        defer { try? handle.close() }
        let data = handle.readData(ofLength: 64)
        return data.contains(0)
    }
}

/// Decodes streaming byte chunks into complete lines without breaking multi-byte UTF-8 sequences.
/// Accessed exclusively from a single serial `DispatchQueue`.
private final class StreamLineBuffer: @unchecked Sendable {
    private var buffer = Data()

    func append(_ data: Data) -> (lines: [String], partial: String?) {
        guard !data.isEmpty else { return ([], nil) }
        buffer.append(data)

        var lines: [String] = []
        while let newlineIndex = buffer.firstIndex(of: 0x0A) {
            var lineData = buffer[buffer.startIndex..<newlineIndex]
            if lineData.last == 0x0D {
                lineData = lineData.dropLast()
            }
            let text = String(decoding: lineData, as: UTF8.self)
            lines.append(normalizeCarriageReturn(text))
            buffer.removeSubrange(buffer.startIndex...newlineIndex)
        }

        let partial = decodePartialPrefix()
        return (lines, partial)
    }

    func flushRemaining() -> String? {
        guard !buffer.isEmpty else { return nil }
        var remaining = buffer
        if remaining.last == 0x0D { remaining = remaining.dropLast() }
        buffer.removeAll()
        let text = normalizeCarriageReturn(String(decoding: remaining, as: UTF8.self))
        return text.isEmpty ? nil : text
    }

    private func decodePartialPrefix() -> String? {
        guard !buffer.isEmpty else { return nil }
        // Avoid emitting invalid replacement characters if a multi-byte UTF-8 sequence is mid-flight.
        var validCount = buffer.count
        let tailStart = max(0, buffer.count - 4)
        while validCount > tailStart {
            if let decoded = String(data: buffer.prefix(validCount), encoding: .utf8) {
                let normalized = normalizeCarriageReturn(decoded)
                return normalized.isEmpty ? nil : normalized
            }
            validCount -= 1
        }
        return nil
    }

    private func normalizeCarriageReturn(_ text: String) -> String {
        guard text.contains("\r") else { return text }
        let segments = text.split(separator: "\r", omittingEmptySubsequences: false)
        return segments.last(where: { !$0.isEmpty }).map(String.init) ?? ""
    }
}

@MainActor
final class ScriptRunner: ObservableObject {
    @Published private(set) var scripts: [LocalScript] = []
    @Published private(set) var userScripts: [LocalScript] = []
    @Published private(set) var builtInScripts: [LocalScript] = BuiltInScripts.all
    @Published private(set) var logs: [ScriptLogLine] = []
    @Published private(set) var pendingLine: ScriptLogLine?
    @Published private(set) var runState: ScriptRunState = .idle
    @Published private(set) var activeScript: LocalScript?
    @Published private(set) var activeArguments: [String] = []
    @Published private(set) var copiedLogs = false
    @Published private(set) var detectedProcesses: [DetectedProcess] = []
    @Published private(set) var copiedPID: String?

    private let persistenceURL: URL?
    private let maxLogLines = 2000
    private var currentProcess: Process?
    private var currentRunID: UUID?
    private var currentStdoutPipe: Pipe?
    private var currentStderrPipe: Pipe?
    private var wasStopped = false
    private var stdoutANSIState = ANSIStyleState()
    private var stderrANSIState = ANSIStyleState()
    private var copyFeedbackTask: Task<Void, Never>?
    private var copyPIDFeedbackTask: Task<Void, Never>?
    private var killFallbackTask: Task<Void, Never>?

    init(persistenceURL: URL? = ScriptRunner.defaultPersistenceURL, includeBuiltInScripts: Bool = true) {
        self.persistenceURL = persistenceURL
        self.builtInScripts = includeBuiltInScripts ? BuiltInScripts.all : []
        loadScripts()
        rebuildScriptsList()
    }

    deinit {
        currentProcess?.terminate()
    }

    var hasLogSession: Bool {
        activeScript != nil || !logs.isEmpty || pendingLine != nil
    }

    func matchingScripts(for query: String?) -> [LocalScript] {
        guard let trimmed = query?.trimmingCharacters(in: .whitespacesAndNewlines), !trimmed.isEmpty else {
            return scripts
        }
        let scored: [(script: LocalScript, score: Int)] = scripts.compactMap { script in
            guard let score = script.matchScore(trimmed) else { return nil }
            return (script, score)
        }
        return scored.sorted { lhs, rhs in
            if lhs.score != rhs.score { return lhs.score < rhs.score }
            if lhs.script.isBuiltIn != rhs.script.isBuiltIn { return !lhs.script.isBuiltIn }
            return lhs.script.displayTitle.localizedStandardCompare(rhs.script.displayTitle) == .orderedAscending
        }.map(\.script)
    }

    func resolveInput(_ rawQuery: String?) -> (matches: [LocalScript], scriptQuery: String, arguments: [String]) {
        guard let rawQuery else { return (scripts, "", []) }
        let trimmed = rawQuery.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return (scripts, "", []) }

        let parsed = ScriptArgumentParser.parseCommand(trimmed)
        let matches = matchingScripts(for: parsed.scriptQuery)
        if !matches.isEmpty || parsed.arguments.isEmpty {
            return (matches, parsed.scriptQuery, parsed.arguments)
        }

        // Fall back to matching the full input when the first token matched nothing
        // (e.g. searching a multi-word description or unquoted filename containing spaces).
        let fullMatches = matchingScripts(for: trimmed)
        if !fullMatches.isEmpty {
            return (fullMatches, trimmed, [])
        }
        return ([], parsed.scriptQuery, parsed.arguments)
    }

    @discardableResult
    func addScripts(urls: [URL]) -> Int {
        var addedCount = 0
        for url in urls where url.isFileURL {
            let standardized = url.standardizedFileURL.path
            var isDirectory: ObjCBool = false
            guard FileManager.default.fileExists(atPath: standardized, isDirectory: &isDirectory),
                  !isDirectory.boolValue else { continue }
            if userScripts.contains(where: { $0.path == standardized }) { continue }
            userScripts.append(LocalScript(path: standardized))
            addedCount += 1
        }
        if addedCount > 0 {
            userScripts.sort { $0.fileName.localizedStandardCompare($1.fileName) == .orderedAscending }
            rebuildScriptsList()
            persistScripts()
        }
        return addedCount
    }

    func pickScriptsFromPanel(onComplete: (() -> Void)? = nil) {
        let panel = NSOpenPanel()
        panel.title = "选择本地 Shell 脚本"
        panel.message = "选择一个或多个本地脚本文件，之后在脚本工具中输入文件名即可执行。"
        panel.prompt = "添加脚本"
        panel.canChooseFiles = true
        panel.canChooseDirectories = false
        panel.allowsMultipleSelection = true
        panel.showsHiddenFiles = false
        panel.level = .modalPanel
        NSApp.activate(ignoringOtherApps: true)
        if panel.runModal() == .OK {
            addScripts(urls: panel.urls)
        }
        onComplete?()
    }

    func removeScript(_ script: LocalScript) {
        guard !script.isBuiltIn else { return }
        userScripts.removeAll { $0.id == script.id }
        rebuildScriptsList()
        persistScripts()
    }

    func clearScripts() {
        userScripts.removeAll()
        rebuildScriptsList()
        persistScripts()
    }

    func revealInFinder(_ script: LocalScript) {
        guard !script.isBuiltIn, script.fileExists else { return }
        NSWorkspace.shared.activateFileViewerSelecting([script.url])
    }

    func run(_ script: LocalScript, arguments: [String] = []) {
        stopInternal(emitSummary: false)

        let runID = UUID()
        let startedAt = Date()
        currentRunID = runID
        wasStopped = false
        activeScript = script
        activeArguments = arguments
        logs = []
        pendingLine = nil
        detectedProcesses = []
        copiedPID = nil
        stdoutANSIState = ANSIStyleState()
        stderrANSIState = ANSIStyleState()
        runState = .running(scriptID: script.id, scriptName: script.displayTitle, startedAt: startedAt)

        let commandMeta = script.isBuiltIn ? "内置脚本" : script.displayPath
        let commandTitle: String
        if arguments.isEmpty {
            commandTitle = script.displayTitle
        } else {
            commandTitle = "\(script.displayTitle) \(ScriptArgumentParser.formatForDisplay(arguments))"
        }
        appendLine(
            ANSILogParser.makeLogLine(
                rawLine: "$ \(commandTitle)  ·  \(commandMeta)",
                stream: .command,
                state: &stdoutANSIState,
                timestamp: startedAt
            )
        )

        guard script.fileExists else {
            let errLine = ANSILogParser.makeLogLine(
                rawLine: "找不到脚本文件：\(script.displayPath)",
                stream: .stderr,
                state: &stderrANSIState
            )
            appendLine(errLine)
            completeRun(runID: runID, script: script, exitCode: 127, startedAt: startedAt, stopped: false)
            return
        }

        let spec = ScriptLaunchSpec.resolve(for: script, arguments: arguments)
        let process = Process()
        process.executableURL = URL(fileURLWithPath: spec.executablePath)
        process.arguments = spec.arguments
        process.currentDirectoryURL = script.isBuiltIn
            ? FileManager.default.homeDirectoryForCurrentUser
            : script.url.deletingLastPathComponent()
        process.environment = buildEnvironment()

        let stdoutPipe = Pipe()
        let stderrPipe = Pipe()
        process.standardOutput = stdoutPipe
        process.standardError = stderrPipe

        let streamQueue = DispatchQueue(label: "com.ryven.personalassistant.script-stream.\(runID.uuidString)")
        let stdoutBuffer = StreamLineBuffer()
        let stderrBuffer = StreamLineBuffer()

        stdoutPipe.fileHandleForReading.readabilityHandler = { [weak self] handle in
            let data = handle.availableData
            guard !data.isEmpty else {
                handle.readabilityHandler = nil
                return
            }
            streamQueue.async {
                let (lines, partial) = stdoutBuffer.append(data)
                Task { @MainActor [weak self] in
                    self?.consumeOutput(lines: lines, partial: partial, stream: .stdout, runID: runID)
                }
            }
        }

        stderrPipe.fileHandleForReading.readabilityHandler = { [weak self] handle in
            let data = handle.availableData
            guard !data.isEmpty else {
                handle.readabilityHandler = nil
                return
            }
            streamQueue.async {
                let (lines, partial) = stderrBuffer.append(data)
                Task { @MainActor [weak self] in
                    self?.consumeOutput(lines: lines, partial: partial, stream: .stderr, runID: runID)
                }
            }
        }

        process.terminationHandler = { [weak self] terminated in
            let exitCode = terminated.terminationStatus
            stdoutPipe.fileHandleForReading.readabilityHandler = nil
            stderrPipe.fileHandleForReading.readabilityHandler = nil

            streamQueue.async {
                let drainedOut = Self.drainRemaining(stdoutPipe.fileHandleForReading)
                let drainedErr = Self.drainRemaining(stderrPipe.fileHandleForReading)
                var finalOutLines = stdoutBuffer.append(drainedOut).lines
                if let trailing = stdoutBuffer.flushRemaining() { finalOutLines.append(trailing) }
                var finalErrLines = stderrBuffer.append(drainedErr).lines
                if let trailing = stderrBuffer.flushRemaining() { finalErrLines.append(trailing) }
                try? stdoutPipe.fileHandleForReading.close()
                try? stderrPipe.fileHandleForReading.close()
                Task { @MainActor [weak self] in
                    guard let self, self.currentRunID == runID else { return }
                    if !finalOutLines.isEmpty {
                        self.consumeOutput(lines: finalOutLines, partial: nil, stream: .stdout, runID: runID)
                    }
                    if !finalErrLines.isEmpty {
                        self.consumeOutput(lines: finalErrLines, partial: nil, stream: .stderr, runID: runID)
                    }
                    self.pendingLine = nil
                    self.completeRun(runID: runID, script: script, exitCode: exitCode, startedAt: startedAt, stopped: self.wasStopped)
                }
            }
        }

        currentProcess = process
        currentStdoutPipe = stdoutPipe
        currentStderrPipe = stderrPipe

        do {
            try process.run()
            try? stdoutPipe.fileHandleForWriting.close()
            try? stderrPipe.fileHandleForWriting.close()
        } catch {
            stdoutPipe.fileHandleForReading.readabilityHandler = nil
            stderrPipe.fileHandleForReading.readabilityHandler = nil
            try? stdoutPipe.fileHandleForWriting.close()
            try? stderrPipe.fileHandleForWriting.close()
            let errLine = ANSILogParser.makeLogLine(
                rawLine: "启动脚本失败：\(error.localizedDescription)",
                stream: .stderr,
                state: &stderrANSIState
            )
            appendLine(errLine)
            completeRun(runID: runID, script: script, exitCode: 1, startedAt: startedAt, stopped: false)
        }
    }

    func stop() {
        stopInternal(emitSummary: true)
    }

    func clearLogs() {
        stopInternal(emitSummary: false)
        logs = []
        pendingLine = nil
        activeScript = nil
        activeArguments = []
        detectedProcesses = []
        copiedPID = nil
        runState = .idle
    }

    func copyPID(_ pid: String) {
        let trimmed = pid.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return }
        NSPasteboard.general.clearContents()
        guard NSPasteboard.general.setString(trimmed, forType: .string) else { return }
        copyPIDFeedbackTask?.cancel()
        copiedPID = trimmed
        copyPIDFeedbackTask = Task { [weak self] in
            do { try await Task.sleep(for: .seconds(1.5)) } catch { return }
            self?.copiedPID = nil
        }
    }

    func runKill(pid: String, force: Bool = false) {
        guard let killScript = builtInScripts.first(where: { $0.stem == "kill" }) else { return }
        let args = force ? ["-9", pid] : [pid]
        run(killScript, arguments: args)
    }

    func copyLogs() {
        var allLines = logs.map(\.plainText)
        if let pendingLine {
            allLines.append(pendingLine.plainText)
        }
        let text = allLines.joined(separator: "\n")
        guard !text.isEmpty else { return }
        NSPasteboard.general.clearContents()
        guard NSPasteboard.general.setString(text, forType: .string) else { return }
        copyFeedbackTask?.cancel()
        copiedLogs = true
        copyFeedbackTask = Task { [weak self] in
            do { try await Task.sleep(for: .seconds(1.5)) } catch { return }
            self?.copiedLogs = false
        }
    }

    private func stopInternal(emitSummary: Bool) {
        killFallbackTask?.cancel()
        killFallbackTask = nil
        guard let process = currentProcess else { return }
        wasStopped = true
        let pid = process.processIdentifier

        currentStdoutPipe?.fileHandleForReading.readabilityHandler = nil
        currentStderrPipe?.fileHandleForReading.readabilityHandler = nil

        if process.isRunning {
            terminateChildProcesses(parentPID: pid)
            process.terminate()
            let targetProcess = process
            killFallbackTask = Task.detached {
                try? await Task.sleep(for: .milliseconds(900))
                if targetProcess.isRunning {
                    kill(pid, SIGKILL)
                }
            }
        }

        if !emitSummary {
            currentRunID = nil
            currentProcess = nil
            currentStdoutPipe = nil
            currentStderrPipe = nil
        }
    }

    private func terminateChildProcesses(parentPID: pid_t) {
        guard parentPID > 0 else { return }
        let killer = Process()
        killer.executableURL = URL(fileURLWithPath: "/usr/bin/pkill")
        killer.arguments = ["-TERM", "-P", "\(parentPID)"]
        killer.standardOutput = FileHandle.nullDevice
        killer.standardError = FileHandle.nullDevice
        try? killer.run()
    }

    private func consumeOutput(lines: [String], partial: String?, stream: ScriptLogStream, runID: UUID) {
        guard currentRunID == runID else { return }
        for rawLine in lines {
            let line: ScriptLogLine
            if stream == .stderr {
                line = ANSILogParser.makeLogLine(rawLine: rawLine, stream: .stderr, state: &stderrANSIState)
            } else {
                line = ANSILogParser.makeLogLine(rawLine: rawLine, stream: .stdout, state: &stdoutANSIState)
            }
            appendLine(line)
        }
        if let partial {
            var previewState = stream == .stderr ? stderrANSIState : stdoutANSIState
            pendingLine = ANSILogParser.makeLogLine(rawLine: partial, stream: stream, state: &previewState)
        } else if !lines.isEmpty {
            pendingLine = nil
        }
    }

    private func completeRun(runID: UUID, script: LocalScript, exitCode: Int32, startedAt: Date, stopped: Bool) {
        guard currentRunID == runID else { return }
        killFallbackTask?.cancel()
        killFallbackTask = nil
        currentProcess = nil
        currentStdoutPipe = nil
        currentStderrPipe = nil

        let duration = max(0, Date().timeIntervalSince(startedAt))
        let formattedDuration = Self.formatDuration(duration)
        let summaryStream: ScriptLogStream
        let summaryText: String
        if stopped {
            summaryStream = .statusStopped
            summaryText = "■ 已停止执行 · 耗时 \(formattedDuration)"
        } else if exitCode == 0 {
            summaryStream = .statusSuccess
            summaryText = "✓ 执行完成 · 退出码 0 · 耗时 \(formattedDuration)"
        } else {
            summaryStream = .statusFailure
            summaryText = "✕ 执行失败 · 退出码 \(exitCode) · 耗时 \(formattedDuration)"
        }
        var summaryState = ANSIStyleState()
        appendLine(ANSILogParser.makeLogLine(rawLine: summaryText, stream: summaryStream, state: &summaryState))

        runState = .finished(
            scriptID: script.id,
            scriptName: script.displayTitle,
            exitCode: exitCode,
            duration: duration,
            wasStopped: stopped
        )

        if let index = userScripts.firstIndex(where: { $0.id == script.id }) {
            userScripts[index].lastRunAt = Date()
            userScripts[index].lastExitCode = stopped ? nil : exitCode
            rebuildScriptsList()
            persistScripts()
        } else if let index = builtInScripts.firstIndex(where: { $0.id == script.id }) {
            builtInScripts[index].lastRunAt = Date()
            builtInScripts[index].lastExitCode = stopped ? nil : exitCode
            rebuildScriptsList()
        }
    }

    private func rebuildScriptsList() {
        scripts = userScripts + builtInScripts
    }

    private func appendLine(_ line: ScriptLogLine) {
        logs.append(line)
        if logs.count > maxLogLines {
            logs.removeFirst(logs.count - maxLogLines)
        }
        if line.stream == .stdout,
           let detected = Self.extractProcess(from: line.plainText, scriptStem: activeScript?.stem),
           !detectedProcesses.contains(where: { $0.pid == detected.pid }) {
            detectedProcesses.append(detected)
        }
    }

    static func extractProcess(from plainText: String, scriptStem: String?) -> DetectedProcess? {
        guard let stem = scriptStem?.lowercased(), stem == "port" || stem == "ports" else { return nil }
        let trimmed = plainText.trimmingCharacters(in: .whitespaces)
        guard !trimmed.isEmpty else { return nil }
        let tokens = trimmed.split(whereSeparator: \.isWhitespace).map(String.init)
        if stem == "port", tokens.count >= 4,
           tokens[0].allSatisfy(\.isNumber),
           let pidNum = Int(tokens[0]), pidNum > 1 {
            return DetectedProcess(pid: tokens[0], processName: tokens[1])
        }
        if stem == "ports", tokens.count >= 3,
           tokens[0].hasPrefix(":"),
           tokens[1].allSatisfy(\.isNumber),
           let pidNum = Int(tokens[1]), pidNum > 1 {
            return DetectedProcess(pid: tokens[1], processName: tokens[2])
        }
        return nil
    }

    private func buildEnvironment() -> [String: String] {
        var env = ProcessInfo.processInfo.environment
        let extraPaths = [
            "/opt/homebrew/bin",
            "/opt/homebrew/sbin",
            "/usr/local/bin",
            "/usr/local/sbin",
            "\(NSHomeDirectory())/.local/bin"
        ]
        let existingPath = env["PATH"] ?? "/usr/bin:/bin:/usr/sbin:/sbin"
        let existingComponents = Set(existingPath.split(separator: ":").map(String.init))
        let missing = extraPaths.filter { !existingComponents.contains($0) }
        env["PATH"] = (missing + [existingPath]).joined(separator: ":")
        env["TERM"] = "xterm-256color"
        env["CLICOLOR"] = "1"
        env["CLICOLOR_FORCE"] = "1"
        env["FORCE_COLOR"] = "1"
        env["LANG"] = env["LANG"] ?? "en_US.UTF-8"
        return env
    }

    private func loadScripts() {
        guard let persistenceURL,
              let data = try? Data(contentsOf: persistenceURL),
              let decoded = try? JSONDecoder().decode([LocalScript].self, from: data) else { return }
        userScripts = decoded.sorted { $0.fileName.localizedStandardCompare($1.fileName) == .orderedAscending }
    }

    private func persistScripts() {
        guard let persistenceURL,
              let data = try? JSONEncoder().encode(userScripts) else { return }
        do {
            try FileManager.default.createDirectory(at: persistenceURL.deletingLastPathComponent(), withIntermediateDirectories: true)
            try data.write(to: persistenceURL, options: .atomic)
        } catch {
            // Script list persistence failure should not disrupt execution.
        }
    }

    static func formatDuration(_ duration: TimeInterval) -> String {
        if duration < 1 {
            return String(format: "%.0fms", duration * 1000)
        } else if duration < 60 {
            return String(format: "%.2fs", duration)
        } else {
            let minutes = Int(duration) / 60
            let seconds = duration.truncatingRemainder(dividingBy: 60)
            return String(format: "%dm %.1fs", minutes, seconds)
        }
    }

    nonisolated private static func drainRemaining(_ handle: FileHandle) -> Data {
        let fd = handle.fileDescriptor
        guard fd >= 0 else { return Data() }
        var result = Data()
        var buffer = [UInt8](repeating: 0, count: 4096)
        var pfd = pollfd(fd: fd, events: Int16(POLLIN), revents: 0)
        while poll(&pfd, 1, 20) > 0, (pfd.revents & Int16(POLLIN)) != 0 {
            let count = Darwin.read(fd, &buffer, buffer.count)
            if count <= 0 { break }
            result.append(buffer, count: count)
            pfd.revents = 0
        }
        return result
    }

    nonisolated private static var defaultPersistenceURL: URL? {
        guard let base = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask).first else { return nil }
        return base.appendingPathComponent("PersonalAssistant", isDirectory: true)
            .appendingPathComponent("scripts.json")
    }
}
