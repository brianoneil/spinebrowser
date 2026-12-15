#if DEBUG
import Foundation

/// Stage steps for the History view, run from SPINE_STAGE as `history:<step>`:
/// - seed: visits over several days in the first two Spaces, when history is empty.
/// - open, close: the view.
/// - every:1, search:<text>, ask:<lastHour|today|all>: reopens the view in every Space, on a
///   search, or on a Clear confirmation. every:0 and an empty search put them back.
/// - remove:<title>: removes that page's newest row, as its menu does.
/// - remove-day:<days ago>, clear:<lastHour|today|all>: in the Space in front, or every Space after every:1.
/// - pick:<title>, pair:<title>: opens the page as a row tap does, or beside the page on screen.
/// - keep, return: remembers the history as another device would still hold it, then hands it
///   back the way sync does, to check that what was removed since stays removed.
/// - dump: writes history-probe.json beside history.json: the rows showing, the Space's tabs, the Pair.
enum HistoryProbe {
    struct Staged {
        var query = ""
        var everySpace = false
        var clearing: HistoryClearRange?
    }

    @MainActor static var staged = Staged()
    @MainActor private static var kept: [Visit] = []

    @MainActor
    static func run(_ store: BrowserStore, _ step: String) async {
        let parts = step.split(separator: ":", maxSplits: 1).map(String.init)
        let argument = parts.count > 1 ? parts[1] : ""
        let history = store.library.history
        let scope: UUID? = staged.everySpace ? nil : store.activeSpace.id
        func entry(_ title: String) -> HistoryEntry? {
            history.days(in: scope).flatMap(\.entries).first { $0.visit.title == title }
        }
        switch parts.first {
        case "seed": seed(store)
        case "open": store.showHistory()
        case "close": store.isHistoryOpen = false
        case "every":
            staged.everySpace = argument != "0"
            await reopen(store)
        case "search":
            staged.query = argument
            await reopen(store)
        case "ask":
            staged.clearing = HistoryClearRange(rawValue: argument)
            await reopen(store)
        case "remove": if let entry = entry(argument) { store.removeFromHistory(entry) }
        case "remove-day":
            if let day = Calendar.current.date(byAdding: .day, value: -(Int(argument) ?? 0), to: .now) {
                store.removeFromHistory(day: day, in: scope)
            }
        case "clear": if let range = HistoryClearRange(rawValue: argument) { store.clearHistory(range, in: scope) }
        case "pick": if let entry = entry(argument) { store.openFromHistory(entry.visit.url) }
        case "pair": if let entry = entry(argument) { store.openFromHistoryInPair(entry.visit.url) }
        case "keep": kept = history.visits
        case "return":
            let merged = kept
            store.library.editHistory { $0.replace(with: merged) }
        case "dump": dump(store, scope: scope)
        default: break
        }
    }

    @MainActor
    private static func reopen(_ store: BrowserStore) async {
        store.isHistoryOpen = false
        try? await Task.sleep(for: .milliseconds(700))
        store.showHistory()
    }

    @MainActor
    private static func seed(_ store: BrowserStore) {
        guard store.library.history.visits.isEmpty, let first = store.spaces.first else { return }
        let second = store.spaces.dropFirst().first ?? first
        let now = Date.now
        let today = Calendar.current.startOfDay(for: now)
        func ago(minutes: Double) -> Date { now.addingTimeInterval(-minutes * 60) }
        func day(_ back: Int, hour: Double) -> Date { today.addingTimeInterval(Double(-back) * 86_400 + hour * 3600) }
        func page(_ address: String, _ title: String, in space: Space, _ dates: [Date], count: Int? = nil) -> Visit? {
            guard let url = URL(string: address) else { return nil }
            let dates = dates.sorted()
            return Visit(url: url, title: title, spaceID: space.id, visitCount: count ?? dates.count,
                         firstVisitedAt: dates[0], lastVisitedAt: dates[dates.count - 1], recentVisits: dates)
        }
        let visits = [
            page("https://kinfolk.com/stories/slow-mornings", "Slow Mornings", in: first, [ago(minutes: 12), day(1, hour: 9), day(3, hour: 20)]),
            page("https://www.wikipedia.org/wiki/Bookbinding", "Bookbinding", in: first, [ago(minutes: 35)]),
            page("https://developer.apple.com/documentation/swiftui/list", "List | Apple Developer Documentation", in: first,
                 [ago(minutes: 95), day(1, hour: 16)]),
            page("https://news.ycombinator.com/", "Hacker News", in: first,
                 (0..<10).map { ago(minutes: 150 + Double($0) * 7) }, count: 30),
            page("https://www.nytimes.com/section/books", "Books - The New York Times", in: first, [day(1, hour: 8)]),
            page("https://example.com/", "Example Domain", in: first, [day(1, hour: 11), day(9, hour: 13)]),
            page("https://www.atlasobscura.com/places", "Places - Atlas Obscura", in: first, [day(3, hour: 18)]),
            page("https://craigmod.com/essays/", "Essays — Craig Mod", in: first, [day(9, hour: 10)]),
            page("https://github.com/pulls", "Pull requests", in: second, [ago(minutes: 20), day(1, hour: 14)]),
            page("https://linear.app/inbox", "Inbox – Linear", in: second, [ago(minutes: 200)]),
            page("https://www.figma.com/files", "Figma", in: second, [day(2, hour: 15)]),
        ].compactMap { $0 }
        store.library.takeInHistory(visits)
        store.saveNow()
    }

    @MainActor
    private static func dump(_ store: BrowserStore, scope: UUID?) {
        let days = store.library.history.days(in: scope, matching: staged.query).map { day in
            ["day": HistoryView.title(day.day), "rows": day.entries.map { "\($0.visit.title) @ \($0.at.formatted(date: .omitted, time: .shortened))" }] as [String: Any]
        }
        let spaceID = store.focusedPane.spaceID
        let tabs = store.tabs.filter { $0.spaceID == spaceID }.map { tab in
            ["title": tab.title, "url": store.currentURL(for: tab)?.absoluteString ?? "", "tier": tab.tier.rawValue]
        }
        let summary: [String: Any] = [
            "space": store.activeSpace.name,
            "everySpace": staged.everySpace,
            "historyOpen": store.isHistoryOpen,
            "days": days,
            "tabs": tabs,
            "shown": store.shownTabIDs.compactMap { store.tab(id: $0) }.map { store.currentURL(for: $0)?.absoluteString ?? "" },
            "focused": store.focusedTab.flatMap { store.currentURL(for: $0)?.absoluteString } ?? "",
            "isPair": store.isPair,
            "removals": store.library.history.removals.count,
        ]
        guard let base = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask).first,
              let data = try? JSONSerialization.data(withJSONObject: summary, options: [.prettyPrinted, .sortedKeys]) else { return }
        try? data.write(to: base.appendingPathComponent(DebugFlags.dataFolder, isDirectory: true).appendingPathComponent("history-probe.json"))
    }
}
#endif
