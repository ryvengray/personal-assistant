import AppKit
import Carbon.HIToolbox
import SwiftUI

struct WhiteboardView: View {
    @EnvironmentObject private var assistant: AssistantStore
    @ObservedObject var store: WhiteboardStore

    @State private var activeStrokePoints: [WhiteboardPoint] = []
    @State private var eraserPoint: CGPoint?
    @State private var canvasSize: CGSize = CGSize(width: 720, height: 420)
    @State private var keyMonitor: Any?
    @State private var editorFocusToken = UUID()
    @State private var isMarkdownPreview = false

    private let accentBlue = Color(red: 0.44, green: 0.78, blue: 1.0)
    private let accentMint = Color(red: 0.39, green: 0.90, blue: 0.68)

    var body: some View {
        let historyItems = store.filteredHistory(for: assistant.whiteboardSearchQuery)
        VStack(spacing: 0) {
            toolbar
            Divider().overlay(Color.white.opacity(0.08))

            HStack(spacing: 0) {
                if store.isDrawerOpen {
                    historyDrawer(items: historyItems)
                        .frame(width: 226)
                        .transition(.move(edge: .leading).combined(with: .opacity))
                    Divider().overlay(Color.white.opacity(0.08))
                }

                ZStack(alignment: .top) {
                    canvasContainer
                    if let toast = store.toastMessage {
                        toastPill(toast)
                            .padding(.top, 12)
                            .transition(.move(edge: .top).combined(with: .opacity))
                            .allowsHitTesting(false)
                    }
                }
                .animation(.easeOut(duration: 0.18), value: store.toastMessage)
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .background(Color(red: 0.056, green: 0.060, blue: 0.078), in: RoundedRectangle(cornerRadius: 16))
        .overlay(
            RoundedRectangle(cornerRadius: 16)
                .stroke(Color.white.opacity(0.09), lineWidth: 1)
        )
        .clipShape(RoundedRectangle(cornerRadius: 16))
        .padding(10)
        .onAppear {
            installKeyMonitor()
            if store.currentPage.mode == .text && !isMarkdownPreview {
                editorFocusToken = UUID()
            }
        }
        .onDisappear {
            removeKeyMonitor()
            store.persistImmediately()
        }
        .onChange(of: store.currentPage.mode) { _, newMode in
            if newMode == .text && !isMarkdownPreview {
                editorFocusToken = UUID()
            }
        }
        .onChange(of: assistant.whiteboardSearchQuery) { _, newQuery in
            if let q = newQuery?.trimmingCharacters(in: .whitespacesAndNewlines), !q.isEmpty, !store.isDrawerOpen {
                withAnimation(.spring(response: 0.24, dampingFraction: 0.88)) {
                    store.isDrawerOpen = true
                }
            }
        }
    }

    // MARK: - Top Toolbar

    private var toolbar: some View {
        HStack(spacing: 10) {
            drawerToggleSection
            Spacer(minLength: 8)
            modeSwitcherSection
            Spacer(minLength: 8)
            toolbarActionsSection
        }
        .padding(.horizontal, 12)
        .padding(.vertical, 9)
        .background(Color.white.opacity(0.025))
    }

    private var drawerToggleSection: some View {
        HStack(spacing: 6) {
            Button {
                withAnimation(.spring(response: 0.24, dampingFraction: 0.88)) {
                    store.isDrawerOpen.toggle()
                }
            } label: {
                HStack(spacing: 5) {
                    Image(systemName: "sidebar.left")
                        .font(.system(size: 12, weight: .medium))
                    Text("历史")
                        .font(.system(size: 11.5, weight: .medium))
                    if !store.history.isEmpty {
                        Text("\(store.history.count)")
                            .font(.system(size: 10, weight: .semibold, design: .monospaced))
                            .padding(.horizontal, 5)
                            .padding(.vertical, 1)
                            .background(
                                (store.isDrawerOpen ? accentBlue.opacity(0.24) : Color.white.opacity(0.09)),
                                in: Capsule()
                            )
                    }
                }
                .foregroundStyle(store.isDrawerOpen ? accentBlue : .secondary)
                .padding(.horizontal, 9)
                .padding(.vertical, 5)
                .background(
                    (store.isDrawerOpen ? accentBlue.opacity(0.14) : Color.white.opacity(0.06)),
                    in: Capsule()
                )
            }
            .buttonStyle(.plain)
            .help("展开或收起左侧历史抽屉 (⌘\\)")

            if store.activeHistoryID != nil {
                Text("历史页")
                    .font(.system(size: 10, weight: .medium))
                    .foregroundStyle(Color(red: 0.98, green: 0.80, blue: 0.42))
                    .padding(.horizontal, 6.5)
                    .padding(.vertical, 3)
                    .background(Color(red: 0.98, green: 0.78, blue: 0.36).opacity(0.14), in: Capsule())
            }
        }
    }

    private var modeSwitcherSection: some View {
        HStack(spacing: 2) {
            ForEach(WhiteboardMode.allCases) { mode in
                modeTabButton(for: mode)
            }
        }
        .padding(2.5)
        .background(Color.white.opacity(0.05), in: Capsule())
        .overlay(Capsule().stroke(Color.white.opacity(0.08), lineWidth: 1))
    }

    private func modeTabButton(for mode: WhiteboardMode) -> some View {
        let isSelected = store.currentPage.mode == mode
        let hasOtherContent = !isSelected && (mode == .text ? store.currentPage.hasText : store.currentPage.hasDrawing)
        return Button {
            withAnimation(.easeInOut(duration: 0.15)) {
                store.setMode(mode)
            }
        } label: {
            HStack(spacing: 5) {
                Image(systemName: mode.symbol)
                    .font(.system(size: 11, weight: .semibold))
                Text(mode.title)
                    .font(.system(size: 12, weight: .medium))
                if hasOtherContent {
                    Circle()
                        .fill(accentBlue)
                        .frame(width: 5, height: 5)
                }
            }
            .foregroundStyle(isSelected ? .white : .secondary)
            .padding(.horizontal, 12)
            .padding(.vertical, 5)
            .background(
                isSelected ? Color.white.opacity(0.14) : Color.clear,
                in: Capsule()
            )
        }
        .buttonStyle(.plain)
        .help(mode == .text ? "文字模式 · 支持 Markdown (⌘1)" : "涂鸦模式 (⌘2)")
    }

    private var toolbarActionsSection: some View {
        HStack(spacing: 6) {
            if store.currentPage.mode == .text {
                Button {
                    withAnimation(.easeInOut(duration: 0.15)) {
                        isMarkdownPreview.toggle()
                    }
                    if !isMarkdownPreview {
                        editorFocusToken = UUID()
                    }
                } label: {
                    Label(isMarkdownPreview ? "编辑" : "预览", systemImage: isMarkdownPreview ? "pencil" : "eye")
                        .font(.system(size: 11, weight: .medium))
                        .foregroundStyle(isMarkdownPreview ? accentBlue : .secondary)
                        .padding(.horizontal, 8.5)
                        .padding(.vertical, 5)
                        .background(
                            (isMarkdownPreview ? accentBlue.opacity(0.15) : Color.white.opacity(0.06)),
                            in: Capsule()
                        )
                }
                .buttonStyle(.plain)
                .help(isMarkdownPreview ? "返回 Markdown 编辑 (⌘E)" : "渲染 Markdown 预览 (⌘E)")

                if !isMarkdownPreview {
                    Button {
                        store.isMonospacedText.toggle()
                    } label: {
                        Image(systemName: "chevron.left.forwardslash.chevron.right")
                            .font(.system(size: 11, weight: .semibold))
                            .foregroundStyle(store.isMonospacedText ? accentBlue : .secondary)
                            .frame(width: 26, height: 24)
                            .background(
                                (store.isMonospacedText ? accentBlue.opacity(0.15) : Color.white.opacity(0.06)),
                                in: Capsule()
                            )
                    }
                    .buttonStyle(.plain)
                    .help(store.isMonospacedText ? "切换为常规字体" : "切换为等宽字体（适合查看日志/代码）")
                }
            } else {
                drawUndoRedoButtons
            }

            Button {
                store.copyCurrentContent(canvasSize: canvasSize)
            } label: {
                Label(
                    store.copiedFeedback ? "已复制" : "复制",
                    systemImage: store.copiedFeedback ? "checkmark" : "doc.on.doc"
                )
                .font(.system(size: 11, weight: .medium))
                .foregroundStyle(store.copiedFeedback ? accentMint : .secondary)
                .padding(.horizontal, 8.5)
                .padding(.vertical, 5)
                .background(Color.white.opacity(0.06), in: Capsule())
            }
            .buttonStyle(.plain)
            .disabled(store.currentPage.mode == .text ? !store.currentPage.hasText : !store.currentPage.hasDrawing)
            .help(store.currentPage.mode == .text ? "复制 Markdown 文本" : "复制涂鸦为图片")

            refreshButton
        }
    }

    private var drawUndoRedoButtons: some View {
        HStack(spacing: 2) {
            Button {
                store.undoStroke()
            } label: {
                Image(systemName: "arrow.uturn.backward")
                    .font(.system(size: 11, weight: .medium))
                    .foregroundStyle(store.canUndoStroke ? Color.primary.opacity(0.85) : Color.secondary.opacity(0.35))
                    .frame(width: 24, height: 24)
            }
            .buttonStyle(.plain)
            .disabled(!store.canUndoStroke)
            .help("撤回上一笔 (⌘Z)")

            Button {
                store.redoStroke()
            } label: {
                Image(systemName: "arrow.uturn.forward")
                    .font(.system(size: 11, weight: .medium))
                    .foregroundStyle(store.canRedoStroke ? Color.primary.opacity(0.85) : Color.secondary.opacity(0.35))
                    .frame(width: 24, height: 24)
            }
            .buttonStyle(.plain)
            .disabled(!store.canRedoStroke)
            .help("重做 (⌘⇧Z)")
        }
        .padding(.horizontal, 3)
        .background(Color.white.opacity(0.06), in: Capsule())
    }

    private var refreshButton: some View {
        let empty = store.currentPage.isEmpty
        return Button {
            withAnimation(.easeInOut(duration: 0.16)) {
                _ = store.refreshAndArchive()
                isMarkdownPreview = false
            }
            if store.currentPage.mode == .text {
                editorFocusToken = UUID()
            }
        } label: {
            Label("刷新", systemImage: "arrow.clockwise")
                .font(.system(size: 11.5, weight: .semibold))
                .foregroundStyle(empty ? .secondary.opacity(0.5) : accentBlue)
                .padding(.horizontal, 10)
                .padding(.vertical, 5)
                .background(
                    (empty ? Color.white.opacity(0.04) : accentBlue.opacity(0.16)),
                    in: Capsule()
                )
                .overlay(
                    Capsule().stroke(
                        empty ? Color.white.opacity(0.06) : accentBlue.opacity(0.34),
                        lineWidth: 1
                    )
                )
        }
        .buttonStyle(.plain)
        .help("保存当前内容到历史并开启新白板 (⌘R)")
    }

    // MARK: - Left History Drawer

    private func historyDrawer(items: [WhiteboardPage]) -> some View {
        VStack(alignment: .leading, spacing: 0) {
            HStack(spacing: 6) {
                Text("历史记录")
                    .font(.system(size: 11.5, weight: .semibold))
                    .foregroundStyle(.secondary)
                Spacer()
                if !store.history.isEmpty {
                    Text("\(items.count) 条")
                        .font(.system(size: 10.5, design: .monospaced))
                        .foregroundStyle(.tertiary)
                }
            }
            .padding(.horizontal, 12)
            .padding(.vertical, 9)

            Divider().overlay(Color.white.opacity(0.06))

            if store.history.isEmpty {
                VStack(spacing: 8) {
                    Image(systemName: "clock.arrow.circlepath")
                        .font(.system(size: 22))
                        .foregroundStyle(.tertiary)
                    Text("暂无历史记录")
                        .font(.system(size: 12.5, weight: .medium))
                        .foregroundStyle(.secondary)
                    Text("点击右上角「刷新」时\n当前白板会自动保存在这里")
                        .font(.system(size: 11))
                        .foregroundStyle(.tertiary)
                        .multilineTextAlignment(.center)
                        .lineSpacing(2)
                }
                .padding(16)
                .frame(maxWidth: .infinity, maxHeight: .infinity)
            } else if items.isEmpty {
                VStack(spacing: 8) {
                    Image(systemName: "magnifyingglass")
                        .font(.system(size: 18))
                        .foregroundStyle(.tertiary)
                    Text("没有匹配的历史记录")
                        .font(.system(size: 12))
                        .foregroundStyle(.secondary)
                }
                .padding(16)
                .frame(maxWidth: .infinity, maxHeight: .infinity)
            } else {
                ScrollView {
                    LazyVStack(spacing: 6) {
                        ForEach(items) { page in
                            WhiteboardHistoryRow(
                                page: page,
                                isActive: store.activeHistoryID == page.id,
                                onSelect: {
                                    withAnimation(.easeInOut(duration: 0.15)) {
                                        store.selectHistory(page)
                                    }
                                },
                                onCopy: {
                                    store.copyHistoryItem(page)
                                },
                                onDelete: {
                                    withAnimation(.easeInOut(duration: 0.18)) {
                                        store.deleteHistory(page)
                                    }
                                }
                            )
                        }
                    }
                    .padding(8)
                }
            }
        }
        .background(Color.black.opacity(0.18))
    }

    // MARK: - Main Canvas Container

    @ViewBuilder
    private var canvasContainer: some View {
        switch store.currentPage.mode {
        case .text:
            textModeView
        case .draw:
            drawModeView
        }
    }

    private var textModeView: some View {
        VStack(spacing: 0) {
            if isMarkdownPreview {
                WhiteboardMarkdownPreview(
                    markdown: store.currentPage.text,
                    onToggleTask: { lineIndex in
                        toggleMarkdownTask(at: lineIndex)
                    },
                    onCopyCode: { code in
                        NSPasteboard.general.clearContents()
                        if NSPasteboard.general.setString(code, forType: .string) {
                            store.showToast("已复制代码块")
                        }
                    }
                )
                .frame(maxWidth: .infinity, maxHeight: .infinity)
            } else {
                ZStack(alignment: .topLeading) {
                    WhiteboardTextEditor(
                        text: Binding(
                            get: { store.currentPage.text },
                            set: { store.updateText($0) }
                        ),
                        isMonospaced: store.isMonospacedText,
                        focusToken: editorFocusToken
                    )

                    if store.currentPage.text.isEmpty {
                        VStack(alignment: .leading, spacing: 6) {
                            Text("支持 Markdown 格式 · 随时粘贴或记下文字、代码、待办…")
                                .font(.system(size: 14))
                                .foregroundStyle(.secondary.opacity(0.45))
                            Text("⌘E 切换渲染预览 · ⌘R 保存到左侧历史并刷新")
                                .font(.system(size: 12))
                                .foregroundStyle(.tertiary.opacity(0.75))
                        }
                        .padding(.top, 16)
                        .padding(.leading, 20)
                        .allowsHitTesting(false)
                    }
                }
                .frame(maxWidth: .infinity, maxHeight: .infinity)
            }

            Divider().overlay(Color.white.opacity(0.06))

            textFooterBar
        }
    }

    private var textFooterBar: some View {
        HStack(spacing: 10) {
            HStack(spacing: 6) {
                Text("Markdown")
                    .font(.system(size: 10, weight: .semibold, design: .monospaced))
                    .foregroundStyle(accentBlue.opacity(0.9))
                    .padding(.horizontal, 6)
                    .padding(.vertical, 2)
                    .background(accentBlue.opacity(0.12), in: Capsule())

                let charCount = store.currentPage.text.count
                let lineCount = store.currentPage.text.isEmpty ? 0 : store.currentPage.text.components(separatedBy: .newlines).count
                Text(charCount == 0 ? "空白" : "\(charCount) 字符 · \(lineCount) 行")
                    .font(.system(size: 11, design: .monospaced))
                    .foregroundStyle(.secondary.opacity(0.8))
            }

            Spacer()

            Button {
                store.pasteFromClipboardIntoText()
                if !isMarkdownPreview {
                    editorFocusToken = UUID()
                }
            } label: {
                Label("粘贴剪贴板", systemImage: "doc.on.clipboard")
                    .font(.system(size: 11, weight: .medium))
                    .foregroundStyle(.secondary)
                    .padding(.horizontal, 8)
                    .padding(.vertical, 3.5)
                    .background(Color.white.opacity(0.06), in: Capsule())
            }
            .buttonStyle(.plain)
            .help("将当前剪贴板文字追加到白板")

            Text("⌘E 预览 · ⌘R 刷新保存 · ⌘\\ 历史")
                .font(.system(size: 10.5))
                .foregroundStyle(.tertiary)
        }
        .padding(.horizontal, 14)
        .padding(.vertical, 7)
        .background(Color.white.opacity(0.02))
    }

    private func toggleMarkdownTask(at lineIndex: Int) {
        var lines = store.currentPage.text.components(separatedBy: "\n")
        guard lines.indices.contains(lineIndex) else { return }
        let line = lines[lineIndex]
        if let range = line.range(of: "- [ ] ") {
            lines[lineIndex] = line.replacingCharacters(in: range, with: "- [x] ")
        } else if let range = line.range(of: "- [x] ") ?? line.range(of: "- [X] ") {
            lines[lineIndex] = line.replacingCharacters(in: range, with: "- [ ] ")
        } else if let range = line.range(of: "* [ ] ") {
            lines[lineIndex] = line.replacingCharacters(in: range, with: "* [x] ")
        } else if let range = line.range(of: "* [x] ") ?? line.range(of: "* [X] ") {
            lines[lineIndex] = line.replacingCharacters(in: range, with: "* [ ] ")
        }
        store.updateText(lines.joined(separator: "\n"))
    }

    private var drawModeView: some View {
        ZStack(alignment: .bottom) {
            GeometryReader { geo in
                ZStack {
                    Canvas { context, size in
                        drawDotGrid(in: &context, size: size)
                        for stroke in store.currentPage.strokes {
                            drawStroke(stroke, in: &context)
                        }
                        if !activeStrokePoints.isEmpty {
                            let liveStroke = WhiteboardStroke(
                                points: activeStrokePoints,
                                color: store.strokeColor,
                                lineWidth: store.strokeWidth
                            )
                            drawStroke(liveStroke, in: &context)
                        }
                        if store.drawTool == .eraser, let eraserPoint {
                            let radius: CGFloat = 14
                            let rect = CGRect(
                                x: eraserPoint.x - radius,
                                y: eraserPoint.y - radius,
                                width: radius * 2,
                                height: radius * 2
                            )
                            context.stroke(
                                Path(ellipseIn: rect),
                                with: .color(.white.opacity(0.55)),
                                style: StrokeStyle(lineWidth: 1.2, dash: [3, 3])
                            )
                        }
                    }
                    .contentShape(Rectangle())
                    .gesture(
                        DragGesture(minimumDistance: 0, coordinateSpace: .local)
                            .onChanged { value in
                                let loc = value.location
                                if store.drawTool == .eraser {
                                    eraserPoint = loc
                                    store.eraseStrokes(at: loc, radius: 14)
                                } else {
                                    let pt = WhiteboardPoint(loc)
                                    if let last = activeStrokePoints.last {
                                        let dx = pt.x - last.x
                                        let dy = pt.y - last.y
                                        if dx * dx + dy * dy >= 2.25 {
                                            activeStrokePoints.append(pt)
                                        }
                                    } else {
                                        activeStrokePoints = [pt]
                                    }
                                }
                            }
                            .onEnded { value in
                                if store.drawTool == .eraser {
                                    eraserPoint = nil
                                } else {
                                    if activeStrokePoints.isEmpty {
                                        activeStrokePoints = [WhiteboardPoint(value.location)]
                                    }
                                    let committed = WhiteboardStroke(
                                        points: activeStrokePoints,
                                        color: store.strokeColor,
                                        lineWidth: store.strokeWidth
                                    )
                                    activeStrokePoints = []
                                    store.appendStroke(committed)
                                }
                            }
                    )

                    if store.currentPage.strokes.isEmpty && activeStrokePoints.isEmpty {
                        VStack(spacing: 6) {
                            Image(systemName: "scribble.variable")
                                .font(.system(size: 26))
                                .foregroundStyle(.tertiary.opacity(0.6))
                            Text("按住鼠标或触控板自由涂鸦")
                                .font(.system(size: 13.5))
                                .foregroundStyle(.secondary.opacity(0.5))
                            Text("右上角「刷新」可保存到历史并开启新画板")
                                .font(.system(size: 11.5))
                                .foregroundStyle(.tertiary.opacity(0.75))
                        }
                        .allowsHitTesting(false)
                    }
                }
                .onAppear { canvasSize = geo.size }
                .onChange(of: geo.size) { _, newSize in canvasSize = newSize }
            }

            drawToolbarDock
                .padding(.bottom, 12)
        }
    }

    private var drawToolbarDock: some View {
        HStack(spacing: 10) {
            HStack(spacing: 3) {
                Button {
                    store.drawTool = .pen
                } label: {
                    Image(systemName: "pencil.tip")
                        .font(.system(size: 12, weight: .semibold))
                        .foregroundStyle(store.drawTool == .pen ? .white : .secondary)
                        .frame(width: 28, height: 26)
                        .background(store.drawTool == .pen ? accentBlue.opacity(0.28) : Color.clear, in: Capsule())
                }
                .buttonStyle(.plain)
                .help("画笔")

                Button {
                    store.drawTool = .eraser
                } label: {
                    Image(systemName: "eraser")
                        .font(.system(size: 12, weight: .semibold))
                        .foregroundStyle(store.drawTool == .eraser ? .white : .secondary)
                        .frame(width: 28, height: 26)
                        .background(store.drawTool == .eraser ? Color.white.opacity(0.16) : Color.clear, in: Capsule())
                }
                .buttonStyle(.plain)
                .help("橡皮擦（划过线条即可擦除）")
            }

            Rectangle()
                .fill(Color.white.opacity(0.12))
                .frame(width: 1, height: 16)

            HStack(spacing: 7) {
                ForEach(WhiteboardStrokeColor.allCases) { swatch in
                    let selected = store.drawTool == .pen && store.strokeColor == swatch
                    Button {
                        store.strokeColor = swatch
                        store.drawTool = .pen
                    } label: {
                        Circle()
                            .fill(swatch.color)
                            .frame(width: selected ? 17 : 14, height: selected ? 17 : 14)
                            .overlay(
                                Circle()
                                    .stroke(Color.white.opacity(selected ? 0.9 : 0.15), lineWidth: selected ? 2 : 1)
                            )
                            .scaleEffect(selected ? 1.08 : 1.0)
                            .animation(.easeOut(duration: 0.12), value: selected)
                    }
                    .buttonStyle(.plain)
                    .help(swatch.label)
                }
            }

            Rectangle()
                .fill(Color.white.opacity(0.12))
                .frame(width: 1, height: 16)

            HStack(spacing: 5) {
                ForEach([(2.0, "细"), (3.5, "中"), (7.5, "粗")], id: \.0) { width, label in
                    let isSelected = abs(store.strokeWidth - width) < 0.2
                    Button {
                        store.strokeWidth = width
                        store.drawTool = .pen
                    } label: {
                        ZStack {
                            Circle()
                                .fill(isSelected ? Color.white.opacity(0.16) : Color.clear)
                                .frame(width: 24, height: 24)
                            Circle()
                                .fill(isSelected ? store.strokeColor.color : Color.secondary.opacity(0.7))
                                .frame(width: max(4, width + 2), height: max(4, width + 2))
                        }
                    }
                    .buttonStyle(.plain)
                    .help("笔触：\(label)")
                }
            }

            Rectangle()
                .fill(Color.white.opacity(0.12))
                .frame(width: 1, height: 16)

            Button {
                store.clearDrawing()
            } label: {
                Image(systemName: "trash")
                    .font(.system(size: 11.5, weight: .medium))
                    .foregroundStyle(store.currentPage.strokes.isEmpty ? .secondary.opacity(0.35) : Color(red: 1.0, green: 0.54, blue: 0.52))
                    .frame(width: 26, height: 24)
            }
            .buttonStyle(.plain)
            .disabled(store.currentPage.strokes.isEmpty)
            .help("清空当前画布涂鸦（不影响文字）")
        }
        .padding(.horizontal, 12)
        .padding(.vertical, 6)
        .background(Color(red: 0.09, green: 0.098, blue: 0.125).opacity(0.94), in: Capsule())
        .overlay(Capsule().stroke(Color.white.opacity(0.12), lineWidth: 1))
        .shadow(color: .black.opacity(0.35), radius: 10, y: 4)
    }

    private func toastPill(_ message: String) -> some View {
        HStack(spacing: 6) {
            Image(systemName: "checkmark.circle.fill")
                .font(.system(size: 11.5))
                .foregroundStyle(accentMint)
            Text(message)
                .font(.system(size: 11.5, weight: .medium))
                .foregroundStyle(.primary.opacity(0.95))
        }
        .padding(.horizontal, 12)
        .padding(.vertical, 6)
        .background(Color(red: 0.11, green: 0.13, blue: 0.17).opacity(0.96), in: Capsule())
        .overlay(Capsule().stroke(accentMint.opacity(0.32), lineWidth: 1))
        .shadow(color: .black.opacity(0.3), radius: 8, y: 3)
    }

    // MARK: - Drawing Helpers

    private func drawDotGrid(in context: inout GraphicsContext, size: CGSize) {
        let spacing: CGFloat = 22
        var path = Path()
        var y: CGFloat = spacing
        while y < size.height {
            var x: CGFloat = spacing
            while x < size.width {
                path.addEllipse(in: CGRect(x: x - 0.85, y: y - 0.85, width: 1.7, height: 1.7))
                x += spacing
            }
            y += spacing
        }
        context.fill(path, with: .color(.white.opacity(0.075)))
    }

    private func drawStroke(_ stroke: WhiteboardStroke, in context: inout GraphicsContext) {
        guard !stroke.points.isEmpty else { return }
        if stroke.points.count == 1 {
            let p = stroke.points[0].cgPoint
            let r = stroke.lineWidth * 0.5
            context.fill(
                Path(ellipseIn: CGRect(x: p.x - r, y: p.y - r, width: r * 2, height: r * 2)),
                with: .color(stroke.color.color)
            )
            return
        }
        var path = Path()
        path.move(to: stroke.points[0].cgPoint)
        for i in 1..<stroke.points.count {
            let prev = stroke.points[i - 1].cgPoint
            let curr = stroke.points[i].cgPoint
            let mid = CGPoint(x: (prev.x + curr.x) * 0.5, y: (prev.y + curr.y) * 0.5)
            path.addQuadCurve(to: mid, control: prev)
        }
        if let last = stroke.points.last?.cgPoint {
            path.addLine(to: last)
        }
        context.stroke(
            path,
            with: .color(stroke.color.color),
            style: StrokeStyle(lineWidth: stroke.lineWidth, lineCap: .round, lineJoin: .round)
        )
    }

    // MARK: - Keyboard Shortcuts

    private func installKeyMonitor() {
        guard keyMonitor == nil else { return }
        keyMonitor = NSEvent.addLocalMonitorForEvents(matching: .keyDown) { event in
            let flags = event.modifierFlags.intersection([.command, .shift, .option, .control])
            guard flags.contains(.command), !flags.contains(.option), !flags.contains(.control) else {
                return event
            }
            if flags == .command {
                switch event.keyCode {
                case UInt16(kVK_ANSI_R):
                    withAnimation(.easeInOut(duration: 0.16)) {
                        _ = store.refreshAndArchive()
                        isMarkdownPreview = false
                    }
                    if store.currentPage.mode == .text {
                        editorFocusToken = UUID()
                    }
                    return nil
                case UInt16(kVK_ANSI_E):
                    if store.currentPage.mode == .text {
                        withAnimation(.easeInOut(duration: 0.15)) {
                            isMarkdownPreview.toggle()
                        }
                        if !isMarkdownPreview {
                            editorFocusToken = UUID()
                        }
                        return nil
                    }
                case UInt16(kVK_ANSI_Backslash):
                    withAnimation(.spring(response: 0.24, dampingFraction: 0.88)) {
                        store.isDrawerOpen.toggle()
                    }
                    return nil
                case UInt16(kVK_ANSI_1):
                    withAnimation(.easeInOut(duration: 0.15)) {
                        store.setMode(.text)
                    }
                    return nil
                case UInt16(kVK_ANSI_2):
                    withAnimation(.easeInOut(duration: 0.15)) {
                        store.setMode(.draw)
                    }
                    return nil
                case UInt16(kVK_ANSI_Z):
                    if store.currentPage.mode == .draw {
                        store.undoStroke()
                        return nil
                    }
                default:
                    break
                }
            } else if flags == [.command, .shift], event.keyCode == UInt16(kVK_ANSI_Z), store.currentPage.mode == .draw {
                store.redoStroke()
                return nil
            }
            return event
        }
    }

    private func removeKeyMonitor() {
        if let keyMonitor {
            NSEvent.removeMonitor(keyMonitor)
        }
        keyMonitor = nil
    }
}

// MARK: - Markdown Renderer (Preview Mode)

private enum MarkdownBlock: Identifiable {
    case heading(id: Int, level: Int, text: String)
    case paragraph(id: Int, text: String)
    case codeBlock(id: Int, language: String, code: String)
    case blockquote(id: Int, text: String)
    case bulletItem(id: Int, text: String)
    case orderedItem(id: Int, number: String, text: String)
    case taskItem(id: Int, lineIndex: Int, checked: Bool, text: String)
    case table(id: Int, headers: [String], rows: [[String]])
    case divider(id: Int)

    var id: Int {
        switch self {
        case .heading(let id, _, _),
             .paragraph(let id, _),
             .codeBlock(let id, _, _),
             .blockquote(let id, _),
             .bulletItem(let id, _),
             .orderedItem(let id, _, _),
             .taskItem(let id, _, _, _),
             .table(let id, _, _),
             .divider(let id):
            return id
        }
    }
}

private enum MarkdownBlockParser {
    static func parse(_ source: String) -> [MarkdownBlock] {
        let lines = source.components(separatedBy: "\n")
        var blocks: [MarkdownBlock] = []
        var i = 0
        var nextID = 0

        func makeID() -> Int { defer { nextID += 1 }; return nextID }

        while i < lines.count {
            let line = lines[i]
            let trimmed = line.trimmingCharacters(in: .whitespaces)

            if trimmed.isEmpty {
                i += 1
                continue
            }

            // Fenced code block
            if trimmed.hasPrefix("```") {
                let lang = String(trimmed.dropFirst(3)).trimmingCharacters(in: .whitespaces)
                i += 1
                var codeLines: [String] = []
                while i < lines.count && !lines[i].trimmingCharacters(in: .whitespaces).hasPrefix("```") {
                    codeLines.append(lines[i])
                    i += 1
                }
                if i < lines.count { i += 1 }
                blocks.append(.codeBlock(id: makeID(), language: lang, code: codeLines.joined(separator: "\n")))
                continue
            }

            // Horizontal rule
            if isHorizontalRule(trimmed) {
                blocks.append(.divider(id: makeID()))
                i += 1
                continue
            }

            // Heading (# .. ######)
            if let (level, text) = parseHeading(trimmed) {
                blocks.append(.heading(id: makeID(), level: level, text: text))
                i += 1
                continue
            }

            // Table (header + separator row)
            if trimmed.contains("|"), i + 1 < lines.count, isTableSeparator(lines[i + 1]) {
                let headers = splitTableRow(trimmed)
                i += 2
                var rows: [[String]] = []
                while i < lines.count {
                    let rowTrimmed = lines[i].trimmingCharacters(in: .whitespaces)
                    guard !rowTrimmed.isEmpty && rowTrimmed.contains("|") else { break }
                    rows.append(splitTableRow(rowTrimmed))
                    i += 1
                }
                blocks.append(.table(id: makeID(), headers: headers, rows: rows))
                continue
            }

            // Blockquote
            if trimmed.hasPrefix(">") {
                var quoteLines: [String] = []
                while i < lines.count {
                    let qTrim = lines[i].trimmingCharacters(in: .whitespaces)
                    guard qTrim.hasPrefix(">") else { break }
                    let content = String(qTrim.dropFirst()).trimmingCharacters(in: .whitespaces)
                    quoteLines.append(content)
                    i += 1
                }
                blocks.append(.blockquote(id: makeID(), text: quoteLines.joined(separator: "\n")))
                continue
            }

            // Task list item (- [ ] / - [x])
            if let (checked, text) = parseTaskItem(trimmed) {
                blocks.append(.taskItem(id: makeID(), lineIndex: i, checked: checked, text: text))
                i += 1
                continue
            }

            // Bullet list item
            if trimmed.hasPrefix("- ") || trimmed.hasPrefix("* ") || trimmed.hasPrefix("+ ") {
                blocks.append(.bulletItem(id: makeID(), text: String(trimmed.dropFirst(2))))
                i += 1
                continue
            }

            // Ordered list item
            if let (num, text) = parseOrderedItem(trimmed) {
                blocks.append(.orderedItem(id: makeID(), number: num, text: text))
                i += 1
                continue
            }

            // Paragraph (collect consecutive plain lines)
            var paraLines: [String] = [line]
            i += 1
            while i < lines.count {
                let nextTrim = lines[i].trimmingCharacters(in: .whitespaces)
                if nextTrim.isEmpty ||
                    nextTrim.hasPrefix("```") ||
                    nextTrim.hasPrefix("#") ||
                    nextTrim.hasPrefix(">") ||
                    nextTrim.hasPrefix("- ") ||
                    nextTrim.hasPrefix("* ") ||
                    nextTrim.hasPrefix("+ ") ||
                    isHorizontalRule(nextTrim) ||
                    parseOrderedItem(nextTrim) != nil {
                    break
                }
                paraLines.append(lines[i])
                i += 1
            }
            blocks.append(.paragraph(id: makeID(), text: paraLines.joined(separator: "\n")))
        }

        return blocks
    }

    private static func isHorizontalRule(_ trimmed: String) -> Bool {
        let stripped = trimmed.replacingOccurrences(of: " ", with: "")
        guard stripped.count >= 3 else { return false }
        return stripped.allSatisfy { $0 == "-" } || stripped.allSatisfy { $0 == "*" } || stripped.allSatisfy { $0 == "_" }
    }

    private static func parseHeading(_ trimmed: String) -> (Int, String)? {
        var count = 0
        for ch in trimmed {
            if ch == "#" { count += 1 } else { break }
        }
        guard count >= 1 && count <= 6 else { return nil }
        let rest = trimmed.dropFirst(count)
        guard rest.first == " " else { return nil }
        return (count, String(rest.dropFirst()).trimmingCharacters(in: .whitespaces))
    }

    private static func parseTaskItem(_ trimmed: String) -> (Bool, String)? {
        if trimmed.hasPrefix("- [ ] ") || trimmed.hasPrefix("* [ ] ") {
            return (false, String(trimmed.dropFirst(6)))
        }
        if trimmed.hasPrefix("- [x] ") || trimmed.hasPrefix("- [X] ") ||
            trimmed.hasPrefix("* [x] ") || trimmed.hasPrefix("* [X] ") {
            return (true, String(trimmed.dropFirst(6)))
        }
        return nil
    }

    private static func parseOrderedItem(_ trimmed: String) -> (String, String)? {
        guard let dotIndex = trimmed.firstIndex(of: ".") else { return nil }
        let numPart = trimmed[..<dotIndex]
        guard !numPart.isEmpty, numPart.allSatisfy(\.isNumber) else { return nil }
        let afterDot = trimmed.index(after: dotIndex)
        guard afterDot < trimmed.endIndex, trimmed[afterDot] == " " else { return nil }
        let contentStart = trimmed.index(after: afterDot)
        return (String(numPart), String(trimmed[contentStart...]))
    }

    private static func isTableSeparator(_ line: String) -> Bool {
        let trimmed = line.trimmingCharacters(in: .whitespaces)
        guard trimmed.contains("|") && trimmed.contains("-") else { return false }
        return trimmed.allSatisfy { $0 == "|" || $0 == "-" || $0 == ":" || $0 == " " }
    }

    private static func splitTableRow(_ line: String) -> [String] {
        var s = line.trimmingCharacters(in: .whitespaces)
        if s.hasPrefix("|") { s.removeFirst() }
        if s.hasSuffix("|") { s.removeLast() }
        return s.components(separatedBy: "|").map { $0.trimmingCharacters(in: .whitespaces) }
    }
}

private struct WhiteboardMarkdownPreview: View {
    let markdown: String
    let onToggleTask: (Int) -> Void
    let onCopyCode: (String) -> Void

    var body: some View {
        let blocks = MarkdownBlockParser.parse(markdown)
        if blocks.isEmpty {
            VStack(spacing: 8) {
                Image(systemName: "doc.richtext")
                    .font(.system(size: 24))
                    .foregroundStyle(.tertiary)
                Text("暂无 Markdown 内容")
                    .font(.system(size: 13.5))
                    .foregroundStyle(.secondary)
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
        } else {
            ScrollView {
                VStack(alignment: .leading, spacing: 10) {
                    ForEach(blocks) { block in
                        blockView(block)
                    }
                }
                .padding(.horizontal, 20)
                .padding(.vertical, 16)
                .frame(maxWidth: .infinity, alignment: .leading)
                .textSelection(.enabled)
            }
        }
    }

    @ViewBuilder
    private func blockView(_ block: MarkdownBlock) -> some View {
        switch block {
        case .heading(_, let level, let text):
            VStack(alignment: .leading, spacing: 5) {
                inlineMarkdownText(text)
                    .font(.system(size: headingSize(level), weight: .bold))
                    .foregroundStyle(level <= 2 ? Color(red: 0.96, green: 0.98, blue: 1.0) : Color(red: 0.82, green: 0.90, blue: 0.98))
                if level <= 2 {
                    Divider().overlay(Color.white.opacity(0.09))
                }
            }
            .padding(.top, level == 1 ? 4 : 2)

        case .paragraph(_, let text):
            inlineMarkdownText(text)
                .font(.system(size: 14))
                .foregroundStyle(.primary.opacity(0.92))
                .lineSpacing(5)

        case .codeBlock(_, let language, let code):
            VStack(alignment: .leading, spacing: 0) {
                HStack {
                    Text(language.isEmpty ? "code" : language)
                        .font(.system(size: 10.5, weight: .medium, design: .monospaced))
                        .foregroundStyle(.secondary)
                    Spacer()
                    Button {
                        onCopyCode(code)
                    } label: {
                        Label("复制", systemImage: "doc.on.doc")
                            .font(.system(size: 10.5, weight: .medium))
                            .foregroundStyle(.secondary)
                    }
                    .buttonStyle(.plain)
                }
                .padding(.horizontal, 12)
                .padding(.vertical, 6)
                .background(Color.white.opacity(0.04))

                Divider().overlay(Color.white.opacity(0.07))

                ScrollView(.horizontal, showsIndicators: false) {
                    Text(code)
                        .font(.system(size: 12.5, design: .monospaced))
                        .foregroundStyle(Color(red: 0.78, green: 0.92, blue: 0.88))
                        .lineSpacing(3.5)
                        .padding(12)
                        .frame(maxWidth: .infinity, alignment: .leading)
                }
            }
            .background(Color(red: 0.035, green: 0.040, blue: 0.055), in: RoundedRectangle(cornerRadius: 10))
            .overlay(RoundedRectangle(cornerRadius: 10).stroke(Color.white.opacity(0.08), lineWidth: 1))

        case .blockquote(_, let text):
            HStack(alignment: .top, spacing: 10) {
                RoundedRectangle(cornerRadius: 2)
                    .fill(Color(red: 0.44, green: 0.78, blue: 1.0).opacity(0.65))
                    .frame(width: 3)
                inlineMarkdownText(text)
                    .font(.system(size: 13.5))
                    .foregroundStyle(.secondary)
                    .lineSpacing(4)
            }
            .padding(.vertical, 4)
            .padding(.horizontal, 10)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(Color.white.opacity(0.03), in: RoundedRectangle(cornerRadius: 8))

        case .bulletItem(_, let text):
            HStack(alignment: .top, spacing: 8) {
                Text("•")
                    .font(.system(size: 14, weight: .bold))
                    .foregroundStyle(Color(red: 0.44, green: 0.78, blue: 1.0))
                inlineMarkdownText(text)
                    .font(.system(size: 14))
                    .foregroundStyle(.primary.opacity(0.92))
                    .lineSpacing(4)
            }
            .padding(.leading, 4)

        case .orderedItem(_, let number, let text):
            HStack(alignment: .top, spacing: 7) {
                Text("\(number).")
                    .font(.system(size: 13, weight: .semibold, design: .monospaced))
                    .foregroundStyle(Color(red: 0.44, green: 0.78, blue: 1.0))
                inlineMarkdownText(text)
                    .font(.system(size: 14))
                    .foregroundStyle(.primary.opacity(0.92))
                    .lineSpacing(4)
            }
            .padding(.leading, 4)

        case .taskItem(_, let lineIndex, let checked, let text):
            Button {
                onToggleTask(lineIndex)
            } label: {
                HStack(alignment: .top, spacing: 8) {
                    Image(systemName: checked ? "checkmark.square.fill" : "square")
                        .font(.system(size: 14))
                        .foregroundStyle(checked ? Color(red: 0.39, green: 0.90, blue: 0.68) : .secondary)
                        .padding(.top, 2)
                    inlineMarkdownText(text)
                        .font(.system(size: 14))
                        .foregroundStyle(checked ? Color.secondary : Color.primary.opacity(0.92))
                        .strikethrough(checked)
                        .lineSpacing(4)
                        .multilineTextAlignment(.leading)
                }
            }
            .buttonStyle(.plain)
            .padding(.leading, 4)

        case .table(_, let headers, let rows):
            VStack(spacing: 0) {
                HStack(spacing: 0) {
                    ForEach(Array(headers.enumerated()), id: \.offset) { _, header in
                        inlineMarkdownText(header)
                            .font(.system(size: 12.5, weight: .semibold))
                            .foregroundStyle(.primary)
                            .padding(.horizontal, 10)
                            .padding(.vertical, 7)
                            .frame(maxWidth: .infinity, alignment: .leading)
                    }
                }
                .background(Color.white.opacity(0.06))

                ForEach(Array(rows.enumerated()), id: \.offset) { rowIdx, row in
                    Divider().overlay(Color.white.opacity(0.07))
                    HStack(spacing: 0) {
                        ForEach(0..<max(headers.count, row.count), id: \.self) { colIdx in
                            inlineMarkdownText(row[safe: colIdx] ?? "")
                                .font(.system(size: 12.5))
                                .foregroundStyle(.primary.opacity(0.88))
                                .padding(.horizontal, 10)
                                .padding(.vertical, 6)
                                .frame(maxWidth: .infinity, alignment: .leading)
                        }
                    }
                    .background(rowIdx.isMultiple(of: 2) ? Color.clear : Color.white.opacity(0.02))
                }
            }
            .background(Color.white.opacity(0.025), in: RoundedRectangle(cornerRadius: 9))
            .overlay(RoundedRectangle(cornerRadius: 9).stroke(Color.white.opacity(0.09), lineWidth: 1))
            .clipShape(RoundedRectangle(cornerRadius: 9))

        case .divider:
            Divider().overlay(Color.white.opacity(0.14)).padding(.vertical, 4)
        }
    }

    private func headingSize(_ level: Int) -> CGFloat {
        switch level {
        case 1: return 21
        case 2: return 18
        case 3: return 15.5
        default: return 14.5
        }
    }

    private func inlineMarkdownText(_ raw: String) -> Text {
        let options = AttributedString.MarkdownParsingOptions(
            interpretedSyntax: .inlineOnlyPreservingWhitespace
        )
        if let attributed = try? AttributedString(markdown: raw, options: options) {
            return Text(attributed)
        }
        return Text(raw)
    }
}

// MARK: - History Drawer Card

private struct WhiteboardHistoryRow: View {
    let page: WhiteboardPage
    let isActive: Bool
    let onSelect: () -> Void
    let onCopy: () -> Void
    let onDelete: () -> Void

    @State private var isHovered = false

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack(spacing: 6) {
                Text(page.contentBadgeText)
                    .font(.system(size: 9.5, weight: .semibold))
                    .foregroundStyle(badgeColor)
                    .padding(.horizontal, 5.5)
                    .padding(.vertical, 1.5)
                    .background(badgeColor.opacity(0.14), in: Capsule())

                Text(WhiteboardStore.relativeTimestamp(for: page.updatedAt))
                    .font(.system(size: 10))
                    .foregroundStyle(.tertiary)
                    .lineLimit(1)

                Spacer(minLength: 4)

                if isHovered || isActive {
                    Button(action: onDelete) {
                        Image(systemName: "trash")
                            .font(.system(size: 10.5, weight: .medium))
                            .foregroundStyle(Color(red: 1.0, green: 0.54, blue: 0.52))
                            .frame(width: 20, height: 20)
                            .background(Color(red: 1.0, green: 0.36, blue: 0.36).opacity(0.14), in: Circle())
                    }
                    .buttonStyle(.plain)
                    .help("删除此条历史")
                }
            }

            if page.hasText {
                Text(page.previewTitle)
                    .font(.system(size: 12, weight: .medium))
                    .foregroundStyle(.primary.opacity(0.92))
                    .lineLimit(2)
                    .multilineTextAlignment(.leading)
                if !page.previewSnippet.isEmpty {
                    Text(page.previewSnippet)
                        .font(.system(size: 10.5))
                        .foregroundStyle(.secondary.opacity(0.8))
                        .lineLimit(1)
                }
            }

            if page.hasDrawing {
                WhiteboardThumbnailCanvas(strokes: page.strokes)
                    .frame(height: 54)
                    .frame(maxWidth: .infinity)
                    .background(Color(red: 0.045, green: 0.05, blue: 0.068), in: RoundedRectangle(cornerRadius: 7))
                    .overlay(
                        RoundedRectangle(cornerRadius: 7)
                            .stroke(Color.white.opacity(0.07), lineWidth: 1)
                    )
            }
        }
        .padding(.horizontal, 10)
        .padding(.vertical, 8)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(
            isActive
                ? Color(red: 0.36, green: 0.74, blue: 1.0).opacity(0.14)
                : (isHovered ? Color.white.opacity(0.065) : Color.white.opacity(0.035)),
            in: RoundedRectangle(cornerRadius: 10)
        )
        .overlay(
            RoundedRectangle(cornerRadius: 10)
                .stroke(
                    isActive ? Color(red: 0.44, green: 0.78, blue: 1.0).opacity(0.45) : Color.white.opacity(0.06),
                    lineWidth: 1
                )
        )
        .contentShape(RoundedRectangle(cornerRadius: 10))
        .onTapGesture(perform: onSelect)
        .onHover { isHovered = $0 }
        .contextMenu {
            Button("载入到白板", action: onSelect)
            Button("复制内容", action: onCopy)
            Divider()
            Button("删除", role: .destructive, action: onDelete)
        }
    }

    private var badgeColor: Color {
        if page.hasText && page.hasDrawing {
            return Color(red: 0.78, green: 0.63, blue: 1.0)
        }
        return page.hasDrawing
            ? Color(red: 0.39, green: 0.90, blue: 0.68)
            : Color(red: 0.44, green: 0.78, blue: 1.0)
    }
}

private struct WhiteboardThumbnailCanvas: View {
    let strokes: [WhiteboardStroke]

