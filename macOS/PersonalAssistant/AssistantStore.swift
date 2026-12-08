import AppKit
import Carbon.HIToolbox
import Combine
import ServiceManagement
import SwiftUI

@MainActor
final class AssistantStore: ObservableObject {
    @Published var query = "" {
        didSet {
            selectedIndex = 0
            if query != oldValue, isScriptsToolActive, scripts.hasLogSession {
                scripts.clearLogs()
            }
            scheduleTranslation()
            // Let SwiftUI apply the new query and result hierarchy first. If the
            // window is resized in the same update pass, the search field can
            // briefly jump as the result panel is inserted.
            Task { @MainActor [weak self] in
                await Task.yield()
                guard let self else { return }
                LauncherPanelController.shared.updateLayout(
                    for: query,
                    hasResults: hasResultPanel,
                    isClipboardActive: isClipboardToolActive,
                    isScriptsActive: isScriptsToolActive,
                    isWhiteboardActive: isWhiteboardToolActive
                )
            }
        }
    }
    @Published var focusRequest = UUID()
    @Published var selectedIndex = 0
    @Published var apps: [InstalledApp] = []
    @Published var customTools: [AssistantTool] { didSet { saveTools() } }
    @Published var translationLookup: DictionaryLookup?
    @Published var translationLoading = false
    @Published var translationError: String?
    @Published var copiedTranslation: String?
    private var translationTask: Task<Void, Never>?
    private var translationCopyTask: Task<Void, Never>?
    @Published var jsonToEdit: String?
    @Published var error: String?
    @Published var shouldOpenAccessibilitySettings = false
    @Published var shouldOpenScreenRecordingSettings = false
    @Published var copiedCalculation: String?
    private var copyFeedbackTask: Task<Void, Never>?
    var clipboard: ClipboardMonitor
    var scripts: ScriptRunner
    var whiteboard: WhiteboardStore
    @AppStorage("launchAtLogin") var launchAtLogin = false { didSet { updateLaunchAtLogin() } }
    @AppStorage("defaultWebSearchEngine") var webSearchEngineRawValue: String = WebSearchEngine.google.rawValue
    @Published var launcherShortcut: ShortcutDefinition { didSet { saveShortcutSettings() } }
    @Published var customShortcuts: [ShortcutDefinition] { didSet { saveShortcutSettings() } }
    @Published private(set) var shortcutError: String?

    private let launcher = AppLauncher()
    private let translator: Translator
    private let shortcut = GlobalShortcut()
    private let toolKey = "customTools"
    private let launcherShortcutKey = "launcherShortcut"
    private let customShortcutsKey = "customShortcuts"
    private let scriptsShortcutSeededKey = "didSeedDefaultScriptsShortcut"
    private let whiteboardShortcutSeededKey = "didSeedDefaultWhiteboardShortcut"
    private let screenshotShortcutSeededKey = "didSeedDefaultScreenshotShortcut"
    private var shortcutsEnabled = false

