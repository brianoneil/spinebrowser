import SpineSync
import SwiftUI

/// One field for addresses, search, tab switching, the archive and commands.
/// It floats over the focused page. Tabs first, then actions, so you switch instead of duplicating.
struct CommandBar: View {
    /// Room the panel leaves above and to its right for controls floating over the page. The scrim
    /// still covers it.
    var leadingClearance: CGFloat = 0
    var topClearance: CGFloat = 0
    var trailingClearance: CGFloat = 0

    @Environment(BrowserStore.self) private var store

    var body: some View {
        // A command can lead straight into the chooser, or a new partner into a fresh address.
        // Each gets a clean query, selection and native text field.
        CommandPanel(leadingClearance: leadingClearance, topClearance: topClearance,
                     trailingClearance: trailingClearance)
            .id(store.isChoosingPair)
    }
}

private struct CommandPanel: View {
    let leadingClearance: CGFloat
    let topClearance: CGFloat
    let trailingClearance: CGFloat

    @Environment(BrowserStore.self) private var store
    @Environment(\.palette) private var p
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    /// What you typed. The field may show more: a completion, selected after it.
    @State private var query = ""
    /// Just deleted, so no completion until the next character typed.
    @State private var isDeleting = false
    /// Global y of the keyboard's top edge; infinity while it's away.
    @State private var keyboardTop: CGFloat = .infinity
    @State private var selection = CommandSelection()
    @State private var resultsHeight: CGFloat = 0
    /// iOS says a link is on the clipboard. Checking doesn't read it, so no paste alert shows.
    @State private var clipboardHasLink = false

    var body: some View {
        let space = store.activeSpace
        let completion = currentCompletion
        let sections = CommandModel.sections(for: query, in: store, clipboardHasLink: clipboardHasLink, completion: completion)
        let rows = sections.flatMap(\.results)
        let active = selection.active(in: rows, query: query)
        GeometryReader { geo in
            // Results stop above the keyboard and scroll when they don't fit.
            let top = geo.frame(in: .global).minY
            let visible = min(geo.size.height, keyboardTop - top)
            // On the Mac the address is in the bar above, so the panel drops in just under it.
            let panelTop: CGFloat = (Platform.isMac ? 10 : 54) + topClearance
            let resultsMax = max(88, visible - panelTop - 57 - 16)
            ZStack(alignment: .top) {
                p.scrim
                    .contentShape(Rectangle())
                    .onTapGesture { dismiss() }
                    .accessibilityLabel(store.isChoosingPair ? "Cancel pairing" : "Dismiss command bar")
                    .accessibilityAddTraits(.isButton)
                    // The panel covers the scrim's centre, so assistive activation needs its own action.
                    .accessibilityAction { dismiss() }

                VStack(spacing: 0) {
                    field(space, suffix: active?.id == rows.first?.id ? completion?.suffix ?? "" : "", rows: rows, active: active)
                    if !sections.isEmpty {
                        Rectangle().fill(p.line).frame(height: 1)
                        ScrollViewReader { proxy in
                            ScrollView {
                                results(sections, top: active, binding: space.binding)
                                    .onGeometryChange(for: CGFloat.self) { $0.size.height } action: { resultsHeight = $0 }
                            }
                            .scrollBounceBehavior(.basedOnSize)
                            .frame(height: min(resultsHeight, resultsMax))
                            .onChange(of: active?.id) { _, id in
                                if let id { proxy.scrollTo(id) }
                            }
                            .onChange(of: query) { _, _ in
                                proxy.scrollTo("results-start", anchor: .top)
                            }
                        }
                    }
                }
                .background(p.raised, in: RoundedRectangle(cornerRadius: Metrics.cardRadius, style: .continuous))
                .clipShape(RoundedRectangle(cornerRadius: Metrics.cardRadius, style: .continuous))
                .overlay {
                    if p.isDark {
                        RoundedRectangle(cornerRadius: Metrics.cardRadius, style: .continuous).strokeBorder(p.line, lineWidth: 1)
                    }
                }
                .shadow(color: Color(hex: 0x221D18, opacity: p.isDark ? 0 : 0.18), radius: 24, y: 12)
                .frame(maxWidth: 480)
                .padding(.horizontal, 16)
                .padding(.leading, leadingClearance)
                .padding(.trailing, trailingClearance)
                .padding(.top, panelTop)
                .frame(maxWidth: .infinity)
            }
        }
        .task { await checkClipboard() }
        .onReceive(NotificationCenter.default.publisher(for: Platform.pasteboardChanged)) { _ in
            Task { await checkClipboard() }
        }
        .onReceive(NotificationCenter.default.publisher(for: Platform.appDidBecomeActive)) { _ in
            Task { await checkClipboard() }
        }
        .onReceive(NotificationCenter.default.publisher(for: Platform.keyboardWillChangeFrame)) { note in
            withAnimation(.easeOut(duration: 0.25)) { keyboardTop = Platform.keyboardTop(from: note) ?? .infinity }
        }
        .onReceive(NotificationCenter.default.publisher(for: Platform.keyboardWillHide)) { _ in
            withAnimation(.easeOut(duration: 0.25)) { keyboardTop = .infinity }
        }
        #if os(macOS)
        .onExitCommand { dismiss() }
        #endif
    }

