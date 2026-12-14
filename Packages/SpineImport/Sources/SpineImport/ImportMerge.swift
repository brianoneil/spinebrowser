import Foundation

// MARK: - Inputs

/// What the person chose on the preview.
public struct ImportChoices: Sendable, Equatable {
    /// Arc Space ids that are switched on.
    public var spaces: Set<String>
    /// The default profile's Favorites become Essentials.
    public var favorites: Bool
    public var history: Bool
    /// The Space that keeps the history. Nil, or one that isn't coming in, means the first Space coming in.
    public var historySpace: ImportSpaceRef?
    public var archive: Bool
    public var searchEngine: Bool
    public var linkRules: Bool
    /// Other profiles' Favorites, filed in a "Favorites" folder in the first Space coming in.
    public var otherProfileFavorites: Bool

    public init(spaces: Set<String> = [], favorites: Bool = true, history: Bool = true,
                historySpace: ImportSpaceRef? = nil, archive: Bool = true, searchEngine: Bool = true,
                linkRules: Bool = true, otherProfileFavorites: Bool = false) {
        self.spaces = spaces
        self.favorites = favorites
        self.history = history
        self.historySpace = historySpace
        self.archive = archive
        self.searchEngine = searchEngine
        self.linkRules = linkRules
        self.otherProfileFavorites = otherProfileFavorites
    }
}

/// A Space named in the choices: one of Arc's, or one the library already has.
public enum ImportSpaceRef: Sendable, Hashable {
    case arc(String)
    case existing(UUID)
}

/// What the library already holds, as plain values. The app builds it from its own model.
public struct ImportLibrary: Sendable, Equatable {
    public struct Space: Sendable, Equatable {
        public var id: UUID
        public var name: String
        public init(id: UUID, name: String) {
            self.id = id
            self.name = name
        }
    }

    public enum Tier: String, Sendable, Equatable {
        case essential, pinned, today
    }

    public struct Tab: Sendable, Equatable {
        public var id: UUID
        public var url: String
        public var tier: Tier
        public var spaceID: UUID?
        /// The folder it's filed in, if that folder still stands.
        public var folderID: UUID?
        public init(id: UUID, url: String, tier: Tier, spaceID: UUID?, folderID: UUID? = nil) {
            self.id = id
            self.url = url
            self.tier = tier
            self.spaceID = spaceID
            self.folderID = folderID
        }
    }

    public struct Folder: Sendable, Equatable {
        public var id: UUID
        public var name: String
        public var spaceID: UUID
        public var parentID: UUID?
        /// The tab it sits above. Nil puts it after the tabs beside it.
        public var beforeTabID: UUID?
        public init(id: UUID, name: String, spaceID: UUID, parentID: UUID? = nil, beforeTabID: UUID? = nil) {
            self.id = id
            self.name = name
            self.spaceID = spaceID
            self.parentID = parentID
            self.beforeTabID = beforeTabID
        }
    }

    /// A page in history.
    public struct Page: Sendable, Equatable {
        public var url: String
        public var spaceID: UUID
        public var lastVisit: Date
        public init(url: String, spaceID: UUID, lastVisit: Date) {
            self.url = url
            self.spaceID = spaceID
            self.lastVisit = lastVisit
        }
    }

    public struct Rule: Sendable, Equatable {
        public var match: String
        public var spaceID: UUID
        public init(match: String, spaceID: UUID) {
            self.match = match
            self.spaceID = spaceID
        }
    }

    public var spaces: [Space]
    public var tabs: [Tab]
    public var folders: [Folder]
    public var history: [Page]
    public var linkRules: [Rule]
    public var maximumSpaces: Int
    /// The most pages history keeps, every Space's together.
    public var historyCap: Int

    public init(spaces: [Space] = [], tabs: [Tab] = [], folders: [Folder] = [], history: [Page] = [],
                linkRules: [Rule] = [], maximumSpaces: Int = 8, historyCap: Int = 3_000) {
        self.spaces = spaces
        self.tabs = tabs
        self.folders = folders
        self.history = history
        self.linkRules = linkRules
        self.maximumSpaces = maximumSpaces
        self.historyCap = historyCap
    }
}

/// What earlier imports made: each Arc id and the Spine id it became. An Arc id in here is
/// never imported again, whether or not its Spine twin still stands, so a second run adds only
/// what's new and never brings back what the person deleted.
public struct ImportLedger: Codable, Sendable, Equatable {
    public var spaces: [String: UUID]
    public var folders: [String: UUID]
    public var tabs: [String: UUID]
    public var archive: [String: UUID]
    public var linkRules: [String: UUID]

