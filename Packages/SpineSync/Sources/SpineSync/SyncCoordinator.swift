import Foundation

/// Everything a device holds that syncs, in synced form.
public struct LocalState: Equatable, Sendable {
    public var spaces: [SyncedSpace]
    public var tabs: [SyncedTab]
    public var visits: [SyncedVisit]
    /// This device's open tabs.
    public var device: DeviceTabs

    public init(spaces: [SyncedSpace], tabs: [SyncedTab], visits: [SyncedVisit], device: DeviceTabs) {
        self.spaces = spaces
        self.tabs = tabs
        self.visits = visits
        self.device = device
    }

    var values: [SyncValue] {
        spaces.map(SyncValue.space) + tabs.map(SyncValue.tab) + visits.map(SyncValue.visit) + [.device(device)]
    }
}

/// Another device's open tabs, and when it last said so.
public struct RemoteDevice: Equatable, Identifiable, Sendable {
    public var tabs: DeviceTabs
    public var updatedAt: Date
    public var id: UUID { tabs.deviceID }
}

/// What a batch of remote changes did, beyond the values themselves.
public struct SyncChange: Equatable, Sendable {
    /// A Space this device made before it first synced, matched to one already in iCloud. Old to new.
    public var remappedSpaces: [UUID: UUID] = [:]
    /// The same for Essentials and Pinned tabs, matched by tier, Space and address.
    public var remappedTabs: [UUID: UUID] = [:]

    public init(remappedSpaces: [UUID: UUID] = [:], remappedTabs: [UUID: UUID] = [:]) {
        self.remappedSpaces = remappedSpaces
        self.remappedTabs = remappedTabs
    }
}

/// Moves records to and from the server. The coordinator decides what; the transport decides when.
@MainActor
public protocol SyncTransport: AnyObject {
    /// These records changed here and should go up. The transport asks for each with `recordToSend`.
    func enqueue(saves: [SyncID], deletes: [SyncID])
}

/// What the coordinator remembers between launches.
public struct SyncLedger: Codable, Equatable, Sendable {
    public struct Entry: Codable, Equatable, Sendable {
        public var value: SyncValue
        public var modifiedAt: Date
        /// The server's bookkeeping for this record. Nil until the server has it.
        public var systemFields: Data?
        /// Changed here since the server last took it.
        public var needsSend: Bool
    }

    /// By record name.
    public var entries: [String: Entry] = [:]
    /// Records the server has that this device removed, by record name.
    public var pendingDeletes: Set<String> = []
    /// Until the first fetch finishes, nothing goes up, so a new device can match what's there first.
    public var hasFetchedOnce = false
    /// The transport's own saved state.
    public var transportState: Data?

    public init() {}
}

/// Keeps one device's synced state and the server's in step.
///
/// The coordinator holds a ledger: the last value of every record, as this device knows it.
/// Local changes arrive as whole states and diff against the ledger, so the app never has to say
/// what changed. Remote changes merge into the ledger, and the app adopts the result.
/// Spaces, tabs and devices resolve last writer wins; history merges.
@MainActor
public final class SyncCoordinator {
    public let deviceID: UUID
    public private(set) var ledger: SyncLedger
    public weak var transport: SyncTransport?
    /// Reads the device's current state. Called before remote changes merge, so nothing made here
    /// in the last moment is lost.
    public var localState: (() -> LocalState)?
    /// Remote changes merged. The app adopts `spaces`, `tabs` and `visits` and reads `otherDevices`.
    public var onRemoteChange: ((SyncChange) -> Void)?
    /// The ledger changed and should be saved.
    public var onLedgerChange: (() -> Void)?
    /// The clock, so tests can run time forward.
    public var now: () -> Date = { Date() }

    public init(deviceID: UUID, ledger: SyncLedger = SyncLedger()) {
        self.deviceID = deviceID
        self.ledger = ledger
    }

    // MARK: Reading

    public var spaces: [SyncedSpace] {
        values { if case .space(let v) = $0 { v } else { nil } }
            .sorted { ($0.order, $0.id.uuidString) < ($1.order, $1.id.uuidString) }
    }

