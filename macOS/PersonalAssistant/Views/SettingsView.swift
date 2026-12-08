import AppKit
import Carbon.HIToolbox
import SwiftUI

struct SettingsView: View {
    private enum Destination: String, CaseIterable, Identifiable {
        case general, shortcuts, customTools, screenshot, whiteboard, scripts, clipboard, translate, json

        var id: Self { self }
        var title: String {
            switch self {
            case .general: return "通用"
            case .shortcuts: return "快捷键"
            case .customTools: return "自定义工具"
            case .screenshot: return "截屏"
            case .whiteboard: return "白板"
            case .scripts: return "脚本"
            case .clipboard: return "剪贴板"
            case .translate: return "翻译"
            case .json: return "JSON"
            }
        }
        var symbol: String {
            switch self {
            case .general: return "gearshape"
            case .shortcuts: return "command"
            case .customTools: return "wrench.and.screwdriver"
            case .screenshot: return "camera.viewfinder"
            case .whiteboard: return "square.and.pencil"
            case .scripts: return "terminal"
            case .clipboard: return "clipboard"
            case .translate: return "character.bubble"
            case .json: return "curlybraces"
            }
        }
    }

    private enum RecordingTarget: Hashable {
        case launcher
        case custom(UUID)
    }

    @EnvironmentObject private var assistant: AssistantStore
    @EnvironmentObject private var updater: AppUpdater
    @State private var selection: Destination = .general
    @State private var command = ""
    @State private var title = ""
    @State private var kind: AssistantTool.Kind = .translate
    @State private var recordingTarget: RecordingTarget?
    @State private var localKeyMonitor: Any?

    var body: some View {
        NavigationSplitView {
            List(selection: $selection) {
                Section("应用") {
                    ForEach([Destination.general, .shortcuts, .customTools]) { destination in
                        Label(destination.title, systemImage: destination.symbol).tag(destination)
                    }
                }
                Section("插件") {
                    ForEach([Destination.screenshot, .whiteboard, .scripts, .clipboard, .translate, .json]) { destination in
                        Label(destination.title, systemImage: destination.symbol).tag(destination)
                    }
                }
            }
            .navigationSplitViewColumnWidth(min: 165, ideal: 185, max: 215)
        } detail: {
            Group {
                switch selection {
                case .general: generalSettings
                case .shortcuts: shortcutsSettings
                case .customTools: customToolsSettings
                case .screenshot: ScreenshotSettingsView(onStartCapture: { assistant.startScreenshot() })
                case .whiteboard: WhiteboardSettingsView(store: assistant.whiteboard)
                case .scripts: ScriptsSettingsView(runner: assistant.scripts)
                case .clipboard: clipboardSettings
                case .translate: translationSettings
                case .json: jsonSettings
                }
            }
            .navigationTitle(selection.title)
            .frame(minWidth: 520, minHeight: 460)
        }
        .frame(width: 780, height: 540)
        .background(SettingsWindowFrontmostAccessor())
        .onAppear { installKeyMonitor() }
        .onDisappear { removeKeyMonitor() }
    }

    // MARK: - General

    private var generalSettings: some View {
        Form {
            Section("启动与行为") {
                Toggle("登录时自动启动", isOn: $assistant.launchAtLogin)
                Text("PAS 常驻菜单栏；按下主快捷键或从聚焦搜索打开 PAS 均可唤起主面板。")
                    .font(.caption).foregroundStyle(.secondary)
            }

            Section("默认网页搜索") {
                Picker("未匹配到结果时使用", selection: webSearchEngineBinding) {
                    ForEach(WebSearchEngine.allCases) { engine in
                        Text(engine.displayName).tag(engine)
                    }
                }
                .pickerStyle(.menu)
                Text("在主搜索栏输入内容且未命中应用、计算或插件时，按回车会直接在默认浏览器中使用「\(assistant.webSearchEngine.displayName)」搜索。")
                    .font(.caption).foregroundStyle(.secondary)
            }

            Section("软件更新") {
                HStack {
                    Text("当前版本")
                    Spacer()
                    Text(updater.currentVersionDisplay)
                        .foregroundStyle(.secondary)
                        .monospaced()
                }
                Toggle("自动检查更新", isOn: $updater.automaticallyChecksForUpdates)
                HStack {
                    Button("立即检查更新…") {
                        updater.checkForUpdates()
                    }
                    .disabled(!updater.canCheckForUpdates)
                    Spacer()
                }
            }
        }
        .formStyle(.grouped)
        .padding(.horizontal, 12)
    }

