import Foundation

/// A page you've been to in one Space, with the stats that rank it: how often, and how lately.
struct Visit: Codable, Identifiable, Equatable {
    var url: URL
    var title: String
    /// History is per Space. Essentials count toward the Space they were opened in.
    var spaceID: UUID
    var visitCount = 1
    var firstVisitedAt = Date()
    var lastVisitedAt = Date()
    /// The latest visits, oldest first, capped at `History.recentCap`. Frecency weighs these.
    var recentVisits: [Date] = [Date()]

    var id: String { "\(spaceID.uuidString) \(url.absoluteString)" }

    var host: String? {
        guard let host = url.host() else { return nil }
        return host.hasPrefix("www.") ? String(host.dropFirst(4)) : host
    }

    var displayTitle: String { title.isEmpty ? (host ?? url.absoluteString) : title }

    /// Visits weighted by age, scaled up to the full count: a site you open daily beats one
    /// you opened fifty times last year.
    func frecency(now: Date = .now) -> Double {
        guard !recentVisits.isEmpty else { return 0 }
        let weights = recentVisits.map { date -> Double in
            switch now.timeIntervalSince(date) / 86_400 {
            case ..<4: 100
            case ..<14: 70
            case ..<31: 50
            case ..<90: 30
            default: 10
            }
        }
        return weights.reduce(0, +) * Double(visitCount) / Double(recentVisits.count)
    }

    /// When the page was visited, oldest first: the times kept, or the last visit when none are.
    var visitDates: [Date] { recentVisits.isEmpty ? [lastVisitedAt] : recentVisits }

    /// Whether every word of a search shows up in the title or the address. Case and accents don't count.
    func matches(_ query: String) -> Bool {
        let address = url.absoluteString
        return query.split(whereSeparator: \.isWhitespace).allSatisfy { word in
            title.range(of: word, options: [.caseInsensitive, .diacriticInsensitive]) != nil
                || address.range(of: word, options: [.caseInsensitive, .diacriticInsensitive]) != nil
        }
    }

    /// The page without the visits `isRemoved` picks out, or nil when nothing of it is left.
    /// The count drops by as many as went.
    func dropping(_ isRemoved: (Date) -> Bool) -> Visit? {
        let dates = visitDates
        let kept = dates.filter { !isRemoved($0) }
        guard kept.count < dates.count else { return self }
        var next = self
        next.visitCount = max(visitCount - (dates.count - kept.count), kept.count)
        guard let last = kept.last else {
            // Visits older than the kept times have no time of their own. They stay, dated at the
            // first visit, unless that went too.
            guard visitCount > dates.count, !isRemoved(firstVisitedAt) else { return nil }
            next.visitCount = max(next.visitCount, 1)
            next.recentVisits = [firstVisitedAt]
            next.lastVisitedAt = firstVisitedAt
            return next
        }
        next.recentVisits = kept
        next.lastVisitedAt = last
        if isRemoved(firstVisitedAt), let first = kept.first { next.firstVisitedAt = first }
        return next
    }
}

/// A stretch of time whose visits to one page were removed by hand, and when that was done.
/// Both ends count.
struct RemovedSpan: Codable, Equatable {
    var from: Date
    var to: Date
    var at: Date

    func contains(_ date: Date) -> Bool { from <= date && date <= to }
}

/// How far back "Clear history" reaches.
enum HistoryClearRange: String, CaseIterable, Identifiable {
    case lastHour, today, all

    var id: String { rawValue }

    /// The stretch that goes, ending now.
    func span(now: Date = .now, calendar: Calendar = .current) -> ClosedRange<Date> {
        switch self {
        case .lastHour: now.addingTimeInterval(-3600)...now
        case .today: calendar.startOfDay(for: now)...now
        case .all: Date.distantPast...now
        }
    }
}

/// One page on one day: a row in the History view.
struct HistoryEntry: Identifiable, Equatable {
    var visit: Visit
    /// The start of the day.
    var day: Date
    /// The last visit that day.
    var at: Date

    var id: String { "\(visit.id) \(day.timeIntervalSinceReferenceDate)" }
}

/// A day of history, newest visit first.
struct HistoryDay: Identifiable, Equatable {
    var day: Date
    var entries: [HistoryEntry]

    var id: Date { day }
}

