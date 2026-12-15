import Foundation

/// One file fetched from the web: running, or finished one way or another.
struct DownloadItem: Codable, Identifiable, Equatable {
    enum State: String, Codable {
        case running, done, failed, cancelled
    }

    var id = UUID()
    /// The file's name on disk, inside the downloads folder. Until a destination is decided it's
    /// only what the address suggests.
    var fileName: String
    /// The file at `fileName` is this download's own: whole when done, a partial otherwise.
    /// False before a destination is decided and after the file is known to be gone.
    var isPlaced = false
    /// Where the bytes came from. Nil for a file a page made itself (a blob or data address).
    var sourceURL: URL?
    /// The site it came from: the source's host, or the page's when the source has none.
    var site: String?
    var bytesReceived: Int64 = 0
    /// Nil until the server says, and for good when it never does.
    var bytesTotal: Int64?
    var state: State = .running
    var startedAt = Date()
    var finishedAt: Date?
    /// Why it failed, in plain words.
    var failure: String?
    /// The profile whose sign-ins the download used. Nil is Main.
    var profileID: UUID?
    /// False keeps the download out of the saved list: it shows while the app runs and is never
    /// written to disk.
    var keepsRecord = true

    private enum CodingKeys: String, CodingKey {
        case id, fileName, isPlaced, sourceURL, site, bytesReceived, bytesTotal, state, startedAt, finishedAt, failure, profileID
    }

    var isRunning: Bool { state == .running }

    /// 0 to 1 while the total is known.
    var fraction: Double? {
        guard let bytesTotal, bytesTotal > 0 else { return nil }
        return min(1, max(0, Double(bytesReceived) / Double(bytesTotal)))
    }

    /// A page can only be asked again for a file that has a web address.
    var canStartOver: Bool {
        guard let scheme = sourceURL?.scheme?.lowercased() else { return false }
        return scheme == "http" || scheme == "https"
    }

    /// The host without its "www.", as the rest of the app shows sites.
    static func site(of url: URL?) -> String? {
        guard let host = url?.host(), !host.isEmpty else { return nil }
        return host.hasPrefix("www.") ? String(host.dropFirst(4)) : host
    }
}

/// Names for files on their way to disk.
enum DownloadNaming {
    static let fallback = "Download"
    /// Room for " 12345" and the extension inside the file system's 255 bytes.
    private static let longestBase = 180

    /// A name that's safe to write: no folders, no leading dot, never empty.
    static func clean(_ suggested: String) -> String {
        var name = suggested
            .replacingOccurrences(of: "/", with: "-")
            .replacingOccurrences(of: ":", with: "-")
            .replacingOccurrences(of: "\\", with: "-")
        name = String(name.unicodeScalars.filter { !CharacterSet.controlCharacters.contains($0) })
        name = name.trimmingCharacters(in: .whitespacesAndNewlines)
        while name.hasPrefix(".") { name.removeFirst() }
        if name.isEmpty { return fallback }
        let (base, ext) = split(name)
        if base.count > longestBase { name = join(String(base.prefix(longestBase)), ext) }
        return name
    }

    /// "report.pdf" → ("report", "pdf"). A tarball keeps both halves of its extension.
    static func split(_ name: String) -> (base: String, ext: String) {
        let ns = name as NSString
        let ext = ns.pathExtension
        let base = ns.deletingPathExtension
        // ".pdf" alone has no base; the whole thing is the name.
        guard !ext.isEmpty, !base.isEmpty else { return (name, "") }
        let inner = (base as NSString).pathExtension
        if inner.lowercased() == "tar", !(base as NSString).deletingPathExtension.isEmpty {
            return ((base as NSString).deletingPathExtension, "\(inner).\(ext)")
        }
        return (base, ext)
    }

    private static func join(_ base: String, _ ext: String) -> String {
        ext.isEmpty ? base : "\(base).\(ext)"
    }

    /// The suggested name, or the first numbered one nobody has: "report 1.pdf", "report 2.pdf".
    static func uniqueName(for suggested: String, isTaken: (String) -> Bool) -> String {
        let name = clean(suggested)
        guard isTaken(name) else { return name }
        let (base, ext) = split(name)
        var index = 1
        while true {
            let candidate = join("\(base) \(index)", ext)
            if !isTaken(candidate) { return candidate }
            index += 1
        }
    }
}

/// Why a download stopped, said the way you'd say it to someone.
enum DownloadFailure {
    static let quit = "Spine quit before this finished."
    static let generic = "The download stopped before it finished."

