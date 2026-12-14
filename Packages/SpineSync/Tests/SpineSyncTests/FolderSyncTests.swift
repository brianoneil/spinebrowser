import CloudKit
import Foundation
import Testing
@testable import SpineSync

@MainActor
struct FolderSyncTests {
    let cloud = FakeCloud()

    /// Two devices that have synced once, sharing `spaces`, `folders` and `tabs`.
    private func pair(spaces: [SyncedSpace], folders: [SyncedFolder] = [], tabs: [SyncedTab] = []) -> (FakeDevice, FakeDevice) {
        let mac = FakeDevice("Mac", cloud: cloud, spaces: spaces, folders: folders, tabs: tabs)
        let phone = FakeDevice("Phone", cloud: cloud)
        mac.coordinator.localStateChanged(mac.state)
        mac.sync()
        phone.sync()
        return (mac, phone)
    }

    @Test func aFolderReachesTheOtherDeviceWithItsTabsInOrder() {
        let work = space("Work")
        let trips = folder("Trips", in: work.id)
        let mac = FakeDevice("Mac", cloud: cloud, spaces: [work], folders: [trips], tabs: [
            pinned("https://a.com", in: work.id, order: 0, folder: trips.id),
            pinned("https://top.com", in: work.id, order: 1),
            pinned("https://b.com", in: work.id, order: 2, folder: trips.id),
        ])
        let phone = FakeDevice("Phone", cloud: cloud)
        mac.coordinator.localStateChanged(mac.state)
        mac.sync()
        phone.sync()
        #expect(phone.state.folders == [trips])
        #expect(phone.addresses(in: trips.id) == ["https://a.com", "https://b.com"])
        #expect(phone.addresses(in: nil) == ["https://top.com"])
        #expect(cloud.values(of: .folder) == [.folder(trips)])
    }

    @Test func renameMoveAndDeleteTravel() {
        let work = space("Work")
        let trips = folder("Trips", in: work.id)
        let later = folder("Later", in: work.id, order: 1)
        let tab = pinned("https://a.com", in: work.id, folder: trips.id)
        let (mac, phone) = pair(spaces: [work], folders: [trips, later], tabs: [tab])

        phone.edit { $0.updateFolder(trips.id) { $0.name = "Travel" } }
        phone.sync()
        mac.sync()
        #expect(mac.state.folder(trips.id)?.name == "Travel")

        mac.edit { $0.updateFolder(trips.id) { $0.parentID = later.id } }
        mac.sync()
        phone.sync()
        #expect(phone.state.folder(trips.id)?.parentID == later.id)

        // Deleting it as the app does: its tabs come up a level, then the folder goes.
        phone.edit {
            $0.updateTab(tab.id) { $0.folderID = later.id }
            $0.folders.removeAll { $0.id == trips.id }
        }
        phone.sync()
        mac.sync()
        for device in [mac, phone] {
            #expect(device.state.folders.map(\.id) == [later.id])
            #expect(device.addresses(in: later.id) == ["https://a.com"])
        }
        #expect(cloud.values(of: .folder).count == 1)
    }

    @Test func aDeleteThatArrivesAloneBringsItsTabsUpALevel() {
        let work = space("Work")
        let outer = folder("Outer", in: work.id)
        let inner = folder("Inner", in: work.id, parent: outer.id)
        let deeper = folder("Deeper", in: work.id, parent: inner.id)
        let (mac, phone) = pair(spaces: [work], folders: [outer, inner, deeper], tabs: [
            pinned("https://a.com", in: work.id, order: 0, folder: inner.id),
            pinned("https://b.com", in: work.id, order: 1, folder: inner.id),
        ])

        // The folder goes on the phone, but the tabs filed in it don't move with it, as when
        // another device filed them there at the same time.
        phone.edit { $0.folders.removeAll { $0.id == inner.id } }
        phone.sync()
        mac.sync()
        phone.sync()
        for device in [mac, phone] {
            #expect(device.addresses(in: outer.id) == ["https://a.com", "https://b.com"])
            #expect(device.state.folder(deeper.id)?.parentID == outer.id)
            #expect(device.state.folder(inner.id) == nil)
        }
    }

