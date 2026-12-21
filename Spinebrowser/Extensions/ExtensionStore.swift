import CryptoKit
import Foundation
import Observation
import WebKit
import os

/// An extension the browser keeps: its archive on disk and whether it runs.
struct InstalledExtension: Identifiable, Codable, Equatable {
    let id: String
    var name: String
    var version: String
    /// What it may touch, in a sentence.
    var access: String
    var isEnabled = true
}

/// An extension fetched and read, waiting for a yes.
struct ExtensionCandidate: Identifiable {
    let id: String
    let name: String
    let version: String
    let access: String
    fileprivate let archive: URL
}

/// One extension's button, as the address pill's menu shows it.
struct ExtensionButton: Identifiable {
    let id: String
    let label: String
    let badge: String
    let icon: PlatformImage?
    let isEnabled: Bool
}

/// Chrome extensions, run by WebKit's own web-extension engine.
///
/// A Chrome extension and a Safari web extension are the same thing on disk: a manifest, scripts
/// and pages. The store fetches the CRX from the Chrome Web Store, takes off its signature header,
/// and hands the ZIP inside to a `WKWebExtensionController` every web view shares. WebKit runs the
/// background worker, injects content scripts and answers `chrome.*`. This class tells it about
/// the browser's windows and tabs and shows what it asks to be shown.
@MainActor
@Observable
final class ExtensionStore: NSObject {
    enum Failure: Error { case unavailable }

    /// An extension a store page asked to add, and the tab showing that page.
    struct Wanted: Equatable {
        let id: String
        let tabID: UUID
    }

    private(set) var installed: [InstalledExtension] = []
    /// Set when the store's own button is pressed. The tab's puzzle piece picks it up and asks.
    private(set) var wanted: Wanted?
    /// Counts up when an extension changes its button, so the menu reads it again.
    private(set) var buttonGeneration = 0

    @ObservationIgnored let controller: WKWebExtensionController
    @ObservationIgnored private(set) weak var library: Library?
    @ObservationIgnored private var contexts: [String: WKWebExtensionContext] = [:]
    @ObservationIgnored private var tabs: [UUID: ExtensionTab] = [:]
    @ObservationIgnored private var windows: [UUID: ExtensionWindow] = [:]
    @ObservationIgnored private var activeTabs: [UUID: UUID] = [:]
    /// The button last pressed, in its window, so the popup opens from it.
    @ObservationIgnored private var popupAnchor: CGRect?
    /// Listens for the errors WebKit records for each extension: a script that threw, an API that failed.
    @ObservationIgnored private var errorObservers: [String: NSObjectProtocol] = [:]
    @ObservationIgnored private let log = Logger(subsystem: "Spinebrowser", category: "Extensions")
    /// When workers were last checked, and when each extension was last reloaded for a lost one.
    @ObservationIgnored private var lastWorkerCheck = ContinuousClock.now - .seconds(60)
    @ObservationIgnored private var lastRevival: [String: ContinuousClock.Instant] = [:]
    @ObservationIgnored private var reviving: Set<String> = []
    /// Each running worker's heartbeat port, and the pings waiting on an answer from it.
    @ObservationIgnored private var heartbeats: [String: WKWebExtension.MessagePort] = [:]
    @ObservationIgnored private var pings: [String: [UUID: CheckedContinuation<Bool, Never>]] = [:]

    /// One controller identity for good, so extension storage survives a relaunch. A test profile
    /// (SPINE_PROFILE) gets an identity of its own, so a test copy never touches the extensions
    /// or the sign-ins of the app that is really in use.
    private static let controllerID: UUID = {
        let shared = UUID(uuidString: "5B1E0E00-C4A0-4E87-9E57-5B1E0E7E4510")!
        guard let profile = DebugFlags.profile else { return shared }
        var bytes = withUnsafeBytes(of: shared.uuid) { Array($0) }
        for (i, byte) in Array(profile.utf8).enumerated() { bytes[i % 16] ^= byte &+ UInt8(truncatingIfNeeded: i) }
        return UUID(uuid: (bytes[0], bytes[1], bytes[2], bytes[3], bytes[4], bytes[5], bytes[6], bytes[7],
                           bytes[8], bytes[9], bytes[10], bytes[11], bytes[12], bytes[13], bytes[14], bytes[15]))
    }()

