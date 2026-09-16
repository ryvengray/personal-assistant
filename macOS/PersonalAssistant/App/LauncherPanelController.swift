import AppKit
import Carbon.HIToolbox
import SwiftUI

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
    static let shared = LauncherPanelController()
    private var panel: NSPanel?
    private var keyMonitor: Any?
    private var presentationRevision = 0
    private var isHiding = false
    private var wantsPresentation = false
    private var activationObserver: NSObjectProtocol?
    private var deactivationObserver: NSObjectProtocol?
    private var isPreparingPresentation = false
    private var previousApplication: NSRunningApplication?

    var isPresented: Bool {
        panel?.isVisible == true && wantsPresentation && !isHiding
    }

    func prepareForPresentation() {
        // Reset the query without starting a resize against the previous results.
        isPreparingPresentation = true
        // Keep the app that was active before the launcher took focus. Clipboard
        // selection can then return focus to it and complete the paste there.
        if let frontmost = NSWorkspace.shared.frontmostApplication,
           frontmost != NSRunningApplication.current {
            previousApplication = frontmost
        } else {
            previousApplication = nil
        }
    }

    func pasteIntoPreviousApplication() {
        guard let application = activatePreviousApplication() else { return }
        // Activation is asynchronous. Posting after the next run-loop turn gives
        // the target application time to make its editing view first responder.
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.08) {
            guard application.isActive else { return }
            guard let source = CGEventSource(stateID: .combinedSessionState),
                  let keyDown = CGEvent(keyboardEventSource: source, virtualKey: CGKeyCode(kVK_ANSI_V), keyDown: true),
                  let keyUp = CGEvent(keyboardEventSource: source, virtualKey: CGKeyCode(kVK_ANSI_V), keyDown: false) else { return }
            keyDown.flags = .maskCommand
            keyUp.flags = .maskCommand
            keyDown.post(tap: .cghidEventTap)
            keyUp.post(tap: .cghidEventTap)
        }
    }

    func restorePreviousApplication() {
        _ = activatePreviousApplication()
    }

    private func activatePreviousApplication() -> NSRunningApplication? {
        guard let application = previousApplication,
              application != NSRunningApplication.current else { return nil }
        application.activate(options: [.activateIgnoringOtherApps])
        return application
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
                        guard !NSApp.isActive else { return }
                        // Clicking or switching to another app hides the visual panel
                        // only. The store remains untouched for a later Cmd+Space.
                        self?.hidePreservingState()
                    }
                }
            }
            keyMonitor = NSEvent.addLocalMonitorForEvents(matching: .keyDown) { [weak self, weak store] event in
                guard let self, let store, self.panel?.isKeyWindow == true,
                      event.modifierFlags.intersection([.command, .control, .option, .shift]).isEmpty else { return event }
                if (event.window?.firstResponder as? NSTextView)?.hasMarkedText() == true { return event }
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
        updateLayout(for: store.query, hasResults: store.hasResultPanel, animate: false)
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
            self.updateLayout(for: store.query, hasResults: store.hasResultPanel, animate: false)
            panel.contentView?.displayIfNeeded()
            // The first presentation can happen before SwiftUI has installed
            // the TextField as a responder. Request focus after that pass.
            store.focusRequest = UUID()
            self.focusSearchField(in: panel)
            DispatchQueue.main.async { [weak self, weak panel] in
                guard let self, let panel else { return }
                self.focusSearchField(in: panel)
            }
            NSAnimationContext.runAnimationGroup { context in
                context.duration = NSWorkspace.shared.accessibilityDisplayShouldReduceMotion ? 0 : 0.14
                context.timingFunction = CAMediaTimingFunction(controlPoints: 0.16, 1, 0.3, 1)
                panel.animator().alphaValue = 1
            }
        }
    }

    func hide(animated: Bool = true) {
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
        presentationRevision += 1
        wantsPresentation = false
        isHiding = false
        panel?.orderOut(nil)
        panel?.alphaValue = 1
    }

    func updateLayout(for query: String, hasResults: Bool, animate: Bool = true) {
        guard let panel, !isPreparingPresentation else { return }
        let expanded = !query.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty && hasResults
        let targetSize = NSSize(width: 656, height: expanded ? 360 : 80)
        guard panel.frame.size != targetSize else { return }
        let top = panel.frame.maxY
        let targetFrame = NSRect(x: panel.frame.minX, y: top - targetSize.height, width: targetSize.width, height: targetSize.height)
        if animate && panel.isVisible && !isHiding && !NSWorkspace.shared.accessibilityDisplayShouldReduceMotion {
            NSAnimationContext.runAnimationGroup { context in
                context.duration = 0.18
                context.timingFunction = CAMediaTimingFunction(name: .easeOut)
                panel.animator().setFrame(targetFrame, display: true)
            }
        } else {
            panel.setFrame(targetFrame, display: true)
        }
    }

    private func focusSearchField(in panel: NSPanel) {
        guard panel.isKeyWindow, let contentView = panel.contentView else { return }
        _ = focusEditableTextField(in: contentView)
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