    /// Nil means the person stopped it: that's a cancel, not a failure.
    static func reason(domain: String, code: Int) -> String? {
        switch domain {
        case NSURLErrorDomain:
            switch code {
            case NSURLErrorCancelled: return nil
            case NSURLErrorNotConnectedToInternet, NSURLErrorInternationalRoamingOff, NSURLErrorDataNotAllowed:
                return "You’re offline."
            case NSURLErrorNetworkConnectionLost: return "The connection dropped partway."
            case NSURLErrorTimedOut: return "The site took too long to answer."
            case NSURLErrorCannotFindHost, NSURLErrorDNSLookupFailed: return "Spine couldn’t find the site."
            case NSURLErrorCannotConnectToHost: return "The site didn’t answer."
            case NSURLErrorSecureConnectionFailed, NSURLErrorServerCertificateHasBadDate,
                 NSURLErrorServerCertificateUntrusted, NSURLErrorServerCertificateHasUnknownRoot,
                 NSURLErrorServerCertificateNotYetValid, NSURLErrorClientCertificateRejected,
                 NSURLErrorClientCertificateRequired:
                return "The connection wasn’t secure."
            case NSURLErrorUserAuthenticationRequired, NSURLErrorUserCancelledAuthentication:
                return "The site asked for a sign-in."
            case NSURLErrorFileDoesNotExist, NSURLErrorResourceUnavailable: return "The file isn’t there any more."
            case NSURLErrorBadServerResponse, NSURLErrorCannotDecodeRawData, NSURLErrorCannotDecodeContentData,
                 NSURLErrorCannotParseResponse, NSURLErrorZeroByteResource:
                return "The site sent something Spine couldn’t read."
            case NSURLErrorCannotCreateFile, NSURLErrorCannotOpenFile, NSURLErrorCannotWriteToFile,
                 NSURLErrorCannotCloseFile, NSURLErrorCannotRemoveFile, NSURLErrorCannotMoveFile:
                return "Spine couldn’t save the file."
            case NSURLErrorNoPermissionsToReadFile: return "Spine isn’t allowed to save there."
            default: return generic
            }
        case NSCocoaErrorDomain:
            switch code {
            case NSFileWriteOutOfSpaceError: return "There isn’t enough room to save it."
            case NSFileWriteNoPermissionError, NSFileReadNoPermissionError: return "Spine isn’t allowed to save there."
            case NSFileWriteFileExistsError: return "A file with that name is in the way."
            default: return "Spine couldn’t save the file."
            }
        case NSPOSIXErrorDomain:
            switch code {
            case 28: return "There isn’t enough room to save it."
            case 1, 13: return "Spine isn’t allowed to save there."
            default: return generic
            }
        default:
            return generic
        }
    }
}

/// Every download, newest last as they were started. A value type, so the rules can be checked
/// without a web view: what state follows which, what gets saved, how the list reads by day.
struct DownloadList: Equatable {
    private(set) var items: [DownloadItem] = []

    /// How many finished downloads the list keeps. Running ones never count against it.
    static let cap = 500

    init(items: [DownloadItem] = []) {
        self.items = items
    }

    /// The list as it comes back at launch. Nothing survives a quit mid-download, so anything
    /// saved as running reads as failed.
    init(restoring saved: [DownloadItem], now: Date = .now) {
        items = saved.map { item in
            guard item.isRunning else { return item }
            var item = item
            item.state = .failed
            item.failure = DownloadFailure.quit
            item.finishedAt = item.finishedAt ?? now
            return item
        }
        trim()
    }

    /// What goes to disk: everything that keeps a record.
    var saved: [DownloadItem] { items.filter(\.keepsRecord) }

    func item(_ id: UUID) -> DownloadItem? { items.first { $0.id == id } }

    var running: [DownloadItem] { items.filter(\.isRunning) }

    /// True while another running download has claimed this name, whether or not its file exists yet.
    func reserves(_ fileName: String, except id: UUID? = nil) -> Bool {
        items.contains {
            $0.isRunning && $0.isPlaced && $0.id != id && $0.fileName.caseInsensitiveCompare(fileName) == .orderedSame
        }
    }

    // MARK: Transitions

    mutating func begin(_ item: DownloadItem) {
        var item = item
        item.state = .running
        item.finishedAt = nil
        item.failure = nil
        items.append(item)
        trim()
    }

    /// The name on disk, once the destination is decided, and the size if the server gave one.
    /// The name was free, so any older entry that had it has lost its file: it lets go of the name.
    @discardableResult
    mutating func setFile(_ id: UUID, name: String, total: Int64?) -> Bool {
        guard let i = index(of: id, in: .running) else { return false }
        for j in items.indices where j != i && items[j].fileName.caseInsensitiveCompare(name) == .orderedSame {
            items[j].isPlaced = false
        }
        items[i].fileName = name
        items[i].isPlaced = true
        if let total, total > 0 { items[i].bytesTotal = total }
        return true
    }

