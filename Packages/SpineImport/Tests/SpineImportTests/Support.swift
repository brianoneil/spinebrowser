import Foundation
import SQLite3
@testable import SpineImport

enum Fixture {
    static func data(_ name: String) throws -> Data {
        guard let url = Bundle.module.url(forResource: name, withExtension: nil, subdirectory: "Fixtures") else {
            throw CocoaError(.fileNoSuchFile)
        }
        return try Data(contentsOf: url)
    }

    static func text(_ name: String) throws -> String {
        String(decoding: try data(name), as: UTF8.self)
    }
}

/// A Pinned tree with Arc's interleaving removed: at each level, the tabs in order and the
/// folders in order. The Markdown export can only keep this much, so this is what the two
/// readers must agree on.
struct Shape: Equatable, CustomStringConvertible {
    var tabs: [String]
    var folders: [Folder]

    struct Folder: Equatable {
        var name: String
        var shape: Shape
    }

    init(_ items: [ImportItem]) {
        tabs = []
        folders = []
        for item in items {
            switch item {
            case .tab(let tab): tabs.append(tab.url)
            case .split(let split): tabs += split.tabs.map(\.url)
            case .folder(let folder): folders.append(Folder(name: folder.name, shape: Shape(folder.items)))
            }
        }
    }

    var description: String {
        "tabs: \(tabs), folders: [\(folders.map { "\($0.name): {\($0.shape)}" }.joined(separator: ", "))]"
    }
}

/// A scratch folder that deletes itself.
final class TempFolder {
    let url: URL

    init() throws {
        url = FileManager.default.temporaryDirectory.appendingPathComponent("SpineImportTests-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: url, withIntermediateDirectories: true)
    }

    deinit { try? FileManager.default.removeItem(at: url) }

    @discardableResult
    func write(_ path: String, _ text: String) throws -> URL {
        let file = url.appendingPathComponent(path)
        try FileManager.default.createDirectory(at: file.deletingLastPathComponent(), withIntermediateDirectories: true)
        try Data(text.utf8).write(to: file)
        return file
    }

    @discardableResult
    func write(_ path: String, _ data: Data) throws -> URL {
        let file = url.appendingPathComponent(path)
        try FileManager.default.createDirectory(at: file.deletingLastPathComponent(), withIntermediateDirectories: true)
        try data.write(to: file)
        return file
    }
}

/// Chromium time for a date: microseconds since 1601-01-01 UTC.
func chromiumTime(_ date: Date) -> Int64 {
    Int64(((date.timeIntervalSince1970 + 11_644_473_600) * 1_000_000).rounded())
}

/// Builds a small Chromium History database with the real schema's columns that matter.
struct HistoryBuilder {
    struct Page {
        var url: String?
        var title: String?
        var visitCount: Int
        var lastVisit: Int64
        var hidden = false
        var visits: [Int64] = []
    }

    var pages: [Page] = []
    var journalMode = "DELETE"

    func write(to file: URL) throws {
        var db: OpaquePointer?
        guard sqlite3_open(file.path, &db) == SQLITE_OK, let db else { throw CocoaError(.fileWriteUnknown) }
        defer { sqlite3_close(db) }
        func exec(_ sql: String) throws {
            guard sqlite3_exec(db, sql, nil, nil, nil) == SQLITE_OK else {
                throw NSError(domain: "sqlite", code: 1, userInfo: [NSLocalizedDescriptionKey: String(cString: sqlite3_errmsg(db))])
            }
        }
        try exec("PRAGMA journal_mode=\(journalMode)")
        try exec("""
            CREATE TABLE urls(id INTEGER PRIMARY KEY AUTOINCREMENT,url LONGVARCHAR,title LONGVARCHAR,
              visit_count INTEGER DEFAULT 0 NOT NULL,typed_count INTEGER DEFAULT 0 NOT NULL,
              last_visit_time INTEGER NOT NULL,hidden INTEGER DEFAULT 0 NOT NULL);
            CREATE TABLE visits(id INTEGER PRIMARY KEY AUTOINCREMENT,url INTEGER NOT NULL,visit_time INTEGER NOT NULL,
              from_visit INTEGER,transition INTEGER DEFAULT 0 NOT NULL,visit_duration INTEGER DEFAULT 0 NOT NULL);
            """)
        let transient = unsafeBitCast(-1, to: sqlite3_destructor_type.self)
        for (index, page) in pages.enumerated() {
            var statement: OpaquePointer?
            sqlite3_prepare_v2(db, "INSERT INTO urls(id,url,title,visit_count,last_visit_time,hidden) VALUES(?,?,?,?,?,?)", -1, &statement, nil)
            sqlite3_bind_int64(statement, 1, Int64(index + 1))
            if let url = page.url { sqlite3_bind_text(statement, 2, url, -1, transient) } else { sqlite3_bind_null(statement, 2) }
            if let title = page.title { sqlite3_bind_text(statement, 3, title, -1, transient) } else { sqlite3_bind_null(statement, 3) }
            sqlite3_bind_int64(statement, 4, Int64(page.visitCount))
            sqlite3_bind_int64(statement, 5, page.lastVisit)
            sqlite3_bind_int64(statement, 6, page.hidden ? 1 : 0)
            guard sqlite3_step(statement) == SQLITE_DONE else { throw CocoaError(.fileWriteUnknown) }
            sqlite3_finalize(statement)
            for time in page.visits {
                try exec("INSERT INTO visits(url, visit_time) VALUES(\(index + 1), \(time))")
            }
        }
    }
}