    private static let folder: URL = {
        let base = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
        let folder = base.appendingPathComponent(DebugFlags.profile.map { "Extensions-\($0)" } ?? "Extensions", isDirectory: true)
        try? FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        return folder
    }()
    private static let index = folder.appendingPathComponent("installed.json")

    private static func archive(_ id: String) -> URL { folder.appendingPathComponent("\(id).zip") }
    /// The copy that runs: the archive unpacked, with Spine's compatibility script added.
    private static func prepared(_ id: String) -> URL { folder.appendingPathComponent("\(id).spine", isDirectory: true) }

    init(library: Library) {
        self.library = library
        // A private window runs no extensions: its controller is empty and keeps nothing.
        controller = WKWebExtensionController(
            configuration: library.isPrivate ? .nonPersistent() : .init(identifier: Self.controllerID)
        )
        super.init()
        controller.delegate = self
        guard !library.isPrivate else { return }
        if let data = try? Data(contentsOf: Self.index),
           let saved = try? JSONDecoder().decode([InstalledExtension].self, from: data) {
            installed = saved
        }
        Task {
            for entry in installed { await load(entry) }
            // Tracking prevention's first sweep comes a few seconds after launch.
            try? await Task.sleep(for: .seconds(15))
            checkWorkers()
            #if DEBUG
            await installFromEnvironment()
            #endif
        }
    }

    // MARK: Installing

    /// Fetches an extension from the Chrome Web Store and reads it, without installing it.
    func fetch(_ id: String) async throws -> ExtensionCandidate {
        let (data, response) = try await URLSession.shared.data(from: ChromeWebStore.packageURL(for: id))
        guard (response as? HTTPURLResponse)?.statusCode == 200 else { throw Failure.unavailable }
        return try await stage(data, id: id)
    }

    private func stage(_ package: Data, id: String) async throws -> ExtensionCandidate {
        let archive = FileManager.default.temporaryDirectory.appendingPathComponent("\(id)-\(UUID().uuidString).zip")
        try ChromePackage.zip(from: package).write(to: archive)
        let found = try await WKWebExtension(resourceBaseURL: archive)
        return ExtensionCandidate(
            id: id,
            name: found.displayName ?? id,
            version: found.displayVersion ?? found.version ?? "",
            access: Self.access(of: found),
            archive: archive
        )
    }

    func install(_ candidate: ExtensionCandidate) async {
        unload(candidate.id)
        let home = Self.archive(candidate.id)
        try? FileManager.default.removeItem(at: home)
        try? FileManager.default.removeItem(at: Self.prepared(candidate.id))
        do {
            try FileManager.default.moveItem(at: candidate.archive, to: home)
        } catch {
            log.error("Couldn't keep \(candidate.id): \(error.localizedDescription)")
            return
        }
        let entry = InstalledExtension(id: candidate.id, name: candidate.name, version: candidate.version, access: candidate.access)
        installed.removeAll { $0.id == entry.id }
        installed.append(entry)
        save()
        await load(entry)
    }

    func want(_ id: String, in tabID: UUID) {
        guard !isInstalled(id), library?.isPrivate != true else { return }
        wanted = Wanted(id: id, tabID: tabID)
    }

    func clearWanted() { wanted = nil }

    func isInstalled(_ id: String) -> Bool { installed.contains { $0.id == id } }

    func setEnabled(_ enabled: Bool, for id: String) {
        guard let i = installed.firstIndex(where: { $0.id == id }), installed[i].isEnabled != enabled else { return }
        installed[i].isEnabled = enabled
        save()
        if enabled {
            let entry = installed[i]
            Task { await load(entry) }
        } else {
            unload(id)
        }
    }

    func remove(_ id: String) {
        unload(id)
        installed.removeAll { $0.id == id }
        try? FileManager.default.removeItem(at: Self.archive(id))
        try? FileManager.default.removeItem(at: Self.prepared(id))
        save()
    }

    private func save() {
        guard let data = try? JSONEncoder().encode(installed) else { return }
        try? data.write(to: Self.index, options: .atomic)
    }

