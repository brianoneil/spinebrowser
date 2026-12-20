import SwiftUI
#if os(macOS)
import AppKit
#else
import UIKit
#endif

/// What the address says for a moment after a link is copied, and which window of a Pair says it.
struct CopyNotice: Equatable {
    let id = UUID()
    var text: String
    var paneIndex: Int
}

/// The command bar's tab actions. Each names its tab or Space, so the row runs on what it showed.
enum TabAction {
    case copyLink(UUID, markdown: Bool)
    case duplicate(UUID)
    case backToSaved(UUID)
    case sendPinnedBack(spaceID: UUID)
}

extension Clipboard {
    static func copy(text: String) {
        #if os(macOS)
        let board = NSPasteboard.general
        board.clearContents()
        board.setString(text, forType: .string)
        #else
        UIPasteboard.general.string = text
        #endif
    }
}

// MARK: - Copy Link

extension BrowserStore {
    /// Whether the tab has an address to copy or open again. A bookmarklet is a script, not a place.
    func hasLink(_ tab: BrowserTab?) -> Bool {
        guard let tab, !tab.isBookmarklet else { return false }
        return currentURL(for: tab) != nil
    }

    /// Copies the address the tab is on, under the title the Spine shows for it.
    func copyLink(of tab: BrowserTab, asMarkdown: Bool = false) {
        guard hasLink(tab), let url = currentURL(for: tab) else { return }
        copyLink(url, title: tab.displayTitle, asMarkdown: asMarkdown, from: tab.id)
    }

    /// Every Copy Link ends here: the tab's menu, the address's, a Glance's, the menu bar and the
    /// command bar. The address goes to the clipboard without its tracking parameters, and the
    /// address on screen says so for a moment.
    func copyLink(_ url: URL, title: String = "", asMarkdown: Bool = false, from tabID: UUID? = nil) {
        let link = LinkCopy.clean(url)
        if asMarkdown {
            Clipboard.copy(text: LinkCopy.markdown(title: title, url: link))
        } else {
            Clipboard.copy(link)
        }
        #if DEBUG
        TabActionsDebug.lastCopied = asMarkdown ? LinkCopy.markdown(title: title, url: link) : link.absoluteString
        #endif
        let notice = CopyNotice(
            text: asMarkdown ? "Copied as Markdown" : "Link copied",
            paneIndex: tabID.flatMap(paneIndex(showing:)) ?? focusedPaneIndex
        )
        copyNotice = notice
        // A pill that has stepped aside comes back to say it.
        showAddress()
        AccessibilityNotification.Announcement(notice.text).post()
        Task { [weak self] in
            try? await Task.sleep(for: .seconds(1.4))
            if self?.copyNotice?.id == notice.id { self?.copyNotice = nil }
        }
    }
}

// MARK: - Duplicate

extension BrowserStore {
    /// Opens the address a tab is on as a new Today tab and shows it. A Today tab's copy sits right
    /// below it; a Pinned tab's or an Essential's lands at the top of Today, in the tab's Space or,
    /// for an Essential, the Space on screen.
    @discardableResult
    func duplicate(_ tabID: UUID) -> BrowserTab? {
        guard let tab = tab(id: tabID), hasLink(tab), let url = currentURL(for: tab) else { return nil }
        let copy = library.insertTab(url: url, title: tab.title, spaceID: tab.spaceID ?? focusedPane.spaceID)
        library.setTileHex(tab.tileHex, for: copy.id)
        if tab.tier == .today { library.placeToday(copy.id, below: tab.id) }
        select(copy.id)
        return copy
    }
}

// MARK: - Archiving Today tabs

extension BrowserStore {
    /// Whether ⇧⌘K has anything to shelve: a Today tab in this Space that no window shows.
    var canArchiveToday: Bool {
        // A private window shelves nothing: its tabs have no Archive to go to.
        guard !isPrivate else { return false }
        let shown = library.shownTabIDs
        return today(in: focusedPane.spaceID).contains { !shown.contains($0.id) }
    }

    /// The Today tabs of this tab's Space that "Archive other Today tabs" would shelve: all but the
    /// tab and its Pair partner. Pinned and Essentials are never among them.
    func otherTodayTabs(than tab: BrowserTab) -> [UUID] {
        guard tab.tier == .today, let spaceID = tab.spaceID else { return [] }
        let kept = pair(containing: tab.id)?.tabIDs ?? [tab.id]
        return archivable(today(in: spaceID).map(\.id).filter { !kept.contains($0) })
    }

    /// The Today tabs listed below this one in the Spine. A Pair below counts for its Today tabs.
    func todayTabs(below tab: BrowserTab) -> [UUID] {
        guard tab.tier == .today, let spaceID = tab.spaceID else { return [] }
        let entries = spineEntries(in: spaceID).today
        let line = pair(containing: tab.id)?.id ?? tab.id
        guard let at = entries.firstIndex(where: { $0.id == line }) else { return [] }
        let below = entries[(at + 1)...].flatMap { entry -> [UUID] in
            switch entry {
            case .tab(let tab): [tab.id]
            case .pair(let pair): pair.tabIDs.filter { self.tab(id: $0)?.tier == .today }
            case .folder: []
            }
        }
        return archivable(below)
    }

