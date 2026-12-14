import Foundation

/// Where a search from the command bar goes. Local to the device, like the rest of Settings.
enum SearchEngine: String, Codable, CaseIterable, Identifiable {
    case duckDuckGo, google, bing, kagi, ecosia, perplexity
    /// Your own address, with `%s` where the query goes.
    case custom

    var id: String { rawValue }

    /// An engine this build doesn't know reads as DuckDuckGo, so settings saved by a newer build still load.
    init(from decoder: Decoder) throws { self = try .decode(from: decoder, fallback: .duckDuckGo) }

    var label: String {
        switch self {
        case .duckDuckGo: "DuckDuckGo"
        case .google: "Google"
        case .bing: "Bing"
        case .kagi: "Kagi"
        case .ecosia: "Ecosia"
        case .perplexity: "Perplexity"
        case .custom: "Custom"
        }
    }

    /// The host results live on, without `www.`. Nil for Custom, whose host is in the template.
    var host: String? {
        switch self {
        case .duckDuckGo: "duckduckgo.com"
        case .google: "google.com"
        case .bing: "bing.com"
        case .kagi: "kagi.com"
        case .ecosia: "ecosia.org"
        case .perplexity: "perplexity.ai"
        case .custom: nil
        }
    }

    /// The address a search for `%s` goes to. Nil for Custom.
    private var template: String? {
        switch self {
        case .duckDuckGo: "https://duckduckgo.com/?q=%s"
        case .google: "https://www.google.com/search?q=%s"
        case .bing: "https://www.bing.com/search?q=%s"
        case .kagi: "https://kagi.com/search?q=%s"
        case .ecosia: "https://www.ecosia.org/search?q=%s"
        case .perplexity: "https://www.perplexity.ai/search?q=%s"
        case .custom: nil
        }
    }

    /// The built-in engine whose results live on this host: "www.google.com" and "google.com" are Google.
    /// Nil for any other host. The Arc import uses it to carry over the engine you searched with there.
    static func matching(host: String) -> SearchEngine? {
        let bare = Self.bare(host)
        return allCases.first { $0.host == bare }
    }

    /// The engine a search will really use: Custom with a template that won't work falls back to DuckDuckGo.
    func resolved(customTemplate: String) -> SearchEngine {
        self == .custom && Self.customURL(for: "x", template: customTemplate) == nil ? .duckDuckGo : self
    }

    /// The address that searches for `query`, or nil if one can't be built.
    func searchURL(for query: String, customTemplate: String = "") -> URL? {
        let engine = resolved(customTemplate: customTemplate)
        if engine == .custom { return Self.customURL(for: query, template: customTemplate) }
        return engine.template.flatMap { Self.url(for: query, template: $0) }
    }

    /// The host this engine's results live on. Custom reads it from the template. Never completes in the
    /// command bar and never counts as Frequent, so every search doesn't make it your top site.
    func resultsHost(customTemplate: String) -> String? {
        let engine = resolved(customTemplate: customTemplate)
        if engine != .custom { return engine.host }
        return Self.customURL(for: "x", template: customTemplate)?.host().map(Self.bare)
    }

    /// True when `template` is an http or https address with `%s` in it that parses with a host.
    static func isValidTemplate(_ template: String) -> Bool {
        customURL(for: "x", template: template) != nil
    }

    private static func customURL(for query: String, template: String) -> URL? {
        let template = template.trimmingCharacters(in: .whitespacesAndNewlines)
        guard template.contains("%s"),
              let url = Self.url(for: query, template: template),
              let scheme = url.scheme?.lowercased(), scheme == "http" || scheme == "https",
              let host = url.host(), !host.isEmpty
        else { return nil }
        return url
    }

    private static func url(for query: String, template: String) -> URL? {
        URL(string: template.replacingOccurrences(of: "%s", with: encode(query)))
    }

    /// Percent-encodes everything but unreserved characters, so "c++ & rust" stays one query:
    /// a space is %20, a plus %2B, an ampersand %26.
    private static func encode(_ query: String) -> String {
        query.addingPercentEncoding(withAllowedCharacters: unreserved) ?? ""
    }

    private static let unreserved = CharacterSet(
        charactersIn: "ABCDEFGHIJKLMNOPQRSTUVWXYZabcdefghijklmnopqrstuvwxyz0123456789-._~"
    )

    private static func bare(_ host: String) -> String {
        let host = host.lowercased()
        return host.hasPrefix("www.") ? String(host.dropFirst(4)) : host
    }
}

extension BrowserSettings {
    /// Typed text as a destination: a link when it reads like one, a search with the chosen engine otherwise.
    func destination(for text: String) -> URL? {
        NavigationInput.destination(for: text, engine: searchEngine, customTemplate: customSearchTemplate)
    }

    /// The host of the chosen engine's results, without `www.`.
    var searchHost: String? {
        searchEngine.resultsHost(customTemplate: customSearchTemplate)
    }
}
