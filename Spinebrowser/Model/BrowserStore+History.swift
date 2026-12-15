import Foundation

/// The History view's way in, and what its rows do.
extension BrowserStore {
    /// Opens the History view. The Archive steps aside: one sheet at a time.
    func showHistory() {
        isArchiveOpen = false
        isHistoryOpen = true
    }

    /// The tab already on this page in the Space in front, or an Essential on it.
    func openTab(showing url: URL) -> BrowserTab? {
        let spaceID = focusedPane.spaceID
        let page = History.key(for: url) ?? url
        return tabs.first { tab in
            guard !tab.isBookmarklet, tab.tier == .essential || tab.spaceID == spaceID,
                  let current = currentURL(for: tab) else { return false }
            return (History.key(for: current) ?? current) == page
        }
    }

    /// A page picked from history opens as a new Today tab in the Space in front. One that's
    /// already open there comes forward instead of opening twice.
    func openFromHistory(_ url: URL) {
        isHistoryOpen = false
        if let tab = openTab(showing: url) {
            select(tab.id)
        } else {
            newTab(url: url)
        }
    }

    /// Opens a page from history beside the one on screen: in the other window of the Pair,
    /// or as the second half of a new one.
    func openFromHistoryInPair(_ url: URL) {
        isHistoryOpen = false
        if isPair {
            newTab(url: url, inPane: 1 - focusedPaneIndex)
        } else {
            let tab = library.insertTab(url: url, spaceID: focusedPane.spaceID)
            openPair(with: tab.id)
        }
    }

    // MARK: Removing

    /// Removes one page's visits on one day: the row the History view shows.
    func removeFromHistory(_ entry: HistoryEntry) {
        library.editHistory { $0.remove(day: entry.day, page: entry.visit.id) }
    }

    /// Removes a day of history, in one Space or (nil) every Space.
    func removeFromHistory(day: Date, in spaceID: UUID?) {
        library.editHistory { $0.remove(day: day, in: spaceID) }
    }

    /// Clears history only: cookies, caches and the Archive stay.
    func clearHistory(_ range: HistoryClearRange, in spaceID: UUID?) {
        library.editHistory { $0.clear(range, in: spaceID) }
    }
}
