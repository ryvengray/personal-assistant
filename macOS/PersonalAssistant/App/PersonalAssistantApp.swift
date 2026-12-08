import SwiftUI

@main
struct PersonalAssistantApp: App {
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
            SettingsLink {
                Text("设置…")
            }
            Divider()
            Button("退出") { NSApplication.shared.terminate(nil) }
        }
        .menuBarExtraStyle(.menu)

        Settings {
            SettingsView()
                .environmentObject(assistant)
                .environmentObject(updater)
                .preferredColorScheme(.dark)
        }
    }
}

final class AppDelegate: NSObject, NSApplicationDelegate {
    func applicationDidFinishLaunching(_ notification: Notification) {
        NSApp.setActivationPolicy(.accessory)
        NSApp.appearance = NSAppearance(named: .darkAqua)
    }
}
