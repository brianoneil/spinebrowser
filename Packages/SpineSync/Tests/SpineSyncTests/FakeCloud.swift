import Foundation
@testable import SpineSync

/// A server that behaves like a CloudKit zone where it matters: every save carries the tag of the
/// copy it was based on, and a save based on an old copy (or none, when one exists) is refused
/// with the server's copy, as `serverRecordChanged` is.
@MainActor
final class FakeCloud {
    private(set) var records: [String: RemoteRecord] = [:]
    private var tags: [String: Int] = [:]
    private var changeLog: [(seq: Int, name: String)] = []
    private var seq = 0
    private(set) var saveCount = 0

    enum SaveResult {
        case saved(RemoteRecord)
        case conflict(RemoteRecord)
    }

    func save(_ record: RemoteRecord) -> SaveResult {
        let name = record.value.id.recordName
        let base = record.systemFields.flatMap { Int(String(decoding: $0, as: UTF8.self)) }
        if let current = records[name], base != tags[name] {
            return .conflict(current)
        }
        let tag = (tags[name] ?? 0) + 1
        let stored = RemoteRecord(value: record.value, modifiedAt: record.modifiedAt, systemFields: Data(String(tag).utf8))
        records[name] = stored
        tags[name] = tag
        bump(name)
        saveCount += 1
        return .saved(stored)
    }

    func delete(_ id: SyncID) {
        guard records.removeValue(forKey: id.recordName) != nil else { return }
        tags[id.recordName] = nil
        bump(id.recordName)
    }

    private func bump(_ name: String) {
        seq += 1
        changeLog.removeAll { $0.name == name }
        changeLog.append((seq, name))
    }

    /// Everything changed after `token`, and the token to ask with next time.
    func changes(since token: Int) -> (saved: [RemoteRecord], deleted: [SyncID], token: Int) {
        var saved: [RemoteRecord] = []
        var deleted: [SyncID] = []
        for entry in changeLog where entry.seq > token {
            if let record = records[entry.name] {
                saved.append(record)
            } else if let id = SyncID(recordName: entry.name) {
                deleted.append(id)
            }
        }
        return (saved, deleted, seq)
    }

    func values(of kind: SyncKind) -> [SyncValue] {
        records.values.map(\.value).filter { $0.id.kind == kind }
    }
}

/// Moves one device's records to and from a `FakeCloud` when told to.
@MainActor
final class FakeTransport: SyncTransport {
    let cloud: FakeCloud
    unowned let coordinator: SyncCoordinator
    private var token = 0
    private(set) var pendingSaves: [SyncID] = []
    private(set) var pendingDeletes: [SyncID] = []

    init(cloud: FakeCloud, coordinator: SyncCoordinator) {
        self.cloud = cloud
        self.coordinator = coordinator
        coordinator.transport = self
    }

    func enqueue(saves: [SyncID], deletes: [SyncID]) {
        for id in saves where !pendingSaves.contains(id) { pendingSaves.append(id) }
        for id in deletes where !pendingDeletes.contains(id) { pendingDeletes.append(id) }
    }

    /// Fetch, then send until nothing is left, as the engine would over a few passes.
    func sync() {
        fetch()
        coordinator.initialFetchFinished()
        for _ in 0..<6 {
            guard !pendingSaves.isEmpty || !pendingDeletes.isEmpty else { break }
            send()
        }
    }

    func fetch() {
        let changes = cloud.changes(since: token)
        token = changes.token
        if !changes.saved.isEmpty || !changes.deleted.isEmpty {
            coordinator.applyRemote(saved: changes.saved, deleted: changes.deleted)
        }
    }

    func send() {
        let saves = pendingSaves
        let deletes = pendingDeletes
        pendingSaves = []
        pendingDeletes = []
        for id in saves {
            guard let record = coordinator.recordToSend(id) else { continue }
            switch cloud.save(record) {
            case .saved(let stored): coordinator.didSave(stored)
            case .conflict(let server): coordinator.conflict(server: server)
            }
        }
        for id in deletes {
            cloud.delete(id)
            coordinator.didDelete(id)
        }
    }
}

/// One install: its state, its coordinator, its transport.
@MainActor
final class FakeDevice {
    let id = UUID()
    let name: String
    var state: LocalState
    let coordinator: SyncCoordinator
    let transport: FakeTransport
    var clock = Date(timeIntervalSince1970: 1_800_000_000)
    private(set) var changes: [SyncChange] = []

    init(_ name: String, cloud: FakeCloud, spaces: [SyncedSpace] = [], folders: [SyncedFolder] = [],
         tabs: [SyncedTab] = [], visits: [SyncedVisit] = []) {
        self.name = name
        let deviceID = id
        state = LocalState(spaces: spaces, folders: folders, tabs: tabs, visits: visits,
                           device: DeviceTabs(deviceID: deviceID, name: name, platform: .mac, tabs: []))
        coordinator = SyncCoordinator(deviceID: deviceID)
        transport = FakeTransport(cloud: cloud, coordinator: coordinator)
        coordinator.now = { [unowned self] in self.clock }
        coordinator.localState = { [unowned self] in self.state }
        coordinator.onRemoteChange = { [unowned self] change in
            self.changes.append(change)
            // As the app does: take the merged values wholesale; this device's open tabs stay its own.
            self.state.spaces = self.coordinator.spaces
            self.state.folders = self.coordinator.folders
            self.state.tabs = self.coordinator.tabs
            self.state.visits = self.coordinator.visits
        }
    }

    func edit(_ change: (inout LocalState) -> Void) {
        clock += 1
        change(&state)
        coordinator.localStateChanged(state)
    }

    func sync() { transport.sync() }
}

func space(_ name: String, _ emoji: String = "🪴", order: Int = 0, id: UUID = UUID()) -> SyncedSpace {
    SyncedSpace(id: id, name: name, emoji: emoji, binding: "verdigris", order: order)
}

func pinned(_ address: String, in spaceID: UUID?, tier: SyncedTab.Tier = .pinned, order: Int = 0,
            folder folderID: UUID? = nil) -> SyncedTab {
    SyncedTab(id: UUID(), url: URL(string: address)!, title: address, tier: tier, spaceID: spaceID, order: order,
              folderID: folderID)
}

func folder(_ name: String, in spaceID: UUID, parent: UUID? = nil, before tabID: UUID? = nil, order: Int = 0) -> SyncedFolder {
    SyncedFolder(id: UUID(), name: name, spaceID: spaceID, parentID: parent, beforeTabID: tabID, order: order)
}

func visit(_ address: String, in spaceID: UUID, at dates: [Date]) -> SyncedVisit {
    SyncedVisit(url: URL(string: address)!, title: "", spaceID: spaceID, visitCount: dates.count,
                firstVisitedAt: dates.min()!, lastVisitedAt: dates.max()!, recentVisits: dates.sorted())
}