    init(
        dictionaryURL: URL? = nil,
        registerShortcuts: Bool = true,
        clipboard: ClipboardMonitor? = nil,
        scripts: ScriptRunner? = nil,
        whiteboard: WhiteboardStore? = nil
    ) {
        translator = Translator(databaseURL: dictionaryURL)
        self.clipboard = clipboard ?? ClipboardMonitor()
        self.scripts = scripts ?? ScriptRunner()
        self.whiteboard = whiteboard ?? WhiteboardStore()
        customTools = (try? JSONDecoder().decode([AssistantTool].self, from: UserDefaults.standard.data(forKey: "customTools") ?? Data())) ?? []
        launcherShortcut = (try? JSONDecoder().decode(ShortcutDefinition.self, from: UserDefaults.standard.data(forKey: launcherShortcutKey) ?? Data())) ?? .defaultLauncher
        let migratedQuickCommand = UserDefaults.standard.string(forKey: "quickCommand") ?? "translate"
        let savedCustomShortcuts = try? JSONDecoder().decode([ShortcutDefinition].self, from: UserDefaults.standard.data(forKey: customShortcutsKey) ?? Data())
        var initialCustomShortcuts = savedCustomShortcuts ?? [
            .init(keyCode: UInt32(kVK_ANSI_T), modifiers: UInt32(cmdKey | shiftKey), prefill: migratedQuickCommand),
            .defaultScripts,
            .defaultWhiteboard,
            .defaultScreenshot
        ]
        var seededDefaults = false
        if savedCustomShortcuts != nil, !UserDefaults.standard.bool(forKey: scriptsShortcutSeededKey) {
            let hasScriptsPrefill = initialCustomShortcuts.contains {
                $0.prefill.trimmingCharacters(in: .whitespacesAndNewlines).lowercased() == "scripts"
            }
            let hasSameHotkey = initialCustomShortcuts.contains {
                $0.keyCode == ShortcutDefinition.defaultScripts.keyCode &&
                    $0.modifiers == ShortcutDefinition.defaultScripts.modifiers
            }
            if !hasScriptsPrefill && !hasSameHotkey {
                initialCustomShortcuts.append(.defaultScripts)
                seededDefaults = true
            }
        }
        if savedCustomShortcuts != nil, !UserDefaults.standard.bool(forKey: whiteboardShortcutSeededKey) {
            let hasBoardPrefill = initialCustomShortcuts.contains {
                $0.prefill.trimmingCharacters(in: .whitespacesAndNewlines).lowercased() == "board"
            }
            let hasSameHotkey = initialCustomShortcuts.contains {
                $0.keyCode == ShortcutDefinition.defaultWhiteboard.keyCode &&
                    $0.modifiers == ShortcutDefinition.defaultWhiteboard.modifiers
            }
            if !hasBoardPrefill && !hasSameHotkey {
                initialCustomShortcuts.append(.defaultWhiteboard)
                seededDefaults = true
            }
        }
        if savedCustomShortcuts != nil, !UserDefaults.standard.bool(forKey: screenshotShortcutSeededKey) {
            let hasShotPrefill = initialCustomShortcuts.contains {
                $0.prefill.trimmingCharacters(in: .whitespacesAndNewlines).lowercased() == "shot"
            }
            let hasSameHotkey = initialCustomShortcuts.contains {
                $0.keyCode == ShortcutDefinition.defaultScreenshot.keyCode &&
                    $0.modifiers == ShortcutDefinition.defaultScreenshot.modifiers
            }
            if !hasShotPrefill && !hasSameHotkey {
                initialCustomShortcuts.append(.defaultScreenshot)
                seededDefaults = true
            }
        }
        customShortcuts = initialCustomShortcuts
        if registerShortcuts {
            if !UserDefaults.standard.bool(forKey: scriptsShortcutSeededKey) {
                UserDefaults.standard.set(true, forKey: scriptsShortcutSeededKey)
            }
            if !UserDefaults.standard.bool(forKey: whiteboardShortcutSeededKey) {
                UserDefaults.standard.set(true, forKey: whiteboardShortcutSeededKey)
            }
            if !UserDefaults.standard.bool(forKey: screenshotShortcutSeededKey) {
                UserDefaults.standard.set(true, forKey: screenshotShortcutSeededKey)
            }
            if seededDefaults {
                UserDefaults.standard.set(try? JSONEncoder().encode(customShortcuts), forKey: customShortcutsKey)
            }
        }
        shortcutError = nil
        shortcut.onPress = { [weak self] id in Task { @MainActor in self?.handleShortcut(id) } }
        if registerShortcuts {
            shortcutsEnabled = true
            registerConfiguredShortcuts()
        }
        let appLauncher = launcher
        Task.detached(priority: .userInitiated) { [weak self] in
            let discovered = appLauncher.discoverApps()
            await MainActor.run { [weak self] in
                self?.apps = discovered
            }
        }
    }

    var webSearchEngine: WebSearchEngine {
        get { WebSearchEngine(rawValue: webSearchEngineRawValue) ?? .google }
        set {
            objectWillChange.send()
            webSearchEngineRawValue = newValue.rawValue
        }
    }

    var allTools: [AssistantTool] { AssistantTool.defaults + customTools }

    var activeTool: AssistantTool? {
        let input = query.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        return allTools.first { input == $0.command || input.hasPrefix($0.command + " ") }
    }

