import AppKit

final class AppLauncher {
    func discoverApps() -> [InstalledApp] {
        let roots = [URL(fileURLWithPath: "/Applications"), URL(fileURLWithPath: "/System/Applications"), FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent("Applications")]
        var urls = Set<URL>()
        for root in roots {
            guard let enumerator = FileManager.default.enumerator(at: root, includingPropertiesForKeys: [.isDirectoryKey], options: [.skipsHiddenFiles]) else { continue }
            for case let url as URL in enumerator where url.pathExtension == "app" {
                urls.insert(url.standardizedFileURL)
                enumerator.skipDescendants()
            }
        }
        return urls.compactMap { url in
            let bundle = Bundle(url: url)
            let filename = url.deletingPathExtension().lastPathComponent
            var names = [filename, FileManager.default.displayName(atPath: url.path).replacingOccurrences(of: ".app", with: "")]
            var chineseDisplayName: String?
            for info in [bundle?.infoDictionary, bundle?.localizedInfoDictionary] {
                for key in ["CFBundleDisplayName", "CFBundleName"] {
                    if let value = info?[key] as? String { names.append(value) }
                }
            }
            // Index localized names even when the system's preferred language is English.
            // Read the actual locale file: Bundle's convenience lookup can fall back
            // to English according to the host app's supported languages.
            let locales = ["zh-Hans", "zh_CN", "zh-CN", "zh", "zh-Hant", "zh_TW"] + (bundle?.localizations ?? [])
            for locale in locales {
                let stringsURL = url.appendingPathComponent("Contents/Resources/\(locale).lproj/InfoPlist.strings")
                if let data = try? Data(contentsOf: stringsURL),
                   let info = (try? PropertyListSerialization.propertyList(from: data, format: nil)) as? [String: Any] {
                    for key in ["CFBundleDisplayName", "CFBundleName"] {
                        if let value = info[key] as? String, !value.isEmpty {
                            names.append(value)
                            if locale.hasPrefix("zh"), chineseDisplayName == nil {
                                chineseDisplayName = value
                            }
                        }
                    }
                }
            }
            // Some Apple apps use the newer `.loctable` format, which is not
            // exposed through InfoPlist.strings. Keep their localized Finder
            // names searchable until LaunchServices exposes those tables.
            let aliases: [String: [String]] = [
                "WeChat": ["微信"],
                "Lark": ["飞书"],
                "Feishu": ["飞书"],
                "Passwords": ["密码"]
            ]
            names += aliases[filename] ?? []
            let name = chineseDisplayName ?? aliases[filename]?.first
                ?? (bundle?.object(forInfoDictionaryKey: "CFBundleDisplayName") as? String)
                ?? (bundle?.object(forInfoDictionaryKey: "CFBundleName") as? String) ?? filename
            return InstalledApp(url: url, name: name, icon: NSWorkspace.shared.icon(forFile: url.path), searchTerms: InstalledApp.terms(for: names))
        }.sorted { $0.name.localizedStandardCompare($1.name) == .orderedAscending }
    }
}