    /// The folder other profiles' Favorites are filed in. It isn't one of Arc's, so it has a key of its own.
    public static let otherFavoritesFolder = "spine:other-profile-favorites"

    public init(spaces: [String: UUID] = [:], folders: [String: UUID] = [:], tabs: [String: UUID] = [:],
                archive: [String: UUID] = [:], linkRules: [String: UUID] = [:]) {
        self.spaces = spaces
        self.folders = folders
        self.tabs = tabs
        self.archive = archive
        self.linkRules = linkRules
    }

    private enum CodingKeys: String, CodingKey { case spaces, folders, tabs, archive, linkRules }

    /// Every part is optional, and a part that won't decode reads as empty.
    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        func part(_ key: CodingKeys) -> [String: UUID] { ((try? c.decodeIfPresent([String: UUID].self, forKey: key)) ?? nil) ?? [:] }
        spaces = part(.spaces)
        folders = part(.folders)
        tabs = part(.tabs)
        archive = part(.archive)
        linkRules = part(.linkRules)
    }

    /// The same ledger with planned ids swapped for the ids the app really gave.
    public func remapped(_ ids: [UUID: UUID]) -> ImportLedger {
        func map(_ part: [String: UUID]) -> [String: UUID] { part.mapValues { ids[$0] ?? $0 } }
        return ImportLedger(spaces: map(spaces), folders: map(folders), tabs: map(tabs), archive: map(archive),
                            linkRules: map(linkRules))
    }

    public var isEmpty: Bool {
        spaces.isEmpty && folders.isEmpty && tabs.isEmpty && archive.isEmpty && linkRules.isEmpty
    }
}

// MARK: - Output

/// A tab to keep, in Essentials or a Space's Pinned.
public struct ImportKeep: Sendable, Equatable {
    public var id: UUID
    public var url: String
    public var tier: ImportLibrary.Tier
    /// Nil for Essentials.
    public var spaceID: UUID?
    /// The folder to file it in. Nil at the top of Pinned.
    public var folderID: UUID?
    public var title: String?
    public var customName: String?

    public var isBookmarklet: Bool { url.lowercased().hasPrefix("javascript:") }
}

/// One change to the library, in the order the app applies them. New things carry an id the
/// merge planned; later changes and the ledger refer to them by it.
public enum ImportChange: Sendable, Equatable {
    /// A new Space. `profile` is Arc's profile directory, carried for when Spine has profiles.
    case makeSpace(id: UUID, name: String, emoji: String?, themeColor: ImportColor?, profile: String, arcID: String)
    /// Arc's Space joins one with its name. It takes Arc's emoji when it has one.
    case joinSpace(id: UUID, emoji: String?, arcID: String)
    /// A new folder, after what's in its container until a later `anchorFolder` places it.
    case makeFolder(id: UUID, name: String, spaceID: UUID, parentID: UUID?)
    /// The folder sits just above this tab.
    case anchorFolder(id: UUID, beforeTabID: UUID)
    case keep(ImportKeep)
    /// Two kept tabs become a Pair, left then right.
    case makePair(UUID, UUID)
    /// Pages for one Space's history, newest first.
    case addVisits(spaceID: UUID, visits: [ImportVisit])
    case archive(id: UUID, tab: ImportArchivedTab, spaceID: UUID?)
    case addLinkRule(id: UUID, match: String, spaceID: UUID)
    /// Arc's engine as a bare host. The app maps it to one of its own.
    case setSearchEngine(host: String)
}

/// What a merge brings in, in numbers.
public struct ImportTally: Sendable, Equatable {
    /// Spaces made or joined, plus ones from an earlier run that took in something new.
    public var spaces = 0
    public var madeSpaces = 0
    public var joinedSpaces = 0
    public var essentials = 0
    public var pinned = 0
    public var folders = 0
    public var pairs = 0
    public var customNames = 0
    public var bookmarklets = 0
    public var visits = 0
    public var archived = 0
    public var linkRules = 0
    /// Favorites from other profiles, also counted in `pinned`.
    public var otherFavorites = 0
    public var searchEngineHost: String?

    public var tabs: Int { essentials + pinned }
    public var isEmpty: Bool {
        spaces == 0 && tabs == 0 && folders == 0 && visits == 0 && archived == 0 && linkRules == 0 && searchEngineHost == nil
    }

