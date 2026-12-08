import AppKit
import ApplicationServices
import Carbon.HIToolbox
import SwiftUI
import OSLog

private final class AssistantPanel: NSPanel {
    override var canBecomeKey: Bool { true }
    override var canBecomeMain: Bool { true }
}

private final class TransparentHostingView<Content: View>: NSHostingView<Content> {
    override var isOpaque: Bool { false }

    override func viewDidMoveToWindow() {
        super.viewDidMoveToWindow()
        // Hosting a root view can restore the default window fill on attachment.
        // Apply transparency after attachment as well as at window creation.
        window?.isOpaque = false
        window?.backgroundColor = .clear
        layer?.backgroundColor = NSColor.clear.cgColor
    }
}

/// A dedicated panel avoids relying on SwiftUI Window scene restoration when the app is menu-bar only.
@MainActor
final class LauncherPanelController {
    enum AutomaticPasteReadiness {
        case ready
        case noPreviousApplication
        case accessibilityPermissionRequired
    }

    static let shared = LauncherPanelController()
    private var panel: NSPanel?
    private var keyMonitor: Any?
    private var presentationRevision = 0
    private var isHiding = false
    private var wantsPresentation = false
    private var activationObserver: NSObjectProtocol?
    private var deactivationObserver: NSObjectProtocol?
    private var moveObserver: NSObjectProtocol?
    private var isPreparingPresentation = false
    private var isPresentingAuxiliaryModal = false
    private var isProgrammaticFrameChange = false
    private var savedTopCenterAnchor: NSPoint?
    private let savedAnchorXKey = "launcherSavedTopCenterX"
    private let savedAnchorYKey = "launcherSavedTopCenterY"
    private var previousApplication: NSRunningApplication?
    private var previousWindow: AXUIElement?
    private var previousInput: AXUIElement?
    private var previousSelection: CFTypeRef?
    private var pasteTask: Task<Void, Never>?
    private let pasteLogger = Logger(subsystem: "com.ryven.personalassistant", category: "ClipboardPaste")

    var isPresented: Bool {
        panel?.isVisible == true && wantsPresentation && !isHiding
    }

    func prepareForPresentation() {
        pasteTask?.cancel()
        // Reset the query without starting a resize against the previous results.
        isPreparingPresentation = true
        // Keep the app that was active before the launcher took focus. Clipboard
        // selection can then return focus to it and complete the paste there.
        if let frontmost = NSWorkspace.shared.frontmostApplication,
           frontmost != NSRunningApplication.current {
            previousApplication = frontmost
            previousWindow = nil
            previousInput = nil
            previousSelection = nil
            if AXIsProcessTrusted() {
                let application = AXUIElementCreateApplication(frontmost.processIdentifier)
                AXUIElementSetMessagingTimeout(application, 0.2)
                previousWindow = accessibilityElement(application, attribute: kAXFocusedWindowAttribute)
                previousInput = accessibilityElement(application, attribute: kAXFocusedUIElementAttribute)
                if let input = previousInput {
                    AXUIElementCopyAttributeValue(input, kAXSelectedTextRangeAttribute as CFString, &previousSelection)
                }
            }
        } else if !isPresented {
            previousApplication = nil
            previousWindow = nil
            previousInput = nil
            previousSelection = nil
        }
    }

