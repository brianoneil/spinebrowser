import Foundation

/// Bookmarklets: kept `javascript:` tabs that run on the page in front instead of opening.
extension BrowserStore {
    func isBookmarklet(_ tabID: UUID) -> Bool { tab(id: tabID)?.isBookmarklet ?? false }

    /// Runs a bookmarklet on the page in the focused window. The panes, the Spine and the Sidebar
    /// overlay stay as they are; a folder's card it was picked from goes back, as after any pick.
    /// With no page on screen nothing runs.
    func runBookmarklet(_ tab: BrowserTab) {
        closeFolderCard()
        library.windowBecameActive(id)
        guard let url = tab.url, let script = Bookmarklet.script(from: url),
              let pageID = focusedPane.tabID, engine.runBookmarklet(script, onPageOf: pageID) else { return }
        bookmarkletRuns[tab.id, default: 0] += 1
    }

    /// Keeps a typed or pasted `javascript:` address as a bookmarklet in the current Space's Pinned.
    /// Never runs it: the only way to run one is to keep it first, then tap it.
    @discardableResult
    func keepBookmarklet(_ text: String) -> UUID? {
        let typed = text.trimmingCharacters(in: .whitespacesAndNewlines)
        // Read as a browser reads one: percent-escapes in it are decoded when it runs.
        guard Bookmarklet.isScriptText(typed),
              let url = URL(string: typed) ?? Bookmarklet.url(forScript: String(typed.dropFirst(Bookmarklet.scheme.count + 1)))
        else { return nil }
        return library.keep(url, as: .pinned, spaceID: focusedPane.spaceID)
    }
}
