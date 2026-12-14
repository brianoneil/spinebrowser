import Foundation
import SpineImport
#if os(macOS)
import AppKit
#endif

/// Applies an Arc import to the library. The merge itself (what joins what, what's new, what came
/// in before) lives in SpineImport; this turns its changes into Library calls.
@MainActor
enum ArcImporter {
    /// What the library holds now, as the merge reads it.
    static func snapshot(of library: Library) -> ImportLibrary {
        ImportLibrary(
            spaces: library.spaces.map { ImportLibrary.Space(id: $0.id, name: $0.name) },
            tabs: library.tabs.compactMap { tab in
                guard let url = tab.url else { return nil }
                let tier: ImportLibrary.Tier = switch tab.tier {
                case .essential: .essential
                case .pinned: .pinned
                case .today: .today
                }
                return ImportLibrary.Tab(id: tab.id, url: url.absoluteString, tier: tier, spaceID: tab.spaceID,
                                         folderID: library.home(of: tab))
            },
            folders: library.folders.map {
                ImportLibrary.Folder(id: $0.id, name: $0.name, spaceID: $0.spaceID, parentID: library.parent(of: $0),
                                     beforeTabID: $0.beforeTabID.flatMap { library.tab(id: $0)?.id })
            },
            history: library.history.visits.map {
                ImportLibrary.Page(url: $0.url.absoluteString, spaceID: $0.spaceID, lastVisit: $0.lastVisitedAt)
            },
            linkRules: library.linkRules.map { ImportLibrary.Rule(match: $0.match, spaceID: $0.spaceID) },
            maximumSpaces: Library.maximumSpaces,
            historyCap: History.entryCap
        )
    }

    enum Failure: Error {
        /// The record of what came in before couldn't be written, so nothing was brought in.
        case ledger
    }

    /// Merges the plan with these choices and applies it in one pass, then saves. Returns what
    /// came in and the Space the window should show. Throws before changing anything when the
    /// ledger can't be written.
    static func apply(_ plan: ImportPlan, choices: ImportChoices, bindings: [String: SpaceBinding],
                      to library: Library) throws -> (tally: ImportTally, firstSpaceID: UUID?) {
        let ledger = ImportLedgerFile.load()
        let result = ImportMerge.merge(plan, choices: choices, into: snapshot(of: library), ledger: ledger)
        guard ImportLedgerFile.save(ledger) else { throw Failure.ledger }

        var ids: [UUID: UUID] = [:]
        func real(_ id: UUID) -> UUID { ids[id] ?? id }
        var archived: [ArchivedTab] = []
        var tally = result.tally
        let fallbackSpace = library.spaces.first?.id

        for change in result.changes {
            switch change {
            case .makeSpace(let id, let name, let emoji, _, let profile, let arcID):
                let binding = bindings[arcID] ?? .graphite
                if let space = library.addSpace(name: name, emoji: emoji ?? "✳️", binding: binding) {
                    ids[id] = space.id
                    // A Space on one of Arc's other profiles gets a profile here too, so its
                    // sign-ins stay apart as they did. Arc's default profile is Main.
                    if profile != defaultProfileDirectory {
                        let label = plan.profiles.first { $0.directory == profile }?.name ?? profile
                        let match = library.profiles.first { $0.name.caseInsensitiveCompare(label) == .orderedSame }
                        library.setProfile((match ?? library.addProfile(name: label)).id, forSpace: space.id)
                    }
                }
            case .joinSpace(let id, let emoji, let arcID):
                library.updateSpace(id) { space in
                    if let emoji, !emoji.isEmpty { space.emoji = emoji }
                    if let binding = bindings[arcID] { space.binding = binding }
                }
            case .makeFolder(let id, let name, let spaceID, let parentID):
                guard library.space(id: real(spaceID)) != nil else { continue }
                let folder = library.addFolder(name: name.isEmpty ? TabFolder.untitled : name, spaceID: real(spaceID),
                                               parentID: parentID.map(real))
                ids[id] = folder.id
            case .anchorFolder(let id, let beforeTabID):
                let before = real(beforeTabID)
                guard library.tab(id: before) != nil else { continue }
                library.updateFolder(real(id)) { $0.beforeTabID = before }
            case .keep(let keep):
                let tier: TabTier = keep.tier == .essential ? .essential : .pinned
                guard let url = URL(string: keep.url), let spaceID = keep.spaceID.map(real) ?? fallbackSpace,
                      let tabID = library.keepImported(url, as: tier, spaceID: spaceID, title: keep.title ?? "",
                                                       customTitle: keep.customName) else {
                    if keep.tier == .essential { tally.essentials -= 1 } else { tally.pinned -= 1 }
                    continue
                }
                ids[keep.id] = tabID
                if let folderID = keep.folderID { library.file(tabID, in: real(folderID)) }
            case .makePair(let left, let right):
                let pair = [real(left), real(right)]
                guard ids[left] != nil, ids[right] != nil else { continue }
                library.addPair(TabPair(tabIDs: pair))
            case .addVisits(let spaceID, let visits):
                library.takeInHistory(visits.compactMap { visit(from: $0, spaceID: real(spaceID)) })
            case .archive(let id, let tab, let spaceID):
                guard let url = URL(string: tab.url) else { continue }
                let title = tab.customName ?? tab.title ?? url.host() ?? tab.url
                let item = ArchivedTab(url: url, title: title, spaceID: spaceID.map(real), archivedAt: tab.archivedAt ?? .now)
                ids[id] = item.id
                archived.append(item)
            case .addLinkRule(let id, let match, let spaceID):
                if let rule = library.addLinkRule(match: match, spaceID: real(spaceID)) { ids[id] = rule.id }
            case .setSearchEngine(let host):
                if let engine = SearchEngine.matching(host: host) {
                    library.updateSettings { $0.searchEngine = engine }
                } else {
                    tally.searchEngineHost = nil
                }
            }
        }
        library.takeInArchive(archived)
        library.saveNow()
        _ = ImportLedgerFile.save(result.ledger.remapped(ids))
        return (tally, result.firstSpaceID.map(real))
    }