/// Every page visited, kept on this device only. Feeds Recent, Frequent and the typed
/// suggestions in the command bar.
struct History {
    private(set) var visits: [Visit] = []
    /// What was removed by hand, by page (`Visit.id`). Sync merges visits and never drops one, so
    /// this is what stops a removed visit coming back from another device. See `replace(with:)`.
    private(set) var removals: [String: [RemovedSpan]] = [:]

    static let recentCap = 10
    static let entryCap = 3_000
    /// A second address inside this window, in the same tab, is a redirect, not a new visit.
    private static let redirectWindow: TimeInterval = 3
    /// How long a removal is remembered. A device that hasn't synced in this long can bring a visit back.
    static let removalMemory: TimeInterval = 90 * 86_400

    /// The last visit each tab recorded, so a redirect can take its place. Never saved.
    private var lastRecorded: [UUID: (id: String, at: Date)] = [:]

    init(visits: [Visit] = [], removals: [String: [RemovedSpan]] = [:]) {
        self.visits = visits
        self.removals = removals
    }

    /// Fragments drop so `#section` links don't split one page into many.
    static func key(for url: URL) -> URL? {
        guard let scheme = url.scheme?.lowercased(), scheme == "https" || scheme == "http", url.host() != nil else {
            return nil
        }
        guard var components = URLComponents(url: url, resolvingAgainstBaseURL: false) else { return url }
        components.fragment = nil
        return components.url ?? url
    }

    mutating func record(_ url: URL, title: String, spaceID: UUID, tabID: UUID, now: Date = .now) {
        guard let page = Self.key(for: url) else { return }
        let id = Visit(url: page, title: "", spaceID: spaceID).id

        if let last = lastRecorded[tabID], last.id != id, now.timeIntervalSince(last.at) < Self.redirectWindow {
            undo(last.id)
        }
        lastRecorded[tabID] = (id, now)

        if let i = visits.firstIndex(where: { $0.id == id }) {
            var visit = visits.remove(at: i)
            visit.visitCount += 1
            visit.lastVisitedAt = now
            visit.recentVisits = Array((visit.recentVisits + [now]).suffix(Self.recentCap))
            if !title.isEmpty { visit.title = title }
            visits.append(visit)
        } else {
            visits.append(Visit(
                url: page, title: title, spaceID: spaceID,
                firstVisitedAt: now, lastVisitedAt: now, recentVisits: [now]
            ))
        }
        if visits.count > Self.entryCap { visits.removeFirst(visits.count - Self.entryCap) }
    }

    /// Titles arrive after the address, so the newest visit picks its title up late.
    /// True when the title changed.
    @discardableResult
    mutating func setTitle(_ title: String, for url: URL, spaceID: UUID) -> Bool {
        guard !title.isEmpty, let page = Self.key(for: url) else { return false }
        let id = Visit(url: page, title: "", spaceID: spaceID).id
        guard let i = visits.lastIndex(where: { $0.id == id }), visits[i].title != title else { return false }
        visits[i].title = title
        return true
    }

    /// Takes the merged history from sync. Oldest visit first, as `record` keeps them.
    ///
    /// A visit removed here by hand stays removed: sync's merge adds visits up, so another device
    /// that hadn't heard of the removal sends them back. Those drop again here, and the next
    /// state handed to sync lacks them, which takes them off the other devices too. A visit this
    /// device holds is never dropped, so pages brought in after a removal stay.
    mutating func replace(with merged: [Visit], now: Date = .now) {
        forgetOldRemovals(now: now)
        guard !removals.isEmpty else {
            visits = Array(merged.suffix(Self.entryCap))
            return
        }
        let held = Dictionary(visits.map { ($0.id, $0) }, uniquingKeysWith: { a, _ in a })
        let kept = merged.compactMap { visit -> Visit? in
            guard let spans = removals[visit.id] else { return visit }
            let here = held[visit.id].map { Set($0.visitDates + [$0.firstVisitedAt]) } ?? []
            return visit.dropping { date in !here.contains(date) && spans.contains { $0.contains(date) } }
        }
        visits = Array(Self.oldestFirst(kept).suffix(Self.entryCap))
    }

