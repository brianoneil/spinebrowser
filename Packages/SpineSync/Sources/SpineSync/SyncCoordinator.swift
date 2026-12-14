import Foundation

/// Everything a device holds that syncs, in synced form.
public struct LocalState: Equatable, Sendable {
    public var spaces: [SyncedSpace]
    public var folders: [SyncedFolder]
    public var tabs: [SyncedTab]
    public var visits: [SyncedVisit]
    /// This device's open tabs.
    public var device: DeviceTabs

    public init(spaces: [SyncedSpace], folders: [SyncedFolder] = [], tabs: [SyncedTab], visits: [SyncedVisit], device: DeviceTabs) {
        self.spaces = spaces
        self.folders = folders
        self.tabs = tabs
        self.visits = visits
        self.device = device
    }

    var values: [SyncValue] {
        spaces.map(SyncValue.space) + folders.map(SyncValue.folder) + tabs.map(SyncValue.tab) + visits.map(SyncValue.visit) + [.device(device)]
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
    /// The same for Pinned folders, matched by Space, parent and name.
    public var remappedFolders: [UUID: UUID] = [:]

    public init(remappedSpaces: [UUID: UUID] = [:], remappedTabs: [UUID: UUID] = [:], remappedFolders: [UUID: UUID] = [:]) {
        self.remappedSpaces = remappedSpaces
        self.remappedTabs = remappedTabs
        self.remappedFolders = remappedFolders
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

    private enum CodingKeys: String, CodingKey {
        case entries, pendingDeletes, hasFetchedOnce, transportState
    }

    // A ledger written by a later build can hold kinds this one doesn't know. Those entries drop;
    // the rest of the ledger stays.
    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        entries = (try c.decodeIfPresent([String: Skippable<Entry>].self, forKey: .entries) ?? [:]).compactMapValues(\.value)
        pendingDeletes = try c.decodeIfPresent(Set<String>.self, forKey: .pendingDeletes) ?? []
        hasFetchedOnce = try c.decodeIfPresent(Bool.self, forKey: .hasFetchedOnce) ?? false
        transportState = try c.decodeIfPresent(Data.self, forKey: .transportState)
    }
}

/// A value that reads as nil when it won't decode, instead of failing what holds it.
struct Skippable<T: Decodable>: Decodable {
    var value: T?

    init(from decoder: Decoder) throws {
        value = try? T(from: decoder)
    }
}

/// Keeps one device's synced state and the server's in step.
///
/// The coordinator holds a ledger: the last value of every record, as this device knows it.
/// Local changes arrive as whole states and diff against the ledger, so the app never has to say
/// what changed. Remote changes merge into the ledger, and the app adopts the result.
/// Spaces, folders, tabs and devices resolve last writer wins; history merges.
@MainActor
public final class SyncCoordinator {
    public let deviceID: UUID
    public private(set) var ledger: SyncLedger
    public weak var transport: SyncTransport?
    /// Reads the device's current state. Called before remote changes merge, so nothing made here
    /// in the last moment is lost.
    public var localState: (() -> LocalState)?
    /// Remote changes merged. The app adopts `spaces`, `folders`, `tabs` and `visits` and reads `otherDevices`.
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

    /// In order within each Space, parent and anchor. Folders that share none keep no order between them.
    public var folders: [SyncedFolder] {
        values { if case .folder(let v) = $0 { v } else { nil } }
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

        // Spaces first, so folders, tabs and visits that arrive with them can follow a matched Space.
        let order: [SyncKind] = [.space, .folder, .tab, .visit, .device]
        for record in saved.sorted(by: { order.firstIndex(of: $0.value.id.kind)! < order.firstIndex(of: $1.value.id.kind)! }) {
            let id = record.value.id
            if ledger.entries[id.recordName] == nil {
                adopt(record, into: &change)
            }
            if merge(record) { resend.append(id) }
            touched = true
        }
        var goneFolders: [UUID: SyncedFolder] = [:]
        for id in deleted {
            ledger.pendingDeletes.remove(id.recordName)
            guard let gone = ledger.entries.removeValue(forKey: id.recordName) else { continue }
            if case .folder(let folder) = gone.value {
                goneFolders[folder.id] = folder
                resend += emptied(folder, alsoGone: goneFolders)
            }
            touched = true
        }
        if touched {
            resend += dedupeTabs(into: &change)
            resend += dedupeFolders(into: &change)
            resend += untangleFolders()
        }
        guard touched else { return }
        onLedgerChange?()
        if ledger.hasFetchedOnce, !resend.isEmpty { transport?.enqueue(saves: Array(Set(resend)), deletes: []) }
        onRemoteChange?(change)
    }