    @Test func aFolderAndItsParentDeletedTogetherLandWhereTheParentSat() {
        let work = space("Work")
        let top = folder("Top", in: work.id)
        let middle = folder("Middle", in: work.id, parent: top.id)
        let bottom = folder("Bottom", in: work.id, parent: middle.id)
        let (mac, phone) = pair(spaces: [work], folders: [top, middle, bottom], tabs: [
            pinned("https://a.com", in: work.id, folder: bottom.id),
        ])
        phone.edit { $0.folders.removeAll { $0.id == middle.id || $0.id == bottom.id } }
        phone.sync()
        mac.sync()
        #expect(mac.addresses(in: top.id) == ["https://a.com"])
    }

    @Test func nestedAndEmptyFoldersTravel() {
        let work = space("Work")
        let treks = folder("Treks", in: work.id)
        let next = folder("Trek - 2026", in: work.id, parent: treks.id)
        let empty = folder("Trek - 2024", in: work.id, parent: treks.id, order: 1)
        let alone = folder("Someday", in: work.id, order: 1)
        let (_, phone) = pair(spaces: [work], folders: [treks, next, empty, alone], tabs: [
            pinned("https://ecuador.com", in: work.id, folder: next.id),
        ])
        #expect(phone.state.folders.sortedByID == [treks, next, empty, alone].sortedByID)
        #expect(phone.addresses(in: next.id) == ["https://ecuador.com"])
        #expect(phone.addresses(in: empty.id).isEmpty)
    }

    @Test func theSameFolderMadeOnTwoDevicesFoldsIntoOne() {
        let macPersonal = space("Personal")
        let macTravel = folder("Travel", in: macPersonal.id)
        let macTrek = folder("2026", in: macPersonal.id, parent: macTravel.id)
        let mac = FakeDevice("Mac", cloud: cloud, spaces: [macPersonal], folders: [macTravel, macTrek], tabs: [
            pinned("https://a.com", in: macPersonal.id, order: 0, folder: macTravel.id),
            pinned("https://b.com", in: macPersonal.id, order: 1, folder: macTravel.id),
            pinned("https://hut.com", in: macPersonal.id, order: 2, folder: macTrek.id),
        ])
        mac.coordinator.localStateChanged(mac.state)
        mac.sync()

        // The phone made (or imported) the same folders under its own ids, in its own seeded Space.
        let phonePersonal = space("Personal")
        let phoneTravel = folder("travel", in: phonePersonal.id)
        let phoneTrek = folder("2026", in: phonePersonal.id, parent: phoneTravel.id)
        let recipes = folder("Recipes", in: phonePersonal.id, order: 1)
        let phone = FakeDevice("Phone", cloud: cloud, spaces: [phonePersonal], folders: [phoneTravel, phoneTrek, recipes], tabs: [
            pinned("https://b.com", in: phonePersonal.id, order: 0, folder: phoneTravel.id),
            pinned("https://c.com", in: phonePersonal.id, order: 1, folder: phoneTravel.id),
            pinned("https://ridge.com", in: phonePersonal.id, order: 2, folder: phoneTrek.id),
        ])
        phone.coordinator.localStateChanged(phone.state)
        phone.sync()
        mac.sync()

        #expect(phone.changes.contains { $0.remappedFolders == [phoneTravel.id: macTravel.id, phoneTrek.id: macTrek.id] })
        for device in [mac, phone] {
            #expect(device.state.folders.map(\.id).sorted(by: uuidOrder) == [macTravel.id, macTrek.id, recipes.id].sorted(by: uuidOrder))
            #expect(device.state.folder(recipes.id)?.spaceID == macPersonal.id)
            #expect(Set(device.addresses(in: macTravel.id)) == ["https://a.com", "https://b.com", "https://c.com"])
            #expect(Set(device.addresses(in: macTrek.id)) == ["https://hut.com", "https://ridge.com"])
        }
        #expect(cloud.values(of: .folder).count == 3)
        #expect(cloud.values(of: .tab).count == 5)
    }

