import SpineImport
import SwiftUI
import UniformTypeIdentifiers

/// One import from Arc, from choosing where its data is to what came over.
@MainActor
@Observable
final class ArcImportSession {
    enum Moment { case start, found, done }

    var moment: Moment = .start
    /// What's being read right now, shown in place of the buttons. Nil when idle.
    var reading: String?
    /// Why the last read came back empty, in a sentence. Shown on the first screen.
    var startNote: String?
    /// What went wrong bringing it in. Nothing changed.
    var failure: String?
    var isPickingFile = false

    private(set) var plan = ImportPlan()
    var choices = ImportChoices() {
        didSet { refreshPreview() }
    }
    var bindings: [String: SpaceBinding] = [:]
    private(set) var outlook: [ImportSpaceOutlook] = []
    /// What would come in with every kind of thing switched on, for the counts on each row.
    private(set) var preview = ImportTally()
    private(set) var tally = ImportTally()

    let library: Library
    private var ledger = ImportLedger()

    init(library: Library) {
        self.library = library
    }

    // MARK: Reading

    #if os(macOS)
    func chooseFolder() {
        guard let folder = ArcImporter.chooseArcFolder() else { return }
        Task { await read(folder: folder) }
    }
    #endif

    func read(folder: URL) async {
        startNote = nil
        reading = "Reading Arc's folder…"
        let plan = await ArcImporter.readFolder(folder)
        reading = nil
        guard !plan.isEmpty else {
            startNote = "That folder holds no Arc data. Arc keeps it in Library ▸ Application Support ▸ Arc."
            return
        }
        load(plan)
    }

    func read(file: URL) async {
        startNote = nil
        reading = "Reading the file…"
        let plan = await ArcImporter.readFile(file)
        reading = nil
        guard !plan.spaces.isEmpty || !plan.favorites.allSatisfy(\.tabs.isEmpty) else {
            startNote = "That file isn't one Spine can read. Use the export from Arc ▸ Settings ▸ Export data, or a copy of StorableSidebar.json."
            return
        }
        load(plan)
    }

    func load(_ plan: ImportPlan) {
        self.plan = plan
        ledger = ImportLedgerFile.load()
        let snapshot = ArcImporter.snapshot(of: library)
        outlook = ImportMerge.outlook(plan, library: snapshot, ledger: ledger)
        bindings = ArcImporter.suggestedBindings(for: plan, outlook: outlook, library: library)
        choices = ImportMerge.defaultChoices(for: plan, library: snapshot, ledger: ledger)
        failure = nil
        moment = .found
    }

    private func refreshPreview() {
        guard moment == .found || !outlook.isEmpty else { return }
        var all = choices
        all.favorites = true
        all.history = true
        all.archive = true
        all.linkRules = true
        all.otherProfileFavorites = true
        all.searchEngine = false
        preview = ImportMerge.merge(plan, choices: all, into: ArcImporter.snapshot(of: library), ledger: ledger).tally
    }

    // MARK: Spaces

    /// The Spaces on the preview: Arc's, less the ones that came in before and were since deleted.
    var spaceRows: [(space: ImportSpace, outlook: ImportSpaceOutlook)] {
        zip(plan.spaces, outlook).filter { $0.1.target != .gone }.map { ($0.0, $0.1) }
    }

    func isOn(_ spaceID: String) -> Bool { choices.spaces.contains(spaceID) }

    /// A Space can be switched on while the library stays within eight.
    func canSwitchOn(_ spaceID: String) -> Bool {
        guard !isOn(spaceID) else { return true }
        var next = choices
        next.spaces.insert(spaceID)
        return ImportMerge.spaceCount(with: next, plan: plan, library: ArcImporter.snapshot(of: library), ledger: ledger)
            <= Library.maximumSpaces
    }

    func setOn(_ on: Bool, _ spaceID: String) {
        if on {
            guard canSwitchOn(spaceID) else { return }
            choices.spaces.insert(spaceID)
        } else {
            choices.spaces.remove(spaceID)
        }
    }

    /// The Space's name as it'll be in Spine: the one it joins, or Arc's.
    func landingName(_ row: ImportSpaceOutlook, arcName: String) -> String {
        row.existingSpaceID.flatMap { library.space(id: $0)?.name } ?? arcName
    }

