import Foundation

var failures = 0
func check(_ label: String, _ ok: Bool, _ detail: @autoclosure () -> String = "") {
    if ok { print("ok   \(label)") } else { failures += 1; print("FAIL \(label) \(detail())") }
}

var utc = Calendar(identifier: .gregorian)
utc.timeZone = TimeZone(identifier: "UTC")!

/// A time on a day of December 2026, UTC.
func at(_ day: Int, _ hour: Int = 12, _ minute: Int = 0) -> Date {
    utc.date(from: DateComponents(year: 2026, month: 12, day: day, hour: hour, minute: minute))!
}
func day(_ d: Int) -> Date { at(d, 0) }

let work = UUID(), home = UUID()

/// A page with the given visit times, oldest first. `count` above the times stands for older, undated visits.
func page(_ address: String, _ title: String, space: UUID = work, _ dates: [Date], count: Int? = nil, first: Date? = nil) -> Visit {
    Visit(url: URL(string: address)!, title: title, spaceID: space, visitCount: count ?? dates.count,
          firstVisitedAt: first ?? dates.first!, lastVisitedAt: dates.last!, recentVisits: dates)
}
func titles(_ day: HistoryDay) -> [String] { day.entries.map(\.visit.title) }
func visit(_ history: History, _ title: String) -> Visit? { history.visits.first { $0.title == title } }

let now = at(14, 15)
let kinfolk = page("https://www.kinfolk.com/stories", "Kinfolk Stories", [at(12, 9), at(13, 10), at(14, 14, 30)])
let trains = page("https://bahn.example/zürich-mailand", "Zürich nach Mailand", [at(13, 8)])
let docs = page("https://docs.example.com/guide", "The Guide", [at(14, 9), at(14, 11)])
let recipe = page("https://cooking.example/soup", "Soup", space: home, [at(14, 13)])
let old = page("https://old.example/", "Old", space: home, [at(2, 7)])
/// Oldest visit first, as History keeps them.
func fresh() -> History { History(visits: [old, trains, docs, recipe, kinfolk]) }

// MARK: Grouping by day

do {
    let days = fresh().days(in: work, calendar: utc)
    check("days: newest day first", days.map(\.day) == [day(14), day(13), day(12)], "\(days.map(\.day))")
    check("days: newest visit first within a day", titles(days[0]) == ["Kinfolk Stories", "The Guide"], "\(titles(days[0]))")
    check("days: a page shows once under each day it was visited",
          days.map { $0.entries.filter { $0.visit.title == "Kinfolk Stories" }.count } == [1, 1, 1])
    check("days: a row carries the last visit of its day", days[0].entries[1].at == at(14, 11))
    check("days: one Space only", days.allSatisfy { $0.entries.allSatisfy { $0.visit.spaceID == work } })
    let all = fresh().days(calendar: utc)
    check("days: every Space", all.map(\.day) == [day(14), day(13), day(12), day(2)]
          && titles(all[0]) == ["Kinfolk Stories", "Soup", "The Guide"], "\(all.map(titles))")
    check("days: row ids are unique", Set(all.flatMap(\.entries).map(\.id)).count == all.flatMap(\.entries).count)
    check("days: empty history", History().days(calendar: utc).isEmpty)
    let undated = Visit(url: URL(string: "https://bare.example/")!, title: "Bare", spaceID: work, visitCount: 1,
                        firstVisitedAt: at(5), lastVisitedAt: at(5), recentVisits: [])
    check("days: a page with no kept times shows at its last visit",
          History(visits: [undated]).days(calendar: utc).map(\.day) == [day(5)])
}

// MARK: Search

