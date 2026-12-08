import SwiftUI

@main
struct PersonalAssistantApp: App {
    @Environment(\.openSettings) private var openSettings
    @StateObject private var assistant = AssistantStore()
    @StateObject private var updater = AppUpdater()
    @ObservedObject private var pinnedScreenshots = PinnedScreenshotManager.shared
    @NSApplicationDelegateAdaptor(AppDelegate.self) private var appDelegate

    var body: some Scene {
        MenuBarExtra("Personal Assistant", systemImage: "sparkles") {
            Button("打开助手  ⌘Space") { assistant.showLauncher() }
            Button("截屏  ⌥A") { assistant.startScreenshot() }
            if pinnedScreenshots.activeCount > 0 {
                Button("关闭所有悬浮截屏 (\(pinnedScreenshots.activeCount))") {
                    pinnedScreenshots.closeAll()
                }
            }
            Divider()
            Button("检查更新…") { updater.checkForUpdates() }
                .disabled(!updater.canCheckForUpdates)
            Button("设置…") {
                openSettingsWindowToFront()
            }
            Divider()
            Button("退出") { NSApplication.shared.terminate(nil) }
        }
        .menuBarExtraStyle(.menu)
        .onChange(of: assistant.focusRequest, initial: true) { _, _ in
            appDelegate.onReopen = { [weak assistant] in
                assistant?.showLauncher()
            }
        }

        Settings {
            SettingsView()
                .environmentObject(assistant)
                .environmentObject(updater)
                .preferredColorScheme(.dark)
        }
    }

    private func openSettingsWindowToFront() {
        NSApp.activate(ignoringOtherApps: true)
        openSettings()
        DispatchQueue.main.async {
            NSApp.activate(ignoringOtherApps: true)
            for window in NSApp.windows where window.canBecomeMain && !(window is NSPanel) {
                window.makeKeyAndOrderFront(nil)
                window.orderFrontRegardless()
            }
        }
    }
}

final class AppDelegate: NSObject, NSApplicationDelegate {
    var onReopen: (() -> Void)?

    func applicationDidFinishLaunching(_ notification: Notification) {
        NSApp.setActivationPolicy(.accessory)
        NSApp.appearance = NSAppearance(named: .darkAqua)
    }

    func applicationShouldHandleReopen(_ sender: NSApplication, hasVisibleWindows flag: Bool) -> Bool {
        Task { @MainActor in
            self.onReopen?()
        }
        return false
    }
}