    func pasteIntoPreviousApplication(onFailure: @escaping (String) -> Void) {
        pasteTask?.cancel()
        pasteLogger.notice("Starting paste; target PID=\(self.previousApplication?.processIdentifier ?? -1)")
        guard let application = activatePreviousApplication() else {
            onFailure("无法返回原应用，内容已复制，可手动粘贴。")
            return
        }
        let window = previousWindow
        let input = previousInput
        let selection = previousSelection
        let revision = presentationRevision
        pasteTask = Task { @MainActor [weak self] in
            guard let self else { return }
            let deadline = ContinuousClock.now + .seconds(2)
            let target = AXUIElementCreateApplication(application.processIdentifier)
            AXUIElementSetMessagingTimeout(target, 0.2)
            var restoredFocus = false
            var readySince: ContinuousClock.Instant?
            while ContinuousClock.now < deadline {
                guard !Task.isCancelled, self.presentationRevision == revision,
                      !self.wantsPresentation else {
                    self.pasteLogger.notice("Paste cancelled by a new presentation or task cancellation")
                    return
                }
                guard !application.isTerminated else { break }
                if application.isActive {
                    if !restoredFocus {
                        if let window {
                            AXUIElementPerformAction(window, kAXRaiseAction as CFString)
                        }
                        if let input {
                            AXUIElementSetAttributeValue(input, kAXFocusedAttribute as CFString, kCFBooleanTrue)
                            if let selection {
                                AXUIElementSetAttributeValue(input, kAXSelectedTextRangeAttribute as CFString, selection)
                            }
                        }
                        restoredFocus = true
                    }
                    let focused = self.accessibilityElement(target, attribute: kAXFocusedUIElementAttribute)
                    // Some apps do not expose their editor through AX. In that
                    // case activation restores their own first responder.
                    let focusReady = input.map { saved in focused.map { CFEqual(saved, $0) } ?? false } ?? true
                    let heldModifiers = CGEventSource.flagsState(.combinedSessionState)
                        .intersection([.maskCommand, .maskControl, .maskAlternate, .maskShift])
                    if focusReady && heldModifiers.isEmpty {
                        if readySince == nil { readySince = .now }
                        if let readySince, ContinuousClock.now - readySince >= .milliseconds(60) {
                            if !self.postPasteShortcut(to: application.processIdentifier) {
                                onFailure("无法发送粘贴按键，内容已复制，可手动粘贴。")
                            }
                            return
                        }
                    } else {
                        readySince = nil
                    }
                } else {
                    // Do not steal focus back if the user switches away after
                    // the target has become active.
                    if restoredFocus { break }
                    readySince = nil
                }
                do { try await Task.sleep(for: .milliseconds(30)) } catch { return }
            }
            onFailure("未能恢复原输入位置，内容已复制。请回到输入框后按 ⌘V 粘贴。")
            self.pasteLogger.error("Paste stopped before dispatch: target focus was not ready")
        }
    }

    private func accessibilityElement(_ element: AXUIElement, attribute: String) -> AXUIElement? {
        var value: CFTypeRef?
        guard AXUIElementCopyAttributeValue(element, attribute as CFString, &value) == .success,
              let value, CFGetTypeID(value) == AXUIElementGetTypeID() else { return nil }
        return (value as! AXUIElement)
    }

    /// Sending Command-V to another process is guarded by macOS Accessibility
    /// permission. Keep a missing paste target distinct from a missing
    /// permission so users are not incorrectly sent to System Settings.
    func automaticPasteReadiness() -> AutomaticPasteReadiness {
        guard let application = previousApplication, !application.isTerminated else { return .noPreviousApplication }
        return AXIsProcessTrusted() ? .ready : .accessibilityPermissionRequired
    }

    func openAccessibilitySettings() {
        guard let url = URL(string: "x-apple.systempreferences:com.apple.preference.security?Privacy_Accessibility") else { return }
        NSWorkspace.shared.open(url)
    }

    func restorePreviousApplication() {
        _ = activatePreviousApplication()
    }

    private func activatePreviousApplication() -> NSRunningApplication? {
        guard let application = previousApplication,
              application != NSRunningApplication.current, !application.isTerminated else { return nil }
        NSApp.yieldActivation(to: application)
        guard application.activate(from: .current, options: []) else { return nil }
        return application
    }

    private func postPasteShortcut(to processIdentifier: pid_t) -> Bool {
        guard AXIsProcessTrusted(), let source = CGEventSource(stateID: .privateState),
              let keyDown = CGEvent(keyboardEventSource: source, virtualKey: CGKeyCode(kVK_ANSI_V), keyDown: true),
              let keyUp = CGEvent(keyboardEventSource: source, virtualKey: CGKeyCode(kVK_ANSI_V), keyDown: false) else { return false }
        keyDown.flags = .maskCommand
        keyUp.flags = .maskCommand
        keyDown.postToPid(processIdentifier)
        keyUp.postToPid(processIdentifier)
        pasteLogger.notice("Dispatched Command-V to PID=\(processIdentifier)")
        return true
    }