    public init() {}
}

/// Where one of Arc's Spaces would go, and what it would bring if it were on.
public struct ImportSpaceOutlook: Sendable, Equatable, Identifiable {
    public enum Target: Sendable, Equatable {
        /// A new Space.
        case new
        /// Joins the library's Space with its name.
        case joins(UUID)
        /// Came in before and goes back into the Space it became.
        case returning(UUID)
        /// Came in before, and the person has since deleted that Space. It stays out.
        case gone
    }

    public var id: String
    public var target: Target
    /// New tabs and folders it would bring.
    public var tabs: Int
    public var folders: Int

    /// The Space it lands in, when it already exists.
    public var existingSpaceID: UUID? {
        switch target {
        case .joins(let id), .returning(let id): id
        case .new, .gone: nil
        }
    }
}

/// The merge's answer: the changes, the ledger after them, and what they add up to.
public struct ImportMergeResult: Sendable, Equatable {
    public var changes: [ImportChange]
    public var ledger: ImportLedger
    public var tally: ImportTally
    /// The Space history goes to, by planned or existing id. Nil when no history comes in.
    public var historySpaceID: UUID?
    /// The first Space that came in, by planned or existing id.
    public var firstSpaceID: UUID?
}

// MARK: - Planner

/// Merges an `ImportPlan` into what the library holds. Pure: same inputs, same changes,
/// apart from the fresh ids it plans for new things.
public enum ImportMerge {
    /// The changes to make, and the ledger after them.
    public static func merge(_ plan: ImportPlan, choices: ImportChoices, into library: ImportLibrary,
                             ledger: ImportLedger) -> ImportMergeResult {
        var planner = Planner(plan: plan, library: library, ledger: ledger, enforcesCap: true)
        return planner.run(choices)
    }

    /// Where each of Arc's Spaces would go and what it would bring, as if every Space were on.
    public static func outlook(_ plan: ImportPlan, library: ImportLibrary, ledger: ImportLedger) -> [ImportSpaceOutlook] {
        var planner = Planner(plan: plan, library: library, ledger: ledger, enforcesCap: false)
        _ = planner.run(ImportChoices(spaces: Set(plan.spaces.map(\.id)), favorites: false, history: false,
                                      archive: false, searchEngine: false, linkRules: false))
        return plan.spaces.map { space in
            ImportSpaceOutlook(id: space.id, target: planner.targets[space.id] ?? .new,
                               tabs: planner.perSpace[space.id]?.tabs ?? 0, folders: planner.perSpace[space.id]?.folders ?? 0)
        }
    }

    /// Every switch on, except Spaces that came in before and were deleted, and new Spaces past the cap.
    public static func defaultChoices(for plan: ImportPlan, library: ImportLibrary, ledger: ImportLedger) -> ImportChoices {
        var choices = ImportChoices()
        for space in outlook(plan, library: library, ledger: ledger) where space.target != .gone {
            var next = choices
            next.spaces.insert(space.id)
            if spaceCount(with: next, plan: plan, library: library, ledger: ledger) <= library.maximumSpaces {
                choices = next
            }
        }
        return choices
    }

    /// How many Spaces the library would have with these choices: Arc's Spaces with the same
    /// name, or the name of one already there, count once.
    public static func spaceCount(with choices: ImportChoices, plan: ImportPlan, library: ImportLibrary,
                                  ledger: ImportLedger) -> Int {
        let outlook = outlook(plan, library: library, ledger: ledger)
        var names = Set<String>()
        for (space, seen) in zip(plan.spaces, outlook) where choices.spaces.contains(space.id) && seen.target == .new {
            names.insert(nameKey(space.name))
        }
        return library.spaces.count + names.count
    }

    /// The key history keeps a page under: the address without its #fragment.
    public static func historyKey(_ url: String) -> String {
        guard let hash = url.firstIndex(of: "#") else { return url }
        return String(url[..<hash])
    }

    /// Spaces match by name, ignoring case and the space around it.
    static func nameKey(_ name: String) -> String {
        name.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
    }

    /// A rule's text as Spine keeps it: trimmed, without a scheme in front.
    static func ruleText(_ text: String) -> String {
        var text = text.trimmingCharacters(in: .whitespacesAndNewlines)
        for scheme in ["https://", "http://"] where text.lowercased().hasPrefix(scheme) {
            text = String(text.dropFirst(scheme.count))
            break
        }
        return text.trimmingCharacters(in: .whitespacesAndNewlines)
    }
}

