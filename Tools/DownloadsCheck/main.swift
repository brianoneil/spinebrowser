import Foundation

var failures = 0
func check(_ label: String, _ ok: Bool, _ detail: @autoclosure () -> String = "") {
    if ok { print("ok   \(label)") } else { failures += 1; print("FAIL \(label) \(detail())") }
}

let t0 = Date(timeIntervalSince1970: 1_800_000_000)
func item(_ name: String, at offset: TimeInterval = 0, source: String = "https://example.com/files/") -> DownloadItem {
    DownloadItem(fileName: name, sourceURL: URL(string: source + name), site: "example.com",
                 startedAt: t0.addingTimeInterval(offset))
}

// MARK: Names

do {
    func unique(_ suggested: String, _ taken: Set<String>) -> String {
        DownloadNaming.uniqueName(for: suggested) { taken.contains($0) }
    }
    check("name free", unique("report.pdf", []) == "report.pdf")
    check("name taken once", unique("report.pdf", ["report.pdf"]) == "report 1.pdf")
    check("name taken twice", unique("report.pdf", ["report.pdf", "report 1.pdf"]) == "report 2.pdf")
    check("name skips a gap it can fill", unique("report.pdf", ["report.pdf", "report 2.pdf"]) == "report 1.pdf")
    check("no extension", unique("LICENSE", ["LICENSE"]) == "LICENSE 1")
    check("tarball keeps its extension", unique("site.tar.gz", ["site.tar.gz"]) == "site 1.tar.gz",
          unique("site.tar.gz", ["site.tar.gz"]))
    check("dotted name numbers before the last dot", unique("v1.2.zip", ["v1.2.zip"]) == "v1.2 1.zip")
    check("slashes can't leave the folder", DownloadNaming.clean("../../etc/passwd") == "-..-etc-passwd",
          DownloadNaming.clean("../../etc/passwd"))
    check("colon goes", DownloadNaming.clean("a:b.txt") == "a-b.txt")
    check("leading dots go", DownloadNaming.clean(".hidden.txt") == "hidden.txt")
    check("empty gets a name", DownloadNaming.clean("  ") == "Download")
    check("only dots gets a name", DownloadNaming.clean("...") == "Download")
    check("control characters go", DownloadNaming.clean("a\u{0}b\n.txt") == "ab.txt")
    let long = String(repeating: "x", count: 400) + ".pdf"
    let cleaned = DownloadNaming.clean(long)
    check("long name is cut, extension kept", cleaned.count == 184 && cleaned.hasSuffix(".pdf"), "\(cleaned.count)")
    check("long name still numbers inside 255 bytes", unique(long, [cleaned]).utf8.count <= 255)
    check("split plain", DownloadNaming.split("a.b") == ("a", "b"))
    check("split tar", DownloadNaming.split("a.tar.bz2") == ("a", "tar.bz2"))
    check("split bare tar.gz stays whole", DownloadNaming.split(".tar.gz").base == ".tar")
}

// MARK: States

