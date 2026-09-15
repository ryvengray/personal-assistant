import Foundation

enum Calculator {
    static func evaluate(_ text: String) -> String? {
        // Search input is often an unfinished expression. Parse it without
        // NSExpression, whose format initializer can raise an Objective-C exception.
        guard !text.isEmpty, text.utf8.count <= 4096 else { return nil }
        var parser = Parser(characters: Array(text))
        guard let value = parser.expression(), value.isFinite else { return nil }
        parser.skipWhitespace()
        guard parser.index == parser.characters.count else { return nil }
        // Avoid converting a potentially enormous Double to Int (which traps).
        let formatted = String(format: "%.15g", locale: Locale(identifier: "en_US_POSIX"), value == 0 ? 0 : value)
        return "= \(formatted.lowercased())"
    }

    private struct Parser {
        let characters: [Character]
        var index = 0
        var depth = 0

        mutating func skipWhitespace() {
            while index < characters.count && characters[index].isWhitespace { index += 1 }
        }

        mutating func take(_ options: String) -> Character? {
            skipWhitespace()
            guard index < characters.count, options.contains(characters[index]) else { return nil }
            defer { index += 1 }
            return characters[index]
        }

        mutating func expression() -> Double? {
            guard var value = term() else { return nil }
            while let op = take("+-−") {
                guard let rhs = term() else { return nil }
                value = op == "+" ? value + rhs : value - rhs
                guard value.isFinite else { return nil }
            }
            return value
        }

        mutating func term() -> Double? {
            guard var value = factor() else { return nil }
            while let op = take("*/×÷") {
                guard let rhs = factor() else { return nil }
                if op == "/" || op == "÷" {
                    guard rhs != 0 else { return nil }
                    value /= rhs
                } else {
                    value *= rhs
                }
                guard value.isFinite else { return nil }
            }
            return value
        }

        mutating func factor() -> Double? {
            guard depth < 64 else { return nil }
            depth += 1
            defer { depth -= 1 }
            if let sign = take("+-−") {
                guard let value = factor() else { return nil }
                return sign == "+" ? value : -value
            }
            if take("(") != nil {
                guard let value = expression(), take(")") != nil else { return nil }
                return value
            }
            skipWhitespace()
            let start = index
            var digits = 0
            var hasDot = false
            while index < characters.count {
                let char = characters[index]
                if "0123456789".contains(char) {
                    digits += 1
                } else if char == "." && !hasDot {
                    hasDot = true
                } else { break }
                index += 1
            }
            guard digits > 0, let value = Double(String(characters[start..<index])), value.isFinite else { return nil }
            return value
        }
    }
}
