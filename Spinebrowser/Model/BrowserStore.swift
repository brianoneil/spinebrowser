import Foundation
import Observation

/// One window's place in the library: its panes, its Spine, its Pair, its open sheets.
/// Spaces, tabs and Pairs themselves live in the shared `Library`; views read them through here,
/// so no tab state lives in a view and no view needs to know which window it's in.
@MainActor
@Observable
final class BrowserStore {
    let id: UUID
    let library: Library

    private(set) var panes: [Pane] = [] {
        didSet {
            // A window coming back doesn't claim its tabs until the library knows it, so it yields
            // to the window already showing them.
            // A choice belongs to the page and Space where it was requested.
            if isChoosingPair, panes != oldValue { isCommandBarOpen = false }
            guard panes.map(\.tabID) != oldValue.map(\.tabID) else { return }
            // A Glance belongs to the pages it was opened over. Change them and it goes.
            if glance != nil { dismissGlance() }
            guard isRegistered else { return }
            library.window(self, shows: shownTabIDs)
            tellExtensions()
        }
    }
    /// Set once the library has settled what this window may show.
    @ObservationIgnored var isRegistered = false
    private(set) var focusedPaneIndex = 0 {
        didSet { if focusedPaneIndex != oldValue { tellExtensions() } }
    }

    /// Extensions follow the tab in front.
    private func tellExtensions() {
        guard isRegistered, !panes.isEmpty else { return }
        library.extensions.window(id, focuses: focusedPane.tabID)
    }
    private(set) var spineState: SpineState = .sidebar
    /// The Pair on screen. Set exactly when two windows show, and their tabs match it.
    private(set) var shownPairID: UUID?

    private enum CommandMode { case browse, choosePair }
    private var commandMode: CommandMode?
    var isChoosingPair: Bool { commandMode == .choosePair }
    var isCommandBarOpen: Bool {
        get { commandMode != nil }
        set { commandMode = newValue ? .browse : nil }
    }
    /// A link peeked at over the other window. One at a time.
    private(set) var glance: Glance?
    /// The window can show two pages side by side. The cover and narrow iPad windows can't.
    var hasRoomForPair = true
    /// The window is wide enough for the Spine beside the page. Below that the Spine button pulls
    /// the Sidebar over the page instead.
    var hasRoomForSpine = true
    var isSidebarOverlayOpen = false
    /// The folder whose card is out beside the strip. One at a time.
    private(set) var openFolderID: UUID?
    /// The folder being named in place, in the Sidebar or at the head of its card.
    private(set) var renamingFolderID: UUID?
    /// What's been typed for it so far. Kept here, not in the field, so the name survives the
    /// field leaving the screen: a card put away mid-word still keeps what was typed.
    var folderNameDraft = ""
    /// The tab being named in place: a row in the Sidebar, or in a folder's card.
    private(set) var renamingTabID: UUID?
    /// What's been typed for it so far. Kept here for the same reason as the folder's.
    var tabNameDraft = ""
    /// What the field began with, so a name left as it was isn't kept as a custom name.
    @ObservationIgnored private var tabNameStart = ""
    /// How many tabs each folder has taken in, so its mark can nod as one lands.
    private(set) var folderArrivals: [UUID: Int] = [:]
    /// How many times each bookmarklet has run here, so its icon can pulse. Set by `runBookmarklet`.
    var bookmarkletRuns: [UUID: Int] = [:]
    /// What the address says for a moment after a link is copied. Set by `copyLink`.
    var copyNotice: CopyNotice?
    /// Bumps each time a line lands where it was dropped in Pinned or Essentials, for a light tap.
    private(set) var landings = 0
    var isArchiveOpen = false
    /// The History view: every page visited, by day.
    var isHistoryOpen = false
    var isDownloadsOpen = false
    /// The space being named and bound, if its sheet is up.
    var editingSpaceID: UUID?
    var isSettingsOpen = false {
        didSet { if !isSettingsOpen { opensExtensionSettings = false } }
    }
    private(set) var opensExtensionSettings = false

    func manageExtensions() {
        opensExtensionSettings = true
        isSettingsOpen = true
    }
    /// The sheet that brings in Spaces, tabs and history from Arc.
    var isImportOpen = false
    /// The Mac's find bar, and what's in it.
    var isFindOpen = false
    var findText = ""
    /// The URL pill recedes while you read down a page, or when left alone, and comes back on summon.
    private(set) var isAddressHidden = false {
        didSet { isAddressHidden ? addressFade?.cancel() : scheduleAddressFade() }
    }

    /// With "Hide controls while reading" on, the controls have been swiped off the edge. Like a hidden
    /// Spine, they stay put until they're pulled back in.
    private(set) var isColumnTucked = false
    /// One page is running under the system's controls, with the app's own glass in their place: the
    /// Duo's column, open or closed, or another phone's top and bottom bars.
    private(set) var columnRunsUnder = false
    /// The system lays its controls out as a column on the right, as on the Duo. Other phones use bars.
    var hasSystemColumn = true

    @ObservationIgnored private var lastTabBySpace: [UUID: UUID] = [:]
    @ObservationIgnored private var lastStrip: SpineState = .spines
    @ObservationIgnored private var spineBeforePair: SpineState?
    /// The Sidebar a window narrower than the Sidebar needs gave up, to come back when it widens.
    @ObservationIgnored private var spineBeforeNarrow: SpineState?
    @ObservationIgnored private var addressFade: Task<Void, Never>?
    /// A fresh window raises the command bar once it settles. A link arriving first calls it off.
    @ObservationIgnored private var freshPrompt: Task<Void, Never>?

    init(library: Library, id: UUID, state: WindowSnapshot) {
        self.library = library
        self.id = id
        apply(state)
        scheduleAddressFade()
    }

    // MARK: Shared state, read through the window

    var spaces: [Space] { library.spaces }
    var tabs: [BrowserTab] { library.tabs }
    var archive: [ArchivedTab] { library.archive }
    var pairs: [TabPair] { library.pairs }
    var settings: BrowserSettings { library.settings }
    var archiveAfterHours: Double? { library.archiveAfterHours }
    var runtime: [UUID: TabRuntime] { library.runtime }
    var webGeneration: Int { library.webGeneration }
    var drag: DragCargo? { library.drag }
    var engine: WebEngine { library.engine }
    var favicons: FaviconStore { library.favicons }

