import Foundation
@testable import HubbarCore
import Testing

struct SyncStatusTests {
    let start = date("2026-12-01T09:00:00Z")

    @Test func aHealthySyncRunsEveryFiveMinutes() {
        var status = SyncStatus()
        status.began()
        #expect(status.syncing)
        #expect(status.succeeded(at: start) == 300)
        #expect(!status.syncing)
        #expect(status.lastSuccess == start)
        #expect(status.nextAttempt == start.addingTimeInterval(300))
        #expect(status.problem == nil)
    }

    @Test func failuresRetrySoonerAndBackOff() {
        var status = SyncStatus()
        let delays = (0..<6).map { _ in status.failed(.other("The request timed out."), at: start) }
        #expect(delays == [30, 60, 120, 240, 300, 300])
        #expect(status.nextAttempt == start.addingTimeInterval(300))
    }

    @Test func oneFailureStaysQuietTwoInARowWarn() {
        var status = SyncStatus()
        status.failed(.other("The request timed out."), at: start)
        #expect(status.problem == nil)
        #expect(status.failure == .other("The request timed out."))
        status.failed(.other("The request timed out."), at: start)
        #expect(status.problem == "Usage Keeper: The request timed out.")
    }

    @Test func aSuccessClearsTheFailureAndResetsTheBackoff() {
        var status = SyncStatus()
        status.failed(.other("x"), at: start)
        status.failed(.other("x"), at: start)
        status.succeeded(at: start)
        #expect(status.problem == nil)
        #expect(status.failure == nil)
        #expect(status.failuresInARow == 0)
        #expect(status.failed(.other("x"), at: start) == 30)
    }

    @Test func aRefusedPasswordWarnsAtOnceAndRetriesAtTheNormalPace() {
        var status = SyncStatus()
        #expect(status.failed(.refused, at: start) == 300)
        #expect(status.problem == "Usage Keeper refused the password.")
    }

    @Test func aCancelledSyncChangesNothingButTheSpinner() {
        var status = SyncStatus()
        status.failed(.other("x"), at: start)
        let before = status
        status.began()
        status.cancelled()
        #expect(!status.syncing)
        #expect(status.failuresInARow == before.failuresInARow)
        #expect(status.lastSuccess == nil)
    }
}
