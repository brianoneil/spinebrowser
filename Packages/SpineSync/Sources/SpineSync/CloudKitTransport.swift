import CloudKit
import Foundation
import os

/// Carries the coordinator's records to the user's private iCloud database with `CKSyncEngine`,
/// which schedules sends and fetches, listens for pushes and retries on its own.
@MainActor
public final class CloudKitTransport: SyncTransport, CKSyncEngineDelegate {
    public enum Status: Equatable, Sendable {
        case starting
        case syncing
        case upToDate(Date)
        /// No Apple Account on this device, or iCloud is off for the app.
        case noAccount
        case failed(String)
    }

    public let container: CKContainer
    public private(set) var status: Status = .starting {
        didSet { if status != oldValue { onStatusChange?(status) } }
    }
    public var onStatusChange: ((Status) -> Void)?

    private let coordinator: SyncCoordinator
    private var engine: CKSyncEngine?
    private let zoneID = CloudKitRecordCoding.zoneID
    private let log = Logger(subsystem: "com.brainivy.spinebrowser", category: "sync")

    /// A send builds at most this many records at a time. The engine sends more in the next batch.
    private static let batchLimit = 300

    public init(containerIdentifier: String, coordinator: SyncCoordinator) {
        container = CKContainer(identifier: containerIdentifier)
        self.coordinator = coordinator
    }

    // MARK: Lifecycle

    public func start() {
        guard engine == nil else { return }
        let state = coordinator.ledger.transportState.flatMap {
            try? JSONDecoder().decode(CKSyncEngine.State.Serialization.self, from: $0)
        }
        var configuration = CKSyncEngine.Configuration(
            database: container.privateCloudDatabase, stateSerialization: state, delegate: self
        )
        configuration.automaticallySync = true
        let engine = CKSyncEngine(configuration)
        self.engine = engine
        coordinator.transport = self
        // Saving a zone that exists changes nothing, so a new device can always ask.
        if !coordinator.ledger.hasFetchedOnce {
            engine.state.add(pendingDatabaseChanges: [.saveZone(CKRecordZone(zoneID: zoneID))])
        }
        coordinator.enqueueAll()
        Task { await checkAccount() }
        Task { await syncNow() }
    }

    /// Stops syncing. What's pending stays in the ledger and goes up next start.
    public func stop() {
        guard let engine else { return }
        self.engine = nil
        if coordinator.transport === self { coordinator.transport = nil }
        Task { await engine.cancelOperations() }
    }

    public var isRunning: Bool { engine != nil }

    /// Fetches, then sends, now rather than when the engine gets round to it.
    public func syncNow() async {
        guard let engine else { return }
        do {
            try await engine.fetchChanges()
            try await engine.sendChanges()
        } catch {
            note(error)
        }
    }

    /// Removes every synced record from iCloud. Call with syncing stopped.
    public func deleteServerData() async throws {
        _ = try await container.privateCloudDatabase.modifyRecordZones(saving: [], deleting: [zoneID])
    }

    private func checkAccount() async {
        do {
            if try await container.accountStatus() != .available { status = .noAccount }
        } catch {
            note(error)
        }
    }

    private func note(_ error: Error) {
        log.error("sync: \(error.localizedDescription, privacy: .public)")
        if let ck = error as? CKError {
            switch ck.code {
            case .notAuthenticated:
                status = .noAccount
                return
            case .networkFailure, .networkUnavailable, .serviceUnavailable, .requestRateLimited, .zoneBusy, .operationCancelled:
                // The engine retries these itself.
                return
            default:
                break
            }
        }
        status = .failed(error.localizedDescription)
    }

    // MARK: SyncTransport

    public func enqueue(saves: [SyncID], deletes: [SyncID]) {
        guard let engine else { return }
        let changes = saves.map { CKSyncEngine.PendingRecordZoneChange.saveRecord(CloudKitRecordCoding.recordID(for: $0, zoneID: zoneID)) }
            + deletes.map { CKSyncEngine.PendingRecordZoneChange.deleteRecord(CloudKitRecordCoding.recordID(for: $0, zoneID: zoneID)) }
        engine.state.add(pendingRecordZoneChanges: changes)
    }

    // MARK: CKSyncEngineDelegate