    // MARK: - Shortcuts

    private var shortcutsSettings: some View {
        Form {
            Section("主唤起快捷键") {
                shortcutRow(
                    title: "打开 / 隐藏助手",
                    shortcut: assistant.launcherShortcut,
                    isRecording: recordingTarget == .launcher
                ) {
                    recordingTarget = .launcher
                }
                Text("默认是 ⌘ Space。请先在「系统设置 → 键盘 → 键盘快捷键 → 聚焦」中关闭或修改同一快捷键。")
                    .font(.caption).foregroundStyle(.secondary)
            }

            Section("插件与自定义快捷输入") {
                Text("按下对应快捷键会直接进入插件（如 shot 立即截屏、board 打开白板、scripts 打开脚本），或填入指定预填文本并补一个空格。")
                    .font(.caption).foregroundStyle(.secondary)

                ForEach(assistant.customShortcuts) { definition in
                    HStack(spacing: 10) {
                        Button {
                            recordingTarget = .custom(definition.id)
                        } label: {
                            Text(recordingTarget == .custom(definition.id) ? "请按快捷键…" : definition.displayText)
                                .monospaced()
                                .frame(minWidth: 96)
                        }
                        .buttonStyle(.bordered)
                        .tint(recordingTarget == .custom(definition.id) ? .accentColor : nil)

                        TextField("预填命令或文本，例如 shot / board / clipboard", text: customShortcutPrefillBinding(definition))
                            .textFieldStyle(.roundedBorder)

                        Button(role: .destructive) {
                            assistant.removeCustomShortcut(definition)
                        } label: {
                            Image(systemName: "trash")
                        }
                        .buttonStyle(.borderless)
                        .help("移除此快捷键")
                    }
                    .padding(.vertical, 2)
                }

                HStack {
                    Button {
                        assistant.addCustomShortcut()
                    } label: {
                        Label("添加快捷键", systemImage: "plus")
                    }
                    Spacer()
                    if recordingTarget != nil {
                        Text("按 Esc 取消录制")
                            .font(.caption)
                            .foregroundStyle(.secondary)
                    }
                }

                if let error = assistant.shortcutError {
                    Label(error, systemImage: "exclamationmark.triangle")
                        .font(.caption)
                        .foregroundStyle(.orange)
                }
            }
        }
        .formStyle(.grouped)
        .padding(.horizontal, 12)
    }

    // MARK: - Custom Tools

    private var customToolsSettings: some View {
        Form {
            Section("新增命令别名") {
                TextField("触发命令，例如 en / s / wb", text: $command)
                TextField("显示名称（可选）", text: $title)
                Picker("绑定功能", selection: $kind) {
                    Text("翻译").tag(AssistantTool.Kind.translate)
                    Text("JSON 查看与编辑").tag(AssistantTool.Kind.json)
                    Text("剪贴板历史").tag(AssistantTool.Kind.clipboard)
                    Text("本地脚本").tag(AssistantTool.Kind.scripts)
                    Text("白板").tag(AssistantTool.Kind.whiteboard)
                    Text("截屏").tag(AssistantTool.Kind.screenshot)
                }
                .pickerStyle(.menu)
                Button("添加自定义工具") {
                    assistant.addCustomTool(command: command, title: title, kind: kind)
                    command = ""
                    title = ""
                }
                .disabled(command.trimmingCharacters(in: .whitespaces).isEmpty)
            }

            Section("已添加的自定义工具（\(assistant.customTools.count)）") {
                if assistant.customTools.isEmpty {
                    Text("尚未添加自定义命令别名。你可以在上方为常用插件绑定更短的触发命令。")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                } else {
                    ForEach(assistant.customTools) { tool in
                        HStack(spacing: 10) {
                            Image(systemName: tool.symbol)
                                .foregroundStyle(.secondary)
                                .frame(width: 18)
                            Text(tool.command)
                                .fontWeight(.medium)
                                .monospaced()
                            Text(tool.title)
                                .foregroundStyle(.secondary)
                            Spacer()
                            Button("移除", role: .destructive) {
                                assistant.customTools.removeAll { $0.id == tool.id }
                            }
                            .controlSize(.small)
                        }
                        .padding(.vertical, 2)
                    }
                }
            }
        }
        .formStyle(.grouped)
        .padding(.horizontal, 12)
    }

