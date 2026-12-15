import Foundation
import Testing
@testable import SpineSync

/// History removed by hand. The coordinator has no removal of its own: a visit the device's state
/// no longer holds is a record delete, and a page with fewer visit times is a changed record.
/// These pin that road, and the cases where another device sends a removed visit back, which the
/// app answers by dropping it from its state again (History.replace) and saying so here.
@MainActor
struct HistoryRemovalTests {
    let cloud = FakeCloud()
    let work = space("Work")
    let morning = Date(timeIntervalSince1970: 1_800_000_000)
    var noon: Date { morning.addingTimeInterval(4 * 3600) }
    var evening: Date { morning.addingTimeInterval(9 * 3600) }

    /// Two devices that both hold the same history.
    private func pair(_ visits: [SyncedVisit]) -> (mac: FakeDevice, phone: FakeDevice) {
        let mac = FakeDevice("Mac", cloud: cloud, spaces: [work], visits: visits)
        let phone = FakeDevice("Phone", cloud: cloud)
        mac.coordinator.localStateChanged(mac.state)
        mac.sync()
        phone.sync()
        heardItself(mac)
        return (mac, phone)
    }

    /// The fake server hands a device its own saves back on its next fetch. CloudKit doesn't, so
    /// a test that goes on to change a record reads them off first.
    private func heardItself(_ device: FakeDevice) {
        device.transport.fetch()
    }

    /// What the app does after it adopts merged history: visits it removed by hand drop out of its
    /// state again, and the coordinator hears the state.
    private func dropAgain(on device: FakeDevice, _ isRemoved: (Date) -> Bool) {
        device.edit { state in
            state.visits = state.visits.compactMap { visit in
                var kept = visit
                kept.recentVisits = visit.recentVisits.filter { !isRemoved($0) }
                guard let last = kept.recentVisits.last else { return nil }
                kept.visitCount = max(kept.recentVisits.count, visit.visitCount - (visit.recentVisits.count - kept.recentVisits.count))
                kept.lastVisitedAt = last
                return kept
            }
        }
    }

    @Test func aRemovedPageLeavesEveryDevice() {
        let (mac, phone) = pair([visit("https://a.com", in: work.id, at: [morning]),
                                 visit("https://b.com", in: work.id, at: [noon])])
        #expect(phone.state.visits.count == 2)

        mac.edit { $0.visits.removeAll { $0.url.host() == "a.com" } }
        mac.sync()
        #expect(cloud.values(of: .visit).count == 1)
        phone.sync()
        #expect(phone.state.visits.map(\.url.absoluteString) == ["https://b.com"])

        // And it stays gone here through later rounds.
        mac.sync()
        phone.sync()
        mac.sync()
        #expect(mac.state.visits.map(\.url.absoluteString) == ["https://b.com"])
        #expect(!mac.coordinator.hasPendingChanges)
    }

    @Test func clearedHistoryLeavesEveryDevice() {
        let (mac, phone) = pair((0..<40).map { visit("https://site\($0).com", in: work.id, at: [morning.addingTimeInterval(Double($0))]) })
        #expect(phone.state.visits.count == 40)
        mac.edit { $0.visits = [] }
        mac.sync()
        phone.sync()
        #expect(cloud.values(of: .visit).isEmpty)
        #expect(phone.state.visits.isEmpty)
        // A page visited again starts over as a new record.
        phone.edit { $0.visits = [visit("https://site3.com", in: self.work.id, at: [self.evening])] }
        phone.sync()
        mac.sync()
        #expect(mac.state.visits.map(\.visitCount) == [1])
        #expect(mac.state.visits.first?.recentVisits == [evening])
    }

    @Test func aRemovedVisitTimeLeavesTheOtherDevice() {
        let (mac, phone) = pair([visit("https://a.com", in: work.id, at: [morning, noon, evening])])
        // The noon visit goes; the page keeps the other two.
        mac.edit { state in
            state.visits[0].recentVisits = [self.morning, self.evening]
            state.visits[0].visitCount = 2
        }
        mac.sync()
        phone.sync()
        #expect(phone.state.visits.first?.recentVisits == [morning, evening])
        #expect(phone.state.visits.first?.visitCount == 2)
        mac.sync()
        #expect(mac.state.visits.first?.recentVisits == [morning, evening])
    }

