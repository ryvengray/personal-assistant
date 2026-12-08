import SwiftUI

struct LauncherView: View {
    @EnvironmentObject private var assistant: AssistantStore
    @FocusState private var focused: Bool

    var body: some View {
        launcherBody
            .padding(8)
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
            .background(Color.clear)
            .containerBackground(.clear, for: .window)
            .preferredColorScheme(.dark)
            .onAppear { if !assistant.isWhiteboardToolActive { focused = true } }
            .onChange(of: assistant.focusRequest) {
                if !assistant.isWhiteboardToolActive {
                    focused = true
                }
            }
            .onChange(of: assistant.query) { assistant.selectedIndex = 0 }
            .sheet(isPresented: Binding(get: { assistant.jsonToEdit != nil }, set: { if !$0 { assistant.jsonToEdit = nil } })) { JSONEditorView(text: assistant.jsonToEdit ?? "") }
            .alert("Personal Assistant", isPresented: Binding(get: { assistant.error != nil }, set: { if !$0 { assistant.error = nil } })) {
                if assistant.shouldOpenAccessibilitySettings {
                    Button("打开辅助功能设置") { assistant.openAccessibilitySettings() }
                }
                if assistant.shouldOpenScreenRecordingSettings {
                    Button("打开屏幕录制设置") { assistant.openScreenRecordingSettings() }
                }
                Button((assistant.shouldOpenAccessibilitySettings || assistant.shouldOpenScreenRecordingSettings) ? "稍后" : "好", role: .cancel) {
                    assistant.shouldOpenAccessibilitySettings = false
                    assistant.shouldOpenScreenRecordingSettings = false
                }
            } message: { Text(assistant.error ?? "") }
    }

    @ViewBuilder
    private var launcherBody: some View {
        #if compiler(>=6.2)
        if #available(macOS 26.0, *) {
            GlassEffectContainer(spacing: 10) {
                VStack(spacing: 10) {
                    searchBar
                    contentPanel
                }
            }
        } else {
            VStack(spacing: 10) {
                searchBar
                contentPanel
            }
        }
        #else
        VStack(spacing: 10) {
            searchBar
            contentPanel
        }
        #endif
    }

    private var searchBar: some View {
            HStack(spacing: 13) {
                Image(systemName: "magnifyingglass").font(.system(size: 23, weight: .regular)).foregroundStyle(.secondary)
                if let tool = assistant.activeTool {
                    Label(tool.title, systemImage: tool.symbol)
                        .font(.system(size: 12, weight: .medium))
                        .foregroundStyle(.secondary)
                        .padding(.horizontal, 9).padding(.vertical, 6)
                        .background(.primary.opacity(0.08), in: Capsule())
                        .transition(.opacity.combined(with: .scale(scale: 0.94)))
                }
                TextField(assistant.searchPlaceholder, text: searchText)
                    .textFieldStyle(.plain).font(.system(size: 22, weight: .regular)).focused($focused)
                    .tint(.primary)
                    .accessibilityLabel("搜索应用或输入工具命令")
                    .onSubmit { assistant.executeSelection() }
                if let item = assistant.results[safe: assistant.selectedIndex] {
                    HStack(spacing: 5) {
                        Text(completionLabel(item)).lineLimit(1)
                        Text("↵")
                    }
                    .font(.system(size: 13)).foregroundStyle(.secondary)
                    .frame(maxWidth: 180, alignment: .trailing)
                    .allowsHitTesting(false)
                }
            }
            .padding(.horizontal, 22).frame(height: 64)
            .modifier(LauncherSearchBarGlass())
    }

    @ViewBuilder
    private var contentPanel: some View {
            if assistant.translationQuery != nil {
                TranslationView()
                    .modifier(LauncherPanelMaterial())
                    .transition(.identity)
            } else if assistant.isClipboardToolActive {
                ClipboardView(clipboard: assistant.clipboard)
                    .modifier(LauncherPanelMaterial())
                    .transition(.identity)
            } else if assistant.isScriptsToolActive {
                ScriptsView(runner: assistant.scripts)
                    .modifier(LauncherPanelMaterial())
                    .transition(.identity)
            } else if assistant.isWhiteboardToolActive {
                WhiteboardView(store: assistant.whiteboard)
                    .modifier(LauncherPanelMaterial())
                    .transition(.identity)
            } else if !assistant.query.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty && !assistant.results.isEmpty {
                resultsList
            }
    }

    private var resultsList: some View {
                ScrollViewReader { proxy in
                ScrollView {
                LazyVStack(spacing: 4) {
                ForEach(Array(assistant.results.enumerated()), id: \.element.id) { index, item in
                    resultRow(item, at: index)
                }
                }
                .padding(10)
                }
                .onChange(of: assistant.selectedIndex) {
                    if let item = assistant.results[safe: assistant.selectedIndex] { proxy.scrollTo(item.id) }
                }
                }
                .modifier(LauncherPanelMaterial())
                .transition(.identity)
    }

    private func resultRow(_ item: AssistantItem, at index: Int) -> some View {
                Button { assistant.selectedIndex = index; assistant.execute(item) } label: {
                HStack(spacing: 12) {
                    if let icon = item.icon { Image(nsImage: icon).resizable().frame(width: 25, height: 25) }
                    VStack(alignment: .leading, spacing: 2) { Text(item.title); Text(item.subtitle).font(.caption).foregroundStyle(.secondary).lineLimit(1) }
                    Spacer()
                    if case .calculation(let result) = item {
                        Label(assistant.copiedCalculation == result ? "已复制" : "复制",
                              systemImage: assistant.copiedCalculation == result ? "checkmark" : "doc.on.doc")
                            .font(.system(size: 12, weight: .medium))
                            .padding(.horizontal, 10).padding(.vertical, 6)
                            .background(.primary.opacity(0.06), in: Capsule())
                            .accessibilityLabel("复制计算结果")
                    } else if index == assistant.selectedIndex { Text("↵").foregroundStyle(.tertiary) }
                }
                .padding(.horizontal, 12).padding(.vertical, 9)
                .frame(maxWidth: .infinity, alignment: .leading)
                .background(index == assistant.selectedIndex ? Color.primary.opacity(0.09) : Color.clear, in: RoundedRectangle(cornerRadius: 16))
                .contentShape(RoundedRectangle(cornerRadius: 16))
                }
                .buttonStyle(.plain).id(item.id)
    }

    private func completionLabel(_ item: AssistantItem) -> String {
        switch item {
        case .tool(let tool): return tool.command
        case .application(let app): return app.name
        case .calculation(let result): return result
        case .webSearch(let query, let engine): return "\(engine.searchLabel)“\(query)”"
        }
    }

    /// Plugin commands are represented by the badge. The editable portion is
    /// only the argument, so `clipboard ` becomes a clean Clipboard badge plus
    /// an empty field rather than showing the command twice.
    private var searchText: Binding<String> {
        Binding(
            get: {
                guard assistant.activeTool != nil, let argument = assistant.activeToolArgument else {
                    return assistant.query
                }
                return argument
            },
            set: { value in
                if let tool = assistant.activeTool {
                    assistant.query = tool.command + " " + value
                } else {
                    assistant.query = value
                }
            }
        )
    }
}