    // MARK: - Plugin Settings

    private var translationSettings: some View {
        Form {
            Section("离线中英词典") {
                Text("输入 translate + 空格后查词，自动识别中英方向。无需联网或 API 密钥。")
                Text("音标和释义来自词库，双语例句来自 Tatoeba；缺失内容不自动生成。")
                    .font(.caption).foregroundStyle(.secondary)
            }
            Section("数据来源与许可") {
                Text(OfflineDictionaryCredits.text).font(.caption).textSelection(.enabled)
            }
        }
        .formStyle(.grouped)
        .padding(.horizontal, 12)
    }

    private var jsonSettings: some View {
        Form {
            Section("JSON 查看与编辑") {
                Text("输入 json + 空格后粘贴 JSON，即可在编辑器中格式化、压缩、搜索和修改。")
                Text("JSON 内容仅在当前编辑会话中处理，不会上传网络。")
                    .font(.caption).foregroundStyle(.secondary)
            }
        }
        .formStyle(.grouped)
        .padding(.horizontal, 12)
    }

    private var clipboardSettings: some View {
        Form {
            Section("历史保存") {
                Toggle("持久化保存剪贴板历史", isOn: $assistant.clipboard.persistenceEnabled)
                Text("开启后，文字与图片历史会保存到本机；下次启动助手时自动恢复。关闭会删除已保存的历史，但不会影响当前剪贴板内容。")
                    .font(.caption).foregroundStyle(.secondary)
            }
            Section("保留规则") {
                Picker("保留天数", selection: $assistant.clipboard.retentionDays) {
                    Text("1 天").tag(1)
                    Text("7 天").tag(7)
                    Text("30 天").tag(30)
                    Text("90 天").tag(90)
                    Text("365 天").tag(365)
                }
                Picker("最大条数", selection: $assistant.clipboard.maximumEntries) {
                    Text("10 条").tag(10)
                    Text("25 条").tag(25)
                    Text("50 条").tag(50)
                    Text("100 条").tag(100)
                }
                Text("当前历史：\(assistant.clipboard.entries.count) 条。超过任一限制的旧记录会自动删除。")
                    .font(.caption).foregroundStyle(.secondary)
            }
            .disabled(!assistant.clipboard.persistenceEnabled)
            Section("数据管理") {
                Button("清空剪贴板历史", role: .destructive) { assistant.clipboard.clearHistory() }
                    .disabled(assistant.clipboard.entries.isEmpty)
                Text("会清空助手保存的历史，不会清空 macOS 当前剪贴板。")
                    .font(.caption).foregroundStyle(.secondary)
            }
        }
        .formStyle(.grouped)
        .padding(.horizontal, 12)
    }

    // MARK: - Helpers

    private var webSearchEngineBinding: Binding<WebSearchEngine> {
        Binding(
            get: { assistant.webSearchEngine },
            set: { assistant.webSearchEngine = $0 }
        )
    }

    private func shortcutRow(
        title: String,
        shortcut: ShortcutDefinition,
        isRecording: Bool,
        action: @escaping () -> Void
    ) -> some View {
        HStack {
            Text(title)
            Spacer()
            Button(action: action) {
                Text(isRecording ? "请按快捷键…" : shortcut.displayText)
                    .monospaced()
                    .frame(minWidth: 112)
            }
            .buttonStyle(.bordered)
            .tint(isRecording ? .accentColor : nil)
        }
    }

    private func customShortcutPrefillBinding(_ definition: ShortcutDefinition) -> Binding<String> {
        Binding(
            get: { assistant.customShortcuts.first(where: { $0.id == definition.id })?.prefill ?? "" },
            set: { value in
                var updated = definition
                updated.prefill = value
                assistant.updateCustomShortcut(updated)
            }
        )
    }