    private func results(_ sections: [CommandSection], top: CommandResult?, binding: SpaceBinding) -> some View {
        VStack(alignment: .leading, spacing: 4) {
            Color.clear.frame(height: 0).id("results-start")
            ForEach(sections) { section in
                Group {
                    if store.isChoosingPair {
                        Text(section.title)
                            .font(Typeface.rowActive)
                            .foregroundStyle(p.text)
                            .lineLimit(2)
                            .frame(maxWidth: .infinity, alignment: .leading)
                    } else {
                        SectionLabel(text: section.title, color: p.textSecondary)
                    }
                }
                .padding(.horizontal, 12)
                .padding(.top, 12)
                .padding(.bottom, 2)
                ForEach(section.results) { result in
                    CommandRow(result: result, isTop: result.id == top?.id, binding: binding) {
                        run(result)
                    }
                    .id(result.id)
                    .accessibilityAddTraits(result.id == top?.id ? .isSelected : [])
                }
            }
        }
        .padding(.horizontal, 8)
        .padding(.bottom, 10)
    }

    private var currentCompletion: CommandCompletion? {
        isDeleting ? nil : CommandModel.completion(for: query, in: store)
    }

    private func field(_ space: Space, suffix: String, rows: [CommandResult], active: CommandResult?) -> some View {
        HStack(spacing: 10) {
            Image(systemName: "magnifyingglass")
                .font(.system(size: 15, weight: .bold))
                .foregroundStyle(space.binding.ink(p))
            CompletingTextField(
                placeholder: store.isChoosingPair ? "Find a tab" : "Search or command",
                text: Binding(get: { query }, set: { value in
                    selection = CommandSelection()
                    query = value
                }),
                isDeleting: $isDeleting, suffix: suffix,
                textColor: p.text, tint: p.accent, highlight: space.binding.tint(p),
                onMove: { step in
                    selection.move(step, in: rows, query: query)
                },
                onCancel: dismiss
            ) {
                // A fast Return can arrive before the text field has rendered its last edit.
                let latest = CommandModel.sections(
                    for: query, in: store, clipboardHasLink: clipboardHasLink, completion: currentCompletion
                ).flatMap(\.results)
                if let result = selection.active(in: latest, query: query) {
                    run(result)
                } else if !store.isChoosingPair {
                    dismiss()
                }
            }
            .accessibilityLabel(store.isChoosingPair ? "Find a tab to pair with the current tab" : "Search or command")
            if store.isChoosingPair {
                Button("Cancel") { dismiss() }
                    .buttonStyle(.plain)
                    .font(Typeface.rowActive)
                    .foregroundStyle(p.accent)
                    .frame(minHeight: 44)
            } else {
                if selection.id != nil, active != nil {
                    Text("↑↓  ↩")
                        .font(Typeface.footnote)
                        .foregroundStyle(p.textSecondary)
                        .fixedSize()
                        .accessibilityHidden(true)
                }
                // Names where the result will land.
                Text(space.name.uppercased())
                    .lineLimit(1)
                    .truncationMode(.tail)
                    .font(Typeface.sectionLabel)
                    .tracking(0.66)
                    .foregroundStyle(space.binding.ink(p))
                    .padding(.vertical, 4)
                    .padding(.horizontal, 8)
                    .background(space.binding.tint(p), in: RoundedRectangle(cornerRadius: 6, style: .continuous))
            }
        }
        .padding(.horizontal, 18)
        .frame(height: 56)
    }

    private func run(_ result: CommandResult) {
        let forceNewTab = Platform.commandKeyHeld
        withAnimation(Motion.spring(reduce: reduceMotion)) {
            if !store.isChoosingPair { store.isCommandBarOpen = false }
            CommandModel.run(result, in: store, forceNewTab: forceNewTab)
        }
    }

    private func checkClipboard() async {
        guard !store.isChoosingPair else { return }
        clipboardHasLink = await Clipboard.hasLink()
    }

    private func dismiss() {
        withAnimation(Motion.spring(reduce: reduceMotion)) { store.isCommandBarOpen = false }
    }
}

/// A late clipboard or history result can shift indices. Follow the chosen row by identity.
struct CommandSelection {
    private(set) var id: String?

    func active(in rows: [CommandResult], query: String) -> CommandResult? {
        if let id { return rows.first { $0.id == id } }
        return query.trimmingCharacters(in: .whitespaces).isEmpty ? nil : rows.first
    }

    mutating func move(_ step: Int, in rows: [CommandResult], query: String) {
        guard !rows.isEmpty else { return }
        let currentID = active(in: rows, query: query)?.id
        let index = rows.firstIndex { $0.id == currentID } ?? (step > 0 ? -1 : rows.count)
        id = rows[min(max(0, index + step), rows.count - 1)].id
    }
}

private struct CommandRow: View {
    let result: CommandResult
    let isTop: Bool
    let binding: SpaceBinding
    let action: () -> Void

    @Environment(\.palette) private var p