extension Collection { subscript(safe index: Index) -> Element? { indices.contains(index) ? self[index] : nil } }

/// Native macOS 26+ Liquid Glass for the floating search capsule, with a
/// translucent dark-glass fallback on macOS 15.x.
private struct LauncherSearchBarGlass: ViewModifier {
    @ViewBuilder
    func body(content: Content) -> some View {
        #if compiler(>=6.2)
        if #available(macOS 26.0, *) {
            content
                .glassEffect(.regular.tint(Color.black.opacity(0.18)).interactive(), in: .capsule)
        } else {
            content
                .background(.ultraThinMaterial, in: Capsule())
                .overlay(Capsule().stroke(.white.opacity(0.22), lineWidth: 1))
        }
        #else
        content
            .background(.ultraThinMaterial, in: Capsule())
            .overlay(Capsule().stroke(.white.opacity(0.22), lineWidth: 1))
        #endif
    }
}

/// Older Xcode versions cannot resolve the Liquid Glass API, even behind an
/// availability check. Keep the SDK-dependent code out of their compilation.
private struct LauncherPanelMaterial: ViewModifier {
    @ViewBuilder
    func body(content: Content) -> some View {
        #if compiler(>=6.2)
        if #available(macOS 26.0, *) {
            content
                .glassEffect(.regular.tint(Color.black.opacity(0.20)), in: .rect(cornerRadius: 24))
        } else {
            content
                .background(.ultraThinMaterial, in: RoundedRectangle(cornerRadius: 24))
                .overlay(RoundedRectangle(cornerRadius: 24).stroke(.white.opacity(0.18), lineWidth: 1))
        }
        #else
        content
            .background(.ultraThinMaterial, in: RoundedRectangle(cornerRadius: 24))
            .overlay(RoundedRectangle(cornerRadius: 24).stroke(.white.opacity(0.18), lineWidth: 1))
        #endif
    }
}