    @Test func aFolderAnchoredToATabThatFoldsFollowsItsTwin() {
        let macPersonal = space("Personal")
        let macTab = pinned("https://a.com", in: macPersonal.id)
        let mac = FakeDevice("Mac", cloud: cloud, spaces: [macPersonal], tabs: [macTab])
        mac.coordinator.localStateChanged(mac.state)
        mac.sync()

        let phonePersonal = space("Personal")
        let phoneTab = pinned("https://a.com", in: phonePersonal.id)
        let above = folder("Above", in: phonePersonal.id, before: phoneTab.id)
        let phone = FakeDevice("Phone", cloud: cloud, spaces: [phonePersonal], folders: [above], tabs: [phoneTab])
        phone.coordinator.localStateChanged(phone.state)
        phone.sync()
        mac.sync()
        for device in [mac, phone] {
            #expect(device.state.folder(above.id)?.beforeTabID == macTab.id)
        }
    }

    @Test func aTabsOwnNameTravelsAndClearing() {
        let work = space("Work")
        let tab = pinned("https://linear.app", in: work.id)
        let (mac, phone) = pair(spaces: [work], tabs: [tab])

        phone.edit { $0.updateTab(tab.id) { $0.customTitle = "Standup" } }
        phone.sync()
        mac.sync()
        #expect(mac.state.tab(tab.id)?.customTitle == "Standup")
        #expect(mac.state.tab(tab.id)?.title == tab.title)

        mac.edit { $0.updateTab(tab.id) { $0.customTitle = nil } }
        mac.sync()
        phone.sync()
        #expect(phone.state.tab(tab.id)?.customTitle == nil)
    }

    @Test func aReorderMatchesOnTheOtherDevice() {
        let work = space("Work")
        let x = pinned("https://x.com", in: work.id, order: 0)
        let y = pinned("https://y.com", in: work.id, order: 1)
        let z = pinned("https://z.com", in: work.id, order: 2)
        let first = folder("First", in: work.id, before: x.id)
        let last = folder("Last", in: work.id)
        let (mac, phone) = pair(spaces: [work], folders: [first, last], tabs: [x, y, z])

        // The folder moves down above z, and y is filed in the other folder, at the end.
        mac.edit {
            $0.updateFolder(first.id) { $0.beforeTabID = z.id }
            $0.updateTab(y.id) { $0.folderID = last.id; $0.order = 2 }
            $0.updateTab(z.id) { $0.order = 1 }
        }
        mac.sync()
        phone.sync()
        #expect(phone.state.folders.sortedByID == mac.state.folders.sortedByID)
        #expect(phone.state.tabs == mac.state.tabs)
        #expect(phone.state.folder(first.id)?.beforeTabID == z.id)
        #expect(phone.addresses(in: nil) == ["https://x.com", "https://z.com"])
        #expect(phone.addresses(in: last.id) == ["https://y.com"])
    }

    @Test func foldersFiledInEachOtherDontLoop() {
        let work = space("Work")
        let x = folder("X", in: work.id)
        let y = folder("Y", in: work.id, order: 1)
        let (mac, phone) = pair(spaces: [work], folders: [x, y])

        // Apart, each device moves one folder into the other. The phone's move is later.
        mac.clock = Date(timeIntervalSince1970: 1_900_000_000)
        mac.edit { $0.updateFolder(x.id) { $0.parentID = y.id } }
        phone.clock = Date(timeIntervalSince1970: 1_900_000_100)
        phone.edit { $0.updateFolder(y.id) { $0.parentID = x.id } }
        mac.sync()
        phone.sync()
        mac.sync()

        for device in [mac, phone] {
            #expect(device.state.folder(y.id)?.parentID == x.id)
            #expect(device.state.folder(x.id)?.parentID == nil)
        }
        #expect(cloud.records[SyncID(.folder, x.id.uuidString).recordName]?.value == .folder(x))
        #expect(!mac.coordinator.hasPendingChanges)
        #expect(!phone.coordinator.hasPendingChanges)
    }

