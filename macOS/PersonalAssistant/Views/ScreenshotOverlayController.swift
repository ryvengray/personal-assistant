import AppKit
import Carbon.HIToolbox
import SwiftUI

private final class CaptureOverlayPanel: NSPanel {
    override var canBecomeKey: Bool { true }
    override var canBecomeMain: Bool { true }
}

@MainActor
final class ScreenshotOverlayController {
    static let shared = ScreenshotOverlayController()

    private var panel: CaptureOverlayPanel?
    private var keyMonitor: Any?
    private var isCapturing = false

    func startCapture(onError: @escaping (String, Bool) -> Void) {
        guard !isCapturing else { return }
        if panel != nil {
            dismiss()
            return
        }
        isCapturing = true

        // Hide the launcher first so it does not appear in the screenshot.
        let wasLauncherVisible = LauncherPanelController.shared.isPresented
        if wasLauncherVisible {
            LauncherPanelController.shared.hidePreservingState()
        }

        Task { @MainActor [weak self] in
            if wasLauncherVisible {
                // Give WindowServer one brief beat to remove the launcher panel before capturing.
                try? await Task.sleep(for: .milliseconds(60))
            }
            guard let self else { return }
            defer { self.isCapturing = false }

            do {
                let captured = try await ScreenshotService.captureActiveScreen()
                self.presentOverlay(for: captured)
            } catch let error as ScreenshotError {
                let needsPermission = if case .permissionDenied = error { true } else { false }
                onError(error.localizedDescription, needsPermission)
            } catch {
                onError(error.localizedDescription, false)
            }
        }
    }

    func dismiss() {
        if let keyMonitor {
            NSEvent.removeMonitor(keyMonitor)
            self.keyMonitor = nil
        }
        panel?.orderOut(nil)
        panel = nil
        NSCursor.arrow.set()
    }

    private func presentOverlay(for captured: CapturedScreen) {
        let model = ScreenshotSessionModel(
            captured: captured,
            onFinishCopy: { [weak self] cgImage in
                ScreenshotService.copyToPasteboard(cgImage)
                if UserDefaults.standard.bool(forKey: "screenshotAutoSaveToDesktop") {
                    _ = ScreenshotService.quickSaveToDesktop(cgImage)
                }
                self?.dismiss()
            },
            onFinishPin: { [weak self] cgImage, logicalSize, globalRect in
                self?.dismiss()
                PinnedScreenshotManager.shared.pin(
                    cgImage: cgImage,
                    logicalSize: logicalSize,
                    screenRect: globalRect
                )
            },
            onFinishSave: { [weak self] cgImage in
                self?.dismiss()
                _ = ScreenshotService.savePNGWithPanel(cgImage)
            },
            onFinishOCR: { [weak self] cgImage in
                self?.dismiss()
                Task { @MainActor in
                    if let text = await ScreenshotService.recognizeText(in: cgImage), !text.isEmpty {
                        NSPasteboard.general.clearContents()
                        NSPasteboard.general.setString(text, forType: .string)
                    }
                }
            },
            onCancel: { [weak self] in
                self?.dismiss()
            }
        )

        let rootView = ScreenshotOverlayView(model: model)
        let host = NSHostingView(rootView: rootView)
        host.frame = NSRect(origin: .zero, size: captured.screen.frame.size)

        let panel = CaptureOverlayPanel(
            contentRect: captured.screen.frame,
            styleMask: [.borderless, .nonactivatingPanel],
            backing: .buffered,
            defer: false
        )
        panel.appearance = NSAppearance(named: .darkAqua)
        panel.level = .screenSaver
        panel.isOpaque = true
        panel.backgroundColor = .black
        panel.hasShadow = false
        panel.hidesOnDeactivate = false
        panel.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .stationary]
        panel.isReleasedWhenClosed = false
        panel.contentView = host

        self.panel = panel
        installKeyMonitor(for: model)

        NSApp.activate(ignoringOtherApps: true)
        panel.makeKeyAndOrderFront(nil)
    }

    private func installKeyMonitor(for model: ScreenshotSessionModel) {
        if let keyMonitor { NSEvent.removeMonitor(keyMonitor) }
        keyMonitor = NSEvent.addLocalMonitorForEvents(matching: .keyDown) { [weak model] event in
            guard let model else { return event }
            let mods = event.modifierFlags.intersection([.command, .shift, .option, .control])

            // While typing an inline text annotation, let normal text input through; Esc cancels input, Return commits.
            if model.isEditingTextAnnotation {
                if mods.isEmpty && event.keyCode == UInt16(kVK_Escape) {
                    model.cancelTextAnnotation()
                    return nil
                }
                return event
            }

            if mods.isEmpty {
                switch event.keyCode {
                case UInt16(kVK_Escape):
                    model.cancel()
                    return nil
                case UInt16(kVK_Return), UInt16(kVK_ANSI_KeypadEnter):
                    if model.hasSelection {
                        model.copySelection()
                        return nil
                    }
                case UInt16(kVK_ANSI_C):
                    if !model.hasSelection, let hex = model.hoveredColor?.hex {
                        NSPasteboard.general.clearContents()
                        NSPasteboard.general.setString(hex, forType: .string)
                        model.showToast("已复制色值 \(hex)")
                        return nil
                    }
                case UInt16(kVK_ANSI_P):
                    if model.hasSelection {
                        model.pinSelection()
                        return nil
                    }
                default:
                    break
                }
            } else if mods == .command {
                switch event.keyCode {
                case UInt16(kVK_ANSI_A):
                    model.selectFullScreen()
                    return nil
                case UInt16(kVK_ANSI_C):
                    if model.hasSelection {
                        model.copySelection()
                        return nil
                    }
                case UInt16(kVK_ANSI_P):
                    if model.hasSelection {
                        model.pinSelection()
                        return nil
                    }
                case UInt16(kVK_ANSI_S):
                    if model.hasSelection {
                        model.saveSelection()
                        return nil
                    }
                case UInt16(kVK_ANSI_Z):
                    model.undoAnnotation()
                    return nil
                default:
                    break
                }
            }
            return event
        }
    }
}

