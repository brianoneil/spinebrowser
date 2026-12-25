import Foundation
import Observation
import SpineSync
import SwiftUI
import WebKit

/// What every window shares: spaces, tabs, Pairs, the archive, settings and the live web views.
/// Each window keeps its own place among them in a `BrowserStore`.
///
/// A web page can only be on screen in one place, so a tab shows in one window at a time.
/// When a window takes a tab that another window shows, the other window lets it go.
@MainActor
@Observable
final class Library {
    private(set) var spaces: [Space] = []
    private(set) var tabs: [BrowserTab] = []
    private(set) var archive: [ArchivedTab] = []
    /// Two tabs that travel as one. Shared, so a Pair kept in one window waits in every Spine.
    private(set) var pairs: [TabPair] = []
    /// Folders in Pinned, every Space's together. Shared, like the tabs they hold.
    private(set) var folders: [TabFolder] = []
    /// Rules that send links from other apps to a Space. Kept on this device; sync doesn't carry them.
    private(set) var linkRules: [LinkRule] = []
    /// Profiles beyond Main, each a set of cookies and site data a Space can use. Kept on this device.
    private(set) var profiles: [Profile] = []
    /// Nil turns auto-archive off.
    private(set) var archiveAfterHours: Double? = 12
    private(set) var settings = BrowserSettings()
    var runtime: [UUID: TabRuntime] = [:]
    /// Bumps when every web view is thrown away, or a shown tab's is rebuilt under another profile,
    /// so the hosts on screen build fresh ones.
    private(set) var webGeneration = 0
    /// What a finger is carrying right now. Shared, so a tab carried across to another window
    /// still lights that window's drop zones.
    private(set) var drag: DragCargo?
    /// The tabs each open window shows, by window.
    private(set) var shownByWindow: [UUID: [UUID]] = [:]
    /// Tabs closed this session, most recent last, so ⇧⌘T can bring them back.
    private(set) var recentlyClosed: [ArchivedTab] = []
    /// Pages visited, per Space. Kept in its own file.
    private(set) var history = HistoryPersistence.load()
    /// Tabs whose page has an article to read, by the address it was found on.
    private(set) var readerable: [UUID: URL] = [:]
    /// Tabs showing Reader. Runtime only.
    private(set) var reader: [UUID: ReaderSession] = [:]
    /// The article last pulled from each tab's page, so Reader reopens without extracting again.
    @ObservationIgnored private var articles: [UUID: Article] = [:]
    /// Tabs on their way to the archive. Their rows tilt onto the shelf as they go.
    private(set) var shelving: Set<UUID> = []
    /// Undo only the latest batch in this Space, without navigating the active window.
    struct ShelvedBatch {
        let id = UUID()
        var items: [(position: Int, tab: BrowserTab, archiveID: UUID)] = []
        var pairs: [TabPair] = []
    }
    private(set) var lastShelved: [UUID: ShelvedBatch] = [:]
    /// Private windows open now, each over a library of its own. Memory only: never saved or synced.
    private(set) var privateSessions: [PrivateSession] = []
    /// True for a private window's library. Nothing in it is saved, synced or recorded.
    @ObservationIgnored private(set) var isPrivate = false
    /// The library every ordinary window shares, for a private window's library. Nil on that library itself.
    @ObservationIgnored private(set) weak var ordinary: Library?
    /// When the last drag ended, so a drop that lands a moment later still knows where it came from.
    @ObservationIgnored private(set) var dragEndedAt = Date.distantPast

    @ObservationIgnored private var windows: [UUID: WeakWindow] = [:]
    /// Window states kept on disk, by window. A window that comes back picks up its own.
    @ObservationIgnored private var savedWindows: [UUID: WindowSnapshot] = [:]
    /// State saved before windows were kept apart, or a fresh install's. The first window takes it.
    @ObservationIgnored private var unclaimedWindow: WindowSnapshot?
    @ObservationIgnored private(set) var lastActiveWindowID: UUID?
    @ObservationIgnored private var saveTask: Task<Void, Never>?
    @ObservationIgnored private var historySaveTask: Task<Void, Never>?
    /// Tabs told to load an address, whose first page counts as a visit. A tab that reloads
    /// its saved page at launch isn't in here, so a relaunch doesn't count as visiting every tab.
    @ObservationIgnored private var expectsVisit: Set<UUID> = []
    @ObservationIgnored private(set) lazy var engine = WebEngine(library: self)
    /// Chrome extensions and the WebKit controller that runs them. Its own list is observed.
    @ObservationIgnored private(set) lazy var extensions = ExtensionStore(library: self)
    let favicons = FaviconStore()
    /// Every download, running and finished. One list for the app, whichever ordinary window started it.
    /// A private window has a list of its own that is never saved.
    let downloads: DownloadStore
    /// What each tab is playing, which are muted, and whose video is in Picture in Picture.
    @ObservationIgnored private(set) lazy var media = MediaCenter(library: self)
    /// Pro sync through iCloud. Idle until it's switched on.
    @ObservationIgnored private(set) lazy var sync = SyncService(library: self)

    init() {
        downloads = DownloadStore()
        if let snapshot = Persistence.load() {
            apply(snapshot)
        } else {
            seed()
        }
        #if DEBUG
        if DebugFlags.seedsFolders, folders.isEmpty { seedDemoFolders() }
        #endif
        sweepArchive()
        // Extensions start with the browser, not with the first page: their workers run either way.
        _ = extensions
        engine.removeLeftoverStores()
    }

    /// A private window's library: one Space, no tabs, and nothing read from disk or written to it.
    /// Its engine, made on first use, runs every page on a data store of its own that is never saved.
    init(privateOver ordinary: Library) {
        downloads = DownloadStore(persists: false)
        isPrivate = true
        self.ordinary = ordinary
        history = History()
        favicons.keepsNothing = !PrivateRules.leaves(.faviconCache, isPrivate: true)
        archiveAfterHours = nil
        settings = ordinary.settings
        spaces = [Space(name: PrivateRules.name, emoji: "", binding: PrivateRules.binding)]
    }

    // MARK: Lookups

    func tab(id: UUID) -> BrowserTab? { tabs.first { $0.id == id } }
    func space(id: UUID?) -> Space? { spaces.first { $0.id == id } }

    var essentials: [BrowserTab] { tabs.filter { $0.tier == .essential } }
    func pinned(in spaceID: UUID) -> [BrowserTab] { tabs.filter { $0.tier == .pinned && $0.spaceID == spaceID } }
    func today(in spaceID: UUID) -> [BrowserTab] { tabs.filter { $0.tier == .today && $0.spaceID == spaceID } }

    func currentURL(for tab: BrowserTab) -> URL? { runtime[tab.id]?.currentURL ?? tab.url }

    /// The most recently used tab already showing this page in a Space or as an Essential.
    func existingTab(showing url: URL, in spaceID: UUID, besides excluded: UUID? = nil) -> BrowserTab? {
        let candidates = tabs.map { tab in
            TabReuse.Candidate(
                id: tab.id, url: currentURL(for: tab) ?? tab.url, tier: tab.tier,
                spaceID: tab.spaceID, lastActiveAt: tab.lastActiveAt, isBookmarklet: tab.isBookmarklet
            )
        }
        guard let found = TabReuse.existingTab(
            for: url, in: spaceID, besides: excluded, among: candidates
        ) else { return nil }
        return tab(id: found.id)
    }

    /// Shows a tab that already has a link's page in the window showing `sourceTabID`, or the
    /// active window when no page named one.
    @discardableResult
    func reuseTab(_ tabID: UUID, from sourceTabID: UUID? = nil) -> Bool {
        guard let window = sourceTabID.flatMap(window(showing:)) ?? activeWindow else { return false }
        window.reuse(tabID)
        return true
    }

    /// The Space a tab belongs to for matching open pages, from its window when it has one.
    func space(forTab tabID: UUID) -> UUID? {
        window(showing: tabID)?.spaceID(showing: tabID) ?? tab(id: tabID)?.spaceID
    }

    func pair(id: UUID?) -> TabPair? { pairs.first { $0.id == id } }
    func pair(containing tabID: UUID) -> TabPair? { pairs.first { $0.tabIDs.contains(tabID) } }

    /// A space's Pinned and Today, with each Pair standing in once for its tabs, where its first tab sits.
    /// Pinned is its top level only: a folder is one line, and `pinnedEntries` lists what it holds.
    func spineEntries(in spaceID: UUID) -> (pinned: [SpineEntry], today: [SpineEntry]) {
        let anchors = pairAnchors(in: spaceID)
        let today: [SpineEntry] = today(in: spaceID).compactMap { tab in
            guard let pair = pair(containing: tab.id) else { return .tab(tab) }
            return anchors[pair.id] == tab.id ? .pair(pair) : nil
        }
        return (pinnedEntries(in: spaceID, folder: nil, anchors: anchors), today)
    }

    /// The tab each Pair stands at in this space: the first of its tabs the Spine lists.
    private func pairAnchors(in spaceID: UUID) -> [UUID: UUID] {
        var anchors: [UUID: UUID] = [:]
        for tab in tabs where tab.tier != .essential && tab.spaceID == spaceID {
            guard let pair = pair(containing: tab.id), anchors[pair.id] == nil else { continue }
            anchors[pair.id] = tab.id
        }
        return anchors
    }

    // MARK: Folder lookups

    func folder(id: UUID?) -> TabFolder? { folders.first { $0.id == id } }

    /// The folder a tab is filed in, if it still stands: Pinned tabs only, in the tab's own Space.
    func home(of tab: BrowserTab) -> UUID? {
        guard tab.tier == .pinned, let folder = folder(id: tab.folderID), folder.spaceID == tab.spaceID else { return nil }
        return folder.id
    }

    /// The folder a folder sits in, if it still stands.
    func parent(of folder: TabFolder) -> UUID? {
        guard let parent = self.folder(id: folder.parentID), parent.spaceID == folder.spaceID,
              parent.id != folder.id, !ancestors(of: parent).contains(folder.id) else { return nil }
        return parent.id
    }

    /// The folders above this one, nearest first. Stops if the chain loops.
    func ancestors(of folder: TabFolder) -> [UUID] {
        var chain: [UUID] = []
        var next = folder.parentID
        while let id = next, id != folder.id, !chain.contains(id), let up = self.folder(id: id) {
            chain.append(id)
            next = up.parentID
        }
        return chain
    }

