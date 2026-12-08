import AppKit
import Carbon.HIToolbox
import Combine
import SwiftUI

@MainActor
final class PinnedScreenshotManager: ObservableObject {
    static let shared = PinnedScreenshotManager()

    @Published private(set) var activeCount: Int = 0
    private var controllers: [UUID: PinnedScreenshotWindowController] = [:]

    func pin(cgImage: CGImage, logicalSize: CGSize, screenRect: NSRect) {
        let id = UUID()
        let controller = PinnedScreenshotWindowController(
            id: id,
            cgImage: cgImage,
            baseSize: logicalSize,
            initialScreenRect: screenRect,
            onClose: { [weak self] closedID in
                self?.remove(closedID)
            },
            onCloseAll: { [weak self] in
                self?.closeAll()
            }
        )
        controllers[id] = controller
        activeCount = controllers.count
        controller.show()
    }

    func closeAll() {
        let all = Array(controllers.values)
        controllers.removeAll()
        activeCount = 0
        for controller in all {
            controller.closeWindow()
        }
    }

    private func remove(_ id: UUID) {
        controllers.removeValue(forKey: id)
        activeCount = controllers.count
    }
}

private final class PinnedPanel: NSPanel {
    var onScrollZoom: ((CGFloat) -> Void)?
    var onKeyAction: ((NSEvent) -> Bool)?

    override var canBecomeKey: Bool { true }
    override var canBecomeMain: Bool { false }

    override func scrollWheel(with event: NSEvent) {
        let delta = event.scrollingDeltaY
        if abs(delta) > 0.1 {
            let factor: CGFloat = event.hasPreciseScrollingDeltas ? (1.0 + delta * 0.004) : (1.0 + delta * 0.06)
            onScrollZoom?(factor)
        } else {
            super.scrollWheel(with: event)
        }
    }

    override func magnify(with event: NSEvent) {
        if abs(event.magnification) > 0.001 {
            onScrollZoom?(1.0 + event.magnification)
        } else {
            super.magnify(with: event)
        }
    }

    override func keyDown(with event: NSEvent) {
        if onKeyAction?(event) == true {
            return
        }
        super.keyDown(with: event)
    }
}

private final class PinnedTransparentHostingView<Content: View>: NSHostingView<Content> {
    override var isOpaque: Bool { false }

    override func viewDidMoveToWindow() {
        super.viewDidMoveToWindow()
        window?.isOpaque = false
        window?.backgroundColor = .clear
        layer?.backgroundColor = NSColor.clear.cgColor
    }
}

@MainActor
private final class PinnedScreenshotState: ObservableObject {
    @Published var scale: CGFloat = 1.0
    @Published var imageOpacity: Double = 1.0
    @Published var toast: String?
    @Published var isRecognizingText = false

    private var toastTask: Task<Void, Never>?

    func showToast(_ text: String) {
        toastTask?.cancel()
        toast = text
        toastTask = Task { [weak self] in
            do { try await Task.sleep(for: .seconds(1.5)) } catch { return }
            self?.toast = nil
        }
    }
}

@MainActor
private final class PinnedScreenshotWindowController {
    let id: UUID
    private let cgImage: CGImage
    private let nsImage: NSImage
    private let baseSize: CGSize
    private let state = PinnedScreenshotState()
    private let shadowPadding: CGFloat = 18
    private var panel: PinnedPanel?
    private let onClose: (UUID) -> Void
    private let onCloseAll: () -> Void