// MARK: - Session Model

@MainActor
private final class ScreenshotSessionModel: ObservableObject {
    let captured: CapturedScreen

    @Published var selectionRect: CGRect?
    @Published var hoveredPoint: CGPoint?
    @Published var hoveredWindow: DetectedWindowRect?
    @Published var hoveredColor: (hex: String, color: Color)?

    @Published var activeTool: ScreenshotTool = .select
    @Published var activeColor: ScreenshotColor = .coral
    @Published var strokeWidth: CGFloat = 3.0
    @Published var annotations: [ScreenshotAnnotation] = []

    // Inline text annotation draft
    @Published var textDraftOrigin: CGPoint?
    @Published var textDraftContent: String = ""

    @Published var toast: String?
    private var toastTask: Task<Void, Never>?

    let onFinishCopy: (CGImage) -> Void
    let onFinishPin: (CGImage, CGSize, NSRect) -> Void
    let onFinishSave: (CGImage) -> Void
    let onFinishOCR: (CGImage) -> Void
    let onCancel: () -> Void

    init(
        captured: CapturedScreen,
        onFinishCopy: @escaping (CGImage) -> Void,
        onFinishPin: @escaping (CGImage, CGSize, NSRect) -> Void,
        onFinishSave: @escaping (CGImage) -> Void,
        onFinishOCR: @escaping (CGImage) -> Void,
        onCancel: @escaping () -> Void
    ) {
        self.captured = captured
        self.onFinishCopy = onFinishCopy
        self.onFinishPin = onFinishPin
        self.onFinishSave = onFinishSave
        self.onFinishOCR = onFinishOCR
        self.onCancel = onCancel
    }

    var hasSelection: Bool {
        if let rect = selectionRect {
            return rect.width >= 4 && rect.height >= 4
        }
        return false
    }

    var isEditingTextAnnotation: Bool {
        textDraftOrigin != nil
    }

    func updateHover(at point: CGPoint?) {
        hoveredPoint = point
        guard !hasSelection, let point else {
            hoveredWindow = nil
            hoveredColor = nil
            return
        }
        hoveredWindow = captured.windows.first { $0.rect.contains(point) }
        hoveredColor = captured.hexColor(at: point)
    }

    func selectFullScreen() {
        selectionRect = CGRect(origin: .zero, size: captured.screenSize)
        hoveredWindow = nil
    }

    func toggleTool(_ tool: ScreenshotTool) {
        commitTextAnnotationIfNeeded()
        if activeTool == tool {
            activeTool = .select
        } else {
            activeTool = tool
        }
    }

    func addAnnotation(_ annotation: ScreenshotAnnotation) {
        annotations.append(annotation)
    }

    func undoAnnotation() {
        guard !annotations.isEmpty else { return }
        annotations.removeLast()
    }

    func beginTextAnnotation(at point: CGPoint) {
        commitTextAnnotationIfNeeded()
        textDraftOrigin = point
        textDraftContent = ""
    }

    func commitTextAnnotationIfNeeded() {
        guard let origin = textDraftOrigin else { return }
        let trimmed = textDraftContent.trimmingCharacters(in: .whitespacesAndNewlines)
        if !trimmed.isEmpty {
            let fontSize: CGFloat = strokeWidth <= 2.5 ? 15 : (strokeWidth <= 4.5 ? 19 : 24)
            annotations.append(.text(id: UUID(), origin: origin, content: trimmed, color: activeColor, fontSize: fontSize))
        }
        textDraftOrigin = nil
        textDraftContent = ""
    }

    func cancelTextAnnotation() {
        textDraftOrigin = nil
        textDraftContent = ""
    }

    func renderSelection() -> (cgImage: CGImage, localRect: CGRect)? {
        commitTextAnnotationIfNeeded()
        guard let rect = selectionRect?.standardized, rect.width >= 4, rect.height >= 4 else { return nil }
        guard let image = ScreenshotService.renderCroppedImage(
            from: captured.cgImage,
            screenSize: captured.screenSize,
            cropRect: rect,
            annotations: annotations
        ) else { return nil }
        return (image, rect)
    }

    func copySelection() {
        guard let rendered = renderSelection() else { return }
        onFinishCopy(rendered.cgImage)
    }

    func pinSelection() {
        guard let rendered = renderSelection() else { return }
        let globalRect = captured.globalAppKitRect(for: rendered.localRect)
        onFinishPin(rendered.cgImage, rendered.localRect.size, globalRect)
    }

    func saveSelection() {
        guard let rendered = renderSelection() else { return }
        onFinishSave(rendered.cgImage)
    }

    func ocrSelection() {
        guard let rendered = renderSelection() else { return }
        onFinishOCR(rendered.cgImage)
    }

    func cancel() {
        onCancel()
    }

    func showToast(_ message: String) {
        toastTask?.cancel()
        toast = message
        toastTask = Task { [weak self] in
            do { try await Task.sleep(for: .seconds(1.4)) } catch { return }
            self?.toast = nil
        }
    }
}

// MARK: - Overlay View

private enum SelectionDragMode {
    case creating(origin: CGPoint)
    case moving(initialRect: CGRect, startPoint: CGPoint)
    case resizing(initialRect: CGRect, handle: ResizeHandle)
    case annotating(startPoint: CGPoint)
}

private enum ResizeHandle: CaseIterable {
    case topLeft, top, topRight, right, bottomRight, bottom, bottomLeft, left

