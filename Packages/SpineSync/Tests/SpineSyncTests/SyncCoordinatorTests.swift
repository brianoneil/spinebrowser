import CloudKit
import Foundation
import Testing
@testable import SpineSync

@MainActor
struct SyncCoordinatorTests {
    let cloud = FakeCloud()

    @Test func spaceAndPinnedTabReachTheOtherDevice() {
        let work = space("Work", "🗂️")
        let mac = FakeDevice("Mac", cloud: cloud, spaces: [work], tabs: [pinned("https://notion.so", in: work.id)])
        let phone = FakeDevice("Phone", cloud: cloud)
        mac.coordinator.localStateChanged(mac.state)
        mac.sync()
        phone.sync()
        #expect(phone.state.spaces == [work])
        #expect(phone.state.tabs.map(\.url.absoluteString) == ["https://notion.so"])
    }

    @Test func nothingGoesUpBeforeTheFirstFetch() {
        let mac = FakeDevice("Mac", cloud: cloud, spaces: [space("Work")])
        mac.coordinator.localStateChanged(mac.state)
        #expect(mac.transport.pendingSaves.isEmpty)
        #expect(cloud.records.isEmpty)
        mac.sync()
        #expect(cloud.values(of: .space).count == 1)
    }

    @Test func anUnchangedStateSendsNothing() {
        let work = space("Work")
        let mac = FakeDevice("Mac", cloud: cloud, spaces: [work], visits: [visit("https://a.com", in: work.id, at: [.now])])
        mac.coordinator.localStateChanged(mac.state)
        mac.sync()
        let saves = cloud.saveCount
        // Values that came back from the server compare equal to what the device has.
        mac.coordinator.localStateChanged(mac.state)
        mac.sync()
        #expect(cloud.saveCount == saves)
        #expect(!mac.coordinator.hasPendingChanges)
    }

    @Test func laterRenameWinsOnBothDevices() {
        let work = space("Work")
        let mac = FakeDevice("Mac", cloud: cloud, spaces: [work])
        let phone = FakeDevice("Phone", cloud: cloud)
        mac.coordinator.localStateChanged(mac.state)
        mac.sync()
        phone.sync()

        // Both rename while apart. The phone's comes later.
        mac.clock = Date(timeIntervalSince1970: 1_900_000_000)
        mac.edit { $0.spaces[0].name = "Studio" }
        phone.clock = Date(timeIntervalSince1970: 1_900_000_100)
        phone.edit { $0.spaces[0].name = "Office" }

        mac.sync()
        // The phone's copy is now behind the server's: its save is refused, merged, and goes again.
        phone.sync()
        mac.sync()
        #expect(mac.state.spaces.map(\.name) == ["Office"])
        #expect(phone.state.spaces.map(\.name) == ["Office"])
        #expect(cloud.values(of: .space) == [.space(phone.state.spaces[0])])
    }

    @Test func earlierEditLosesToTheServersNewerCopy() {
        let work = space("Work")
        let mac = FakeDevice("Mac", cloud: cloud, spaces: [work])
        let phone = FakeDevice("Phone", cloud: cloud)
        mac.coordinator.localStateChanged(mac.state)
        mac.sync()
        phone.sync()

        phone.clock = Date(timeIntervalSince1970: 1_900_000_000)
        phone.edit { $0.spaces[0].emoji = "🧪" }
        mac.clock = Date(timeIntervalSince1970: 1_900_000_100)
        mac.edit { $0.spaces[0].emoji = "🎨" }
        mac.sync()
        phone.sync()
        #expect(phone.state.spaces[0].emoji == "🎨")
        #expect(!phone.coordinator.hasPendingChanges)
    }

    @Test func deletesTravel() {
        let work = space("Work")
        let home = space("Home", "🏡", order: 1)
        let tab = pinned("https://github.com", in: work.id)
        let mac = FakeDevice("Mac", cloud: cloud, spaces: [work, home], tabs: [tab])
        let phone = FakeDevice("Phone", cloud: cloud)
        mac.coordinator.localStateChanged(mac.state)
        mac.sync()
        phone.sync()
        #expect(phone.state.tabs.count == 1)

        phone.edit {
            $0.tabs.removeAll()
            $0.spaces.removeAll { $0.id == home.id }
        }
        phone.sync()
        mac.sync()
        #expect(mac.state.tabs.isEmpty)
        #expect(mac.state.spaces == [work])
        #expect(cloud.values(of: .tab).isEmpty)
    }