    /// What the extension may read and change, from the sites its manifest names.
    private static func access(of found: WKWebExtension) -> String {
        let patterns = found.allRequestedMatchPatterns
        if patterns.isEmpty { return "Asks for no access to pages." }
        if patterns.contains(where: { $0.matchesAllHosts || $0.matchesAllURLs }) {
            return "Can read and change pages on every site."
        }
        let hosts = Set(patterns.compactMap(\.host)).sorted()
        if hosts.count == 1 { return "Can read and change pages on \(hosts[0])." }
        return "Can read and change pages on \(hosts.count) sites."
    }

    // MARK: Running

    private func load(_ entry: InstalledExtension) async {
        guard entry.isEnabled, contexts[entry.id] == nil else { return }
        do {
            let found = try await WKWebExtension(resourceBaseURL: await runnable(entry.id))
            guard contexts[entry.id] == nil, installed.contains(where: { $0.id == entry.id && $0.isEnabled }) else { return }
            let context = WKWebExtensionContext(for: found)
            // The Chrome id names the extension's storage, so it survives updates and relaunches.
            context.uniqueIdentifier = entry.id
            // And its address stays the same, so what its pages and worker keep in website storage
            // survives too. WebKit picks a new one each launch unless told.
            context.baseURL = Self.baseURL(for: entry.id)
            #if DEBUG
            context.isInspectable = true
            #endif
            // Saying yes at install grants what the manifest asked for.
            for permission in found.requestedPermissions {
                context.setPermissionStatus(.grantedExplicitly, for: permission)
            }
            for pattern in found.allRequestedMatchPatterns {
                context.setPermissionStatus(.grantedExplicitly, for: pattern)
            }
            try controller.load(context)
            contexts[entry.id] = context
            errorObservers[entry.id] = NotificationCenter.default.addObserver(
                forName: WKWebExtensionContext.errorsDidUpdateNotification, object: context, queue: .main
            ) { [weak self, weak context] _ in
                MainActor.assumeIsolated {
                    guard let self, let context else { return }
                    for problem in context.errors {
                        self.log.notice("\(entry.name, privacy: .public) reported: \(problem.localizedDescription, privacy: .public)")
                    }
                }
            }
            for problem in found.errors + context.errors {
                log.notice("\(entry.name, privacy: .public): \(problem.localizedDescription, privacy: .public)")
            }
            if found.hasBackgroundContent {
                context.loadBackgroundContent { [log] error in
                    if let error { log.error("\(entry.name, privacy: .public) background: \(error.localizedDescription, privacy: .public)") }
                }
            }
            log.notice("Loaded \(entry.name, privacy: .public) \(entry.version, privacy: .public) at \(context.baseURL.absoluteString, privacy: .public)")
            buttonGeneration += 1
        } catch {
            log.error("Couldn't load \(entry.name, privacy: .public): \(error.localizedDescription, privacy: .public)")
        }
    }

    /// What to load: the prepared copy, made now if it isn't there or is out of date. If it can't
    /// be made the extension runs as downloaded, and WebKit does what it can with it.
    private func runnable(_ id: String) async -> URL {
        let archive = Self.archive(id), folder = Self.prepared(id)
        if ExtensionCompat.isCurrent(folder) { return folder }
        do {
            try await Task.detached(priority: .userInitiated) {
                try ExtensionCompat.prepare(archive: archive, into: folder)
            }.value
            return folder
        } catch {
            log.error("Couldn't prepare \(id, privacy: .public): \(String(describing: error), privacy: .public)")
            return archive
        }
    }

    private func unload(_ id: String) {
        guard let context = contexts.removeValue(forKey: id) else { return }
        errorObservers.removeValue(forKey: id).map(NotificationCenter.default.removeObserver)
        heartbeats.removeValue(forKey: id)?.disconnect()
        try? controller.unload(context)
        buttonGeneration += 1
    }

    /// The configuration an extension's own page needs: its options page, or a page it opens in a tab.
    func configuration(for url: URL?) -> WKWebViewConfiguration? {
        guard let url, !WebEngine.isPage(url) else { return nil }
        return controller.extensionContext(for: url)?.webViewConfiguration
    }

    // MARK: Buttons