    func point(in rect: CGRect) -> CGPoint {
        switch self {
        case .topLeft: return CGPoint(x: rect.minX, y: rect.minY)
        case .top: return CGPoint(x: rect.midX, y: rect.minY)
        case .topRight: return CGPoint(x: rect.maxX, y: rect.minY)
        case .right: return CGPoint(x: rect.maxX, y: rect.midY)
        case .bottomRight: return CGPoint(x: rect.maxX, y: rect.maxY)
        case .bottom: return CGPoint(x: rect.midX, y: rect.maxY)
        case .bottomLeft: return CGPoint(x: rect.minX, y: rect.maxY)
        case .left: return CGPoint(x: rect.minX, y: rect.midY)
        }
    }

    func resizedRect(from initial: CGRect, to point: CGPoint, bounds: CGRect) -> CGRect {
        let clampedX = min(max(point.x, bounds.minX), bounds.maxX)
        let clampedY = min(max(point.y, bounds.minY), bounds.maxY)
        var minX = initial.minX
        var maxX = initial.maxX
        var minY = initial.minY
        var maxY = initial.maxY

        switch self {
        case .topLeft: minX = clampedX; minY = clampedY
        case .top: minY = clampedY
        case .topRight: maxX = clampedX; minY = clampedY
        case .right: maxX = clampedX
        case .bottomRight: maxX = clampedX; maxY = clampedY
        case .bottom: maxY = clampedY
        case .bottomLeft: minX = clampedX; maxY = clampedY
        case .left: minX = clampedX
        }
        return CGRect(
            x: min(minX, maxX),
            y: min(minY, maxY),
            width: max(abs(maxX - minX), 12),
            height: max(abs(maxY - minY), 12)
        )
    }
}

private struct ScreenshotOverlayView: View {
    @ObservedObject var model: ScreenshotSessionModel
    @State private var dragMode: SelectionDragMode?
    @State private var liveAnnotation: ScreenshotAnnotation?
    @State private var livePenPoints: [CGPoint] = []
    @State private var lastSelectionTapTime: Date?
    @State private var lastSelectionTapPoint: CGPoint?
    @FocusState private var textInputFocused: Bool

    private let accentBlue = Color(red: 0.36, green: 0.76, blue: 1.0)
    private let accentMint = Color(red: 0.32, green: 0.88, blue: 0.65)

    var body: some View {
        let size = model.captured.screenSize
        ZStack(alignment: .topLeading) {
            // 1. Frozen Retina screen image
            Image(nsImage: model.captured.nsImage)
                .resizable()
                .interpolation(.none)
                .frame(width: size.width, height: size.height)

            // 2. Dimmed backdrop with cutout + selection border + annotations
            Canvas { context, canvasSize in
                let fullRect = CGRect(origin: .zero, size: canvasSize)
                let cutout = model.selectionRect ?? model.hoveredWindow?.rect

                var maskPath = Path()
                maskPath.addRect(fullRect)
                if let cutout, cutout.width >= 2, cutout.height >= 2 {
                    maskPath.addRect(cutout)
                }
                let maskOpacity = model.hasSelection ? 0.60 : 0.48
                context.fill(maskPath, with: .color(Color.black.opacity(maskOpacity)), style: FillStyle(eoFill: true))

                // Render committed & live annotations clipped inside selection
                if let selection = model.selectionRect {
                    context.drawLayer { layerCtx in
                        layerCtx.clip(to: Path(selection))
                        for ann in model.annotations {
                            drawAnnotation(ann, in: &layerCtx)
                        }
                        if let liveAnnotation {
                            drawAnnotation(liveAnnotation, in: &layerCtx)
                        }
                    }

                    // Geek HUD selection frame: soft neon glow + crisp hairline + L-shaped corner brackets + edge grips
                    drawGeekSelectionFrame(selection, isActiveDrag: isDraggingSelection, in: &context)
                } else if let hoverWin = model.hoveredWindow {
                    drawGeekHoverFrame(hoverWin.rect, in: &context)
                }
            }
            .frame(width: size.width, height: size.height)
            .contentShape(Rectangle())
            .onContinuousHover { phase in
                switch phase {
                case .active(let loc):
                    model.updateHover(at: loc)
                    updateCursor(at: loc)
                case .ended:
                    model.updateHover(at: nil)
                    NSCursor.arrow.set()
                }
            }
            .gesture(mainDragGesture(bounds: CGRect(origin: .zero, size: size)))

            // 3. Top hint pill (before selection)
            if !model.hasSelection {
                topHintPill
                    .position(x: size.width / 2, y: 42)
                    .allowsHitTesting(false)
            }

            // 4. Live color loupe near cursor (before selection)
            if !model.hasSelection, let pt = model.hoveredPoint, let colorInfo = model.hoveredColor {
                colorLoupeBadge(point: pt, hex: colorInfo.hex, swatch: colorInfo.color, bounds: size)
                    .allowsHitTesting(false)
            }

            // 5. Dimension badge above selection
            if let rect = model.selectionRect, rect.width >= 4, rect.height >= 4 {
                dimensionBadge(for: rect)
                    .allowsHitTesting(false)
            }

            // 6. Inline text annotation input
            if let origin = model.textDraftOrigin {
                inlineTextEditor(at: origin)
            }

            // 7. Floating glass toolbar when selection is active and not currently dragging selection
            if let rect = model.selectionRect, rect.width >= 4, rect.height >= 4, !isDraggingSelection {
                floatingToolbar(for: rect, screenSize: size)
            }

            // 8. Toast overlay
            if let toast = model.toast {
                Text(toast)
                    .font(.system(size: 12, weight: .semibold, design: .monospaced))
                    .foregroundStyle(.white)
                    .padding(.horizontal, 14)
                    .padding(.vertical, 7)
                    .background(Color(red: 0.08, green: 0.10, blue: 0.14).opacity(0.92), in: Capsule())
                    .overlay(Capsule().stroke(accentMint.opacity(0.45), lineWidth: 1))
                    .position(x: size.width / 2, y: 84)
                    .allowsHitTesting(false)
            }
        }
        .frame(width: size.width, height: size.height)
    }