    public func handleEvent(_ event: CKSyncEngine.Event, syncEngine: CKSyncEngine) async {
        guard syncEngine === engine else { return }
        switch event {
        case .stateUpdate(let update):
            coordinator.setTransportState(try? JSONEncoder().encode(update.stateSerialization))

        case .accountChange(let change):
            switch change.changeType {
            case .signIn:
                status = .starting
                syncEngine.state.add(pendingDatabaseChanges: [.saveZone(CKRecordZone(zoneID: zoneID))])
                coordinator.enqueueAll()
            case .signOut, .switchAccounts:
                // The ledger described the other account's data. This device's tabs and history stay.
                coordinator.reset()
                status = .noAccount
            @unknown default:
                break
            }

        case .fetchedDatabaseChanges(let changes):
            if changes.deletions.contains(where: { $0.zoneID == zoneID }) {
                coordinator.zoneWasReset()
                syncEngine.state.add(pendingDatabaseChanges: [.saveZone(CKRecordZone(zoneID: zoneID))])
            }

        case .fetchedRecordZoneChanges(let changes):
            let saved = changes.modifications.compactMap { CloudKitRecordCoding.remote(from: $0.record) }
            let deleted = changes.deletions.compactMap { SyncID(recordName: $0.recordID.recordName) }
            coordinator.applyRemote(saved: saved, deleted: deleted)

        case .sentRecordZoneChanges(let sent):
            handleSent(sent, engine: syncEngine)

        case .willFetchChanges, .willSendChanges:
            if status != .noAccount { status = .syncing }

        case .didFetchChanges:
            coordinator.initialFetchFinished()
            finishPass(syncEngine)

        case .didSendChanges:
            finishPass(syncEngine)

        default:
            break
        }
    }

    private func finishPass(_ engine: CKSyncEngine) {
        guard status != .noAccount else { return }
        if engine.state.pendingRecordZoneChanges.isEmpty, case .failed = status { return }
        status = .upToDate(Date())
    }

    private func handleSent(_ sent: CKSyncEngine.Event.SentRecordZoneChanges, engine: CKSyncEngine) {
        for record in sent.savedRecords {
            if let remote = CloudKitRecordCoding.remote(from: record) { coordinator.didSave(remote) }
        }
        for recordID in sent.deletedRecordIDs {
            if let id = SyncID(recordName: recordID.recordName) { coordinator.didDelete(id) }
        }
        var zoneMissing = false
        for failure in sent.failedRecordSaves {
            let recordID = failure.record.recordID
            guard let id = SyncID(recordName: recordID.recordName) else { continue }
            switch failure.error.code {
            case .serverRecordChanged:
                if let server = failure.error.serverRecord, let remote = CloudKitRecordCoding.remote(from: server) {
                    coordinator.conflict(server: remote)
                }
            case .zoneNotFound:
                zoneMissing = true
                engine.state.add(pendingRecordZoneChanges: [.saveRecord(recordID)])
            case .unknownItem:
                coordinator.serverForgot(id)
            case .networkFailure, .networkUnavailable, .zoneBusy, .serviceUnavailable, .notAuthenticated,
                 .operationCancelled, .requestRateLimited:
                // The engine keeps these pending and retries.
                break
            default:
                log.error("sync: save \(id.recordName, privacy: .public) failed: \(failure.error.localizedDescription, privacy: .public)")
                status = .failed(failure.error.localizedDescription)
            }
        }
        if zoneMissing {
            engine.state.add(pendingDatabaseChanges: [.saveZone(CKRecordZone(zoneID: zoneID))])
        }
        for (recordID, error) in sent.failedRecordDeletes {
            // Already gone is as good as deleted.
            if error.code == .unknownItem, let id = SyncID(recordName: recordID.recordName) { coordinator.didDelete(id) }
        }
    }

    public func nextRecordZoneChangeBatch(
        _ context: CKSyncEngine.SendChangesContext, syncEngine: CKSyncEngine
    ) async -> CKSyncEngine.RecordZoneChangeBatch? {
        let scope = context.options.scope
        let candidates = syncEngine.state.pendingRecordZoneChanges.filter { scope.contains($0) }
        var records: [CKRecord.ID: CKRecord] = [:]
        var batch: [CKSyncEngine.PendingRecordZoneChange] = []
        var stale: [CKSyncEngine.PendingRecordZoneChange] = []
        for change in candidates {
            guard batch.count < Self.batchLimit else { break }
            switch change {
            case .saveRecord(let recordID):
                guard let id = SyncID(recordName: recordID.recordName),
                      let remote = coordinator.recordToSend(id),
                      let record = try? CloudKitRecordCoding.record(for: remote, zoneID: zoneID) else {
                    // Removed since it was queued; its delete is queued on its own.
                    stale.append(change)
                    continue
                }
                records[recordID] = record
                batch.append(change)
            case .deleteRecord:
                batch.append(change)
            @unknown default:
                stale.append(change)
            }
        }
        if !stale.isEmpty { syncEngine.state.remove(pendingRecordZoneChanges: stale) }
        guard !batch.isEmpty else { return nil }
        let provided = records
        return await CKSyncEngine.RecordZoneChangeBatch(pendingChanges: batch) { provided[$0] }
    }
}
