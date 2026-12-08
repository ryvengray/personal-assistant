import AppKit

enum WebSearchEngine: String, CaseIterable, Identifiable, Codable {
    case google
    case baidu
    case bing
    case duckduckgo
    case github

    var id: Self { self }

    var displayName: String {
        switch self {
        case .google: return "Google"
        case .baidu: return "百度"
        case .bing: return "必应"
        case .duckduckgo: return "DuckDuckGo"
        case .github: return "GitHub"
        }
    }

    var searchLabel: String {
        switch self {
        case .google: return "Google 搜索"
        case .baidu: return "百度搜索"
        case .bing: return "必应搜索"
        case .duckduckgo: return "DuckDuckGo 搜索"
        case .github: return "GitHub 搜索"
        }
    }

    func searchURL(for query: String) -> URL? {
        let baseURL: String
        let queryParam: String
        switch self {
        case .google:
            baseURL = "https://www.google.com/search"
            queryParam = "q"
        case .baidu:
            baseURL = "https://www.baidu.com/s"
            queryParam = "wd"
        case .bing:
            baseURL = "https://www.bing.com/search"
            queryParam = "q"
        case .duckduckgo:
            baseURL = "https://duckduckgo.com/"
            queryParam = "q"
        case .github:
            baseURL = "https://github.com/search"
            queryParam = "q"
        }
        var components = URLComponents(string: baseURL)
        components?.queryItems = [URLQueryItem(name: queryParam, value: query)]
        return components?.url
    }
}

enum AssistantItem: Identifiable {
    case tool(AssistantTool)
    case application(InstalledApp)
    case calculation(String)
    case webSearch(query: String, engine: WebSearchEngine)

    var id: String {
        switch self {
        case .tool(let tool): return "tool-\(tool.id)"
        case .application(let app): return "app-\(app.url.path)"
        case .calculation(let value): return "calc-\(value)"
        case .webSearch(let query, let engine): return "web-search-\(engine.rawValue)-\(query)"
        }
    }

    var title: String {
        switch self {
        case .tool(let tool): return tool.title
        case .application(let app): return app.name
        case .calculation(let value): return value
        case .webSearch(let query, let engine): return "\(engine.searchLabel)“\(query)”"
        }
    }

    var subtitle: String {
        switch self {
        case .tool(let tool): return tool.hint
        case .application(let app): return app.url.path
        case .calculation: return "计算结果"
        case .webSearch(_, let engine): return "在默认浏览器中使用 \(engine.displayName) 搜索"
        }
    }

    var icon: NSImage? {
        switch self {
        case .tool(let tool): return NSImage(systemSymbolName: tool.symbol, accessibilityDescription: tool.title)
        case .application(let app): return app.icon
        case .calculation: return NSImage(systemSymbolName: "function", accessibilityDescription: "计算")
        case .webSearch(_, let engine): return NSImage(systemSymbolName: "globe", accessibilityDescription: engine.searchLabel)
        }
    }
}

struct AssistantTool: Identifiable, Codable, Hashable {
    enum Kind: String, Codable, CaseIterable { case translate, json, clipboard, scripts, whiteboard, screenshot }
    let id: String
    var title: String
    var command: String
    var hint: String
    var symbol: String
    var kind: Kind

    static let defaults: [AssistantTool] = [
        .init(id: "translate", title: "翻译", command: "translate", hint: "translate + 空格 + 文本", symbol: "character.bubble", kind: .translate),
        .init(id: "json", title: "JSON 查看与编辑", command: "json", hint: "json + 空格 + JSON", symbol: "curlybraces", kind: .json),
        .init(id: "clipboard", title: "剪贴板历史", command: "clipboard", hint: "clipboard + 空格", symbol: "clipboard", kind: .clipboard),
        .init(id: "scripts", title: "脚本", command: "scripts", hint: "scripts + 空格 + 脚本文件名", symbol: "terminal", kind: .scripts),
        .init(id: "whiteboard", title: "白板", command: "board", hint: "board + 空格 · 临时便签与涂鸦白板", symbol: "square.and.pencil", kind: .whiteboard),
        .init(id: "screenshot", title: "截屏", command: "shot", hint: "shot · 区域/窗口截屏、标注与桌面悬浮", symbol: "camera.viewfinder", kind: .screenshot)
    ]
}

struct InstalledApp: Identifiable {
    let url: URL
    let name: String
    let icon: NSImage
    let searchTerms: [String]
    var id: URL { url }

    func matchScore(_ query: String) -> Int? {
        let key = Self.normalize(query)
        guard !key.isEmpty else { return nil }
        return searchTerms.compactMap { term -> Int? in
            if term == key { return 0 }
            if term.hasPrefix(key) { return 1 }
            if term.contains(key) { return 2 }
            return nil
        }.min()
    }

    static func normalize(_ value: String) -> String {
        value.folding(options: [.diacriticInsensitive, .caseInsensitive, .widthInsensitive], locale: Locale(identifier: "zh_CN"))
            .filter { !$0.isWhitespace }
    }

    static func terms(for names: [String]) -> [String] {
        Array(Set(names.flatMap { name -> [String] in
            let latin = name.applyingTransform(.toLatin, reverse: false) ?? name
            let initials = latin.split(whereSeparator: { $0.isWhitespace }).compactMap(\.first).map(String.init).joined()
            return [normalize(name), normalize(latin), normalize(initials)]
        })).filter { !$0.isEmpty }
    }
}