    private func installKeyMonitor() {
        guard localKeyMonitor == nil else { return }
        localKeyMonitor = NSEvent.addLocalMonitorForEvents(matching: .keyDown) { event in
            guard let target = recordingTarget else { return event }
            if event.keyCode == UInt16(kVK_Escape) {
                recordingTarget = nil
                return nil
            }
            let modifiers = ShortcutDefinition.carbonModifiers(for: event.modifierFlags)
            guard ShortcutDefinition.hasGlobalModifier(modifiers) else { return nil }
            switch target {
            case .launcher:
                assistant.launcherShortcut = .init(keyCode: UInt32(event.keyCode), modifiers: modifiers)
            case .custom(let id):
                guard var definition = assistant.customShortcuts.first(where: { $0.id == id }) else { return nil }
                definition.keyCode = UInt32(event.keyCode)
                definition.modifiers = modifiers
                assistant.updateCustomShortcut(definition)
            }
            recordingTarget = nil
            return nil
        }
    }

    private func removeKeyMonitor() {
        if let localKeyMonitor { NSEvent.removeMonitor(localKeyMonitor) }
        localKeyMonitor = nil
        recordingTarget = nil
    }
}

/// Ensures the Settings window always activates and comes to the very front
/// even though PAS runs as a menu-bar `.accessory` app.
private struct SettingsWindowFrontmostAccessor: NSViewRepresentable {
    func makeNSView(context: Context) -> NSView {
        let view = NSView()
        DispatchQueue.main.async {
            Self.bringToFront(view.window)
        }
        return view
    }

    func updateNSView(_ nsView: NSView, context: Context) {
        DispatchQueue.main.async {
            Self.bringToFront(nsView.window)
        }
    }

    private static func bringToFront(_ window: NSWindow?) {
        guard let window else { return }
        NSApp.activate(ignoringOtherApps: true)
        window.makeKeyAndOrderFront(nil)
        window.orderFrontRegardless()
    }
}

private struct ScriptsSettingsView: View {
    @ObservedObject var runner: ScriptRunner

    var body: some View {
        Form {
            Section("本地 Shell 脚本") {
                Text("输入 scripts + 空格或按默认快捷键 ⌥S 打开脚本工具，输入脚本文件名（支持空格后附加参数）按回车即可执行，日志实时彩色展示。")
                Text("快捷键可在“应用 → 快捷键”中自定义修改。")
                    .font(.caption).foregroundStyle(.secondary)
                Button {
                    runner.pickScriptsFromPanel()
                } label: {
                    Label("选择本地脚本文件…", systemImage: "folder.badge.plus")
                }
            }

            Section("自带脚本（\(runner.builtInScripts.count)）") {
                ForEach(runner.builtInScripts) { script in
                    HStack(spacing: 10) {
                        Image(systemName: "terminal")
                            .foregroundStyle(Color(red: 0.44, green: 0.82, blue: 0.94))
                            .frame(width: 18)
                        VStack(alignment: .leading, spacing: 2) {
                            HStack(spacing: 6) {
                                Text(script.displayTitle).fontWeight(.medium).monospaced()
                                Text("内置")
                                    .font(.caption2)
                                    .foregroundStyle(.secondary)
                                    .padding(.horizontal, 6).padding(.vertical, 1.5)
                                    .background(.primary.opacity(0.08), in: Capsule())
                            }
                            Text(script.displaySubtitle)
                                .font(.caption)
                                .foregroundStyle(.secondary)
                        }
                        Spacer()
                    }
                    .padding(.vertical, 2)
                }
            }

            Section("自定义本地脚本（\(runner.userScripts.count)）") {
                if runner.userScripts.isEmpty {
                    Text("尚未添加自定义脚本。点击上方按钮选择本地 .sh、.zsh、.bash 等脚本文件。")
                        .font(.caption).foregroundStyle(.secondary)
                } else {
                    ForEach(runner.userScripts) { script in
                        HStack(spacing: 10) {
                            Image(systemName: script.fileExists ? "terminal" : "exclamationmark.triangle")
                                .foregroundStyle(script.fileExists ? Color.accentColor : Color.orange)
                                .frame(width: 18)
                            VStack(alignment: .leading, spacing: 2) {
                                HStack(spacing: 6) {
                                    Text(script.fileName).fontWeight(.medium)
                                    if !script.fileExists {
                                        Text("文件不存在")
                                            .font(.caption2)
                                            .foregroundStyle(.orange)
                                    }
                                }
                                Text(script.displayPath)
                                    .font(.caption)
                                    .foregroundStyle(.secondary)
                                    .lineLimit(1)
                                    .truncationMode(.middle)
                            }
                            Spacer()
                            if script.fileExists {
                                Button("显示") {
                                    runner.revealInFinder(script)
                                }
                                .buttonStyle(.bordered)
                                .controlSize(.small)
                            }
                            Button("移除", role: .destructive) {
                                runner.removeScript(script)
                            }
                            .controlSize(.small)
                        }
                        .padding(.vertical, 2)
                    }
                }
            }

            Section("列表管理") {
                Button("清空自定义脚本列表", role: .destructive) {
                    runner.clearScripts()
                }
                .disabled(runner.userScripts.isEmpty)
                Text("仅从助手列表中移除自定义记录，不影响自带脚本，也不会删除磁盘上的本地脚本文件。")
                    .font(.caption).foregroundStyle(.secondary)
            }
        }
        .formStyle(.grouped)
        .padding(.horizontal, 12)
    }
}