    /// Where history goes, and the choices for it: the Spaces coming in, then the rest of the library's.
    var historyPlaces: [(ref: ImportSpaceRef, name: String)] {
        var places: [(ImportSpaceRef, String)] = []
        var landed = Set<UUID>()
        for row in spaceRows where isOn(row.space.id) {
            let name = landingName(row.outlook, arcName: row.space.name)
            if let existing = row.outlook.existingSpaceID {
                guard landed.insert(existing).inserted else { continue }
            } else if places.contains(where: { $0.1 == name }) {
                continue
            }
            places.append((.arc(row.space.id), name))
        }
        for space in library.spaces where !landed.contains(space.id) {
            places.append((.existing(space.id), space.name))
        }
        return places
    }

    var historyPlace: (ref: ImportSpaceRef, name: String)? {
        let places = historyPlaces
        if let chosen = choices.historySpace, let place = places.first(where: { $0.ref == chosen }) { return place }
        return places.first
    }

    /// The first Space coming in, where other profiles' Favorites are filed.
    var firstLandingName: String? {
        spaceRows.first { isOn($0.space.id) }.map { landingName($0.outlook, arcName: $0.space.name) }
    }

    // MARK: Search

    /// Arc's engine, when it's one Spine knows and isn't the one Spine uses now.
    var arcEngine: SearchEngine? {
        guard let host = plan.searchEngineHost, let engine = SearchEngine.matching(host: host),
              engine != library.settings.searchEngine else { return nil }
        return engine
    }

    // MARK: Bringing it in

    func bringIn(into store: BrowserStore) {
        var final = choices
        final.searchEngine = choices.searchEngine && arcEngine != nil
        final.historySpace = historyPlace?.ref
        do {
            let outcome = try ArcImporter.apply(plan, choices: final, bindings: bindings, to: library)
            tally = outcome.tally
            if let first = outcome.firstSpaceID { store.switchSpace(to: first) }
            failure = nil
            moment = .done
        } catch {
            failure = "Spine couldn't save its note of what came in, so nothing changed. Try again in a moment."
        }
    }

    /// Extensions from Arc, each once.
    var extensions: [ImportExtension] {
        var seen = Set<String>()
        return plan.extensions.filter { seen.insert($0.id).inserted }
    }
}

/// Settings ▸ Bring in from Arc, or "import" in the command bar. One sheet, three moments:
/// where Arc's data is, what was found, and what came over.
struct ImportSheet: View {
    @Environment(BrowserStore.self) private var store
    @Environment(\.palette) private var p
    @State private var session: ArcImportSession?

    var body: some View {
        Group {
            if let session {
                ImportMoments(session: session)
            } else {
                Color.clear
            }
        }
        #if os(macOS)
        .frame(width: 560)
        #endif
        .background(p.page)
        .onAppear {
            guard session == nil else { return }
            let made = ArcImportSession(library: store.library)
            #if DEBUG
            ArcImportDebug.prepare(made, store: store)
            #endif
            session = made
        }
    }
}

private struct ImportMoments: View {
    @Bindable var session: ArcImportSession
    @Environment(BrowserStore.self) private var store
    @Environment(\.palette) private var p

    var body: some View {
        content
            .fileImporter(isPresented: $session.isPickingFile, allowedContentTypes: Self.exportTypes) { result in
                guard case .success(let url) = result else { return }
                Task { await session.read(file: url) }
            }
    }

    @ViewBuilder
    private var content: some View {
        switch session.moment {
        case .start:
            card { StartMoment(session: session) }
        case .found:
            #if os(macOS)
            ScrollView { card { FoundMoment(session: session) } }
                .frame(height: 680)
            #else
            ScrollView { card { FoundMoment(session: session) } }
            #endif
        case .done:
            #if os(macOS)
            card { DoneMoment(session: session) }
            #else
            ScrollView { card { DoneMoment(session: session) } }
            #endif
        }
    }

    private func card<Content: View>(@ViewBuilder _ content: () -> Content) -> some View {
        content()
            .padding(28)
            .frame(maxWidth: 560, alignment: .leading)
            .frame(maxWidth: .infinity)
    }

    /// The Markdown export, or a copy of the sidebar file.
    static let exportTypes: [UTType] = [.json, .plainText, .text, UTType(filenameExtension: "md") ?? .plainText]
}

// MARK: - Moments