    var activeToolArgument: String? {
        guard let command = activeTool?.command else { return nil }
        // This value is bound directly to the plugin TextField. Strip only
        // the command separator, preserving whitespace the user is still
        // typing (for example, the space in "heads up").
        return String(query.dropFirst(command.count).drop(while: { $0.isWhitespace }))
    }

    var translationCommand: String? {
        activeTool?.kind == .translate ? activeTool?.command : nil
    }

    var isClipboardToolActive: Bool { activeTool?.kind == .clipboard }

    var isScriptsToolActive: Bool { activeTool?.kind == .scripts }

    var isWhiteboardToolActive: Bool { activeTool?.kind == .whiteboard }

    var clipboardSearchQuery: String? { isClipboardToolActive ? activeToolArgument : nil }

    var scriptsSearchQuery: String? { isScriptsToolActive ? activeToolArgument : nil }

    var whiteboardSearchQuery: String? { isWhiteboardToolActive ? activeToolArgument : nil }

    var filteredClipboardEntries: [ClipboardEntry] {
        guard let query = clipboardSearchQuery?.trimmingCharacters(in: .whitespacesAndNewlines), !query.isEmpty else {
            return clipboard.entries
        }
        return clipboard.entries.filter { $0.content.matches(query) }
    }

    private var resolvedScriptsInput: (matches: [LocalScript], scriptQuery: String, arguments: [String]) {
        scripts.resolveInput(scriptsSearchQuery)
    }

    var filteredScripts: [LocalScript] {
        resolvedScriptsInput.matches
    }

    var scriptMatchQuery: String {
        resolvedScriptsInput.scriptQuery
    }

    var scriptArguments: [String] {
        resolvedScriptsInput.arguments
    }

    var searchPlaceholder: String {
        if isClipboardToolActive { return "筛选剪贴板历史" }
        if isScriptsToolActive { return "输入脚本名，空格后可附加参数" }
        if isWhiteboardToolActive { return "筛选白板历史，或直接在下方记录" }
        return "搜索"
    }

    var translationQuery: String? {
        guard translationCommand != nil else { return nil }
        return activeToolArgument?.trimmingCharacters(in: .whitespacesAndNewlines)
    }

    var hasResultPanel: Bool { translationQuery != nil || isClipboardToolActive || isScriptsToolActive || isWhiteboardToolActive || !results.isEmpty }

    private func scheduleTranslation() {
        translationTask?.cancel()
        translationLookup = nil
        translationError = nil
        copiedTranslation = nil
        guard let argument = translationQuery, !argument.isEmpty else {
            translationLoading = false
            return
        }
        guard argument.count <= 120 else {
            translationLoading = false
            translationError = "请输入 120 字以内的单词或短语。"
            return
        }
        translationLoading = true
        translationTask = Task { [weak self] in
            do {
                try await Task.sleep(for: .milliseconds(120))
                guard let self else { return }
                let lookup = try await self.translator.lookup(argument)
                guard !Task.isCancelled, self.translationQuery == argument else { return }
                self.translationLookup = lookup
                self.translationLoading = false
            } catch {
                guard !Task.isCancelled, let self, self.translationQuery == argument else { return }
                self.translationLoading = false
                self.translationError = error.localizedDescription
            }
        }
    }

    func copyTranslation(_ value: String) {
        NSPasteboard.general.clearContents()
        guard NSPasteboard.general.setString(value, forType: .string) else { error = "复制失败，请重试。"; return }
        translationCopyTask?.cancel()
        copiedTranslation = value
        translationCopyTask = Task { [weak self] in
            do { try await Task.sleep(for: .seconds(1.5)) } catch { return }
            self?.copiedTranslation = nil
        }
    }

    var results: [AssistantItem] {
        if translationQuery != nil || isClipboardToolActive || isScriptsToolActive || isWhiteboardToolActive { return [] }
        let text = query.trimmingCharacters(in: .whitespacesAndNewlines)
        if let calculation = Calculator.evaluate(text) { return [.calculation(calculation)] }
        if text.isEmpty { return [] }
        let lower = text.lowercased()
        let tools = allTools.filter { $0.command.lowercased().hasPrefix(lower) || $0.title.localizedCaseInsensitiveContains(text) }.map(AssistantItem.tool)
        let matches: [(app: InstalledApp, score: Int)] = apps.compactMap { app in
            guard let score = app.matchScore(text) else { return nil }
            return (app, score)
        }
        let ranked = matches.sorted { lhs, rhs in
            if lhs.score != rhs.score { return lhs.score < rhs.score }
            return lhs.app.name.localizedStandardCompare(rhs.app.name) == .orderedAscending
        }
        let appResults = ranked.prefix(12).map { AssistantItem.application($0.app) }
        let items = tools + appResults
        return items.isEmpty ? [.webSearch(query: text, engine: webSearchEngine)] : items
    }