    @Test func anOlderBuildsRewriteKeepsTheFolderAndName() throws {
        let work = space("Work")
        let trips = folder("Trips", in: work.id)
        var tab = pinned("https://a.com", in: work.id, folder: trips.id)
        tab.customTitle = "Ridge"
        let (mac, _) = pair(spaces: [work], folders: [trips], tabs: [tab])

        // A build from before folders moves the tab. It writes back only the fields it knows.
        let name = SyncID(.tab, tab.id.uuidString).recordName
        let current = try #require(cloud.records[name])
        var json = try #require(try JSONSerialization.jsonObject(with: current.value.payload()) as? [String: Any])
        json["folderID"] = nil
        json["customTitle"] = nil
        json["order"] = 5
        let old = try SyncValue(kind: .tab, payload: JSONSerialization.data(withJSONObject: json))
        guard case .tab(let oldTab) = old else { Issue.record("not a tab"); return }
        #expect(oldTab.isFromOlderBuild)
        #expect(oldTab.folderID == nil)
        _ = cloud.save(RemoteRecord(value: old, modifiedAt: Date(timeIntervalSince1970: 1_900_000_000),
                                    systemFields: current.systemFields))

        mac.sync()
        let kept = try #require(mac.state.tab(tab.id))
        #expect(kept.order == 5)
        #expect(kept.folderID == trips.id)
        #expect(kept.customTitle == "Ridge")
        // And the record goes back up with them.
        guard case .tab(let stored) = cloud.records[name]?.value else { Issue.record("no tab"); return }
        #expect(stored.folderID == trips.id)
        #expect(stored.customTitle == "Ridge")

        // A device that never knew the tab takes it as it is.
        let fresh = FakeDevice("iPad", cloud: cloud)
        _ = cloud.save(RemoteRecord(value: old, modifiedAt: Date(timeIntervalSince1970: 1_900_000_100),
                                    systemFields: cloud.records[name]?.systemFields))
        fresh.sync()
        #expect(fresh.state.tab(tab.id)?.folderID == nil)
        #expect(fresh.state.tab(tab.id)?.order == 5)
    }

    @Test func anOlderBuildsPayloadReadsWithoutTheNewFields() throws {
        let payload = Data("""
            {"id":"\(UUID().uuidString)","url":"https:\\/\\/a.com","title":"A","tier":"pinned",
             "spaceID":"\(UUID().uuidString)","order":2}
            """.utf8)
        guard case .tab(let tab) = try SyncValue(kind: .tab, payload: payload) else { Issue.record("not a tab"); return }
        #expect(tab.folderID == nil)
        #expect(tab.customTitle == nil)
        #expect(tab.isFromOlderBuild)

        // This build always writes the keys, even empty, so its own payloads never look old.
        let mine = pinned("https://b.com", in: UUID())
        guard case .tab(let back) = try SyncValue(kind: .tab, payload: SyncValue.tab(mine).payload()) else { return }
        #expect(!back.isFromOlderBuild)
        #expect(back == mine)
    }

    @Test func anOlderBuildReadsThisBuildsTabPayload() throws {
        /// SyncedTab as builds before folders decode it.
        struct OlderTab: Decodable {
            var id: UUID
            var url: URL
            var title: String
            var tier: String
            var spaceID: UUID?
            var order: Int
            var tileHex: UInt32?
            var glyph: String?
        }
        var tab = pinned("https://a.com", in: UUID(), order: 3, folder: UUID())
        tab.customTitle = "Mine"
        let old = try JSONDecoder().decode(OlderTab.self, from: SyncValue.tab(tab).payload())
        #expect(old.id == tab.id)
        #expect(old.order == 3)
    }