do {
    check("search: title", kinfolk.matches("stories"))
    check("search: address", kinfolk.matches("kinfolk.com"))
    check("search: case doesn't count", kinfolk.matches("KINFOLK"))
    check("search: accents don't count", trains.matches("zurich"))
    check("search: every word, in title or address", docs.matches("guide docs.example") && !docs.matches("guide kinfolk"))
    check("search: no match", !kinfolk.matches("soup"))
    check("search: blank matches all", kinfolk.matches("") && kinfolk.matches("  "))
    let days = fresh().days(matching: "example", calendar: utc)
    check("search: narrows the days", days.map(titles) == [["Soup", "The Guide"], ["Zürich nach Mailand"], ["Old"]], "\(days.map(titles))")
    check("search: within a Space", fresh().days(in: home, matching: "example", calendar: utc).map(titles) == [["Soup"], ["Old"]])
}

// MARK: Removing one visit

do {
    var history = fresh()
    let changed = history.remove(day: day(13), page: kinfolk.id, calendar: utc, now: now)
    let left = visit(history, "Kinfolk Stories")
    check("remove one: one page changed", changed == 1)
    check("remove one: that day's visit goes, the others stay", left?.recentVisits == [at(12, 9), at(14, 14, 30)])
    check("remove one: the count drops", left?.visitCount == 2)
    check("remove one: nothing else changed", history.visits.filter { $0.title != "Kinfolk Stories" } == [old, trains, docs, recipe])
    check("remove one: the row is gone", history.days(in: work, calendar: utc)[1].entries.map(\.visit.title) == ["Zürich nach Mailand"])

    history.remove(day: day(14), page: kinfolk.id, calendar: utc, now: now)
    check("remove one: the last visit steps back", visit(history, "Kinfolk Stories")?.lastVisitedAt == at(12, 9))
    check("remove one: order stays oldest first", history.visits.map(\.lastVisitedAt) == history.visits.map(\.lastVisitedAt).sorted())
    history.remove(day: day(12), page: kinfolk.id, calendar: utc, now: now)
    check("remove one: the last one takes the page with it", visit(history, "Kinfolk Stories") == nil)
    check("remove one: the same page in another Space stays",
          { var h = History(visits: [recipe, page("https://cooking.example/soup", "Soup at work", [at(14, 13)])])
            h.remove(day: day(14), page: recipe.id, calendar: utc, now: now)
            return h.visits.map(\.title) == ["Soup at work"] }())
    check("remove one: a miss changes nothing", { var h = fresh(); return h.remove(day: day(1), page: kinfolk.id, calendar: utc, now: now) == 0 && h.visits == fresh().visits && h.removals.isEmpty }())

    // Today ends at now: a visit made after the removal isn't covered by it.
    var today = History(visits: [docs])
    today.remove(day: day(14), page: docs.id, calendar: utc, now: now)
    check("remove one: today's span ends now", today.removals[docs.id]?.first?.to == now)
    today.record(docs.url, title: "The Guide", spaceID: work, tabID: UUID(), now: at(14, 16))
    today.replace(with: today.visits, now: at(14, 17))
    check("remove one: a later visit the same day stays", visit(today, "The Guide")?.recentVisits == [at(14, 16)])
}

// MARK: Pages with more visits than kept times

do {
    let ten = (0..<10).map { at(14, 1, $0) }
    let busy = page("https://mail.example/", "Mail", ten, count: 30, first: at(1))
    var history = History(visits: [busy])
    history.remove(from: at(14, 0), through: now, now: now)
    let left = visit(history, "Mail")
    check("busy page: older visits stay, dated at the first", left?.recentVisits == [at(1)] && left?.lastVisitedAt == at(1))
    check("busy page: the count drops by what went", left?.visitCount == 20)
    var gone = History(visits: [busy])
    gone.remove(through: now, now: now)
    check("busy page: clearing everything takes it", gone.visits.isEmpty)
    let partial = page("https://feed.example/", "Feed", [at(10), at(14, 9)], count: 12, first: at(1))
    var trimmed = History(visits: [partial])
    trimmed.remove(day: day(14), calendar: utc, now: now)
    check("busy page: a trim keeps the undated count", visit(trimmed, "Feed")?.visitCount == 11)
}

// MARK: Removing a range

