#if DEBUG
import Foundation

/// SPINE_STAGE steps for downloads, so a test can drive them without a pointer:
/// - downloads, downloads-close: the Downloads view.
/// - download-click:<css selector>: clicks that element in the focused page, as a tap on a link would.
/// - download-cancel, download-retry, download-remove, download-open, download-reveal: act on the
///   download whose file name is the argument, or the newest one that fits when there's none.
/// - download-clear: Clear list.
/// - download-command:<text>: types that into the command bar's model and runs its first result.
/// - download-dump: writes the list as it stands, running downloads included, to
///   downloads-dump.json beside the saved list.
@MainActor
enum DownloadsDebug {
    /// What the last open, reveal and command steps came to, for the dump.
    private static var notes: [String] = []

    static func run(_ step: String, _ argument: String, in store: BrowserStore) {
        let downloads = store.downloads
        func pick(_ fits: (DownloadItem) -> Bool) -> DownloadItem? {
            downloads.list.items.last { fits($0) && (argument.isEmpty || $0.fileName == argument) }
        }
        switch step {
        case "downloads": store.showDownloads()
        case "downloads-close": store.isDownloadsOpen = false
        case "download-click":
            guard let tabID = store.focusedPane.tabID, let view = store.engine.loadedView(tabID),
                  let selector = String(data: (try? JSONEncoder().encode(argument)) ?? Data(), encoding: .utf8) else { return }
            view.evaluateJavaScript("document.querySelector(\(selector)).click()")
        case "download-cancel": if let item = pick(\.isRunning) { downloads.cancel(item.id) }
        case "download-retry": if let item = pick(downloads.canRetry) { store.retryDownload(item.id) }
        case "download-remove": if let item = pick({ _ in true }) { downloads.remove(item.id) }
        case "download-clear": downloads.clearFinished()
        #if os(macOS)
        case "download-open":
            if let item = pick({ $0.state == .done }) { notes.append("open \(item.fileName): \(downloads.open(item))") }
        case "download-reveal":
            if let item = pick({ $0.state == .done }) {
                downloads.showInFinder(item)
                notes.append("reveal \(item.fileName)")
            }
        #endif
        case "download-command":
            guard let first = CommandModel.sections(for: argument, in: store).first?.results.first else {
                notes.append("command \(argument): nothing")
                return
            }
            notes.append("command \(argument): \(first.id) \(first.title)")
            CommandModel.run(first, in: store)
            store.isCommandBarOpen = false
        case "download-dump": dump(downloads, isOpen: store.isDownloadsOpen)
        default: break
        }
    }

    private struct Dump: Encodable {
        var items: [DownloadItem]
        var missing: [UUID]
        var resumable: [UUID]
        var unseenFailures: Int
        var notice: String?
        var folder: String
        var isOpen: Bool
        /// Finished files the app can read back, by name.
        var readable: [String]
        var notes: [String]
    }

    private static func dump(_ downloads: DownloadStore, isOpen: Bool) {
        downloads.refreshMissing()
        let notice = downloads.notice.map { "\($0.kind) \($0.subject) \($0.word)" }
        let dump = Dump(
            items: downloads.list.items, missing: Array(downloads.missing), resumable: Array(downloads.resumable),
            unseenFailures: downloads.unseenFailures, notice: notice, folder: DownloadsFolder.url.path,
            isOpen: isOpen,
            readable: downloads.list.items.filter { item in
                item.state == .done && (try? Data(contentsOf: downloads.fileURL(for: item), options: .mappedIfSafe)) != nil
            }.map(\.fileName),
            notes: notes
        )
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
        guard let base = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask).first,
              let data = try? encoder.encode(dump) else { return }
        let url = base.appendingPathComponent(DebugFlags.dataFolder, isDirectory: true).appendingPathComponent("downloads-dump.json")
        try? data.write(to: url, options: .atomic)
    }
}
#endif