    var body: some View {
        Button(action: action) {
            HStack(spacing: 12) {
                icon
                VStack(alignment: .leading, spacing: 0) {
                    Text(result.title)
                        // An address is the destination itself, so it reads a size up from the rows around it.
                        .font(result.isDestination ? Typeface.destination : isTop ? Typeface.rowActive : Typeface.row)
                        .foregroundStyle(p.text)
                        .lineLimit(1)
                        .truncationMode(result.isDestination ? .middle : .tail)
                    if let subtitle = result.subtitle {
                        Text(subtitle)
                            .font(Typeface.footnote)
                            .foregroundStyle(result.isArchive ? p.time : p.textSecondary)
                            .lineLimit(1)
                    }
                }
                Spacer(minLength: 8)
                if let trailing = result.trailing {
                    Text(trailing).font(Typeface.footnoteStrong).foregroundStyle(binding.ink(p))
                }
            }
            .padding(.horizontal, 12)
            .frame(minHeight: 44)
            .background {
                if isTop {
                    RoundedRectangle(cornerRadius: 10, style: .continuous).fill(binding.tint(p))
                }
            }
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityLabel(result.spokenTitle ?? result.title)
    }

    @ViewBuilder
    private var icon: some View {
        if result.isDestination {
            // A bare arrow, quieter than the address it points at.
            Image(systemName: "arrow.right")
                .font(.system(size: 15, weight: .semibold))
                .foregroundStyle(p.textSecondary)
                .frame(width: 24, height: 24)
        } else {
            glyph
        }
    }

    @ViewBuilder
    private var glyph: some View {
        switch result.kind {
        case .tab(let tab), .pairWith(let tab?):
            FaviconView(tab: tab, size: 24)
        case .visit(let visit):
            FaviconView(visit: visit, size: 24)
        case .archived(let item):
            FaviconView(archived: item, size: 24)
                .overlay(alignment: .bottomTrailing) {
                    Image(systemName: "clock.fill")
                        .font(.system(size: 9))
                        .foregroundStyle(p.time)
                        .background(Circle().fill(p.raised).padding(-1.5))
                        .offset(x: 3, y: 3)
                }
        default:
            Image(systemName: result.symbol)
                .font(.system(size: 12, weight: .semibold))
                .foregroundStyle(p.text)
                .frame(width: 24, height: 24)
                .background(p.sunken, in: RoundedRectangle(cornerRadius: 6, style: .continuous))
        }
    }
}

// MARK: - Model

/// The rest of an address the field fills in, and where Return then goes.
struct CommandCompletion {
    let suffix: String
    let result: CommandResult
}

private extension String {
    var nilIfEmpty: String? { isEmpty ? nil : self }
}

struct CommandSection: Identifiable {
    let title: String
    let results: [CommandResult]
    var id: String { title }
}

struct CommandResult: Identifiable {
    enum Kind {
        case tab(BrowserTab)
        case open(URL)
        case visit(Visit)
        case pasteAndGo
        case archived(ArchivedTab)
        /// A tab open on another device.
        case remote(URL)
        case pin(UUID), unpin(UUID)
        case moveToSpace(UUID, UUID)
        case togglePair
        case pairWith(BrowserTab?)
        case archiveToday
        case showArchive
        case showHistory
        case showDownloads
        case showSettings, manageExtensions
        case importFromArc
        case findExtensions
        case newTab
        case spine(SpineState)
        case reader(UUID)
        case mute(UUID), pictureInPicture(UUID)
        case renameTab(UUID)
        case editSpace
        case newSpace
        case newFolder
        case routeLinks(host: String, spaceID: UUID)
        /// A typed `javascript:` address, offered as a bookmarklet to keep. Never run from here.
        case keepBookmarklet(String)
        /// Copy Link, Duplicate and the way back to a saved address. See TabActions.
        case tabAction(TabAction)
        /// Opens or closes a private window.
        case privateWindow(PrivateWindowAction)
    }

    let id: String
    let kind: Kind
    let title: String
    var subtitle: String?
    var trailing: String?
    var symbol = "arrow.right"
    /// An address you typed: the row shows an arrow and the address, nothing else.
    var isDestination = false
    /// What VoiceOver reads when the title alone doesn't say what the row does.
    var spokenTitle: String?
    /// Other words the command answers to, matched like its title.
    var keywords: String?
    /// Whether opening this result switches to a tab that already shows its page. A search always
    /// runs, even when an earlier search left the same results page open.
    var reusesOpenTab = true