    func show(store: AssistantStore) {
        if panel == nil {
            let host = TransparentHostingView(rootView: LauncherView().environmentObject(store))
            // The SwiftUI glass shapes own all material and edge rendering.
            // A second visual-effect surface underneath changes both tint and silhouette.
            host.sizingOptions = []
            let newPanel = AssistantPanel(
                contentRect: NSRect(x: 0, y: 0, width: 656, height: 80),
                styleMask: [.borderless, .fullSizeContentView],
                backing: .buffered,
                defer: false
            )
            newPanel.title = "Personal Assistant"
            newPanel.appearance = NSAppearance(named: .darkAqua)
            newPanel.isMovableByWindowBackground = true
            newPanel.isOpaque = false
            newPanel.backgroundColor = .clear
            newPanel.alphaValue = 0
            newPanel.hasShadow = false
            newPanel.animationBehavior = .none
            newPanel.isFloatingPanel = true
            // We manage visibility ourselves. NSPanel otherwise hides on app
            // deactivation, independently of the fade and presentation state.
            newPanel.hidesOnDeactivate = false
            newPanel.becomesKeyOnlyIfNeeded = false
            newPanel.level = .floating
            newPanel.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary]
            newPanel.isReleasedWhenClosed = false
            newPanel.contentView = host
            newPanel.backgroundColor = .clear
            newPanel.center()
            panel = newPanel
            loadSavedAnchorIfNeeded()
            moveObserver = NotificationCenter.default.addObserver(
                forName: NSWindow.didMoveNotification, object: newPanel, queue: .main
            ) { [weak self] _ in
                MainActor.assumeIsolated {
                    guard let self, !self.isProgrammaticFrameChange, self.wantsPresentation else { return }
                    self.captureCurrentAnchor()
                }
            }
            activationObserver = NotificationCenter.default.addObserver(
                forName: NSApplication.didBecomeActiveNotification, object: NSApp, queue: .main
            ) { [weak self, weak store] _ in
                MainActor.assumeIsolated {
                    guard let self, self.wantsPresentation, !self.isHiding else { return }
                    // Activation from another app is asynchronous. Restore key status
                    // after it completes, not only before asking macOS to activate us.
                    self.panel?.makeKeyAndOrderFront(nil)
                    store?.focusRequest = UUID()
                }
            }
            deactivationObserver = NotificationCenter.default.addObserver(
                forName: NSApplication.didResignActiveNotification, object: NSApp, queue: .main
            ) { [weak self] _ in
                // App activation is asynchronous. A previously queued resign event
                // can arrive immediately after Cmd+Space; verify the final state on
                // the next main-loop turn before hiding the panel.
                DispatchQueue.main.async {
                    MainActor.assumeIsolated {
                        guard let self, !NSApp.isActive, self.wantsPresentation, !self.isPresentingAuxiliaryModal else { return }
                        // Clicking or switching to another app hides the visual panel
                        // only. The store remains untouched for a later Cmd+Space.
                        self.hidePreservingState()
                    }
                }
            }
            keyMonitor = NSEvent.addLocalMonitorForEvents(matching: .keyDown) { [weak self, weak store] event in
                guard let self, let store, self.panel?.isKeyWindow == true,
                      event.modifierFlags.intersection([.command, .control, .option, .shift]).isEmpty else { return event }
                let firstTextView = event.window?.firstResponder as? NSTextView
                if firstTextView?.hasMarkedText() == true { return event }
                if store.isWhiteboardToolActive {
                    if event.keyCode == 53 { // Escape
                        store.dismissLauncher(); return nil
                    }
                    if firstTextView?.isFieldEditor == true, event.keyCode == 51 {
                        if store.removeEmptyToolPrefix() { return nil }
                    }
                    return event
                }
                switch event.keyCode {
                case 125: // ↓
                    store.moveSelection(by: 1); return nil
                case 126: // ↑
                    store.moveSelection(by: -1); return nil
                case 36: // Return
                    store.executeSelection(); return nil
                case 53: // Escape
                    store.dismissLauncher(); return nil
                case 51: // Delete / Backspace
                    if store.removeEmptyToolPrefix() { return nil }
                    return event
                default:
                    return event
                }
            }
        }
        guard let panel else { return }
        wantsPresentation = true
        presentationRevision += 1
        let revision = presentationRevision
        let wasVisible = panel.isVisible
        isHiding = false
        isPreparingPresentation = false
        updateLayout(for: store.query, hasResults: store.hasResultPanel,
                     isClipboardActive: store.isClipboardToolActive,
                     isScriptsActive: store.isScriptsToolActive,
                     isWhiteboardActive: store.isWhiteboardToolActive, animate: false)
        position(panel, on: activeScreen())
        // The hosting view lays itself out as part of the next display pass.
        // Do not force a subtree layout here: SwiftUI may already be laying it out.
        if !wasVisible { panel.alphaValue = 0 }
        NSApp.activate(ignoringOtherApps: true)
        panel.makeKeyAndOrderFront(nil)
        panel.backgroundColor = .clear
        store.focusRequest = UUID()
        // @Published invalidates SwiftUI asynchronously. Let the new query remove
        // stale result layers before revealing the first visible frame.
        DispatchQueue.main.async { [weak self] in
            guard let self, self.presentationRevision == revision, self.wantsPresentation else { return }
            self.updateLayout(for: store.query, hasResults: store.hasResultPanel,
                              isClipboardActive: store.isClipboardToolActive,
                              isScriptsActive: store.isScriptsToolActive,
                              isWhiteboardActive: store.isWhiteboardToolActive, animate: false)
            panel.contentView?.displayIfNeeded()
            // The first presentation can happen before SwiftUI has installed
            // the TextField as a responder. Request focus after that pass.
            store.focusRequest = UUID()
            if store.isWhiteboardToolActive {
                self.focusWhiteboardEditor(in: panel)
            } else {
                self.focusSearchField(in: panel)
            }
            DispatchQueue.main.async { [weak self, weak panel] in
                guard let self, let panel else { return }
                if store.isWhiteboardToolActive {
                    self.focusWhiteboardEditor(in: panel)
                } else {
                    self.focusSearchField(in: panel)
                }
            }
            NSAnimationContext.runAnimationGroup { context in
                context.duration = NSWorkspace.shared.accessibilityDisplayShouldReduceMotion ? 0 : 0.14
                context.timingFunction = CAMediaTimingFunction(controlPoints: 0.16, 1, 0.3, 1)
                panel.animator().alphaValue = 1
            }
        }
    }

    func hide(animated: Bool = true) {
        captureCurrentAnchor()
        wantsPresentation = false
        if !animated {
            presentationRevision += 1
            panel?.orderOut(nil)
            panel?.alphaValue = 1
            isHiding = false
            return
        }
        guard let panel, panel.isVisible, !isHiding else { return }
        isHiding = true
        presentationRevision += 1
        let revision = presentationRevision
        NSAnimationContext.runAnimationGroup { context in
            context.duration = NSWorkspace.shared.accessibilityDisplayShouldReduceMotion ? 0 : 0.09
            context.timingFunction = CAMediaTimingFunction(name: .easeIn)
            panel.animator().alphaValue = 0
        } completionHandler: { [weak self] in
            MainActor.assumeIsolated {
                guard let self, self.presentationRevision == revision else { return }
                panel.orderOut(nil)
                panel.alphaValue = 1
                self.isHiding = false
            }
        }
    }

    func hidePreservingState() {
        // Returning focus for a paste also sends didResignActive. A redundant
        // hide must not invalidate the revision captured by the pending paste.
        guard wantsPresentation || isHiding || panel?.isVisible == true else { return }
        captureCurrentAnchor()
        presentationRevision += 1
        wantsPresentation = false
        isHiding = false
        panel?.orderOut(nil)
        panel?.alphaValue = 1
    }

    func performWithAuxiliaryModal(store: AssistantStore, _ action: () -> Void) {
        let wasPresented = isPresented
        isPresentingAuxiliaryModal = true
        action()
        isPresentingAuxiliaryModal = false
        if wasPresented, let panel {
            NSApp.activate(ignoringOtherApps: true)
            panel.makeKeyAndOrderFront(nil)
            store.focusRequest = UUID()
            focusSearchField(in: panel)
        }
    }

    func updateLayout(
        for query: String,
        hasResults: Bool,
        isClipboardActive: Bool = false,
        isScriptsActive: Bool = false,
        isWhiteboardActive: Bool = false,
        animate: Bool = true
    ) {
        guard let panel, !isPreparingPresentation else { return }
        let expanded = !query.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty && hasResults
        // Clipboard rows carry multi-line previews, Scripts displays live logs,
        // and Whiteboard needs a spacious canvas + optional history drawer.
        let targetWidth: CGFloat = isWhiteboardActive ? 780 : 656
        let targetHeight: CGFloat
        if isWhiteboardActive {
            targetHeight = 590
        } else if isScriptsActive {
            targetHeight = 580
        } else if isClipboardActive {
            targetHeight = 560
        } else {
            targetHeight = expanded ? 360 : 80
        }
        let targetSize = NSSize(width: targetWidth, height: targetHeight)
        guard panel.frame.size != targetSize else { return }
        let top = savedTopCenterAnchor?.y ?? panel.frame.maxY
        let centerX = savedTopCenterAnchor?.x ?? panel.frame.midX
        var targetFrame = NSRect(x: centerX - targetSize.width / 2, y: top - targetSize.height, width: targetSize.width, height: targetSize.height)
        if let screen = screenContaining(point: NSPoint(x: centerX, y: top)) ?? activeScreen() {
            targetFrame = clamped(frame: targetFrame, within: screen.visibleFrame)
        }
        isProgrammaticFrameChange = true
        if animate && panel.isVisible && !isHiding && !NSWorkspace.shared.accessibilityDisplayShouldReduceMotion {
            NSAnimationContext.runAnimationGroup({ context in
                context.duration = 0.18
                context.timingFunction = CAMediaTimingFunction(name: .easeOut)
                panel.animator().setFrame(targetFrame, display: true)
            }, completionHandler: { [weak self] in
                Task { @MainActor in
                    self?.isProgrammaticFrameChange = false
                }
            })
        } else {
            panel.setFrame(targetFrame, display: true)
            isProgrammaticFrameChange = false
        }
    }

    /// A global shortcut has no originating window of its own. The pointer is
    /// consequently the best representation of the display the user is
    /// currently working on, rather than `NSScreen.main`, which can remain the
    /// primary display while another display is in use.
    private func activeScreen() -> NSScreen? {
        let pointer = NSEvent.mouseLocation
        return NSScreen.screens.first(where: { $0.frame.contains(pointer) }) ?? NSScreen.main
    }

    private func screenContaining(point: NSPoint) -> NSScreen? {
        NSScreen.screens.first(where: { $0.visibleFrame.insetBy(dx: -40, dy: -40).contains(point) })
    }

    private func loadSavedAnchorIfNeeded() {
        guard savedTopCenterAnchor == nil else { return }
        let defaults = UserDefaults.standard
        if defaults.object(forKey: savedAnchorXKey) != nil,
           defaults.object(forKey: savedAnchorYKey) != nil {
            savedTopCenterAnchor = NSPoint(
                x: defaults.double(forKey: savedAnchorXKey),
                y: defaults.double(forKey: savedAnchorYKey)
            )
        }
    }

    private func captureCurrentAnchor() {
        guard let panel, panel.isVisible else { return }
        let anchor = NSPoint(x: panel.frame.midX, y: panel.frame.maxY)
        savedTopCenterAnchor = anchor
        UserDefaults.standard.set(Double(anchor.x), forKey: savedAnchorXKey)
        UserDefaults.standard.set(Double(anchor.y), forKey: savedAnchorYKey)
    }

    private func clamped(frame: NSRect, within visible: NSRect) -> NSRect {
        let margin: CGFloat = 8
        let minX = visible.minX + margin
        let maxX = max(minX, visible.maxX - frame.width - margin)
        let minY = visible.minY + margin
        let maxY = max(minY, visible.maxY - frame.height - margin)
        return NSRect(
            x: min(max(frame.origin.x, minX), maxX),
            y: min(max(frame.origin.y, minY), maxY),
            width: frame.width,
            height: frame.height
        )
    }

    private func position(_ panel: NSPanel, on screen: NSScreen?) {
        loadSavedAnchorIfNeeded()
        isProgrammaticFrameChange = true
        defer { isProgrammaticFrameChange = false }

        if let anchor = savedTopCenterAnchor,
           let targetScreen = screenContaining(point: anchor) {
            let raw = NSRect(
                x: anchor.x - panel.frame.width / 2,
                y: anchor.y - panel.frame.height,
                width: panel.frame.width,
                height: panel.frame.height
            )
            let finalFrame = clamped(frame: raw, within: targetScreen.visibleFrame)
            panel.setFrameOrigin(finalFrame.origin)
            return
        }

        guard let screen else { return }
        let visibleFrame = screen.visibleFrame
        let origin = NSPoint(
            x: visibleFrame.midX - panel.frame.width / 2,
            y: visibleFrame.midY - panel.frame.height / 2
        )
        panel.setFrameOrigin(origin)
    }

    private func focusSearchField(in panel: NSPanel) {
        guard panel.isKeyWindow, let contentView = panel.contentView else { return }
        _ = focusEditableTextField(in: contentView)
    }

    private func focusWhiteboardEditor(in panel: NSPanel) {
        guard panel.isKeyWindow, let contentView = panel.contentView else { return }
        _ = focusMultiLineTextView(in: contentView)
    }

    private func focusMultiLineTextView(in view: NSView) -> Bool {
        if let textView = view as? NSTextView, !textView.isFieldEditor, textView.isEditable {
            return textView.window?.makeFirstResponder(textView) == true
        }
        for subview in view.subviews {
            if focusMultiLineTextView(in: subview) { return true }
        }
        return false
    }

    private func focusEditableTextField(in view: NSView) -> Bool {
        if let textField = view as? NSTextField, textField.isEditable, textField.isEnabled {
            return textField.window?.makeFirstResponder(textField) == true
        }
        for subview in view.subviews {
            if focusEditableTextField(in: subview) { return true }
        }
        return false
    }
}
