import Foundation

/// Whether opening a page should switch to a tab that already shows it. Pure, so
/// Tools/TabReuseCheck can run it from the shell.
enum TabReuse {
    /// The page a URL stands for when comparing tabs: scheme and host kept, query kept, fragment
    /// dropped. Only web pages take part; `javascript:` and about:blank never match.
    static func pageKey(_ url: URL) -> URL? {
        guard let scheme = url.scheme?.lowercased(), scheme == "https" || scheme == "http", url.host() != nil else {
            return nil
        }
        guard var parts = URLComponents(url: url, resolvingAgainstBaseURL: false) else { return url }
        parts.scheme = parts.scheme?.lowercased()
        parts.host = parts.host?.lowercased()
        if parts.path.isEmpty { parts.path = "/" }
        parts.fragment = nil
        return parts.url ?? url
    }

    /// What TabReuse needs to know about a tab.
    struct Candidate {
        var id: UUID
        var url: URL?
        var tier: TabTier
        var spaceID: UUID?
        var lastActiveAt: Date
        var isBookmarklet: Bool
    }

    /// The most recently used tab showing `url` in `spaceID` or as an Essential, leaving out
    /// `excluded`. Nil when the link is not a web page or no tab shows it.
    static func existingTab(
        for url: URL, in spaceID: UUID, besides excluded: UUID?, among candidates: [Candidate]
    ) -> Candidate? {
        guard let page = pageKey(url) else { return nil }
        return candidates
            .filter { tab in
                guard !tab.isBookmarklet, tab.id != excluded,
                      tab.tier == .essential || tab.spaceID == spaceID,
                      let current = tab.url, let key = pageKey(current) else { return false }
                return key == page
            }
            .max { $0.lastActiveAt < $1.lastActiveAt }
    }

    /// Whether a click asks for a fresh copy even when the page is already open: Command-click or
    /// a middle click. Arc keeps Command for this, the same key that opens a link in a new tab.
    static func opensCopy(command: Bool, middleButton: Bool) -> Bool {
        command || middleButton
    }
}