    /// A plugin shortcut restores its in-progress state only when it targets
    /// that same plugin. Returning through the normal launcher starts outside
    /// the plugin, so its command and argument are cleared.
    func showLauncher(prefill: String? = nil) {
        LauncherPanelController.shared.prepareForPresentation()
        if let prefill {
            let targetTool = tool(matchingShortcutPrefill: prefill)
            if targetTool == nil || targetTool?.command != activeTool?.command {
                query = prefill
            }
        } else if activeTool != nil {
            query = ""
        }
        selectedIndex = 0
        LauncherPanelController.shared.show(store: self)
    }

    func toggleLauncher() {
        if LauncherPanelController.shared.isPresented {
            LauncherPanelController.shared.hidePreservingState()
        } else {
            showLauncher()
        }
    }

    func showSettings() {
        NSApp.activate(ignoringOtherApps: true)
        NSApp.sendAction(Selector(("showSettingsWindow:")), to: nil, from: nil)
    }

    func execute(_ item: AssistantItem? = nil) {
        let value = query.trimmingCharacters(in: .whitespacesAndNewlines)
        if let tool = allTools.first(where: { value == $0.command || value.hasPrefix($0.command + " ") }) {
            execute(tool: tool, argument: String(value.dropFirst(tool.command.count)).trimmingCharacters(in: .whitespaces))
            return
        }
        guard let item else { return }
        switch item {
        case .application(let app):
            // Preserve the current search so the next global invocation restores it.
            LauncherPanelController.shared.hidePreservingState()
            NSWorkspace.shared.openApplication(at: app.url, configuration: .init())
        case .tool(let tool):
            if tool.kind == .screenshot {
                startScreenshot()
            } else {
                query = tool.command + " "; focusRequest = UUID()
            }
        case .calculation(let result): copyCalculation(result)
        case .webSearch(let query, let engine): searchWeb(for: query, engine: engine)
        }
    }

    private func searchWeb(for query: String, engine: WebSearchEngine) {
        guard let url = engine.searchURL(for: query) else {
            error = "无法创建搜索链接，请重试。"
            return
        }
        LauncherPanelController.shared.hidePreservingState()
        NSWorkspace.shared.open(url)
    }

    func copyCalculation(_ result: String) {
        let value = result.hasPrefix("= ") ? String(result.dropFirst(2)) : result
        NSPasteboard.general.clearContents()
        guard NSPasteboard.general.setString(value, forType: .string) else {
            error = "复制失败，请重试。"
            return
        }
        copyFeedbackTask?.cancel()
        copiedCalculation = result
        copyFeedbackTask = Task { [weak self] in
            do { try await Task.sleep(for: .seconds(1.5)) } catch { return }
            self?.copiedCalculation = nil
        }
    }

    func moveSelection(by offset: Int) {
        if isWhiteboardToolActive || (isScriptsToolActive && scripts.hasLogSession) { return }
        let count: Int
        if translationQuery != nil { count = translationLookup?.entries.count ?? 0 }
        else if isClipboardToolActive { count = filteredClipboardEntries.count }
        else if isScriptsToolActive { count = filteredScripts.count }
        else { count = results.count }
        guard count > 0 else { return }
        selectedIndex = min(max(selectedIndex + offset, 0), count - 1)
    }