    func tab(id: UUID) -> BrowserTab? { library.tab(id: id) }
    func space(id: UUID?) -> Space? { library.space(id: id) }
    var essentials: [BrowserTab] { library.essentials }
    func pinned(in spaceID: UUID) -> [BrowserTab] { library.pinned(in: spaceID) }
    func today(in spaceID: UUID) -> [BrowserTab] { library.today(in: spaceID) }
    func currentURL(for tab: BrowserTab) -> URL? { library.currentURL(for: tab) }
    func pair(id: UUID?) -> TabPair? { library.pair(id: id) }
    func pair(containing tabID: UUID) -> TabPair? { library.pair(containing: tabID) }
    func spineEntries(in spaceID: UUID) -> (pinned: [SpineEntry], today: [SpineEntry]) {
        library.spineEntries(in: spaceID)
    }
    var folders: [TabFolder] { library.folders }
    func folder(id: UUID?) -> TabFolder? { library.folder(id: id) }
    func entries(in folder: TabFolder) -> [SpineEntry] { library.pinnedEntries(in: folder.spaceID, folder: folder.id) }
    func tabs(in folder: TabFolder) -> [BrowserTab] { library.tabs(inFolder: folder.id) }

    // MARK: Lookups

    var isPair: Bool { panes.count == 2 }
    var focusedPane: Pane { panes[min(focusedPaneIndex, panes.count - 1)] }
    var activeSpace: Space { space(id: focusedPane.spaceID) ?? spaces[0] }
    var focusedTab: BrowserTab? { focusedPane.tabID.flatMap(tab(id:)) }
    var focusedRuntime: TabRuntime { focusedPane.tabID.flatMap { runtime[$0] } ?? TabRuntime() }
    var shownTabIDs: [UUID] { panes.compactMap(\.tabID) }

    /// Which pane shows this tab, if any.
    func paneIndex(showing tabID: UUID) -> Int? { panes.firstIndex { $0.tabID == tabID } }

    /// The Space a tab's page belongs to in this window: its pane's Space when shown, otherwise
    /// the tab's own, or the focused Space for an Essential.
    func spaceID(showing tabID: UUID) -> UUID? {
        if let index = paneIndex(showing: tabID) { return panes[index].spaceID }
        return tab(id: tabID)?.spaceID ?? focusedPane.spaceID
    }

    var shownPair: TabPair? { pair(id: shownPairID) }

    /// A waiting Pair has no selected side, even when another Pair is on screen.
    func focusedSide(of pair: TabPair) -> Int? {
        shownPairID == pair.id ? focusedPaneIndex : nil
    }

    /// Where the divider of the Pair on screen rests, as a share of the page row. Nil is the middle,
    /// which on the Duo is the fold.
    var pairSplit: Double? { shownPair?.split }

    // MARK: Selection

    /// Shows a tab. A tab in a Pair brings its Pair; any other tab leaves the Pair on screen,
    /// which waits in the Spine as it was. A tab another window shows moves here.
    func select(_ tabID: UUID) {
        guard let tab = tab(id: tabID) else { return }
        if renamingTabID != tabID { endRenamingTab() }
        // A bookmarklet runs on the page in front. It never takes a window.
        if tab.isBookmarklet {
            runBookmarklet(tab)
            return
        }
        if let pair = pair(containing: tabID) {
            if shownPairID == pair.id {
                focusedPaneIndex = pair.tabIDs.firstIndex(of: tabID) ?? focusedPaneIndex
            } else {
                shownTabIDs.forEach(library.touch)
                show(pair, focusing: tabID)
            }
        } else if isPair {
            shownTabIDs.forEach(library.touch)
            showSingle(tabID, spaceID: tab.spaceID ?? focusedPane.spaceID)
        } else {
            if let leaving = panes[0].tabID, leaving != tabID { library.touch(leaving) }
            var pane = panes[0]
            pane.tabID = tabID
            if let spaceID = tab.spaceID { pane.spaceID = spaceID }
            panes[0] = pane
        }
        library.touch(tabID)
        if let spaceID = tab.spaceID { lastTabBySpace[spaceID] = tabID }
        isSidebarOverlayOpen = false
        // A pick from a folder's card puts the card away.
        openFolderID = nil
        isAddressHidden = false
        library.windowBecameActive(id)
        library.scheduleSave()
    }

    /// Puts a tab in one window of the Pair on screen. The tab it replaces steps out of the Pair
    /// and stays in the Spine. With no Pair on screen this is a plain select.
    func place(_ tabID: UUID, inPane index: Int) {
        guard !isBookmarklet(tabID) else { return }
        guard let shown = shownPair, shown.tabIDs.indices.contains(index), let tab = tab(id: tabID) else {
            select(tabID)
            return
        }
        if renamingTabID != tabID { endRenamingTab() }
        if shown.tabIDs[index] == tabID {
            focus(pane: index)
            return
        }
        if shown.tabIDs.contains(tabID) {
            // It's the window across: the two trade sides.
            swapPair()
            focusedPaneIndex = index
            return
        }
        // A tab can only belong to one Pair, so the one it came from comes apart.
        if let previous = pair(containing: tabID) { library.removePair(previous.id) }
        library.touch(shown.tabIDs[index])
        library.updatePair(shown.id) { $0.tabIDs[index] = tabID }
        var pane = panes[index]
        pane.tabID = tabID
        if let spaceID = tab.spaceID { pane.spaceID = spaceID }
        panes[index] = pane
        focusedPaneIndex = index
        library.touch(tabID)
        if let spaceID = tab.spaceID { lastTabBySpace[spaceID] = tabID }
        isSidebarOverlayOpen = false
        library.scheduleSave()
    }

    /// Two windows, one per tab of the Pair.
    private func show(_ pair: TabPair, focusing tabID: UUID?) {
        let wasPair = isPair
        let fallbackSpace = focusedPane.spaceID
        shownPairID = pair.id
        focusedPaneIndex = tabID.flatMap { pair.tabIDs.firstIndex(of: $0) } ?? 1
        panes = pair.tabIDs.map { Pane(tabID: $0, spaceID: tab(id: $0)?.spaceID ?? fallbackSpace) }
        pair.tabIDs.forEach(library.touch)
        if !wasPair, spineState == .sidebar || spineState == .spines {
            // The Spine drops to the Rail so both pages have room.
            spineBeforePair = spineState
            spineState = .rail
        }
    }

    /// One window. Whatever Pair was on screen stays in the Spine.
    private func showSingle(_ tabID: UUID?, spaceID: UUID) {
        let wasPair = isPair
        shownPairID = nil
        focusedPaneIndex = 0
        panes = [Pane(tabID: tabID, spaceID: spaceID)]
        guard wasPair else { return }
        isSidebarOverlayOpen = false
        isAddressHidden = false
        if let restore = spineBeforePair {
            spineState = restore
            spineBeforePair = nil
        }
    }