    public var tabs: [SyncedTab] {
        values { if case .tab(let v) = $0 { v } else { nil } }
            .sorted { ($0.order, $0.id.uuidString) < ($1.order, $1.id.uuidString) }
    }

    /// Oldest visit first, as History keeps them.
    public var visits: [SyncedVisit] {
        values { if case .visit(let v) = $0 { v } else { nil } }
            .sorted { ($0.lastVisitedAt, $0.key) < ($1.lastVisitedAt, $1.key) }
    }

    /// Every other device, most recently updated first.
    public var otherDevices: [RemoteDevice] {
        ledger.entries.values.compactMap { entry -> RemoteDevice? in
            guard case .device(let tabs) = entry.value, tabs.deviceID != deviceID else { return nil }
            return RemoteDevice(tabs: tabs, updatedAt: entry.modifiedAt)
        }
        .sorted { $0.updatedAt > $1.updatedAt }
    }

    /// Whether anything waits to go up.
    public var hasPendingChanges: Bool {
        !ledger.pendingDeletes.isEmpty || ledger.entries.values.contains(where: \.needsSend)
    }

    private func values<T>(_ pick: (SyncValue) -> T?) -> [T] {
        ledger.entries.values.compactMap { pick($0.value) }
    }

    // MARK: Local changes

    /// Diffs the device's state against the ledger. Whatever differs goes up.
    public func localStateChanged(_ local: LocalState) {
        let stamp = now()
        var saves: [SyncID] = []
        var deletes: [SyncID] = []
        var seen = Set<String>()
        for value in local.values {
            let id = value.id
            guard seen.insert(id.recordName).inserted else { continue }
            if var entry = ledger.entries[id.recordName] {
                guard entry.value != value else { continue }
                entry.value = value
                entry.modifiedAt = stamp
                entry.needsSend = true
                ledger.entries[id.recordName] = entry
            } else {
                ledger.entries[id.recordName] = .init(value: value, modifiedAt: stamp, systemFields: nil, needsSend: true)
            }
            ledger.pendingDeletes.remove(id.recordName)
            saves.append(id)
        }
        for (name, entry) in ledger.entries where !seen.contains(name) && isOwned(entry.value) {
            ledger.entries[name] = nil
            // A record the server never had needs no delete.
            guard entry.systemFields != nil else { continue }
            ledger.pendingDeletes.insert(name)
            if let id = SyncID(recordName: name) { deletes.append(id) }
        }
        guard !saves.isEmpty || !deletes.isEmpty else { return }
        onLedgerChange?()
        if ledger.hasFetchedOnce { transport?.enqueue(saves: saves, deletes: deletes) }
    }

    /// Shared records belong to every device; device records only to the device they describe.
    private func isOwned(_ value: SyncValue) -> Bool {
        if case .device(let device) = value { return device.deviceID == deviceID }
        return true
    }

    // MARK: Remote changes

    /// Merges what the server sent. Local edits not yet sent win or merge, by kind.
    public func applyRemote(saved: [RemoteRecord], deleted: [SyncID]) {
        if let localState { localStateChanged(localState()) }
        var change = SyncChange()
        var resend: [SyncID] = []
        var touched = false

        // Spaces first, so tabs and visits that arrive with them can follow a matched Space.
        let order: [SyncKind] = [.space, .tab, .visit, .device]
        for record in saved.sorted(by: { order.firstIndex(of: $0.value.id.kind)! < order.firstIndex(of: $1.value.id.kind)! }) {
            let id = record.value.id
            if ledger.entries[id.recordName] == nil {
                adopt(record, into: &change)
            }
            if merge(record) { resend.append(id) }
            touched = true
        }
        for id in deleted {
            ledger.pendingDeletes.remove(id.recordName)
            guard ledger.entries.removeValue(forKey: id.recordName) != nil else { continue }
            touched = true
        }
        if touched {
            resend += dedupeTabs(into: &change)
        }
        guard touched else { return }
        onLedgerChange?()
        if ledger.hasFetchedOnce, !resend.isEmpty { transport?.enqueue(saves: resend, deletes: []) }
        onRemoteChange?(change)
    }