    init(
        id: UUID,
        cgImage: CGImage,
        baseSize: CGSize,
        initialScreenRect: NSRect,
        onClose: @escaping (UUID) -> Void,
        onCloseAll: @escaping () -> Void
    ) {
        self.id = id
        self.cgImage = cgImage
        self.baseSize = CGSize(width: max(baseSize.width, 80), height: max(baseSize.height, 60))
        self.nsImage = NSImage(cgImage: cgImage, size: self.baseSize)
        self.onClose = onClose
        self.onCloseAll = onCloseAll

        let paddedRect = NSRect(
            x: initialScreenRect.origin.x - shadowPadding,
            y: initialScreenRect.origin.y - shadowPadding,
            width: self.baseSize.width + shadowPadding * 2,
            height: self.baseSize.height + shadowPadding * 2
        )

        let view = PinnedScreenshotView(
            image: nsImage,
            state: state,
            shadowPadding: shadowPadding,
            onCopy: { [weak self] in self?.copyImage() },
            onOCR: { [weak self] in self?.runOCR() },
            onSave: { [weak self] in self?.saveImage() },
            onSetScale: { [weak self] newScale in self?.setScale(newScale) },
            onCycleOpacity: { [weak self] in self?.cycleOpacity() },
            onSetOpacity: { [weak self] op in self?.setOpacity(op) },
            onClose: { [weak self] in self?.closeAndNotify() },
            onCloseAll: onCloseAll
        )

        let host = PinnedTransparentHostingView(rootView: view)
        host.sizingOptions = []

        let panel = PinnedPanel(
            contentRect: paddedRect,
            styleMask: [.borderless, .nonactivatingPanel],
            backing: .buffered,
            defer: false
        )
        panel.appearance = NSAppearance(named: .darkAqua)
        panel.isOpaque = false
        panel.backgroundColor = .clear
        panel.hasShadow = false
        panel.isFloatingPanel = true
        panel.hidesOnDeactivate = false
        panel.ignoresMouseEvents = false
        panel.level = .floating
        panel.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary]
        panel.isMovable = true
        panel.isMovableByWindowBackground = false
        panel.isReleasedWhenClosed = false
        panel.contentView = host

        panel.onScrollZoom = { [weak self] factor in
            guard let self else { return }
            self.setScale(self.state.scale * factor)
        }
        panel.onKeyAction = { [weak self] event in
            self?.handleKeyDown(event) ?? false
        }

        self.panel = panel
    }

    func show() {
        guard let panel else { return }
        panel.alphaValue = 0
        panel.orderFrontRegardless()
        NSAnimationContext.runAnimationGroup { ctx in
            ctx.duration = 0.16
            ctx.timingFunction = CAMediaTimingFunction(controlPoints: 0.16, 1, 0.3, 1)
            panel.animator().alphaValue = 1
        }
    }

    func closeWindow() {
        panel?.orderOut(nil)
        panel = nil
    }

    private func closeAndNotify() {
        guard let panel else {
            onClose(id)
            return
        }
        NSAnimationContext.runAnimationGroup { ctx in
            ctx.duration = 0.12
            ctx.timingFunction = CAMediaTimingFunction(name: .easeIn)
            panel.animator().alphaValue = 0
        } completionHandler: { [weak self] in
            Task { @MainActor in
                guard let self else { return }
                self.closeWindow()
                self.onClose(self.id)
            }
        }
    }

    private func setScale(_ rawScale: CGFloat) {
        let clamped = min(max(rawScale, 0.25), 4.0)
        guard abs(clamped - state.scale) > 0.004, let panel else { return }
        state.scale = clamped
        let newW = (baseSize.width * clamped).rounded() + shadowPadding * 2
        let newH = (baseSize.height * clamped).rounded() + shadowPadding * 2
        let centerX = panel.frame.midX
        let centerY = panel.frame.midY
        let targetFrame = NSRect(
            x: (centerX - newW / 2).rounded(),
            y: (centerY - newH / 2).rounded(),
            width: newW,
            height: newH
        )
        panel.setFrame(targetFrame, display: true)
        state.showToast("\(Int((clamped * 100).rounded()))%")
    }

    private func cycleOpacity() {
        let next: Double
        if state.imageOpacity > 0.9 {
            next = 0.72
        } else if state.imageOpacity > 0.6 {
            next = 0.45
        } else {
            next = 1.0
        }
        setOpacity(next)
    }

    private func setOpacity(_ value: Double) {
        state.imageOpacity = value
        state.showToast("透明度 \(Int((value * 100).rounded()))%")
    }

    private func copyImage() {
        if ScreenshotService.copyToPasteboard(cgImage) {
            state.showToast("已复制图片")
        }
    }

    private func saveImage() {
        if ScreenshotService.savePNGWithPanel(cgImage) != nil {
            state.showToast("已保存 PNG")
        }
    }

    private func runOCR() {
        guard !state.isRecognizingText else { return }
        state.isRecognizingText = true
        let image = cgImage
        Task { @MainActor [weak self] in
            let text = await ScreenshotService.recognizeText(in: image)
            guard let self else { return }
            self.state.isRecognizingText = false
            if let text, !text.isEmpty {
                NSPasteboard.general.clearContents()
                NSPasteboard.general.setString(text, forType: .string)
                self.state.showToast("已复制识别文字")
            } else {
                self.state.showToast("未识别到文字")
            }
        }
    }

    private func handleKeyDown(_ event: NSEvent) -> Bool {
        let mods = event.modifierFlags.intersection([.command, .shift, .option, .control])
        if mods.isEmpty && event.keyCode == UInt16(kVK_Escape) {
            closeAndNotify()
            return true
        }
        if mods == .command {
            switch event.keyCode {
            case UInt16(kVK_ANSI_C):
                copyImage(); return true
            case UInt16(kVK_ANSI_S):
                saveImage(); return true
            case UInt16(kVK_ANSI_W):
                closeAndNotify(); return true
            case UInt16(kVK_ANSI_0):
                setScale(1.0); return true
            case UInt16(kVK_ANSI_Equal):
                setScale(state.scale * 1.15); return true
            case UInt16(kVK_ANSI_Minus):
                setScale(state.scale / 1.15); return true
            default:
                break
            }
        }
        return false
    }
}