    private var isDraggingSelection: Bool {
        if case .creating = dragMode { return true }
        if case .moving = dragMode { return true }
        if case .resizing = dragMode { return true }
        return false
    }

    // MARK: - Drag & Gesture Handling

    private func mainDragGesture(bounds: CGRect) -> some Gesture {
        DragGesture(minimumDistance: 0, coordinateSpace: .local)
            .onChanged { value in
                let start = value.startLocation
                let current = value.location

                if dragMode == nil {
                    dragMode = resolveDragMode(start: start)
                    if case .moving = dragMode {
                        NSCursor.closedHand.set()
                    }
                    if case .annotating = dragMode, model.activeTool == .pen {
                        livePenPoints = [start]
                    }
                }

                guard let mode = dragMode else { return }
                switch mode {
                case .creating(let origin):
                    let dx = current.x - origin.x
                    let dy = current.y - origin.y
                    if hypot(dx, dy) >= 4 {
                        model.selectionRect = CGRect(
                            x: min(origin.x, current.x),
                            y: min(origin.y, current.y),
                            width: abs(dx),
                            height: abs(dy)
                        ).intersection(bounds)
                    }

                case .moving(let initial, let dragStart):
                    let dx = current.x - dragStart.x
                    let dy = current.y - dragStart.y
                    let clampedX = min(max(initial.origin.x + dx, bounds.minX), bounds.maxX - initial.width)
                    let clampedY = min(max(initial.origin.y + dy, bounds.minY), bounds.maxY - initial.height)
                    model.selectionRect = CGRect(x: clampedX, y: clampedY, width: initial.width, height: initial.height)

                case .resizing(let initial, let handle):
                    model.selectionRect = handle.resizedRect(from: initial, to: current, bounds: bounds)

                case .annotating(let startPt):
                    updateLiveAnnotation(from: startPt, to: current)
                }
            }
            .onEnded { value in
                defer {
                    dragMode = nil
                    liveAnnotation = nil
                    livePenPoints = []
                    updateCursor(at: value.location)
                }
                guard let mode = dragMode else { return }
                switch mode {
                case .creating(let origin):
                    let dist = hypot(value.location.x - origin.x, value.location.y - origin.y)
                    if dist < 4, let hoverWin = model.hoveredWindow {
                        model.selectionRect = hoverWin.rect
                    }
                case .annotating(let startPt):
                    if model.activeTool == .text {
                        model.beginTextAnnotation(at: startPt)
                        DispatchQueue.main.async { textInputFocused = true }
                    } else if let liveAnnotation {
                        model.addAnnotation(liveAnnotation)
                    }
                case .moving(let initial, let startPoint):
                    let dist = hypot(value.location.x - startPoint.x, value.location.y - startPoint.y)
                    if dist < 4, initial.contains(value.location) {
                        let now = Date()
                        if let prevTime = lastSelectionTapTime,
                           let prevPoint = lastSelectionTapPoint,
                           now.timeIntervalSince(prevTime) <= 0.35,
                           hypot(value.location.x - prevPoint.x, value.location.y - prevPoint.y) <= 16 {
                            lastSelectionTapTime = nil
                            lastSelectionTapPoint = nil
                            model.copySelection()
                        } else {
                            lastSelectionTapTime = now
                            lastSelectionTapPoint = value.location
                        }
                    } else {
                        lastSelectionTapTime = nil
                        lastSelectionTapPoint = nil
                    }
                case .resizing:
                    lastSelectionTapTime = nil
                    lastSelectionTapPoint = nil
                }
            }
    }

    private func resolveDragMode(start: CGPoint) -> SelectionDragMode {
        guard let rect = model.selectionRect, rect.width >= 4, rect.height >= 4 else {
            return .creating(origin: start)
        }

        // Check resize handles first (within 10pt radius)
        for handle in ResizeHandle.allCases {
            let hp = handle.point(in: rect)
            if hypot(start.x - hp.x, start.y - hp.y) <= 10 {
                return .resizing(initialRect: rect, handle: handle)
            }
        }

        if rect.contains(start) {
            if model.activeTool == .select {
                return .moving(initialRect: rect, startPoint: start)
            } else {
                return .annotating(startPoint: start)
            }
        }

        // Clicking outside when no annotations starts a new selection
        if model.annotations.isEmpty {
            model.selectionRect = nil
            return .creating(origin: start)
        }
        return .moving(initialRect: rect, startPoint: start)
    }

    private func updateLiveAnnotation(from start: CGPoint, to current: CGPoint) {
        let rect = CGRect(
            x: min(start.x, current.x),
            y: min(start.y, current.y),
            width: abs(current.x - start.x),
            height: abs(current.y - start.y)
        )
        switch model.activeTool {
        case .rectangle:
            liveAnnotation = .rectangle(id: UUID(), rect: rect, color: model.activeColor, lineWidth: model.strokeWidth)
        case .ellipse:
            liveAnnotation = .ellipse(id: UUID(), rect: rect, color: model.activeColor, lineWidth: model.strokeWidth)
        case .arrow:
            liveAnnotation = .arrow(id: UUID(), start: start, end: current, color: model.activeColor, lineWidth: model.strokeWidth)
        case .pen:
            if let last = livePenPoints.last {
                if hypot(current.x - last.x, current.y - last.y) >= 2.0 {
                    livePenPoints.append(current)
                }
            } else {
                livePenPoints = [start, current]
            }
            liveAnnotation = .pen(id: UUID(), points: livePenPoints, color: model.activeColor, lineWidth: model.strokeWidth)
        case .mosaic:
            liveAnnotation = .mosaic(id: UUID(), rect: rect, blockSize: max(8, model.strokeWidth * 3.5))
        case .select, .text:
            break
        }
    }