    @Test func aKindThisBuildDoesntKnowIsIgnored() throws {
        let mac = FakeDevice("Mac", cloud: cloud, spaces: [space("Work")])
        mac.coordinator.localStateChanged(mac.state)
        mac.sync()

        // A later build's record never becomes a SyncID, so its delete can't touch anything here.
        #expect(SyncID(recordName: "Bookmark.x") == nil)
        let record = CKRecord(recordType: "Bookmark", recordID: CKRecord.ID(recordName: "Bookmark.x", zoneID: CloudKitRecordCoding.zoneID))
        #expect(CloudKitRecordCoding.remote(from: record) == nil)

        // A ledger written by a later build, before going back to this one, still loads.
        let data = try JSONEncoder().encode(mac.coordinator.ledger)
        var json = try #require(try JSONSerialization.jsonObject(with: data) as? [String: Any])
        var entries = try #require(json["entries"] as? [String: Any])
        var alien = try #require(entries.values.first as? [String: Any])
        alien["value"] = ["bookmark": ["_0": ["id": UUID().uuidString]]]
        entries["Bookmark.x"] = alien
        json["entries"] = entries
        let ledger = try JSONDecoder().decode(SyncLedger.self, from: JSONSerialization.data(withJSONObject: json))
        #expect(ledger == mac.coordinator.ledger)
    }

    @Test func aFolderRecordRoundTripsThroughCloudKit() throws {
        let value = SyncValue.folder(SyncedFolder(id: UUID(), name: "Treks", spaceID: UUID(), parentID: UUID(),
                                                  beforeTabID: UUID(), order: 2))
        let record = try CloudKitRecordCoding.record(for: RemoteRecord(value: value, modifiedAt: .now, systemFields: nil))
        #expect(record.recordType == "Folder")
        #expect(CloudKitRecordCoding.remote(from: record)?.value == value)

        var tab = pinned("https://a.com", in: UUID(), folder: UUID())
        tab.customTitle = "Mine"
        let tabRecord = try CloudKitRecordCoding.record(for: RemoteRecord(value: .tab(tab), modifiedAt: .now, systemFields: nil))
        guard case .tab(let back) = CloudKitRecordCoding.remote(from: tabRecord)?.value else { Issue.record("no tab"); return }
        #expect(back.folderID == tab.folderID)
        #expect(back.customTitle == "Mine")
    }

    @Test func foldersSurviveARelaunch() throws {
        let work = space("Work")
        let mac = FakeDevice("Mac", cloud: cloud, spaces: [work], folders: [folder("Trips", in: work.id)])
        mac.coordinator.localStateChanged(mac.state)
        mac.sync()
        let ledger = try JSONDecoder().decode(SyncLedger.self, from: JSONEncoder().encode(mac.coordinator.ledger))
        #expect(ledger == mac.coordinator.ledger)
        #expect(SyncCoordinator(deviceID: mac.id, ledger: ledger).folders == mac.state.folders)
    }
}

private func uuidOrder(_ a: UUID, _ b: UUID) -> Bool { a.uuidString < b.uuidString }

private extension Array where Element == SyncedFolder {
    var sortedByID: [SyncedFolder] { sorted { $0.id.uuidString < $1.id.uuidString } }
}

extension LocalState {
    func folder(_ id: UUID) -> SyncedFolder? { folders.first { $0.id == id } }
    func tab(_ id: UUID) -> SyncedTab? { tabs.first { $0.id == id } }

    mutating func updateFolder(_ id: UUID, _ change: (inout SyncedFolder) -> Void) {
        guard let i = folders.firstIndex(where: { $0.id == id }) else { return }
        change(&folders[i])
    }

    mutating func updateTab(_ id: UUID, _ change: (inout SyncedTab) -> Void) {
        guard let i = tabs.firstIndex(where: { $0.id == id }) else { return }
        change(&tabs[i])
    }
}

extension FakeDevice {
    /// The addresses filed in a folder, or at the top of Pinned for nil, in order.
    func addresses(in folderID: UUID?) -> [String] {
        state.tabs.filter { $0.tier == .pinned && $0.folderID == folderID }
            .sorted { ($0.order, $0.id.uuidString) < ($1.order, $1.id.uuidString) }
            .map(\.url.absoluteString)
    }
}