    func focus(pane index: Int) {
        library.windowBecameActive(id)
        guard panes.indices.contains(index), focusedPaneIndex != index else { return }
        focusedPaneIndex = index
        library.scheduleSave()
    }

    /// Moves focus to the other window of the Pair.
    func focusOtherPane() {
        guard isPair else { return }
        focus(pane: 1 - focusedPaneIndex)
    }

    // MARK: Other windows

    /// Another window took these tabs. Whatever showed them here falls back to the most recent tab
    /// that isn't on screen anywhere.
    func release(_ taken: Set<UUID>) {
        guard shownTabIDs.contains(where: taken.contains) else { return }
        if isPair {
            showSingle(nil, spaceID: focusedPane.spaceID)
        } else {
            var pane = panes[0]
            pane.tabID = nil
            panes[0] = pane
        }
        if let next = promotedTab(for: 0) { select(next.id) }
    }

    /// After a shared change, makes sure what this window shows still exists: a closed tab gives way,
    /// a Pair taken apart leaves the focused window's tab.
    func reconcile() {
        if let pairID = shownPairID {
            if let pair = pair(id: pairID), pair.tabIDs.allSatisfy({ tab(id: $0) != nil }) {
                if pair.tabIDs != shownTabIDs {
                    panes = pair.tabIDs.map { tabID in
                        panes.first { $0.tabID == tabID } ?? Pane(tabID: tabID, spaceID: tab(id: tabID)?.spaceID ?? focusedPane.spaceID)
                    }
                }
            } else {
                let survivors = panes.filter { $0.tabID.flatMap(tab(id:)) != nil }
                let kept = survivors.first { $0.id == focusedPane.id } ?? survivors.first
                showSingle(kept?.tabID, spaceID: kept?.spaceID ?? focusedPane.spaceID)
            }
        }
        if !isPair, let tabID = panes[0].tabID, tab(id: tabID) == nil {
            var pane = panes[0]
            pane.tabID = nil
            panes[0] = pane
            if let next = promotedTab(for: 0) { select(next.id) }
        }
        lastTabBySpace = lastTabBySpace.filter { tab(id: $0.value) != nil }
        if let openFolderID, folder(id: openFolderID)?.spaceID != focusedPane.spaceID { self.openFolderID = nil }
        if let renamingFolderID, folder(id: renamingFolderID) == nil { self.renamingFolderID = nil }
        if let renamingTabID, tab(id: renamingTabID) == nil { self.renamingTabID = nil }
    }

    /// Sync matched a Space, folder or tab this device made to one already in iCloud. The window follows.
    func remap(spaces: [UUID: UUID], tabs: [UUID: UUID], folders: [UUID: UUID] = [:]) {
        guard !spaces.isEmpty || !tabs.isEmpty || !folders.isEmpty else { return }
        if let open = openFolderID, let to = folders[open] { openFolderID = to }
        if let renaming = renamingFolderID, let to = folders[renaming] { renamingFolderID = to }
        let moved = panes.map { pane in
            var pane = pane
            pane.spaceID = spaces[pane.spaceID] ?? pane.spaceID
            pane.tabID = pane.tabID.map { tabs[$0] ?? $0 }
            return pane
        }
        if moved != panes { panes = moved }
        lastTabBySpace = Dictionary(
            lastTabBySpace.map { (spaces[$0.key] ?? $0.key, tabs[$0.value] ?? $0.value) }, uniquingKeysWith: { a, _ in a }
        )
    }

    /// A tab moved to another space. The Pair keeps its tab, in the new space; a single page gives way.
    func tabMoved(_ tabID: UUID, to spaceID: UUID) {
        guard let index = paneIndex(showing: tabID) else { return }
        if isPair {
            panes[index].spaceID = spaceID
        } else {
            var pane = panes[0]
            pane.tabID = nil
            panes[0] = pane
            if let next = promotedTab(for: 0) { select(next.id) }
        }
    }

    // MARK: Spaces

    /// Changing space leaves the Pair on screen and picks up where that space was left, Pair and all.
    func switchSpace(to spaceID: UUID) {
        guard space(id: spaceID) != nil, focusedPane.spaceID != spaceID else { return }
        openFolderID = nil
        endRenaming()
        endRenamingTab()
        shownTabIDs.forEach(library.touch)
        let remembered = lastTabBySpace[spaceID].flatMap(tab(id:))
        let candidate = remembered ?? today(in: spaceID).first ?? pinned(in: spaceID).first { !$0.isBookmarklet }
        if isPair {
            showSingle(nil, spaceID: spaceID)
        } else {
            panes[0] = Pane(tabID: nil, spaceID: spaceID)
        }
        if let candidate { select(candidate.id) }
        library.scheduleSave()
    }

    /// Makes a space and opens it, ready to be named.
    func newSpace() {
        guard let space = library.addSpace(name: "New space", emoji: "✳️") else { return }
        switchSpace(to: space.id)
        editingSpaceID = space.id
    }

    func editSpace(_ spaceID: UUID? = nil) {
        editingSpaceID = spaceID ?? activeSpace.id
    }

    func stepSpace(by delta: Int) {
        guard let current = spaces.firstIndex(where: { $0.id == focusedPane.spaceID }) else { return }
        let next = current + delta
        guard spaces.indices.contains(next) else { return }
        switchSpace(to: spaces[next].id)
    }

    /// The space at this place in the order, counting from zero.
    func switchSpace(at index: Int) {
        guard spaces.indices.contains(index) else { return }
        switchSpace(to: spaces[index].id)
    }

    // MARK: Tabs

    /// A new tab shows on its own, leaving any Pair on screen. Given a window of the Pair, it goes
    /// into the Pair there instead.
    @discardableResult
    func newTab(url: URL? = nil, title: String = "", inPane requested: Int? = nil) -> BrowserTab {
        let index = min(requested ?? focusedPaneIndex, panes.count - 1)
        let tab = library.insertTab(url: url, title: title, spaceID: panes[index].spaceID)
        if let requested, isPair {
            place(tab.id, inPane: requested)
        } else {
            select(tab.id)
        }
        if url == nil { isCommandBarOpen = true }
        return tab
    }

    /// A window opened just now starts on a new tab, ready to type.
    func startFresh() {
        newTab()
        // The keyboard waits for the window to finish opening, rather than rise mid-animation.
        isCommandBarOpen = false
        freshPrompt = Task { [weak self] in
            try? await Task.sleep(for: .milliseconds(450))
            guard !Task.isCancelled else { return }
            self?.isCommandBarOpen = true
        }
    }