    /// The lines of a folder, or of the top of Pinned when `folderID` is nil. Tabs keep the order
    /// they have in `tabs`; each folder sits above the tab it's anchored to, or after the tabs.
    func pinnedEntries(in spaceID: UUID, folder folderID: UUID?) -> [SpineEntry] {
        pinnedEntries(in: spaceID, folder: folderID, anchors: pairAnchors(in: spaceID))
    }

    private func pinnedEntries(in spaceID: UUID, folder folderID: UUID?, anchors: [UUID: UUID]) -> [SpineEntry] {
        var waiting = folders.filter { $0.spaceID == spaceID && parent(of: $0) == folderID }
        var lines: [SpineEntry] = []
        for tab in pinned(in: spaceID) where home(of: tab) == folderID {
            lines += waiting.filter { $0.beforeTabID == tab.id }.map(SpineEntry.folder)
            waiting.removeAll { $0.beforeTabID == tab.id }
            if let pair = pair(containing: tab.id) {
                if anchors[pair.id] == tab.id { lines.append(.pair(pair)) }
            } else {
                lines.append(.tab(tab))
            }
        }
        return lines + waiting.map(SpineEntry.folder)
    }

    /// Every folder inside this one, at any depth, and the folder itself.
    func folderTree(under folderID: UUID) -> Set<UUID> {
        var tree: Set<UUID> = [folderID]
        var grew = true
        while grew {
            grew = false
            for folder in folders where !tree.contains(folder.id) {
                if let up = parent(of: folder), tree.contains(up) {
                    tree.insert(folder.id)
                    grew = true
                }
            }
        }
        return tree
    }

    /// The tabs a folder holds, its subfolders' included.
    func tabs(inFolder folderID: UUID) -> [BrowserTab] {
        let tree = folderTree(under: folderID)
        return tabs.filter { home(of: $0).map(tree.contains) == true }
    }

    /// The folders a tab sits in, outermost first. Empty for a tab at the top of Pinned.
    func folderPath(of tabID: UUID) -> [UUID] {
        guard let tab = tab(id: tabID), let home = home(of: tab), let folder = folder(id: home) else { return [] }
        var path = [home]
        var current = folder
        while let up = parent(of: current), let next = self.folder(id: up), !path.contains(up) {
            path.append(up)
            current = next
        }
        return path.reversed()
    }

    /// A folder and the folders it sits in, outermost first.
    func folderPath(ofFolder folderID: UUID) -> [UUID] {
        guard let folder = folder(id: folderID) else { return [] }
        var path = [folderID]
        var current = folder
        while let up = parent(of: current), let next = self.folder(id: up), !path.contains(up) {
            path.append(up)
            current = next
        }
        return path.reversed()
    }

    /// A Space's folders in the order the Spine lists them, each with how deep it sits.
    func folderList(in spaceID: UUID) -> [(folder: TabFolder, depth: Int)] {
        func walk(_ parentID: UUID?, depth: Int) -> [(TabFolder, Int)] {
            pinnedEntries(in: spaceID, folder: parentID).flatMap { entry -> [(TabFolder, Int)] in
                guard case .folder(let folder) = entry else { return [] }
                return [(folder, depth)] + walk(folder.id, depth: depth + 1)
            }
        }
        return walk(nil, depth: 0)
    }

    /// Every tab on screen in any window, and in windows that are closed for now but will come back.
    /// None of them count down to the archive or give their memory back.
    var shownTabIDs: Set<UUID> {
        var shown = Set(liveWindows.flatMap { $0.shownTabIDs })
        for (id, saved) in savedWindows where windows[id]?.store == nil {
            shown.formUnion(saved.panes.compactMap(\.tabID))
        }
        if let unclaimedWindow { shown.formUnion(unclaimedWindow.panes.compactMap(\.tabID)) }
        return shown
    }

    func isShown(_ tabID: UUID) -> Bool {
        shownByWindow.values.contains { $0.contains(tabID) } || shownTabIDs.contains(tabID)
    }

    // MARK: Windows

    private var liveWindows: [BrowserStore] { windows.values.compactMap(\.store) }

    /// Every window open now, for extensions that ask.
    var openWindows: [BrowserStore] { liveWindows }

    func window(id: UUID) -> BrowserStore? { windows[id]?.store }

    /// The window showing this tab, if one does.
    func window(showing tabID: UUID) -> BrowserStore? {
        liveWindows.first { $0.shownTabIDs.contains(tabID) }
    }

    /// The window to act in when nothing names one: the last one touched.
    var activeWindow: BrowserStore? {
        lastActiveWindowID.flatMap(window(id:)) ?? liveWindows.first
    }

    /// Builds the store for a window: the one it had, the state from before windows, or a new one.
    func makeWindow(id: UUID) -> BrowserStore {
        if let existing = window(id: id) { return existing }
        let state: WindowSnapshot
        if let saved = savedWindows[id] {
            state = saved
        } else if let legacy = unclaimedWindow {
            state = legacy
            unclaimedWindow = nil
        } else {
            state = freshWindowState()
        }
        let store = BrowserStore(library: self, id: id, state: state)
        windows = windows.filter { $0.value.store != nil }
        windows[id] = WeakWindow(store: store)
        // A tab another window already shows stays there; this one falls back.
        let elsewhere = Set(liveWindows.filter { $0.id != id }.flatMap(\.shownTabIDs))
        store.release(elsewhere.intersection(store.shownTabIDs))
        store.isRegistered = true
        shownByWindow[id] = store.shownTabIDs
        pruneShown()
        if state.isFresh { store.startFresh() }
        lastActiveWindowID = lastActiveWindowID ?? id
        extensions.windowOpened(id)
        return store
    }

    /// A new window opens in the Space the last one was using, with a fresh tab.
    private func freshWindowState() -> WindowSnapshot {
        let spaceID = activeWindow?.focusedPane.spaceID ?? spaces[0].id
        return WindowSnapshot(
            panes: [Pane(tabID: nil, spaceID: spaceID)], focusedPaneIndex: 0, spineState: .sidebar,
            lastTabBySpace: [:], shownPairID: nil, isFresh: true
        )
    }

    func windowBecameActive(_ id: UUID) {
        lastActiveWindowID = id
        extensions.windowFocused(id)
    }

    /// A window now shows these tabs. Any other window showing one of them lets it go.
    func window(_ window: BrowserStore, shows tabIDs: [UUID]) {
        let fresh = Set(tabIDs).subtracting(shownByWindow[window.id] ?? [])
        if shownByWindow[window.id] != tabIDs { shownByWindow[window.id] = tabIDs }
        media.shownChanged(Set(shownByWindow.values.joined()))
        guard !fresh.isEmpty else { return }
        for other in liveWindows where other.id != window.id {
            other.release(fresh)
        }
    }

    /// Closed windows drop out of what's shown, so their tabs count down again.
    private func pruneShown() {
        let open = Set(windows.filter { $0.value.store != nil }.keys)
        let stale = shownByWindow.keys.filter { !open.contains($0) }
        stale.forEach { shownByWindow[$0] = nil }
    }

    /// After a shared change, each window checks that what it shows still exists.
    private func reconcileWindows() {
        liveWindows.forEach { $0.reconcile() }
    }

    // MARK: Tabs

    func touch(_ tabID: UUID) {
        guard let i = tabs.firstIndex(where: { $0.id == tabID }) else { return }
        tabs[i].lastActiveAt = .now
    }

    /// A new Today tab, most recent first.
    @discardableResult
    func insertTab(url: URL?, title: String = "", spaceID: UUID) -> BrowserTab {
        // Today holds pages. A script address opens as a blank tab, never as a bookmarklet.
        let url = Bookmarklet.isScript(url) ? nil : url
        let tab = BrowserTab(url: url, title: title, tier: .today, spaceID: spaceID)
        tabs.insert(tab, at: tabs.firstIndex { $0.tier == .today } ?? tabs.count)
        if url != nil { expectsVisit.insert(tab.id) }
        scheduleSave()
        extensions.tabOpened(tab.id)
        return tab
    }

    func setURL(_ url: URL, for tabID: UUID) {
        guard let i = tabs.firstIndex(where: { $0.id == tabID }), tabs[i].url == nil, !Bookmarklet.isScript(url) else { return }
        tabs[i].url = url
        expectsVisit.insert(tabID)
        scheduleSave()
    }

    func setTileHex(_ hex: UInt32?, for tabID: UUID) {
        guard let i = tabs.firstIndex(where: { $0.id == tabID }) else { return }
        tabs[i].tileHex = hex
        scheduleSave()
    }

    /// Gives a tab a name of its own, which the page's title never replaces. Nil or empty clears it.
    func setCustomTitle(_ name: String?, for tabID: UUID) {
        guard let i = tabs.firstIndex(where: { $0.id == tabID }) else { return }
        let trimmed = name?.trimmingCharacters(in: .whitespacesAndNewlines)
        let next = (trimmed?.isEmpty ?? true) ? nil : trimmed
        guard tabs[i].customTitle != next else { return }
        tabs[i].customTitle = next
        scheduleSave()
    }

    /// Closing a tab in a Pair takes the Pair apart; a window showing it keeps the partner alone.
    func close(_ tabID: UUID) {
        guard let tab = tab(id: tabID) else { return }
        // A bookmarklet isn't a page, so ⇧⌘T has nothing to reopen.
        if let url = tab.url, !tab.isBookmarklet {
            recentlyClosed.append(ArchivedTab(url: url, title: tab.displayTitle, spaceID: tab.spaceID, tileHex: tab.tileHex))
            if recentlyClosed.count > 20 { recentlyClosed.removeFirst() }
        }
        pairs.removeAll { $0.tabIDs.contains(tabID) }
        engine.discard(tabID)
        runtime[tabID] = nil
        forgetReader(tabID)
        tabLeaves(tabID)
        tabs.removeAll { $0.id == tabID }
        extensions.tabClosed(tabID)
        reconcileWindows()
        scheduleSave()
    }

    // MARK: Reader

    /// Whether Reader can open on this tab: it's open already, or its page has an article.
    func canRead(_ tabID: UUID) -> Bool {
        if reader[tabID] != nil { return true }
        guard let found = readerable[tabID] else { return false }
        return Self.samePage(found, runtime[tabID]?.currentURL)
    }

