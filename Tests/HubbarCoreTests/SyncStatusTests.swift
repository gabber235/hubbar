import Foundation
@testable import HubbarCore
@testable import HubbarUI
import Testing

struct SyncStatusTests {
    let start = date("2026-12-01T09:00:00Z")

    @Test func aHealthySyncRunsEveryFiveMinutes() {
        var status = SyncStatus()
        status.began()
        #expect(status.syncing)
        #expect(status.succeeded(at: start) == 300)
        #expect(status.phase == .waiting(until: start.addingTimeInterval(300)))
        #expect(status.lastSuccess == start)
        #expect(!status.warns)
    }

    @Test func failuresRetrySoonerAndBackOff() {
        var status = SyncStatus()
        let delays = (0..<6).map { _ in status.failed(.other("The request timed out."), at: start) }
        #expect(delays == [30, 60, 120, 240, 300, 300])
        #expect(status.phase == .waiting(until: start.addingTimeInterval(300)))
        #expect(status.streak?.count == 6)
    }

    @Test func oneFailureStaysQuietTwoInARowWarn() {
        var status = SyncStatus()
        status.failed(.other("The request timed out."), at: start)
        #expect(!status.warns)
        #expect(status.problem == nil)
        status.failed(.other("The request timed out."), at: start)
        #expect(status.warns)
        #expect(status.problem == "Usage Keeper: The request timed out.")
    }

    @Test func aSuccessClearsTheStreakAndResetsTheBackoff() {
        var status = SyncStatus()
        status.failed(.other("x"), at: start)
        status.failed(.other("x"), at: start)
        status.succeeded(at: start)
        #expect(status.streak == nil)
        #expect(!status.warns)
        #expect(status.failed(.other("x"), at: start) == 30)
    }

    @Test func aRefusedPasswordWarnsAtOnceAndRetriesAtTheNormalPace() {
        var status = SyncStatus()
        #expect(status.failed(.refused, at: start) == 300)
        #expect(status.problem == "Usage Keeper refused the password.")
    }

    @Test func aCancelledSyncKeepsWhatWasKnown() {
        var status = SyncStatus()
        status.failed(.other("x"), at: start)
        status.began()
        status.cancelled()
        #expect(status.phase == .pending)
        #expect(status.streak?.count == 1)
        #expect(status.lastSuccess == nil)
    }
}