    var isArchive: Bool {
        if case .archived = kind { return true }
        return false
    }
}

@MainActor
enum CommandModel {
    static func sections(
        for rawQuery: String, in store: BrowserStore, clipboardHasLink: Bool = false, completion: CommandCompletion? = nil
    ) -> [CommandSection] {
        let query = rawQuery.trimmingCharacters(in: .whitespaces)
        if store.isChoosingPair { return [pairChoices(for: query, in: store)] }
        var sections: [CommandSection] = []

        // A script address isn't searched for or gone to. The one thing to do with it is keep it.
        if Bookmarklet.isScriptText(query) {
            // A private window keeps nothing, a bookmarklet included.
            if store.isPrivate { return [] }
            let keep = CommandResult(
                id: "keep-bookmarklet", kind: .keepBookmarklet(query), title: "Keep as a bookmarklet",
                subtitle: "Pinned in \(store.activeSpace.name). Tap it there to run it.", symbol: "curlybraces"
            )
            return [CommandSection(title: "Bookmarklet", results: [keep])]
        }

        // The address the field finished leads, or else the address as typed: Return goes
        // where the field says. An address already open as a tab comes forward instead, the way
        // Arc's command bar switches instead of opening a copy.
        let leading = query.isEmpty ? nil : completion?.result ?? goTo(query, in: store)
        let top: CommandResult? = leading.map { result in
            guard case .open(let url) = result.kind,
                  let tab = store.openTab(showing: url, besides: store.focusedTab?.id) else { return result }
            return CommandResult(
                id: "switch-\(tab.id)", kind: .tab(tab), title: tab.displayTitle,
                subtitle: place(of: tab, in: store), trailing: "Switch",
                spokenTitle: "Switch to \(tab.displayTitle)"
            )
        }
        let topTabID: UUID? = if case .tab(let tab) = top?.kind { tab.id } else { nil }
        let tabs = openTabs(matching: query, in: store).filter { result in
            guard case .tab(let tab) = result.kind else { return true }
            return tab.id != topTabID
        }
        let actions = actions(matching: query, in: store)
        let tabSection = tabs.isEmpty ? nil : CommandSection(title: "Open tabs", results: tabs)
        let actionSection = actions.isEmpty ? nil : CommandSection(title: "Actions", results: actions)

        if query.isEmpty {
            if clipboardHasLink {
                let paste = CommandResult(
                    id: "paste", kind: .pasteAndGo, title: "Go to copied link\(side(in: store))", symbol: "doc.on.clipboard"
                )
                sections.append(CommandSection(title: "Clipboard", results: [paste]))
            }
            if let tabSection { sections.append(tabSection) }
            let frequent = frequentSites(in: store, besides: tabs)
            if !frequent.isEmpty { sections.append(CommandSection(title: "Frequent", results: frequent)) }
            let recent = recentVisits(in: store, besides: frequent)
            if !recent.isEmpty { sections.append(CommandSection(title: "Recent", results: recent)) }
            let remote = remoteTabs(matching: "", in: store)
            if !remote.isEmpty { sections.append(CommandSection(title: "On your other devices", results: remote)) }
            if let actionSection { sections.append(actionSection) }
            return sections
        }

        if let top { sections.append(CommandSection(title: "Top hit", results: [top])) }

        // Tabs lead, so you switch instead of duplicating, unless a command is a clearly better hit:
        // "set" should run Settings, not a tab whose letters happen to line up.
        if commandLeads(query, tabs: tabs, actions: actions) {
            sections += [actionSection, tabSection].compactMap { $0 }
        } else {
            sections += [tabSection, actionSection].compactMap { $0 }
        }

        let archivedItems = store.archive
            .compactMap { item in score(query, item.title + " " + (item.host ?? "")).map { ($0, item) } }
            .sorted { $0.0 > $1.0 }
            .prefix(3)
            .map(\.1)

        // History skips what's already a tap away: open tabs, the top hit, archive matches.
        var shown = openURLs(in: store).union(archivedItems.compactMap { History.key(for: $0.url) })
        if case .open(let url) = top?.kind, let page = History.key(for: url) { shown.insert(page) }
        let history = historyMatches(query, in: store, besides: shown)
        if !history.isEmpty { sections.append(CommandSection(title: "History", results: history)) }

        let archived = archivedItems.map { item in
            CommandResult(
                id: "archive-\(item.id)", kind: .archived(item), title: item.title,
                subtitle: "Archived \(item.archivedAt.formatted(.relative(presentation: .named)))"
            )
        }
        if !archived.isEmpty { sections.append(CommandSection(title: "Archive", results: archived)) }
        let remote = remoteTabs(matching: query, in: store)
        if !remote.isEmpty { sections.append(CommandSection(title: "On your other devices", results: remote)) }
        return sections
    }

    /// Tabs open on the customer's other installs, from sync. Empty, the bar shows the newest few;
    /// typing matches title, address or the device's name. Pages already open here don't repeat.
    private static func remoteTabs(matching query: String, in store: BrowserStore) -> [CommandResult] {
        // A private window's library has no sync of its own to ask.
        guard !store.isPrivate else { return [] }
        let devices = store.library.sync.otherDevices
        guard !devices.isEmpty else { return [] }
        let here = openURLs(in: store)
        var seen = Set<URL>()
        let candidates = devices.flatMap { device in
            device.tabs.tabs.map { (tab: $0, device: device.tabs) }
        }
        .filter { item in
            guard let page = History.key(for: item.tab.url), !here.contains(page) else { return false }
            return seen.insert(page).inserted
        }
        let ranked: [(tab: RemoteTab, device: DeviceTabs)]
        if query.isEmpty {
            ranked = Array(candidates.sorted { $0.tab.lastActiveAt > $1.tab.lastActiveAt }.prefix(3))
        } else {
            ranked = candidates
                .compactMap { item -> (Int, (tab: RemoteTab, device: DeviceTabs))? in
                    let text = item.tab.title + " " + (item.tab.url.host() ?? "") + " " + item.device.name
                    guard let s = score(query, text), s >= strongMatch else { return nil }
                    return (s, item)
                }
                .sorted { $0.0 > $1.0 }
                .prefix(4)
                .map(\.1)
        }
        return ranked.map { item in
            let symbol = switch item.device.platform {
            case .mac: "laptopcomputer"
            case .iPad: "ipad"
            case .iPhone, .unknown: "iphone"
            }
            return CommandResult(
                id: "remote-\(item.device.deviceID)-\(item.tab.id)", kind: .remote(item.tab.url),
                title: item.tab.title.isEmpty ? (item.tab.url.host() ?? item.tab.url.absoluteString) : item.tab.title,
                subtitle: "On \(item.device.name)", trailing: "Open", symbol: symbol
            )
        }
    }

    /// Names the window a result lands in, when there are two.
    private static func side(in store: BrowserStore) -> String {
        store.paneAction("")
    }

    private static func goTo(_ query: String, in store: BrowserStore) -> CommandResult? {
        guard let url = NavigationInput.explicitURL(query) else { return nil }
        let side = side(in: store)
        // In a Pair the window it lands in moves to the subtitle, so the address stands alone.
        return CommandResult(
            id: "go", kind: .open(url), title: query,
            subtitle: side.isEmpty ? nil : (store.focusedPaneIndex == 0 ? "Left window" : "Right window"),
            isDestination: true, spokenTitle: "Go to \(query)\(side)"
        )
    }