    /// A link handed over by another app. It gets a tab of its own, so the page you were on stays.
    /// A blank tab still waiting for an address takes it instead of being left behind empty.
    ///
    /// A rule that names a Space for the link takes the window there and opens it as a tab of that Space.
    /// Only links from outside come through here, so nothing a person does inside the browser is rerouted.
    func openIncoming(_ url: URL) {
        // Links from other apps never open in a private window: the window that got one hands it on.
        guard PrivateRules.takesIncomingLinks(isPrivate: isPrivate) else {
            ordinaryLibrary.activeWindow?.openIncoming(url)
            return
        }
        // On iPhone a private window may be covering this one. The link is this window's, so it
        // comes forward and the private window waits behind.
        privateWindowStepsBehind()
        freshPrompt?.cancel()
        freshPrompt = nil
        isCommandBarOpen = false
        let waiting = focusedTab.map { currentURL(for: $0) == nil } ?? false
        if let spaceID = library.space(forIncoming: url), !(waiting && spaceID == focusedPane.spaceID) {
            routeIncoming(url, to: spaceID)
        } else if let tab = focusedTab, currentURL(for: tab) == nil {
            open(url)
        } else if let existing = openTab(showing: url, besides: focusedTab?.id) {
            reuse(existing.id)
        } else {
            newTab(url: url)
        }
    }

    /// Opens a link as a new tab in the Space a rule named, and shows it. The tab is made first and
    /// remembered as that Space's tab, so switching there lands on it, not on whatever was open before.
    /// A Pair on screen stays where it is, as it does for any new tab.
    private func routeIncoming(_ url: URL, to spaceID: UUID) {
        // A blank tab waiting for an address would otherwise take the link; leaving the Space, it goes.
        let blank = focusedTab.flatMap { tab in
            currentURL(for: tab) == nil && tab.tier == .today && pair(containing: tab.id) == nil ? tab : nil
        }
        if let existing = library.existingTab(showing: url, in: spaceID, besides: blank?.id) {
            switchSpace(to: spaceID)
            select(existing.id)
            if let blank { close(blank.id) }
            return
        }
        let tab = library.insertTab(url: url, spaceID: spaceID)
        lastTabBySpace[spaceID] = tab.id
        switchSpace(to: spaceID)
        select(tab.id)
        if let blank { close(blank.id) }
    }

    /// Loads typed input in the focused tab, or in a fresh tab when nothing is focused.
    func navigate(_ text: String) {
        guard let url = settings.destination(for: text) else { return }
        open(url)
    }

    /// Goes to a URL. A page already open in this Space or an Essential comes forward instead of
    /// opening a copy. `forceNewTab` asks for a fresh tab when the page you're on has somewhere to
    /// stay; `reuseExisting` false keeps the old behavior for a search that happens to match a tab.
    func open(_ url: URL, forceNewTab: Bool = false, reuseExisting: Bool = true) {
        // A script address is never somewhere to go.
        guard !Bookmarklet.isScript(url) else { return }
        if reuseExisting, !forceNewTab, let existing = openTab(showing: url, besides: focusedTab?.id) {
            reuse(existing.id)
            return
        }
        if forceNewTab, let tab = focusedTab, currentURL(for: tab) != nil {
            newTab(url: url)
            return
        }
        if let tab = focusedTab {
            library.setURL(url, for: tab.id)
            engine.load(url, in: tab.id)
            library.touch(tab.id)
            library.scheduleSave()
        } else {
            newTab(url: url)
        }
    }

    /// Shows a tab that already has the page. A blank Today tab you were typing in goes when it
    /// would otherwise be left behind.
    func reuse(_ tabID: UUID) {
        guard tabID != focusedTab?.id else { return }
        if let focused = focusedTab, currentURL(for: focused) == nil, focused.tier == .today, !isPair {
            close(focused.id)
        }
        select(tabID)
    }

    /// Closing a tab in a Pair takes the Pair apart and leaves its partner on screen alone.
    /// Closing a tab on its own promotes the space's most recent tab.
    func close(_ tabID: UUID) {
        if renamingTabID == tabID { endRenamingTab(keeping: false) }
        if let spaceID = tab(id: tabID)?.spaceID, lastTabBySpace[spaceID] == tabID { lastTabBySpace[spaceID] = nil }
        library.close(tabID)
    }

    /// Closes the tab in the focused window.
    func closeFocusedTab() {
        guard let tabID = focusedPane.tabID else { return }
        close(tabID)
    }

    /// Closes both tabs of a Pair.
    func close(pair pairID: UUID) {
        guard let pair = pair(id: pairID) else { return }
        for tabID in pair.tabIDs { close(tabID) }
    }

    /// The pane's most recent tab that no window shows, and whose Pair partner no other window shows.
    private func promotedTab(for paneIndex: Int) -> BrowserTab? {
        let spaceID = panes[paneIndex].spaceID
        let shown = library.shownTabIDs
        return (today(in: spaceID) + pinned(in: spaceID))
            .filter { tab in
                guard !tab.isBookmarklet, !shown.contains(tab.id) else { return false }
                guard let pair = pair(containing: tab.id) else { return true }
                return !pair.tabIDs.contains(where: shown.contains)
            }
            .max { $0.lastActiveAt < $1.lastActiveAt }
    }

    func setTier(_ tier: TabTier, for tabID: UUID) {
        library.setTier(tier, for: tabID, spaceID: focusedPane.spaceID)
    }

    /// Pins the focused tab, or puts a pinned one back in Today.
    func togglePinFocused() {
        guard let tab = focusedTab, tab.tier != .essential else { return }
        setTier(tab.tier == .pinned ? .today : .pinned, for: tab.id)
    }

    func move(_ tabID: UUID, toSpace spaceID: UUID) {
        library.move(tabID, toSpace: spaceID)
    }

    /// The tabs in the order the Spine lists them in this window's space: Essentials, Pinned, Today.
    /// A Pair counts once, by the tab of it this window would show. A folder counts for the tabs
    /// it shows while it's open, and for none while it's closed.
    var orderedTabIDs: [UUID] {
        let spaceID = focusedPane.spaceID
        let entries = spineEntries(in: spaceID)
        func ids(_ list: [SpineEntry]) -> [UUID] {
            list.flatMap { entry -> [UUID] in
                switch entry {
                case .tab(let tab): [tab.id]
                case .pair(let pair): [pair.tabIDs[0]]
                case .folder(let folder): folder.isOpen ? ids(self.entries(in: folder)) : []
                }
            }
        }
        return essentials.map(\.id) + ids(entries.pinned) + ids(entries.today)
    }

    /// ⌘1 to ⌘8 pick a tab by place; ⌘9 always picks the last.
    func selectTab(at index: Int) {
        let ordered = orderedTabIDs
        guard !ordered.isEmpty else { return }
        select(index >= 8 ? ordered[ordered.count - 1] : ordered[min(index, ordered.count - 1)])
    }