    /// The buttons of the extensions that are running, as they stand for this tab.
    func buttons(for tabID: UUID?) -> [ExtensionButton] {
        _ = buttonGeneration
        let tab = tabID.map(tab(for:))
        return installed.compactMap { entry in
            guard let context = contexts[entry.id], let action = context.action(for: tab) else { return nil }
            return ExtensionButton(
                id: entry.id,
                label: action.label.isEmpty ? entry.name : action.label,
                badge: action.badgeText,
                icon: action.icon(for: CGSize(width: 20, height: 20)),
                isEnabled: action.isEnabled
            )
        }
    }

    /// Pressing an extension's button: its popup opens, or it hears a click.
    func press(_ id: String, in tabID: UUID?, from frame: CGRect? = nil) {
        guard let context = contexts[id] else { return }
        popupAnchor = frame
        context.performAction(for: tabID.map(tab(for:)))
    }

    // MARK: What the browser tells extensions

    func tab(for id: UUID) -> ExtensionTab {
        if let known = tabs[id] { return known }
        let made = ExtensionTab(id: id, store: self)
        tabs[id] = made
        return made
    }

    func window(for id: UUID) -> ExtensionWindow {
        if let known = windows[id] { return known }
        let made = ExtensionWindow(id: id, store: self)
        windows[id] = made
        return made
    }

    func tabOpened(_ id: UUID) {
        guard !contexts.isEmpty else { return }
        controller.didOpenTab(tab(for: id))
    }

    func tabClosed(_ id: UUID) {
        guard let closed = tabs.removeValue(forKey: id) else { return }
        controller.didCloseTab(closed, windowIsClosing: false)
    }

    /// The tab a window has in front changed.
    func window(_ windowID: UUID, focuses tabID: UUID?) {
        guard activeTabs[windowID] != tabID else { return }
        let previous = activeTabs[windowID]
        activeTabs[windowID] = tabID
        guard !contexts.isEmpty, let tabID else { return }
        controller.didActivateTab(tab(for: tabID), previousActiveTab: previous.flatMap { tabs[$0] })
        buttonGeneration += 1
    }

    /// A window opened. WebKit learns of the windows that exist when an extension loads and only
    /// hears of the rest here. A window it never heard of has no tabs, and a page in it can't be
    /// matched to a tab, so its content scripts get "Tab not found" for every message they send.
    func windowOpened(_ id: UUID) {
        pruneClosedWindows()
        guard !contexts.isEmpty else { return }
        controller.didOpenWindow(window(for: id))
    }

    /// Tells WebKit about windows that have gone, so it doesn't keep answering for them.
    private func pruneClosedWindows() {
        let gone = windows.filter { library?.window(id: $0.key) == nil }
        for (id, closed) in gone {
            windows[id] = nil
            activeTabs[id] = nil
            if !contexts.isEmpty { controller.didCloseWindow(closed) }
        }
    }

    func windowFocused(_ id: UUID) {
        guard !contexts.isEmpty else { return }
        controller.didFocusWindow(window(for: id))
    }

    func tabChanged(_ id: UUID, _ properties: WKWebExtension.TabChangedProperties) {
        guard !contexts.isEmpty, !properties.isEmpty else { return }
        // A tab restored at launch can miss being opened in WebKit: its window was announced
        // before the tab was back in it, and a restored tab isn't a new one. WebKit then can't
        // match its page to a tab, and every message the page's content scripts send fails with
        // "Tab not found". So a tab that starts loading is opened too; WebKit ignores the repeat
        // for one it already has.
        if properties.contains(.loading), library?.tab(id: id) != nil {
            controller.didOpenTab(tab(for: id))
        }
        guard let known = tabs[id] else { return }
        controller.didChangeTabProperties(properties, for: known)
        // A page loading is when content scripts want their worker.
        if properties.contains(.loading) { checkWorkers() }
    }

    // MARK: Keeping workers running