    func executeSelection() {
        if isClipboardToolActive, let entry = filteredClipboardEntries[safe: selectedIndex] {
            copyClipboard(entry)
        } else if isScriptsToolActive {
            if scripts.hasLogSession {
                if !scripts.runState.isRunning, let active = scripts.activeScript {
                    runScript(active, arguments: scripts.activeArguments)
                }
            } else if let script = filteredScripts[safe: selectedIndex] {
                runScript(script, arguments: scriptArguments)
            } else if scripts.scripts.isEmpty {
                pickScriptFiles()
            }
        } else if let lookup = translationLookup, lookup.entries[safe: selectedIndex] != nil {
            confirmTranslationSuggestion(lookup)
        } else {
            execute(results[safe: selectedIndex])
        }
    }

    func runScript(_ script: LocalScript, arguments: [String]? = nil) {
        scripts.run(script, arguments: arguments ?? scriptArguments)
    }

    func closeScriptOutput() {
        scripts.clearLogs()
        if let tool = activeTool, tool.kind == .scripts {
            let base = tool.command + " "
            if query != base {
                query = base
            }
        }
        focusRequest = UUID()
    }

    func pickScriptFiles() {
        LauncherPanelController.shared.performWithAuxiliaryModal(store: self) {
            self.scripts.pickScriptsFromPanel()
        }
    }

    func copyClipboard(_ entry: ClipboardEntry) {
        clipboard.copy(entry)
        switch LauncherPanelController.shared.automaticPasteReadiness() {
        case .ready:
            break
        case .accessibilityPermissionRequired:
            shouldOpenAccessibilitySettings = true
            let appName = (Bundle.main.object(forInfoDictionaryKey: "CFBundleDisplayName") as? String)
                ?? (Bundle.main.object(forInfoDictionaryKey: "CFBundleName") as? String)
                ?? "PAS"
            error = "内容已复制。要自动粘贴，请在“系统设置 → 隐私与安全性 → 辅助功能”中允许 \(appName)（若列表里已开启，请先点减号移除后再重新添加），然后重新选择该条目。"
            return
        case .noPreviousApplication:
            shouldOpenAccessibilitySettings = false
            error = "内容已复制，但没有识别到唤起前的应用。请先在要输入内容的应用中使用全局快捷键打开剪贴板。"
            return
        }
        LauncherPanelController.shared.hidePreservingState()
        LauncherPanelController.shared.pasteIntoPreviousApplication { [weak self] message in
            guard let self else { return }
            self.shouldOpenAccessibilitySettings = false
            self.error = message
            LauncherPanelController.shared.show(store: self)
        }
    }

    func openAccessibilitySettings() {
        shouldOpenAccessibilitySettings = false
        LauncherPanelController.shared.openAccessibilitySettings()
    }

    func openScreenRecordingSettings() {
        shouldOpenScreenRecordingSettings = false
        ScreenshotService.openScreenRecordingSettings()
    }

    func startScreenshot() {
        ScreenshotOverlayController.shared.startCapture { [weak self] message, needsPermission in
            guard let self else { return }
            self.shouldOpenAccessibilitySettings = false
            self.shouldOpenScreenRecordingSettings = needsPermission
            self.error = message
            LauncherPanelController.shared.show(store: self)
        }
    }

    /// Exact results are already the requested lookup. Only suggestion chips
    /// may replace the search text and start another query.
    func confirmTranslationSuggestion(_ lookup: DictionaryLookup? = nil) {
        guard let lookup = lookup ?? translationLookup, lookup.isSuggestion,
              let entry = lookup.entries[safe: selectedIndex], let command = translationCommand else { return }
        let completed = command + " " + entry.word
        guard query != completed else { return }
        query = completed
        focusRequest = UUID()
    }

    func cancelCurrentStep() {
        if isScriptsToolActive && scripts.hasLogSession {
            closeScriptOutput()
        } else if let tool = activeTool, let argument = activeToolArgument, !argument.isEmpty {
            query = tool.command + " "
        } else if activeTool != nil {
            query = ""
        } else if !query.isEmpty {
            query = ""
            selectedIndex = 0
        } else {
            LauncherPanelController.shared.hidePreservingState()
            LauncherPanelController.shared.restorePreviousApplication()
        }
    }

    func dismissLauncher() {
        if isScriptsToolActive && scripts.hasLogSession {
            closeScriptOutput()
            return
        }
        LauncherPanelController.shared.hidePreservingState()
        LauncherPanelController.shared.restorePreviousApplication()
    }