    /// ⌃Tab and ⌃⇧Tab walk the Spine's order, wrapping at either end.
    func stepTab(by delta: Int) {
        // Stepping lands on pages. A bookmarklet would run, not show, and leave the step stuck.
        let ordered = orderedTabIDs.filter { !isBookmarklet($0) }
        guard !ordered.isEmpty else { return }
        let current = focusedPane.tabID.flatMap { id in
            ordered.firstIndex(of: id) ?? pair(containing: id).flatMap { ordered.firstIndex(of: $0.tabIDs[0]) }
        } ?? 0
        let next = (current + delta + ordered.count) % ordered.count
        select(ordered[next])
    }

    // MARK: The URL pill

    /// Scrolling hides or shows the pill, but only for the page on screen. The Pair has its own bars.
    func setAddressHidden(_ hidden: Bool, for tabID: UUID) {
        guard !isPair, focusedPane.tabID == tabID, isAddressHidden != hidden else { return }
        isAddressHidden = hidden
    }

    /// Swiped off or pulled back in. It only means something while the page runs under the column.
    func setColumnTucked(_ tucked: Bool) {
        guard isColumnTucked != tucked else { return }
        isColumnTucked = tucked
    }

    /// The layout reports when the page runs under the column, so the root view can hide the system's.
    func setColumnRunsUnder(_ under: Bool) {
        guard columnRunsUnder != under else { return }
        columnRunsUnder = under
    }

    func showAddress() {
        isAddressHidden = false
    }

    func hideAddress() {
        isAddressHidden = true
    }

    /// Left alone, the pill steps aside. It waits out a loading page or an open command bar.
    private func scheduleAddressFade() {
        addressFade?.cancel()
        addressFade = Task { [weak self] in
            try? await Task.sleep(for: .seconds(5))
            guard !Task.isCancelled, let self else { return }
            if isCommandBarOpen || focusedRuntime.isLoading || isPair {
                scheduleAddressFade()
            } else {
                isAddressHidden = true
            }
        }
    }

    // MARK: The Spine

    func setSpine(_ state: SpineState) {
        openFolderID = nil
        // The cover has no room for the Spine beside the page. Any width but Hidden means the
        // Sidebar slides in over it.
        guard hasRoomForSpine else {
            isSidebarOverlayOpen = state != .hidden
            return
        }
        if isPair, state == .sidebar || state == .spines {
            // The Pair keeps the Spine at the Rail; the full Sidebar comes in as an overlay.
            isSidebarOverlayOpen = true
            return
        }
        spineState = state
        if state == .spines || state == .rail { lastStrip = state }
        library.scheduleSave()
    }

    /// The Spine button cycles states. Without room for the Spine it pulls the Sidebar in and out.
    func cycleSpine() {
        guard hasRoomForSpine else {
            isSidebarOverlayOpen.toggle()
            return
        }
        if isPair {
            setSpine(spineState == .hidden ? .rail : .hidden)
            return
        }
        switch spineState {
        case .sidebar: setSpine(.spines)
        case .spines: setSpine(.rail)
        case .rail: setSpine(.hidden)
        case .hidden: setSpine(.sidebar)
        }
    }

    var preferredStrip: SpineState { isPair ? .rail : lastStrip }

    /// A window too narrow for the Sidebar shows Spines instead; widen it and the Sidebar returns.
    /// Neither change is saved, so the window keeps the choice you made.
    func fitSpine(roomForSidebar: Bool) {
        if !roomForSidebar, spineState == .sidebar {
            spineBeforeNarrow = .sidebar
            spineState = .spines
        } else if roomForSidebar, let restore = spineBeforeNarrow {
            spineBeforeNarrow = nil
            if spineState == .spines { spineState = restore }
        }
    }

    // MARK: The Pair

    func togglePair() {
        if isPair {
            isCommandBarOpen = false
            closePair()
        } else if isChoosingPair {
            isCommandBarOpen = false
        } else {
            freshPrompt?.cancel()
            dismissGlance()
            isSidebarOverlayOpen = false
            commandMode = .choosePair
        }
    }

    /// Leave other windows and saved Pairs intact. A blank page has its own New tab action.
    var pairCandidates: [BrowserTab] {
        let unavailable = library.shownTabIDs.union(pairs.flatMap(\.tabIDs))
        return tabs.filter {
            $0.spaceID == focusedPane.spaceID && $0.id != focusedPane.tabID &&
                $0.url != nil && !$0.isBookmarklet && !unavailable.contains($0.id)
        }
    }

    /// Recheck the choice in case another window took the tab while the picker was open.
    func choosePairPartner(_ tabID: UUID?) {
        guard isChoosingPair, !isPair else { return }
        if let tabID, !pairCandidates.contains(where: { $0.id == tabID }) { return }
        isCommandBarOpen = false
        let partner = tabID ?? library.insertTab(url: nil, spaceID: focusedPane.spaceID).id
        openPair(with: partner)
        if tabID == nil { isCommandBarOpen = true }
    }

    /// A menu, drop or picker has already identified both tabs.
    func openPair(with companion: UUID, onSide side: Int = 1) {
        guard !isPair, let current = panes.first, companion != current.tabID,
              let partner = tab(id: companion), !partner.isBookmarklet else { return }
        let anchor = current.tabID ?? library.insertTab(url: nil, spaceID: current.spaceID).id
        let pair = TabPair(tabIDs: side == 0 ? [companion, anchor] : [anchor, companion])
        library.addPair(pair)
        show(pair, focusing: companion)
        if let spaceID = partner.spaceID { lastTabBySpace[spaceID] = companion }
        library.scheduleSave()
    }

    /// Takes the Pair on screen apart. The kept window's tab stays on screen; both tabs stay in the Spine.
    func closePair(keeping keep: Int? = nil) {
        guard let shown = shownPair else { return }
        separate(shown.id, keeping: keep ?? focusedPaneIndex)
    }

    /// Takes a Pair apart into two ordinary tabs.
    func separate(_ pairID: UUID, keeping keep: Int? = nil) {
        guard pair(id: pairID) != nil else { return }
        if shownPairID == pairID {
            let kept = panes[min(keep ?? focusedPaneIndex, panes.count - 1)]
            showSingle(kept.tabID, spaceID: kept.spaceID)
        }
        library.removePair(pairID)
    }

    /// Trades sides. The divider keeps its place from each window's point of view.
    func swapPair() {
        guard isPair, let shownPairID else { return }
        library.updatePair(shownPairID) { pair in
            pair.tabIDs.reverse()
            pair.split = pair.split.map { 1 - $0 }
        }
        panes.swapAt(0, 1)
        focusedPaneIndex = 1 - focusedPaneIndex
        library.scheduleSave()
    }

