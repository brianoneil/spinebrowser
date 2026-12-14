import Foundation
import SQLite3
import Testing
@testable import SpineImport

struct HistoryReaderTests {
    /// 2026-12-14 15:30:00 UTC.
    static let reference = Date(timeIntervalSince1970: 1_797_262_200)

    @Test func timesConvert() {
        // Chromium: microseconds since 1601. Worked out by hand for the reference date.
        #expect(ArcValues.chromiumDate(13_441_735_800_000_000) == Self.reference)
        #expect(ArcValues.chromiumDate(11_644_473_600_000_000) == Date(timeIntervalSince1970: 0))
        #expect(ArcValues.chromiumDate(0) == nil)
        // Arc: seconds since 2001-01-01.
        #expect(ArcValues.arcDate(818_955_000.0) == Self.reference)
        #expect(ArcValues.arcDate(0) == Date(timeIntervalSinceReferenceDate: 0))
    }

    @Test func pagesKeepCountsFirstLastAndTheLastTenVisits() throws {
        let folder = try TempFolder()
        let file = folder.url.appendingPathComponent("History")
        let hour: Int64 = 3_600_000_000
        let base = chromiumTime(Self.reference)
        let visits = (0..<12).map { base - Int64(11 - $0) * hour }
        var builder = HistoryBuilder()
        builder.pages = [
            .init(url: "https://often.example.com/", title: "Often", visitCount: 12, lastVisit: visits.last!, visits: visits.shuffled()),
            .init(url: "https://once.example.com/", title: " ", visitCount: 1, lastVisit: base - 48 * hour),
            .init(url: "https://frame.example.com/", title: "Frame", visitCount: 3, lastVisit: base, hidden: true),
            .init(url: "chrome://newtab/", title: "New tab", visitCount: 9, lastVisit: base),
            .init(url: nil, title: "Broken", visitCount: 1, lastVisit: base),
            .init(url: "https://never.example.com/", title: "Never", visitCount: 0, lastVisit: 0),
        ]
        try builder.write(to: file)

        let part = try #require(ChromiumHistoryReader.read(historyFile: file, profile: "Default"))
        #expect(part.skipped == 1)
        #expect(part.value.map(\.url) == ["https://often.example.com/", "https://once.example.com/"])

        let often = part.value[0]
        #expect(often.title == "Often")
        #expect(often.visitCount == 12)
        #expect(often.lastVisit == Self.reference)
        #expect(often.firstVisit == Self.reference.addingTimeInterval(-11 * 3600))
        #expect(often.recentVisits.count == 10)
        #expect(often.recentVisits.first == Self.reference)
        #expect(often.recentVisits.last == Self.reference.addingTimeInterval(-9 * 3600))
        #expect(often.recentVisits == often.recentVisits.sorted(by: >))

        let once = part.value[1]
        #expect(once.title == nil)
        #expect(once.recentVisits.isEmpty)
        #expect(once.firstVisit == once.lastVisit)
        #expect(once.profile == "Default")
    }

    @Test func readsAnUncheckpointedWAL() throws {
        let folder = try TempFolder()
        let file = folder.url.appendingPathComponent("History")
        var db: OpaquePointer?
        #expect(sqlite3_open(file.path, &db) == SQLITE_OK)
        defer { sqlite3_close(db) }
        let sql = """
            PRAGMA journal_mode=WAL; PRAGMA wal_autocheckpoint=0;
            CREATE TABLE urls(id INTEGER PRIMARY KEY, url TEXT, title TEXT, visit_count INTEGER, last_visit_time INTEGER, hidden INTEGER DEFAULT 0);
            CREATE TABLE visits(id INTEGER PRIMARY KEY, url INTEGER, visit_time INTEGER);
            INSERT INTO urls VALUES(1, 'https://wal.example.com/', 'WAL', 1, \(chromiumTime(Self.reference)), 0);
            INSERT INTO visits VALUES(1, 1, \(chromiumTime(Self.reference)));
            """
        #expect(sqlite3_exec(db, sql, nil, nil, nil) == SQLITE_OK)
        // The writer is still open, as Arc would be: the rows live only in History-wal.
        #expect(FileManager.default.fileExists(atPath: file.path + "-wal"))

        let part = try #require(ChromiumHistoryReader.read(historyFile: file))
        #expect(part.value.map(\.url) == ["https://wal.example.com/"])
        #expect(part.value.first?.recentVisits == [Self.reference])
    }

    @Test func missingOrBrokenFiles() throws {
        let folder = try TempFolder()
        #expect(ChromiumHistoryReader.read(historyFile: folder.url.appendingPathComponent("History")) == nil)
        let junk = try folder.write("Junk", "not a database")
        #expect(ChromiumHistoryReader.read(historyFile: junk) == nil)
    }
}