    /// The server turned down a save because its copy moved on. Merges with its copy and tries again.
    public func conflict(server record: RemoteRecord) {
        if let localState { localStateChanged(localState()) }
        let id = record.value.id
        var resend = merge(record) ? [id] : []
        resend += untangleFolders()
        onLedgerChange?()
        if !resend.isEmpty { transport?.enqueue(saves: Array(Set(resend)), deletes: []) }
        onRemoteChange?(SyncChange())
    }

    /// Folds a server copy into the ledger. True when the merged value still has to go up.
    private func merge(_ incoming: RemoteRecord) -> Bool {
        let name = incoming.value.id.recordName
        let (record, repaired) = fillingOlderBuildGaps(incoming)
        guard var entry = ledger.entries[name], entry.needsSend else {
            ledger.entries[name] = .init(value: record.value, modifiedAt: record.modifiedAt,
                                         systemFields: record.systemFields, needsSend: repaired)
            return repaired
        }
        let (value, modifiedAt) = Self.resolve(local: entry, remote: record, deviceID: deviceID)
        entry.systemFields = record.systemFields
        if value == record.value, !repaired {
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

    /// A build from before folders rewrote a tab and dropped the fields it doesn't know. The tab keeps
    /// the folder and name this device knew, and the record goes up again with them.
    private func fillingOlderBuildGaps(_ record: RemoteRecord) -> (RemoteRecord, Bool) {
        guard case .tab(var tab) = record.value, tab.isFromOlderBuild else { return (record, false) }
        tab.isFromOlderBuild = false
        var repaired = false
        if case .tab(let known) = ledger.entries[record.value.id.recordName]?.value,
           known.folderID != nil || known.customTitle != nil {
            tab.folderID = known.folderID
            tab.customTitle = known.customTitle
            repaired = true
        }
        var filled = record
        filled.value = .tab(tab)
        return (filled, repaired)
    }

    // MARK: Folder integrity

    /// A folder was deleted on another device. What it held comes up a level, to where it sat,
    /// the way deleting it here does. The device that deleted it sends its own moves too, and
    /// those win, since they're later.
    private func emptied(_ folder: SyncedFolder, alsoGone gone: [UUID: SyncedFolder]) -> [SyncID] {
        // The nearest folder above that still stands, stepping past any deleted in the same batch.
        var up = folder.parentID
        var steps = 0
        while let id = up, ledger.entries[SyncID(.folder, id.uuidString).recordName] == nil {
            steps += 1
            up = steps <= gone.count ? gone[id]?.parentID : nil
        }
        return rewrite { value in
            switch value {
            case .tab(var tab) where tab.folderID == folder.id:
                tab.folderID = up
                return .tab(tab)
            case .folder(var child) where child.parentID == folder.id:
                child.parentID = up
                if child.beforeTabID == nil { child.beforeTabID = folder.beforeTabID }
                return .folder(child)
            default:
                return nil
            }
        }
    }

    /// Two devices can each move a folder into the other, and then each folder sits in the other.
    /// The earlier move gives way: the folder whose record is oldest comes out to the top. Every
    /// device holds the same records, so every device makes the same choice.
    private func untangleFolders() -> [SyncID] {
        var resend: [SyncID] = []
        while let loop = firstFolderLoop() {
            let names = loop.map { SyncID(.folder, $0.uuidString).recordName }
            guard let oldest = names.min(by: { a, b in
                let (x, y) = (ledger.entries[a]!.modifiedAt, ledger.entries[b]!.modifiedAt)
                return x == y ? a < b : x < y
            }), var entry = ledger.entries[oldest], case .folder(var folder) = entry.value else { break }
            folder.parentID = nil
            folder.beforeTabID = nil
            entry.value = .folder(folder)
            entry.needsSend = true
            ledger.entries[oldest] = entry
            if let id = SyncID(recordName: oldest) { resend.append(id) }
        }
        return resend
    }

    /// The folders of the first parent chain that comes back on itself, if any does.
    private func firstFolderLoop() -> [UUID]? {
        var parents: [UUID: UUID] = [:]
        for case .folder(let folder) in ledger.entries.values.map(\.value) {
            if let parentID = folder.parentID { parents[folder.id] = parentID }
        }
        var cleared = Set<UUID>()
        for start in parents.keys.sorted(by: { $0.uuidString < $1.uuidString }) where !cleared.contains(start) {
            var path: [UUID] = []
            var next: UUID? = start
            while let id = next, !cleared.contains(id) {
                if let at = path.firstIndex(of: id) { return Array(path[at...]) }
                path.append(id)
                next = parents[id]
            }
            cleared.formUnion(path)
        }
        return nil
    }

    /// Changes every value `change` returns one for, marking it to go up. Keeps its time, so a
    /// later edit from another device still wins over the fix.
    private func rewrite(_ change: (SyncValue) -> SyncValue?) -> [SyncID] {
        var ids: [SyncID] = []
        for (name, entry) in ledger.entries {
            guard let value = change(entry.value), value != entry.value else { continue }
            var moved = entry
            moved.value = value
            moved.needsSend = true
            ledger.entries[name] = moved
            if let id = SyncID(recordName: name) { ids.append(id) }
        }
        return ids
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

    /// Moves folders, tabs and history from one Space to another.
    private func respace(from old: UUID, to new: UUID) {
        for (name, entry) in ledger.entries {
            switch entry.value {
            case .tab(var tab) where tab.spaceID == old:
                tab.spaceID = new
                var moved = entry
                moved.value = .tab(tab)
                moved.needsSend = true
                ledger.entries[name] = moved
            case .folder(var folder) where folder.spaceID == old:
                folder.spaceID = new
                var moved = entry
                moved.value = .folder(folder)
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

    /// A folder the server never had, in the same Space and parent with the same name as one it has,
    /// is the same folder, as two devices that each made it, or imported it from Arc, before they
    /// first synced. The local one goes; what it held moves into its twin. Parents match first, so
    /// a nested folder finds its twin inside the parent's twin.
    private func dedupeFolders(into change: inout SyncChange) -> [SyncID] {
        struct Place: Hashable { var spaceID: UUID; var parentID: UUID?; var name: String }
        func place(_ folder: SyncedFolder, _ map: [UUID: UUID]) -> Place {
            Place(spaceID: folder.spaceID, parentID: folder.parentID.map { map[$0] ?? $0 },
                  name: folder.name.trimmingCharacters(in: .whitespacesAndNewlines).lowercased())
        }
        var known: [Place: UUID] = [:]
        for entry in ledger.entries.values where entry.systemFields != nil {
            if case .folder(let folder) = entry.value { known[place(folder, [:])] = folder.id }
        }
        var map: [UUID: UUID] = [:]
        var matched = true
        while matched {
            matched = false
            for entry in ledger.entries.values where entry.systemFields == nil {
                guard case .folder(let folder) = entry.value, map[folder.id] == nil,
                      let twin = known[place(folder, map)], twin != folder.id else { continue }
                map[folder.id] = twin
                matched = true
            }
        }
        let tabMap = change.remappedTabs
        guard !map.isEmpty || !tabMap.isEmpty else { return [] }
        for old in map.keys { ledger.entries[SyncID(.folder, old.uuidString).recordName] = nil }
        change.remappedFolders.merge(map) { _, new in new }
        return rewrite { value in
            switch value {
            case .tab(var tab):
                guard let folderID = tab.folderID, let to = map[folderID] else { return nil }
                tab.folderID = to
                return .tab(tab)
            case .folder(var folder):
                if let up = folder.parentID, let to = map[up] { folder.parentID = to }
                if let anchor = folder.beforeTabID, let to = tabMap[anchor] { folder.beforeTabID = to }
                return .folder(folder)
            default:
                return nil
            }
        }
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