do {
    var list = DownloadList()
    let a = item("a.zip")
    list.begin(a)
    check("begin runs", list.item(a.id)?.state == .running && list.running.count == 1)
    check("a name is only a guess until it's placed", !list.reserves("a.zip") && list.item(a.id)?.isPlaced == false)
    check("set file", list.setFile(a.id, name: "a 1.zip", total: 1000) && list.item(a.id)?.fileName == "a 1.zip"
          && list.item(a.id)?.isPlaced == true)
    check("running name is reserved", list.reserves("A 1.ZIP") && !list.reserves("b.zip"))
    check("a download doesn't block its own name", !list.reserves("a 1.zip", except: a.id))
    check("progress", list.progress(a.id, received: 250, total: nil) && list.item(a.id)?.fraction == 0.25)
    check("same progress changes nothing", !list.progress(a.id, received: 250, total: 1000))
    check("progress never counts backwards", !list.progress(a.id, received: 0, total: 1000)
          && list.item(a.id)?.bytesReceived == 250)
    check("unknown total has no fraction", {
        var l = DownloadList(); let u = item("u.bin"); l.begin(u); l.progress(u.id, received: 10, total: -1)
        return l.item(u.id)?.fraction == nil && l.item(u.id)?.bytesReceived == 10
    }())
    check("finish", list.finish(a.id, size: 1000, now: t0.addingTimeInterval(9)))
    let done = list.item(a.id)
    check("done is whole", done?.state == .done && done?.bytesReceived == 1000 && done?.finishedAt == t0.addingTimeInterval(9))
    check("done releases its name", !list.reserves("a 1.zip"))
    check("done can't finish twice", !list.finish(a.id))
    check("done can't fail", !list.fail(a.id, reason: "x") && list.item(a.id)?.failure == nil)
    check("done can't be cancelled", !list.cancel(a.id) && list.item(a.id)?.state == .done)
    check("done ignores late progress", !list.progress(a.id, received: 5, total: 1000))

    let b = item("b.zip", at: 10)
    list.begin(b)
    list.setFile(b.id, name: "b.zip", total: 1000)
    list.progress(b.id, received: 400, total: 1000)
    check("fail", list.fail(b.id, reason: "The connection dropped partway.", now: t0.addingTimeInterval(20)))
    check("failed keeps its reason and bytes", list.item(b.id)?.failure == "The connection dropped partway."
          && list.item(b.id)?.bytesReceived == 400)
    check("failed can't finish", !list.finish(b.id))
    check("a failed download's partial is listed", list.partials.map(\.id) == [b.id])
    check("retry resuming keeps bytes", list.retry(b.id, resuming: true, now: t0.addingTimeInterval(30))
          && list.item(b.id)?.state == .running && list.item(b.id)?.bytesReceived == 400
          && list.item(b.id)?.failure == nil && list.item(b.id)?.finishedAt == nil
          && list.item(b.id)?.isPlaced == true)
    check("retry moves to the newest slot", list.items.last?.id == b.id
          && list.item(b.id)?.startedAt == t0.addingTimeInterval(30))
    check("running can't retry", !list.retry(b.id, resuming: false))
    check("running can't be removed", !list.remove(b.id))
    check("cancel", list.cancel(b.id) && list.item(b.id)?.state == .cancelled)
    check("cancelled can't fail afterwards", !list.fail(b.id, reason: "late"))
    check("retry from scratch resets bytes", list.retry(b.id, resuming: false)
          && list.item(b.id)?.bytesReceived == 0 && list.item(b.id)?.bytesTotal == nil
          && list.item(b.id)?.isPlaced == false)
    list.setFile(b.id, name: "b.zip", total: 2000)
    list.finish(b.id, size: 2000)
    check("a done file is no partial", list.partials.isEmpty)
    // The person moved b.zip away; a new download takes the free name.
    let b2 = item("b.zip", at: 35)
    list.begin(b2)
    list.setFile(b2.id, name: "b.zip", total: 10)
    check("a reused name leaves the older entry without a file",
          list.item(b.id)?.isPlaced == false && list.item(b2.id)?.isPlaced == true)
    list.finish(b2.id)
    list.remove(b2.id)
    list.releaseFile(a.id)
    check("release file", list.item(a.id)?.isPlaced == false)
    check("a done one can start over", list.retry(a.id, resuming: false) && list.item(a.id)?.state == .running)
    list.cancel(a.id)

    let c = item("c.zip", at: 40)
    list.begin(c)
    let gone = list.clearFinished()
    check("clear leaves the running one", gone.count == 2 && list.items.map(\.id) == [c.id])
    check("remove unknown", !list.remove(UUID()))
    list.cancel(c.id)
    check("remove", list.remove(c.id) && list.items.isEmpty)
}

// MARK: Cap

do {
    var list = DownloadList()
    let first = item("first.bin")
    list.begin(first)
    for n in 0..<(DownloadList.cap + 5) {
        let next = item("f\(n).bin", at: Double(n + 1))
        list.begin(next)
        list.finish(next.id)
    }
    check("cap holds finished entries", list.items.filter { !$0.isRunning }.count == DownloadList.cap)
    check("cap never drops a running one", list.item(first.id)?.isRunning == true)
    check("cap drops the oldest", !list.items.contains { $0.fileName == "f0.bin" } && list.items.last?.fileName == "f\(DownloadList.cap + 4).bin")
}

// MARK: Saving

