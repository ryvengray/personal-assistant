import Foundation

@main struct TranslationFlowChecks {
    @MainActor static func main() async throws {
        let store = AssistantStore(dictionaryURL: URL(fileURLWithPath: CommandLine.arguments[1]), registerShortcuts: false)
        store.query = "translate "
        precondition(store.translationQuery == "" && store.hasResultPanel && store.results.isEmpty)
        store.query = "translate apple"
        try await Task.sleep(for: .milliseconds(1000))
        precondition(store.translationLookup?.entries.first?.word.lowercased() == "apple", store.translationError ?? "No translation")
        store.query = "translate school"
        store.query = "translate 苹果"
        try await Task.sleep(for: .milliseconds(1000))
        precondition(store.translationLookup?.isChinese == true)
        precondition(store.translationLookup?.entries.first?.word == "苹果")
        let exactChineseQuery = store.query
        store.executeSelection()
        precondition(store.query == exactChineseQuery, "Exact Chinese lookup must not trigger a second query")
        store.query = "translate translati"
        try await Task.sleep(for: .milliseconds(1000))
        precondition(store.translationLookup?.isSuggestion == true)
        store.executeSelection()
        precondition(store.query == "translate translation", "Suggestion confirmation did not complete")
        store.cancelCurrentStep()
        precondition(store.query == "translate " && store.translationLookup == nil)
        store.cancelCurrentStep()
        precondition(store.query == "" && !store.hasResultPanel)
        store.query = "translate apple"
        store.cancelCurrentStep()
        precondition(store.query == "translate ", "First Esc should preserve the translation tool")
        store.cancelCurrentStep()
        precondition(store.query.isEmpty, "Second Esc should exit the translation tool")
        store.query = "json {\"name\":\"assistant\"}"
        store.cancelCurrentStep()
        precondition(store.query == "json ", "First Esc should preserve JSON tool context")
        store.cancelCurrentStep()
        precondition(store.query.isEmpty, "Second Esc should exit JSON tool context")
        store.query = "微信"
        store.cancelCurrentStep()
        precondition(store.query.isEmpty, "Esc should clear ordinary search")
        store.query = "translate apple"
        store.query = "微信"
        try await Task.sleep(for: .milliseconds(400))
        precondition(store.translationLookup == nil && !store.results.isEmpty)
        store.query = "1+2"
        precondition(store.results.first?.title == "= 3")
        store.query = "json"
        precondition(store.translationQuery == nil)
        print("PASS live translation, latest-query wins, Esc steps, returning to app search, calculator and JSON routing")
    }
}