    /// Adds pages from an import, oldest visit first as `record` keeps them, and drops the
    /// oldest past the cap. A page the Space already has keeps its own entry.
    mutating func takeIn(_ imported: [Visit]) {
        let had = Set(visits.map(\.id))
        let fresh = imported.filter { !had.contains($0.id) }
        guard !fresh.isEmpty else { return }
        let merged = (visits + fresh).enumerated().sorted { a, b in
            a.element.lastVisitedAt == b.element.lastVisitedAt ? a.offset < b.offset : a.element.lastVisitedAt < b.element.lastVisitedAt
        }.map(\.element)
        visits = Array(merged.suffix(Self.entryCap))
    }

    mutating func removeAll(now: Date = .now) {
        remove(through: now, now: now)
        lastRecorded.removeAll()
    }

    // MARK: Removing by hand

    /// Removes the visits made from `from` through `to`: to one page, in one Space, or everywhere.
    /// A page with visits outside that time keeps them. Returns how many pages changed.
    @discardableResult
    mutating func remove(from: Date = .distantPast, through to: Date, in spaceID: UUID? = nil, page: String? = nil,
                         now: Date = .now) -> Int {
        guard from <= to else { return 0 }
        let span = RemovedSpan(from: from, to: to, at: now)
        var changed = 0
        var next: [Visit] = []
        next.reserveCapacity(visits.count)
        for visit in visits {
            guard spaceID.map({ $0 == visit.spaceID }) ?? true, page.map({ $0 == visit.id }) ?? true else {
                next.append(visit)
                continue
            }
            let trimmed = visit.dropping(span.contains)
            if trimmed == visit {
                next.append(visit)
                continue
            }
            changed += 1
            removals[visit.id] = Self.joined((removals[visit.id] ?? []) + [span])
            if let trimmed { next.append(trimmed) }
        }
        guard changed > 0 else { return 0 }
        visits = Self.oldestFirst(next)
        forgetOldRemovals(now: now)
        return changed
    }

    /// Removes one day of visits. The day ends at `now` when it's today, so a visit made later stays.
    @discardableResult
    mutating func remove(day: Date, in spaceID: UUID? = nil, page: String? = nil, calendar: Calendar = .current,
                         now: Date = .now) -> Int {
        let span = Self.span(ofDay: day, calendar: calendar, now: now)
        return remove(from: span.lowerBound, through: span.upperBound, in: spaceID, page: page, now: now)
    }

    /// Clears the last hour, today, or everything, in one Space or all of them.
    @discardableResult
    mutating func clear(_ range: HistoryClearRange, in spaceID: UUID? = nil, calendar: Calendar = .current, now: Date = .now) -> Int {
        let span = range.span(now: now, calendar: calendar)
        return remove(from: span.lowerBound, through: span.upperBound, in: spaceID, now: now)
    }

    /// A day from its first moment to its last, or to `now` when the day isn't over.
    static func span(ofDay day: Date, calendar: Calendar = .current, now: Date = .now) -> ClosedRange<Date> {
        let start = calendar.startOfDay(for: day)
        let next = calendar.date(byAdding: .day, value: 1, to: start) ?? start.addingTimeInterval(86_400)
        return start...max(start, min(next.addingTimeInterval(-0.001), now))
    }

    private mutating func forgetOldRemovals(now: Date) {
        guard !removals.isEmpty else { return }
        let cutoff = now.addingTimeInterval(-Self.removalMemory)
        guard removals.values.contains(where: { $0.contains { $0.at < cutoff } }) else { return }
        removals = removals.compactMapValues { spans in
            let fresh = spans.filter { $0.at >= cutoff }
            return fresh.isEmpty ? nil : fresh
        }
    }

    /// Spans that touch become one, so a page removed day after day keeps a short list.
    private static func joined(_ spans: [RemovedSpan]) -> [RemovedSpan] {
        var result: [RemovedSpan] = []
        for span in spans.sorted(by: { $0.from < $1.from }) {
            if let last = result.last, span.from <= last.to {
                result[result.count - 1] = RemovedSpan(from: last.from, to: max(last.to, span.to), at: max(last.at, span.at))
            } else {
                result.append(span)
            }
        }
        return result
    }

    /// The order `record` keeps: oldest visit first. Ties keep the order they came in.
    private static func oldestFirst(_ visits: [Visit]) -> [Visit] {
        visits.enumerated().sorted { a, b in
            a.element.lastVisitedAt == b.element.lastVisitedAt ? a.offset < b.offset : a.element.lastVisitedAt < b.element.lastVisitedAt
        }.map(\.element)
    }

