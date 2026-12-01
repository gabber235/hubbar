import AppKit
import Foundation
@testable import HubbarCore
@testable import HubbarUI
import SwiftUI
import Testing

/// Lays a view out offscreen, so it draws everything it shows for the state it was given.
@MainActor
func render(_ view: some View, size: CGSize) -> CGSize {
    let host = NSHostingView(rootView: view
        .environment(\.locale, Locale(identifier: "en_GB"))
        .environment(\.timeZone, TimeZone(identifier: "UTC")!))
    host.frame = CGRect(origin: .zero, size: size)
    host.layoutSubtreeIfNeeded()
    return host.fittingSize
}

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

    @Test func failuresReadAsSentences() {
        #expect(SyncStatus.Failure.refused.message == "Usage Keeper refused the password.")
        #expect(SyncStatus.Failure.other("The request timed out.").message == "The request timed out.")
    }

    @Test func everyStateDraws() {
        var healthy = SyncStatus()
        healthy.succeeded(at: now.addingTimeInterval(-160))
        var running = healthy
        running.began()
        var failing = SyncStatus()
        failing.failed(.other("The request timed out."), at: now)
        var cancelled = SyncStatus()
        cancelled.began()
        cancelled.cancelled()
        let heights = [healthy, running, failing, cancelled].map { status in
            render(Form { SyncStatusSection(status: status, localProblem: status == failing ? "Could not store a quota reading" : nil, now: now) {} }.formStyle(.grouped), size: CGSize(width: 460, height: 420)).height
        }
        #expect(heights.allSatisfy { $0 > 0 })
    }

    @Test func aMenuProblemDrawsAsALinkOrAsText() {
        var content = MenuContent(connection: .failed("The hub refused the management key."), accounts: [], busy: nil, quotas: [:], now: now)
        content.historyProblem = "Usage Keeper: The request timed out."
        let plain = MenuContent(connection: .live, accounts: [], busy: nil, quotas: [:], now: now)
        let linked = render(MenuView(content: content) {}, size: CGSize(width: 320, height: 300))
        let text = render(MenuView(content: content), size: CGSize(width: 320, height: 300))
        let none = render(MenuView(content: plain), size: CGSize(width: 320, height: 300))
        // The link adds a chevron beside each problem, never a line of its own.
        #expect(linked.height == text.height)
        #expect(text.height > none.height)
    }
}