do {
    var list = DownloadList()
    let done = item("done.pdf"), failed = item("failed.pdf", at: 1), cancelled = item("cancelled.pdf", at: 2)
    let running = item("running.pdf", at: 3)
    var quiet = item("private.pdf", at: 4)
    quiet.keepsRecord = false
    var blob = item("made-by-page.csv", at: 5)
    blob.sourceURL = nil
    blob.profileID = UUID()
    [done, failed, cancelled, running, quiet, blob].forEach { list.begin($0) }
    list.setFile(done.id, name: "done.pdf", total: 1234)
    list.setFile(running.id, name: "running.pdf", total: 100)
    list.finish(done.id, size: 1234, now: t0.addingTimeInterval(6))
    list.fail(failed.id, reason: "You’re offline.", now: t0.addingTimeInterval(7))
    list.cancel(cancelled.id, now: t0.addingTimeInterval(8))
    list.progress(running.id, received: 77, total: 100)
    list.finish(quiet.id)
    list.finish(blob.id, size: 9)

    let data = try! JSONEncoder().encode(list.saved)
    let read = try! JSONDecoder().decode([DownloadItem].self, from: data)
    let later = t0.addingTimeInterval(1000)
    let back = DownloadList(restoring: read, now: later)

    check("unrecorded download isn't saved", !read.contains { $0.fileName == "private.pdf" } && read.count == 5)
    check("done round-trips", back.item(done.id) == list.item(done.id))
    check("failed round-trips", back.item(failed.id) == list.item(failed.id))
    check("cancelled round-trips", back.item(cancelled.id) == list.item(cancelled.id))
    check("blob round-trips without a source", back.item(blob.id) == list.item(blob.id) && back.item(blob.id)?.canStartOver == false)
    let died = back.item(running.id)
    check("running comes back failed", died?.state == .failed && died?.failure == DownloadFailure.quit
          && died?.finishedAt == later && died?.bytesReceived == 77)
    check("its partial is the only one to tidy", back.partials.map(\.fileName) == ["running.pdf"])
    check("nothing runs after a restore", back.running.isEmpty)
    check("order survives", back.items.map(\.id) == list.saved.map(\.id))
    check("restored entries keep a record", back.saved.count == 5)

    var live = list
    let dropped = live.removeUnrecorded()
    check("unrecorded entries drop on request", dropped.map(\.fileName) == ["private.pdf"] && live.items.count == 5)
}

// MARK: Days

do {
    var calendar = Calendar(identifier: .gregorian)
    calendar.timeZone = TimeZone(identifier: "America/New_York")!
    func at(_ day: Int, _ hour: Int, _ minute: Int = 0) -> Date {
        calendar.date(from: DateComponents(year: 2026, month: 12, day: day, hour: hour, minute: minute))!
    }
    var list = DownloadList()
    func add(_ name: String, _ date: Date) {
        var next = item(name); next.startedAt = date; list.begin(next); list.finish(next.id)
    }
    add("mon-morning.pdf", at(14, 9))
    add("sun-late.pdf", at(13, 23, 59))
    add("mon-midnight.pdf", at(14, 0))
    add("sat.zip", at(12, 12))
    add("mon-evening.pdf", at(14, 18))

    let groups = list.groups(calendar: calendar)
    check("three days, newest first", groups.map(\.day) == [at(14, 0), at(13, 0), at(12, 0)])
    check("newest first inside a day", groups[0].items.map(\.fileName) == ["mon-evening.pdf", "mon-morning.pdf", "mon-midnight.pdf"])
    check("a minute before midnight is the day before", groups[1].items.map(\.fileName) == ["sun-late.pdf"])
    let pdfs = list.groups(calendar: calendar) { $0.fileName.hasSuffix(".pdf") }
    check("a filter drops empty days", pdfs.count == 2 && pdfs.flatMap(\.items).count == 4)
    check("no matches, no groups", list.groups(calendar: calendar) { _ in false }.isEmpty)

    var utc = Calendar(identifier: .gregorian)
    utc.timeZone = TimeZone(identifier: "UTC")!
    check("days follow the calendar's time zone", list.groups(calendar: utc).first?.items.count == 4,
          "\(list.groups(calendar: utc).map { $0.items.count })")
}

// MARK: Reasons and sites

do {
    check("cancel isn't a failure", DownloadFailure.reason(domain: NSURLErrorDomain, code: NSURLErrorCancelled) == nil)
    check("offline", DownloadFailure.reason(domain: NSURLErrorDomain, code: NSURLErrorNotConnectedToInternet) == "You’re offline.")
    check("dropped", DownloadFailure.reason(domain: NSURLErrorDomain, code: NSURLErrorNetworkConnectionLost) == "The connection dropped partway.")
    check("disk full", DownloadFailure.reason(domain: NSCocoaErrorDomain, code: NSFileWriteOutOfSpaceError) == "There isn’t enough room to save it.")
    check("disk full, posix", DownloadFailure.reason(domain: NSPOSIXErrorDomain, code: 28) == "There isn’t enough room to save it.")
    check("unknown still says something", DownloadFailure.reason(domain: "WebKitErrorDomain", code: 102) == DownloadFailure.generic)
    check("site drops www", DownloadItem.site(of: URL(string: "https://www.example.com/a.zip")) == "example.com")
    check("blob has no site", DownloadItem.site(of: URL(string: "blob:https://example.com/1234")) == nil)
    check("web address can start over", item("a.zip").canStartOver)
}

print(failures == 0 ? "ALL PASSED" : "\(failures) FAILED")
exit(failures == 0 ? 0 : 1)
