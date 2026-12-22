import AppKit
import Foundation
@testable import HubbarCore
@testable import HubbarUI
import SwiftUI
import Testing

@MainActor
struct SyncStatusViewTests {
    let now = date("2026-11-28T08:31:00Z")
    let locale = Locale(identifier: "en_GB")
    let utc = TimeZone(identifier: "UTC")!

    @Test func timesReadAsAClockTimeAndHowFarAway() {
        // Whether the hour has a leading zero is up to the system's locale data.
        let time = SyncStatusSection.time(now, locale: locale, timeZone: utc)
        #expect(["8:31", "08:31"].contains(time))
        let earlier = SyncStatusSection.time(now.addingTimeInterval(-160), locale: locale, timeZone: utc)
        #expect(SyncStatusSection.moment(now.addingTimeInterval(-160), now: now, locale: locale, timeZone: utc) == "\(earlier) (2 min ago)")
        #expect(SyncStatusSection.moment(now.addingTimeInterval(40), now: now, locale: locale, timeZone: utc) == "\(time) (in 40 sec)")
    }

    @Test func thePaceLineFollowsTheInterval() {
        var status = SyncStatus()
        #expect(SyncStatusSection.pace(status) == "Syncs every 5 minutes.")
        status.failed(.other("x"), at: now)
        #expect(SyncStatusSection.pace(status) == "Retries sooner after a failure, then every 5 minutes.")
    }
}