    /// WebKit's tracking prevention clears the website data of sites a person hasn't used lately,
    /// and an extension's service worker counts as one of those sites. Its registration goes, the
    /// worker stops, and WebKit, which still thinks it's running, delivers nothing to it until the
    /// extension loads again: no message from a page, no event. Proton Pass's popup notices and
    /// reloads itself; its pages never do. The sweep comes a few seconds after launch and about
    /// hourly after.
    ///
    /// So while pages load, Spine pings each worker on the port it opened as it started (see
    /// ExtensionCompat). One that doesn't answer is asked to load. A worker WebKit put away on its
    /// own (it does when it's had nothing to do for a while) starts again and opens a new port.
    /// One that's gone while WebKit thinks it's running stays silent, and its extension is
    /// reloaded. The registration in website data can't tell the two apart: after a sweep it's
    /// missing even while the worker runs.
    private func checkWorkers() {
        let now = ContinuousClock.now
        guard now - lastWorkerCheck > .seconds(10) else { return }
        lastWorkerCheck = now
        Task { await reviveWorkers() }
    }

    private func reviveWorkers() async {
        let workers = contexts.filter { !reviving.contains($0.key) && Self.runsServiceWorker($0.value.webExtension) }
        for (id, context) in workers {
            if await answers(id) { continue }
            try? await context.loadBackgroundContent()
            if await answersSoon(id) { continue }
            #if DEBUG
            log.notice("Worker \(id, privacy: .public) doesn't answer; port \(self.heartbeats[id] == nil ? "none" : "open", privacy: .public)")
            #endif
            if contexts[id] === context { revive(id) }
        }
    }

    /// Whether the worker answers a ping within two seconds.
    private func answers(_ id: String) async -> Bool {
        guard let port = heartbeats[id], !port.isDisconnected else { return false }
        let token = UUID()
        return await withCheckedContinuation { continuation in
            pings[id, default: [:]][token] = continuation
            port.sendMessage("ping") { [weak self] error in
                guard error != nil else { return }
                MainActor.assumeIsolated { self?.settle(id, token, false) }
            }
            Task {
                try? await Task.sleep(for: .seconds(2))
                settle(id, token, false)
            }
        }
    }

    /// Whether a worker just asked to load answers within a few seconds, on the port it opens.
    private func answersSoon(_ id: String) async -> Bool {
        let deadline = ContinuousClock.now + .seconds(6)
        while ContinuousClock.now < deadline {
            if await answers(id) { return true }
            try? await Task.sleep(for: .milliseconds(250))
        }
        return false
    }

    private func settle(_ id: String, _ token: UUID, _ alive: Bool) {
        pings[id]?.removeValue(forKey: token)?.resume(returning: alive)
    }

    /// A worker's heartbeat port: kept until it closes or a newer one replaces it.
    fileprivate func heartbeatConnected(_ port: WKWebExtension.MessagePort, for context: WKWebExtensionContext) -> Bool {
        guard port.applicationIdentifier == ExtensionCompat.heartbeatName,
              let id = contexts.first(where: { $0.value === context })?.key else { return false }
        let previous = heartbeats[id]
        heartbeats[id] = port
        previous?.disconnect()
        port.messageHandler = { [weak self] message, _ in
            guard message as? String == "pong" else { return }
            MainActor.assumeIsolated {
                guard let self else { return }
                for token in Array((self.pings[id] ?? [:]).keys) { self.settle(id, token, true) }
            }
        }
        port.disconnectHandler = { [weak self, weak port] _ in
            MainActor.assumeIsolated {
                guard let self, let port, self.heartbeats[id] === port else { return }
                self.heartbeats[id] = nil
            }
        }
        return true
    }

    /// Reloads an extension whose worker WebKit lost: its context unloaded, then loaded again.
    /// Loaded again straight away, WebKit starts the new worker in the process the old one ran in,
    /// which by then has no extension in it, so the worker gets no `chrome` and fails. Twelve
    /// seconds is long enough for WebKit to retire that process; the worker then starts in a new
    /// one. At most once a minute, in case reloading doesn't bring it back.
    private func revive(_ id: String) {
        let now = ContinuousClock.now
        if let last = lastRevival[id], now - last < .seconds(60) { return }
        guard let context = contexts[id] else { return }
        lastRevival[id] = now
        reviving.insert(id)
        let name = context.webExtension.displayName ?? id
        log.notice("\(name, privacy: .public): its worker stopped, reloading")
        do {
            try controller.unload(context)
        } catch {
            log.error("Couldn't unload \(name, privacy: .public): \(error.localizedDescription, privacy: .public)")
            reviving.remove(id)
            return
        }
        buttonGeneration += 1
        Task {
            try? await Task.sleep(for: .seconds(12))
            reviving.remove(id)
            // Removed or turned off in the meantime: it stays unloaded.
            guard contexts[id] === context else { return }
            do {
                try controller.load(context)
                context.loadBackgroundContent { [log] error in
                    if let error { log.error("\(name, privacy: .public) background: \(error.localizedDescription, privacy: .public)") }
                }
                log.notice("\(name, privacy: .public) reloaded")
            } catch {
                log.error("Couldn't reload \(name, privacy: .public): \(error.localizedDescription, privacy: .public)")
                unload(id)
            }
            buttonGeneration += 1
        }
    }