private struct ImportHeader: View {
    let title: String
    let action: String
    let close: () -> Void

    @Environment(\.palette) private var p

    var body: some View {
        HStack(alignment: .firstTextBaseline) {
            Text(title)
                .font(.system(.title2, design: .serif).weight(.semibold))
                .foregroundStyle(p.text)
                .accessibilityAddTraits(.isHeader)
            Spacer(minLength: 12)
            Button(action, action: close)
                .buttonStyle(.plain)
                .font(.body.weight(.semibold))
                .foregroundStyle(p.accent)
                .frame(minHeight: 44)
                .contentShape(Rectangle())
                .keyboardShortcut(.cancelAction)
        }
    }
}

/// The one verdigris button.
private struct PrimaryButton: View {
    let title: String
    let action: () -> Void

    @Environment(\.palette) private var p

    var body: some View {
        Button(action: action) {
            Text(title)
                .font(.body.weight(.semibold))
                .foregroundStyle(p.onAccent)
                .frame(maxWidth: .infinity, minHeight: 48)
                .background(p.accent, in: Capsule())
                .contentShape(Capsule())
        }
        .buttonStyle(.plain)
        .keyboardShortcut(.defaultAction)
    }
}

/// A line of fine print under a hairline: a heading and a sentence.
private struct NoteBlock<Heading: View>: View {
    @ViewBuilder let heading: Heading
    let text: String

    @Environment(\.palette) private var p

    var body: some View {
        VStack(alignment: .leading, spacing: 4) {
            heading
            Text(text)
                .font(.footnote)
                .foregroundStyle(p.textSecondary)
                .fixedSize(horizontal: false, vertical: true)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(.top, 16)
        .overlay(alignment: .top) { Hairline() }
    }
}

private struct StartMoment: View {
    let session: ArcImportSession
    @Environment(BrowserStore.self) private var store
    @Environment(\.palette) private var p

    /// Arc's own folder is the way in only on a Mac with Arc on it.
    private var readsFolder: Bool {
        #if os(macOS)
        ArcImporter.isArcInstalled
        #else
        false
        #endif
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 22) {
            ImportHeader(title: "Bring in from Arc", action: "Not now") { store.isImportOpen = false }
            Text("Your Spaces, Favorites, Pinned tabs and folders, the names you gave tabs, and your history can all come over. Nothing in Arc changes.")
                .font(.body)
                .lineSpacing(4)
                .foregroundStyle(p.text)
                .fixedSize(horizontal: false, vertical: true)

            VStack(alignment: .leading, spacing: 10) {
                if let reading = session.reading {
                    HStack(spacing: 10) {
                        ProgressView().controlSize(.small)
                        Text(reading).font(.body).foregroundStyle(p.textSecondary)
                    }
                    .frame(maxWidth: .infinity, minHeight: 48)
                    .accessibilityElement(children: .combine)
                } else if readsFolder {
                    #if os(macOS)
                    PrimaryButton(title: "Choose Arc's folder…") { session.chooseFolder() }
                    #endif
                } else {
                    PrimaryButton(title: "Use an export file…") { session.isPickingFile = true }
                }
                if let note = session.startNote {
                    Text(note)
                        .font(.footnote)
                        .foregroundStyle(p.danger)
                        .fixedSize(horizontal: false, vertical: true)
                } else if readsFolder {
                    Text("The Mac asks before Spine can read it. The panel opens on the right folder: Library ▸ Application Support ▸ Arc.")
                        .font(.footnote)
                        .foregroundStyle(p.textSecondary)
                        .fixedSize(horizontal: false, vertical: true)
                } else {
                    Text("The file from Arc ▸ Settings ▸ Export data. It has your Spaces, Favorites and Pinned tabs, without names or history.")
                        .font(.footnote)
                        .foregroundStyle(p.textSecondary)
                        .fixedSize(horizontal: false, vertical: true)
                }
            }

            if readsFolder {
                NoteBlock(heading: {
                    Button("Use an export file instead…") { session.isPickingFile = true }
                        .buttonStyle(.plain)
                        .font(.subheadline.weight(.semibold))
                        .foregroundStyle(p.accent)
                        .contentShape(Rectangle().inset(by: -10))
                        .disabled(session.reading != nil)
                }, text: "The file from Arc ▸ Settings ▸ Export data. It has your Spaces, Favorites and Pinned tabs, without names or history. On iPhone and iPad it's the only way in.")
            }

            NoteBlock(heading: {
                Text("Passwords stay where they are")
                    .font(.subheadline.weight(.semibold))
                    .foregroundStyle(p.text)
            }, text: "Spine fills passwords from the Passwords app. Export yours from Arc ▸ Settings ▸ Passwords, then import the file there.")
        }
    }
}