    /// A tab on screen in another window stays, as it does for the countdown.
    private func archivable(_ tabIDs: [UUID]) -> [UUID] {
        let elsewhere = library.shownTabIDs.subtracting(shownTabIDs)
        return tabIDs.filter { !elsewhere.contains($0) }
    }

    /// Shelves Today tabs from a tab's menu. If the page on screen is one of those going, the tab
    /// the menu belongs to takes the window first.
    func archiveToday(_ tabIDs: [UUID], keeping tabID: UUID) {
        guard !tabIDs.isEmpty else { return }
        if shownTabIDs.contains(where: tabIDs.contains) { select(tabID) }
        library.archiveToday(Set(tabIDs))
    }
}

// MARK: - Back to the saved address

extension BrowserStore {
    /// Whether a Pinned tab or an Essential has browsed away from the address it was kept at.
    /// Resting where that address redirects to doesn't count, and neither does a move within the
    /// page (its #fragment).
    func hasLeftSavedAddress(_ tab: BrowserTab) -> Bool {
        guard tab.tier != .today, !tab.isBookmarklet, let saved = tab.url,
              let current = runtime[tab.id]?.currentURL else { return false }
        if Self.samePlace(current, saved) { return false }
        if let landing = engine.homeLandings[tab.id], landing.home == saved, Self.samePlace(current, landing.landed) {
            return false
        }
        return true
    }

    /// The same page, give or take a #fragment and the slash an empty path gains once it loads.
    private static func samePlace(_ a: URL, _ b: URL) -> Bool {
        func key(_ url: URL) -> String {
            var parts = URLComponents(url: url, resolvingAgainstBaseURL: false)
            parts?.fragment = nil
            if parts?.path.isEmpty == true { parts?.path = "/" }
            return parts?.string ?? url.absoluteString
        }
        return key(a) == key(b)
    }

    /// Sends a Pinned tab or an Essential back to the address it was kept at.
    func returnToSavedAddress(_ tabID: UUID) {
        guard let tab = tab(id: tabID), hasLeftSavedAddress(tab), let saved = tab.url else { return }
        engine.load(saved, in: tabID)
        // An unloaded tab has no page to send anywhere: it opens on its saved address next time.
        if engine.loadedView(tabID) == nil { library.runtime[tabID] = nil }
    }

    /// The Pinned tabs of a Space that have left their saved address, folders included.
    func strayedPinned(in spaceID: UUID) -> [BrowserTab] {
        pinned(in: spaceID).filter(hasLeftSavedAddress)
    }

    func sendPinnedBack(in spaceID: UUID) {
        strayedPinned(in: spaceID).forEach { returnToSavedAddress($0.id) }
    }
}

// MARK: - Command bar

@MainActor
enum TabActions {
    /// The tab actions that apply right now, for the command bar.
    static func commands(in store: BrowserStore) -> [CommandResult] {
        var commands: [CommandResult] = []
        if let tab = store.focusedTab, store.hasLink(tab), let url = store.currentURL(for: tab) {
            let link = LinkCopy.clean(url)
            commands.append(CommandResult(
                id: "copy-link", kind: .tabAction(.copyLink(tab.id, markdown: false)), title: "Copy link",
                subtitle: shortAddress(link), symbol: "link", keywords: "address url"
            ))
            commands.append(CommandResult(
                id: "copy-link-markdown", kind: .tabAction(.copyLink(tab.id, markdown: true)), title: "Copy link as Markdown",
                subtitle: LinkCopy.markdown(title: tab.displayTitle, url: link), symbol: "link.badge.plus", keywords: "md"
            ))
            commands.append(CommandResult(
                id: "duplicate-tab", kind: .tabAction(.duplicate(tab.id)), title: "Duplicate tab",
                subtitle: tab.tier == .today ? nil : "As a Today tab", symbol: "plus.square.on.square", keywords: "clone"
            ))
            if store.hasLeftSavedAddress(tab), let saved = tab.url {
                commands.append(CommandResult(
                    id: "back-to-saved", kind: .tabAction(.backToSaved(tab.id)), title: "Back to the saved address",
                    subtitle: shortAddress(saved), symbol: "arrow.uturn.backward.circle", keywords: "reset home pinned"
                ))
            }
        }
        let space = store.activeSpace
        if !store.strayedPinned(in: space.id).isEmpty {
            commands.append(CommandResult(
                id: "send-pinned-back", kind: .tabAction(.sendPinnedBack(spaceID: space.id)), title: "Send Pinned tabs back",
                subtitle: "To their saved addresses, in \(space.name)", symbol: "arrow.uturn.backward.circle",
                keywords: "reset home"
            ))
        }
        return commands
    }

    static func run(_ action: TabAction, in store: BrowserStore) {
        switch action {
        case .copyLink(let tabID, let markdown):
            if let tab = store.tab(id: tabID) { store.copyLink(of: tab, asMarkdown: markdown) }
        case .duplicate(let tabID): store.duplicate(tabID)
        case .backToSaved(let tabID): store.returnToSavedAddress(tabID)
        case .sendPinnedBack(let spaceID): store.sendPinnedBack(in: spaceID)
        }
    }

    /// An address as a row's second line: no scheme, no `www.`.
    private static func shortAddress(_ url: URL) -> String {
        var text = url.absoluteString
        for lead in ["https://", "http://", "www."] where text.hasPrefix(lead) { text.removeFirst(lead.count) }
        return text
    }
}