    /// The server turned down a save because its copy moved on. Merges with its copy and tries again.
    public func conflict(server record: RemoteRecord) {
        if let localState { localStateChanged(localState()) }
        let id = record.value.id
        let resend = merge(record)
        onLedgerChange?()
        if resend { transport?.enqueue(saves: [id], deletes: []) }
        onRemoteChange?(SyncChange())
    }

    /// Folds a server copy into the ledger. True when the merged value still has to go up.
    private func merge(_ record: RemoteRecord) -> Bool {
        let name = record.value.id.recordName
        guard var entry = ledger.entries[name], entry.needsSend else {
            ledger.entries[name] = .init(value: record.value, modifiedAt: record.modifiedAt,
                                         systemFields: record.systemFields, needsSend: false)
            return false
        }
        let (value, modifiedAt) = Self.resolve(local: entry, remote: record, deviceID: deviceID)
        entry.systemFields = record.systemFields
        if value == record.value {
            entry = .init(value: value, modifiedAt: record.modifiedAt, systemFields: record.systemFields, needsSend: false)
        } else {
            entry.value = value
            entry.modifiedAt = modifiedAt
            entry.needsSend = true
        }
        ledger.entries[name] = entry
        return entry.needsSend
    }

    static func resolve(local: SyncLedger.Entry, remote: RemoteRecord, deviceID: UUID) -> (SyncValue, Date) {
        switch (local.value, remote.value) {
        case (.visit(let a), .visit(let b)):
            return (.visit(SyncedVisit.merge(a, b)), max(local.modifiedAt, remote.modifiedAt))
        case (.device(let mine), _) where mine.deviceID == deviceID:
            // Only this device writes its own tabs.
            return (local.value, max(local.modifiedAt, remote.modifiedAt))
        default:
            return local.modifiedAt > remote.modifiedAt ? (local.value, local.modifiedAt) : (remote.value, remote.modifiedAt)
        }
    }

    // MARK: First sync

    /// A fresh install seeds its own Spaces. When iCloud already has one by the same name and emoji,
    /// the local copy steps aside for it, taking its tabs and history along.
    private func adopt(_ record: RemoteRecord, into change: inout SyncChange) {
        guard case .space(let remote) = record.value else { return }
        let match = ledger.entries.first { _, entry in
            guard entry.systemFields == nil, case .space(let local) = entry.value else { return false }
            return local.id != remote.id && change.remappedSpaces[local.id] == nil
                && local.emoji == remote.emoji
                && local.name.localizedCaseInsensitiveCompare(remote.name) == .orderedSame
        }
        guard let (oldName, entry) = match, case .space(let local) = entry.value else { return }
        ledger.entries[oldName] = nil
        change.remappedSpaces[local.id] = remote.id
        respace(from: local.id, to: remote.id)
    }

    /// Moves tabs and history from one Space to another.
    private func respace(from old: UUID, to new: UUID) {
        for (name, entry) in ledger.entries {
            switch entry.value {
            case .tab(var tab) where tab.spaceID == old:
                tab.spaceID = new
                var moved = entry
                moved.value = .tab(tab)
                moved.needsSend = true
                ledger.entries[name] = moved
            case .visit(var visit) where visit.spaceID == old:
                ledger.entries[name] = nil
                visit.spaceID = new
                let key = SyncID(.visit, visit.key).recordName
                if var existing = ledger.entries[key], case .visit(let there) = existing.value {
                    let merged = SyncedVisit.merge(there, visit)
                    if merged != there {
                        existing.value = .visit(merged)
                        existing.needsSend = true
                    }
                    ledger.entries[key] = existing
                } else {
                    ledger.entries[key] = .init(value: .visit(visit), modifiedAt: entry.modifiedAt, systemFields: nil, needsSend: true)
                }
            default:
                break
            }
        }
    }