    private static func runsServiceWorker(_ found: WKWebExtension) -> Bool {
        found.hasBackgroundContent && (found.manifest["background"] as? [String: Any])?["service_worker"] != nil
    }

    /// An extension's address, the same every launch: a UUID made from its Chrome id.
    private static func baseURL(for id: String) -> URL {
        var bytes = Array(SHA256.hash(data: Data("spine-extension:\(id)".utf8)).prefix(16))
        bytes[6] = (bytes[6] & 0x0F) | 0x50
        bytes[8] = (bytes[8] & 0x3F) | 0x80
        let uuid = NSUUID(uuidBytes: bytes).uuidString.lowercased()
        return URL(string: "webkit-extension://\(uuid)/")!
    }

    fileprivate func buttonChanged() { buttonGeneration += 1 }

    #if DEBUG
    /// Test-only: SPINE_INSTALL_EXTENSION holds Chrome Web Store ids or archive paths, comma-separated.
    /// Each installs at launch without asking, so a headless session can check one runs.
    private func installFromEnvironment() async {
        // The environment on the Mac, a launch argument (-SPINE_INSTALL_EXTENSION <ids>) in the Simulator.
        guard let wanted = ProcessInfo.processInfo.environment["SPINE_INSTALL_EXTENSION"]
            ?? UserDefaults.standard.volatileDomain(forName: UserDefaults.argumentDomain)["SPINE_INSTALL_EXTENSION"] as? String
        else { return }
        for item in wanted.split(separator: ",").map(String.init) {
            do {
                let candidate: ExtensionCandidate
                if ChromeWebStore.isExtensionID(item) {
                    candidate = try await fetch(item)
                } else {
                    let file = URL(fileURLWithPath: item)
                    candidate = try await stage(Data(contentsOf: file), id: file.deletingPathExtension().lastPathComponent)
                }
                await install(candidate)
            } catch {
                log.error("Couldn't install \(item): \(String(describing: error))")
            }
        }
        await probe()
    }

