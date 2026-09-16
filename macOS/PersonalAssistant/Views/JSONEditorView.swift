import AppKit
import Carbon.HIToolbox
import SwiftUI

struct JSONEditorView: View {
    @Environment(\.dismiss) private var dismiss
    @EnvironmentObject private var assistant: AssistantStore
    @State private var text: String
    @State private var error: String?
    @State private var isClipboardExpanded = true
    @State private var isSearchPresented = false
    @State private var searchText = ""
    @State private var searchAction = 0
    @FocusState private var searchFocused: Bool

    init(text: String) { _text = State(initialValue: text) }

    var body: some View {
        VStack(spacing: 0) {
            HStack {
                Text("JSON 查看与编辑").font(.headline)
                Button {
                    withAnimation(.easeInOut(duration: 0.18)) { isClipboardExpanded.toggle() }
                } label: {
                    Image(systemName: isClipboardExpanded ? "sidebar.left" : "sidebar.right")
                }
                .buttonStyle(.plain)
                .foregroundStyle(.secondary)
                .accessibilityLabel(isClipboardExpanded ? "收起剪贴板" : "展开剪贴板")
                Spacer()
                Button("美化") { prettify() }
                Button("压缩") { compact() }
                Button("关闭") { dismiss() }
            }
                .padding()
            Divider()
            HStack(spacing: 0) {
                if isClipboardExpanded {
                    clipboardList
                        .frame(width: 245)
                    Divider()
                }
                ZStack(alignment: .topTrailing) {
                    JSONTextEditor(text: $text, searchQuery: $searchText, searchAction: $searchAction,
                                   onFindRequested: showSearch)
                    if isSearchPresented {
                        searchBar
                            .padding(.top, 8)
                            .padding(.trailing, 14)
                            .transition(.move(edge: .top).combined(with: .opacity))
                    }
                }
            }
        }
        .frame(minWidth: 720, minHeight: 520)
        .alert("JSON 格式不正确", isPresented: Binding(get: { error != nil }, set: { if !$0 { error = nil } })) { Button("好", role: .cancel) {} } message: { Text(error ?? "") }
    }

    private var clipboardList: some View {
        VStack(alignment: .leading, spacing: 0) {
            HStack {
                Image(systemName: "doc.on.clipboard")
                Text("剪贴板")
                Spacer()
                Text("选择载入")
                    .font(.caption2)
                    .foregroundStyle(.tertiary)
            }
            .font(.system(size: 12, weight: .medium))
            .foregroundStyle(.secondary)
            .padding(.horizontal, 13)
            .padding(.vertical, 12)

            if assistant.clipboard.entries.isEmpty {
                Text("暂无剪贴板内容")
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
            } else {
                ScrollView {
                    LazyVStack(spacing: 4) {
                        ForEach(assistant.clipboard.entries) { entry in
                            Button { load(entry) } label: {
                                HStack(alignment: .top, spacing: 8) {
                                    Image(systemName: entry.isImage ? "photo" : "doc.text")
                                        .foregroundStyle(.secondary)
                                        .frame(width: 16)
                                    VStack(alignment: .leading, spacing: 3) {
                                        Text(entry.isImage ? "图片" : entry.preview)
                                            .lineLimit(3)
                                            .multilineTextAlignment(.leading)
                                        Text(entry.isImage ? "无法作为 JSON 载入" : "\(entry.characterCount ?? 0) 个字符")
                                            .font(.caption2)
                                            .foregroundStyle(.tertiary)
                                    }
                                    Spacer(minLength: 0)
                                }
                                .font(.system(size: 12))
                                .padding(.horizontal, 9)
                                .padding(.vertical, 8)
                                .frame(maxWidth: .infinity, alignment: .leading)
                                .background(Color.primary.opacity(0.06), in: RoundedRectangle(cornerRadius: 9))
                            }
                            .buttonStyle(.plain)
                            .disabled(entry.isImage)
        }
    }
                    .padding(8)
                }
            }
        }
        .background(Color.primary.opacity(0.025))
    }

    private func load(_ entry: ClipboardEntry) {
        guard case .text(let value) = entry.content else { return }
        text = value
    }

