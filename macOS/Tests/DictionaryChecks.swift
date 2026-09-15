import Foundation

@main struct DictionaryChecks {
    static func main() async throws {
        let database = URL(fileURLWithPath: CommandLine.arguments[1])
        let dictionary = Translator(databaseURL: database)
        for query in ["apple", "APPLE", " 苹果 ", "学习", "by the way", "顺便", "running"] {
            let start = Date()
            let result = try await dictionary.lookup(query)
            precondition(!result.entries.isEmpty, "Missing lookup: \(query)")
            print("PASS \(query) → \(result.entries[0].word), \(Int(Date().timeIntervalSince(start) * 1000))ms")
        }
        let apple = try await dictionary.lookup("apple")
        precondition(apple.entries[0].translation.contains("苹果"))
        precondition(!apple.entries[0].pronunciations.isEmpty)
        precondition(!apple.entries[0].examples.isEmpty)
        let chinese = try await dictionary.lookup("苹果")
        precondition(chinese.isChinese && chinese.entries[0].translation.lowercased().contains("apple"))
        precondition(chinese.entries[0].pronunciations.contains { $0.word.lowercased() == "apple" })
        for example in apple.entries[0].examples {
            precondition(!example.englishAuthor.isEmpty && !example.chineseAuthor.isEmpty)
            precondition(example.englishID > 0 && example.chineseID > 0)
        }
        for input in ["", "zzzzqxyunrecorded", "' OR 1=1 --", String(repeating: "a", count: 121)] {
            let result = try await dictionary.lookup(input)
            precondition(result.entries.isEmpty, "Unexpected result for invalid input")
        }
        let suggestions = try await dictionary.lookup("appl")
        precondition(suggestions.entries.count <= 8)
        do {
            _ = try await Translator(databaseURL: URL(fileURLWithPath: "/private/tmp/no-such-assistant-dictionary.sqlite")).lookup("apple")
            preconditionFailure("Missing database accepted")
        } catch is Translator.LookupError { }
        print("PASS meanings, IPA, attributed examples, invalid input, missing database")
    }
}