private struct WhiteboardSettingsView: View {
    @ObservedObject var store: WhiteboardStore

    var body: some View {
        Form {
            Section("白板") {
                Text("输入 board + 空格或按默认快捷键 ⌥B 打开白板，支持 Markdown 文字（实时高亮与 ⌘E 渲染预览）与涂鸦画板两种模式。")
                Text("点击右上角「刷新」（⌘R）会将当前内容自动归档到左侧历史抽屉（⌘\\）并开启空白白板；快捷键可在“应用 → 快捷键”中自定义。")
                    .font(.caption).foregroundStyle(.secondary)
            }
            Section("历史记录管理") {
                HStack {
                    Text("已归档历史")
                    Spacer()
                    Text("\(store.history.count) 条")
                        .foregroundStyle(.secondary)
                        .monospaced()
                }
                Button("清空所有白板历史", role: .destructive) {
                    store.clearAllHistory()
                }
                .disabled(store.history.isEmpty)
                Text("仅清空已保存的历史记录，不会清空当前正在编辑的白板内容。")
                    .font(.caption).foregroundStyle(.secondary)
            }
        }
        .formStyle(.grouped)
        .padding(.horizontal, 12)
    }
}

private struct ScreenshotSettingsView: View {
    let onStartCapture: () -> Void
    @ObservedObject private var pinned = PinnedScreenshotManager.shared
    @AppStorage("screenshotAutoSaveToDesktop") private var autoSaveToDesktop = false
    @State private var hasPermission = ScreenshotService.hasScreenRecordingPermission

    var body: some View {
        Form {
            Section("截屏与桌面悬浮") {
                Text("按默认快捷键 ⌥A、或在启动器中输入 shot / 截屏即可立即截屏。支持自动锁定窗口、自由框选、取色（C）、矩形/椭圆/箭头/画笔/马赛克/文字标注、离线 OCR 文字识别，以及一键悬浮置顶到桌面（P）。")
                Text("悬浮窗支持拖拽移动、滚轮/双指捏合缩放、悬停按钮缩放与透明度调节、双击复制及 Esc 关闭。")
                    .font(.caption).foregroundStyle(.secondary)
                Button {
                    onStartCapture()
                } label: {
                    Label("立即截屏 (⌥A)", systemImage: "camera.viewfinder")
                }
            }
            Section("权限与行为") {
                HStack {
                    Text("屏幕录制权限")
                    Spacer()
                    Text(hasPermission ? "已授权" : "未授权")
                        .foregroundStyle(hasPermission ? .green : .orange)
                        .font(.caption)
                }
                if !hasPermission {
                    Button("打开系统屏幕录制设置…") {
                        ScreenshotService.openScreenRecordingSettings()
                    }
                }
                Toggle("复制截屏时自动保存一份到桌面", isOn: $autoSaveToDesktop)
            }
            Section("当前悬浮截屏") {
                HStack {
                    Text("已悬浮窗口")
                    Spacer()
                    Text("\(pinned.activeCount) 个")
                        .foregroundStyle(.secondary)
                        .monospaced()
                }
                Button("关闭所有悬浮截屏", role: .destructive) {
                    pinned.closeAll()
                }
                .disabled(pinned.activeCount == 0)
            }
        }
        .formStyle(.grouped)
        .padding(.horizontal, 12)
        .onAppear {
            hasPermission = ScreenshotService.hasScreenRecordingPermission
        }
    }
}