private struct FoundMoment: View {
    @Bindable var session: ArcImportSession
    @Environment(BrowserStore.self) private var store
    @Environment(\.palette) private var p

    var body: some View {
        let preview = session.preview
        VStack(alignment: .leading, spacing: 18) {
            ImportHeader(title: "Found in Arc", action: "Not now") { store.isImportOpen = false }

            if !session.spaceRows.isEmpty {
                SettingsSection(title: "Spaces") {
                    ForEach(session.spaceRows, id: \.space.id) { row in
                        SpaceRow(session: session, space: row.space, outlook: row.outlook)
                    }
                }
            }

            SettingsSection(title: "And with them") {
                if preview.essentials > 0 {
                    SwitchRow(title: "Favorites", detail: "\(count(preview.essentials, "tab")) become Essentials",
                              isOn: $session.choices.favorites)
                }
                if preview.visits > 0 {
                    HistoryRow(session: session, pages: preview.visits)
                }
                if preview.archived > 0 {
                    SwitchRow(title: "Archive", detail: "\(count(preview.archived, "tab")) you closed or Arc shelved",
                              isOn: $session.choices.archive)
                }
                if let engine = session.arcEngine {
                    SwitchRow(title: "Search with \(engine.label)",
                              detail: "As you do in Arc. Spine uses \(store.settings.searchEngine.label) until you say.",
                              isOn: $session.choices.searchEngine)
                }
                if preview.linkRules > 0 {
                    SwitchRow(title: "Link rules",
                              detail: "\(count(preview.linkRules, "rule")) for where links from other apps open",
                              isOn: $session.choices.linkRules)
                }
                if preview.otherFavorites > 0, let place = session.firstLandingName {
                    SwitchRow(title: "Favorites from another Arc profile",
                              detail: "\(count(preview.otherFavorites, "tab")), filed in a folder in \(place)",
                              isOn: $session.choices.otherProfileFavorites)
                }
            }

            VStack(spacing: 10) {
                if let failure = session.failure {
                    Text(failure)
                        .font(.footnote)
                        .foregroundStyle(p.danger)
                        .multilineTextAlignment(.center)
                        .fixedSize(horizontal: false, vertical: true)
                }
                PrimaryButton(title: "Bring it in") { session.bringIn(into: store) }
                if let unread = unreadNote {
                    Text(unread)
                        .font(.footnote)
                        .foregroundStyle(p.textSecondary)
                        .multilineTextAlignment(.center)
                        .fixedSize(horizontal: false, vertical: true)
                }
            }
            .frame(maxWidth: .infinity)
            .padding(.top, 4)
        }
    }

    private var unreadNote: String? {
        let plan = session.plan
        var parts: [String] = []
        if plan.skipped == 1 { parts.append("1 item couldn't be read and stays in Arc.") }
        if plan.skipped > 1 { parts.append("\(plan.skipped.formatted()) items couldn't be read and stay in Arc.") }
        if plan.unreadableFiles.count == 1 { parts.append("One of Arc's files couldn't be read.") }
        if plan.unreadableFiles.count > 1 { parts.append("\(plan.unreadableFiles.count) of Arc's files couldn't be read.") }
        return parts.isEmpty ? nil : parts.joined(separator: " ")
    }
}

/// A Settings row with its switch at the trailing edge, as the board draws it on every platform.
private struct SwitchRow: View {
    let title: String
    let detail: String
    @Binding var isOn: Bool

    @Environment(\.palette) private var p

    var body: some View {
        HStack(spacing: 12) {
            VStack(alignment: .leading, spacing: 2) {
                Text(title).font(.body).foregroundStyle(p.text)
                Text(detail)
                    .font(.footnote)
                    .foregroundStyle(p.textSecondary)
                    .fixedSize(horizontal: false, vertical: true)
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            Toggle(title, isOn: $isOn)
                .labelsHidden()
                .toggleStyle(.switch)
                .tint(p.accent)
        }
        .modifier(RowChrome(padding: 11))
    }
}

private struct SpaceRow: View {
    let session: ArcImportSession
    let space: ImportSpace
    let outlook: ImportSpaceOutlook