    var body: some View {
        Canvas { context, size in
            let allPoints = strokes.flatMap(\.points)
            guard !allPoints.isEmpty else { return }
            var minX = CGFloat.greatestFiniteMagnitude
            var minY = CGFloat.greatestFiniteMagnitude
            var maxX = -CGFloat.greatestFiniteMagnitude
            var maxY = -CGFloat.greatestFiniteMagnitude
            for pt in allPoints {
                minX = min(minX, pt.x)
                minY = min(minY, pt.y)
                maxX = max(maxX, pt.x)
                maxY = max(maxY, pt.y)
            }
            let contentW = max(maxX - minX, 24)
            let contentH = max(maxY - minY, 24)
            let pad: CGFloat = 6
            let availW = max(size.width - pad * 2, 1)
            let availH = max(size.height - pad * 2, 1)
            let scale = min(availW / contentW, availH / contentH)
            let offsetX = pad + (availW - contentW * scale) * 0.5 - minX * scale
            let offsetY = pad + (availH - contentH * scale) * 0.5 - minY * scale

            for stroke in strokes where !stroke.points.isEmpty {
                let lw = max(1.1, stroke.lineWidth * scale)
                if stroke.points.count == 1 {
                    let p = CGPoint(x: stroke.points[0].x * scale + offsetX, y: stroke.points[0].y * scale + offsetY)
                    context.fill(
                        Path(ellipseIn: CGRect(x: p.x - lw * 0.5, y: p.y - lw * 0.5, width: lw, height: lw)),
                        with: .color(stroke.color.color)
                    )
                    continue
                }
                var path = Path()
                let first = CGPoint(x: stroke.points[0].x * scale + offsetX, y: stroke.points[0].y * scale + offsetY)
                path.move(to: first)
                for i in 1..<stroke.points.count {
                    let pt = CGPoint(x: stroke.points[i].x * scale + offsetX, y: stroke.points[i].y * scale + offsetY)
                    path.addLine(to: pt)
                }
                context.stroke(
                    path,
                    with: .color(stroke.color.color),
                    style: StrokeStyle(lineWidth: lw, lineCap: .round, lineJoin: .round)
                )
            }
        }
    }
}

// MARK: - Live Markdown Syntax Highlighter & Native NSTextView

private enum WhiteboardMarkdownHighlighter {
    private static let headingRegex = try! NSRegularExpression(pattern: #"^(#{1,6})(\s+)(.*)$"#, options: .anchorsMatchLines)
    private static let fencedCodeRegex = try! NSRegularExpression(pattern: #"```[\s\S]*?```"#, options: [])
    private static let inlineCodeRegex = try! NSRegularExpression(pattern: #"`[^`\n]+`"#, options: [])
    private static let boldRegex = try! NSRegularExpression(pattern: #"\*\*([^\*\n]+)\*\*|__([^_\n]+)__"#, options: [])
    private static let italicRegex = try! NSRegularExpression(pattern: #"(?<!\*)\*([^\*\n]+)\*(?!\*)"#, options: [])
    private static let strikeRegex = try! NSRegularExpression(pattern: #"~~([^~\n]+)~~"#, options: [])
    private static let quoteRegex = try! NSRegularExpression(pattern: #"^>\s?.*$"#, options: .anchorsMatchLines)
    private static let listMarkerRegex = try! NSRegularExpression(pattern: #"^(\s*(?:[-*+]|\d+\.)\s+(?:\[[ xX]\]\s+)?)"#, options: .anchorsMatchLines)
    private static let linkRegex = try! NSRegularExpression(pattern: #"\[([^\]]+)\]\(([^\)]+)\)"#, options: [])
    private static let ruleRegex = try! NSRegularExpression(pattern: #"^\s*(?:---+|\*\*\*+|___+)\s*$"#, options: .anchorsMatchLines)

    static func apply(to textView: NSTextView, isMonospaced: Bool) {
        guard !textView.hasMarkedText(), let storage = textView.textStorage else { return }
        let fullRange = NSRange(location: 0, length: storage.length)
        let baseFont: NSFont = isMonospaced
            ? .monospacedSystemFont(ofSize: 13.5, weight: .regular)
            : .systemFont(ofSize: 14.5, weight: .regular)
        let boldFont: NSFont = isMonospaced
            ? .monospacedSystemFont(ofSize: 13.5, weight: .bold)
            : .systemFont(ofSize: 14.5, weight: .bold)
        let italicFont: NSFont = NSFontManager.shared.convert(baseFont, toHaveTrait: .italicFontMask)
        let codeFont: NSFont = .monospacedSystemFont(ofSize: 13, weight: .regular)

        let paragraph = NSMutableParagraphStyle()
        paragraph.lineSpacing = isMonospaced ? 4 : 5

        let baseColor = NSColor(white: 0.93, alpha: 1)
        let dimColor = NSColor(white: 0.52, alpha: 1)
        let skyColor = NSColor(red: 0.44, green: 0.78, blue: 1.0, alpha: 1)
        let mintColor = NSColor(red: 0.42, green: 0.90, blue: 0.70, alpha: 1)
        let codeBg = NSColor(red: 0.14, green: 0.18, blue: 0.24, alpha: 0.75)

        let baseAttributes: [NSAttributedString.Key: Any] = [
            .font: baseFont,
            .foregroundColor: baseColor,
            .paragraphStyle: paragraph
        ]
        textView.typingAttributes = baseAttributes
        guard storage.length > 0 else { return }

        let text = storage.string
        storage.beginEditing()
        storage.setAttributes(baseAttributes, range: fullRange)

        // Blockquotes
        for match in quoteRegex.matches(in: text, range: fullRange) {
            storage.addAttributes([
                .foregroundColor: NSColor(red: 0.68, green: 0.74, blue: 0.84, alpha: 1),
                .font: italicFont
            ], range: match.range)
        }

        // List / task markers
        for match in listMarkerRegex.matches(in: text, range: fullRange) {
            storage.addAttributes([
                .foregroundColor: skyColor,
                .font: boldFont
            ], range: match.range(at: 1))
        }

        // Horizontal rules
        for match in ruleRegex.matches(in: text, range: fullRange) {
            storage.addAttribute(.foregroundColor, value: dimColor, range: match.range)
        }

        // Headings
        for match in headingRegex.matches(in: text, range: fullRange) {
            let hashRange = match.range(at: 1)
            let level = hashRange.length
            let size: CGFloat = level == 1 ? 20 : (level == 2 ? 17.5 : (level == 3 ? 15.5 : 14.5))
            let headingFont: NSFont = isMonospaced
                ? .monospacedSystemFont(ofSize: size, weight: .bold)
                : .systemFont(ofSize: size, weight: .bold)
            storage.addAttributes([
                .font: headingFont,
                .foregroundColor: level <= 2 ? skyColor : NSColor(red: 0.74, green: 0.88, blue: 1.0, alpha: 1)
            ], range: match.range)
            storage.addAttribute(.foregroundColor, value: skyColor.withAlphaComponent(0.5), range: hashRange)
        }

        // Bold
        for match in boldRegex.matches(in: text, range: fullRange) {
            storage.addAttributes([
                .font: boldFont,
                .foregroundColor: NSColor.white
            ], range: match.range)
        }

        // Italic
        for match in italicRegex.matches(in: text, range: fullRange) {
            storage.addAttribute(.font, value: italicFont, range: match.range)
        }

        // Strikethrough
        for match in strikeRegex.matches(in: text, range: fullRange) {
            storage.addAttributes([
                .strikethroughStyle: NSUnderlineStyle.single.rawValue,
                .foregroundColor: dimColor
            ], range: match.range)
        }

        // Links
        for match in linkRegex.matches(in: text, range: fullRange) {
            storage.addAttributes([
                .foregroundColor: skyColor,
                .underlineStyle: NSUnderlineStyle.single.rawValue
            ], range: match.range(at: 1))
            storage.addAttribute(.foregroundColor, value: dimColor, range: match.range(at: 2))
        }

        // Inline code
        for match in inlineCodeRegex.matches(in: text, range: fullRange) {
            storage.addAttributes([
                .font: codeFont,
                .foregroundColor: mintColor,
                .backgroundColor: codeBg
            ], range: match.range)
        }

        // Fenced code blocks (applied last so code syntax wins over markdown markers inside code)
        for match in fencedCodeRegex.matches(in: text, range: fullRange) {
            storage.addAttributes([
                .font: codeFont,
                .foregroundColor: NSColor(red: 0.78, green: 0.92, blue: 0.88, alpha: 1),
                .backgroundColor: NSColor(red: 0.08, green: 0.10, blue: 0.14, alpha: 0.85)
            ], range: match.range)
        }

        storage.endEditing()
    }
}

private struct WhiteboardTextEditor: NSViewRepresentable {
    @Binding var text: String
    let isMonospaced: Bool
    let focusToken: UUID

    func makeCoordinator() -> Coordinator {
        Coordinator(text: $text, isMonospaced: isMonospaced)
    }

    func makeNSView(context: Context) -> NSScrollView {
        let scrollView = NSScrollView()
        scrollView.hasVerticalScroller = true
        scrollView.hasHorizontalScroller = false
        scrollView.autohidesScrollers = true
        scrollView.borderType = .noBorder
        scrollView.drawsBackground = false

        let textView = NSTextView()
        textView.delegate = context.coordinator
        textView.isEditable = true
        textView.isSelectable = true
        textView.allowsUndo = true
        textView.isRichText = false
        textView.importsGraphics = false
        textView.isAutomaticQuoteSubstitutionEnabled = false
        textView.isAutomaticDashSubstitutionEnabled = false
        textView.isAutomaticTextReplacementEnabled = false
        textView.isAutomaticSpellingCorrectionEnabled = false
        textView.drawsBackground = false
        textView.backgroundColor = .clear
        textView.textColor = NSColor(white: 0.94, alpha: 1)
        textView.insertionPointColor = NSColor(red: 0.44, green: 0.78, blue: 1.0, alpha: 1)
        textView.textContainerInset = NSSize(width: 16, height: 14)
        textView.isVerticallyResizable = true
        textView.isHorizontallyResizable = false
        textView.autoresizingMask = [.width]
        textView.textContainer?.widthTracksTextView = true
        textView.minSize = NSSize(width: 0, height: 0)
        textView.maxSize = NSSize(width: CGFloat.greatestFiniteMagnitude, height: CGFloat.greatestFiniteMagnitude)

        textView.string = text
        WhiteboardMarkdownHighlighter.apply(to: textView, isMonospaced: isMonospaced)

        context.coordinator.textView = textView
        context.coordinator.lastFocusToken = focusToken
        context.coordinator.isMonospaced = isMonospaced
        scrollView.documentView = textView

        DispatchQueue.main.async {
            textView.window?.makeFirstResponder(textView)
        }
        return scrollView
    }

    func updateNSView(_ scrollView: NSScrollView, context: Context) {
        guard let textView = scrollView.documentView as? NSTextView else { return }

        var needsHighlight = false
        if context.coordinator.isMonospaced != isMonospaced {
            context.coordinator.isMonospaced = isMonospaced
            needsHighlight = true
        }

        if textView.string != text {
            let selected = textView.selectedRange()
            context.coordinator.isUpdating = true
            textView.string = text
            let newLength = (text as NSString).length
            let clampedLoc = min(selected.location, newLength)
            textView.setSelectedRange(NSRange(location: clampedLoc, length: 0))
            context.coordinator.isUpdating = false
            needsHighlight = true
        }

        if needsHighlight {
            WhiteboardMarkdownHighlighter.apply(to: textView, isMonospaced: isMonospaced)
        }

        if context.coordinator.lastFocusToken != focusToken {
            context.coordinator.lastFocusToken = focusToken
            DispatchQueue.main.async {
                textView.window?.makeFirstResponder(textView)
            }
        }
    }

    final class Coordinator: NSObject, NSTextViewDelegate {
        @Binding var text: String
        var isMonospaced: Bool
        weak var textView: NSTextView?
        var isUpdating = false
        var lastFocusToken = UUID()

        init(text: Binding<String>, isMonospaced: Bool) {
            _text = text
            self.isMonospaced = isMonospaced
        }

        func textDidChange(_ notification: Notification) {
            guard !isUpdating, let textView else { return }
            text = textView.string
            WhiteboardMarkdownHighlighter.apply(to: textView, isMonospaced: isMonospaced)
        }
    }
}
