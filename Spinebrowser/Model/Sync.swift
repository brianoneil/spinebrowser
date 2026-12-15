import Foundation
import Observation
import os
import SpineSync
#if os(macOS)
import AppKit
#else
import UIKit
#endif

/// Pro sync: Spaces, Essentials, Pinned, its folders and history merge across every install signed in to the
/// same Apple Account, and each install shows the tabs the others have open. The data lives in the
/// customer's private iCloud database, payloads end-to-end encrypted. No server of ours sees it.
@MainActor
@Observable
final class SyncService {
    enum Status: Equatable {
        case off
        case starting
        case syncing
        case upToDate(Date)
        case noAccount
        case failed(String)
    }

    static let containerID = "iCloud.com.brainivy.spinebrowser"
    /// A device not heard from in a month drops out of the list.
    static let staleAfter: TimeInterval = 30 * 86_400

    private(set) var status: Status = .off
    /// Other installs and their open tabs, most recently updated first.
    private(set) var otherDevices: [RemoteDevice] = []

    @ObservationIgnored private unowned let library: Library
    @ObservationIgnored private let coordinator: SyncCoordinator
    @ObservationIgnored private var transport: CloudKitTransport?
    @ObservationIgnored private var ledgerSave: Task<Void, Never>?
    /// Read once: looking up the Mac's name can wait on the network.
    @ObservationIgnored private lazy var deviceName = Self.currentDeviceName

    init(library: Library) {
        self.library = library
        // A private window's library never syncs: no ledger read, and `setActive` refuses to start.
        coordinator = SyncCoordinator(deviceID: Self.deviceID, ledger: library.isPrivate ? SyncLedger() : SyncLedgerFile.load())
        coordinator.localState = { [unowned self] in self.localState() }
        coordinator.onRemoteChange = { [unowned self] change in self.remoteChanged(change) }
        coordinator.onLedgerChange = { [unowned self] in self.scheduleLedgerSave() }
        refreshDevices()
    }

    var isRunning: Bool { transport != nil }

    /// Runs sync while it's wanted and paid for; stops it otherwise. Safe to call often.
    func setActive(_ active: Bool) {
        if active {
            guard transport == nil, PrivateRules.leaves(.sync, isPrivate: library.isPrivate) else { return }
            // Whatever changed while sync was off goes into the ledger before the first fetch.
            coordinator.localStateChanged(localState())
            let transport = CloudKitTransport(containerIdentifier: Self.containerID, coordinator: coordinator)
            transport.onStatusChange = { [unowned self] in
                self.status = Self.status(from: $0)
                Self.log.info("status \(String(describing: self.status), privacy: .public)")
            }
            self.transport = transport
            status = .starting
            transport.start()
            Self.registerForPushes()
        } else {
            guard let transport else { return }
            transport.stop()
            self.transport = nil
            status = .off
            saveLedgerNow()
        }
    }

    /// Keeps sync running exactly while `isWanted` holds, re-reading it whenever what it reads changes.
    func follow(_ isWanted: @escaping @MainActor () -> Bool) {
        let wanted = withObservationTracking(isWanted) {
            Task { @MainActor [weak self] in self?.follow(isWanted) }
        }
        setActive(wanted)
    }

    /// The device's state changed. Cheap when nothing synced did.
    func localChanged() {
        guard transport != nil else { return }
        coordinator.localStateChanged(localState())
    }

    /// Asks iCloud for news now, as when the app comes back to the front.
    func syncNow() {
        guard let transport else { return }
        Task { await transport.syncNow() }
    }

    /// Deletes everything Spine keeps in iCloud and turns sync off here. This device keeps its data;
    /// other devices with sync on put theirs back.
    func removeFromICloud() async throws {
        let transport = transport ?? CloudKitTransport(containerIdentifier: Self.containerID, coordinator: coordinator)
        setActive(false)
        try await transport.deleteServerData()
        coordinator.reset()
        saveLedgerNow()
        refreshDevices()
    }

    // MARK: Local state

