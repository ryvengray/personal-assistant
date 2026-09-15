import Foundation
import SQLite3

struct DictionaryPronunciation: Identifiable, Sendable {
    var id: String { word }
    let word: String
    let phonetic: String
}

struct DictionaryExample: Identifiable, Sendable {
    let id: Int
    let english: String
    let chinese: String
    let englishID: Int
    let chineseID: Int
    let englishAuthor: String
    let chineseAuthor: String
}

struct DictionaryEntry: Identifiable, Sendable {
    let id: String
    let word: String
    let translation: String
    let definition: String
    let source: String
    let pronunciations: [DictionaryPronunciation]
    let examples: [DictionaryExample]
}

struct DictionaryLookup: Sendable {
    let entries: [DictionaryEntry]
    let isChinese: Bool
    let isSuggestion: Bool
}

/// Queries only the bundled read-only database. No network or model dependency.
actor Translator {
    private let databaseURL: URL?
    private let transient = unsafeBitCast(-1, to: sqlite3_destructor_type.self)

    init(databaseURL: URL? = nil) {
        self.databaseURL = databaseURL ?? Bundle.main.url(forResource: "dictionary", withExtension: "sqlite")
            ?? Bundle.main.url(forResource: "dictionary", withExtension: "sqlite", subdirectory: "Resources")
    }

    enum LookupError: LocalizedError {
        case missingDatabase, unreadableDatabase
        var errorDescription: String? {
            switch self {
            case .missingDatabase: return "未找到离线词库，请重新构建应用并确认包含 dictionary.sqlite。"
            case .unreadableDatabase: return "离线词库无法读取，请重新安装或构建应用。"
            }
        }
    }

    func lookup(_ text: String) throws -> DictionaryLookup {
        try Task.checkCancellation()
        let key = text.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
            .replacingOccurrences(of: "’", with: "'")
        let isChinese = key.unicodeScalars.contains { (0x3400...0x9FFF).contains($0.value) || (0x20000...0x3134F).contains($0.value) }
        guard !key.isEmpty, key.count <= 120 else {
            return DictionaryLookup(entries: [], isChinese: isChinese, isSuggestion: false)
        }
        guard let databaseURL else { throw LookupError.missingDatabase }
        var handle: OpaquePointer?
        guard sqlite3_open_v2(databaseURL.path, &handle, SQLITE_OPEN_READONLY | SQLITE_OPEN_NOMUTEX, nil) == SQLITE_OK else {
            if let handle { sqlite3_close(handle) }
            throw LookupError.unreadableDatabase
        }
        guard let db = handle else { throw LookupError.unreadableDatabase }
        defer { sqlite3_close(db) }
        var entries: [DictionaryEntry] = []
        var suggestion = false
        if isChinese {
            var rows = try query(db, "SELECT id,simplified,translation,pinyin FROM chinese WHERE simplified=? OR traditional=? ORDER BY id LIMIT 8", [key, key])
            if rows.isEmpty {
                suggestion = true
                rows = try query(db, "SELECT id,simplified,translation,pinyin FROM chinese WHERE simplified>=? AND simplified<? ORDER BY length(simplified),id LIMIT 8", [key, key + "\u{10FFFF}"])
            }
            for row in rows {
                try Task.checkCancellation()
                var pronunciations: [DictionaryPronunciation] = []
                // Join exact English headwords only; never generate missing IPA.
                for gloss in row[2].components(separatedBy: "; ").prefix(8) {
                    var word = gloss.replacingOccurrences(of: "\\([^)]*\\)", with: "", options: .regularExpression).trimmingCharacters(in: .whitespaces)
                    if word.hasPrefix("to ") { word = String(word.dropFirst(3)) }
                    let sounds = try query(db, "SELECT word,phonetic FROM english WHERE key=? AND phonetic<>'' ORDER BY rank LIMIT 1", [word.lowercased()])
                    if let sound = sounds.first, !pronunciations.contains(where: { $0.word == sound[0] }) {
                        pronunciations.append(.init(word: sound[0], phonetic: sound[1]))
                    }
                }
                entries.append(.init(id: "zh-" + row[0], word: row[1], translation: row[2], definition: "", source: "CC-CEDICT",
                    pronunciations: pronunciations, examples: try examples(db, term: row[1], chinese: true)))
            }
        } else {
            let columns = "e.id,e.word,e.phonetic,e.translation,e.definition"
            var rows = try query(db, "SELECT \(columns) FROM english e WHERE e.key=? ORDER BY e.rank LIMIT 8", [key])
            if rows.isEmpty {
                rows = try query(db, "SELECT DISTINCT \(columns) FROM forms f JOIN english e ON e.id=f.entry_id WHERE f.form=? ORDER BY e.rank LIMIT 8", [key])
            }
            if rows.isEmpty {
                suggestion = true
                rows = try query(db, "SELECT \(columns) FROM english e WHERE e.key>=? AND e.key<? ORDER BY e.rank,length(e.key),e.key LIMIT 8", [key, key + "\u{10FFFF}"])
            }
            for row in rows {
                try Task.checkCancellation()
                entries.append(.init(id: "en-" + row[0], word: row[1], translation: row[3], definition: row[4], source: "ECDICT",
                    pronunciations: row[2].isEmpty ? [] : [.init(word: row[1], phonetic: row[2])],
                    examples: try examples(db, term: row[1], chinese: false)))
            }
        }
        return DictionaryLookup(entries: entries, isChinese: isChinese, isSuggestion: suggestion)
    }

    private func examples(_ db: OpaquePointer, term: String, chinese: Bool) throws -> [DictionaryExample] {
        let columns = "e.id,e.english,e.chinese,e.english_id,e.chinese_id,e.english_author,e.chinese_author"
        let rows: [[String]]
        if chinese {
            rows = try query(db, "SELECT \(columns) FROM examples e WHERE instr(e.chinese,?)>0 ORDER BY length(e.english),e.id LIMIT 2", [term])
        } else {
            // Phrase matching avoids substring errors (e.g. 'he' in 'the').
            let phrase = "\"" + term.replacingOccurrences(of: "\"", with: "\"\"") + "\""
            rows = try query(db, "SELECT \(columns) FROM examples_fts f JOIN examples e ON e.id=f.rowid WHERE examples_fts MATCH ? ORDER BY length(e.english),e.id LIMIT 2", [phrase])
        }
        return rows.map { .init(id: Int($0[0]) ?? 0, english: $0[1], chinese: $0[2], englishID: Int($0[3]) ?? 0,
                               chineseID: Int($0[4]) ?? 0, englishAuthor: $0[5], chineseAuthor: $0[6]) }
    }

    private func query(_ db: OpaquePointer, _ sql: String, _ arguments: [String]) throws -> [[String]] {
        var statement: OpaquePointer?
        guard sqlite3_prepare_v2(db, sql, -1, &statement, nil) == SQLITE_OK, let statement else { throw LookupError.unreadableDatabase }
        defer { sqlite3_finalize(statement) }
        for (index, argument) in arguments.enumerated() {
            guard sqlite3_bind_text(statement, Int32(index + 1), argument, -1, transient) == SQLITE_OK else { throw LookupError.unreadableDatabase }
        }
        var rows: [[String]] = []
        var status = sqlite3_step(statement)
        while status == SQLITE_ROW {
            rows.append((0..<sqlite3_column_count(statement)).map { column in
                sqlite3_column_text(statement, column).map { String(cString: $0) } ?? ""
            })
            status = sqlite3_step(statement)
        }
        guard status == SQLITE_DONE else { throw LookupError.unreadableDatabase }
        return rows
    }
}
