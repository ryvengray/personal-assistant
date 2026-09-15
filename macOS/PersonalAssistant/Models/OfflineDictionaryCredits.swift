import Foundation

enum OfflineDictionaryCredits {
    static var text: String {
        guard let url = Bundle.main.url(forResource: "Dictionary-LICENSES", withExtension: "txt")
            ?? Bundle.main.url(forResource: "Dictionary-LICENSES", withExtension: "txt", subdirectory: "Resources"),
              let text = try? String(contentsOf: url, encoding: .utf8) else {
            return "ECDICT (MIT) · CC-CEDICT (CC BY-SA 4.0) · Tatoeba (CC BY 2.0 FR)。完整来源请查看项目 macOS/DICTIONARY.md。"
        }
        return text
    }
}