    private func localState() -> LocalState {
        let titles = Dictionary(coordinator.tabs.map { ($0.id, $0.title) }, uniquingKeysWith: { a, _ in a })
        var order: [String: Int] = [:]
        let tabs: [SyncedTab] = library.tabs.compactMap { tab in
            guard tab.tier != .today, let url = tab.url else { return nil }
            let tier: SyncedTab.Tier = tab.tier == .essential ? .essential : .pinned
            let group = "\(tier.rawValue) \(tab.spaceID?.uuidString ?? "")"
            let index = order[group, default: 0]
            order[group] = index + 1
            return SyncedTab(
                // A kept tab's title is set when it's kept. Pages retitle themselves all day
                // ("Inbox (3)"), and every device doing so would never stop syncing.
                id: tab.id, url: url, title: titles[tab.id] ?? tab.title, tier: tier,
                spaceID: tier == .essential ? nil : tab.spaceID, order: index, tileHex: tab.tileHex, glyph: tab.glyph,
                folderID: tier == .pinned ? tab.folderID : nil, customTitle: tab.customTitle
            )
        }
        // Folders that share a Space, parent and anchor keep the order they have here. Whether
        // one is open is this device's own habit.
        var folderOrder: [String: Int] = [:]
        let folders: [SyncedFolder] = library.folders.map { folder in
            let group = [folder.spaceID, folder.parentID, folder.beforeTabID].map { $0?.uuidString ?? "" }.joined(separator: " ")
            let index = folderOrder[group, default: 0]
            folderOrder[group] = index + 1
            return SyncedFolder(id: folder.id, name: folder.name, spaceID: folder.spaceID, parentID: folder.parentID,
                                beforeTabID: folder.beforeTabID, order: index)
        }
        let open = library.tabs.compactMap { tab -> RemoteTab? in
            guard tab.tier == .today, let url = library.currentURL(for: tab), History.key(for: url) != nil else { return nil }
            return RemoteTab(id: tab.id, url: url, title: tab.displayTitle, spaceID: tab.spaceID,
                             lastActiveAt: tab.lastActiveAt, tileHex: tab.tileHex)
        }
        return LocalState(
            spaces: library.spaces.enumerated().map { index, space in
                SyncedSpace(id: space.id, name: space.name, emoji: space.emoji, binding: space.binding.rawValue, order: index)
            },
            folders: folders,
            tabs: tabs,
            visits: library.history.visits.map {
                SyncedVisit(url: $0.url, title: $0.title, spaceID: $0.spaceID, visitCount: $0.visitCount,
                            firstVisitedAt: $0.firstVisitedAt, lastVisitedAt: $0.lastVisitedAt, recentVisits: $0.recentVisits)
            },
            device: DeviceTabs(deviceID: coordinator.deviceID, name: deviceName, platform: Self.platform, tabs: open)
        )
    }

    private static let log = Logger(subsystem: "com.brainivy.spinebrowser", category: "sync")

    private func remoteChanged(_ change: SyncChange) {
        Self.log.info("""
            merged: \(self.coordinator.spaces.count) spaces, \(self.coordinator.folders.count) folders, \
            \(self.coordinator.tabs.count) kept tabs, \(self.coordinator.visits.count) visits, \
            \(self.coordinator.otherDevices.count) other devices, remapped \(change.remappedSpaces.count) spaces, \
            \(change.remappedFolders.count) folders and \(change.remappedTabs.count) tabs
            """)
        library.adoptSynced(spaces: coordinator.spaces, folders: coordinator.folders, tabs: coordinator.tabs,
                            visits: coordinator.visits, change: change)
        refreshDevices()
    }

    private func refreshDevices() {
        let cutoff = Date.now.addingTimeInterval(-Self.staleAfter)
        let next = coordinator.otherDevices.filter { $0.updatedAt > cutoff }
        if next != otherDevices { otherDevices = next }
    }

    private static func status(from transport: CloudKitTransport.Status) -> Status {
        switch transport {
        case .starting: .starting
        case .syncing: .syncing
        case .upToDate(let date): .upToDate(date)
        case .noAccount: .noAccount
        case .failed(let message): .failed(message)
        }
    }

    // MARK: Ledger

    private func scheduleLedgerSave() {
        ledgerSave?.cancel()
        ledgerSave = Task { [weak self] in
            try? await Task.sleep(for: .seconds(1))
            guard !Task.isCancelled, let self else { return }
            SyncLedgerFile.save(self.coordinator.ledger)
        }
    }

    func saveLedgerNow() {
        guard !library.isPrivate else { return }
        ledgerSave?.cancel()
        SyncLedgerFile.save(coordinator.ledger)
    }

    // MARK: This device

    /// Stable for the life of the install. Other devices know this one by it.
    private static var deviceID: UUID {
        let key = "spinebrowser.sync.deviceID" + (DebugFlags.profile.map { ".\($0)" } ?? "")
        if let saved = UserDefaults.standard.string(forKey: key).flatMap(UUID.init(uuidString:)) { return saved }
        let id = UUID()
        UserDefaults.standard.set(id.uuidString, forKey: key)
        return id
    }

    private static var currentDeviceName: String {
        #if os(macOS)
        Host.current().localizedName ?? "Mac"
        #else
        UIDevice.current.name
        #endif
    }

    private static var platform: DeviceTabs.Platform {
        #if os(macOS)
        .mac
        #else
        UIDevice.current.userInterfaceIdiom == .pad ? .iPad : .iPhone
        #endif
    }

    /// CloudKit tells the sync engine about changes from other devices with a silent push.
    /// Waits a turn of the run loop: sync can start while the app is still being built.
    private static func registerForPushes() {
        DispatchQueue.main.async {
            #if os(macOS)
            NSApplication.shared.registerForRemoteNotifications()
            #else
            UIApplication.shared.registerForRemoteNotifications()
            #endif
        }
    }
}

/// The sync ledger lives in its own file beside the app state.
enum SyncLedgerFile {
    private static var fileURL: URL? {
        guard let base = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask).first else {
            return nil
        }
        return base.appendingPathComponent(DebugFlags.dataFolder, isDirectory: true).appendingPathComponent("sync.json")
    }

    /// A ledger that won't read starts empty. Nothing is lost: the next fetch rebuilds it and
    /// local data merges back in.
    static func load() -> SyncLedger {
        guard let url = fileURL, let data = try? Data(contentsOf: url),
              let ledger = try? JSONDecoder().decode(SyncLedger.self, from: data) else { return SyncLedger() }
        return ledger
    }

    static func save(_ ledger: SyncLedger) {
        guard let url = fileURL, let data = try? JSONEncoder().encode(ledger) else { return }
        try? FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
        try? data.write(to: url, options: .atomic)
    }
}