private struct Planner {
    let plan: ImportPlan
    let library: ImportLibrary
    let enforcesCap: Bool
    var ledger: ImportLedger

    var changes: [ImportChange] = []
    var tally = ImportTally()
    /// Arc Space id → where it goes this run.
    var targets: [String: ImportSpaceOutlook.Target] = [:]
    /// Arc Space id → the Spine Space it lands in this run.
    var resolved: [String: UUID] = [:]
    var perSpace: [String: (tabs: Int, folders: Int)] = [:]
    /// Spaces made this run, by name key.
    var made: [String: UUID] = [:]
    var touched: [UUID] = []
    /// Containers (Space, folder) whose waiting folders were already placed above the first new tab.
    var settled: Set<String> = []
    var madeFolders: Set<UUID> = []

    let spaceIDs: Set<UUID>
    let spacesByName: [String: UUID]
    let folderIDs: [UUID: ImportLibrary.Folder]
    /// Pinned addresses per Space and Essentials addresses, as the library had them before this run.
    let pinnedURLs: [UUID: [String: UUID]]
    let essentialURLs: [String: UUID]

    init(plan: ImportPlan, library: ImportLibrary, ledger: ImportLedger, enforcesCap: Bool) {
        self.plan = plan
        self.library = library
        self.ledger = ledger
        self.enforcesCap = enforcesCap
        spaceIDs = Set(library.spaces.map(\.id))
        var byName: [String: UUID] = [:]
        for space in library.spaces where byName[ImportMerge.nameKey(space.name)] == nil {
            byName[ImportMerge.nameKey(space.name)] = space.id
        }
        spacesByName = byName
        folderIDs = Dictionary(library.folders.map { ($0.id, $0) }, uniquingKeysWith: { a, _ in a })
        var pinned: [UUID: [String: UUID]] = [:]
        var essentials: [String: UUID] = [:]
        for tab in library.tabs {
            switch tab.tier {
            case .essential: if essentials[tab.url] == nil { essentials[tab.url] = tab.id }
            case .pinned:
                if let space = tab.spaceID, pinned[space]?[tab.url] == nil { pinned[space, default: [:]][tab.url] = tab.id }
            case .today: break
            }
        }
        pinnedURLs = pinned
        essentialURLs = essentials
    }

    mutating func run(_ choices: ImportChoices) -> ImportMergeResult {
        for space in plan.spaces where choices.spaces.contains(space.id) {
            bring(space)
        }
        if choices.favorites { bringFavorites() }
        if choices.otherProfileFavorites { bringOtherFavorites() }
        let firstSpace = firstResolved()
        var historySpace: UUID?
        if choices.history { historySpace = bringHistory(choices.historySpace, first: firstSpace) }
        if choices.archive { bringArchive() }
        if choices.linkRules { bringLinkRules() }
        if choices.searchEngine, let host = plan.searchEngineHost, !host.isEmpty {
            changes.append(.setSearchEngine(host: host))
            tally.searchEngineHost = host
        }
        tally.spaces = touched.count
        return ImportMergeResult(changes: changes, ledger: ledger, tally: tally, historySpaceID: historySpace,
                                 firstSpaceID: firstSpace)
    }

    /// The first of Arc's Spaces, in sidebar order, that's coming in.
    private func firstResolved() -> UUID? {
        for space in plan.spaces { if let id = resolved[space.id] { return id } }
        return nil
    }

    // MARK: Spaces

    private mutating func bring(_ space: ImportSpace) {
        let key = ImportMerge.nameKey(space.name)
        let spaceID: UUID
        if let twin = ledger.spaces[space.id] {
            guard spaceIDs.contains(twin) || made.values.contains(twin) else {
                targets[space.id] = .gone
                return
            }
            targets[space.id] = .returning(twin)
            spaceID = twin
        } else if let existing = spacesByName[key] {
            targets[space.id] = .joins(existing)
            changes.append(.joinSpace(id: existing, emoji: space.emoji, arcID: space.id))
            if !touched.contains(existing) {
                touched.append(existing)
                tally.joinedSpaces += 1
            }
            spaceID = existing
        } else if let earlier = made[key] {
            // Two of Arc's Spaces with one name land together, as they would in a Space already here.
            targets[space.id] = .new
            spaceID = earlier
        } else {
            targets[space.id] = .new
            if enforcesCap, library.spaces.count + made.count >= library.maximumSpaces { return }
            spaceID = UUID()
            made[key] = spaceID
            changes.append(.makeSpace(id: spaceID, name: space.name.trimmingCharacters(in: .whitespacesAndNewlines),
                                      emoji: space.emoji, themeColor: space.themeColor, profile: space.profile,
                                      arcID: space.id))
            touched.append(spaceID)
            tally.madeSpaces += 1
        }
        ledger.spaces[space.id] = spaceID
        resolved[space.id] = spaceID
        let before = (tally.pinned, tally.folders)
        walk(space.items, spaceID: spaceID, container: nil)
        perSpace[space.id] = (tally.pinned - before.0, tally.folders - before.1)
        if tally.pinned != before.0 || tally.folders != before.1, !touched.contains(spaceID) { touched.append(spaceID) }
    }