    private mutating func undo(_ id: String) {
        guard let i = visits.firstIndex(where: { $0.id == id }) else { return }
        if visits[i].visitCount <= 1 {
            visits.remove(at: i)
        } else {
            visits[i].visitCount -= 1
            visits[i].recentVisits.removeLast()
            visits[i].lastVisitedAt = visits[i].recentVisits.last ?? visits[i].firstVisitedAt
        }
    }

    // MARK: Queries

    func visits(in spaceID: UUID) -> [Visit] { visits.filter { $0.spaceID == spaceID } }

    /// Most recent first.
    func recent(in spaceID: UUID) -> [Visit] {
        visits(in: spaceID).sorted { $0.lastVisitedAt > $1.lastVisitedAt }
    }

    /// History by day, newest day first and newest visit first within it. A page visited on
    /// several days shows once under each, at its last visit that day. Nil is every Space.
    func days(in spaceID: UUID? = nil, matching query: String = "", calendar: Calendar = .current) -> [HistoryDay] {
        var byDay: [Date: [HistoryEntry]] = [:]
        for visit in visits where spaceID.map({ $0 == visit.spaceID }) ?? true {
            guard query.isEmpty || visit.matches(query) else { continue }
            var last: [Date: Date] = [:]
            for date in visit.visitDates {
                let day = calendar.startOfDay(for: date)
                last[day] = max(last[day] ?? date, date)
            }
            for (day, at) in last { byDay[day, default: []].append(HistoryEntry(visit: visit, day: day, at: at)) }
        }
        return byDay.keys.sorted(by: >).map { day in
            HistoryDay(day: day, entries: byDay[day, default: []].sorted {
                $0.at == $1.at ? $0.visit.id > $1.visit.id : $0.at > $1.at
            })
        }
    }

    /// One entry per site, strongest first. Each site opens at its own most-visited page.
    func frequentSites(in spaceID: UUID, excludingHosts excluded: Set<String> = [], now: Date = .now) -> [Visit] {
        let bySite = Dictionary(grouping: visits(in: spaceID).filter { $0.host.map { !excluded.contains($0) } ?? false }) {
            $0.host ?? ""
        }
        return bySite.values
            .compactMap { pages -> (Double, Int, Visit)? in
                guard let best = pages.max(by: { $0.frecency(now: now) < $1.frecency(now: now) }) else { return nil }
                let count = pages.reduce(0) { $0 + $1.visitCount }
                return (pages.reduce(0) { $0 + $1.frecency(now: now) }, count, best)
            }
            // Once isn't a habit.
            .filter { $0.1 >= 2 }
            .sorted { $0.0 > $1.0 }
            .map(\.2)
    }
}

/// History lives in its own file beside the app state, so the state saves that run on every
/// tab change don't rewrite a long history each time.
enum HistoryPersistence {
    private static var fileURL: URL? {
        guard let base = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask).first else {
            return nil
        }
        return base.appendingPathComponent(DebugFlags.dataFolder, isDirectory: true).appendingPathComponent("history.json")
    }

    /// What was removed by hand sits beside the history, in a file older builds never read.
    private static var removalsURL: URL? {
        fileURL?.deletingLastPathComponent().appendingPathComponent("history-removed.json")
    }

    /// The removals as last read or written, so a save that changes none skips the file.
    private static var savedRemovals: [String: [RemovedSpan]] = [:]

    static func load() -> History {
        let removals = removalsURL.flatMap { try? Data(contentsOf: $0) }
            .flatMap { try? JSONDecoder().decode([String: [RemovedSpan]].self, from: $0) } ?? [:]
        savedRemovals = removals
        guard let url = fileURL, let data = try? Data(contentsOf: url),
              let visits = decodeKeepingCopy(LossyArray<Visit>.self, from: data, at: url) else {
            return History(removals: removals)
        }
        return History(visits: visits.elements, removals: removals)
    }

    static func save(_ history: History) {
        guard let url = fileURL, let data = try? JSONEncoder().encode(history.visits) else { return }
        try? FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
        try? data.write(to: url, options: .atomic)
        guard history.removals != savedRemovals, let removalsURL else { return }
        if history.removals.isEmpty {
            try? FileManager.default.removeItem(at: removalsURL)
        } else if let data = try? JSONEncoder().encode(history.removals) {
            try? data.write(to: removalsURL, options: .atomic)
        }
        savedRemovals = history.removals
    }
}