    /// Test-only, for a Mac no one can see: SPINE_EXTENSION_PROBE is JavaScript run in the page in
    /// front once extensions have settled, and SPINE_PRESS_EXTENSION an id whose button gets
    /// pressed. Both report to the log. SPINE_PROBE_URL opens that page first, SPINE_PROBE_DELAY
    /// waits that many seconds for it (8 if unset), and SPINE_POPUP_PROBE is JavaScript run in
    /// the popup once it opens.
    private func probe() async {
        let environment = ProcessInfo.processInfo.environment
        guard environment["SPINE_EXTENSION_PROBE"] != nil || environment["SPINE_PRESS_EXTENSION"] != nil else { return }
        try? await Task.sleep(for: .seconds(6))
        guard let library, let window = library.activeWindow else { return log.notice("Probe: no window") }
        // A window on a blank tab gets a page to try.
        let tabID: UUID
        // SPINE_PROBE_URL opens that page instead of using the tab in front.
        let wanted = environment["SPINE_PROBE_URL"].flatMap(URL.init(string:))
        if wanted == nil, let tab = window.focusedTab, tab.url != nil {
            tabID = tab.id
            library.engine.reload(tabID)
        } else {
            tabID = window.newTab(url: wanted ?? URL(string: "https://en.wikipedia.org/wiki/WebKit")).id
            window.isCommandBarOpen = false
        }
        try? await Task.sleep(for: .seconds(Double(environment["SPINE_PROBE_DELAY"] ?? "") ?? 8))
        // What WebKit knows of our tabs, for "Tab for page N was not found" in the log.
        for (id, context) in contexts {
            let known = context.openTabs.compactMap { $0 as? ExtensionTab }
            let probed = tab(for: tabID)
            let withViews = known.filter { $0.webView(for: context) != nil }.count
            log.notice("Tabs \(id, privacy: .public): open \(context.openTabs.count), with a page \(withViews), probe tab known \(known.contains { $0 === probed }), probe tab page \(probed.webView(for: context) != nil), windows \(context.openWindows.count)")
        }
        if let script = environment["SPINE_EXTENSION_PROBE"], let view = library.engine.loadedView(tabID) {
            let answer = try? await view.evaluateJavaScript(script)
            log.notice("Probe: \(String(describing: answer), privacy: .public) at \(view.url?.absoluteString ?? "nowhere", privacy: .public)")
        }
        if let id = environment["SPINE_PRESS_EXTENSION"] {
            log.notice("Probe buttons: \(self.buttons(for: tabID).map { "\($0.label) [\($0.badge)]" }.joined(separator: ", "), privacy: .public)")
            press(id, in: tabID)
            try? await Task.sleep(for: .seconds(3))
            #if os(macOS)
            let popover = contexts[id]?.action(for: tab(for: tabID))?.popupPopover
            log.notice("Probe popup: shown \(popover?.isShown ?? false), size \(String(describing: popover?.contentSize), privacy: .public)")
            let text = try? await contexts[id]?.action(for: tab(for: tabID))?.popupWebView?.evaluateJavaScript(environment["SPINE_POPUP_PROBE"] ?? "(document.body && document.body.innerText || '').replace(/\\s+/g, ' ').slice(0, 300)")
            log.notice("Probe popup text: \(String(describing: text), privacy: .public)")
            if let label = environment["SPINE_POPUP_CLICK"] {
                let literal = (try? String(data: JSONEncoder().encode(label), encoding: .utf8)) ?? "\"\""
                let clicked = try? await contexts[id]?.action(for: tab(for: tabID))?.popupWebView?.evaluateJavaScript(
                    "(function(){ var el = Array.from(document.querySelectorAll('button,a,[role=button]')).find(function(e){ return (e.textContent||'').trim().indexOf(\(literal)) === 0 }); if (el) { el.click(); return 'clicked' } return 'no such button' })()"
                )
                log.notice("Probe click \(label, privacy: .public): \(String(describing: clicked), privacy: .public)")
                try? await Task.sleep(for: .seconds(10))
                if let front = library.activeWindow?.focusedTab, let view = library.engine.loadedView(front.id) {
                    let report = try? await view.evaluateJavaScript(environment["SPINE_AFTER_CLICK_PROBE"] ?? "document.title")
                    log.notice("Probe after click: \(view.url?.absoluteString ?? "nowhere", privacy: .public) → \(String(describing: report), privacy: .public)")
                    if let second = environment["SPINE_AFTER_CLICK_PROBE_LATER"] {
                        try? await Task.sleep(for: .seconds(5))
                        let later = try? await view.evaluateJavaScript(second)
                        log.notice("Probe later: \(String(describing: later), privacy: .public)")
                    }
                }
            }
            DebugSnapshot.captureNow()
            // Where the popup is on screen, then whether a real click inside it reaches its page.
            let action = contexts[id]?.action(for: tab(for: tabID))
            let frame = popover?.contentViewController?.view.window?.frame ?? .zero
            let screen = NSScreen.screens.first?.frame.height ?? 0
            log.notice("Probe popup frame: \(Int(frame.minX)) \(Int(screen - frame.maxY)) \(Int(frame.width)) \(Int(frame.height))")
            _ = try? await action?.popupWebView?.evaluateJavaScript(
                "window.__spineClicks = []; addEventListener('click', function (e) { window.__spineClicks.push(e.target.tagName + ':' + (e.target.textContent || '').trim().slice(0, 24)); }, true); 1"
            )
            try? await Task.sleep(for: .seconds(12))
            let clicks = try? await action?.popupWebView?.evaluateJavaScript("JSON.stringify(window.__spineClicks) + ' shown'")
            log.notice("Probe popup clicks: \(String(describing: clicks), privacy: .public), still shown \(popover?.isShown ?? false)")
            #endif
        }
    }
    #endif
}