    /// Lays a level of Arc's tree into a container: the top of a Space's Pinned, or a folder.
    /// Each new folder waits for the next tab kept beside it and sits above it.
    private mutating func walk(_ items: [ImportItem], spaceID: UUID, container: UUID?) {
        var waiting: [UUID] = []
        for item in items {
            switch item {
            case .tab(let tab):
                if let id = keepPinned(tab, spaceID: spaceID, container: container) {
                    place(&waiting, above: id)
                }
            case .split(let split):
                var kept: [UUID?] = []
                for tab in split.tabs {
                    let id = keepPinned(tab, spaceID: spaceID, container: container)
                    if let id { place(&waiting, above: id) }
                    kept.append(id)
                }
                let firstTwo = Array(split.tabs.prefix(2))
                if kept.count >= 2, let left = kept[0], let right = kept[1], !firstTwo.contains(where: \.isBookmarklet) {
                    changes.append(.makePair(left, right))
                    tally.pairs += 1
                }
            case .folder(let folder):
                if let twin = ledger.folders[folder.id] {
                    // Came in before. Its new contents go back into it, or up a level if it was deleted.
                    let stands = folderIDs[twin]?.spaceID == spaceID || madeFolders.contains(twin)
                    walk(folder.items, spaceID: spaceID, container: stands ? twin : container)
                    continue
                }
                let id = UUID()
                changes.append(.makeFolder(id: id, name: folder.name, spaceID: spaceID, parentID: container))
                ledger.folders[folder.id] = id
                madeFolders.insert(id)
                tally.folders += 1
                waiting.append(id)
                walk(folder.items, spaceID: spaceID, container: id)
            }
        }
    }

    private mutating func place(_ waiting: inout [UUID], above tabID: UUID) {
        for folder in waiting { changes.append(.anchorFolder(id: folder, beforeTabID: tabID)) }
        waiting.removeAll()
    }

    /// Keeps one tab in a Space's Pinned, unless it came in before or the Space already pins its address.
    private mutating func keepPinned(_ tab: ImportTab, spaceID: UUID, container: UUID?) -> UUID? {
        guard ledger.tabs[tab.id] == nil else { return nil }
        if let existing = pinnedURLs[spaceID]?[tab.url] {
            ledger.tabs[tab.id] = existing
            return nil
        }
        // What the library already has in this container came first: folders that were waiting
        // at the end of it now sit above the first new tab, so the new lines follow them.
        let containerKey = "\(spaceID)/\(container?.uuidString ?? "top")"
        let id = UUID()
        keep(tab, id: id, tier: .pinned, spaceID: spaceID, folderID: container)
        tally.pinned += 1
        if !settled.contains(containerKey) {
            settled.insert(containerKey)
            for folder in library.folders where folder.spaceID == spaceID && folder.parentID == container && folder.beforeTabID == nil {
                changes.append(.anchorFolder(id: folder.id, beforeTabID: id))
            }
        }
        return id
    }

    private mutating func keep(_ tab: ImportTab, id: UUID, tier: ImportLibrary.Tier, spaceID: UUID?, folderID: UUID?) {
        changes.append(.keep(ImportKeep(id: id, url: tab.url, tier: tier, spaceID: spaceID, folderID: folderID,
                                        title: tab.title, customName: tab.customName)))
        ledger.tabs[tab.id] = id
        if tab.customName != nil { tally.customNames += 1 }
        if tab.isBookmarklet { tally.bookmarklets += 1 }
    }

    // MARK: Favorites

    private mutating func bringFavorites() {
        for tab in plan.favorites(for: defaultProfileDirectory) where ledger.tabs[tab.id] == nil {
            if let existing = essentialURLs[tab.url] {
                ledger.tabs[tab.id] = existing
                continue
            }
            keep(tab, id: UUID(), tier: .essential, spaceID: nil, folderID: nil)
            tally.essentials += 1
        }
    }