private struct PinnedScreenshotView: View {
    let image: NSImage
    @ObservedObject var state: PinnedScreenshotState
    let shadowPadding: CGFloat
    let onCopy: () -> Void
    let onOCR: () -> Void
    let onSave: () -> Void
    let onSetScale: (CGFloat) -> Void
    let onCycleOpacity: () -> Void
    let onSetOpacity: (Double) -> Void
    let onClose: () -> Void
    let onCloseAll: () -> Void

    @State private var isHovered = false
    @State private var isDragging = false

    var body: some View {
        ZStack {
            Image(nsImage: image)
                .resizable()
                .interpolation(.high)
                .aspectRatio(contentMode: .fill)
                .opacity(state.imageOpacity)
                .clipShape(RoundedRectangle(cornerRadius: 10, style: .continuous))
                .overlay {
                    // Native AppKit drag & double-click surface matched pixel-for-pixel to the image frame.
                    PinnedDragSurface(
                        onDoubleClick: onCopy,
                        onDragStateChange: { dragging in
                            isDragging = dragging
                        }
                    )
                    .clipShape(RoundedRectangle(cornerRadius: 10, style: .continuous))
                }
                .overlay(
                    RoundedRectangle(cornerRadius: 10, style: .continuous)
                        .stroke(
                            isDragging
                                ? Color(red: 0.44, green: 0.78, blue: 1.0).opacity(0.95)
                                : (isHovered
                                    ? Color(red: 0.44, green: 0.78, blue: 1.0).opacity(0.75)
                                    : Color.white.opacity(0.24)),
                            lineWidth: isDragging ? 2 : (isHovered ? 1.5 : 1)
                        )
                        .allowsHitTesting(false)
                )
                .shadow(
                    color: .black.opacity(isDragging ? 0.58 : 0.45),
                    radius: isDragging ? 20 : 14,
                    y: isDragging ? 9 : 5
                )
                .scaleEffect(isDragging ? 1.008 : 1.0)
                .animation(.easeOut(duration: 0.12), value: isDragging)

            // Toast pill
            if let toast = state.toast {
                Text(toast)
                    .font(.system(size: 11.5, weight: .semibold, design: .monospaced))
                    .foregroundStyle(.white)
                    .padding(.horizontal, 11)
                    .padding(.vertical, 5)
                    .background(Color(red: 0.08, green: 0.10, blue: 0.14).opacity(0.92), in: Capsule())
                    .overlay(Capsule().stroke(Color.white.opacity(0.18), lineWidth: 1))
                    .shadow(color: .black.opacity(0.35), radius: 6, y: 2)
                    .transition(.opacity.combined(with: .scale(scale: 0.94)))
                    .allowsHitTesting(false)
            }

            // Hover-revealed glass HUD (hidden while dragging for a clean lift feel)
            if isHovered && !isDragging {
                VStack {
                    HStack {
                        Spacer()
                        Button(action: onClose) {
                            Image(systemName: "xmark")
                                .font(.system(size: 10, weight: .bold))
                                .foregroundStyle(.white.opacity(0.9))
                                .frame(width: 22, height: 22)
                                .background(Color.black.opacity(0.62), in: Circle())
                                .overlay(Circle().stroke(Color.white.opacity(0.18), lineWidth: 1))
                        }
                        .buttonStyle(.plain)
                        .help("关闭悬浮截屏 (Esc)")
                        .padding(7)
                    }

                    Spacer()

                    hoverControlBar
                        .padding(.bottom, 8)
                        .padding(.horizontal, 8)
                }
                .transition(.opacity)
            }
        }
        .padding(shadowPadding)
        .onHover { hovering in
            withAnimation(.easeOut(duration: 0.14)) {
                isHovered = hovering
            }
        }
        .animation(.easeOut(duration: 0.15), value: state.toast)
        .contextMenu {
            Button("复制图片 (⌘C)", action: onCopy)
            Button("识别文字 (OCR)", action: onOCR)
            Button("保存为 PNG… (⌘S)", action: onSave)
            Divider()
            Menu("缩放比例") {
                Button("50%") { onSetScale(0.5) }
                Button("100%（原始大小）") { onSetScale(1.0) }
                Button("150%") { onSetScale(1.5) }
                Button("200%") { onSetScale(2.0) }
            }
            Menu("透明度") {
                Button("100%（不透明）") { onSetOpacity(1.0) }
                Button("75%") { onSetOpacity(0.75) }
                Button("50%") { onSetOpacity(0.5) }
                Button("30%") { onSetOpacity(0.3) }
            }
            Divider()
            Button("关闭此悬浮窗 (Esc)", role: .destructive, action: onClose)
            Button("关闭全部悬浮窗", role: .destructive, action: onCloseAll)
        }
    }