    func setReaderable(_ readable: Bool, for tabID: UUID, url: URL) {
        if readable {
            if readerable[tabID] != url { readerable[tabID] = url }
            engine.warmReaderPage()
        } else if readerable[tabID] != nil {
            readerable[tabID] = nil
        }
    }

    /// Pulls the article out of the tab's live page and sets it in type. The page stays loaded
    /// underneath, so leaving Reader puts you back exactly where you were.
    func openReader(_ tabID: UUID) {
        guard reader[tabID] == nil, let view = engine.loadedView(tabID) else { return }
        if let kept = articles[tabID], Self.samePage(kept.url, view.url) {
            reader[tabID] = ReaderSession(url: view.url, article: kept)
            return
        }
        reader[tabID] = ReaderSession(url: view.url)
        Task { @MainActor [weak self] in
            let article = await ReaderExtractor.extract(from: view)
            guard let self, self.reader[tabID] != nil else { return }
            if let article {
                self.articles[tabID] = article
                self.reader[tabID]?.article = article
            } else {
                self.reader[tabID]?.failed = true
            }
        }
    }

    func closeReader(_ tabID: UUID) {
        reader[tabID] = nil
    }

    /// The reader page reports where you are as you read or turn.
    func readerMoved(_ tabID: UUID, progress: Double, page: Int, pages: Int) {
        guard var session = reader[tabID] else { return }
        session.progress = progress
        session.page = page
        session.pages = pages
        if session != reader[tabID] { reader[tabID] = session }
    }

    private func forgetReader(_ tabID: UUID) {
        reader[tabID] = nil
        readerable[tabID] = nil
        articles[tabID] = nil
        engine.releaseReaderPage(tabID)
    }

    /// The same page, give or take a #fragment.
    static func samePage(_ a: URL?, _ b: URL?) -> Bool {
        guard let a, let b else { return false }
        var x = URLComponents(url: a, resolvingAgainstBaseURL: false)
        var y = URLComponents(url: b, resolvingAgainstBaseURL: false)
        x?.fragment = nil
        y?.fragment = nil
        return x?.url == y?.url
    }

    func setTier(_ tier: TabTier, for tabID: UUID, spaceID fallbackSpace: UUID) {
        guard let i = tabs.firstIndex(where: { $0.id == tabID }) else { return }
        // A bookmarklet can't live in Today: there's no page for it to be.
        if tier == .today, tabs[i].isBookmarklet { return }
        guard PrivateRules.allows(tier, isPrivate: isPrivate) else { return }
        // Essentials use Main, so a tab crossing that line can change profile.
        let before = profilesByTab()
        defer { rebuildPages(changedSince: before) }
        tabLeaves(tabID)
        var tab = tabs.remove(at: i)
        tab.tier = tier
        // A change of tier starts at the top: out of any folder.
        tab.folderID = nil
        tab.lastActiveAt = .now
        switch tier {
        case .essential:
            tab.spaceID = nil
            let at = (tabs.lastIndex { $0.tier == .essential }).map { $0 + 1 } ?? 0
            tabs.insert(tab, at: at)
        case .pinned:
            tab.spaceID = tab.spaceID ?? fallbackSpace
            let at = (tabs.lastIndex { $0.tier == .pinned }).map { $0 + 1 }
                ?? (tabs.lastIndex { $0.tier == .essential }).map { $0 + 1 } ?? 0
            tabs.insert(tab, at: at)
        case .today:
            tab.spaceID = tab.spaceID ?? fallbackSpace
            let at = tabs.firstIndex { $0.tier == .today } ?? tabs.count
            tabs.insert(tab, at: at)
        }
        scheduleSave()
    }

    func move(_ tabID: UUID, toSpace spaceID: UUID) {
        guard let i = tabs.firstIndex(where: { $0.id == tabID }), tabs[i].tier != .essential else { return }
        let before = profilesByTab()
        defer { rebuildPages(changedSince: before) }
        // Folders belong to a Space, so the tab arrives at the top of Pinned.
        tabLeaves(tabID)
        tabs[i].folderID = nil
        tabs[i].spaceID = spaceID
        liveWindows.forEach { $0.tabMoved(tabID, to: spaceID) }
        scheduleSave()
    }

    // MARK: Spaces

    static let maximumSpaces = 8

    /// A new space, in the first binding no other space wears. Nil once there are eight.
    func addSpace(name: String, emoji: String, binding: SpaceBinding? = nil) -> Space? {
        guard spaces.count < Self.maximumSpaces else { return nil }
        let worn = Set(spaces.map(\.binding))
        let cloth = binding ?? SpaceBinding.allCases.first { !worn.contains($0) } ?? .graphite
        let space = Space(name: name, emoji: emoji, binding: cloth)
        spaces.append(space)
        scheduleSave()
        return space
    }

    func updateSpace(_ spaceID: UUID, _ change: (inout Space) -> Void) {
        guard let i = spaces.firstIndex(where: { $0.id == spaceID }) else { return }
        var next = spaces[i]
        change(&next)
        next.name = next.name.trimmingCharacters(in: .whitespacesAndNewlines)
        if next.name.isEmpty { next.name = spaces[i].name }
        guard next != spaces[i] else { return }
        spaces[i] = next
        scheduleSave()
    }

    /// Deleting a space shelves its tabs, so nothing in it is lost: the archive keeps them.
    /// Windows in it move to the space before it.
    func deleteSpace(_ spaceID: UUID) {
        guard spaces.count > 1, let index = spaces.firstIndex(where: { $0.id == spaceID }) else { return }
        let fallback = spaces[index == 0 ? 1 : index - 1].id
        for window in liveWindows where window.focusedPane.spaceID == spaceID || window.panes.contains(where: { $0.spaceID == spaceID }) {
            window.switchSpace(to: fallback)
        }
        tabs.filter { $0.spaceID == spaceID }.forEach { shelve($0) }
        folders.removeAll { $0.spaceID == spaceID }
        linkRules.removeAll { $0.spaceID == spaceID }
        lastShelved[spaceID] = nil
        spaces.remove(at: index)
        reconcileWindows()
        scheduleSave()
    }

    /// Something kept on Essentials or Pinned from a link. It won't load until it's opened,
    /// so the site is asked for its icon now. A `javascript:` address is kept as a bookmarklet,
    /// in Essentials or Pinned only, and has no site to ask.
    @discardableResult
    func keep(_ url: URL, as tier: TabTier, spaceID: UUID, title: String = "") -> UUID? {
        guard PrivateRules.allows(tier, isPrivate: isPrivate) else { return nil }
        let isScript = Bookmarklet.isScript(url)
        if isScript {
            guard tier != .today, Bookmarklet.script(from: url) != nil else { return nil }
        } else {
            guard ["http", "https"].contains(url.scheme?.lowercased()), url.host() != nil else { return nil }
        }
        let keptSpace = tier == .essential ? nil : spaceID
        if let kept = tabs.first(where: { $0.tier == tier && $0.spaceID == keptSpace && $0.url == url }) { return kept.id }
        let tab = BrowserTab(url: url, title: title, tier: .today, spaceID: spaceID)
        tabs.append(tab)
        setTier(tier, for: tab.id, spaceID: spaceID)
        guard !isScript, let host = url.host() else { return tab.id }
        let root = URL(string: "https://\(host)")
        let candidates = ["/apple-touch-icon.png", "/favicon.ico"].compactMap { URL(string: $0, relativeTo: root)?.absoluteURL }
        favicons.fetch(pageHost: host, aliases: [], candidates: candidates)
        return tab.id
    }

    /// A tab brought in from another browser, kept even when the tier already holds its address:
    /// the import decides what counts as a duplicate. It takes its name and the page's last title.
    @discardableResult
    func keepImported(_ url: URL, as tier: TabTier, spaceID: UUID, title: String, customTitle: String?) -> UUID? {
        guard tier != .today else { return nil }
        if Bookmarklet.isScript(url) {
            guard Bookmarklet.script(from: url) != nil else { return nil }
        } else {
            guard ["http", "https"].contains(url.scheme?.lowercased()), url.host() != nil else { return nil }
        }
        var tab = BrowserTab(url: url, title: title, tier: .today, spaceID: spaceID)
        let name = customTitle?.trimmingCharacters(in: .whitespacesAndNewlines)
        tab.customTitle = (name?.isEmpty ?? true) ? nil : name
        tabs.append(tab)
        setTier(tier, for: tab.id, spaceID: spaceID)
        if !tab.isBookmarklet, let host = url.host() {
            let root = URL(string: "https://\(host)")
            let candidates = ["/apple-touch-icon.png", "/favicon.ico"].compactMap { URL(string: $0, relativeTo: root)?.absoluteURL }
            favicons.fetch(pageHost: host, aliases: [], candidates: candidates)
        }
        return tab.id
    }

    // MARK: Link rules

    /// A new rule at the end of the list. Nil for empty text, a Space that isn't there, or text a rule
    /// already holds: that rule would win, so the new one could never fire.
    @discardableResult
    func addLinkRule(match: String, spaceID: UUID) -> LinkRule? {
        let text = LinkRouting.cleaned(match)
        guard !text.isEmpty, space(id: spaceID) != nil,
              !linkRules.contains(where: { $0.match.caseInsensitiveCompare(text) == .orderedSame }) else { return nil }
        let rule = LinkRule(match: text, spaceID: spaceID)
        linkRules.append(rule)
        scheduleSave()
        return rule
    }

    func removeLinkRule(_ ruleID: UUID) {
        guard linkRules.contains(where: { $0.id == ruleID }) else { return }
        linkRules.removeAll { $0.id == ruleID }
        scheduleSave()
    }

    /// Changes a rule in place. Text that comes out empty, or that another rule holds, leaves it as it was.
    func updateLinkRule(_ ruleID: UUID, _ change: (inout LinkRule) -> Void) {
        guard let i = linkRules.firstIndex(where: { $0.id == ruleID }) else { return }
        var next = linkRules[i]
        change(&next)
        next.match = LinkRouting.cleaned(next.match)
        guard !next.match.isEmpty, space(id: next.spaceID) != nil,
              !linkRules.contains(where: { $0.id != ruleID && $0.match.caseInsensitiveCompare(next.match) == .orderedSame }),
              next != linkRules[i] else { return }
        linkRules[i] = next
        scheduleSave()
    }

    /// Drops rules whose Space is gone.
    private func tidyLinkRules() {
        let spaceIDs = Set(spaces.map(\.id))
        let next = linkRules.filter { spaceIDs.contains($0.spaceID) }
        if next != linkRules { linkRules = next }
    }

