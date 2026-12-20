import Foundation
import Observation
import WebKit
import os
#if os(macOS)
import AppKit
#endif

/// Where downloaded files go. The Mac uses the Downloads folder. iPhone and iPad keep them in the
/// app's Documents/Downloads, which the Files app shows under Spine.
enum DownloadsFolder {
    static var url: URL {
        #if os(macOS)
        if let path = ProcessInfo.processInfo.environment["SPINE_DOWNLOAD_DIR"] {
            return URL(fileURLWithPath: path, isDirectory: true)
        }
        return FileManager.default.urls(for: .downloadsDirectory, in: .userDomainMask).first
            ?? FileManager.default.temporaryDirectory
        #else
        let documents = FileManager.default.urls(for: .documentDirectory, in: .userDomainMask).first
            ?? FileManager.default.temporaryDirectory
        return documents.appendingPathComponent("Downloads", isDirectory: true)
        #endif
    }

    /// The folder, made if it isn't there yet.
    static func ready() -> URL {
        let folder = url
        try? FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        return folder
    }

    static func file(_ item: DownloadItem) -> URL {
        url.appendingPathComponent(item.fileName)
    }
}

/// The list lives in its own file beside the app state, like history.
enum DownloadsPersistence {
    private static var fileURL: URL? {
        guard let base = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask).first else {
            return nil
        }
        return base.appendingPathComponent(DebugFlags.dataFolder, isDirectory: true).appendingPathComponent("downloads.json")
    }

    static func load() -> [DownloadItem] {
        guard let url = fileURL, let data = try? Data(contentsOf: url),
              let items = decodeKeepingCopy(LossyArray<DownloadItem>.self, from: data, at: url) else { return [] }
        return items.elements
    }

    static func save(_ items: [DownloadItem]) {
        guard let url = fileURL, let data = try? JSONEncoder().encode(items) else { return }
        try? FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
        try? data.write(to: url, options: .atomic)
    }
}

/// What the Spine has to say about downloads, when there's something to say.
struct DownloadsNotice: Equatable {
    enum Kind { case running, failed, finished }
    var kind: Kind
    /// How many are running, or how many failed.
    var count: Int
    /// All running downloads together, 0 to 1. Nil while any of them has no known size.
    var fraction: Double?
    /// The file the notice is about: the newest one when there are several.
    var name: String
    /// Failures nobody has looked at yet, shown beside a running download too.
    var failures: Int
}

/// Every download in the app, across windows: the list, the live transfers behind it, and the
/// saved file. Web views hand their downloads here; the Downloads view and the Spine read it.
@MainActor
@Observable
final class DownloadStore: NSObject {
    private(set) var list: DownloadList
    /// Finished downloads whose file has since been moved or deleted.
    private(set) var missing: Set<UUID> = []
    /// Failures nobody has looked at yet. The Spine's indicator holds on these until the list opens.
    private(set) var unseenFailures = 0
    /// The download that just finished, for a few seconds.
    private(set) var justFinished: UUID?
    /// True for a few seconds after Clear list, while the list says what it did.
    private(set) var justCleared = false

    /// Stopped downloads that can pick up where they left off.
    private(set) var resumable: Set<UUID> = []

    @ObservationIgnored private var live: [UUID: WKDownload] = [:]
    /// What WebKit handed back when a download stopped, to resume it. It lasts as long as this
    /// run of the app.
    @ObservationIgnored private var resumeData: [UUID: Data] = [:]
    /// The request each download started with, so starting over sends the same one.
    @ObservationIgnored private var requests: [UUID: URLRequest] = [:]
    /// A retry has no page to run in, so it gets a web view of its own until it ends.
    @ObservationIgnored private var hosts: [UUID: WKWebView] = [:]
    @ObservationIgnored private var ticker: Task<Void, Never>?
    @ObservationIgnored private var flashTask: Task<Void, Never>?
    @ObservationIgnored private var clearedTask: Task<Void, Never>?

    #if DEBUG
    private static let log = Logger(subsystem: "Spinebrowser", category: "Downloads")
    #endif

    /// Whether the list is read from and written to disk. A private window's store keeps its list
    /// in memory: what it downloaded is a file the person asked for, and nothing else of it is kept.
    private let persists: Bool

    init(persists: Bool = true) {
        self.persists = persists
        let saved = persists ? DownloadsPersistence.load() : []
        // A download cut off by a quit is news the next time the app opens.
        unseenFailures = saved.filter(\.isRunning).count
        list = DownloadList(restoring: saved)
        super.init()
        // Nothing resumes across launches, so what stopped part-way gives its partial file up.
        let leftovers = list.partials
        leftovers.forEach(removeFile)
        if unseenFailures > 0 || !leftovers.isEmpty { save() }
        refreshMissing()
    }

    // MARK: Taking a download