    /// Trades sides for any Pair, on screen in any window or waiting in the Spine.
    func swapSides(of pairID: UUID) {
        library.swapSides(of: pairID)
    }

    /// Nil puts the divider back in the middle. Each Pair remembers its own.
    func setPairSplit(_ split: Double?) {
        guard let shownPairID, pairSplit != split else { return }
        library.updatePair(shownPairID) { $0.split = split }
    }

    /// Whether this Spine line is on its way to the archive.
    func isShelving(_ entry: SpineEntry) -> Bool {
        switch entry {
        case .tab(let tab): library.shelving.contains(tab.id)
        case .pair(let pair): pair.tabIDs.contains(where: library.shelving.contains)
        case .folder: false
        }
    }

    // MARK: Folders

    /// The strip is what the Spine shows, so a folder opens as a card beside it. In the Sidebar a
    /// folder opens in place.
    var showsStrip: Bool { hasRoomForSpine && (spineState == .spines || spineState == .rail) }

    /// Tap a folder in the strip: its card comes out, or goes back. Another folder's card gives way.
    func toggleFolderCard(_ folderID: UUID) {
        if openFolderID == folderID {
            closeFolderCard()
        } else if folder(id: folderID) != nil {
            endRenaming()
            endRenamingTab()
            openFolderID = folderID
        }
    }

    func openFolderCard(_ folderID: UUID) {
        guard folder(id: folderID) != nil, openFolderID != folderID else { return }
        openFolderID = folderID
    }

    func closeFolderCard() {
        guard openFolderID != nil else { return }
        openFolderID = nil
        endRenaming()
        endRenamingTab()
    }

    /// Opens or closes a folder where it sits: in the Sidebar, or as a subfolder in a card.
    func setFolder(_ folderID: UUID, open: Bool) {
        library.updateFolder(folderID) { $0.isOpen = open }
    }

    /// A new folder, ready to be named. Given a tab, it takes the tab's place and files it.
    func newFolder(holding tabID: UUID? = nil, in parentID: UUID? = nil) {
        let held = tabID.flatMap(tab(id:))
        let spaceID = folder(id: parentID)?.spaceID ?? held?.spaceID ?? focusedPane.spaceID
        // Where the tab sat, when it's already in Pinned; after everything otherwise.
        let parent = parentID ?? held.flatMap(library.home(of:))
        let anchor = held.flatMap { $0.tier == .pinned && $0.spaceID == spaceID ? $0.id : nil }
        let folder = library.addFolder(spaceID: spaceID, parentID: parent, beforeTabID: anchor)
        if let tabID { library.file(tabID, in: folder.id) }
        library.updateFolder(folder.id) { $0.isOpen = true }
        if let parent { library.updateFolder(parent) { $0.isOpen = true } }
        // In the strip there's nowhere to type a name, so the card comes out for it: the new
        // folder's own at the top of Pinned, the one it sits in otherwise.
        if showsStrip, !isSidebarOverlayOpen {
            openFolderID = parent.flatMap { library.folderPath(ofFolder: $0).first } ?? folder.id
        }
        folderNameDraft = folder.name
        renamingFolderID = folder.id
    }

    /// Names a folder in place. The folders above it open so its row is there to type in, and from
    /// the strip its card comes out.
    func beginRenaming(_ folderID: UUID) {
        let path = library.folderPath(ofFolder: folderID)
        guard let top = path.first else { return }
        let inStrip = showsStrip && !isSidebarOverlayOpen
        // The card always lists its own folder, so only the ones between need opening.
        for id in path.dropLast().dropFirst(inStrip ? 1 : 0) { setFolder(id, open: true) }
        if inStrip { openFolderID = top }
        endRenaming()
        folderNameDraft = folder(id: folderID)?.name ?? ""
        renamingFolderID = folderID
    }

    /// Ends naming. What was typed is kept unless it's called off; a name left empty keeps the old one.
    func endRenaming(keeping: Bool = true) {
        guard let folderID = renamingFolderID else { return }
        renamingFolderID = nil
        if keeping { library.updateFolder(folderID) { $0.name = folderNameDraft } }
    }

    // MARK: Naming tabs

    /// A tab can take a name of its own unless it shows as an icon alone, or has no page to name.
    func canRename(_ tab: BrowserTab) -> Bool { tab.tier != .essential && tab.url != nil }

    /// Names a tab in place. Folders above it open so its row is there to type in. From the strip
    /// there's nowhere to type, so the tab's folder card is used if it's out, and otherwise the
    /// Sidebar slides over the page with the row ready.
    func beginRenamingTab(_ tabID: UUID) {
        guard let tab = tab(id: tabID), canRename(tab) else { return }
        endRenaming()
        endRenamingTab()
        let path = library.folderPath(of: tabID)
        let cardIsOut = showsStrip && !isSidebarOverlayOpen && openFolderID != nil && openFolderID == path.first
        // The card always lists its own folder, so only the ones inside it need opening.
        for id in path.dropFirst(cardIsOut ? 1 : 0) { setFolder(id, open: true) }
        if !cardIsOut, !(hasRoomForSpine && spineState == .sidebar) {
            // The overlay and the card don't share the screen. Clearing the card first keeps its
            // putting-away from ending the naming.
            openFolderID = nil
            isSidebarOverlayOpen = true
        }
        tabNameStart = tab.displayTitle
        tabNameDraft = tab.displayTitle
        renamingTabID = tabID
    }

    /// Ends naming a tab. What was typed is kept unless it's called off, or is what the field began
    /// with. A name left empty clears the custom name, so the page's title shows again.
    func endRenamingTab(keeping: Bool = true) {
        guard let tabID = renamingTabID else { return }
        renamingTabID = nil
        guard keeping else { return }
        let name = tabNameDraft.trimmingCharacters(in: .whitespacesAndNewlines)
        if name == tabNameStart.trimmingCharacters(in: .whitespacesAndNewlines) { return }
        library.setCustomTitle(name, for: tabID)
    }

    /// Deleting a folder keeps its tabs: they move up a level.
    func deleteFolder(_ folderID: UUID) {
        if let open = openFolderID, library.folderTree(under: folderID).contains(open) { openFolderID = nil }
        if renamingFolderID == folderID { endRenaming(keeping: false) }
        library.deleteFolder(folderID)
    }