    // MARK: Folders

    /// A new folder in a Space's Pinned: inside `parentID`, above `beforeTabID`, or after everything.
    @discardableResult
    func addFolder(name: String = TabFolder.untitled, spaceID: UUID, parentID: UUID? = nil, beforeTabID: UUID? = nil) -> TabFolder {
        let parent = folder(id: parentID).flatMap { $0.spaceID == spaceID ? $0.id : nil }
        let folder = TabFolder(name: name, spaceID: spaceID, parentID: parent, beforeTabID: beforeTabID)
        folders.append(folder)
        scheduleSave()
        return folder
    }

    func updateFolder(_ folderID: UUID, _ change: (inout TabFolder) -> Void) {
        guard let i = folders.firstIndex(where: { $0.id == folderID }) else { return }
        var next = folders[i]
        change(&next)
        next.name = next.name.trimmingCharacters(in: .whitespacesAndNewlines)
        if next.name.isEmpty { next.name = folders[i].name }
        guard next != folders[i] else { return }
        folders[i] = next
        scheduleSave()
    }

    /// Files a tab in a folder, after the tabs already there. Nil takes it out to the top of Pinned.
    /// A tab that isn't Pinned yet is pinned on the way in.
    func file(_ tabID: UUID, in folderID: UUID?) {
        let target = folder(id: folderID)
        guard folderID == nil || target != nil, let tab = tab(id: tabID) else { return }
        let spaceID = target?.spaceID ?? tab.spaceID
        guard let spaceID else { return }
        if tab.tier != .pinned || tab.spaceID != spaceID {
            if tab.tier != .essential, tab.spaceID != spaceID { move(tabID, toSpace: spaceID) }
            setTier(.pinned, for: tabID, spaceID: spaceID)
        }
        guard let moving = self.tab(id: tabID), home(of: moving) != target?.id else { return }
        tabLeaves(tabID)
        guard let from = tabs.firstIndex(where: { $0.id == tabID }) else { return }
        var filed = tabs.remove(at: from)
        filed.folderID = target?.id
        // After the last tab already there, so it lands at the foot of the folder.
        let last = tabs.lastIndex { $0.tier == .pinned && $0.spaceID == spaceID && home(of: $0) == target?.id }
        tabs.insert(filed, at: last.map { $0 + 1 } ?? min(from, tabs.count))
        scheduleSave()
    }

    /// Moves a folder into another, or out to the top of Pinned. A folder can't go inside itself.
    func moveFolder(_ folderID: UUID, into parentID: UUID?) {
        guard let moving = folder(id: folderID) else { return }
        if let parentID {
            guard let parent = folder(id: parentID), parent.spaceID == moving.spaceID,
                  !folderTree(under: folderID).contains(parentID) else { return }
        }
        updateFolder(folderID) { folder in
            folder.parentID = parentID
            folder.beforeTabID = nil
        }
    }

    /// Moves a line of Pinned (a tab, a Pair or a folder) or an Essential to a place. Reorder.swift
    /// holds the rules it keeps. False when the move isn't allowed or changes nothing.
    @discardableResult
    func moveLine(_ lineID: UUID, to place: LinePlace) -> Bool {
        guard let request = reorder(for: lineID, to: place),
              let result = request.reorder.moving(request.line, to: place) else { return false }
        let spaceBefore = Dictionary(tabs.map { ($0.id, $0.spaceID) }, uniquingKeysWith: { a, _ in a })
        tabs = result.tabs
        folders = result.folders
        for tab in tabs {
            guard let before = spaceBefore[tab.id] ?? nil, let after = tab.spaceID, before != after else { continue }
            liveWindows.forEach { $0.tabMoved(tab.id, to: after) }
        }
        #if DEBUG
        checkReorder(result.lines)
        #endif
        scheduleSave()
        return true
    }

    /// Deleting a folder keeps what it held: its tabs and folders move up a level, to where it sat.
    func deleteFolder(_ folderID: UUID) {
        guard let folder = folder(id: folderID) else { return }
        let up = parent(of: folder)
        let held = tabs.filter { home(of: $0) == folderID }
        for i in folders.indices where folders[i].parentID == folderID {
            folders[i].parentID = up
            // It keeps its place among the tabs it travelled with, or takes the folder's own.
            if folders[i].beforeTabID == nil { folders[i].beforeTabID = folder.beforeTabID }
        }
        folders.removeAll { $0.id == folderID }
        if !held.isEmpty {
            let ids = Set(held.map(\.id))
            tabs.removeAll { ids.contains($0.id) }
            let moved = held.map { tab in
                var tab = tab
                tab.folderID = up
                return tab
            }
            tabs.insert(contentsOf: moved, at: landing(for: folder, in: up))
        }
        scheduleSave()
    }

    #if DEBUG
    /// Test-only: a nested folder in the first Space, to look at without building one by hand.
    private func seedDemoFolders() {
        guard let space = spaces.first else { return }
        let treks = addFolder(name: "Treks", spaceID: space.id)
        func add(_ title: String, _ address: String, tile: UInt32, to folder: TabFolder) {
            let tab = BrowserTab(url: URL(string: address), title: title, tier: .pinned, spaceID: space.id, tileHex: tile)
            tabs.insert(tab, at: (tabs.lastIndex { $0.tier == .pinned }).map { $0 + 1 } ?? 0)
            file(tab.id, in: folder.id)
        }
        let next = addFolder(name: "Trek - 2026", spaceID: space.id, parentID: treks.id)
        add("Cotopaxi and Chimborazo", "https://www.ecuadorecoadventures.com", tile: 0x2F5D4A, to: next)
        add("Six days, two climbers", "https://www.wetravel.com", tile: 0x1A73E8, to: next)
        let last = addFolder(name: "Trek - 2025", spaceID: space.id, parentID: treks.id)
        add("Trentino — Bus stops", "https://www.trentinotrasporti.it", tile: 0x2E6B8F, to: last)
        add("Bookatrekking — Dashboard", "https://my.bookatrekking.com", tile: 0xE8582C, to: last)
        add("Alta Via 2 — Hut to hut", "https://travelingmel.com", tile: 0x6A8F3A, to: last)
        add("Basecamp Dolomites", "https://www.basecampdolomites.com", tile: 0x8C5A3C, to: last)
        addFolder(name: "Trek - 2024", spaceID: space.id, parentID: treks.id)
        let future = addFolder(name: "Future treks", spaceID: space.id, parentID: treks.id)
        add("Rainbow Mountain", "https://www.flashpackerconnect.com", tile: 0xB0812B, to: future)
        add("Mountains of the Moon", "https://worldexpeditions.com", tile: 0x5B4A8B, to: future)
        let camping = addFolder(name: "Camping", spaceID: space.id)
        add("Cosby Campground", "https://www.recreation.gov", tile: 0x446630, to: camping)
        add("Free campsites", "https://freecampsites.net", tile: 0x765412, to: camping)
        updateFolder(last.id) { $0.isOpen = true }
    }
    #endif

    /// Where a deleted folder's tabs go in `tabs`: where the folder sat, or after the tabs beside it.
    private func landing(for folder: TabFolder, in container: UUID?) -> Int {
        if let anchor = folder.beforeTabID, let index = tabs.firstIndex(where: { $0.id == anchor }) { return index }
        let beside = tabs.lastIndex { $0.tier == .pinned && $0.spaceID == folder.spaceID && home(of: $0) == container }
        if let beside { return beside + 1 }
        if let pinned = tabs.lastIndex(where: { $0.tier == .pinned }) { return pinned + 1 }
        if let essential = tabs.lastIndex(where: { $0.tier == .essential }) { return essential + 1 }
        return 0
    }

    /// A tab is about to leave its place. A folder sitting above it moves to the next tab down,
    /// so it stays where it was.
    private func tabLeaves(_ tabID: UUID) {
        guard folders.contains(where: { $0.beforeTabID == tabID }), let tab = tab(id: tabID),
              let spaceID = tab.spaceID else { return }
        let container = home(of: tab)
        let beside = pinned(in: spaceID).filter { home(of: $0) == container }
        let anchors = pairAnchors(in: spaceID)
        // A folder belongs above the next Spine line, not between a Pair's two tabs. Skip a
        // partner whose Pair already stands at an earlier tab in this container.
        let next = beside.firstIndex { $0.id == tabID }.flatMap { index in
            beside.dropFirst(index + 1).first { candidate in
                guard let pair = pair(containing: candidate.id) else { return true }
                return anchors[pair.id] == candidate.id
            }?.id
        }
        for i in folders.indices where folders[i].beforeTabID == tabID { folders[i].beforeTabID = next }
    }

    /// Drops what no longer stands: folders of a Space that's gone, parents that loop or left,
    /// and tabs filed in a folder that isn't there.
    private func tidyFolders() {
        let spaceIDs = Set(spaces.map(\.id))
        var next = folders.filter { spaceIDs.contains($0.spaceID) }
        let known = Dictionary(next.map { ($0.id, $0) }, uniquingKeysWith: { a, _ in a })
        let tabIDs = Set(tabs.map(\.id))
        for i in next.indices {
            if let up = next[i].parentID, known[up]?.spaceID != next[i].spaceID || parent(of: next[i]) == nil {
                next[i].parentID = nil
            }
            if let anchor = next[i].beforeTabID, !tabIDs.contains(anchor) { next[i].beforeTabID = nil }
        }
        if next != folders { folders = next }
        for i in tabs.indices where tabs[i].folderID != nil && home(of: tabs[i]) == nil {
            tabs[i].folderID = nil
        }
    }

    // MARK: Pairs

    func addPair(_ pair: TabPair) {
        // A tab belongs to one Pair at a time.
        pairs.removeAll { $0.tabIDs.contains(where: pair.tabIDs.contains) }
        pairs.append(pair)
        reconcileWindows()
        scheduleSave()
    }

    func removePair(_ pairID: UUID) {
        guard pair(id: pairID) != nil else { return }
        pairs.removeAll { $0.id == pairID }
        reconcileWindows()
        scheduleSave()
    }

    /// A tab leaving the Pair it was in, to join another.
    func removePair(containing tabID: UUID) {
        guard let pair = pair(containing: tabID) else { return }
        removePair(pair.id)
    }