    /// Finishes an address you've started from the places you've been: "nyt" → nytimes.com,
    /// "nytimes.com/se" → a section you read. An open tab wins, so you switch instead of
    /// opening a second copy. Otherwise a site counts once it's a habit (two visits) or fresh
    /// (visited today or within the hour). A command whose name starts with what you typed
    /// beats history: "set" still runs Settings.
    static func completion(for raw: String, in store: BrowserStore, now: Date = .now) -> CommandCompletion? {
        guard !store.isChoosingPair, !raw.isEmpty, !raw.contains(" "), !Bookmarklet.isScriptText(raw) else { return nil }
        // Match past a scheme or www. you typed, but keep them in what the field shows.
        var typed = raw.lowercased()
        for scheme in ["https://", "http://"] where typed.hasPrefix(scheme) { typed.removeFirst(scheme.count) }
        if typed.hasPrefix("www.") { typed.removeFirst(4) }
        guard !typed.isEmpty else { return nil }
        let wantsPath = typed.contains("/")
        let searchHost = store.settings.searchHost

        /// The ways an address can be typed: "wik" finds en.wikipedia.org because any part of
        /// the host can start it, short of the TLD. Paths only once you've typed a slash.
        func forms(host: String, url: URL) -> [String] {
            let labels = host.split(separator: ".")
            let hosts = labels.indices.dropLast().map { labels[$0...].joined(separator: ".") }
            guard wantsPath else { return hosts }
            var path = url.path()
            if let query = url.query() { path += "?" + query }
            return path.count > 1 ? hosts.map { $0 + path } : []
        }
        /// The first form that runs on past what you typed; the field shows the rest.
        func rest(of forms: [String]) -> String? {
            forms.first { $0.count > typed.count && $0.lowercased().hasPrefix(typed) }.map { String($0.dropFirst(typed.count)) }
        }
        func bareHost(_ url: URL) -> String? {
            url.host().map { $0.hasPrefix("www.") ? String($0.dropFirst(4)) : $0 }.flatMap { $0 == searchHost ? nil : $0 }
        }

        let spaceID = store.focusedPane.spaceID
        let side = side(in: store)
        let window = side.isEmpty ? nil : (store.focusedPaneIndex == 0 ? "Left window" : "Right window")

        // Open tabs in this Space and Essentials, the one you used last first.
        let tabMatch = store.tabs
            .filter { $0.id != store.focusedPane.tabID && ($0.spaceID == nil || $0.spaceID == spaceID) }
            .sorted { $0.lastActiveAt > $1.lastActiveAt }
            .lazy
            .compactMap { tab -> (String, BrowserTab)? in
                guard let url = store.library.currentURL(for: tab), let host = bareHost(url) else { return nil }
                return rest(of: forms(host: host, url: url)).map { ($0, tab) }
            }
            .first
        if let (suffix, tab) = tabMatch {
            let result = CommandResult(
                id: "complete-tab-\(tab.id)", kind: .tab(tab), title: tab.displayTitle,
                subtitle: place(of: tab, in: store), trailing: "Switch"
            )
            return CommandCompletion(suffix: suffix, result: result)
        }

        let commandStartsWithIt = commands(in: store).contains { $0.title.lowercased().hasPrefix(typed) }
        guard !commandStartsWithIt else { return nil }

        let bySite = Dictionary(grouping: store.library.history.visits(in: spaceID)) { $0.host ?? "" }
        var best: (rank: Double, suffix: String, url: URL, title: String?)?
        for (_, pages) in bySite {
            guard let host = pages.first.flatMap({ bareHost($0.url) }) else { continue }
            let isHabit = pages.reduce(0) { $0 + $1.visitCount } >= 2
            let isFresh = pages.contains { Calendar.current.isDateInToday($0.lastVisitedAt) || now.timeIntervalSince($0.lastVisitedAt) < 3_600 }
            guard isHabit || isFresh else { continue }
            if wantsPath {
                for page in pages {
                    let rank = page.frecency(now: now)
                    guard rank > best?.rank ?? -1, let suffix = rest(of: forms(host: host, url: page.url)) else { continue }
                    best = (rank, suffix, page.url, page.displayTitle)
                }
            } else {
                let rank = pages.reduce(0) { $0 + $1.frecency(now: now) }
                guard rank > best?.rank ?? -1, let suffix = rest(of: forms(host: host, url: pages[0].url)),
                      var root = URLComponents(url: pages[0].url, resolvingAgainstBaseURL: false) else { continue }
                // A host completes to the site's front door, which is what the field shows.
                root.path = "/"
                root.query = nil
                root.fragment = nil
                guard let url = root.url else { continue }
                let home = pages.first { History.key(for: $0.url) == History.key(for: url) }
                best = (rank, suffix, url, home?.displayTitle)
            }
        }
        guard let best else { return nil }
        let shown = raw + best.suffix
        let result = CommandResult(
            id: "complete", kind: .open(best.url), title: shown,
            subtitle: [best.title, window].compactMap { $0 }.joined(separator: " · ").nilIfEmpty,
            isDestination: true, spokenTitle: "Go to \(shown)\(side)"
        )
        return CommandCompletion(suffix: best.suffix, result: result)
    }

    private static func frequentCandidates(in store: BrowserStore) -> [Visit] {
        store.library.history.frequentSites(
            in: store.focusedPane.spaceID, excludingHosts: Set([store.settings.searchHost].compactMap { $0 })
        )
    }