    /// Files a tab in a folder, or takes it out to the top of Pinned with nil.
    func file(_ tabID: UUID, in folderID: UUID?) {
        guard let tab = tab(id: tabID) else { return }
        let before = library.home(of: tab)
        library.file(tabID, in: folderID)
        if let folderID, before != folderID { folderArrivals[folderID, default: 0] += 1 }
    }

    /// Something dropped on a folder is filed there: a tab in flight moves in, a link becomes a
    /// new Pinned tab inside. Nothing on screen changes.
    func drop(_ url: URL?, inFolder folderID: UUID) {
        guard !refusesDrop else { return }
        let cargo = drag
        endDrag()
        guard let folder = folder(id: folderID) else { return }
        landings += 1
        if case let .tab(tabID) = cargo {
            file(tabID, in: folderID)
        } else if case let .folder(lineID) = cargo {
            moveLine(lineID, to: .pinned(PinnedContainer(spaceID: folder.spaceID, folderID: folderID), before: nil))
        } else if case let .pair(lineID) = cargo {
            moveLine(lineID, to: .pinned(PinnedContainer(spaceID: folder.spaceID, folderID: folderID), before: nil))
        } else if let url, let kept = library.keep(url, as: .pinned, spaceID: folder.spaceID) {
            file(kept, in: folderID)
        }
    }

    /// Moves a line of Pinned or an Essential to a place. A line that comes into a folder from
    /// outside it makes the folder's mark nod. Naming in place ends first, so no field moves mid-word.
    @discardableResult
    func moveLine(_ lineID: UUID, to place: LinePlace) -> Bool {
        endRenaming()
        let from = library.lineContainer(of: lineID)?.container
        guard library.moveLine(lineID, to: place) else { return false }
        if case .pinned(let container, _) = place, let folderID = container.folderID, from != container {
            folderArrivals[folderID, default: 0] += 1
        }
        return true
    }

    /// Something dropped between lines lands there. A tab, Pair or folder in flight moves; a link is
    /// kept there as a new tab. Nothing on screen changes.
    func drop(_ url: URL?, at place: LinePlace) {
        guard !refusesDrop else { return }
        let cargo = drag
        endDrag()
        var landed = false
        switch cargo {
        case .tab(let id), .folder(let id), .pair(let id):
            landed = moveLine(id, to: place)
        case .web, nil:
            guard let url else { break }
            let kept: UUID? = switch place {
            case .essentials: library.keep(url, as: .essential, spaceID: focusedPane.spaceID)
            case .pinned(let container, _): library.keep(url, as: .pinned, spaceID: container.spaceID)
            }
            guard let kept else { break }
            moveLine(kept, to: place)
            landed = true
        }
        if landed { landings += 1 }
    }

    /// The tab on screen that sits somewhere inside this folder, the focused one first.
    func shownTab(in folderID: UUID) -> BrowserTab? {
        let shown = [focusedPane.tabID].compactMap { $0 } + shownTabIDs
        return shown.lazy.compactMap(self.tab(id:)).first { self.library.folderPath(of: $0.id).contains(folderID) }
    }

    /// The Spine line that stands for a tab: itself, or the outermost folder it's filed in.
    func spineLine(for tabID: UUID) -> UUID {
        library.folderPath(of: tabID).first ?? tabID
    }

    // MARK: Reader

    func readerSession(for tabID: UUID?) -> ReaderSession? { tabID.flatMap { library.reader[$0] } }
    var focusedReader: ReaderSession? { readerSession(for: focusedPane.tabID) }
    func canRead(_ tabID: UUID?) -> Bool { tabID.map(library.canRead) ?? false }

    /// Opens Reader on a tab, the focused one unless told otherwise, or closes it if it's open.
    func toggleReader(_ tabID: UUID? = nil) {
        guard let id = tabID ?? focusedPane.tabID else { return }
        if library.reader[id] != nil {
            library.closeReader(id)
        } else if library.canRead(id) {
            library.openReader(id)
        }
        isAddressHidden = false
    }

    /// A link followed from Reader leaves Reader and loads in the tab, as it would on the page.
    func followReaderLink(_ url: URL, in tabID: UUID, forceNewTab: Bool = false) {
        library.closeReader(tabID)
        if !forceNewTab, let existing = openTab(showing: url, besides: tabID) {
            reuse(existing.id)
            return
        }
        if forceNewTab {
            open(url, forceNewTab: true)
            return
        }
        engine.load(url, in: tabID)
        library.touch(tabID)
    }

    /// Back closes Reader first, then walks the page's history.
    #if os(macOS)
    func findNext() {
        guard let tabID = focusedPane.tabID, !findText.isEmpty else { return }
        engine.find(findText, forward: true, in: tabID)
    }

    func findPrevious() {
        guard let tabID = focusedPane.tabID, !findText.isEmpty else { return }
        engine.find(findText, forward: false, in: tabID)
    }
    #endif

    func goBack() {
        guard let id = focusedPane.tabID else { return }
        if library.reader[id] != nil {
            library.closeReader(id)
        } else {
            engine.goBack(id)
        }
    }

    var canGoBack: Bool { focusedRuntime.canGoBack || focusedReader != nil }

    // MARK: Glance

    /// Peeks at a link. The card opens over the window across from the page it came from; the page
    /// you were reading stays in view and keeps focus.
    func openGlance(_ url: URL, from tabID: UUID?, origin: CGPoint?) {
        // A Glance shows a page. A script address has none.
        guard !Bookmarklet.isScript(url) else { return }
        if let old = glance { engine.releaseGlance(old.id) }
        isCommandBarOpen = false
        isSidebarOverlayOpen = false
        glance = Glance(url: url, sourceTabID: tabID, origin: origin)
        library.windowBecameActive(id)
    }

    /// Lets the Glance go without a trace: no tab, nothing in Today.
    func dismissGlance() {
        guard let leaving = glance else { return }
        glance = nil
        // The card fades out first, so its page stays in it until it's gone.
        Task { [engine] in
            try? await Task.sleep(for: .milliseconds(450))
            engine.releaseGlance(leaving.id)
        }
    }

    func glanceDidUpdate(url: URL?, isLoading: Bool, progress: Double) {
        guard var current = glance else { return }
        if let url { current.url = url }
        current.isLoading = isLoading
        current.progress = progress
        if current != glance { glance = current }
    }

    /// Which window of the Pair the Glance covers: the one across from its source. On a single page
    /// it takes the right-hand side.
    var glanceSide: Int {
        guard isPair, let source = glance?.sourceTabID, let index = paneIndex(showing: source) else { return 1 }
        return 1 - index
    }

