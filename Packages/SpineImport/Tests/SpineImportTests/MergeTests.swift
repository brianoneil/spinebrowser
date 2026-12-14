import Foundation
import Testing
@testable import SpineImport

/// A library that applies merge changes the way the app does, so tests can read the result as a tree.
struct FakeLibrary {
    struct Tab: Equatable {
        var id: UUID
        var url: String
        var tier: ImportLibrary.Tier
        var spaceID: UUID?
        var folderID: UUID?
        var title: String?
        var customName: String?
    }

    var spaces: [(id: UUID, name: String, emoji: String?)] = []
    var tabs: [Tab] = []
    var folders: [ImportLibrary.Folder] = []
    var pairs: [[UUID]] = []
    var history: [ImportLibrary.Page] = []
    var archive: [(id: UUID, spaceID: UUID?, archivedAt: Date?)] = []
    var rules: [ImportLibrary.Rule] = []
    var searchHost: String?
    var historyCap = 3_000

    init(spaces names: [String] = []) {
        spaces = names.map { (UUID(), $0, nil) }
    }

    func space(named name: String) -> UUID? { spaces.first { $0.name == name }?.id }

    var snapshot: ImportLibrary {
        ImportLibrary(
            spaces: spaces.map { ImportLibrary.Space(id: $0.id, name: $0.name) },
            tabs: tabs.map { ImportLibrary.Tab(id: $0.id, url: $0.url, tier: $0.tier, spaceID: $0.spaceID, folderID: $0.folderID) },
            folders: folders, history: history, linkRules: rules, historyCap: historyCap
        )
    }

    mutating func apply(_ changes: [ImportChange]) {
        for change in changes {
            switch change {
            case .makeSpace(let id, let name, let emoji, _, _, _): spaces.append((id, name, emoji))
            case .joinSpace(let id, let emoji, _):
                if let emoji, let i = spaces.firstIndex(where: { $0.id == id }) { spaces[i].emoji = emoji }
            case .makeFolder(let id, let name, let spaceID, let parentID):
                folders.append(ImportLibrary.Folder(id: id, name: name, spaceID: spaceID, parentID: parentID))
            case .anchorFolder(let id, let before):
                if let i = folders.firstIndex(where: { $0.id == id }) { folders[i].beforeTabID = before }
            case .keep(let keep):
                tabs.append(Tab(id: keep.id, url: keep.url, tier: keep.tier, spaceID: keep.spaceID, folderID: keep.folderID,
                                title: keep.title, customName: keep.customName))
            case .makePair(let a, let b): pairs.append([a, b])
            case .addVisits(let spaceID, let visits):
                history += visits.map { ImportLibrary.Page(url: $0.url, spaceID: spaceID, lastVisit: $0.lastVisit) }
                history.sort { $0.lastVisit > $1.lastVisit }
                history = Array(history.prefix(historyCap))
            case .archive(let id, let tab, let spaceID): archive.append((id, spaceID, tab.archivedAt))
            case .addLinkRule(_, let match, let spaceID): rules.append(ImportLibrary.Rule(match: match, spaceID: spaceID))
            case .setSearchEngine(let host): searchHost = host
            }
        }
    }

    mutating func deleteTab(url: String) { tabs.removeAll { $0.url == url } }

    /// A container's lines as the Spine lists them: tabs in order, each folder above the tab it's
    /// anchored to, unanchored folders last. Folders print as "[name: ...]".
    func lines(in spaceID: UUID, folder: UUID? = nil) -> [String] {
        var waiting = folders.filter { $0.spaceID == spaceID && $0.parentID == folder }
        var out: [String] = []
        func show(_ f: ImportLibrary.Folder) -> String { "[\(f.name): \(lines(in: spaceID, folder: f.id).joined(separator: ", "))]" }
        for tab in tabs where tab.tier == .pinned && tab.spaceID == spaceID && tab.folderID == folder {
            out += waiting.filter { $0.beforeTabID == tab.id }.map(show)
            waiting.removeAll { $0.beforeTabID == tab.id }
            out.append(tab.url)
        }
        return out + waiting.map(show)
    }

    func pinned(in spaceID: UUID) -> [Tab] { tabs.filter { $0.tier == .pinned && $0.spaceID == spaceID } }
    var essentials: [Tab] { tabs.filter { $0.tier == .essential } }
}

/// Runs a merge and applies it, keeping the ledger between runs.
struct Importer {
    var library: FakeLibrary
    var ledger = ImportLedger()