    /// Sites you keep coming back to. One that's already open switches to its tab instead.
    private static func frequentSites(in store: BrowserStore, besides listed: [CommandResult]) -> [CommandResult] {
        let focused = store.focusedTab
        let listedTabs = Set(listed.compactMap { result -> UUID? in
            if case .tab(let tab) = result.kind { return tab.id }
            return nil
        })
        let spaceID = store.focusedPane.spaceID
        var results: [CommandResult] = []
        for site in frequentCandidates(in: store) {
            guard results.count < 4 else { break }
            guard let host = site.host, host != focused?.host else { continue }
            let open = store.tabs.first {
                $0.id != focused?.id && $0.host == host && ($0.spaceID == nil || $0.spaceID == spaceID)
            }
            if let open {
                if listedTabs.contains(open.id) { continue }
                results.append(CommandResult(
                    id: "frequent-\(site.id)", kind: .tab(open), title: open.displayTitle, subtitle: host, trailing: "Switch"
                ))
            } else {
                results.append(CommandResult(
                    id: "frequent-\(site.id)", kind: .visit(site), title: site.displayTitle, subtitle: host
                ))
            }
        }
        return results
    }

    /// Pages you were on lately that aren't open now and aren't one of your frequent sites.
    private static func recentVisits(in store: BrowserStore, besides frequent: [CommandResult]) -> [CommandResult] {
        let open = openURLs(in: store)
        let frequentHosts = Set(frequent.compactMap { result -> String? in
            switch result.kind {
            case .visit(let visit): visit.host
            case .tab(let tab): tab.host
            default: nil
            }
        })
        return store.library.history.recent(in: store.focusedPane.spaceID)
            .filter { !open.contains($0.url) && !frequentHosts.contains($0.host ?? "") }
            .prefix(3)
            .map { visit in
                CommandResult(
                    id: "recent-\(visit.id)", kind: .visit(visit), title: visit.displayTitle,
                    subtitle: "\(visit.host ?? "") · \(visit.lastVisitedAt.formatted(.relative(presentation: .named)))"
                )
            }
    }

    /// Visited pages whose title or address holds what you typed, the ones you visit most first.
    /// Only whole runs count: history is long, and letters scattered through it match everything.
    private static func historyMatches(_ query: String, in store: BrowserStore, besides shown: Set<URL>) -> [CommandResult] {
        let now = Date.now
        return store.library.history.visits(in: store.focusedPane.spaceID)
            .filter { !shown.contains($0.url) }
            .compactMap { visit -> (rank: Double, visit: Visit)? in
                let text = visit.displayTitle + " " + (visit.host ?? "") + visit.url.path()
                guard let s = score(query, text), s >= strongMatch else { return nil }
                return (visit.frecency(now: now), visit)
            }
            .sorted { $0.rank > $1.rank }
            .prefix(4)
            .map { match in
                CommandResult(
                    id: "history-\(match.visit.id)", kind: .visit(match.visit), title: match.visit.displayTitle,
                    subtitle: match.visit.host
                )
            }
    }

    /// Pages open in a tab right now.
    private static func openURLs(in store: BrowserStore) -> Set<URL> {
        Set(store.tabs.flatMap { tab in
            [tab.url, store.library.currentURL(for: tab)].compactMap { $0.flatMap(History.key(for:)) }
        })
    }

    /// Only tabs that can join this page. Typing here never navigates or runs a command.
    private static func pairChoices(for query: String, in store: BrowserStore) -> CommandSection {
        let current = store.focusedTab?.displayTitle ?? "New tab"
        let candidates = store.pairCandidates
        let matches = candidates.compactMap { tab -> (BrowserTab, Int)? in
            score(query, tab.displayTitle + " " + (tab.host ?? "")).map { (tab, $0) }
        }.sorted { lhs, rhs in
            lhs.1 == rhs.1 ? lhs.0.lastActiveAt > rhs.0.lastActiveAt : lhs.1 > rhs.1
        }
        var rows: [CommandResult] = []
        if query.isEmpty {
            rows.append(CommandResult(
                id: "pair-new", kind: .pairWith(nil), title: "New tab", symbol: "plus",
                spokenTitle: "Pair \(current) with a new tab"
            ))
        }
        for (tab, _) in matches {
            let detail = [tab.host, place(of: tab, in: store)].compactMap { $0 }.joined(separator: " · ")
            rows.append(CommandResult(
                id: "pair-\(tab.id)", kind: .pairWith(tab), title: tab.displayTitle,
                subtitle: detail, trailing: "Pair", spokenTitle: "Pair with \(tab.displayTitle), \(detail)"
            ))
        }
        let heading = rows.isEmpty
            ? "No matching tabs in \(store.activeSpace.name). Try a shorter search."
            : "Pair “\(current)” with…"
        return CommandSection(title: heading, results: rows)
    }

    private static func openTabs(matching query: String, in store: BrowserStore) -> [CommandResult] {
        let focusedID = store.focusedPane.tabID
        // A bookmarklet runs on a page, so "Switch" would be a lie. It lives in the Spine.
        let candidates = store.tabs.filter { $0.id != focusedID && $0.url != nil && !$0.isBookmarklet }
        let ranked: [BrowserTab]
        if query.isEmpty {
            ranked = candidates
                .filter { $0.spaceID == nil || $0.spaceID == store.focusedPane.spaceID }
                .sorted { $0.lastActiveAt > $1.lastActiveAt }
        } else {
            ranked = candidates
                .compactMap { tab in score(query, tab.displayTitle + " " + (tab.host ?? "")).map { ($0, tab) } }
                .sorted { $0.0 > $1.0 }
                .map(\.1)
        }
        return ranked.prefix(query.isEmpty ? 3 : 4).map { tab in
            CommandResult(id: "tab-\(tab.id)", kind: .tab(tab), title: tab.displayTitle, subtitle: place(of: tab, in: store), trailing: "Switch")
        }
    }