// MARK: - What extensions ask of the browser

extension ExtensionStore: WKWebExtensionControllerDelegate {
    func webExtensionController(_ controller: WKWebExtensionController, openWindowsFor extensionContext: WKWebExtensionContext) -> [any WKWebExtensionWindow] {
        guard let library else { return [] }
        // The focused window leads.
        let focused = library.activeWindow?.id
        return library.openWindows
            .sorted { a, _ in a.id == focused }
            .map { window(for: $0.id) }
    }

    func webExtensionController(_ controller: WKWebExtensionController, focusedWindowFor extensionContext: WKWebExtensionContext) -> (any WKWebExtensionWindow)? {
        library?.activeWindow.map { window(for: $0.id) }
    }

    func webExtensionController(
        _ controller: WKWebExtensionController,
        openNewTabUsing configuration: WKWebExtension.TabConfiguration,
        for extensionContext: WKWebExtensionContext,
        completionHandler: @escaping ((any WKWebExtensionTab)?, (any Error)?) -> Void
    ) {
        let asked = (configuration.window as? ExtensionWindow).flatMap { library?.window(id: $0.id) }
        guard let window = asked ?? library?.activeWindow else { return completionHandler(nil, nil) }
        let made = window.newTab(url: configuration.url)
        if configuration.url != nil { window.isCommandBarOpen = false }
        completionHandler(tab(for: made.id), nil)
    }

    func webExtensionController(
        _ controller: WKWebExtensionController,
        openOptionsPageFor extensionContext: WKWebExtensionContext,
        completionHandler: @escaping ((any Error)?) -> Void
    ) {
        if let url = extensionContext.optionsPageURL { library?.activeWindow?.newTab(url: url) }
        completionHandler(nil)
    }

    // Installing an extension is the yes. What it asks for later, within its manifest, it gets.
    func webExtensionController(
        _ controller: WKWebExtensionController,
        promptForPermissions permissions: Set<WKWebExtension.Permission>,
        in tab: (any WKWebExtensionTab)?,
        for extensionContext: WKWebExtensionContext,
        completionHandler: @escaping (Set<WKWebExtension.Permission>, Date?) -> Void
    ) {
        completionHandler(permissions, nil)
    }

    func webExtensionController(
        _ controller: WKWebExtensionController,
        promptForPermissionToAccess urls: Set<URL>,
        in tab: (any WKWebExtensionTab)?,
        for extensionContext: WKWebExtensionContext,
        completionHandler: @escaping (Set<URL>, Date?) -> Void
    ) {
        completionHandler(urls, nil)
    }

    func webExtensionController(
        _ controller: WKWebExtensionController,
        promptForPermissionMatchPatterns matchPatterns: Set<WKWebExtension.MatchPattern>,
        in tab: (any WKWebExtensionTab)?,
        for extensionContext: WKWebExtensionContext,
        completionHandler: @escaping (Set<WKWebExtension.MatchPattern>, Date?) -> Void
    ) {
        completionHandler(matchPatterns, nil)
    }

    /// The only app here is Spine itself, and the only port it takes is a worker's heartbeat.
    func webExtensionController(
        _ controller: WKWebExtensionController,
        connectUsing port: WKWebExtension.MessagePort,
        for extensionContext: WKWebExtensionContext,
        completionHandler: @escaping ((any Error)?) -> Void
    ) {
        if heartbeatConnected(port, for: extensionContext) {
            completionHandler(nil)
        } else {
            completionHandler(NSError(domain: "Spinebrowser.Extensions", code: 1, userInfo: [
                NSLocalizedDescriptionKey: "There's no app called \(port.applicationIdentifier ?? "that") here."
            ]))
        }
    }

    func webExtensionController(_ controller: WKWebExtensionController, didUpdate action: WKWebExtension.Action, forExtensionContext context: WKWebExtensionContext) {
        buttonChanged()
    }

    func webExtensionController(
        _ controller: WKWebExtensionController,
        presentActionPopup action: WKWebExtension.Action,
        for context: WKWebExtensionContext,
        completionHandler: @escaping ((any Error)?) -> Void
    ) {
        ExtensionPopup.present(action, from: popupAnchor)
        completionHandler(nil)
    }
}
