import Foundation

// Run with Calculator.swift via swiftc; no AppKit session or app launch needed.
@main struct CalculatorChecks {
    static func main() {
        let valid = [
            "1": "= 1", "1+2": "= 3", "2+3*4": "= 14",
            "18.5 * (3 + 2)": "= 92.5", "8/4/2": "= 1",
            "-2 * (-3 + 1)": "= 4", ".5 + .25": "= 0.75",
            "1+-2": "= -1", "0.1+0.2": "= 0.3", "−3×2÷2": "= -3",
            "999999999999999999999": "= 1e+21"
        ]
        for (input, expected) in valid {
            precondition(Calculator.evaluate(input) == expected, "Wrong result: \(input) → \(Calculator.evaluate(input) ?? "nil")")
        }
        let invalid = ["", " ", "1+", "1-", "1*", "1/", "(", "(1+2", "1+)", ".", "1..2", "1 2", "1/0", "0/0", "2/(3-3)", "微信", "1**2", "2(3)", "1e3", String(repeating: "9", count: 400), String(repeating: "-", count: 100), String(repeating: "(", count: 100) + "1" + String(repeating: ")", count: 100), String(repeating: "1", count: 4097)]
        for input in invalid {
            precondition(Calculator.evaluate(input) == nil, "Invalid expression accepted: \(input)")
        }
        // Exercise every intermediate keystroke, including unfinished operators
        // and parentheses, as well as deletion back to an empty search field.
        for input in valid.keys {
            for length in 0...input.count { _ = Calculator.evaluate(String(input.prefix(length))) }
        }
        print("PASS: \(valid.count) calculations, \(invalid.count) invalid inputs, all typing/deletion prefixes")
    }
}