    private mutating func bringOtherFavorites() {
        guard let spaceID = firstResolved() else { return }
        let tabs = plan.favorites.filter { $0.profile != defaultProfileDirectory }.flatMap(\.tabs)
            .filter { ledger.tabs[$0.id] == nil }
        var folderID: UUID?
        var folderMade = false
        let key = ImportLedger.otherFavoritesFolder
        if let twin = ledger.folders[key], folderIDs[twin]?.spaceID == spaceID || madeFolders.contains(twin) {
            folderID = twin
        }
        for tab in tabs {
            if let existing = pinnedURLs[spaceID]?[tab.url] {
                ledger.tabs[tab.id] = existing
                continue
            }
            if folderID == nil, ledger.folders[key] == nil, !folderMade {
                let id = UUID()
                changes.append(.makeFolder(id: id, name: "Favorites", spaceID: spaceID, parentID: nil))
                ledger.folders[key] = id
                madeFolders.insert(id)
                tally.folders += 1
                folderID = id
                folderMade = true
            }
            keep(tab, id: UUID(), tier: .pinned, spaceID: spaceID, folderID: folderID)
            tally.pinned += 1
            tally.otherFavorites += 1
        }
        if folderMade || tally.otherFavorites > 0, !touched.contains(spaceID) { touched.append(spaceID) }
    }

    // MARK: History, archive, rules

    private mutating func bringHistory(_ choice: ImportSpaceRef?, first: UUID?) -> UUID? {
        var spaceID: UUID?
        switch choice {
        case .existing(let id) where spaceIDs.contains(id): spaceID = id
        case .arc(let id): spaceID = resolved[id]
        default: break
        }
        guard let target = spaceID ?? first ?? library.spaces.first?.id else { return nil }

        let had = Set(library.history.filter { $0.spaceID == target }.map { ImportMerge.historyKey($0.url) })
        var seen = had
        var fresh: [ImportVisit] = []
        for visit in plan.visits.sorted(by: { $0.lastVisit > $1.lastVisit }) {
            let key = ImportMerge.historyKey(visit.url)
            guard !seen.contains(key) else { continue }
            seen.insert(key)
            fresh.append(visit)
        }
        // History keeps the most recent pages up to its cap, every Space's together.
        let room = library.historyCap
        if library.history.count + fresh.count > room {
            let existing = library.history.map { ($0.lastVisit, false, -1) }
            let incoming = fresh.enumerated().map { ($0.element.lastVisit, true, $0.offset) }
            let survivors = (existing + incoming).sorted { $0.0 > $1.0 }.prefix(room).filter(\.1).map(\.2)
            let keep = Set(survivors)
            fresh = fresh.enumerated().filter { keep.contains($0.offset) }.map(\.element)
        }
        guard !fresh.isEmpty else { return target }
        changes.append(.addVisits(spaceID: target, visits: fresh))
        tally.visits = fresh.count
        return target
    }

    private mutating func bringArchive() {
        for item in plan.archive where ledger.archive[item.id] == nil {
            let scheme = item.url.lowercased()
            guard scheme.hasPrefix("http://") || scheme.hasPrefix("https://") else { continue }
            var spaceID: UUID?
            if let arcSpace = item.spaceID {
                if let here = resolved[arcSpace] {
                    spaceID = here
                } else if let twin = ledger.spaces[arcSpace], spaceIDs.contains(twin) {
                    spaceID = twin
                }
            }
            let id = UUID()
            changes.append(.archive(id: id, tab: item, spaceID: spaceID))
            ledger.archive[item.id] = id
            tally.archived += 1
        }
    }

    private mutating func bringLinkRules() {
        var taken = Set(library.linkRules.map { $0.match.lowercased() })
        for rule in plan.linkRules where ledger.linkRules[rule.id] == nil {
            // "The most recent Space" is what Spine does with every outside link already.
            guard case .space(let arcSpace) = rule.destination, let spaceID = resolved[arcSpace] else { continue }
            let text = ImportMerge.ruleText(rule.match)
            guard !text.isEmpty, !taken.contains(text.lowercased()) else { continue }
            taken.insert(text.lowercased())
            let id = UUID()
            changes.append(.addLinkRule(id: id, match: text, spaceID: spaceID))
            ledger.linkRules[rule.id] = id
            tally.linkRules += 1
        }
    }
}