    /// A tab the server never had, kept in the same tier and Space at the same address as one it
    /// has, is the same tab. The local one goes.
    private func dedupeTabs(into change: inout SyncChange) -> [SyncID] {
        struct Place: Hashable { var tier: SyncedTab.Tier; var spaceID: UUID?; var url: URL }
        var known: [Place: UUID] = [:]
        for entry in ledger.entries.values where entry.systemFields != nil {
            if case .tab(let tab) = entry.value { known[Place(tier: tab.tier, spaceID: tab.spaceID, url: tab.url)] = tab.id }
        }
        var resend: [SyncID] = []
        for (name, entry) in ledger.entries where entry.systemFields == nil {
            guard case .tab(let tab) = entry.value,
                  let twin = known[Place(tier: tab.tier, spaceID: tab.spaceID, url: tab.url)], twin != tab.id else {
                if entry.needsSend, let id = SyncID(recordName: name) { resend.append(id) }
                continue
            }
            ledger.entries[name] = nil
            change.remappedTabs[tab.id] = twin
        }
        // Anything respaced still has to go up.
        for (name, entry) in ledger.entries where entry.needsSend && entry.systemFields == nil {
            if let id = SyncID(recordName: name), !resend.contains(id) { resend.append(id) }
        }
        return resend
    }

    /// The first fetch is in. What this device had and iCloud didn't goes up now.
    public func initialFetchFinished() {
        guard !ledger.hasFetchedOnce else { return }
        ledger.hasFetchedOnce = true
        onLedgerChange?()
        enqueueAll()
    }

    /// Hands the transport everything pending, as after a relaunch or a zone made fresh.
    public func enqueueAll() {
        let saves = ledger.entries.filter(\.value.needsSend).keys.compactMap(SyncID.init(recordName:))
        let deletes = ledger.pendingDeletes.compactMap(SyncID.init(recordName:))
        guard !saves.isEmpty || !deletes.isEmpty else { return }
        transport?.enqueue(saves: saves, deletes: deletes)
    }

    // MARK: Transport callbacks

    /// The value to send for a record, or nil when it's gone since it was queued.
    public func recordToSend(_ id: SyncID) -> RemoteRecord? {
        guard let entry = ledger.entries[id.recordName] else { return nil }
        return RemoteRecord(value: entry.value, modifiedAt: entry.modifiedAt, systemFields: entry.systemFields)
    }

    /// The server took a save. A value changed again since it was sent stays pending.
    public func didSave(_ record: RemoteRecord) {
        let name = record.value.id.recordName
        guard var entry = ledger.entries[name] else { return }
        entry.systemFields = record.systemFields
        if entry.value == record.value { entry.needsSend = false }
        ledger.entries[name] = entry
        onLedgerChange?()
    }

    public func didDelete(_ id: SyncID) {
        guard ledger.pendingDeletes.remove(id.recordName) != nil else { return }
        onLedgerChange?()
    }

    /// The server lost a record it once had, as when its zone was deleted. It goes up as new.
    public func serverForgot(_ id: SyncID) {
        guard var entry = ledger.entries[id.recordName] else { return }
        entry.systemFields = nil
        entry.needsSend = true
        ledger.entries[id.recordName] = entry
        onLedgerChange?()
        transport?.enqueue(saves: [id], deletes: [])
    }

    /// The zone is gone, from this device or another. Everything starts over as never sent.
    public func zoneWasReset() {
        for (name, var entry) in ledger.entries {
            if case .device(let d) = entry.value, d.deviceID != deviceID {
                ledger.entries[name] = nil
                continue
            }
            entry.systemFields = nil
            entry.needsSend = true
            ledger.entries[name] = entry
        }
        ledger.pendingDeletes.removeAll()
        onLedgerChange?()
        onRemoteChange?(SyncChange())
        if ledger.hasFetchedOnce { enqueueAll() }
    }

    /// Signed out, or into another Apple Account: the ledger described the old account's data.
    /// Local data stays; the ledger starts empty.
    public func reset() {
        ledger = SyncLedger()
        // Refilled at once from what the device has, as never sent, so adopting the ledger keeps it all.
        if let localState { localStateChanged(localState()) }
        onLedgerChange?()
        onRemoteChange?(SyncChange())
    }

    public func setTransportState(_ data: Data?) {
        guard ledger.transportState != data else { return }
        ledger.transportState = data
        onLedgerChange?()
    }
}