    @Environment(\.palette) private var p

    var body: some View {
        let isOn = session.isOn(space.id)
        let canTurnOn = session.canSwitchOn(space.id)
        let binding = session.bindings[space.id] ?? .graphite
        HStack(spacing: 12) {
            Text(space.emoji ?? "✳️")
                .font(.system(size: 22))
                .frame(width: 28)
                .accessibilityHidden(true)
            VStack(alignment: .leading, spacing: 2) {
                Text(space.name)
                    .font(.body)
                    .foregroundStyle(canTurnOn ? p.text : p.textTertiary)
                Text(detail(canTurnOn: canTurnOn))
                    .font(.footnote)
                    .foregroundStyle(canTurnOn ? p.textSecondary : p.textTertiary)
                    .fixedSize(horizontal: false, vertical: true)
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            .accessibilityElement(children: .combine)

            Menu {
                Picker("Binding", selection: Binding(get: { binding }, set: { session.bindings[space.id] = $0 })) {
                    ForEach(SpaceBinding.allCases) { cloth in
                        Text(cloth.label).tag(cloth)
                    }
                }
                .pickerStyle(.inline)
            } label: {
                ClothChip(binding: binding)
            }
            .menuStyle(.button)
            .buttonStyle(.plain)
            .menuIndicator(.hidden)
            .fixedSize()
            .frame(minHeight: 44)
            .accessibilityLabel("Binding for \(space.name): \(binding.label)")

            Toggle("Bring in \(space.name)", isOn: Binding(get: { isOn }, set: { session.setOn($0, space.id) }))
                .labelsHidden()
                .toggleStyle(.switch)
                .tint(p.accent)
                .disabled(!canTurnOn)
        }
        .padding(.vertical, 12)
        .frame(maxWidth: .infinity, alignment: .leading)
        .overlay(alignment: .bottom) { Hairline() }
    }

    private func detail(canTurnOn: Bool) -> String {
        var what: String
        switch (outlook.tabs, outlook.folders) {
        case (0, 0): what = outlook.existingSpaceID == nil ? "Empty" : "Nothing new"
        case (let tabs, 0): what = count(tabs, "tab")
        case (0, let folders): what = count(folders, "folder")
        case (let tabs, let folders): what = "\(count(tabs, "tab")), \(count(folders, "folder"))"
        }
        let landing = outlook.existingSpaceID.map { _ in "Joins your \(session.landingName(outlook, arcName: space.name))" }
            ?? (canTurnOn ? "A new Space" : "No room: Spine holds eight Spaces")
        return "\(what) · \(landing)"
    }
}

/// The binding a Space will wear: a slip of its tint with a dot and the name in its ink.
private struct ClothChip: View {
    let binding: SpaceBinding
    @Environment(\.palette) private var p

    var body: some View {
        HStack(spacing: 6) {
            Circle().fill(binding.ink(p)).frame(width: 10, height: 10)
            Text(binding.label)
                .font(.footnote.weight(.semibold))
                .foregroundStyle(binding.ink(p))
        }
        .padding(.horizontal, 10)
        .padding(.vertical, 5)
        .background(binding.tint(p), in: Capsule())
        .contentShape(Capsule())
    }
}

private struct HistoryRow: View {
    @Bindable var session: ArcImportSession
    let pages: Int

    @Environment(\.palette) private var p