    // MARK: - Subviews

    private var topHintPill: some View {
        HStack(spacing: 10) {
            Image(systemName: "viewfinder")
                .foregroundStyle(accentBlue)
            Text("拖拽框选区域 · 单击选中窗口 · ⌘A 全屏 · C 复制色值 · Esc 取消")
                .font(.system(size: 12, weight: .medium))
                .foregroundStyle(.white.opacity(0.92))
        }
        .padding(.horizontal, 14)
        .padding(.vertical, 7)
        .background(Color(red: 0.08, green: 0.09, blue: 0.12).opacity(0.88), in: Capsule())
        .overlay(Capsule().stroke(Color.white.opacity(0.16), lineWidth: 1))
        .shadow(color: .black.opacity(0.35), radius: 10, y: 4)
    }

    private func colorLoupeBadge(point: CGPoint, hex: String, swatch: Color, bounds: CGSize) -> some View {
        let offsetX: CGFloat = point.x + 150 > bounds.width ? -78 : 78
        let offsetY: CGFloat = point.y + 70 > bounds.height ? -38 : 38
        return HStack(spacing: 7) {
            RoundedRectangle(cornerRadius: 4)
                .fill(swatch)
                .frame(width: 16, height: 16)
                .overlay(RoundedRectangle(cornerRadius: 4).stroke(Color.white.opacity(0.4), lineWidth: 1))
            VStack(alignment: .leading, spacing: 1) {
                Text(hex)
                    .font(.system(size: 11, weight: .semibold, design: .monospaced))
                    .foregroundStyle(.white)
                Text("\(Int(point.x)), \(Int(point.y))")
                    .font(.system(size: 9.5, design: .monospaced))
                    .foregroundStyle(.white.opacity(0.62))
            }
        }
        .padding(.horizontal, 9)
        .padding(.vertical, 6)
        .background(Color(red: 0.08, green: 0.09, blue: 0.12).opacity(0.9), in: RoundedRectangle(cornerRadius: 9))
        .overlay(RoundedRectangle(cornerRadius: 9).stroke(Color.white.opacity(0.16), lineWidth: 1))
        .shadow(color: .black.opacity(0.35), radius: 6, y: 2)
        .position(x: point.x + offsetX, y: point.y + offsetY)
    }

    private func dimensionBadge(for rect: CGRect) -> some View {
        let w = Int(rect.width.rounded())
        let h = Int(rect.height.rounded())
        let isMovingOrResizing: Bool = {
            switch dragMode {
            case .moving, .resizing, .creating: return true
            default: return false
            }
        }()
        let yPos = rect.minY >= 36 ? rect.minY - 18 : rect.minY + 18
        let halfW: CGFloat = isMovingOrResizing ? 92 : 54
        let xPos = min(max(rect.minX + halfW, halfW + 8), model.captured.screenSize.width - halfW - 8)
        return HStack(spacing: 6) {
            Circle()
                .fill(isMovingOrResizing ? accentMint : accentBlue)
                .frame(width: 5.5, height: 5.5)
                .shadow(color: (isMovingOrResizing ? accentMint : accentBlue).opacity(0.85), radius: 3)
            Text("\(w) × \(h)")
                .font(.system(size: 11, weight: .semibold, design: .monospaced))
                .foregroundStyle(.white.opacity(0.96))
            if isMovingOrResizing {
                Text("X:\(Int(rect.minX.rounded())) Y:\(Int(rect.minY.rounded()))")
                    .font(.system(size: 10, weight: .medium, design: .monospaced))
                    .foregroundStyle(Color(red: 0.45, green: 0.88, blue: 0.96).opacity(0.9))
            }
        }
        .padding(.horizontal, 9)
        .padding(.vertical, 4)
        .background(Color(red: 0.055, green: 0.065, blue: 0.095).opacity(0.92), in: RoundedRectangle(cornerRadius: 6, style: .continuous))
        .overlay(
            RoundedRectangle(cornerRadius: 6, style: .continuous)
                .stroke(
                    (isMovingOrResizing ? accentMint : accentBlue).opacity(0.55),
                    lineWidth: 1
                )
        )
        .shadow(color: accentBlue.opacity(0.22), radius: 8, y: 2)
        .position(x: xPos, y: yPos)
    }

