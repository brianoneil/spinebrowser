import Foundation
import SQLite3

/// Reads a Chromium `History` database: one `ImportVisit` per page.
///
/// Arc keeps the file open while it runs, so the reader never touches it in place. It copies
/// the database and its `-wal`, `-shm` and `-journal` siblings to a temporary folder,
/// reads the copy, and deletes the copy.
public enum ChromiumHistoryReader {
    /// How many recent visit times each page keeps.
    public static let recentVisitLimit = 10

    /// Reads the database at `historyFile`. Returns nil when the file is missing or
    /// isn't a database with a `urls` table.
    public static func read(historyFile: URL, profile: String = defaultProfileDirectory) -> ImportPart<[ImportVisit]>? {
        let files = FileManager.default
        guard files.fileExists(atPath: historyFile.path) else { return nil }
        let folder = files.temporaryDirectory.appendingPathComponent("SpineImport-\(UUID().uuidString)", isDirectory: true)
        defer { try? files.removeItem(at: folder) }
        do {
            try files.createDirectory(at: folder, withIntermediateDirectories: true)
            let copy = folder.appendingPathComponent("History")
            try files.copyItem(at: historyFile, to: copy)
            for suffix in ["-wal", "-shm", "-journal"] {
                let sibling = URL(fileURLWithPath: historyFile.path + suffix)
                if files.fileExists(atPath: sibling.path) {
                    try? files.copyItem(at: sibling, to: URL(fileURLWithPath: copy.path + suffix))
                }
            }
            return readInPlace(copy, profile: profile)
        } catch {
            return nil
        }
    }

    /// Reads a database without copying it first. Only for files nothing else holds open.
    static func readInPlace(_ file: URL, profile: String) -> ImportPart<[ImportVisit]>? {
        var handle: OpaquePointer?
        // Read-write on the private copy, so SQLite can replay a WAL or journal Arc left behind.
        guard sqlite3_open_v2(file.path, &handle, SQLITE_OPEN_READWRITE, nil) == SQLITE_OK, let db = handle else {
            sqlite3_close(handle)
            return nil
        }
        defer { sqlite3_close(db) }

        let urlColumns = columns(of: "urls", in: db)
        guard ["id", "url"].allSatisfy(urlColumns.contains) else { return nil }
        func column(_ name: String, or fallback: String) -> String { urlColumns.contains(name) ? name : fallback }
        var query = "SELECT id, url, \(column("title", or: "NULL")), \(column("visit_count", or: "0")), "
            + "\(column("last_visit_time", or: "0")) FROM urls"
        // Hidden rows are subframe and redirect pages the person never saw as a page.
        if urlColumns.contains("hidden") { query += " WHERE hidden = 0" }

        // Visit times per url id, newest first.
        var times: [Int64: [Int64]] = [:]
        var oldest: [Int64: Int64] = [:]
        if Set(["url", "visit_time"]).isSubset(of: columns(of: "visits", in: db)) {
            each("SELECT url, visit_time FROM visits WHERE visit_time > 0 ORDER BY visit_time DESC", in: db) { row in
                let id = sqlite3_column_int64(row, 0)
                let time = sqlite3_column_int64(row, 1)
                if times[id, default: []].count < recentVisitLimit { times[id, default: []].append(time) }
                oldest[id] = time
            }
        }
        var counts: [Int64: Int] = [:]
        if Set(["url"]).isSubset(of: columns(of: "visits", in: db)) {
            each("SELECT url, COUNT(*) FROM visits GROUP BY url", in: db) { row in
                counts[sqlite3_column_int64(row, 0)] = Int(sqlite3_column_int64(row, 1))
            }
        }

        var visits: [ImportVisit] = []
        var skipped = 0
        let ok = each(query, in: db) { row in
            let id = sqlite3_column_int64(row, 0)
            guard let raw = string(row, 1) else {
                skipped += 1
                return
            }
            guard let url = ImportURL.normalized(raw) else { return }
            let recent = times[id] ?? []
            let lastStored = ArcValues.chromiumDate(sqlite3_column_int64(row, 4))
            let newest = recent.first.flatMap(ArcValues.chromiumDate)
            guard let last = [lastStored, newest].compactMap({ $0 }).max() else { return }
            let first = oldest[id].flatMap(ArcValues.chromiumDate) ?? last
            let stored = Int(sqlite3_column_int64(row, 3))
            visits.append(ImportVisit(
                url: url,
                title: string(row, 2).flatMap { ArcValues.text($0) },
                visitCount: max(stored, counts[id] ?? 0, 1),
                firstVisit: min(first, last),
                lastVisit: last,
                recentVisits: recent.compactMap(ArcValues.chromiumDate),
                profile: profile
            ))
        }
        guard ok else { return nil }
        visits.sort { $0.lastVisit > $1.lastVisit }
        return ImportPart(visits, skipped: skipped)
    }

    private static func columns(of table: String, in db: OpaquePointer) -> Set<String> {
        var names: Set<String> = []
        each("PRAGMA table_info(\(table))", in: db) { row in
            if let name = string(row, 1) { names.insert(name) }
        }
        return names
    }

    /// Runs a query and calls `body` per row. False when the query doesn't prepare.
    @discardableResult
    private static func each(_ sql: String, in db: OpaquePointer, _ body: (OpaquePointer) -> Void) -> Bool {
        var statement: OpaquePointer?
        guard sqlite3_prepare_v2(db, sql, -1, &statement, nil) == SQLITE_OK, let statement else {
            sqlite3_finalize(statement)
            return false
        }
        defer { sqlite3_finalize(statement) }
        while sqlite3_step(statement) == SQLITE_ROW { body(statement) }
        return true
    }

    private static func string(_ row: OpaquePointer, _ index: Int32) -> String? {
        guard let text = sqlite3_column_text(row, index) else { return nil }
        return String(cString: text)
    }
}