    func updatePair(_ pairID: UUID, _ change: (inout TabPair) -> Void) {
        guard let i = pairs.firstIndex(where: { $0.id == pairID }) else { return }
        let before = pairs[i]
        change(&pairs[i])
        guard pairs[i] != before else { return }
        scheduleSave()
    }

    /// Trades sides for any Pair. A window showing it trades its windows too.
    func swapSides(of pairID: UUID) {
        if let window = liveWindows.first(where: { $0.shownPairID == pairID }) {
            window.swapPair()
            return
        }
        updatePair(pairID) { pair in
            pair.tabIDs.reverse()
            pair.split = pair.split.map { 1 - $0 }
        }
    }

    // MARK: Drag and drop

    func beginDrag(_ cargo: DragCargo) {
        guard drag != cargo else { return }
        drag = cargo
    }

    /// Ends the drag only if it's still the one that began, so a late callback can't end the next.
    func endDrag(_ cargo: DragCargo? = nil) {
        guard let drag, cargo == nil || cargo == drag else { return }
        self.drag = nil
        dragEndedAt = .now
    }

    // MARK: Auto-archive

    private var archiveInterval: TimeInterval? { archiveAfterHours.map { $0 * 3600 } }

    func setArchiveAfter(hours: Double?) {
        archiveAfterHours = hours
        sweepArchive()
        scheduleSave()
    }

    /// When the next unpinned tab in this space archives. Tabs on screen don't count down.
    func nextArchive(in spaceID: UUID) -> (tab: BrowserTab, date: Date)? {
        guard let interval = archiveInterval, !isPrivate else { return nil }
        let shown = shownTabIDs
        guard let tab = today(in: spaceID).filter({ !shown.contains($0.id) })
            .min(by: { $0.lastActiveAt < $1.lastActiveAt }) else { return nil }
        return (tab, tab.lastActiveAt.addingTimeInterval(interval))
    }

    func nextArchiveDate(in spaceID: UUID) -> Date? { nextArchive(in: spaceID)?.date }

    var nextArchiveDate: Date? {
        spaces.compactMap { nextArchiveDate(in: $0.id) }.min()
    }

    func archiveDate(for tab: BrowserTab) -> Date? {
        guard tab.tier == .today, let interval = archiveInterval, !isShown(tab.id) else { return nil }
        return tab.lastActiveAt.addingTimeInterval(interval)
    }

    func sweepArchive(now: Date = .now) {
        pruneShown()
        guard let interval = archiveInterval else { return }
        let shown = shownTabIDs
        let expired = tabs.filter {
            $0.tier == .today && !shown.contains($0.id) && now.timeIntervalSince($0.lastActiveAt) >= interval
        }
        guard !expired.isEmpty else { return }
        shelveTogether(expired)
    }

    func archiveAllToday(in spaceID: UUID) {
        let shown = shownTabIDs
        shelveTogether(today(in: spaceID).filter { !shown.contains($0.id) })
    }

    /// Shelves these Today tabs together, as the countdown would. A tab on screen in any window stays.
    func archiveToday(_ tabIDs: Set<UUID>) {
        let shown = shownTabIDs
        shelveTogether(tabs.filter { tabIDs.contains($0.id) && $0.tier == .today && !shown.contains($0.id) })
    }

    /// Moves a Today tab to sit right below another Today tab of its Space.
    func placeToday(_ tabID: UUID, below anchorID: UUID) {
        guard let from = tabs.firstIndex(where: { $0.id == tabID }), tabs[from].tier == .today,
              let anchor = tab(id: anchorID), anchor.tier == .today, anchor.spaceID == tabs[from].spaceID else { return }
        let tab = tabs.remove(at: from)
        tabs.insert(tab, at: (tabs.firstIndex { $0.id == anchorID }).map { $0 + 1 } ?? tabs.count)
        scheduleSave()
    }

    /// The signature moment: rows learn they're shelving first, so they leave with the tilt,
    /// then go together half a second later.
    private func shelveTogether(_ leaving: [BrowserTab]) {
        guard !leaving.isEmpty else { return }
        let ids = Set(leaving.map(\.id))
        shelving.formUnion(ids)
        Task { @MainActor [weak self] in
            try? await Task.sleep(for: .milliseconds(40))
            guard let self else { return }
            defer { self.shelving.subtract(ids) }
            // During the transition another window may have shown or pinned a candidate.
            let shown = self.shownTabIDs
            let still = self.tabs.filter {
                ids.contains($0.id) && $0.tier == .today && !shown.contains($0.id)
            }
            guard !still.isEmpty else { return }
            var batches: [UUID: ShelvedBatch] = [:]
            // Global indices shift when other Spaces archive at the same time.
            let order = Dictionary(grouping: self.tabs.filter { $0.tier == .today }, by: \.spaceID)
            let positions = Dictionary(uniqueKeysWithValues: order.values.flatMap { group in
                group.enumerated().map { ($0.element.id, $0.offset) }
            })
            let oldPairs = self.pairs
            withAnimation(.timingCurve(0.5, 0, 0.3, 1, duration: 0.5)) {
                for tab in still {
                    let archiveID = UUID()
                    self.shelve(tab, archiveID: archiveID)
                    if let spaceID = tab.spaceID, !self.isPrivate {
                        batches[spaceID, default: ShelvedBatch()].items.append((positions[tab.id] ?? 0, tab, archiveID))
                    }
                }
                self.reconcileWindows()
            }
            for (spaceID, var batch) in batches {
                let removed = Set(batch.items.map(\.tab.id))
                batch.pairs = oldPairs.filter { !removed.isDisjoint(with: $0.tabIDs) }
                self.lastShelved[spaceID] = batch
                let token = batch.id
                Task { [weak self] in
                    try? await Task.sleep(for: .seconds(12))
                    if self?.lastShelved[spaceID]?.id == token { self?.lastShelved[spaceID] = nil }
                }
            }
            self.scheduleSave()
        }
    }

    func undoShelving(in spaceID: UUID, batchID: UUID) {
        guard let batch = lastShelved[spaceID], batch.id == batchID, space(id: spaceID) != nil else { return }
        lastShelved[spaceID] = nil
        let archived = Set(archive.map(\.id))
        var consumed = Set<UUID>()
        for item in batch.items {
            // Blank tabs have no Archive entry. Keep them when undoing a Pair.
            guard (item.tab.url == nil || archived.contains(item.archiveID)), tab(id: item.tab.id) == nil else { continue }
            var restored = item.tab
            restored.lastActiveAt = .now
            let siblings = tabs.indices.filter { tabs[$0].tier == .today && tabs[$0].spaceID == spaceID }
            let index = item.position < siblings.count ? siblings[item.position] : siblings.last.map { $0 + 1 } ?? tabs.count
            tabs.insert(restored, at: index)
            extensions.tabOpened(restored.id)
            consumed.insert(item.archiveID)
        }
        archive.removeAll { consumed.contains($0.id) }
        for pair in batch.pairs where pair.tabIDs.allSatisfy({ tab(id: $0) != nil && self.pair(containing: $0) == nil && !isShown($0) }) {
            pairs.append(pair)
        }
        reconcileWindows()
        scheduleSave()
    }

    /// A Pair's tabs are shown and touched together, so they come due together. A pinned partner
    /// stays behind as an ordinary tab.
    private func shelve(_ tab: BrowserTab, archiveID: UUID = UUID()) {
        pairs.removeAll { $0.tabIDs.contains(tab.id) }
        engine.discard(tab.id)
        runtime[tab.id] = nil
        forgetReader(tab.id)
        tabLeaves(tab.id)
        tabs.removeAll { $0.id == tab.id }
        guard let url = tab.url, !tab.isBookmarklet, PrivateRules.leaves(.archiveEntry, isPrivate: isPrivate) else { return }
        archive.insert(
            ArchivedTab(id: archiveID, url: url, title: tab.displayTitle, spaceID: tab.spaceID, tileHex: tab.tileHex),
            at: 0
        )
    }

    /// The last tab closed, taken back so a window can reopen it.
    func takeRecentlyClosed() -> ArchivedTab? {
        recentlyClosed.popLast()
    }

    /// Shelves tabs brought in from another browser's archive, each at its own date, newest first.
    func takeInArchive(_ items: [ArchivedTab]) {
        guard !items.isEmpty else { return }
        archive = (archive + items).sorted { $0.archivedAt > $1.archivedAt }
        scheduleSave()
    }

    /// Takes an item off the shelf. The window restoring it opens it as a tab.
    func takeFromArchive(_ archivedID: UUID) -> ArchivedTab? {
        guard let i = archive.firstIndex(where: { $0.id == archivedID }) else { return nil }
        let item = archive.remove(at: i)
        if let spaceID = item.spaceID, var batch = lastShelved[spaceID] {
            batch.items.removeAll { $0.archiveID == archivedID }
            lastShelved[spaceID] = batch.items.isEmpty ? nil : batch
        }
        scheduleSave()
        return item
    }

    /// Zen-style unload: tabs idle past 30 minutes give their memory back and reload on activation.
    func unloadIdleTabs(now: Date = .now) {
        guard settings.unloadsIdleTabs else { return }
        let shown = shownTabIDs
        // A tab that's playing, or whose video is out in Picture in Picture, isn't idle.
        let idle = tabs.filter {
            !shown.contains($0.id) && !media.keepsPage($0.id) && now.timeIntervalSince($0.lastActiveAt) > 30 * 60
        }
        idle.forEach { engine.park($0.id) }
    }

    // MARK: Profiles

    /// A new profile, with no cookies or site data yet. Its data store is made on first use.
    @discardableResult
    func addProfile(name: String) -> Profile {
        let trimmed = name.trimmingCharacters(in: .whitespacesAndNewlines)
        let profile = Profile(name: trimmed.isEmpty ? Profile.untitled : trimmed)
        profiles.append(profile)
        scheduleSave()
        return profile
    }

    /// An empty name keeps the old one. Main has no record, so it can't be renamed.
    func renameProfile(_ profileID: UUID, to name: String) {
        let trimmed = name.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty, let i = profiles.firstIndex(where: { $0.id == profileID }),
              profiles[i].name != trimmed else { return }
        profiles[i].name = trimmed
        scheduleSave()
    }