    /// Where a tab lives: its tier, its Space when it's another one, and its side of the Pair.
    private static func place(of tab: BrowserTab, in store: BrowserStore) -> String {
        var place = tab.tier == .essential ? "Essentials" : tab.tier == .pinned ? "Pinned"
            : store.isPrivate ? PrivateRules.name : "Today"
        if let space = store.space(id: tab.spaceID), space.id != store.focusedPane.spaceID {
            place += " · \(space.name)"
        }
        if store.isPair, let side = store.paneIndex(showing: tab.id) {
            place += store.hasRoomForPair
                ? " · in the Pair, \(side == 0 ? "left" : "right") window"
                : " · in the Pair, \(side + 1) of 2"
        }
        return place
    }

    private static func actions(matching query: String, in store: BrowserStore) -> [CommandResult] {
        var results: [CommandResult] = []
        // Actions name their target.
        let side = side(in: store)

        if !query.isEmpty {
            // Go-to is the top hit; searching stays here as the fallback.
            if let url = store.settings.destination(for: query), NavigationInput.explicitURL(query) == nil {
                results.append(
                    CommandResult(
                        id: "search", kind: .open(url), title: "Search “\(query)”\(side)",
                        symbol: "magnifyingglass", reusesOpenTab: false
                    )
                )
            }
        }

        let commands = withMedia(commands(in: store), in: store)
        if query.isEmpty {
            results += commands.prefix(4)
        } else {
            let matched = commands
                .compactMap { command in score(query, command.title + (command.keywords.map { " " + $0 } ?? "")).map { ($0, command) } }
                .sorted { $0.0 > $1.0 }
                .prefix(3)
            // A command named by what you typed beats searching the web for it.
            let named = matched.filter { $0.0 >= strongMatch }.map(\.1)
            let loose = matched.filter { $0.0 < strongMatch }.map(\.1)
            results = named + results + loose
        }
        return results
    }

    /// Every command that applies right now, in the order an empty bar suggests them.
    private static func commands(in store: BrowserStore) -> [CommandResult] {
        var commands: [CommandResult] = []
        if let tab = store.focusedTab, tab.url != nil, store.canRead(tab.id) {
            let reading = store.readerSession(for: tab.id) != nil
            commands.append(CommandResult(
                id: "reader", kind: .reader(tab.id), title: reading ? "Hide Reader" : "Show Reader", symbol: "doc.plaintext"
            ))
        }
        if let tab = store.focusedTab, store.canRename(tab) {
            commands.append(CommandResult(
                id: "rename-tab", kind: .renameTab(tab.id), title: "Rename tab", subtitle: tab.displayTitle, symbol: "pencil"
            ))
        }
        if let tab = store.focusedTab, tab.url != nil {
            let short = tab.host ?? tab.displayTitle
            switch tab.tier {
            case .today:
                commands.append(CommandResult(
                    id: "pin", kind: .pin(tab.id), title: "Pin \(short) to \(store.activeSpace.name)", symbol: "pin"
                ))
            case .pinned:
                commands.append(CommandResult(id: "unpin", kind: .unpin(tab.id), title: "Unpin \(short)", symbol: "pin.slash"))
            case .essential:
                break
            }
            if tab.tier != .essential {
                for space in store.spaces where space.id != tab.spaceID {
                    commands.append(CommandResult(
                        id: "move-\(space.id)", kind: .moveToSpace(tab.id, space.id),
                        title: "Move \(short) to \(space.name)", symbol: "arrow.right.square"
                    ))
                }
            }
        }
        if let tab = store.focusedTab, tab.url != nil, let host = tab.host.map(LinkRouting.ruleText(forHost:)),
           !store.library.linkRulesCover(host: host) {
            commands.append(CommandResult(
                id: "route-links", kind: .routeLinks(host: host, spaceID: store.activeSpace.id),
                title: "Always open \(host) links in \(store.activeSpace.name)", symbol: "arrow.triangle.branch"
            ))
        }
        commands.append(CommandResult(
            id: "pair", kind: .togglePair, title: store.pairAction,
            symbol: store.pairSymbol, keywords: "pair split"
        ))
        commands.append(CommandResult(id: "new", kind: .newTab, title: "New tab", symbol: "plus"))
        commands.append(CommandResult(
            id: "archive-today", kind: .archiveToday, title: "Archive all Today tabs", symbol: "archivebox"
        ))
        commands += TabActions.commands(in: store)
        commands.append(CommandResult(id: "archive", kind: .showArchive, title: "Show the archive", symbol: "archivebox"))
        commands.append(CommandResult(
            id: "history", kind: .showHistory, title: "Show history", subtitle: "Every page you've visited, by day",
            symbol: "clock.arrow.circlepath"
        ))
        commands.append(CommandResult(id: "downloads", kind: .showDownloads, title: "Show downloads", symbol: "arrow.down.circle"))
        commands.append(CommandResult(id: "settings", kind: .showSettings, title: "Settings", symbol: "slider.horizontal.3"))
        commands.append(CommandResult(
            id: "import-arc", kind: .importFromArc, title: "Bring in from Arc", subtitle: "Spaces, tabs and history",
            symbol: "square.and.arrow.down", keywords: "import"
        ))
        commands.append(CommandResult(
            id: "extensions", kind: .findExtensions, title: "Find extensions", subtitle: "Chrome Web Store",
            symbol: "puzzlepiece.extension"
        ))
        commands.append(CommandResult(
            id: "manage-extensions", kind: .manageExtensions, title: "Manage extensions", subtitle: "In Settings",
            symbol: "puzzlepiece.extension"
        ))
        commands.append(CommandResult(
            id: "edit-space", kind: .editSpace, title: "Edit \(store.activeSpace.name)", subtitle: "Name, emoji and binding",
            symbol: "paintpalette"
        ))
        if store.spaces.count < Library.maximumSpaces {
            commands.append(CommandResult(id: "new-space", kind: .newSpace, title: "New space", symbol: "plus.square.on.square"))
        }
        commands.append(CommandResult(
            id: "new-folder", kind: .newFolder, title: "New folder", subtitle: "In \(store.activeSpace.name)’s Pinned",
            symbol: "folder.badge.plus"
        ))
        if !store.isPair {
            commands.append(CommandResult(id: "spine-sidebar", kind: .spine(.sidebar), title: "Spine: Sidebar", symbol: "sidebar.left"))
            commands.append(CommandResult(id: "spine-spines", kind: .spine(.spines), title: "Spine: Spines", symbol: "books.vertical"))
            commands.append(CommandResult(id: "spine-rail", kind: .spine(.rail), title: "Spine: Rail", symbol: "square.grid.3x1.below.line.grid.1x2"))
            commands.append(CommandResult(id: "spine-hidden", kind: .spine(.hidden), title: "Spine: Hidden", symbol: "rectangle"))
        }
        commands += PrivateCommands.results(in: store)
        return commands.filter { PrivateRules.offers(command: $0.id, isPrivate: store.isPrivate) }
    }