    @discardableResult
    mutating func run(_ plan: ImportPlan, _ adjust: (inout ImportChoices) -> Void = { _ in }) -> ImportMergeResult {
        var choices = ImportMerge.defaultChoices(for: plan, library: library.snapshot, ledger: ledger)
        adjust(&choices)
        let result = ImportMerge.merge(plan, choices: choices, into: library.snapshot, ledger: ledger)
        library.apply(result.changes)
        ledger = result.ledger
        return result
    }
}

private func tab(_ id: String, _ url: String? = nil, name: String? = nil) -> ImportItem {
    .tab(ImportTab(id: id, url: url ?? "https://\(id).example.com/", title: "Title \(id)", customName: name))
}

private func folder(_ id: String, _ name: String, _ items: [ImportItem] = []) -> ImportItem {
    .folder(ImportFolder(id: id, name: name, items: items))
}

private func url(_ id: String) -> String { "https://\(id).example.com/" }

struct MergeTests {
    @Test func spacesJoinByNameIgnoringCaseAndSpace() {
        var importer = Importer(library: FakeLibrary(spaces: ["Personal", "Work"]))
        let plan = ImportPlan(spaces: [
            ImportSpace(id: "s1", name: "  personal ", emoji: "🧠", items: [tab("a")]),
            ImportSpace(id: "s2", name: "Money", emoji: "💰"),
        ])
        let result = importer.run(plan)
        #expect(importer.library.spaces.map(\.name) == ["Personal", "Work", "Money"])
        #expect(importer.library.spaces[0].emoji == "🧠")
        #expect(importer.library.pinned(in: importer.library.spaces[0].id).map(\.url) == [url("a")])
        #expect(result.tally.joinedSpaces == 1)
        #expect(result.tally.madeSpaces == 1)
        #expect(result.tally.spaces == 2)
        let outlook = ImportMerge.outlook(plan, library: FakeLibrary(spaces: ["Personal"]).snapshot, ledger: ImportLedger())
        #expect(outlook.map(\.tabs) == [1, 0])
    }

    @Test func atMostEightSpaces() {
        var importer = Importer(library: FakeLibrary(spaces: ["Personal", "Work"]))
        let plan = ImportPlan(spaces: (1...9).map { ImportSpace(id: "s\($0)", name: "Arc \($0)", items: [tab("t\($0)")]) })
        let choices = ImportMerge.defaultChoices(for: plan, library: importer.library.snapshot, ledger: importer.ledger)
        #expect(choices.spaces == Set((1...6).map { "s\($0)" }))
        // Switching a seventh on anyway still stops at the cap.
        importer.run(plan) { $0.spaces = Set(plan.spaces.map(\.id)) }
        #expect(importer.library.spaces.count == 8)
        #expect(importer.library.spaces.last?.name == "Arc 6")
        #expect(importer.ledger.tabs["t7"] == nil)
    }

    @Test func spacesPastTheCapThatJoinStillCount() {
        let library = FakeLibrary(spaces: (1...8).map { "S\($0)" })
        let plan = ImportPlan(spaces: [ImportSpace(id: "x", name: "s3", items: [tab("a")]), ImportSpace(id: "y", name: "New")])
        let choices = ImportMerge.defaultChoices(for: plan, library: library.snapshot, ledger: ImportLedger())
        #expect(choices.spaces == ["x"])
    }