    private var hoverControlBar: some View {
        HStack(spacing: 3) {
            Button {
                onSetScale(state.scale / 1.15)
            } label: {
                Image(systemName: "minus")
                    .font(.system(size: 10, weight: .bold))
                    .foregroundStyle(.white.opacity(0.86))
                    .frame(width: 20, height: 22)
            }
            .buttonStyle(.plain)
            .help("缩小 (⌘- / 滚轮 / 双指捏合)")

            Button {
                onSetScale(1.0)
            } label: {
                Text("\(Int((state.scale * 100).rounded()))%")
                    .font(.system(size: 10, weight: .semibold, design: .monospaced))
                    .foregroundStyle(.white.opacity(0.92))
                    .padding(.horizontal, 4)
                    .padding(.vertical, 3.5)
            }
            .buttonStyle(.plain)
            .help("恢复 100% 原始大小 (⌘0)")

            Button {
                onSetScale(state.scale * 1.15)
            } label: {
                Image(systemName: "plus")
                    .font(.system(size: 10, weight: .bold))
                    .foregroundStyle(.white.opacity(0.86))
                    .frame(width: 20, height: 22)
            }
            .buttonStyle(.plain)
            .help("放大 (⌘+ / 滚轮 / 双指捏合)")

            Divider().frame(height: 12).overlay(Color.white.opacity(0.16))

            Button(action: onCycleOpacity) {
                Image(systemName: state.imageOpacity < 0.9 ? "circle.lefthalf.filled" : "circle.fill")
                    .font(.system(size: 11, weight: .medium))
                    .foregroundStyle(.white.opacity(0.88))
                    .frame(width: 24, height: 22)
            }
            .buttonStyle(.plain)
            .help("切换透明度（100% / 72% / 45%）")

            Button(action: onCopy) {
                Image(systemName: "doc.on.doc")
                    .font(.system(size: 11, weight: .medium))
                    .foregroundStyle(.white.opacity(0.9))
                    .frame(width: 24, height: 22)
            }
            .buttonStyle(.plain)
            .help("复制图片 (⌘C)")

            Button(action: onOCR) {
                Group {
                    if state.isRecognizingText {
                        ProgressView().controlSize(.mini).scaleEffect(0.75)
                    } else {
                        Image(systemName: "text.viewfinder")
                            .font(.system(size: 11, weight: .medium))
                            .foregroundStyle(.white.opacity(0.9))
                    }
                }
                .frame(width: 24, height: 22)
            }
            .buttonStyle(.plain)
            .help("识别图片中的文字 (OCR)")

            Button(action: onSave) {
                Image(systemName: "square.and.arrow.down")
                    .font(.system(size: 11, weight: .medium))
                    .foregroundStyle(.white.opacity(0.9))
                    .frame(width: 24, height: 22)
            }
            .buttonStyle(.plain)
            .help("保存为 PNG (⌘S)")
        }
        .padding(.horizontal, 6)
        .padding(.vertical, 3.5)
        .background(Color(red: 0.08, green: 0.09, blue: 0.12).opacity(0.88), in: Capsule())
        .overlay(Capsule().stroke(Color.white.opacity(0.16), lineWidth: 1))
        .shadow(color: .black.opacity(0.35), radius: 8, y: 2)
    }
}