do {
    var hour = fresh()
    check("last hour: pages changed", hour.remove(from: now.addingTimeInterval(-3600), through: now, in: work, now: now) == 1)
    check("last hour: only visits inside it go", visit(hour, "Kinfolk Stories")?.recentVisits == [at(12, 9), at(13, 10)]
          && visit(hour, "The Guide") == docs)

    var today = fresh()
    today.remove(day: now, in: work, calendar: utc, now: now)
    check("today: this Space's visits today go", today.days(in: work, calendar: utc).map(\.day) == [day(13), day(12)])
    check("today: other Spaces keep theirs", visit(today, "Soup") == recipe)
    check("today: a page seen only today goes whole", visit(today, "The Guide") == nil)

    var everyToday = fresh()
    everyToday.remove(day: now, calendar: utc, now: now)
    check("today, every Space", everyToday.days(calendar: utc).map(\.day) == [day(13), day(12), day(2)])

    var day13 = fresh()
    day13.remove(day: day(13), in: work, calendar: utc, now: now)
    check("a past day: gone, its neighbours stay", day13.days(in: work, calendar: utc).map(\.day) == [day(14), day(12)])
    check("a past day: the span is the whole day", day13.removals[trains.id]?.first?.from == day(13)
          && day13.removals[trains.id]!.first!.to < day(14) && day13.removals[trains.id]!.first!.to > at(13, 23, 59))

    var cleared = fresh()
    cleared.clear(.lastHour, in: work, calendar: utc, now: now)
    check("clear: the last hour", cleared.visits == hour.visits)
    cleared = fresh()
    cleared.clear(.today, calendar: utc, now: now)
    check("clear: today", cleared.visits == everyToday.visits)
    cleared = fresh()
    check("clear: all, in one Space", cleared.clear(.all, in: home, calendar: utc, now: now) == 2 && cleared.visits(in: home).isEmpty
          && cleared.visits(in: work).count == 3)
    check("clear: the hour starts an hour back", HistoryClearRange.lastHour.span(now: now, calendar: utc) == at(14, 14)...now)
    check("clear: today starts at midnight", HistoryClearRange.today.span(now: now, calendar: utc) == day(14)...now)

    var all = fresh()
    all.remove(through: now, in: work, now: now)
    check("all: the Space empties", all.visits(in: work).isEmpty && all.visits(in: home).count == 2)
    var everything = fresh()
    everything.removeAll(now: now)
    check("removeAll: everything goes", everything.visits.isEmpty)
    check("removeAll: and is remembered as removed", everything.removals.count == 5)
    check("an upside-down range does nothing", { var h = fresh(); return h.remove(from: now, through: at(1), now: now) == 0 && h.visits == fresh().visits }())
}

// MARK: Sync must not bring removed visits back