    /// The entry's file is gone from disk, or was never its own.
    mutating func releaseFile(_ id: UUID) {
        guard let i = items.firstIndex(where: { $0.id == id }) else { return }
        items[i].isPlaced = false
    }

    /// Stopped downloads that still have a partial file on disk. A partial wears the finished
    /// file's name, so it only stays while this run of the app can resume it.
    var partials: [DownloadItem] {
        items.filter { $0.isPlaced && ($0.state == .failed || $0.state == .cancelled) }
    }

    /// True when anything changed. A finished download ignores late progress, and a running one
    /// never counts backwards: a resumed download reports nothing for a moment before it catches up.
    @discardableResult
    mutating func progress(_ id: UUID, received: Int64, total: Int64?) -> Bool {
        guard let i = index(of: id, in: .running) else { return false }
        let total = total.flatMap { $0 > 0 ? $0 : nil } ?? items[i].bytesTotal
        let received = max(items[i].bytesReceived, received)
        guard items[i].bytesReceived != received || items[i].bytesTotal != total else { return false }
        items[i].bytesReceived = received
        items[i].bytesTotal = total
        return true
    }

    @discardableResult
    mutating func finish(_ id: UUID, size: Int64? = nil, now: Date = .now) -> Bool {
        guard let i = index(of: id, in: .running) else { return false }
        items[i].state = .done
        items[i].finishedAt = now
        let size = size ?? items[i].bytesTotal ?? items[i].bytesReceived
        items[i].bytesReceived = size
        items[i].bytesTotal = size
        trim()
        return true
    }

    @discardableResult
    mutating func fail(_ id: UUID, reason: String, now: Date = .now) -> Bool {
        guard let i = index(of: id, in: .running) else { return false }
        items[i].state = .failed
        items[i].failure = reason
        items[i].finishedAt = now
        trim()
        return true
    }

    @discardableResult
    mutating func cancel(_ id: UUID, now: Date = .now) -> Bool {
        guard let i = index(of: id, in: .running) else { return false }
        items[i].state = .cancelled
        items[i].finishedAt = now
        trim()
        return true
    }

    /// A stopped download runs again under the same entry, at the top of the list. Resuming keeps
    /// the bytes it has; starting over counts from nothing.
    @discardableResult
    mutating func retry(_ id: UUID, resuming: Bool, now: Date = .now) -> Bool {
        guard let i = items.firstIndex(where: { $0.id == id }), !items[i].isRunning else { return false }
        var item = items.remove(at: i)
        item.state = .running
        item.failure = nil
        item.finishedAt = nil
        item.startedAt = now
        if !resuming {
            // A fresh download picks its own destination; the old file is no longer this entry's.
            item.isPlaced = false
            item.bytesReceived = 0
            item.bytesTotal = nil
        }
        items.append(item)
        return true
    }

    /// Takes one entry off the list. A running download has to be cancelled first.
    @discardableResult
    mutating func remove(_ id: UUID) -> Bool {
        guard let i = items.firstIndex(where: { $0.id == id }), !items[i].isRunning else { return false }
        items.remove(at: i)
        return true
    }

    /// Empties the list of everything that has stopped. Returns what went.
    @discardableResult
    mutating func clearFinished() -> [DownloadItem] {
        let gone = items.filter { !$0.isRunning }
        items.removeAll { !$0.isRunning }
        return gone
    }

    /// Drops every entry that keeps no record. Returns what went, running ones included.
    @discardableResult
    mutating func removeUnrecorded() -> [DownloadItem] {
        let gone = items.filter { !$0.keepsRecord }
        items.removeAll { !$0.keepsRecord }
        return gone
    }

    private func index(of id: UUID, in state: DownloadItem.State) -> Int? {
        items.firstIndex { $0.id == id && $0.state == state }
    }

    /// The oldest finished entries go once the list is over its cap.
    private mutating func trim() {
        var extra = items.filter { !$0.isRunning }.count - Self.cap
        guard extra > 0 else { return }
        items.removeAll { item in
            guard extra > 0, !item.isRunning else { return false }
            extra -= 1
            return true
        }
    }

    // MARK: Reading

    /// Newest first, grouped by the day each started. Running downloads lead their day like any other.
    func groups(calendar: Calendar = .current, where matches: (DownloadItem) -> Bool = { _ in true })
        -> [(day: Date, items: [DownloadItem])] {
        let byDay = Dictionary(grouping: items.filter(matches)) { calendar.startOfDay(for: $0.startedAt) }
        return byDay.keys.sorted(by: >).map { day in
            (day, byDay[day, default: []].sorted { $0.startedAt > $1.startedAt })
        }
    }
}