private struct PinnedDragSurface: NSViewRepresentable {
    let onDoubleClick: () -> Void
    let onDragStateChange: (Bool) -> Void

    func makeNSView(context: Context) -> DragNSView {
        let view = DragNSView()
        view.onDoubleClick = onDoubleClick
        view.onDragStateChange = onDragStateChange
        return view
    }

    func updateNSView(_ nsView: DragNSView, context: Context) {
        nsView.onDoubleClick = onDoubleClick
        nsView.onDragStateChange = onDragStateChange
    }

    final class DragNSView: NSView {
        var onDoubleClick: (() -> Void)?
        var onDragStateChange: ((Bool) -> Void)?

        private var dragStartMouseLocation: NSPoint?
        private var dragStartWindowOrigin: NSPoint?

        override init(frame frameRect: NSRect) {
            super.init(frame: frameRect)
            wantsLayer = true
            // Tiny non-zero alpha prevents macOS WindowServer from treating
            // this transparent drag surface as click-through.
            layer?.backgroundColor = NSColor(white: 0, alpha: 0.01).cgColor
        }

        required init?(coder: NSCoder) {
            fatalError("init(coder:) has not been implemented")
        }

        override var mouseDownCanMoveWindow: Bool { false }

        override func acceptsFirstMouse(for event: NSEvent?) -> Bool {
            true
        }

        override func resetCursorRects() {
            super.resetCursorRects()
            addCursorRect(bounds, cursor: .openHand)
        }

        override func mouseDown(with event: NSEvent) {
            if event.clickCount == 2 {
                onDoubleClick?()
                return
            }
            guard let window else { return }
            dragStartMouseLocation = NSEvent.mouseLocation
            dragStartWindowOrigin = window.frame.origin
            NSCursor.closedHand.push()
            onDragStateChange?(true)
        }

        override func mouseDragged(with event: NSEvent) {
            guard let window,
                  let startMouse = dragStartMouseLocation,
                  let startOrigin = dragStartWindowOrigin else { return }
            let currentMouse = NSEvent.mouseLocation
            let dx = currentMouse.x - startMouse.x
            let dy = currentMouse.y - startMouse.y
            window.setFrameOrigin(NSPoint(x: startOrigin.x + dx, y: startOrigin.y + dy))
            NSCursor.closedHand.set()
        }

        override func mouseUp(with event: NSEvent) {
            if dragStartMouseLocation != nil {
                NSCursor.pop()
                onDragStateChange?(false)
            }
            dragStartMouseLocation = nil
            dragStartWindowOrigin = nil
        }
    }
}