    /// A web view's navigation became a download. `keepsRecord: false` runs it without writing it
    /// to the saved list: it shows while the app runs and goes with `removeUnrecorded()`.
    func track(_ download: WKDownload, from webView: WKWebView?, keepsRecord: Bool = true) {
        let request = download.originalRequest
        let address = request?.url
        let isWeb = ["http", "https"].contains(address?.scheme?.lowercased() ?? "")
        let source = isWeb ? address : nil
        // Only a guess until the destination is decided. A bare host has no name to offer.
        let guess = source?.lastPathComponent ?? ""
        var item = DownloadItem(
            fileName: DownloadNaming.clean(guess == "/" ? "" : guess),
            sourceURL: source,
            site: DownloadItem.site(of: source) ?? DownloadItem.site(of: webView?.url)
        )
        item.profileID = webView?.configuration.websiteDataStore.identifier
        item.keepsRecord = keepsRecord
        list.begin(item)
        if isWeb { requests[item.id] = request }
        adopt(download, as: item.id)
        save()
    }

    private func adopt(_ download: WKDownload, as id: UUID) {
        // Stopped while WebKit was still setting the download up.
        guard list.item(id)?.isRunning == true else {
            download.cancel { _ in }
            hosts[id] = nil
            return
        }
        download.delegate = self
        live[id] = download
        startTicking()
    }

    private func id(of download: WKDownload) -> UUID? {
        live.first { $0.value === download }?.key
    }

    private func release(_ id: UUID) {
        live[id] = nil
        hosts[id] = nil
    }

    // MARK: Progress

    /// WKDownload reports through Progress, which changes far more often than a list needs to
    /// redraw. While anything runs, the list reads it four times a second.
    private func startTicking() {
        guard ticker == nil else { return }
        ticker = Task { [weak self] in
            while !Task.isCancelled {
                guard let self, !self.live.isEmpty else { break }
                self.readProgress()
                try? await Task.sleep(for: .milliseconds(250))
            }
            self?.ticker = nil
        }
    }

    private func readProgress() {
        for (id, download) in live {
            let progress = download.progress
            list.progress(id, received: progress.completedUnitCount, total: progress.totalUnitCount)
        }
    }

    // MARK: Actions

    func cancel(_ id: UUID) {
        guard let item = list.item(id), list.cancel(id) else { return }
        let download = live[id]
        release(id)
        setResumeData(nil, for: id)
        // The partial file goes with it, once WebKit has let go of it.
        let partial = item.isPlaced ? DownloadsFolder.file(item) : nil
        list.releaseFile(id)
        if let download {
            download.cancel { _ in
                if let partial { try? FileManager.default.removeItem(at: partial) }
            }
        } else if let partial {
            try? FileManager.default.removeItem(at: partial)
        }
        save()
    }

    func canRetry(_ item: DownloadItem) -> Bool {
        !item.isRunning && (resumable.contains(item.id) || item.canStartOver)
    }

    /// Runs a stopped download again: from where it stopped when WebKit kept resume data,
    /// from the start otherwise. `engine` supplies the web view it runs in; `profiles` are the
    /// profiles that still exist, so a download from a removed one falls back to Main.
    func retry(_ id: UUID, engine: WebEngine, profiles: Set<UUID>) {
        guard let item = list.item(id), canRetry(item) else { return }
        let host = engine.downloadHost(profileID: item.profileID.flatMap { profiles.contains($0) ? $0 : nil })
        if let data = resumeData[id] {
            setResumeData(nil, for: id)
            guard list.retry(id, resuming: true) else { return }
            hosts[id] = host
            host.resumeDownload(fromResumeData: data) { [weak self] download in self?.adopt(download, as: id) }
        } else {
            guard let url = item.sourceURL else { return }
            dropPartial(id)
            guard list.retry(id, resuming: false) else { return }
            hosts[id] = host
            host.startDownload(using: requests[id] ?? URLRequest(url: url)) { [weak self] download in
                self?.adopt(download, as: id)
            }
        }
        missing.remove(id)
        save()
    }

    /// Takes one entry off the list. A finished file stays where it is; a running download stops first.
    func remove(_ id: UUID) {
        if list.item(id)?.isRunning == true { cancel(id) }
        dropPartial(id)
        guard list.remove(id) else { return }
        forget(id)
        save()
    }

    /// Empties the list of everything that has stopped. Finished files stay where they are.
    func clearFinished() {
        list.partials.forEach { dropPartial($0.id) }
        list.clearFinished().forEach { forget($0.id) }
        unseenFailures = 0
        justFinished = nil
        save()
        justCleared = true
        clearedTask?.cancel()
        clearedTask = Task { [weak self] in
            try? await Task.sleep(for: .seconds(4))
            guard !Task.isCancelled else { return }
            self?.justCleared = false
        }
    }

    /// Stops and drops every download that keeps no record. Their files stay.
    func removeUnrecorded() {
        for item in list.items where !item.keepsRecord && item.isRunning { cancel(item.id) }
        list.removeUnrecorded().forEach { forget($0.id) }
    }

    /// The list is on screen: failures have been seen.
    func markSeen() {
        unseenFailures = 0
    }

    private func forget(_ id: UUID) {
        setResumeData(nil, for: id)
        requests[id] = nil
        missing.remove(id)
        if justFinished == id { justFinished = nil }
    }

    private func setResumeData(_ data: Data?, for id: UUID) {
        resumeData[id] = data
        if data == nil { resumable.remove(id) } else { resumable.insert(id) }
    }