    private func drawGeekSelectionFrame(_ rect: CGRect, isActiveDrag: Bool, in context: inout GraphicsContext) {
        let neonCyan = Color(red: 0.30, green: 0.86, blue: 1.0)
        let neonMint = Color(red: 0.32, green: 0.94, blue: 0.78)
        let primaryColor = isActiveDrag ? neonMint : neonCyan

        // 1. Soft outer neon halo
        context.stroke(
            Path(rect),
            with: .color(primaryColor.opacity(isActiveDrag ? 0.34 : 0.22)),
            lineWidth: 5
        )

        // 2. Crisp precision hairline frame
        context.stroke(
            Path(rect),
            with: .color(primaryColor.opacity(0.92)),
            lineWidth: 1
        )

        // 3. Subtle rule-of-thirds & center reticle guides while actively dragging/resizing
        if isActiveDrag && rect.width >= 60 && rect.height >= 60 {
            var grid = Path()
            let x1 = rect.minX + rect.width / 3
            let x2 = rect.minX + rect.width * 2 / 3
            let y1 = rect.minY + rect.height / 3
            let y2 = rect.minY + rect.height * 2 / 3
            grid.move(to: CGPoint(x: x1, y: rect.minY)); grid.addLine(to: CGPoint(x: x1, y: rect.maxY))
            grid.move(to: CGPoint(x: x2, y: rect.minY)); grid.addLine(to: CGPoint(x: x2, y: rect.maxY))
            grid.move(to: CGPoint(x: rect.minX, y: y1)); grid.addLine(to: CGPoint(x: rect.maxX, y: y1))
            grid.move(to: CGPoint(x: rect.minX, y: y2)); grid.addLine(to: CGPoint(x: rect.maxX, y: y2))
            context.stroke(
                grid,
                with: .color(primaryColor.opacity(0.20)),
                style: StrokeStyle(lineWidth: 0.75, dash: [4, 4])
            )
        }

        // 4. Precision L-shaped viewfinder corner brackets
        let arm = min(14, max(6, min(rect.width, rect.height) * 0.25))
        var brackets = Path()
        // Top-left
        brackets.move(to: CGPoint(x: rect.minX, y: rect.minY + arm))
        brackets.addLine(to: CGPoint(x: rect.minX, y: rect.minY))
        brackets.addLine(to: CGPoint(x: rect.minX + arm, y: rect.minY))
        // Top-right
        brackets.move(to: CGPoint(x: rect.maxX - arm, y: rect.minY))
        brackets.addLine(to: CGPoint(x: rect.maxX, y: rect.minY))
        brackets.addLine(to: CGPoint(x: rect.maxX, y: rect.minY + arm))
        // Bottom-right
        brackets.move(to: CGPoint(x: rect.maxX, y: rect.maxY - arm))
        brackets.addLine(to: CGPoint(x: rect.maxX, y: rect.maxY))
        brackets.addLine(to: CGPoint(x: rect.maxX - arm, y: rect.maxY))
        // Bottom-left
        brackets.move(to: CGPoint(x: rect.minX + arm, y: rect.maxY))
        brackets.addLine(to: CGPoint(x: rect.minX, y: rect.maxY))
        brackets.addLine(to: CGPoint(x: rect.minX, y: rect.maxY - arm))

        context.stroke(
            brackets,
            with: .color(neonMint.opacity(0.98)),
            style: StrokeStyle(lineWidth: 2.5, lineCap: .square, lineJoin: .miter)
        )

        // 5. Sleek micro-pill grips on the 4 edge midpoints
        if rect.width >= 36 && rect.height >= 36 {
            let gripLen: CGFloat = 14
            let gripThick: CGFloat = 3
            let edgeRects = [
                CGRect(x: rect.midX - gripLen / 2, y: rect.minY - gripThick / 2, width: gripLen, height: gripThick),
                CGRect(x: rect.midX - gripLen / 2, y: rect.maxY - gripThick / 2, width: gripLen, height: gripThick),
                CGRect(x: rect.minX - gripThick / 2, y: rect.midY - gripLen / 2, width: gripThick, height: gripLen),
                CGRect(x: rect.maxX - gripThick / 2, y: rect.midY - gripLen / 2, width: gripThick, height: gripLen)
            ]
            for grip in edgeRects {
                let pill = Path(roundedRect: grip, cornerRadius: 1.5)
                context.fill(pill, with: .color(.white.opacity(0.92)))
                context.stroke(pill, with: .color(primaryColor.opacity(0.85)), lineWidth: 0.75)
            }
        }
    }

    private func drawGeekHoverFrame(_ rect: CGRect, in context: inout GraphicsContext) {
        let neonCyan = Color(red: 0.30, green: 0.86, blue: 1.0)
        // Soft halo + dashed lock-on border
        context.stroke(Path(rect), with: .color(neonCyan.opacity(0.20)), lineWidth: 5)
        context.stroke(
            Path(rect),
            with: .color(neonCyan.opacity(0.88)),
            style: StrokeStyle(lineWidth: 1.25, dash: [7, 4])
        )

        // Corner lock-on brackets
        let arm = min(16, max(8, min(rect.width, rect.height) * 0.18))
        var brackets = Path()
        brackets.move(to: CGPoint(x: rect.minX, y: rect.minY + arm))
        brackets.addLine(to: CGPoint(x: rect.minX, y: rect.minY))
        brackets.addLine(to: CGPoint(x: rect.minX + arm, y: rect.minY))

        brackets.move(to: CGPoint(x: rect.maxX - arm, y: rect.minY))
        brackets.addLine(to: CGPoint(x: rect.maxX, y: rect.minY))
        brackets.addLine(to: CGPoint(x: rect.maxX, y: rect.minY + arm))

        brackets.move(to: CGPoint(x: rect.maxX, y: rect.maxY - arm))
        brackets.addLine(to: CGPoint(x: rect.maxX, y: rect.maxY))
        brackets.addLine(to: CGPoint(x: rect.maxX - arm, y: rect.maxY))

        brackets.move(to: CGPoint(x: rect.minX + arm, y: rect.maxY))
        brackets.addLine(to: CGPoint(x: rect.minX, y: rect.maxY))
        brackets.addLine(to: CGPoint(x: rect.minX, y: rect.maxY - arm))

        context.stroke(
            brackets,
            with: .color(neonCyan),
            style: StrokeStyle(lineWidth: 2.5, lineCap: .square, lineJoin: .miter)
        )
    }

    private func updateCursor(at point: CGPoint) {
        if case .moving = dragMode {
            NSCursor.closedHand.set()
            return
        }
        guard let rect = model.selectionRect, rect.width >= 4, rect.height >= 4 else {
            NSCursor.crosshair.set()
            return
        }
        for handle in ResizeHandle.allCases {
            let hp = handle.point(in: rect)
            if hypot(point.x - hp.x, point.y - hp.y) <= 10 {
                switch handle {
                case .left, .right:
                    NSCursor.resizeLeftRight.set()
                case .top, .bottom:
                    NSCursor.resizeUpDown.set()
                case .topLeft, .topRight, .bottomLeft, .bottomRight:
                    NSCursor.crosshair.set()
                }
                return
            }
        }
        if rect.contains(point) {
            if model.activeTool == .select {
                NSCursor.openHand.set()
            } else if model.activeTool == .text {
                NSCursor.iBeam.set()
            } else {
                NSCursor.crosshair.set()
            }
        } else {
            NSCursor.crosshair.set()
        }
    }