do {
    // Another device still has the visit this one removed, and sync hands the merged page back.
    var history = fresh()
    history.remove(day: day(13), page: kinfolk.id, calendar: utc, now: now)
    let trimmed = history.visits
    history.replace(with: fresh().visits, now: now)
    check("replace: a removed visit doesn't come back", history.visits == trimmed, "\(history.visits.map(\.recentVisits))")

    // The other device also has a visit made after the removal. That one is new, and stays.
    var merged = kinfolk
    merged.recentVisits.append(at(14, 15, 30))
    merged.lastVisitedAt = at(14, 15, 30)
    merged.visitCount = 4
    history.replace(with: [old, trains, docs, recipe, merged], now: at(14, 16))
    let left = visit(history, "Kinfolk Stories")
    check("replace: a newer visit from another device stays", left?.recentVisits == [at(12, 9), at(14, 14, 30), at(14, 15, 30)])
    check("replace: the count is the merged count less what was removed", left?.visitCount == 3)

    // A page removed whole, sent back by a device that hadn't heard.
    var whole = fresh()
    whole.remove(through: now, in: work, now: now)
    whole.replace(with: fresh().visits, now: now)
    check("replace: a removed page doesn't come back", whole.visits.map(\.title) == ["Old", "Soup"], "\(whole.visits.map(\.title))")
    check("replace: pages never removed pass through", whole.visits == [old, recipe])

    // The same, with a visit made elsewhere before the removal that this device never saw.
    var unseen = docs
    unseen.recentVisits.insert(at(13, 22), at: 0)
    unseen.firstVisitedAt = at(13, 22)
    unseen.visitCount = 3
    whole.replace(with: [old, recipe, unseen], now: now)
    check("replace: nor does an older visit this device never saw", visit(whole, "The Guide") == nil)

    // Pages brought in here after a clear (an import) hold dates inside the removed time. They stay.
    var imported = History(visits: [docs])
    imported.removeAll(now: now)
    imported.takeIn([docs])
    imported.replace(with: [docs], now: at(14, 16))
    check("replace: what this device holds is never dropped", imported.visits == [docs])

    // Settles: what replace leaves is what sync is told next, and taking that back changes nothing.
    var settled = fresh()
    settled.remove(day: day(14), in: work, calendar: utc, now: now)
    settled.replace(with: fresh().visits, now: now)
    let once = settled.visits
    settled.replace(with: once, now: now)
    check("replace: settles", settled.visits == once)
    check("replace: keeps oldest first", once.map(\.lastVisitedAt) == once.map(\.lastVisitedAt).sorted())

    // A busy page removed down to its first visit reads the same from a merged copy.
    let ten = (0..<10).map { at(14, 1, $0) }
    let busy = page("https://mail.example/", "Mail", ten, count: 30, first: at(1))
    var mail = History(visits: [busy])
    mail.remove(day: day(14), calendar: utc, now: now)
    let kept = mail.visits
    mail.replace(with: [busy], now: now)
    check("replace: a busy page settles too", mail.visits == kept, "\(mail.visits)")

    // Removals are remembered for a while, not for good.
    var aged = fresh()
    aged.remove(day: day(13), page: kinfolk.id, calendar: utc, now: now)
    aged.replace(with: fresh().visits, now: now.addingTimeInterval(History.removalMemory + 1))
    check("replace: a removal is forgotten after its time", aged.removals.isEmpty && visit(aged, "Kinfolk Stories") == kinfolk)

    // With nothing removed, replace is the plain swap it always was.
    var plain = History(visits: [old])
    plain.replace(with: fresh().visits, now: now)
    check("replace: untouched history swaps in whole", plain.visits == fresh().visits)
}

// MARK: Bookkeeping

do {
    var history = fresh()
    history.remove(day: day(12), page: kinfolk.id, calendar: utc, now: now)
    history.remove(day: day(14), page: kinfolk.id, calendar: utc, now: now)
    check("removals: spans apart stay apart", history.removals[kinfolk.id]?.count == 2)
    history.remove(from: at(12, 20), through: at(14, 3), page: kinfolk.id, now: now)
    check("removals: spans that touch join", history.removals[kinfolk.id]?.count == 1
          && history.removals[kinfolk.id]?.first?.from == day(12) && history.removals[kinfolk.id]?.first?.to == now,
          "\(history.removals[kinfolk.id] ?? [])")
    let data = try! JSONEncoder().encode(history.removals)
    let back = try! JSONDecoder().decode([String: [RemovedSpan]].self, from: data)
    check("removals: survive the file", back == history.removals)
    var cleared = fresh()
    cleared.removeAll(now: now)
    let all = try! JSONDecoder().decode([String: [RemovedSpan]].self, from: JSONEncoder().encode(cleared.removals))
    check("removals: a clear of everything survives the file", all == cleared.removals)

    // Recording goes on as before after a removal.
    var again = fresh()
    again.remove(through: now, now: now)
    again.record(docs.url, title: "The Guide", spaceID: work, tabID: UUID(), now: at(14, 16))
    check("record: a page removed starts over at one visit", visit(again, "The Guide")?.visitCount == 1
          && visit(again, "The Guide")?.firstVisitedAt == at(14, 16))
}

print(failures == 0 ? "\nAll history checks passed." : "\n\(failures) history check(s) failed.")
exit(failures == 0 ? 0 : 1)