    /// Its Spaces go back to Main, their tabs start over there, and its website data is removed.
    func deleteProfile(_ profileID: UUID) {
        guard profiles.contains(where: { $0.id == profileID }) else { return }
        let before = profilesByTab()
        for i in spaces.indices where spaces[i].profileID == profileID { spaces[i].profileID = nil }
        profiles.removeAll { $0.id == profileID }
        rebuildPages(changedSince: before)
        // A page a sign-in window opened keeps its opener's profile, whatever its tab's is.
        let leftovers = engine.releasePages(of: profileID)
        leftovers.forEach(dropPageState)
        if !shownTabIDs.isDisjoint(with: leftovers) { webGeneration += 1 }
        engine.removeData(of: profileID)
        scheduleSave()
    }

    /// Changing a Space's profile rebuilds its tabs' pages under the new one: they reload where
    /// they were, and their back history starts over. Nil is Main.
    func setProfile(_ profileID: UUID?, forSpace spaceID: UUID) {
        guard let i = spaces.firstIndex(where: { $0.id == spaceID }), spaces[i].profileID != profileID,
              profileID.map({ id in profiles.contains { $0.id == id } }) ?? true else { return }
        let before = profilesByTab()
        spaces[i].profileID = profileID
        rebuildPages(changedSince: before)
        scheduleSave()
    }

    /// Every tab's profile, to compare with after a change.
    private func profilesByTab() -> [UUID: UUID?] {
        Dictionary(tabs.map { ($0.id, profileID(for: $0)) }, uniquingKeysWith: { a, _ in a })
    }

    /// Tabs whose profile changed since `before` lose their page; it's made again under the new
    /// profile at the address it had. Only those tabs: a sign-in window kept on its opener's
    /// profile stays put until its own tab moves.
    private func rebuildPages(changedSince before: [UUID: UUID?]) {
        let moved = tabs.filter { tab in before[tab.id].map { $0 != profileID(for: tab) } ?? false }.map(\.id)
        let rebuilt = moved.filter { engine.rebuildPage($0) }
        guard !rebuilt.isEmpty else { return }
        rebuilt.forEach(dropPageState)
        if !shownTabIDs.isDisjoint(with: rebuilt) { webGeneration += 1 }
    }

    /// What belonged to a page that's gone: its loading state and its Reader.
    private func dropPageState(_ tabID: UUID) {
        runtime[tabID] = nil
        forgetReader(tabID)
    }

    // MARK: Settings

    func updateSettings(_ change: (inout BrowserSettings) -> Void) {
        // A private window keeps no settings of its own. The change goes to the ordinary library,
        // which hands it back to every private window.
        if let ordinary { return ordinary.updateSettings(change) }
        var next = settings
        change(&next)
        guard next != settings else { return }
        let blockingChanged = next.blocksTrackers != settings.blocksTrackers
        settings = next
        if blockingChanged {
            // Pages on screen reload so the change shows at once; the rest pick it up on their next load.
            engine.setContentBlocking(next.blocksTrackers, reloading: Array(shownTabIDs))
        }
        WebInspector.set(next.allowsWebInspector)
        privateSessions.forEach { $0.library.adopt(next) }
        scheduleSave()
    }

    /// Cookies, site data, caches and the archive go. Open tabs stay and reload fresh, so no
    /// signed-in page lingers and their back history starts over.
    func clearBrowsingData() async {
        await engine.removeWebsiteData()
        engine.discardAll()
        runtime.removeAll()
        lastShelved.removeAll()
        archive.removeAll()
        history.removeAll()
        HistoryPersistence.save(history)
        favicons.clear()
        webGeneration += 1
        saveNow()
    }

    // MARK: Web callbacks

    func webDidUpdate(_ tabID: UUID, title: String?, state: TabRuntime) {
        guard let i = tabs.firstIndex(where: { $0.id == tabID }) else { return }
        let previous = runtime[tabID]?.currentURL
        // A new page brings the pill back so you can see where you landed.
        if previous != state.currentURL {
            setAddressHidden(false, for: tabID)
            // Reader belongs to the page it opened on. Somewhere new, the page shows.
            if let session = reader[tabID], state.currentURL != nil, !Self.samePage(session.url, state.currentURL) {
                reader[tabID] = nil
            }
            if let found = readerable[tabID], !Self.samePage(found, state.currentURL) {
                readerable[tabID] = nil
                // A reader page kept for the page before is no use here.
                if reader[tabID] == nil {
                    articles[tabID] = nil
                    engine.releaseReaderPage(tabID)
                }
            }
        }
        recordVisit(tabID, from: previous, title: title, state: state)
        var told: WKWebExtension.TabChangedProperties = []
        if previous != state.currentURL { told.insert(.URL) }
        if runtime[tabID]?.isLoading != state.isLoading { told.insert(.loading) }
        if runtime[tabID] != state { runtime[tabID] = state }
        var changed = false
        if let title, !title.isEmpty, tabs[i].title != title {
            tabs[i].title = title
            changed = true
            told.insert(.title)
        }
        extensions.tabChanged(tabID, told)
        // Pinned tabs and Essentials keep their home address; Today tabs follow the page.
        if tabs[i].tier == .today, let url = state.currentURL, tabs[i].url != url {
            tabs[i].url = url
            changed = true
        }
        if changed { scheduleSave() }
    }

    /// A new address in a tab is a visit when you got there: a link, back or forward, or an
    /// address you gave it. A tab coming back with the page it already had is not.
    private func recordVisit(_ tabID: UUID, from previous: URL?, title: String?, state: TabRuntime) {
        guard PrivateRules.leaves(.historyVisit, isPrivate: isPrivate) else { return }
        guard let url = state.currentURL, let tab = tab(id: tabID),
              let spaceID = tab.spaceID ?? window(showing: tabID)?.focusedPane.spaceID else { return }
        // The address can land before the page's title does. A title that hasn't changed
        // still belongs to the page before, so it waits for the next update.
        let freshTitle = title.flatMap { $0.isEmpty || $0 == tab.title ? nil : $0 }
        if url != previous, previous != nil || expectsVisit.remove(tabID) != nil {
            history.record(url, title: freshTitle ?? "", spaceID: spaceID, tabID: tabID)
            scheduleHistorySave()
        } else if url == previous, let freshTitle, history.setTitle(freshTitle, for: url, spaceID: spaceID) {
            scheduleHistorySave()
        }
    }

    /// Scrolling a page hides or shows the pill in the window showing it.
    func setAddressHidden(_ hidden: Bool, for tabID: UUID) {
        window(showing: tabID)?.setAddressHidden(hidden, for: tabID)
    }

    /// A page asked for a new window: it opens as a tab beside it, in the window showing that page.
    @discardableResult
    func pageOpened(_ url: URL, from tabID: UUID?) -> UUID? {
        let window = tabID.flatMap(window(showing:)) ?? activeWindow
        return window?.newTab(url: url).id
    }

    /// A page the script opened closed itself, as a sign-in window does once it's done.
    func pageClosed(_ tabID: UUID) {
        if let window = window(showing: tabID) {
            window.close(tabID)
        } else {
            close(tabID)
        }
    }

    /// A link to peek at opens in a Glance in the window showing the page it came from.
    func peek(_ url: URL, from tabID: UUID?, origin: CGPoint?) {
        let window = tabID.flatMap(window(showing:)) ?? activeWindow
        window?.openGlance(url, from: tabID, origin: origin)
    }

    func glanceDidUpdate(_ id: UUID, url: URL?, isLoading: Bool, progress: Double) {
        liveWindows.first { $0.glance?.id == id }?.glanceDidUpdate(url: url, isLoading: isLoading, progress: progress)
    }

    func pageDragged(_ began: Bool, from tabID: UUID) {
        if began {
            beginDrag(.web(from: tabID))
        } else {
            endDrag(.web(from: tabID))
        }
    }

    // MARK: Persistence

    func scheduleSave() {
        guard PrivateRules.leaves(.savedState, isPrivate: isPrivate) else { return }
        saveTask?.cancel()
        saveTask = Task { [weak self] in
            try? await Task.sleep(for: .milliseconds(400))
            guard !Task.isCancelled, let self else { return }
            Persistence.save(self.snapshot())
            self.sync.localChanged()
        }
    }

    func saveNow() {
        guard PrivateRules.leaves(.savedState, isPrivate: isPrivate) else { return }
        saveTask?.cancel()
        Persistence.save(snapshot())
        historySaveTask?.cancel()
        HistoryPersistence.save(history)
        sync.localChanged()
    }

    /// Pages brought in from another browser's history. History keeps the most recent up to its cap.
    func takeInHistory(_ visits: [Visit]) {
        guard !visits.isEmpty else { return }
        history.takeIn(visits)
        scheduleHistorySave()
    }

    /// Changes history by hand, as the History view does when it removes visits. Saved at once,
    /// and sync hears of it at once, so a removal doesn't wait behind the next page load.
    func editHistory(_ change: (inout History) -> Void) {
        let before = history.visits
        change(&history)
        guard history.visits != before else { return }
        historySaveTask?.cancel()
        HistoryPersistence.save(history)
        sync.localChanged()
    }

    private func scheduleHistorySave() {
        guard PrivateRules.leaves(.historyVisit, isPrivate: isPrivate) else { return }
        historySaveTask?.cancel()
        historySaveTask = Task { [weak self] in
            try? await Task.sleep(for: .seconds(2))
            guard !Task.isCancelled, let self else { return }
            HistoryPersistence.save(self.history)
            self.sync.localChanged()
        }
    }

    private func snapshot() -> Snapshot {
        let now = Date.now
        for window in liveWindows {
            var state = window.snapshot()
            state.savedAt = now
            savedWindows[window.id] = state
        }
        // A window left closed for two weeks is gone for good; its tabs count down again.
        let open = Set(liveWindows.map(\.id))
        savedWindows = savedWindows.filter { open.contains($0.key) || now.timeIntervalSince($0.value.savedAt) < 14 * 86_400 }
        // The single-window fields keep the most recent window, so older builds still open.
        let primary = activeWindow?.snapshot() ?? unclaimedWindow ?? savedWindows.values.max { $0.savedAt < $1.savedAt }
            ?? freshWindowState()
        return Snapshot(
            spaces: spaces, tabs: tabs, archive: archive, panes: primary.panes,
            focusedPaneIndex: primary.focusedPaneIndex, spineState: primary.spineState,
            archiveAfterHours: archiveAfterHours, lastTabBySpace: primary.lastTabBySpace,
            settings: settings, pairs: pairs, shownPairID: primary.shownPairID,
            windows: savedWindows, folders: folders, linkRules: linkRules, profiles: profiles
        )
    }