    private func inlineTextEditor(at origin: CGPoint) -> some View {
        let fontSize: CGFloat = model.strokeWidth <= 2.5 ? 15 : (model.strokeWidth <= 4.5 ? 19 : 24)
        return TextField("输入文字，回车确认", text: $model.textDraftContent)
            .textFieldStyle(.plain)
            .font(.system(size: fontSize, weight: .semibold))
            .foregroundStyle(model.activeColor.color)
            .focused($textInputFocused)
            .onSubmit { model.commitTextAnnotationIfNeeded() }
            .padding(.horizontal, 8)
            .padding(.vertical, 4)
            .frame(minWidth: 160, maxWidth: 360)
            .background(Color.black.opacity(0.68), in: RoundedRectangle(cornerRadius: 7))
            .overlay(RoundedRectangle(cornerRadius: 7).stroke(accentBlue.opacity(0.75), lineWidth: 1.2))
            .position(x: origin.x + 80, y: origin.y + 14)
    }

    private func floatingToolbar(for rect: CGRect, screenSize: CGSize) -> some View {
        let showStyleBar = model.activeTool != .select
        let barHeight: CGFloat = showStyleBar ? 84 : 44
        let idealY = rect.maxY + 10 + barHeight / 2
        let yPos: CGFloat
        if idealY + barHeight / 2 <= screenSize.height - 12 {
            yPos = idealY
        } else if rect.minY - 10 - barHeight >= 12 {
            yPos = rect.minY - 10 - barHeight / 2
        } else {
            yPos = max(barHeight / 2 + 16, rect.maxY - barHeight / 2 - 14)
        }
        let xPos = min(max(rect.midX, 290), screenSize.width - 290)

        return VStack(spacing: 6) {
            HStack(spacing: 4) {
                ForEach(ScreenshotTool.annotationTools) { tool in
                    toolbarToolButton(tool)
                }

                Button {
                    model.undoAnnotation()
                } label: {
                    Image(systemName: "arrow.uturn.backward")
                        .font(.system(size: 12, weight: .medium))
                        .foregroundStyle(model.annotations.isEmpty ? Color.white.opacity(0.28) : Color.white.opacity(0.88))
                        .frame(width: 28, height: 28)
                }
                .buttonStyle(.plain)
                .disabled(model.annotations.isEmpty)
                .help("撤销标注 (⌘Z)")

                Divider().frame(height: 18).overlay(Color.white.opacity(0.16)).padding(.horizontal, 3)

                // Pin / Float on desktop
                Button {
                    model.pinSelection()
                } label: {
                    Label("悬浮", systemImage: "pin")
                        .font(.system(size: 11.5, weight: .medium))
                        .foregroundStyle(.white.opacity(0.9))
                        .padding(.horizontal, 8)
                        .padding(.vertical, 5)
                }
                .buttonStyle(.plain)
                .help("悬浮到桌面置顶展示 (P)")

                // OCR
                Button {
                    model.ocrSelection()
                } label: {
                    Image(systemName: "text.viewfinder")
                        .font(.system(size: 12.5, weight: .medium))
                        .foregroundStyle(.white.opacity(0.88))
                        .frame(width: 28, height: 28)
                }
                .buttonStyle(.plain)
                .help("识别选区文字并复制 (OCR)")

                // Save PNG
                Button {
                    model.saveSelection()
                } label: {
                    Image(systemName: "square.and.arrow.down")
                        .font(.system(size: 12.5, weight: .medium))
                        .foregroundStyle(.white.opacity(0.88))
                        .frame(width: 28, height: 28)
                }
                .buttonStyle(.plain)
                .help("保存为 PNG (⌘S)")

                Divider().frame(height: 18).overlay(Color.white.opacity(0.16)).padding(.horizontal, 2)

                // Cancel
                Button {
                    model.cancel()
                } label: {
                    Image(systemName: "xmark")
                        .font(.system(size: 12, weight: .semibold))
                        .foregroundStyle(.white.opacity(0.82))
                        .frame(width: 28, height: 28)
                }
                .buttonStyle(.plain)
                .help("取消 (Esc)")

                // Done / Copy
                Button {
                    model.copySelection()
                } label: {
                    Label("复制", systemImage: "checkmark")
                        .font(.system(size: 11.5, weight: .medium))
                        .foregroundStyle(.white.opacity(0.92))
                        .padding(.horizontal, 8)
                        .padding(.vertical, 5)
                }
                .buttonStyle(.plain)
                .help("复制到剪贴板并完成 (双击选区 / ↵ / ⌘C)")
            }
            .padding(.horizontal, 10)
            .padding(.vertical, 6)
            .background(Color(red: 0.08, green: 0.09, blue: 0.125).opacity(0.94), in: Capsule())
            .overlay(Capsule().stroke(Color.white.opacity(0.16), lineWidth: 1))
            .shadow(color: .black.opacity(0.42), radius: 12, y: 4)

            if showStyleBar {
                annotationStyleBar
            }
        }
        .position(x: xPos, y: yPos)
    }

    private func toolbarToolButton(_ tool: ScreenshotTool) -> some View {
        let isActive = model.activeTool == tool
        return Button {
            model.toggleTool(tool)
        } label: {
            Image(systemName: tool.symbol)
                .font(.system(size: 12.5, weight: .medium))
                .foregroundStyle(isActive ? accentBlue : .white.opacity(0.86))
                .frame(width: 28, height: 28)
                .background(isActive ? accentBlue.opacity(0.22) : Color.clear, in: Circle())
        }
        .buttonStyle(.plain)
        .help(tool.title)
    }