    /// When a plugin badge owns the command prefix, a backspace on an empty
    /// argument should still let the user leave that plugin naturally.
    func removeEmptyToolPrefix() -> Bool {
        if isScriptsToolActive && scripts.hasLogSession {
            return true
        }
        guard activeTool != nil, activeToolArgument?.isEmpty != false else { return false }
        query = ""
        return true
    }

    func execute(tool: AssistantTool, argument: String) {
        switch tool.kind {
        case .translate:
            query = tool.command + " " + argument
        case .json:
            jsonToEdit = argument
        case .clipboard:
            // Keep the command active so the history panel is presented even
            // when the user confirms the bare `clipboard` command.
            query = tool.command + " "
        case .scripts:
            query = tool.command + " " + argument
            let resolved = scripts.resolveInput(argument)
            if !resolved.scriptQuery.isEmpty, let script = resolved.matches.first {
                runScript(script, arguments: resolved.arguments)
            }
        case .whiteboard:
            query = tool.command + " " + argument
        case .screenshot:
            startScreenshot()
        }
    }

    func addCustomTool(command: String, title: String, kind: AssistantTool.Kind) {
        let trimmed = command.trimmingCharacters(in: .whitespaces).lowercased()
        guard !trimmed.isEmpty, !allTools.contains(where: { $0.command == trimmed }) else { return }
        let symbol: String
        switch kind {
        case .translate: symbol = "character.bubble"
        case .json: symbol = "curlybraces"
        case .clipboard: symbol = "clipboard"
        case .scripts: symbol = "terminal"
        case .whiteboard: symbol = "square.and.pencil"
        case .screenshot: symbol = "camera.viewfinder"
        }
        customTools.append(.init(id: UUID().uuidString, title: title.isEmpty ? trimmed : title, command: trimmed, hint: "\(trimmed) + 空格", symbol: symbol, kind: kind))
    }

    func addCustomShortcut() {
        customShortcuts.append(.init())
    }

    func updateCustomShortcut(_ definition: ShortcutDefinition) {
        guard let index = customShortcuts.firstIndex(where: { $0.id == definition.id }) else { return }
        customShortcuts[index] = definition
    }

    func removeCustomShortcut(_ definition: ShortcutDefinition) {
        customShortcuts.removeAll { $0.id == definition.id }
    }

    private func handleShortcut(_ id: UInt32) {
        if id == 1 {
            toggleLauncher()
            return
        }
        let index = Int(id) - 2
        guard let definition = customShortcuts[safe: index] else { return }
        let text = definition.prefill.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !text.isEmpty else { return }
        if tool(matchingShortcutPrefill: text)?.kind == .screenshot {
            startScreenshot()
            return
        }
        showLauncher(prefill: text + " ")
    }

    private func tool(matchingShortcutPrefill prefill: String) -> AssistantTool? {
        let text = prefill.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        return allTools.first { text == $0.command || text.hasPrefix($0.command + " ") }
    }

    private func saveShortcutSettings() {
        UserDefaults.standard.set(try? JSONEncoder().encode(launcherShortcut), forKey: launcherShortcutKey)
        UserDefaults.standard.set(try? JSONEncoder().encode(customShortcuts), forKey: customShortcutsKey)
        registerConfiguredShortcuts()
    }

    private func registerConfiguredShortcuts() {
        guard shortcutsEnabled, let launcherKeyCode = launcherShortcut.keyCode else { return }
        var registrations = [GlobalShortcutRegistration(id: 1, keyCode: launcherKeyCode, modifiers: launcherShortcut.modifiers)]
        for (index, definition) in customShortcuts.enumerated() where definition.isRegisterable {
            guard let keyCode = definition.keyCode else { continue }
            registrations.append(.init(id: UInt32(index + 2), keyCode: keyCode, modifiers: definition.modifiers))
        }
        let failed = shortcut.register(registrations)
        shortcutError = failed.isEmpty ? nil : "部分快捷键未能注册，可能与系统或其他应用冲突。"
    }

    private func saveTools() { UserDefaults.standard.set(try? JSONEncoder().encode(customTools), forKey: toolKey) }
    private func updateLaunchAtLogin() {
        if launchAtLogin { try? SMAppService.mainApp.register() }
        else { try? SMAppService.mainApp.unregister() }
    }
}