    /// Arc's page as a Spine history entry. Fragments drop, as they do for every visit.
    private static func visit(from page: ImportVisit, spaceID: UUID) -> Visit? {
        guard let raw = URL(string: page.url), let url = History.key(for: raw) else { return nil }
        let recent = page.recentVisits.isEmpty ? [page.lastVisit] : Array(page.recentVisits.prefix(History.recentCap).reversed())
        return Visit(url: url, title: page.title ?? "", spaceID: spaceID, visitCount: max(page.visitCount, 1),
                     firstVisitedAt: min(page.firstVisit, page.lastVisit), lastVisitedAt: page.lastVisit,
                     recentVisits: recent)
    }

    // MARK: Bindings

    /// The cloth each of Arc's Spaces starts with on the preview. A new Space takes the nearest
    /// cloth by hue to its Arc colour that no other Space wears; a grey one, or one with no colour,
    /// is Graphite. A Space joining one already here keeps what it wears.
    static func suggestedBindings(for plan: ImportPlan, outlook: [ImportSpaceOutlook], library: Library) -> [String: SpaceBinding] {
        var worn = Set(library.spaces.map(\.binding))
        var chosen: [String: SpaceBinding] = [:]
        for (space, seen) in zip(plan.spaces, outlook) {
            if let existing = seen.existingSpaceID, let current = library.space(id: existing)?.binding {
                chosen[space.id] = current
                continue
            }
            let binding = nearestBinding(to: space.themeColor, avoiding: worn)
            chosen[space.id] = binding
            worn.insert(binding)
        }
        return chosen
    }

    /// Under 12% saturation, or no colour at all, is Graphite.
    static func nearestBinding(to color: ImportColor?, avoiding worn: Set<SpaceBinding>) -> SpaceBinding {
        guard let color, let hue = hue(of: color, minimumSaturation: 0.12) else { return .graphite }
        let cloths = SpaceBinding.allCases.compactMap { binding -> (SpaceBinding, Double)? in
            guard binding != .graphite, let ink = Self.hue(of: binding.dayInkHex) else { return nil }
            return (binding, distance(hue, ink))
        }.sorted { $0.1 < $1.1 }
        return cloths.first { !worn.contains($0.0) }?.0 ?? cloths.first?.0 ?? .graphite
    }