    @Test func arcOrderIsKeptWithNestedAndEmptyFolders() throws {
        var importer = Importer(library: FakeLibrary(spaces: ["Work"]))
        let plan = ImportPlan(spaces: [ImportSpace(id: "s", name: "Personal", items: [
            tab("a"),
            folder("f1", "Treks", [
                folder("f2", "Trek - 2026", [tab("b"), tab("c")]),
                folder("f3", "Trek - 2024"),
                tab("d"),
                folder("f4", "Future", [tab("e")]),
            ]),
            tab("g"),
            folder("f5", "Pull Requests"),
        ])])
        importer.run(plan)
        let personal = try #require(importer.library.space(named: "Personal"))
        #expect(importer.library.lines(in: personal) == [
            url("a"),
            "[Treks: [Trek - 2026: \(url("b")), \(url("c"))], [Trek - 2024: ], \(url("d")), [Future: \(url("e"))]]",
            url("g"),
            "[Pull Requests: ]",
        ])
    }

    @Test func importedLinesGoAfterWhatTheSpaceHas() throws {
        var library = FakeLibrary(spaces: ["Personal"])
        let personal = library.spaces[0].id
        library.tabs = [FakeLibrary.Tab(id: UUID(), url: "https://mine.example.com/", tier: .pinned, spaceID: personal)]
        library.folders = [ImportLibrary.Folder(id: UUID(), name: "Mine", spaceID: personal)]
        var importer = Importer(library: library)
        importer.run(ImportPlan(spaces: [ImportSpace(id: "s", name: "Personal", items: [folder("f", "Arc"), tab("a")])]))
        #expect(importer.library.lines(in: personal) == ["https://mine.example.com/", "[Mine: ]", "[Arc: ]", url("a")])
    }

    @Test func noDuplicatesAgainstWhatsThere() throws {
        var library = FakeLibrary(spaces: ["Personal"])
        let personal = library.spaces[0].id
        let folderID = UUID()
        library.folders = [ImportLibrary.Folder(id: folderID, name: "Mine", spaceID: personal)]
        library.tabs = [
            FakeLibrary.Tab(id: UUID(), url: url("mail"), tier: .essential),
            FakeLibrary.Tab(id: UUID(), url: url("deep"), tier: .pinned, spaceID: personal, folderID: folderID),
            // Today doesn't count: it isn't kept.
            FakeLibrary.Tab(id: UUID(), url: url("today"), tier: .today, spaceID: personal),
        ]
        var importer = Importer(library: library)
        let result = importer.run(ImportPlan(
            spaces: [ImportSpace(id: "s", name: "Personal", items: [tab("p1", url("deep")), tab("p2", url("today")), tab("p3", url("mail"))])],
            favorites: [ImportFavorites(profile: "Default", tabs: [ImportTab(id: "f1", url: url("mail")), ImportTab(id: "f2", url: url("cal"))])]
        ))
        #expect(importer.library.essentials.map(\.url) == [url("mail"), url("cal")])
        #expect(importer.library.pinned(in: personal).map(\.url) == [url("deep"), url("today"), url("mail")])
        #expect(result.tally.essentials == 1)
        #expect(result.tally.pinned == 2)
        // The skipped ones still map to what they matched, so a later run leaves them be.
        #expect(importer.ledger.tabs["p1"] == library.tabs[1].id)
        #expect(importer.ledger.tabs["f1"] == library.tabs[0].id)
    }

    @Test func theSameURLTwiceInOneImportBothComeIn() throws {
        var importer = Importer(library: FakeLibrary(spaces: ["Personal"]))
        importer.run(ImportPlan(
            spaces: [ImportSpace(id: "s", name: "Personal", items: [tab("a", url("x")), folder("f", "F", [tab("b", url("x"))])])],
            favorites: [ImportFavorites(profile: "Default", tabs: [ImportTab(id: "e1", url: url("y")), ImportTab(id: "e2", url: url("y"))])]
        ))
        let personal = importer.library.spaces[0].id
        #expect(importer.library.pinned(in: personal).map(\.url) == [url("x"), url("x")])
        #expect(importer.library.essentials.count == 2)
    }

    private static let fullPlan = ImportPlan(
        spaces: [
            ImportSpace(id: "s1", name: "Personal", emoji: "🧠", items: [tab("a"), folder("f", "Folder", [tab("b")])]),
            ImportSpace(id: "s2", name: "Money", emoji: "💰", items: [tab("c")]),
        ],
        favorites: [ImportFavorites(profile: "Default", tabs: [ImportTab(id: "fav", url: url("mail"))])],
        visits: [ImportVisit(url: url("v"), title: "V", visitCount: 2, firstVisit: .distantPast, lastVisit: Date(timeIntervalSince1970: 100), recentVisits: [])],
        archive: [ImportArchivedTab(id: "ar", url: url("old"), archivedAt: Date(timeIntervalSince1970: 50), spaceID: "s2")],
        searchEngineHost: "google.com",
        linkRules: [ImportLinkRule(id: "r", match: "https://meet.example.com", destination: .space("s2"))]
    )

    @Test func aSecondRunAddsNothing() {
        var importer = Importer(library: FakeLibrary(spaces: ["Personal", "Work"]))
        let first = importer.run(Self.fullPlan)
        #expect(first.tally.tabs == 4)
        #expect(first.tally.folders == 1)
        #expect(first.tally.visits == 1)
        #expect(first.tally.archived == 1)
        #expect(first.tally.linkRules == 1)
        let library = importer.library
        let second = importer.run(Self.fullPlan) { $0.searchEngine = false }
        #expect(second.changes.allSatisfy { if case .joinSpace = $0 { false } else { true } })
        #expect(second.changes.isEmpty)
        #expect(second.tally.isEmpty)
        #expect(importer.library.tabs == library.tabs)
        #expect(importer.library.folders == library.folders)
        #expect(importer.library.spaces.map(\.name) == library.spaces.map(\.name))
        #expect(importer.library.history.count == 1)
        #expect(importer.library.archive.count == 1)
        #expect(importer.library.rules.count == 1)
    }

    @Test func aDeletedTabFolderOrSpaceStaysDeleted() throws {
        var importer = Importer(library: FakeLibrary(spaces: ["Personal", "Work"]))
        importer.run(Self.fullPlan)
        importer.library.deleteTab(url: url("a"))
        importer.library.deleteTab(url: url("mail"))
        // Deleting the folder sends its tabs up a level.
        let folderID = try #require(importer.library.folders.first?.id)
        importer.library.folders.removeAll()
        for i in importer.library.tabs.indices where importer.library.tabs[i].folderID == folderID { importer.library.tabs[i].folderID = nil }
        let money = try #require(importer.library.space(named: "Money"))
        importer.library.spaces.removeAll { $0.id == money }
        importer.library.tabs.removeAll { $0.spaceID == money }

        let outlook = ImportMerge.outlook(Self.fullPlan, library: importer.library.snapshot, ledger: importer.ledger)
        #expect(outlook.map(\.target) == [.returning(importer.library.spaces[0].id), .gone])
        let second = importer.run(Self.fullPlan) { $0.searchEngine = false }
        #expect(second.changes.isEmpty)
        #expect(!importer.library.spaces.contains { $0.name == "Money" })
        #expect(!importer.library.tabs.contains { $0.url == url("a") || $0.url == url("mail") })
    }

    @Test func aTabAddedInArcBetweenRunsComesInAlone() throws {
        var importer = Importer(library: FakeLibrary(spaces: ["Personal", "Work"]))
        importer.run(Self.fullPlan)
        var plan = Self.fullPlan
        plan.spaces[0].items[1] = folder("f", "Folder", [tab("b"), tab("new")])
        plan.spaces[0].items.append(tab("top"))
        let second = importer.run(plan) { $0.searchEngine = false }
        let keeps = second.changes.compactMap { change -> ImportKeep? in
            if case .keep(let keep) = change { return keep }
            return nil
        }
        #expect(keeps.map(\.url) == [url("new"), url("top")])
        let personal = try #require(importer.library.space(named: "Personal"))
        let folderID = try #require(importer.library.folders.first?.id)
        #expect(keeps.first?.folderID == folderID)
        #expect(importer.library.lines(in: personal) == [url("a"), "[Folder: \(url("b")), \(url("new"))]", url("top")])
        #expect(second.tally.spaces == 1)
    }

    @Test func customNamesTitlesAndBookmarklets() {
        var importer = Importer(library: FakeLibrary(spaces: ["Personal"]))
        let result = importer.run(ImportPlan(spaces: [ImportSpace(id: "s", name: "Personal", items: [
            .tab(ImportTab(id: "a", url: url("a"), title: "Page title", customName: "My name")),
            .tab(ImportTab(id: "b", url: "javascript:alert(1)", title: "Check headers")),
        ])]))
        let tabs = importer.library.pinned(in: importer.library.spaces[0].id)
        #expect(tabs.map(\.customName) == ["My name", nil])
        #expect(tabs.map(\.title) == ["Page title", "Check headers"])
        #expect(tabs[1].url == "javascript:alert(1)")
        #expect(result.tally.customNames == 1)
        #expect(result.tally.bookmarklets == 1)
    }

    @Test func aSplitViewBecomesAPair() throws {
        var importer = Importer(library: FakeLibrary(spaces: ["Personal"]))
        let split = ImportSplit(id: "sp", tabs: (1...3).map { ImportTab(id: "p\($0)", url: url("p\($0)")) })
        importer.run(ImportPlan(spaces: [ImportSpace(id: "s", name: "Personal", items: [.split(split), tab("after")])]))
        let tabs = importer.library.pinned(in: importer.library.spaces[0].id)
        #expect(tabs.map(\.url) == [url("p1"), url("p2"), url("p3"), url("after")])
        #expect(importer.library.pairs == [[tabs[0].id, tabs[1].id]])
    }

    @Test func aBookmarkletIsNeverHalfAPair() {
        var importer = Importer(library: FakeLibrary(spaces: ["Personal"]))
        let split = ImportSplit(id: "sp", tabs: [ImportTab(id: "p1", url: url("p1")), ImportTab(id: "p2", url: "javascript:void(0)")])
        importer.run(ImportPlan(spaces: [ImportSpace(id: "s", name: "Personal", items: [.split(split)])]))
        #expect(importer.library.pairs.isEmpty)
        #expect(importer.library.tabs.count == 2)
    }

    @Test func otherProfileFavoritesAreOffUnlessChosen() throws {
        let plan = ImportPlan(
            spaces: [ImportSpace(id: "s1", name: "Money"), ImportSpace(id: "s2", name: "Personal")],
            favorites: [
                ImportFavorites(profile: "Default", tabs: [ImportTab(id: "d1", url: url("mail"))]),
                ImportFavorites(profile: "Profile 1", tabs: [ImportTab(id: "o1", url: url("tube")), ImportTab(id: "o2", url: url("mail"))]),
            ]
        )
        var off = Importer(library: FakeLibrary(spaces: ["Personal"]))
        off.run(plan)
        #expect(off.library.essentials.map(\.url) == [url("mail")])
        #expect(off.library.folders.isEmpty)
        #expect(!off.library.tabs.contains { $0.url == url("tube") })

        var on = Importer(library: FakeLibrary(spaces: ["Personal"]))
        let result = on.run(plan) { $0.otherProfileFavorites = true }
        // The first Space coming in is Money, in Arc's order.
        let money = try #require(on.library.space(named: "Money"))
        #expect(on.library.lines(in: money) == ["[Favorites: \(url("tube")), \(url("mail"))]"])
        #expect(result.tally.otherFavorites == 2)
        #expect(on.library.essentials.count == 1)
        let again = on.run(plan) { $0.otherProfileFavorites = true; $0.searchEngine = false }
        #expect(again.changes.isEmpty)
    }

    @Test func historyAddsOnlyNewPagesUpToTheCap() throws {
        var library = FakeLibrary(spaces: ["Personal", "Work"])
        library.historyCap = 4
        let personal = library.spaces[0].id
        let work = library.spaces[1].id
        library.history = [
            ImportLibrary.Page(url: url("had"), spaceID: personal, lastVisit: Date(timeIntervalSince1970: 300)),
            ImportLibrary.Page(url: url("work"), spaceID: work, lastVisit: Date(timeIntervalSince1970: 50)),
        ]
        func visit(_ id: String, _ at: Double) -> ImportVisit {
            ImportVisit(url: url(id), title: id, visitCount: 1, firstVisit: .distantPast,
                        lastVisit: Date(timeIntervalSince1970: at), recentVisits: [])
        }
        let plan = ImportPlan(
            spaces: [ImportSpace(id: "s", name: "Personal")],
            visits: [visit("had", 400), visit("new1", 200), visit("new2", 100), visit("new3", 10), visit("work", 20)]
                .map { var v = $0; if v.url == url("had") { v.url += "#frag" }; return v }
        )
        var importer = Importer(library: library)
        let result = importer.run(plan)
        let added = try #require(result.changes.compactMap { change -> [ImportVisit]? in
            if case .addVisits(let spaceID, let visits) = change, spaceID == personal { return visits }
            return nil
        }.first)
        // "had" is there already (fragments don't count). Of the rest, the cap keeps the most recent overall.
        #expect(added.map(\.url) == [url("new1"), url("new2")])
        #expect(result.historySpaceID == personal)

        // A Space named in the choices keeps it instead.
        var other = Importer(library: library)
        let toWork = other.run(plan) { $0.historySpace = .existing(work) }
        #expect(toWork.historySpaceID == work)
    }

    @Test func linkRulesOnlyForASpaceComingIn() throws {
        var importer = Importer(library: FakeLibrary(spaces: ["Personal"]))
        let plan = ImportPlan(
            spaces: [ImportSpace(id: "s1", name: "Personal"), ImportSpace(id: "s2", name: "Money")],
            linkRules: [
                ImportLinkRule(id: "r1", match: "https://bank.example.com", destination: .space("s2")),
                ImportLinkRule(id: "r2", match: "meet.google.com", destination: .mostRecentSpace),
                ImportLinkRule(id: "r3", match: "docs.example.com", destination: .space("s1")),
                ImportLinkRule(id: "r4", match: "x.example.com", destination: .littleArc),
            ]
        )
        importer.run(plan) { $0.spaces = ["s1"] }
        let personal = importer.library.spaces[0].id
        #expect(importer.library.rules == [ImportLibrary.Rule(match: "docs.example.com", spaceID: personal)])
        importer.run(plan) { $0.searchEngine = false }
        let money = try #require(importer.library.space(named: "Money"))
        #expect(importer.library.rules.last == ImportLibrary.Rule(match: "bank.example.com", spaceID: money))
        #expect(importer.library.rules.count == 2)
    }

    @Test func archiveKeepsItsDateAndSpace() throws {
        var importer = Importer(library: FakeLibrary(spaces: ["Personal"]))
        let date = Date(timeIntervalSince1970: 1_000)
        importer.run(ImportPlan(
            spaces: [ImportSpace(id: "s1", name: "Personal")],
            archive: [
                ImportArchivedTab(id: "a1", url: url("a"), archivedAt: date, spaceID: "s1"),
                ImportArchivedTab(id: "a2", url: url("b"), archivedAt: date, spaceID: "little"),
                ImportArchivedTab(id: "a3", url: "javascript:x", archivedAt: date, spaceID: "s1"),
            ]
        ))
        #expect(importer.library.archive.map(\.spaceID) == [importer.library.spaces[0].id, nil])
        #expect(importer.library.archive.map(\.archivedAt) == [date, date])
    }

    @Test func profileTravelsOnANewSpace() {
        let result = ImportMerge.merge(
            ImportPlan(spaces: [ImportSpace(id: "s", name: "Side", profile: "Profile 1")]),
            choices: ImportChoices(spaces: ["s"]), into: ImportLibrary(), ledger: ImportLedger()
        )
        guard case .makeSpace(_, _, _, _, let profile, let arcID) = result.changes.first else {
            Issue.record("No Space made")
            return
        }
        #expect(profile == "Profile 1")
        #expect(arcID == "s")
    }

    @Test func theLedgerDecodesLeniently() throws {
        let id = UUID()
        let text = #"{"spaces": {"a": "\#(id.uuidString)"}, "tabs": 7, "extra": true}"#
        let ledger = try JSONDecoder().decode(ImportLedger.self, from: Data(text.utf8))
        #expect(ledger.spaces == ["a": id])
        #expect(ledger.tabs.isEmpty)
        let empty = try JSONDecoder().decode(ImportLedger.self, from: Data("{}".utf8))
        #expect(empty.isEmpty)
        let other = UUID()
        #expect(ledger.remapped([id: other]).spaces == ["a": other])
    }

    @Test func theScrubbedSidebarMergesIntoAFreshInstall() throws {
        let plan = try #require(ArcSidebarReader.read(try Fixture.data("ScrubbedSidebar.json")))
        var importer = Importer(library: FakeLibrary(spaces: ["Personal", "Work"]))
        let result = importer.run(plan)
        let library = importer.library
        #expect(library.spaces.map(\.name) == ["Personal", "Work", "Money", "Treks", "BrainIvy"])
        #expect(library.essentials.count == 3)
        #expect(library.tabs.filter { $0.tier == .pinned }.count == 36)
        #expect(library.folders.count == 8)
        #expect(result.tally.customNames == 20)
        #expect(result.tally.bookmarklets == 1)

        let personal = try #require(library.space(named: "Personal"))
        let treks = try #require(library.folders.first { $0.name == "Treks" })
        #expect(treks.spaceID == personal && treks.parentID == nil)
        let inTreks = library.folders.filter { $0.parentID == treks.id }.map(\.name)
        #expect(Set(inTreks) == ["Trek - 2026", "Trek - 2025", "Trek - 2023", "Trek - 2024", "Future treks"])
        for name in ["Camping", "Pull Requests"] {
            #expect(library.folders.first { $0.name == name }?.parentID == nil)
        }
        // Folders keep Arc's order inside Treks.
        let lines = library.lines(in: personal, folder: treks.id).filter { $0.hasPrefix("[") }
            .map { String($0.dropFirst().prefix { $0 != ":" }) }
        #expect(lines == ["Trek - 2026", "Trek - 2025", "Trek - 2023", "Trek - 2024", "Future treks"])

        let again = importer.run(plan) { $0.searchEngine = false }
        #expect(again.changes.isEmpty)
    }
}
