import WebKit

extension WebEngine {
    /// Runs a bookmarklet's script in the live page of a tab, in the page's own content world, as if
    /// it had been typed in the address bar. Returns false, running nothing, when the tab has no
    /// page loaded: a blank new tab, or one that was never shown.
    @discardableResult
    func runBookmarklet(_ script: String, onPageOf tabID: UUID) -> Bool {
        guard let view = loadedView(tabID), view.url != nil else { return false }
        // The page's content world is the default one. The result is dropped: a script that
        // returns something WebKit can't hand back (a node, a promise) isn't an error here.
        view.evaluateJavaScript(script) { _, _ in }
        return true
    }
}