    var body: some View {
        let place = session.historyPlace
        HStack(spacing: 12) {
            VStack(alignment: .leading, spacing: 2) {
                Text("History").font(.body).foregroundStyle(p.text)
                HStack(spacing: 0) {
                    Text("\(count(pages, "page")), kept in ")
                        .font(.footnote)
                        .foregroundStyle(p.textSecondary)
                    Menu {
                        Picker("Kept in", selection: Binding(
                            get: { place?.ref ?? .arc("") },
                            set: { session.choices.historySpace = $0 }
                        )) {
                            ForEach(session.historyPlaces, id: \.ref) { option in
                                Text(option.name).tag(option.ref)
                            }
                        }
                        .pickerStyle(.inline)
                    } label: {
                        Text("\(place?.name ?? "") ▾")
                            .font(.footnote.weight(.semibold))
                            .foregroundStyle(p.accent)
                            // A bigger target than the words, without making the line taller.
                            .contentShape(Rectangle().inset(by: -10))
                    }
                    .menuStyle(.button)
                    .buttonStyle(.plain)
                    .menuIndicator(.hidden)
                    .fixedSize()
                    .accessibilityLabel("History kept in \(place?.name ?? "")")
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            Toggle("History", isOn: $session.choices.history)
                .labelsHidden()
                .toggleStyle(.switch)
                .tint(p.accent)
        }
        .modifier(RowChrome(padding: 11))
    }
}

private struct DoneMoment: View {
    let session: ArcImportSession
    @Environment(BrowserStore.self) private var store
    @Environment(\.palette) private var p

    var body: some View {
        VStack(alignment: .leading, spacing: 20) {
            ImportHeader(title: "It's all here", action: "Done") { store.isImportOpen = false }
            Text(summary)
                .font(.body)
                .lineSpacing(4)
                .foregroundStyle(p.text)
                .fixedSize(horizontal: false, vertical: true)

            if !session.extensions.isEmpty {
                VStack(alignment: .leading, spacing: 0) {
                    SettingsSection(title: "Extensions you had in Arc") {
                        ForEach(session.extensions) { found in
                            extensionRow(found)
                        }
                    }
                    Text("Add opens the extension's page on the Chrome Web Store.")
                        .font(.footnote)
                        .foregroundStyle(p.textSecondary)
                        .padding(.top, 8)
                }
            }
        }
    }

    private func extensionRow(_ found: ImportExtension) -> some View {
        HStack(spacing: 12) {
            Text(found.name)
                .font(.body)
                .foregroundStyle(p.text)
                .frame(maxWidth: .infinity, alignment: .leading)
            if store.library.extensions.isInstalled(found.id) {
                Text("Added")
                    .font(.subheadline)
                    .foregroundStyle(p.textSecondary)
            } else {
                Button {
                    store.isImportOpen = false
                    // As "Find extensions" does: the store page shows, not Settings over it.
                    store.isSettingsOpen = false
                    store.newTab(url: found.webStoreURL)
                } label: {
                    Text("Add")
                        .font(.subheadline.weight(.semibold))
                        .foregroundStyle(p.accentStrong)
                        .padding(.horizontal, 14)
                        .padding(.vertical, 6)
                        .background(p.accentSoft, in: Capsule())
                        .contentShape(Rectangle().inset(by: -8))
                }
                .buttonStyle(.plain)
                .accessibilityLabel("Add \(found.name)")
                .accessibilityHint("Opens its page on the Chrome Web Store")
            }
        }
        .frame(maxWidth: .infinity, minHeight: 44, alignment: .leading)
        .padding(.vertical, 2)
        .overlay(alignment: .bottom) { Hairline() }
    }

    private var summary: String {
        let tally = session.tally
        var parts: [String] = []
        if tally.spaces > 0 { parts.append(count(tally.spaces, "Space")) }
        if tally.tabs > 0 { parts.append(count(tally.tabs, "tab")) }
        if tally.folders > 0 { parts.append(count(tally.folders, "folder")) }
        if tally.archived > 0 { parts.append(count(tally.archived, "archived tab")) }
        if tally.linkRules > 0 { parts.append(count(tally.linkRules, "link rule")) }
        if tally.visits > 0 { parts.append("\(tally.visits.formatted()) \(tally.visits == 1 ? "page" : "pages") of history") }
        var text: String
        switch parts.count {
        case 0: text = "Nothing new came over: everything from Arc is already here."
        case 1: text = "\(parts[0]) came over."
        default: text = "\(parts.dropLast().joined(separator: ", ")) and \(parts.last!) came over."
        }
        if let host = tally.searchEngineHost, let engine = SearchEngine.matching(host: host) {
            text += " Searches go to \(engine.label) now."
        }
        if !parts.isEmpty {
            text += " Run it again any time: only what's new comes in, and nothing you changed here is undone."
        }
        return text
    }
}

/// "1 tab", "1,002 tabs".
private func count(_ n: Int, _ noun: String) -> String {
    "\(n.formatted()) \(n == 1 ? noun : noun + "s")"
}