    /// The phone visited the page again and hasn't heard of the removal. Its save puts the page
    /// back in iCloud whole. The Mac drops it again, and that takes it off the phone.
    @Test func aPageSentBackByAnotherDeviceIsRemovedAgain() {
        let (mac, phone) = pair([visit("https://a.com", in: work.id, at: [morning])])
        mac.edit { $0.visits = [] }
        mac.sync()
        #expect(cloud.values(of: .visit).isEmpty)

        // Sent before it fetches, as a device back from a tunnel can.
        phone.edit { state in
            state.visits[0].recentVisits = [self.morning, self.noon]
            state.visits[0].visitCount = 2
            state.visits[0].lastVisitedAt = self.noon
        }
        phone.transport.send()
        #expect(cloud.values(of: .visit).count == 1)

        // The merge alone hands it back to the Mac.
        mac.sync()
        #expect(mac.state.visits.first?.recentVisits == [morning, noon])

        // The Mac removed everything up to its clear, so both visits go again.
        dropAgain(on: mac) { $0 <= self.evening }
        #expect(mac.state.visits.isEmpty)
        mac.sync()
        #expect(cloud.values(of: .visit).isEmpty)
        phone.sync()
        #expect(phone.state.visits.isEmpty)
        #expect(!mac.coordinator.hasPendingChanges)
        #expect(!phone.coordinator.hasPendingChanges)
    }

    /// The same, but the phone's new visit came after the removal: that one stays, on both.
    @Test func aLaterVisitSurvivesWhatWasRemoved() {
        let (mac, phone) = pair([visit("https://a.com", in: work.id, at: [morning])])
        mac.edit { $0.visits = [] }
        mac.sync()
        phone.edit { state in
            state.visits[0].recentVisits = [self.morning, self.evening]
            state.visits[0].visitCount = 2
            state.visits[0].lastVisitedAt = self.evening
        }
        phone.transport.send()
        mac.sync()
        dropAgain(on: mac) { $0 <= self.noon }
        mac.sync()
        phone.sync()
        #expect(mac.state.visits.first?.recentVisits == [evening])
        #expect(phone.state.visits.first?.recentVisits == [evening])
        #expect(phone.state.visits.first?.visitCount == 1)
    }

    /// A removal still waiting to go up when the other device's change to that page arrives.
    @Test func aRemovalWaitingToSendOutlastsAChangeFromAnotherDevice() {
        let (mac, phone) = pair([visit("https://a.com", in: work.id, at: [morning])])
        // Removed on the Mac, not yet sent.
        mac.edit { $0.visits = [] }
        #expect(mac.transport.pendingDeletes.count == 1)
        // Meanwhile the phone counts another visit and syncs.
        phone.edit { state in
            state.visits[0].recentVisits = [self.morning, self.noon]
            state.visits[0].visitCount = 2
            state.visits[0].lastVisitedAt = self.noon
        }
        phone.sync()

        // The fetch brings the phone's copy back into the Mac's ledger and state.
        mac.transport.fetch()
        #expect(mac.state.visits.count == 1)
        dropAgain(on: mac) { $0 <= self.evening }
        mac.sync()
        #expect(cloud.values(of: .visit).isEmpty)
        phone.sync()
        #expect(phone.state.visits.isEmpty)
        #expect(mac.state.visits.isEmpty)
        #expect(!mac.coordinator.hasPendingChanges)
    }

    /// Both devices changed the page: one removed a visit time, the other added one. The merge
    /// unions the times, so the removed one comes back until the Mac drops it again.
    @Test func aRemovedVisitTimeOutlastsAMergeWithAnotherDevice() {
        let (mac, phone) = pair([visit("https://a.com", in: work.id, at: [morning, noon])])
        mac.edit { state in
            state.visits[0].recentVisits = [self.morning]
            state.visits[0].visitCount = 1
            state.visits[0].lastVisitedAt = self.morning
        }
        phone.edit { state in
            state.visits[0].recentVisits = [self.morning, self.noon, self.evening]
            state.visits[0].visitCount = 3
            state.visits[0].lastVisitedAt = self.evening
        }
        phone.sync()
        mac.sync()
        // Merged: the noon visit is back.
        #expect(mac.state.visits.first?.recentVisits == [morning, noon, evening])
        heardItself(mac)

        dropAgain(on: mac) { $0 == self.noon }
        mac.sync()
        phone.sync()
        mac.sync()
        #expect(mac.state.visits.first?.recentVisits == [morning, evening])
        #expect(phone.state.visits.first?.recentVisits == [morning, evening])
        #expect(phone.state.visits.first?.visitCount == 2)
        #expect(!mac.coordinator.hasPendingChanges)
        #expect(!phone.coordinator.hasPendingChanges)
    }
}