    private var searchBar: some View {
        HStack(spacing: 6) {
            Image(systemName: "magnifyingglass").foregroundStyle(.secondary)
            TextField("搜索 JSON", text: $searchText)
                .textFieldStyle(.plain)
                .frame(width: 180)
                .focused($searchFocused)
                .onSubmit { searchAction += 1 }
            if !searchText.isEmpty {
                Text("\(searchMatches.count)")
                    .font(.caption2)
                    .foregroundStyle(.secondary)
                Button { searchAction -= 1 } label: { Image(systemName: "chevron.up") }
                    .buttonStyle(.plain)
                Button { searchAction += 1 } label: { Image(systemName: "chevron.down") }
                    .buttonStyle(.plain)
            }
            Button {
                withAnimation(.easeInOut(duration: 0.15)) { isSearchPresented = false }
                searchFocused = false
            } label: { Image(systemName: "xmark") }
                .buttonStyle(.plain)
        }
        .padding(.horizontal, 9)
        .padding(.vertical, 7)
        .background(.regularMaterial, in: RoundedRectangle(cornerRadius: 9))
        .shadow(radius: 5, y: 2)
    }

    private var searchMatches: [Range<String.Index>] {
        guard !searchText.isEmpty else { return [] }
        var result: [Range<String.Index>] = []
        var start = text.startIndex
        while let range = text.range(of: searchText, options: [.caseInsensitive], range: start..<text.endIndex) {
            result.append(range)
            guard range.upperBound < text.endIndex else { break }
            start = range.upperBound
        }
        return result
    }

    private func showSearch() {
        withAnimation(.easeInOut(duration: 0.15)) { isSearchPresented = true }
        DispatchQueue.main.async { searchFocused = true }
    }

    private func prettify() { transform([.prettyPrinted, .sortedKeys]) }
    private func compact() { transform([]) }
    private func transform(_ options: JSONSerialization.WritingOptions) {
        do {
            let data = try JSONSerialization.jsonObject(with: Data(text.utf8))
            text = String(data: try JSONSerialization.data(withJSONObject: data, options: options), encoding: .utf8) ?? text
        } catch { self.error = error.localizedDescription }
    }
}

private struct JSONTextEditor: NSViewRepresentable {
    @Binding var text: String
    @Binding var searchQuery: String
    @Binding var searchAction: Int
    let onFindRequested: () -> Void

    func makeCoordinator() -> Coordinator {
        Coordinator(text: $text, onFindRequested: onFindRequested)
    }

    func makeNSView(context: Context) -> NSScrollView {
        let scrollView = NSScrollView()
        scrollView.hasVerticalScroller = true
        scrollView.hasHorizontalScroller = true
        scrollView.autohidesScrollers = true
        scrollView.borderType = .noBorder

        let textView = NSTextView()
        textView.delegate = context.coordinator
        textView.isEditable = true
        textView.isSelectable = true
        textView.allowsUndo = true
        textView.usesFindPanel = true
        textView.isAutomaticQuoteSubstitutionEnabled = false
        textView.isAutomaticDashSubstitutionEnabled = false
        textView.isAutomaticTextReplacementEnabled = false
        textView.font = .monospacedSystemFont(ofSize: NSFont.systemFontSize, weight: .regular)
        textView.textColor = .labelColor
        textView.backgroundColor = .clear
        textView.drawsBackground = false
        textView.textContainerInset = NSSize(width: 8, height: 8)
        textView.isVerticallyResizable = true
        textView.isHorizontallyResizable = true
        textView.autoresizingMask = [.width]
        textView.minSize = NSSize(width: 0, height: 0)
        textView.maxSize = NSSize(width: CGFloat.greatestFiniteMagnitude, height: CGFloat.greatestFiniteMagnitude)
        textView.string = text
        JSONSyntaxHighlighter.apply(to: textView)

        context.coordinator.textView = textView
        context.coordinator.searchQuery = searchQuery
        context.coordinator.searchAction = searchAction
        context.coordinator.keyMonitor = NSEvent.addLocalMonitorForEvents(matching: .keyDown) { [weak contextCoordinator = context.coordinator] event in
            guard let contextCoordinator,
                  let textView = contextCoordinator.textView,
                  event.window === textView.window,
                  event.modifierFlags.contains(.command),
                  event.keyCode == UInt16(kVK_ANSI_F) else { return event }
            contextCoordinator.onFindRequested()
            return nil
        }

        scrollView.documentView = textView
        return scrollView
    }