    /// Keeps the Glance as a tab, live page and all. In a Pair it takes over the window it covers;
    /// on a single page it opens a Pair with it on that side. `asPair: false` keeps it as a tab of its own.
    func keepGlance(asPair: Bool = true) {
        guard let kept = glance else { return }
        let side = glanceSide
        let url = engine.glanceURL(kept.id) ?? kept.url
        let spaceID = isPair ? panes[side].spaceID : focusedPane.spaceID
        let tab = library.insertTab(url: url, spaceID: spaceID)
        engine.adoptGlance(kept.id, as: tab.id)
        glance = nil
        if isPair, asPair {
            place(tab.id, inPane: side)
        } else if asPair, hasRoomForPair, !isPair {
            openPair(with: tab.id, onSide: side)
        } else {
            select(tab.id)
        }
        library.scheduleSave()
    }

    // MARK: Drag and drop

    func beginDrag(_ cargo: DragCargo) {
        library.beginDrag(cargo)
        // A tab picked up from the overlay Sidebar needs the windows uncovered to land on.
        if case .tab = cargo { isSidebarOverlayOpen = false }
    }

    func endDrag(_ cargo: DragCargo? = nil) {
        library.endDrag(cargo)
    }

    /// A tab dropped on a Pair window joins the Pair there. Dropped on the window across, it swaps sides.
    func drop(tab tabID: UUID, onPane index: Int) {
        endDrag()
        guard isPair, panes.indices.contains(index), tab(id: tabID) != nil, !isBookmarklet(tabID) else { return }
        place(tabID, inPane: index)
    }

    /// A tab dropped on one side of a single page opens a Pair with it on that side.
    func drop(tab tabID: UUID, onSide side: Int) {
        endDrag()
        guard !isPair, focusedPane.tabID != tabID, tab(id: tabID) != nil, !isBookmarklet(tabID) else { return }
        openPair(with: tabID, onSide: side)
    }

    /// A link dropped on a window's bar opens in a new tab that joins the Pair in that window.
    func drop(link url: URL, onPane index: Int) {
        guard !refusesDrop else { return }
        endDrag()
        guard panes.indices.contains(index), ["http", "https"].contains(url.scheme?.lowercased()) else { return }
        newTab(url: url, inPane: index)
    }

    /// Something dropped on Essentials or Pinned stays there. A tab in flight moves to that tier;
    /// a link becomes a new tab kept there. Nothing on screen changes.
    func drop(_ url: URL?, keepingAs tier: TabTier) {
        guard !refusesDrop else { return }
        let cargo = drag
        endDrag()
        if case let .tab(tabID) = cargo {
            guard let tab = tab(id: tabID) else { return }
            // Dropping on Pinned targets this window's Space, even when the tab came from another.
            if tier == .pinned, tab.tier != .essential, tab.spaceID != focusedPane.spaceID {
                move(tabID, toSpace: focusedPane.spaceID)
            }
            // A Pinned tab dropped on Pinned comes out of its folder, to the top.
            if tier == .pinned, tab.tier == .pinned, library.home(of: tab) != nil { file(tabID, in: nil) }
            guard tab.tier != tier else { return }
            setTier(tier, for: tabID)
        } else if let url {
            library.keep(url, as: tier, spaceID: focusedPane.spaceID)
        }
    }

    // MARK: Auto-archive

    func setArchiveAfter(hours: Double?) { library.setArchiveAfter(hours: hours) }
    func nextArchiveDate(in spaceID: UUID) -> Date? { library.nextArchiveDate(in: spaceID) }
    var nextArchiveDate: Date? { library.nextArchiveDate }
    func archiveDate(for tab: BrowserTab) -> Date? { library.archiveDate(for: tab) }
    func sweepArchive(now: Date = .now) { library.sweepArchive(now: now) }
    func archiveAllToday() { library.archiveAllToday(in: focusedPane.spaceID) }
    func unloadIdleTabs(now: Date = .now) { library.unloadIdleTabs(now: now) }

    func restore(_ archivedID: UUID) {
        guard let item = library.takeFromArchive(archivedID) else { return }
        if let spaceID = item.spaceID, space(id: spaceID) != nil, focusedPane.spaceID != spaceID {
            switchSpace(to: spaceID)
        }
        let tab = newTab(url: item.url, title: item.title)
        library.setTileHex(item.tileHex, for: tab.id)
        isArchiveOpen = false
    }

    /// ⇧⌘T: the last tab closed comes back in its space.
    func reopenClosedTab() {
        guard let item = library.takeRecentlyClosed() else { return }
        if let spaceID = item.spaceID, space(id: spaceID) != nil, focusedPane.spaceID != spaceID {
            switchSpace(to: spaceID)
        }
        let tab = newTab(url: item.url, title: item.title)
        library.setTileHex(item.tileHex, for: tab.id)
    }

    // MARK: Settings

    func updateSettings(_ change: (inout BrowserSettings) -> Void) { library.updateSettings(change) }
    func clearBrowsingData() async { await library.clearBrowsingData() }
    func saveNow() { library.saveNow() }

    // MARK: Persistence

    func snapshot() -> WindowSnapshot {
        WindowSnapshot(
            panes: panes, focusedPaneIndex: focusedPaneIndex, spineState: spineBeforeNarrow ?? spineState,
            lastTabBySpace: lastTabBySpace, shownPairID: shownPairID
        )
    }

    /// Makes sure the windows on screen match the Pair they claim. State from before Pairs were
    /// kept turns its two windows into a Pair.
    private func apply(_ state: WindowSnapshot) {
        let ids = Set(tabs.map(\.id))
        var restored = state.panes.isEmpty ? [Pane(tabID: nil, spaceID: spaces[0].id)] : state.panes
        restored = restored.map { pane in
            var pane = pane
            if let tabID = pane.tabID, !ids.contains(tabID) || isBookmarklet(tabID) { pane.tabID = nil }
            if space(id: pane.spaceID) == nil { pane.spaceID = spaces[0].id }
            return pane
        }
        focusedPaneIndex = min(state.focusedPaneIndex, max(restored.count - 1, 0))
        spineState = state.spineState
        lastTabBySpace = state.lastTabBySpace
        if restored.count == 2 {
            let onScreen = restored.compactMap(\.tabID)
            if let pair = pair(id: state.shownPairID), pair.tabIDs == onScreen {
                shownPairID = pair.id
            } else if onScreen.count == 2, onScreen.allSatisfy({ pair(containing: $0) == nil }) {
                let pair = TabPair(tabIDs: onScreen)
                library.addPair(pair)
                shownPairID = pair.id
            } else {
                restored = [restored[min(focusedPaneIndex, 1)]]
                focusedPaneIndex = 0
                shownPairID = nil
            }
        } else {
            restored = Array(restored.prefix(1))
            shownPairID = nil
        }
        panes = restored
    }
}