    @Test func historyFromBothDevicesAdds() {
        let work = space("Work")
        let mac = FakeDevice("Mac", cloud: cloud, spaces: [work])
        mac.coordinator.localStateChanged(mac.state)
        mac.sync()
        let phone = FakeDevice("Phone", cloud: cloud)
        phone.sync()

        let t = Date(timeIntervalSince1970: 1_900_000_000)
        mac.edit { $0.visits = [visit("https://news.ycombinator.com", in: work.id, at: [t, t + 60])] }
        phone.edit { $0.visits = [visit("https://news.ycombinator.com", in: work.id, at: [t + 30])] }
        mac.sync()
        phone.sync()
        mac.sync()

        for device in [mac, phone] {
            #expect(device.state.visits.count == 1)
            let merged = device.state.visits[0]
            #expect(merged.visitCount == 3)
            #expect(merged.recentVisits == [t, t + 30, t + 60])
            #expect(merged.lastVisitedAt == t + 60)
        }
    }

    @Test func eachDeviceSeesTheOthersOpenTabsNotItsOwn() {
        let mac = FakeDevice("Mac", cloud: cloud)
        let phone = FakeDevice("Phone", cloud: cloud)
        let open = RemoteTab(id: UUID(), url: URL(string: "https://kinfolk.com")!, title: "Kinfolk", spaceID: nil, lastActiveAt: .now)
        mac.edit { $0.device.tabs = [open] }
        mac.sync()
        phone.coordinator.localStateChanged(phone.state)
        phone.sync()
        mac.sync()

        #expect(phone.coordinator.otherDevices.map(\.tabs.name) == ["Mac"])
        #expect(phone.coordinator.otherDevices.first?.tabs.tabs == [open])
        #expect(mac.coordinator.otherDevices.map(\.tabs.name) == ["Phone"])

        // Closing every tab on the Mac empties its list; it doesn't delete the phone's.
        mac.edit { $0.device.tabs = [] }
        mac.sync()
        phone.sync()
        #expect(phone.coordinator.otherDevices.first?.tabs.tabs == [])
        #expect(cloud.values(of: .device).count == 2)
    }

    @Test func aSecondInstallsSeedFoldsIntoTheFirsts() {
        let macPersonal = space("Personal")
        let macTab = pinned("https://www.dwell.com", in: macPersonal.id)
        let mac = FakeDevice("Mac", cloud: cloud, spaces: [macPersonal], tabs: [macTab])
        mac.coordinator.localStateChanged(mac.state)
        mac.sync()

        // A new phone seeds the same Space and tab under its own ids, and has been browsing.
        let phonePersonal = space("Personal")
        let phoneTab = pinned("https://www.dwell.com", in: phonePersonal.id)
        let t = Date(timeIntervalSince1970: 1_900_000_000)
        let phone = FakeDevice(
            "Phone", cloud: cloud, spaces: [phonePersonal, space("Reading", "📚", order: 1)], tabs: [phoneTab],
            visits: [visit("https://are.na", in: phonePersonal.id, at: [t])]
        )
        phone.coordinator.localStateChanged(phone.state)
        phone.sync()
        mac.sync()

        let change = phone.changes.first { !$0.remappedSpaces.isEmpty }
        #expect(change?.remappedSpaces == [phonePersonal.id: macPersonal.id])
        #expect(phone.changes.contains { $0.remappedTabs == [phoneTab.id: macTab.id] })
        for device in [mac, phone] {
            #expect(device.state.spaces.map(\.name).sorted() == ["Personal", "Reading"])
            #expect(device.state.tabs.map(\.id) == [macTab.id])
            #expect(device.state.visits.map(\.spaceID) == [macPersonal.id])
        }
        #expect(cloud.values(of: .space).count == 2)
        #expect(cloud.values(of: .tab).count == 1)
    }

    @Test func aDeletedZoneUploadsAgain() {
        let mac = FakeDevice("Mac", cloud: cloud, spaces: [space("Work")])
        mac.coordinator.localStateChanged(mac.state)
        mac.sync()
        let fresh = FakeCloud()
        let again = FakeTransport(cloud: fresh, coordinator: mac.coordinator)
        mac.coordinator.zoneWasReset()
        again.sync()
        #expect(fresh.values(of: .space).count == 1)
    }

    @Test func theLedgerSurvivesARelaunch() throws {
        let work = space("Work")
        let mac = FakeDevice("Mac", cloud: cloud, spaces: [work], tabs: [pinned("https://a.com", in: work.id)])
        mac.coordinator.localStateChanged(mac.state)
        mac.sync()
        let data = try JSONEncoder().encode(mac.coordinator.ledger)
        let ledger = try JSONDecoder().decode(SyncLedger.self, from: data)
        #expect(ledger == mac.coordinator.ledger)
        let relaunched = SyncCoordinator(deviceID: mac.id, ledger: ledger)
        #expect(relaunched.spaces == [work])
        #expect(!relaunched.hasPendingChanges)
    }

