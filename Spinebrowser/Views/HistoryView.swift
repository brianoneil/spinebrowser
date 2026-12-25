import SwiftUI

/// Every page visited, by day, newest first. Opens on the Space in front; one menu shows every Space.
/// A row opens its page. Rows, days and stretches of time can be removed.
struct HistoryView: View {
    @Environment(BrowserStore.self) private var store
    @Environment(\.palette) private var p
    @State private var query = ""
    /// Every Space's history, in place of the Space in front.
    @State private var showsEverySpace = false
    /// The stretch "Clear history" is asking about.
    @State private var clearing: HistoryClearRange?
    /// The day "Remove this day" is asking about.
    @State private var removingDay: HistoryDay?

    #if DEBUG
    init() {
        // A stage step sets the view up before it opens, for a look at one state of it.
        _query = State(initialValue: HistoryProbe.staged.query)
        _showsEverySpace = State(initialValue: HistoryProbe.staged.everySpace)
    }
    #endif

    private var history: History { store.library.history }
    /// Nil is every Space.
    private var scope: UUID? { showsEverySpace ? nil : store.activeSpace.id }
    private var days: [HistoryDay] { history.days(in: scope, matching: query) }
    private var hasOtherSpaces: Bool { store.spaces.count > 1 }

    var body: some View {
        let days = days
        VStack(alignment: .leading, spacing: 0) {
            HStack(alignment: .firstTextBaseline, spacing: 18) {
                Text("History")
                    .font(.system(.largeTitle, design: .serif).weight(.semibold))
                    .foregroundStyle(p.text)
                Spacer()
                clearMenu
                Button("Done") { store.isHistoryOpen = false }
                    .font(.body.weight(.semibold))
                    .foregroundStyle(p.accent)
                    .buttonStyle(.plain)
                    .keyboardShortcut(.cancelAction)
            }
            .padding(.horizontal, 24)
            .padding(.top, 24)

            scopeLine
                .padding(.horizontal, 24)
                .padding(.top, 6)

            HStack(spacing: 8) {
                Image(systemName: "magnifyingglass").font(.system(size: 13, weight: .bold)).foregroundStyle(p.time)
                TextField("Search history", text: $query)
                    .font(Typeface.row)
                    .foregroundStyle(p.text)
                    .textFieldStyle(.plain)
                    .noAutocapitalization()
                    .autocorrectionDisabled()
            }
            .padding(.vertical, 11)
            .padding(.horizontal, 14)
            .background(p.sunken, in: Capsule())
            .padding(.horizontal, 24)
            .padding(.top, 16)

            if days.isEmpty {
                emptyState
            } else {
                list(days)
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
        .background(p.page)
        #if os(macOS)
        .frame(width: 560, height: 640)
        #endif
        #if DEBUG
        // A staged Clear question waits for the sheet to settle, as a tap on the menu would.
        .task {
            guard let staged = HistoryProbe.staged.clearing else { return }
            HistoryProbe.staged.clearing = nil
            try? await Task.sleep(for: .milliseconds(700))
            clearing = staged
        }
        #endif
        .confirmationDialog(
            clearing.map(clearTitle) ?? "", isPresented: Binding(get: { clearing != nil }, set: { if !$0 { clearing = nil } }),
            titleVisibility: .visible, presenting: clearing
        ) { range in
            Button(clearButton(range), role: .destructive) {
                withAnimation { store.clearHistory(range, in: scope) }
            }
            Button("Cancel", role: .cancel) {}
        } message: { range in
            Text(clearMessage(range))
        }
        .confirmationDialog(
            removingDay.map { "Remove \(Self.possessive($0.day))?" } ?? "",
            isPresented: Binding(get: { removingDay != nil }, set: { if !$0 { removingDay = nil } }),
            titleVisibility: .visible, presenting: removingDay
        ) { day in
            Button(day.entries.count == 1 ? "Remove 1 page" : "Remove \(day.entries.count) pages", role: .destructive) {
                withAnimation { store.removeFromHistory(day: day.day, in: scope) }
            }
            Button("Cancel", role: .cancel) {}
        } message: { day in
            Text("Pages you visited \(place) \(Self.phrase(day.day)) leave your history\(syncNote). Cookies, sign-ins and the archive stay.")
        }
    }

    // MARK: Header

    /// Which history is showing. With more than one Space, a menu to see them all.
    @ViewBuilder
    private var scopeLine: some View {
        let label = showsEverySpace ? "Pages you visited in every Space" : "Pages you visited in \(store.activeSpace.name)"
        if hasOtherSpaces {
            Menu {
                Picker("Show", selection: $showsEverySpace) {
                    Text(store.activeSpace.name).tag(false)
                    Text("Every Space").tag(true)
                }
                .pickerStyle(.inline)
                .labelsHidden()
            } label: {
                HStack(spacing: 4) {
                    Text(label)
                    Image(systemName: "chevron.up.chevron.down").font(.system(size: 10, weight: .semibold))
                }
                .font(Typeface.row)
                .foregroundStyle(p.time)
                .frame(minHeight: 32)
            }
            .wordsOnly()
            .accessibilityLabel("Showing: \(label)")
        } else {
            Text(label)
                .font(Typeface.row)
                .foregroundStyle(p.time)
                .frame(minHeight: 32)
        }
    }

    private var clearMenu: some View {
        Menu {
            Section("Clear history") {
                Button("The last hour") { clearing = .lastHour }
                Button("Today") { clearing = .today }
                Button("All of it") { clearing = .all }
            }
        } label: {
            Text("Clear…")
                .font(.body)
                .foregroundStyle(p.danger)
        }
        .wordsOnly()
        .disabled(scope.map { history.visits(in: $0).isEmpty } ?? history.visits.isEmpty)
        .accessibilityLabel("Clear history")
    }

    // MARK: Rows

    private func list(_ days: [HistoryDay]) -> some View {
        List {
            ForEach(days) { day in
                dayLabel(day)
                    .listRowInsets(EdgeInsets(top: 18, leading: 24, bottom: 6, trailing: 14))
                    .listRowSeparator(.hidden)
                    .listRowBackground(Color.clear)
                ForEach(day.entries) { entry in
                    row(entry)
                        .listRowInsets(EdgeInsets(top: 1, leading: 14, bottom: 1, trailing: 14))
                        .listRowSeparator(.hidden)
                        .listRowBackground(Color.clear)
                }
            }
        }
        .listStyle(.plain)
        .scrollContentBackground(.hidden)
        .environment(\.defaultMinListRowHeight, 0)
        .padding(.top, 2)
    }

    private func dayLabel(_ day: HistoryDay) -> some View {
        HStack(spacing: 8) {
            SectionLabel(text: Self.title(day.day), color: p.time)
            Spacer()
            // A search shows part of a day. Removing the day would take pages that aren't on screen.
            if query.isEmpty {
                Menu {
                    Button("Remove This Day…", systemImage: "trash", role: .destructive) { removingDay = day }
                } label: {
                    Image(systemName: "ellipsis")
                        .font(.system(size: 13, weight: .bold))
                        .foregroundStyle(p.textSecondary)
                        .frame(width: 44, height: 24)
                        .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .accessibilityLabel("\(Self.title(day.day)): more")
            }
        }
    }

    private func row(_ entry: HistoryEntry) -> some View {
        let visit = entry.visit
        let site = visit.host ?? visit.url.absoluteString
        let space = showsEverySpace ? store.space(id: visit.spaceID)?.name : nil
        let time = entry.at.formatted(date: .omitted, time: .shortened)
        return Button {
            store.openFromHistory(visit.url)
        } label: {
            HStack(spacing: 10) {
                FaviconView(visit: visit, size: 20)
                VStack(alignment: .leading, spacing: 0) {
                    Text(visit.displayTitle).font(Typeface.row).foregroundStyle(p.text).lineLimit(1)
                    Text(space.map { "\(site) · \($0)" } ?? site)
                        .font(Typeface.footnote)
                        .foregroundStyle(p.textSecondary)
                        .lineLimit(1)
                }
                Spacer(minLength: 8)
                Text(time)
                    .font(Typeface.footnote.monospacedDigit())
                    .foregroundStyle(p.textSecondary)
            }
            .padding(.horizontal, 10)
            .frame(minHeight: 48)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("\(visit.displayTitle), \(space.map { "\(site), \($0)" } ?? site), \(time)")
        .accessibilityAddTraits(.isButton)
        .contextMenu {
            Button("Open", systemImage: "arrow.up.right") { store.openFromHistory(visit.url) }
            Button(store.isPair ? "Open in other pane" : "Pair with current tab", systemImage: "rectangle.split.2x1") { store.openFromHistoryInPair(visit.url) }
            Button("Copy Link", systemImage: "link") { Clipboard.copy(visit.url) }
            Divider()
            Button("Remove from History", systemImage: "trash", role: .destructive) { remove(entry) }
        }
        .swipeActions(edge: .trailing, allowsFullSwipe: true) {
            Button("Remove", systemImage: "trash", role: .destructive) { remove(entry) }
                .tint(p.danger)
            Button("Copy Link", systemImage: "link") { Clipboard.copy(visit.url) }
                .tint(p.textSecondary)
        }
        .swipeActions(edge: .leading, allowsFullSwipe: false) {
            Button(store.isPair ? "Open in other pane" : "Pair with current tab", systemImage: "rectangle.split.2x1") { store.openFromHistoryInPair(visit.url) }
                .tint(p.accent)
        }
    }

    private func remove(_ entry: HistoryEntry) {
        withAnimation { store.removeFromHistory(entry) }
    }

    // MARK: Empty

    private var emptyState: some View {
        // History somewhere else is one tap away, so an empty Space isn't a dead end.
        let elsewhere = !showsEverySpace && hasOtherSpaces && !history.days(in: nil, matching: query).isEmpty
        return VStack(spacing: 6) {
            Text(query.isEmpty ? "No history" : "No matches")
                .font(.headline)
                .foregroundStyle(p.text)
            Text(query.isEmpty
                 ? "Pages you visit \(place) land here, newest first."
                 : (elsewhere ? "Nothing \(place) matches." : "Try a shorter search."))
                .font(Typeface.row)
                .foregroundStyle(p.textSecondary)
                .multilineTextAlignment(.center)
            if elsewhere {
                Button(query.isEmpty ? "Show every Space" : "Search every Space") { showsEverySpace = true }
                    .font(Typeface.rowActive)
                    .foregroundStyle(p.accent)
                    .buttonStyle(.plain)
                    .frame(minHeight: 44)
            }
        }
        .padding(.horizontal, 24)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }

    // MARK: Words

    /// "in Work", or "in every Space".
    private var place: String { showsEverySpace ? "in every Space" : "in \(store.activeSpace.name)" }

    /// Removals travel with sync, so the confirmation says where else they land.
    private var syncNote: String { store.library.sync.isRunning ? ", here and on your other devices" : "" }

    private func clearTitle(_ range: HistoryClearRange) -> String {
        switch range {
        case .lastHour: "Clear the last hour?"
        case .today: "Clear today's history?"
        case .all: showsEverySpace ? "Clear all history?" : "Clear all of \(store.activeSpace.name)'s history?"
        }
    }

    private func clearButton(_ range: HistoryClearRange) -> String {
        switch range {
        case .lastHour: "Clear the last hour"
        case .today: "Clear today"
        case .all: "Clear all history"
        }
    }

    private func clearMessage(_ range: HistoryClearRange) -> String {
        let what = switch range {
        case .lastHour: "Pages you visited \(place) in the last hour leave your history"
        case .today: "Pages you visited \(place) today leave your history"
        case .all: "Every page you visited \(place) leaves your history"
        }
        return what + syncNote + ". Cookies, sign-ins and the archive stay."
    }

    /// A day as a section label: Today, Yesterday, then the date.
    static func title(_ day: Date, calendar: Calendar = .current, now: Date = .now) -> String {
        if calendar.isDate(day, inSameDayAs: now) { return "Today" }
        if let yesterday = calendar.date(byAdding: .day, value: -1, to: now), calendar.isDate(day, inSameDayAs: yesterday) {
            return "Yesterday"
        }
        let sameYear = calendar.isDate(day, equalTo: now, toGranularity: .year)
        return day.formatted(sameYear ? .dateTime.weekday(.wide).day().month(.wide) : .dateTime.day().month(.wide).year())
    }

    /// A day inside a sentence: "today", "yesterday", "on Saturday, 12 December".
    private static func phrase(_ day: Date) -> String {
        let title = title(day)
        return title == "Today" || title == "Yesterday" ? title.lowercased() : "on \(title)"
    }

    /// A day owning its history, for a question: "today's history", "history from Saturday, 12 December".
    private static func possessive(_ day: Date) -> String {
        let title = title(day)
        return title == "Today" || title == "Yesterday" ? "\(title.lowercased())'s history" : "history from \(title)"
    }
}

private extension View {
    /// A menu that shows as its label alone. The Mac would otherwise box it and add an arrow.
    func wordsOnly() -> some View {
        menuStyle(.button)
            .buttonStyle(.plain)
            .menuIndicator(.hidden)
            .fixedSize()
    }
}