    /// Drops Pairs whose tabs are gone or claimed twice.
    private func validPairs(_ saved: [TabPair]) -> [TabPair] {
        // A bookmarklet is never half of a Pair.
        let ids = Set(tabs.filter { !$0.isBookmarklet }.map(\.id))
        var claimed = Set<UUID>()
        return saved.filter { pair in
            guard pair.tabIDs.count == 2, pair.tabIDs[0] != pair.tabIDs[1],
                  pair.tabIDs.allSatisfy({ ids.contains($0) && !claimed.contains($0) }) else { return false }
            claimed.formUnion(pair.tabIDs)
            return true
        }
    }

    private func apply(_ snapshot: Snapshot) {
        spaces = snapshot.spaces
        tabs = snapshot.tabs
        archive = snapshot.archive
        archiveAfterHours = snapshot.archiveAfterHours
        settings = snapshot.settings ?? BrowserSettings()
        pairs = validPairs(snapshot.pairs ?? [])
        folders = snapshot.folders ?? []
        tidyFolders()
        linkRules = snapshot.linkRules ?? []
        tidyLinkRules()
        profiles = snapshot.profiles ?? []
        savedWindows = snapshot.windows ?? [:]
        if savedWindows.isEmpty {
            unclaimedWindow = WindowSnapshot(
                panes: snapshot.panes, focusedPaneIndex: snapshot.focusedPaneIndex, spineState: snapshot.spineState,
                lastTabBySpace: snapshot.lastTabBySpace, shownPairID: snapshot.shownPairID
            )
        }
        if spaces.isEmpty || (savedWindows.isEmpty && snapshot.panes.isEmpty) { seed() }
    }

    private func seed() {
        let personal = Space(name: "Personal", emoji: "🪴", binding: .verdigris)
        let work = Space(name: "Work", emoji: "🗂️", binding: .lapis)
        spaces = [personal, work]

        func make(_ title: String, _ address: String, _ tier: TabTier, _ space: Space?, tile: UInt32,
                  glyph: String? = nil, idleHours: Double = 0) -> BrowserTab {
            BrowserTab(
                url: URL(string: address), title: title, tier: tier, spaceID: space?.id,
                lastActiveAt: Date().addingTimeInterval(-idleHours * 3600), tileHex: tile, glyph: glyph
            )
        }

        let kinfolk = make("Kinfolk — Slow rooms", "https://www.kinfolk.com", .today, personal, tile: 0x221D18)
        tabs = [
            make("Mail", "https://mail.google.com", .essential, nil, tile: 0xC5221F, glyph: "M"),
            make("Calendar", "https://calendar.google.com", .essential, nil, tile: 0x1A73E8, glyph: "C"),
            make("Slack", "https://slack.com", .essential, nil, tile: 0x4A154B, glyph: "S"),
            make("Spotify", "https://open.spotify.com", .essential, nil, tile: 0x1E7D4F, glyph: "♪"),
            make("Dwell — Journal", "https://www.dwell.com", .pinned, personal, tile: 0xC9452E),
            make("Are.na — Reading list", "https://www.are.na", .pinned, personal, tile: 0x2B2B2B),
            make("Notion — Studio brief", "https://www.notion.so", .pinned, work, tile: 0x2B2B2B),
            kinfolk,
            make("Vitsœ — 620 Chair", "https://www.vitsoe.com/us/620", .today, personal, tile: 0x8E2C2C, idleHours: 1.2),
            make("Wikipedia — Hinge", "https://en.wikipedia.org/wiki/Hinge", .today, personal, tile: 0x6B6660, idleHours: 2.1),
            make("Noma — Reservations", "https://noma.dk", .today, personal, tile: 0x2F5D4A, idleHours: 2.93),
            make("GitHub", "https://github.com", .today, work, tile: 0x2B2B2B, idleHours: 0.5),
            make("Hacker News", "https://news.ycombinator.com", .today, work, tile: 0xC9452E, idleHours: 3),
        ]
        archive = []
        pairs = []
        folders = []
        linkRules = []
        savedWindows = [:]
        unclaimedWindow = WindowSnapshot(
            panes: [Pane(tabID: kinfolk.id, spaceID: personal.id)], focusedPaneIndex: 0, spineState: .sidebar,
            lastTabBySpace: [personal.id: kinfolk.id], shownPairID: nil
        )
    }
}

// MARK: - Private windows

extension Library {
    /// Opens a private window: a library of its own with one window on it. On iPhone it takes the
    /// place of the ordinary window `hostWindowID` names; elsewhere it gets a window of its own.
    @discardableResult
    func beginPrivateSession(hostedBy hostWindowID: UUID? = nil) -> PrivateSession {
        let session = PrivateSession(over: self, hostWindowID: hostWindowID)
        privateSessions.append(session)
        return session
    }

    /// Closes a private window for good: its tabs, their pages and its data store go, and nothing
    /// of it stays where an ordinary window could reach.
    func endPrivateSession(_ id: UUID) {
        guard let index = privateSessions.firstIndex(where: { $0.id == id }) else { return }
        let session = privateSessions.remove(at: index)
        session.library.closeEverything()
        #if DEBUG
        PrivateDebug.ended(session)
        #endif
    }

    /// A private window's library lets go of all it holds, ahead of being released itself.
    private func closeEverything() {
        guard isPrivate else { return }
        liveWindows.forEach { $0.dismissGlance() }
        tabs.map(\.id).forEach(close)
        recentlyClosed.removeAll()
        lastShelved.removeAll()
        archive.removeAll()
        engine.discardEverything()
        favicons.clear()
    }

    /// Takes the ordinary library's settings, as a private window's library.
    fileprivate func adopt(_ next: BrowserSettings) {
        guard isPrivate, next != settings else { return }
        let blockingChanged = next.blocksTrackers != settings.blocksTrackers
        settings = next
        if blockingChanged { engine.setContentBlocking(next.blocksTrackers, reloading: Array(shownTabIDs)) }
    }
}

// MARK: - Sync

extension Library {
    /// Takes what sync merged: Spaces, Pinned folders, Essentials, Pinned and history as every device
    /// now has them. Today tabs are this device's own and stay, unless their Space went.
    func adoptSynced(spaces synced: [SyncedSpace], folders syncedFolders: [SyncedFolder], tabs syncedTabs: [SyncedTab],
                     visits: [SyncedVisit], change: SyncChange) {
        let before = profilesByTab()
        defer { rebuildPages(changedSince: before) }
        // Profiles stay on this device, so each Space keeps its own across the rebuild, under
        // its new id if sync matched it to one already in iCloud.
        var keptProfiles = Dictionary(spaces.map { ($0.id, $0.profileID) }, uniquingKeysWith: { a, _ in a })
        for (old, new) in change.remappedSpaces {
            if let kept = keptProfiles[old] { keptProfiles.updateValue(kept, forKey: new) }
        }
        followRemaps(spaces: change.remappedSpaces, tabs: change.remappedTabs, folders: change.remappedFolders)

        // A Space list can't go empty; a device always keeps one.
        if !synced.isEmpty {
            let next = synced.map {
                Space(id: $0.id, name: $0.name, emoji: $0.emoji, binding: SpaceBinding(rawValue: $0.binding) ?? .graphite,
                      profileID: keptProfiles[$0.id] ?? nil)
            }
            if next != spaces { spaces = next }
        }
        let spaceIDs = Set(spaces.map(\.id))

        let existing = Dictionary(tabs.map { ($0.id, $0) }, uniquingKeysWith: { a, _ in a })
        let kept: [BrowserTab] = syncedTabs.compactMap { synced in
            if synced.tier == .pinned, synced.spaceID.map(spaceIDs.contains) != true { return nil }
            var tab = existing[synced.id] ?? BrowserTab(id: synced.id, url: synced.url, title: synced.title, tier: .today, spaceID: nil)
            tab.url = synced.url
            tab.tier = synced.tier == .essential ? .essential : .pinned
            tab.spaceID = synced.tier == .essential ? nil : synced.spaceID
            // The page's own title, once it has loaded here, beats the one it was kept with.
            if tab.title.isEmpty { tab.title = synced.title }
            // A name of the person's own travels with the tab, and so does clearing it.
            tab.customTitle = synced.customTitle
            tab.folderID = synced.tier == .pinned ? synced.folderID : nil
            tab.tileHex = synced.tileHex ?? tab.tileHex
            tab.glyph = synced.glyph ?? tab.glyph
            return tab
        }
        let keptIDs = Set(kept.map(\.id))
        let gone = tabs.filter { $0.tier != .today && !keptIDs.contains($0.id) }
        let next = kept.filter { $0.tier == .essential } + kept.filter { $0.tier == .pinned }
            + tabs.filter { $0.tier == .today && !keptIDs.contains($0.id) }
        if next != tabs { tabs = next }
        for tab in gone {
            pairs.removeAll { $0.tabIDs.contains(tab.id) }
            engine.discard(tab.id)
            runtime[tab.id] = nil
            forgetReader(tab.id)
            extensions.tabClosed(tab.id)
        }
        for tab in kept where existing[tab.id] == nil { extensions.tabOpened(tab.id) }

        // A Space deleted elsewhere: windows in it step to the first, and its Today tabs shelve,
        // as they would had it been deleted here.
        if let fallback = spaces.first?.id {
            for window in liveWindows where window.panes.contains(where: { !spaceIDs.contains($0.spaceID) }) {
                window.switchSpace(to: fallback)
            }
            tabs.filter { $0.tier == .today && $0.spaceID.map { !spaceIDs.contains($0) } == true }.forEach { shelve($0) }
        }

        // Folders as every device has them; open or shut in the Sidebar stays this device's habit.
        // Sync settles deletes and loops. A tab or folder can still point at a folder or tab that
        // comes in a later batch, so references aren't cleared here: the Spine reads around one
        // that doesn't stand, listing the tab at the top and the folder after the tabs.
        let wasOpen = Set(folders.filter(\.isOpen).map(\.id))
        let nextFolders = syncedFolders.map {
            TabFolder(id: $0.id, name: $0.name.isEmpty ? TabFolder.untitled : $0.name, spaceID: $0.spaceID,
                      parentID: $0.parentID, beforeTabID: $0.beforeTabID, isOpen: wasOpen.contains($0.id))
        }
        if nextFolders != folders { folders = nextFolders }
        // Rules stay here, but one whose Space went elsewhere goes with it.
        tidyLinkRules()

        let merged = visits.map {
            Visit(url: $0.url, title: $0.title, spaceID: $0.spaceID, visitCount: $0.visitCount,
                  firstVisitedAt: $0.firstVisitedAt, lastVisitedAt: $0.lastVisitedAt, recentVisits: $0.recentVisits)
        }
        if merged != history.visits {
            history.replace(with: merged)
            scheduleHistorySave()
        }
        reconcileWindows()
        scheduleSave()
    }