    private static func hue(of hex: UInt32) -> Double? {
        hue(of: ImportColor(red: Double((hex >> 16) & 0xFF) / 255, green: Double((hex >> 8) & 0xFF) / 255,
                            blue: Double(hex & 0xFF) / 255), minimumSaturation: 0)
    }

    /// Hue in degrees, nil when the colour is too grey to have one.
    private static func hue(of c: ImportColor, minimumSaturation: Double) -> Double? {
        let top = max(c.red, c.green, c.blue)
        let bottom = min(c.red, c.green, c.blue)
        let range = top - bottom
        guard top > 0, range / top >= max(minimumSaturation, 0.0001) else { return nil }
        let h: Double
        if top == c.red {
            h = (c.green - c.blue) / range
        } else if top == c.green {
            h = 2 + (c.blue - c.red) / range
        } else {
            h = 4 + (c.red - c.green) / range
        }
        return (h * 60 + 360).truncatingRemainder(dividingBy: 360)
    }

    private static func distance(_ a: Double, _ b: Double) -> Double {
        let d = abs(a - b).truncatingRemainder(dividingBy: 360)
        return min(d, 360 - d)
    }

    // MARK: Reading

    /// Reads Arc's folder off the main actor. History is copied before it's read, which takes a moment.
    nonisolated static func readFolder(_ url: URL) async -> ImportPlan {
        await Task.detached(priority: .userInitiated) {
            let scoped = url.startAccessingSecurityScopedResource()
            defer { if scoped { url.stopAccessingSecurityScopedResource() } }
            return ArcImport.plan(arcFolder: url)
        }.value
    }

    /// Reads a picked file: the Markdown export or a copy of `StorableSidebar.json`.
    nonisolated static func readFile(_ url: URL) async -> ImportPlan {
        await Task.detached(priority: .userInitiated) {
            let scoped = url.startAccessingSecurityScopedResource()
            defer { if scoped { url.stopAccessingSecurityScopedResource() } }
            return ArcImport.plan(file: url)
        }.value
    }

    #if os(macOS)
    /// True when Arc is on this Mac.
    static var isArcInstalled: Bool {
        NSWorkspace.shared.urlForApplication(withBundleIdentifier: ArcImport.bundleIdentifier) != nil
    }

    /// Asks for Arc's folder with the Mac's own panel, opened on the real one. Nil when cancelled.
    /// The grant lasts for this read only; nothing is kept.
    static func chooseArcFolder() -> URL? {
        let panel = NSOpenPanel()
        panel.canChooseDirectories = true
        panel.canChooseFiles = false
        panel.allowsMultipleSelection = false
        panel.canCreateDirectories = false
        panel.showsHiddenFiles = false
        panel.directoryURL = ArcImport.defaultFolder
        panel.prompt = "Use this folder"
        panel.message = "Spine reads Arc's Spaces, tabs and history from this folder. Nothing in it changes."
        return panel.runModal() == .OK ? panel.url : nil
    }
    #endif
}

/// What earlier imports made, beside state.json. Decoded leniently: a damaged file reads as empty,
/// which at worst lets a second run match by name and address again.
enum ImportLedgerFile {
    private static var fileURL: URL? {
        guard let base = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask).first else {
            return nil
        }
        return base.appendingPathComponent(DebugFlags.dataFolder, isDirectory: true).appendingPathComponent("ArcImport.json")
    }

    static func load() -> ImportLedger {
        guard let url = fileURL, let data = try? Data(contentsOf: url) else { return ImportLedger() }
        return (try? JSONDecoder().decode(ImportLedger.self, from: data)) ?? ImportLedger()
    }

    /// False when the file couldn't be written.
    @discardableResult
    static func save(_ ledger: ImportLedger) -> Bool {
        guard let url = fileURL, let data = try? JSONEncoder().encode(ledger) else { return false }
        do {
            try FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
            try data.write(to: url, options: .atomic)
            return true
        } catch {
            return false
        }
    }
}