    func updateNSView(_ scrollView: NSScrollView, context: Context) {
        guard let textView = scrollView.documentView as? NSTextView else { return }
        if textView.string != text {
            let selection = textView.selectedRanges
            context.coordinator.isUpdating = true
            textView.string = text
            JSONSyntaxHighlighter.apply(to: textView)
            textView.selectedRanges = selection.map { rangeValue in
                let range = rangeValue.rangeValue
                let location = min(range.location, text.utf16.count)
                return NSValue(range: NSRange(location: location, length: 0))
            }
            context.coordinator.isUpdating = false
        }
        if context.coordinator.searchQuery != searchQuery {
            context.coordinator.searchQuery = searchQuery
            context.coordinator.selectSearchMatch(in: textView, forward: true)
        } else if context.coordinator.searchAction != searchAction {
            let forward = searchAction > context.coordinator.searchAction
            context.coordinator.searchAction = searchAction
            context.coordinator.selectSearchMatch(in: textView, forward: forward)
        }
    }

    final class Coordinator: NSObject, NSTextViewDelegate {
        @Binding var text: String
        let onFindRequested: () -> Void
        weak var textView: NSTextView?
        var keyMonitor: Any?
        var isUpdating = false
        var searchQuery = ""
        var searchAction = 0

        init(text: Binding<String>, onFindRequested: @escaping () -> Void) {
            _text = text
            self.onFindRequested = onFindRequested
        }

        deinit {
            if let keyMonitor { NSEvent.removeMonitor(keyMonitor) }
        }

        func textDidChange(_ notification: Notification) {
            guard !isUpdating, let textView else { return }
            text = textView.string
            JSONSyntaxHighlighter.apply(to: textView)
        }

        func selectSearchMatch(in textView: NSTextView, forward: Bool) {
            guard !searchQuery.isEmpty else { return }
            let string = textView.string as NSString
            let wholeRange = NSRange(location: 0, length: string.length)
            var matches: [NSRange] = []
            var searchRange = wholeRange
            while searchRange.length > 0 {
                let match = string.range(of: searchQuery, options: [.caseInsensitive], range: searchRange)
                guard match.location != NSNotFound else { break }
                matches.append(match)
                let nextLocation = match.location + max(match.length, 1)
                guard nextLocation < string.length else { break }
                searchRange = NSRange(location: nextLocation, length: string.length - nextLocation)
            }
            guard !matches.isEmpty else { return }
            let current = textView.selectedRange()
            let match: NSRange?
            if forward {
                match = matches.first { $0.location >= current.upperBound } ?? matches.first
            } else {
                match = matches.last { $0.upperBound <= current.location } ?? matches.last
            }
            if let match {
                textView.setSelectedRange(match)
                textView.scrollRangeToVisible(match)
            }
        }
    }
}

private enum JSONSyntaxHighlighter {
    private static let stringRegex = try! NSRegularExpression(pattern: #""(?:\\.|[^"\\])*""#)
    private static let numberRegex = try! NSRegularExpression(pattern: #"-?\b(?:0|[1-9]\d*)(?:\.\d+)?(?:[eE][+-]?\d+)?\b"#)
    private static let keywordRegex = try! NSRegularExpression(pattern: #"\b(?:true|false|null)\b"#)

    static func apply(to textView: NSTextView) {
        guard let storage = textView.textStorage else { return }
        let fullRange = NSRange(location: 0, length: storage.length)
        storage.beginEditing()
        storage.setAttributes([
            .font: textView.font ?? NSFont.monospacedSystemFont(ofSize: NSFont.systemFontSize, weight: .regular),
            .foregroundColor: NSColor.labelColor
        ], range: fullRange)
        color(stringRegex, in: storage, range: fullRange, color: .systemGreen)
        color(numberRegex, in: storage, range: fullRange, color: .systemOrange)
        color(keywordRegex, in: storage, range: fullRange, color: .systemPurple)
        storage.endEditing()
    }

    private static func color(_ regex: NSRegularExpression, in storage: NSTextStorage,
                              range: NSRange, color: NSColor) {
        for match in regex.matches(in: storage.string, range: range) {
            storage.addAttribute(.foregroundColor, value: color, range: match.range)
        }
    }
}