    // MARK: Files

    func fileURL(for item: DownloadItem) -> URL { DownloadsFolder.file(item) }

    /// True when a finished download's file is where it was saved.
    func hasFile(_ item: DownloadItem) -> Bool {
        item.state == .done && !missing.contains(item.id)
    }

    /// Looks for each finished file again. Files get moved and deleted behind the app's back.
    func refreshMissing() {
        let gone = list.items.filter { item in
            item.state == .done
                && !(item.isPlaced && FileManager.default.fileExists(atPath: DownloadsFolder.file(item).path))
        }
        let ids = Set(gone.map(\.id))
        if ids != missing { missing = ids }
    }

    /// Deletes a stopped download's partial file. Only ever a file this entry wrote and never finished.
    private func dropPartial(_ id: UUID) {
        guard let item = list.item(id), item.isPlaced, item.state == .failed || item.state == .cancelled else { return }
        removeFile(item)
    }

    private func removeFile(_ item: DownloadItem) {
        try? FileManager.default.removeItem(at: DownloadsFolder.file(item))
        list.releaseFile(item.id)
    }

    private func save() {
        guard persists else { return }
        DownloadsPersistence.save(list.saved)
    }

    #if os(macOS)
    /// Opens a finished file with the app the Mac uses for it. False when the file is gone.
    @discardableResult
    func open(_ item: DownloadItem) -> Bool {
        refreshMissing()
        guard hasFile(item) else { return false }
        return NSWorkspace.shared.open(fileURL(for: item))
    }

    func showInFinder(_ item: DownloadItem) {
        refreshMissing()
        guard hasFile(item) else { return }
        NSWorkspace.shared.activateFileViewerSelecting([fileURL(for: item)])
    }
    #endif

    // MARK: The Spine's indicator

    var notice: DownloadsNotice? {
        let running = list.running
        if let newest = running.last {
            let sized = running.allSatisfy { $0.bytesTotal != nil }
            let total = running.reduce(Int64(0)) { $0 + ($1.bytesTotal ?? 0) }
            let received = running.reduce(Int64(0)) { $0 + $1.bytesReceived }
            return DownloadsNotice(
                kind: .running, count: running.count,
                fraction: sized && total > 0 ? min(1, Double(received) / Double(total)) : nil,
                name: newest.fileName, failures: unseenFailures
            )
        }
        if unseenFailures > 0 {
            let name = list.items.last { $0.state == .failed }?.fileName ?? ""
            return DownloadsNotice(kind: .failed, count: unseenFailures, fraction: nil, name: name, failures: unseenFailures)
        }
        if let id = justFinished, let item = list.item(id) {
            return DownloadsNotice(kind: .finished, count: 1, fraction: 1, name: item.fileName, failures: 0)
        }
        return nil
    }

    /// "Downloaded" shows for a few seconds, then the Spine goes quiet again.
    private func flash(_ id: UUID) {
        justFinished = id
        flashTask?.cancel()
        flashTask = Task { [weak self] in
            try? await Task.sleep(for: .seconds(4))
            guard !Task.isCancelled, let self, self.justFinished == id else { return }
            self.justFinished = nil
        }
    }
}

extension DownloadStore: WKDownloadDelegate {
    /// The suggested name in the downloads folder, numbered when a file or another download has it.
    func download(
        _ download: WKDownload,
        decideDestinationUsing response: URLResponse,
        suggestedFilename: String
    ) async -> URL? {
        guard let id = id(of: download) else { return nil }
        let folder = DownloadsFolder.ready()
        let name = DownloadNaming.uniqueName(for: suggestedFilename) { name in
            FileManager.default.fileExists(atPath: folder.appendingPathComponent(name).path)
                || list.reserves(name, except: id)
        }
        list.setFile(id, name: name, total: response.expectedContentLength)
        refreshMissing()
        save()
        return folder.appendingPathComponent(name)
    }

    func downloadDidFinish(_ download: WKDownload) {
        guard let id = id(of: download), let item = list.item(id) else { return }
        release(id)
        let attributes = try? FileManager.default.attributesOfItem(atPath: DownloadsFolder.file(item).path)
        let size = (attributes?[.size] as? NSNumber)?.int64Value
        if list.finish(id, size: size) { flash(id) }
        refreshMissing()
        save()
    }

    func download(_ download: WKDownload, didFailWithError error: Error, resumeData: Data?) {
        guard let id = id(of: download) else { return }
        readProgress()
        release(id)
        let error = error as NSError
        #if DEBUG
        Self.log.debug("download failed: \(error.domain, privacy: .public) \(error.code) resume: \(resumeData?.count ?? 0)")
        #endif
        guard let reason = DownloadFailure.reason(domain: error.domain, code: error.code) else {
            // WebKit reports a cancel as a failure of its own.
            if list.cancel(id) { dropPartial(id) }
            save()
            return
        }
        guard list.fail(id, reason: reason) else { return }
        if let resumeData {
            setResumeData(resumeData, for: id)
        } else {
            dropPartial(id)
        }
        unseenFailures += 1
        save()
    }
}
