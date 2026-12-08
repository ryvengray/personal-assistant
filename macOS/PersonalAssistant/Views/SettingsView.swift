import AppKit
import Carbon.HIToolbox
import SwiftUI

struct SettingsView: View {
    private enum Destination: String, CaseIterable, Identifiable {
        case general, translate, json, clipboard, scripts, whiteboard, screenshot

        var id: Self { self }
        var title: String {
            switch self {
            case .general: return "通用"
            case .translate: return "翻译"
            case .json: return "JSON"
            case .clipboard: return "剪贴板"
            case .scripts: return "脚本"
            case .whiteboard: return "白板"
            case .screenshot: return "截屏"
            }
        }
        var symbol: String {
            switch self {
            case .general: return "gearshape"
            case .translate: return "character.bubble"
            case .json: return "curlybraces"
            case .clipboard: return "clipboard"
            case .scripts: return "terminal"
            case .whiteboard: return "square.and.pencil"
            case .screenshot: return "camera.viewfinder"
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
                    Label(Destination.general.title, systemImage: Destination.general.symbol)
                        .tag(Destination.general)
                }
                Section("插件") {
                    ForEach([Destination.translate, .json, .clipboard, .scripts, .whiteboard, .screenshot]) { destination in
                        Label(destination.title, systemImage: destination.symbol).tag(destination)
                    }
                }
            }
            .navigationSplitViewColumnWidth(min: 160, ideal: 185, max: 220)
        } detail: {
            Group {
                switch selection {
                case .general: generalSettings
                case .translate: translationSettings
                case .json: jsonSettings
                case .clipboard: clipboardSettings
                case .scripts: ScriptsSettingsView(runner: assistant.scripts)
                case .whiteboard: WhiteboardSettingsView(store: assistant.whiteboard)
                case .screenshot: ScreenshotSettingsView(onStartCapture: { assistant.startScreenshot() })
                }
            }
            .navigationTitle(selection.title)
            .frame(minWidth: 500, minHeight: 430)
        }
        .frame(width: 760, height: 510)
        .onAppear { installKeyMonitor() }
        .onDisappear { removeKeyMonitor() }
    }

    private var generalSettings: some View {
        Form {
            Section("启动与唤起") {
                Toggle("登录时自动启动", isOn: $assistant.launchAtLogin)
                Text("全局快捷键会在应用运行时生效；若与系统或其他应用重复，系统可能不会交给助手。")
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
                Button("立即检查更新…") {
                    updater.checkForUpdates()
                }
                .disabled(!updater.canCheckForUpdates)
            }
            Section("快捷键") {
                shortcutRow(title: "打开/隐藏助手", shortcut: assistant.launcherShortcut,
                            isRecording: recordingTarget == .launcher) {
                    recordingTarget = .launcher
                }
                Text("默认是 ⌘ Space。请先在系统设置中关闭聚焦同一快捷键。")
                    .font(.caption).foregroundStyle(.secondary)

                Divider()
                Text("自定义快捷输入")
                    .font(.headline)
                Text("按下快捷键会打开助手、填入以下文本并自动补一个空格。若文本是插件命令，例如 clipboard，会直接进入对应插件。")
                    .font(.caption).foregroundStyle(.secondary)
                ForEach(assistant.customShortcuts) { definition in
                    VStack(alignment: .leading, spacing: 7) {
                        HStack {
                            shortcutRow(title: "快捷键", shortcut: definition,
                                        isRecording: recordingTarget == .custom(definition.id)) {
                                recordingTarget = .custom(definition.id)
                            }
                            Spacer()
                            Button("移除", role: .destructive) { assistant.removeCustomShortcut(definition) }
                        }
                        TextField("预填文本，例如 clipboard 或 开始记录", text: customShortcutPrefillBinding(definition))
                    }
                    .padding(.vertical, 3)
                }
                Button("添加快捷键") { assistant.addCustomShortcut() }
                if let error = assistant.shortcutError {
                    Label(error, systemImage: "exclamationmark.triangle")
                        .font(.caption).foregroundStyle(.orange)
                }
            }
            Section("新增自定义工具") {
                TextField("命令，例如 en", text: $command)
                TextField("显示名称", text: $title)
                Picker("功能", selection: $kind) {
                    Text("翻译").tag(AssistantTool.Kind.translate)
                    Text("JSON 编辑").tag(AssistantTool.Kind.json)
                    Text("剪贴板").tag(AssistantTool.Kind.clipboard)
                    Text("脚本").tag(AssistantTool.Kind.scripts)
                    Text("白板").tag(AssistantTool.Kind.whiteboard)
                    Text("截屏").tag(AssistantTool.Kind.screenshot)
                }.pickerStyle(.segmented)
                Button("添加") {
                    assistant.addCustomTool(command: command, title: title, kind: kind)
                    command = ""
                    title = ""
                }.disabled(command.trimmingCharacters(in: .whitespaces).isEmpty)
            }
            if !assistant.customTools.isEmpty {
                Section("自定义工具") {
                    ForEach(assistant.customTools) { tool in
                        HStack {
                            Text(tool.command).monospaced()
                            Text(tool.title)
                            Spacer()
                            Button("移除", role: .destructive) {
                                assistant.customTools.removeAll { $0.id == tool.id }
                            }
                        }
                    }
                }
            }
        }
        .formStyle(.grouped)
        .padding(20)
    }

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
        .padding(20)
    }

    private var jsonSettings: some View {
        Form {
            Section("JSON 查看与编辑") {
                Text("输入 json + 空格后粘贴 JSON，即可在编辑器中格式化、查看和修改。")
                Text("JSON 内容仅在当前编辑会话中处理，不会上传网络。")
                    .font(.caption).foregroundStyle(.secondary)
            }
        }
        .formStyle(.grouped)
        .padding(20)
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
        .padding(20)
    }

    private func shortcutRow(title: String, shortcut: ShortcutDefinition, isRecording: Bool,
                             action: @escaping () -> Void) -> some View {
        HStack {
            Text(title)
            Spacer()
            Button(action: action) {
                Text(isRecording ? "请按快捷键…" : shortcut.displayText)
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

private struct ScriptsSettingsView: View {
    @ObservedObject var runner: ScriptRunner

    var body: some View {
        Form {
            Section("本地 Shell 脚本") {
                Text("输入 scripts + 空格或按默认快捷键 ⌥S 打开脚本工具，输入脚本文件名并按回车即可执行，日志将在面板下方实时彩色展示。")
                Text("快捷键可在“通用 → 快捷键”中自定义修改。")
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
        .padding(20)
    }
}

private struct WhiteboardSettingsView: View {
    @ObservedObject var store: WhiteboardStore

    var body: some View {
        Form {
            Section("白板") {
                Text("输入 board + 空格或按默认快捷键 ⌥B 打开白板，支持文字与涂鸦两种模式，适合临时记下内容、粘贴查看细节或随手草图。")
                Text("点击右上角「刷新」（⌘R）会将当前内容自动归档到左侧历史抽屉（⌘\\）并开启空白白板；快捷键可在“通用 → 快捷键”中自定义。")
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
        .padding(20)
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
                Text("按默认快捷键 ⌥A、或在启动器中输入 shot / 截屏即可立即截屏。支持自动识别窗口、自由框选、取色（C）、矩形/椭圆/箭头/画笔/马赛克/文字标注、OCR 文字识别，以及一键悬浮置顶到桌面（P）。")
                Text("悬浮窗支持拖拽移动、滚轮缩放、切换透明度、双击复制图片、右键菜单及 Esc 关闭。")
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
        .padding(20)
        .onAppear {
            hasPermission = ScreenshotService.hasScreenRecordingPermission
        }
    }
}