    /// Scores at or above this come from a contiguous match, not letters scattered through a title.
    private static let strongMatch = 1000

    /// True when a command matches what was typed as a whole word run and no open tab does.
    private static func commandLeads(_ query: String, tabs: [CommandResult], actions: [CommandResult]) -> Bool {
        // Go-to and search echo the query in their titles, so only a real command can lead.
        guard !query.isEmpty, let first = actions.first else { return false }
        if case .open = first.kind { return false }
        guard let commandScore = score(query, first.title), commandScore >= strongMatch else { return false }
        let bestTab = tabs.compactMap { result -> Int? in
            guard case .tab(let tab) = result.kind else { return nil }
            return score(query, tab.displayTitle + " " + (tab.host ?? ""))
        }.max() ?? Int.min
        return bestTab < strongMatch
    }

    static func run(_ result: CommandResult, in store: BrowserStore, forceNewTab: Bool = false) {
        switch result.kind {
        case .tab(let tab):
            if forceNewTab, let url = store.library.currentURL(for: tab) ?? tab.url {
                store.open(url, forceNewTab: true)
            } else {
                store.reuse(tab.id)
            }
        case .open(let url): store.open(url, forceNewTab: forceNewTab, reuseExisting: result.reusesOpenTab)
        case .visit(let visit): store.open(visit.url, forceNewTab: forceNewTab)
        case .remote(let url): store.open(url, forceNewTab: forceNewTab)
        case .pasteAndGo:
            // Reading the clipboard is what raises iOS's paste alert, so it waits for the tap.
            if let url = Clipboard.firstLink() {
                store.open(url, forceNewTab: forceNewTab)
            }
        case .archived(let item): store.restore(item.id)
        case .pin(let id): store.setTier(.pinned, for: id)
        case .unpin(let id): store.setTier(.today, for: id)
        case .moveToSpace(let id, let space): store.move(id, toSpace: space)
        case .togglePair: store.togglePair()
        case .pairWith(let tab): store.choosePairPartner(tab?.id)
        case .archiveToday: store.archiveAllToday()
        case .showArchive: store.isArchiveOpen = true
        case .showHistory: store.showHistory()
        case .showDownloads: store.showDownloads()
        case .showSettings: store.isSettingsOpen = true
        case .manageExtensions: store.manageExtensions()
        case .importFromArc: store.isImportOpen = true
        case .findExtensions: store.newTab(url: ChromeWebStore.home)
        case .newTab: store.newTab()
        case .spine(let state): store.setSpine(state)
        case .reader(let id): store.toggleReader(id)
        case .mute(let id): store.media.toggleMute(id)
        case .pictureInPicture(let id): store.media.togglePictureInPicture(id)
        case .renameTab(let id): store.beginRenamingTab(id)
        case .editSpace: store.editSpace()
        case .newSpace: store.newSpace()
        case .newFolder: store.newFolder()
        case .routeLinks(let host, let spaceID): store.library.addLinkRule(match: host, spaceID: spaceID)
        case .keepBookmarklet(let address): store.keepBookmarklet(address)
        case .tabAction(let action): TabActions.run(action, in: store)
        case .privateWindow(let action): store.perform(action)
        }
    }

    /// Fuzzy match: every query character in order. Contiguous and word-start hits rank higher.
    static func score(_ query: String, _ candidate: String) -> Int? {
        let needle = Array(query.lowercased())
        let hay = Array(candidate.lowercased())
        guard !needle.isEmpty else { return 0 }
        if let range = candidate.lowercased().range(of: query.lowercased()) {
            // Any unbroken run counts as a strong match; starting the name or a word counts more,
            // and a shorter name wins a tie.
            let atStart = range.lowerBound == candidate.startIndex
            let lower = candidate.lowercased()
            let atWord = !atStart && lower[lower.index(before: range.lowerBound)] == " "
            return 1000 + (atStart ? 200 : atWord ? 100 : 0) + max(0, 100 - hay.count)
        }
        var score = 0
        var h = 0
        var previous = -2
        for character in needle {
            guard character != " " else { continue }
            var found = false
            while h < hay.count {
                if hay[h] == character {
                    score += h == previous + 1 ? 8 : 2
                    if h == 0 || hay[h - 1] == " " { score += 6 }
                    previous = h
                    h += 1
                    found = true
                    break
                }
                h += 1
            }
            if !found { return nil }
        }
        return score - hay.count / 4
    }
}
