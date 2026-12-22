import Foundation
@testable import HubbarCore
@testable import HubbarUI
import Testing

@MainActor
struct WindowSelectionTests {
    let now = date("2026-12-06T00:30:00Z")

    @Test func lengthsHaveALongAndAShortName() {
        #expect(WindowLength.fiveHours.label == "5-hour")
        #expect(WindowLength.fiveHours.shortLabel == "5h")
        #expect(WindowLength.weekly.label == "Weekly")
        #expect(WindowLength.weekly.shortLabel == "7d")
        #expect(WindowLength.other(seconds: 30 * 86_400).label == "Monthly")
        #expect(WindowLength.other(seconds: 30 * 86_400).shortLabel == "30d")
        #expect(WindowLength.other(seconds: 86_400).label == "Daily")
        #expect(WindowLength.other(seconds: 86_400).shortLabel == "1d")
        #expect(WindowLength.other(seconds: 3 * 86_400).label == "3-day")
        #expect(WindowLength.other(seconds: 2 * 3600).label == "2-hour")
        #expect(WindowLength.other(seconds: 2 * 3600).shortLabel == "2h")
        #expect(WindowLength.other(seconds: 1800).label == "30m")
        #expect(WindowLength.other(seconds: 1800).shortLabel == "30m")
    }

    @Test func aSelectionPicksItsWindows() {
        let quotaWindows = [
            QuotaWindow(length: .fiveHours, usedPercent: 85, resetsAt: now.addingTimeInterval(2 * 3600)),
            QuotaWindow(length: .weekly, usedPercent: 25, resetsAt: now.addingTimeInterval(5 * 86_400)),
        ]
        #expect(WindowSelection.primary.resolve(from: quotaWindows).map(\.length) == [.weekly])
        #expect(WindowSelection.weekly.resolve(from: quotaWindows).map(\.length) == [.weekly])
        #expect(WindowSelection.short.resolve(from: quotaWindows).map(\.length) == [.fiveHours])
        #expect(WindowSelection.tightest.resolve(from: quotaWindows).map(\.length) == [.fiveHours])
        #expect(WindowSelection.all.resolve(from: quotaWindows).map(\.length) == [.fiveHours, .weekly])
        #expect(WindowSelection.all.resolve(from: [] as [QuotaWindow]).isEmpty)
        #expect(WindowSelection.all.resolve(from: [] as [PoolWindow]).isEmpty)
    }

    @Test func blocksReadTheWindowTheyAreSetTo() async throws {
        let a = Account(id: AccountID(rawValue: "agy:gemini"), provider: .antigravity, label: "Gemini Models", status: .active, requestsServed: 0, recentRequests: [], sourceID: "antigravity")
        let pool = Pool(id: "gemini", name: "Gemini", accounts: [a.id])
        let content = MenuContent(
            connection: .live,
            accounts: [a],
            busy: a.id,
            quotas: [
                a.id: [
                    QuotaWindow(length: .fiveHours, usedPercent: 45, resetsAt: now.addingTimeInterval(3 * 3600)),
                    QuotaWindow(length: .weekly, usedPercent: 12, resetsAt: now.addingTimeInterval(5 * 86_400)),
                ],
            ],
            now: now,
            pools: [pool],
            locale: Locale(identifier: "en_GB"),
            timeZone: TimeZone(identifier: "UTC")!
        )

        #expect(content.windows(for: pool, selection: .all).map(\.length) == [.fiveHours, .weekly])
        #expect(content.used(pool, window: .weekly) == 12)
        #expect(content.used(pool, window: .short) == 45)
        #expect(content.used(pool, window: .tightest) == 45)

        // Used / Left blocks respect window selection and render cleanly for both single and multi-window modes.
        let leftAll = Block(.used, about: .pool("gemini"), width: .wide, options: ["count": "down", "window": "all"])
        let leftShort = Block(.used, about: .pool("gemini"), width: .regular, options: ["count": "down", "window": "short"])
        let readingShort = leftShort.reading(content)
        #expect(readingShort?.title == "5h left")
        #expect(readingShort?.value == "55%")

        let poolsAll = Block(.used, about: .each(.budget), width: .wide, options: ["count": "down", "window": "all"])
        #expect(ListRow.text(poolsAll.uses(on: .menu)[0].readings(of: pool, content), nil) == "5h 55% · 7d 88%")

        try await draw(BlockStack(blocks: [leftAll, leftShort, poolsAll], content: content), 320, 500, says: ["5h left", "55%", "88%", "5h 55% · 7d 88%"])

        let barAll = Block(.used, about: .pool("gemini"), width: .regular, options: ["count": "down", "window": "all"])
        try await draw(MenuBarStrip(blocks: [barAll], content: content), 240, 24, says: ["55%", "88%"])
    }
}