    /// Sync matched Spaces, folders and tabs this device made before it first synced to ones already
    /// in iCloud. Everything that pointed at the old ids points at the new ones.
    private func followRemaps(spaces spaceMap: [UUID: UUID], tabs tabMap: [UUID: UUID], folders folderMap: [UUID: UUID]) {
        guard !spaceMap.isEmpty || !tabMap.isEmpty || !folderMap.isEmpty else { return }
        for i in tabs.indices {
            if let spaceID = tabs[i].spaceID, let to = spaceMap[spaceID] { tabs[i].spaceID = to }
            if let folderID = tabs[i].folderID, let to = folderMap[folderID] { tabs[i].folderID = to }
        }
        for i in archive.indices {
            if let spaceID = archive[i].spaceID, let to = spaceMap[spaceID] { archive[i].spaceID = to }
        }
        for i in folders.indices {
            if let to = spaceMap[folders[i].spaceID] { folders[i].spaceID = to }
            if let anchor = folders[i].beforeTabID, let to = tabMap[anchor] { folders[i].beforeTabID = to }
            if let parentID = folders[i].parentID, let to = folderMap[parentID] { folders[i].parentID = to }
        }
        // A matched folder takes over its twin's id, open or shut as it was here.
        for (old, new) in folderMap where folder(id: new) == nil {
            if let i = folders.firstIndex(where: { $0.id == old }) { folders[i].id = new }
        }
        folders.removeAll { folderMap[$0.id] != nil }
        for i in linkRules.indices {
            if let to = spaceMap[linkRules[i].spaceID] { linkRules[i].spaceID = to }
        }
        // A matched tab takes over its twin's place: the twin goes, its page and Pair follow the new id.
        for (old, new) in tabMap where tab(id: new) == nil {
            if let i = tabs.firstIndex(where: { $0.id == old }) {
                engine.discard(old)
                runtime[old] = nil
                forgetReader(old)
                tabs[i].id = new
            }
        }
        tabs.removeAll { tabMap[$0.id] != nil }
        pairs = pairs.map { pair in
            var pair = pair
            pair.tabIDs = pair.tabIDs.map { tabMap[$0] ?? $0 }
            return pair
        }
        pairs = validPairs(pairs)
        liveWindows.forEach { $0.remap(spaces: spaceMap, tabs: tabMap, folders: folderMap) }
        savedWindows = savedWindows.mapValues { $0.remapped(spaces: spaceMap, tabs: tabMap) }
        unclaimedWindow = unclaimedWindow?.remapped(spaces: spaceMap, tabs: tabMap)
    }
}

extension WindowSnapshot {
    func remapped(spaces: [UUID: UUID], tabs: [UUID: UUID]) -> WindowSnapshot {
        var copy = self
        copy.panes = panes.map { pane in
            var pane = pane
            pane.spaceID = spaces[pane.spaceID] ?? pane.spaceID
            pane.tabID = pane.tabID.map { tabs[$0] ?? $0 }
            return pane
        }
        copy.lastTabBySpace = Dictionary(
            lastTabBySpace.map { (spaces[$0.key] ?? $0.key, tabs[$0.value] ?? $0.value) }, uniquingKeysWith: { a, _ in a }
        )
        return copy
    }
}

private struct WeakWindow {
    weak var store: BrowserStore?
}

/// One window's place in the library: which tabs it shows, its Spine, its Pair.
struct WindowSnapshot: Codable {
    var panes: [Pane]
    var focusedPaneIndex: Int
    var spineState: SpineState
    var lastTabBySpace: [UUID: UUID]
    var shownPairID: UUID?
    var savedAt = Date()
    /// A window opened just now, which starts on a new tab with the command bar up. Never saved true.
    var isFresh = false

    private enum CodingKeys: String, CodingKey {
        case panes, focusedPaneIndex, spineState, lastTabBySpace, shownPairID, savedAt
    }

    init(panes: [Pane], focusedPaneIndex: Int, spineState: SpineState, lastTabBySpace: [UUID: UUID],
         shownPairID: UUID?, isFresh: Bool = false) {
        self.panes = panes
        self.focusedPaneIndex = focusedPaneIndex
        self.spineState = spineState
        self.lastTabBySpace = lastTabBySpace
        self.shownPairID = shownPairID
        self.isFresh = isFresh
    }

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        panes = c.decodeLossy([Pane].self, forKey: .panes) ?? []
        focusedPaneIndex = try c.decode(Int.self, forKey: .focusedPaneIndex)
        spineState = try c.decode(SpineState.self, forKey: .spineState)
        lastTabBySpace = try c.decode([UUID: UUID].self, forKey: .lastTabBySpace)
        shownPairID = try c.decodeIfPresent(UUID.self, forKey: .shownPairID)
        savedAt = try c.decodeIfPresent(Date.self, forKey: .savedAt) ?? .now
    }

    func encode(to encoder: Encoder) throws {
        var c = encoder.container(keyedBy: CodingKeys.self)
        try c.encode(panes, forKey: .panes)
        try c.encode(focusedPaneIndex, forKey: .focusedPaneIndex)
        try c.encode(spineState, forKey: .spineState)
        try c.encode(lastTabBySpace, forKey: .lastTabBySpace)
        try c.encodeIfPresent(shownPairID, forKey: .shownPairID)
        try c.encode(savedAt, forKey: .savedAt)
    }
}

struct Snapshot: Codable {
    var spaces: [Space]
    var tabs: [BrowserTab]
    var archive: [ArchivedTab]
    /// The most recent window's state, kept so a build from before windows still opens.
    var panes: [Pane]
    var focusedPaneIndex: Int
    var spineState: SpineState
    var archiveAfterHours: Double?
    var lastTabBySpace: [UUID: UUID]
    /// Optional so state saved before Settings existed still loads.
    var settings: BrowserSettings?
    /// Optional so state saved before Pairs were kept still loads.
    var pairs: [TabPair]?
    var shownPairID: UUID?
    /// Every window's state, by window. Optional so state saved before windows still loads.
    var windows: [UUID: WindowSnapshot]?
    /// Optional so state saved before folders still loads.
    var folders: [TabFolder]?
    /// Optional so state saved before link rules still loads.
    var linkRules: [LinkRule]?
    /// Optional so state saved before profiles still loads.
    var profiles: [Profile]?
}

/// Local-only state: one JSON file in Application Support. No accounts, no telemetry.
enum Persistence {
    private static var fileURL: URL? {
        guard let base = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask).first else {
            return nil
        }
        return base.appendingPathComponent(DebugFlags.dataFolder, isDirectory: true).appendingPathComponent("state.json")
    }

    static func load() -> Snapshot? {
        guard let url = fileURL, let data = try? Data(contentsOf: url) else { return nil }
        return decodeKeepingCopy(Snapshot.self, from: data, at: url) { $0.spaces.isEmpty }
    }

    static func save(_ snapshot: Snapshot) {
        guard let url = fileURL, let data = try? JSONEncoder().encode(snapshot) else { return }
        try? FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
        try? data.write(to: url, options: .atomic)
    }
}

/// Decodes a saved file. When the decode fails, comes back empty, or had to drop or replace
/// anything, the file is copied aside first, so the next save can't overwrite the only full copy.
func decodeKeepingCopy<T: Decodable>(
    _ type: T.Type, from data: Data, at url: URL, isEmpty: (T) -> Bool = { _ in false }
) -> T? {
    let tally = DecodeTally()
    let decoder = JSONDecoder()
    decoder.userInfo[DecodeTally.key] = tally
    let value = try? decoder.decode(T.self, from: data)
    if value == nil || value.map(isEmpty) == true || tally.losses > 0 {
        keepCopy(of: url)
    }
    return value
}

/// Copies `state.json` to `state.unreadable-20261206-142311.json` beside it.
private func keepCopy(of url: URL) {
    let stamp = Date.now.formatted(.verbatim(
        "\(year: .defaultDigits)\(month: .twoDigits)\(day: .twoDigits)-\(hour: .twoDigits(clock: .twentyFourHour, hourCycle: .zeroBased))\(minute: .twoDigits)\(second: .twoDigits)",
        timeZone: .current, calendar: Calendar(identifier: .gregorian)
    ))
    let name = "\(url.deletingPathExtension().lastPathComponent).unreadable-\(stamp).\(url.pathExtension)"
    let copy = url.deletingLastPathComponent().appendingPathComponent(name)
    try? FileManager.default.copyItem(at: url, to: copy)
}

// Each list decodes record by record and each value on its own, so a record or case this build
// can't read drops alone. Lives in an extension so the memberwise init stays.
extension Snapshot {
    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        spaces = c.decodeLossy([Space].self, forKey: .spaces) ?? []
        tabs = c.decodeLossy([BrowserTab].self, forKey: .tabs) ?? []
        archive = c.decodeLossy([ArchivedTab].self, forKey: .archive) ?? []
        panes = c.decodeLossy([Pane].self, forKey: .panes) ?? []
        focusedPaneIndex = c.decodeNoting(Int.self, forKey: .focusedPaneIndex) ?? 0
        spineState = c.decodeNoting(SpineState.self, forKey: .spineState) ?? .sidebar
        archiveAfterHours = c.decodeNoting(Double.self, forKey: .archiveAfterHours)
        lastTabBySpace = c.decodeNoting([UUID: UUID].self, forKey: .lastTabBySpace) ?? [:]
        settings = c.decodeNoting(BrowserSettings.self, forKey: .settings)
        pairs = c.decodeLossy([TabPair].self, forKey: .pairs)
        shownPairID = c.decodeNoting(UUID.self, forKey: .shownPairID)
        windows = c.decodeNoting([UUID: WindowSnapshot].self, forKey: .windows)
        folders = c.decodeLossy([TabFolder].self, forKey: .folders)
        linkRules = c.decodeLossy([LinkRule].self, forKey: .linkRules)
        profiles = c.decodeLossy([Profile].self, forKey: .profiles)
    }
}