#if DEBUG
/// Test-only: imports from a folder without the open panel, and opens the sheet on a given moment.
/// Counts go to arc-import-log.txt in the app's temporary folder.
@MainActor
enum ArcImportDebug {
    /// Set by a stage step for the next sheet that opens.
    static var pending: (moment: String, folder: URL)?

    /// A folder named in a stage step: absolute, or inside the app's temporary folder.
    static func folder(_ path: String) -> URL {
        path.hasPrefix("/") ? URL(fileURLWithPath: path, isDirectory: true)
            : FileManager.default.temporaryDirectory.appendingPathComponent(path, isDirectory: true)
    }

    /// Reads the folder and brings everything in with the preview's starting choices.
    static func run(folder: URL, store: BrowserStore) async {
        let plan = await ArcImporter.readFolder(folder)
        let library = store.library
        let ledger = ImportLedgerFile.load()
        let snapshot = ArcImporter.snapshot(of: library)
        let outlook = ImportMerge.outlook(plan, library: snapshot, ledger: ledger)
        var choices = ImportMerge.defaultChoices(for: plan, library: snapshot, ledger: ledger)
        // As the sheet does: the engine row shows only when Arc's differs from Spine's.
        choices.searchEngine = plan.searchEngineHost.flatMap(SearchEngine.matching(host:)).map { $0 != library.settings.searchEngine } ?? false
        let bindings = ArcImporter.suggestedBindings(for: plan, outlook: outlook, library: library)
        do {
            let outcome = try ArcImporter.apply(plan, choices: choices, bindings: bindings, to: library)
            if let first = outcome.firstSpaceID { store.switchSpace(to: first) }
            let web = plan.visits.filter { URL(string: $0.url).flatMap(History.key(for:)) != nil }
            let pages = Set(web.compactMap { URL(string: $0.url).flatMap(History.key(for:))?.absoluteString })
            let archivable = plan.archive.filter { $0.url.lowercased().hasPrefix("http") }
            log("import: plan spaces \(plan.spaces.count), visits \(plan.visits.count) (web \(web.count), distinct pages \(pages.count)), "
                + "archive \(plan.archive.count) (web \(archivable.count)), extensions \(plan.extensions.count), "
                + "rules \(plan.linkRules.count), skipped \(plan.skipped), unreadable \(plan.unreadableFiles.count); "
                + "tally \(outcome.tally)")
        } catch {
            log("import failed: \(error)")
        }
        log(counts(library))
    }

    static func prepare(_ session: ArcImportSession, store: BrowserStore) {
        guard let pending else { return }
        self.pending = nil
        guard pending.moment != "start" else { return }
        Task {
            await session.read(folder: pending.folder)
            if pending.moment == "done" { session.bringIn(into: store) }
        }
    }

    static func counts(_ library: Library) -> String {
        let kept = library.tabs.filter { $0.tier != .today }
        let spaces = library.spaces.map { "\($0.name)(\($0.binding.rawValue))" }.joined(separator: ", ")
        return "library: spaces [\(spaces)]; essentials \(library.essentials.count); "
            + "pinned \(library.tabs.filter { $0.tier == .pinned }.count); folders \(library.folders.count); "
            + "custom names \(kept.filter { $0.customTitle != nil }.count); bookmarklets \(kept.filter(\.isBookmarklet).count); "
            + "pairs \(library.pairs.count); history \(library.history.visits.count); archive \(library.archive.count); "
            + "link rules \(library.linkRules.count); search \(library.settings.searchEngine.label)"
    }

    static func log(_ line: String) {
        let file = FileManager.default.temporaryDirectory.appendingPathComponent("arc-import-log.txt")
        let text = "\(Date.now.formatted(.iso8601)) \(line)\n"
        if let handle = try? FileHandle(forWritingTo: file) {
            handle.seekToEndOfFile()
            handle.write(Data(text.utf8))
            try? handle.close()
        } else {
            try? Data(text.utf8).write(to: file)
        }
    }
}
#endif