    @Test func signingOutForgetsTheLedgerButNotTheDevice() {
        let mac = FakeDevice("Mac", cloud: cloud, spaces: [space("Work")])
        mac.coordinator.localStateChanged(mac.state)
        mac.sync()
        mac.coordinator.reset()
        #expect(mac.coordinator.ledger.entries.values.allSatisfy { $0.systemFields == nil && $0.needsSend })
        #expect(!mac.coordinator.ledger.hasFetchedOnce)
        #expect(mac.state.spaces.count == 1)
    }
}

@MainActor
struct CloudKitRecordTests {
    @Test func aRecordRoundTripsThroughCloudKit() throws {
        let tab = SyncValue.tab(SyncedTab(id: UUID(), url: URL(string: "https://vitsoe.com/us/620")!, title: "620 Chair",
                                          tier: .essential, spaceID: nil, order: 3, tileHex: 0x8E2C2C, glyph: "V"))
        let modifiedAt = Date(timeIntervalSince1970: 1_900_000_000.123)
        let record = try CloudKitRecordCoding.record(for: RemoteRecord(value: tab, modifiedAt: modifiedAt, systemFields: nil))
        #expect(record.recordType == "KeptTab")
        #expect(record.recordID.zoneID.zoneName == "Spine")
        #expect(record.encryptedValues[CloudKitRecordCoding.payloadKey] != nil)

        let back = try #require(CloudKitRecordCoding.remote(from: record))
        #expect(back.value == tab)
        #expect(back.modifiedAt == modifiedAt)

        // System fields carry the record's identity into the next save.
        let fields = try #require(back.systemFields)
        let restored = try #require(CloudKitRecordCoding.decodeSystemFields(fields))
        #expect(restored.recordID == record.recordID)
    }

    @Test func everyKindRoundTrips() throws {
        let spaceID = UUID()
        let values: [SyncValue] = [
            .space(SyncedSpace(id: spaceID, name: "Reading", emoji: "📚", binding: "ochre", order: 2)),
            .visit(SyncedVisit(url: URL(string: "https://en.wikipedia.org/wiki/Hinge")!, title: "Hinge", spaceID: spaceID,
                               visitCount: 4, firstVisitedAt: .now - 100, lastVisitedAt: .now, recentVisits: [.now - 100, .now])),
            .device(DeviceTabs(deviceID: UUID(), name: "Brian's Mac", platform: .mac, tabs: [
                RemoteTab(id: UUID(), url: URL(string: "https://noma.dk")!, title: "Noma", spaceID: spaceID, lastActiveAt: .now),
            ])),
        ]
        for value in values {
            let record = try CloudKitRecordCoding.record(for: RemoteRecord(value: value, modifiedAt: .now, systemFields: nil))
            #expect(CloudKitRecordCoding.remote(from: record)?.value == value)
        }
    }

    @Test func aRecordFromALaterBuildIsSkipped() {
        let record = CKRecord(recordType: "Bookmark", recordID: CKRecord.ID(recordName: "Bookmark.x", zoneID: CloudKitRecordCoding.zoneID))
        #expect(CloudKitRecordCoding.remote(from: record) == nil)
    }

    @Test func visitKeysFitInARecordName() {
        let long = URL(string: "https://example.com/" + String(repeating: "a", count: 400))!
        let id = SyncValue.visit(SyncedVisit(url: long, title: "", spaceID: UUID(), visitCount: 1,
                                             firstVisitedAt: .now, lastVisitedAt: .now, recentVisits: [.now])).id
        #expect(id.recordName.count < 255)
        #expect(SyncID(recordName: id.recordName) == id)
    }

    @Test func aDeviceListKeepsItsNewestTabs() {
        let tabs = (0..<150).map { i in
            RemoteTab(id: UUID(), url: URL(string: "https://e.com/\(i)")!, title: "", spaceID: nil,
                      lastActiveAt: Date(timeIntervalSince1970: Double(i)))
        }
        let device = DeviceTabs(deviceID: UUID(), name: "iPad", platform: .iPad, tabs: tabs)
        #expect(device.tabs.count == DeviceTabs.tabCap)
        #expect(device.tabs.first?.lastActiveAt == Date(timeIntervalSince1970: 149))
    }
}