    private var annotationStyleBar: some View {
        HStack(spacing: 8) {
            if model.activeTool != .mosaic {
                HStack(spacing: 6) {
                    ForEach(ScreenshotColor.allCases) { swatch in
                        let selected = model.activeColor == swatch
                        Button {
                            model.activeColor = swatch
                        } label: {
                            Circle()
                                .fill(swatch.color)
                                .frame(width: selected ? 16 : 13, height: selected ? 16 : 13)
                                .overlay(
                                    Circle().stroke(Color.white.opacity(selected ? 0.92 : 0.2), lineWidth: selected ? 2 : 1)
                                )
                        }
                        .buttonStyle(.plain)
                        .help(swatch.label)
                    }
                }
                Divider().frame(height: 14).overlay(Color.white.opacity(0.15))
            }

            HStack(spacing: 5) {
                ForEach([(2.0, "细"), (3.5, "中"), (6.0, "粗")], id: \.0) { width, label in
                    let isSelected = abs(model.strokeWidth - width) < 0.2
                    Button {
                        model.strokeWidth = width
                    } label: {
                        ZStack {
                            Circle()
                                .fill(isSelected ? Color.white.opacity(0.18) : Color.clear)
                                .frame(width: 22, height: 22)
                            Circle()
                                .fill(isSelected ? model.activeColor.color : Color.white.opacity(0.6))
                                .frame(width: max(4, width + 2), height: max(4, width + 2))
                        }
                    }
                    .buttonStyle(.plain)
                    .help("粗细：\(label)")
                }
            }
        }
        .padding(.horizontal, 11)
        .padding(.vertical, 5)
        .background(Color(red: 0.08, green: 0.09, blue: 0.125).opacity(0.92), in: Capsule())
        .overlay(Capsule().stroke(Color.white.opacity(0.14), lineWidth: 1))
        .shadow(color: .black.opacity(0.35), radius: 8, y: 3)
    }

    // MARK: - Live Canvas Annotation Rendering

    private func drawAnnotation(_ annotation: ScreenshotAnnotation, in context: inout GraphicsContext) {
        switch annotation {
        case .rectangle(_, let rect, let color, let lw):
            let path = Path(roundedRect: rect.standardized, cornerRadius: 3)
            context.stroke(path, with: .color(color.color), lineWidth: lw)

        case .ellipse(_, let rect, let color, let lw):
            let path = Path(ellipseIn: rect.standardized)
            context.stroke(path, with: .color(color.color), lineWidth: lw)

        case .arrow(_, let start, let end, let color, let lw):
            drawArrow(from: start, to: end, color: color.color, lineWidth: lw, in: &context)

        case .pen(_, let points, let color, let lw):
            guard !points.isEmpty else { return }
            var path = Path()
            path.move(to: points[0])
            for i in 1..<points.count {
                let prev = points[i - 1]
                let curr = points[i]
                let mid = CGPoint(x: (prev.x + curr.x) * 0.5, y: (prev.y + curr.y) * 0.5)
                path.addQuadCurve(to: mid, control: prev)
            }
            if let last = points.last { path.addLine(to: last) }
            context.stroke(path, with: .color(color.color), style: StrokeStyle(lineWidth: lw, lineCap: .round, lineJoin: .round))

        case .mosaic(_, let rawRect, let blockSize):
            let rect = rawRect.standardized
            guard rect.width >= 2, rect.height >= 2 else { return }
            let cell = max(8, blockSize)
            let cols = Int(ceil(rect.width / cell))
            let rows = Int(ceil(rect.height / cell))
            for r in 0..<rows {
                for c in 0..<cols {
                    let tile = CGRect(
                        x: rect.minX + CGFloat(c) * cell,
                        y: rect.minY + CGFloat(r) * cell,
                        width: min(cell, rect.maxX - (rect.minX + CGFloat(c) * cell)),
                        height: min(cell, rect.maxY - (rect.minY + CGFloat(r) * cell))
                    )
                    let shade = (r + c).isMultiple(of: 2) ? 0.20 : 0.30
                    context.fill(Path(tile), with: .color(Color(white: shade, opacity: 0.92)))
                }
            }

        case .text(_, let origin, let content, let color, let fontSize):
            let resolved = context.resolve(
                Text(content)
                    .font(.system(size: fontSize, weight: .semibold))
                    .foregroundColor(color.color)
            )
            context.draw(resolved, at: origin, anchor: .topLeading)
        }
    }

    private func drawArrow(from start: CGPoint, to end: CGPoint, color: Color, lineWidth: CGFloat, in context: inout GraphicsContext) {
        let dx = end.x - start.x
        let dy = end.y - start.y
        guard hypot(dx, dy) >= 2 else { return }
        let headLength = max(12, lineWidth * 4.2)
        let headAngle: CGFloat = .pi / 6
        let angle = atan2(dy, dx)
        let shaftEnd = CGPoint(
            x: end.x - cos(angle) * headLength * 0.65,
            y: end.y - sin(angle) * headLength * 0.65
        )

        var shaft = Path()
        shaft.move(to: start)
        shaft.addLine(to: shaftEnd)
        context.stroke(shaft, with: .color(color), style: StrokeStyle(lineWidth: lineWidth, lineCap: .round))

        let p1 = CGPoint(x: end.x - headLength * cos(angle - headAngle), y: end.y - headLength * sin(angle - headAngle))
        let p2 = CGPoint(x: end.x - headLength * cos(angle + headAngle), y: end.y - headLength * sin(angle + headAngle))
        var head = Path()
        head.move(to: end)
        head.addLine(to: p1)
        head.addLine(to: p2)
        head.closeSubpath()
        context.fill(head, with: .color(color))
    }
}
