import Foundation
import Testing
@testable import HubbarCore

struct SourceAggregatorTests {
    let t1 = date("2026-12-05T10:00:00Z")
    let t2 = date("2026-12-05T10:05:00Z")

    @Test func combinesMultipleSourcesTracksCrossSourceBusyAndPreservesOnFailure() {
        var agg = SourceAggregator()
        let claude = Account(id: AccountID(rawValue: "a"), provider: .claude, label: "a@example.com", status: .active, requestsServed: 10, recentRequests: [2], sourceID: "hub")
        let gemini = Account(id: AccountID(rawValue: "antigravity:gemini"), provider: .antigravity, label: "Gemini Models", status: .active, requestsServed: 0, recentRequests: [], sourceID: "antigravity")

        agg.observe(SourceSnapshot(
            sourceID: "hub",
            observedAt: t1,
            accounts: [claude],
            quotas: [claude.id: [QuotaWindow(length: .weekly, usedPercent: 20, resetsAt: t1.addingTimeInterval(86_400))]],
            plans: [claude.id: "Max 20x"],
            activeAccounts: [claude.id]
        ))
        #expect(agg.busy == claude.id)

        agg.observe(SourceSnapshot(
            sourceID: "antigravity",
            observedAt: t2,
            accounts: [gemini],
            quotas: [gemini.id: [QuotaWindow(length: .weekly, usedPercent: 5, resetsAt: t2.addingTimeInterval(86_400))]],
            plans: [gemini.id: "Antigravity"],
            activeAccounts: [gemini.id]
        ))
        #expect(agg.busy == gemini.id)
        #expect(agg.orderedAccounts.map(\.id) == [gemini.id, claude.id])
        #expect(agg.plans[gemini.id] == "Antigravity")
        #expect(agg.plans[claude.id] == "Max 20x")

        // A transient error on Antigravity keeps its last known accounts visible.
        agg.setHealth(.failed("timeout"), for: "antigravity")
        #expect(agg.health["antigravity"]?.errorMessage == "timeout")
        #expect(agg.orderedAccounts.count == 2)

        // Removing the source drops its accounts and shifts busy to the remaining account.
        agg.remove(sourceID: "antigravity")
        #expect(agg.orderedAccounts.map(\.id) == [claude.id])
        #expect(agg.busy == claude.id)
    }

    @Test func configResolvesLegacyHubAndRoundTripsSources() throws {
        let legacy = Config(hub: .init(url: URL(string: "https://hub.example.net")!), usageKeeper: .init(url: URL(string: "https://keeper.example.net")!))
        #expect(legacy.resolvedSources.count == 1)
        #expect(legacy.resolvedSources[0].kind == .cliProxy)
        #expect(legacy.resolvedSources[0].url?.absoluteString == "https://hub.example.net")
        #expect(legacy.resolvedSources[0].usageKeeperURL?.absoluteString == "https://keeper.example.net")

        let modern = Config(sources: [
            .cliProxy(id: "hub", url: URL(string: "https://hub.example.net")!),
            .antigravity(id: "antigravity", cliPath: "/opt/homebrew/bin/agy", pollSeconds: 90),
            SourceConfig(id: "future", kind: .init(rawValue: "customProvider"), name: "Custom", options: ["foo": "bar"]),
        ])
        let data = try JSONEncoder().encode(modern)
        let decoded = try JSONDecoder().decode(Config.self, from: data)
        #expect(decoded == modern)
        #expect(decoded.resolvedSources.count == 3)
        #expect(decoded.resolvedSources[1].cliPath == "/opt/homebrew/bin/agy")
        #expect(decoded.resolvedSources[1].pollSeconds == 90)
        #expect(decoded.resolvedSources[2].displayName == "Custom")
    }

    @Test func returnsBusyBackToSameCLIProxyAccountAfterAntigravityActivity() {
        var activity = Activity()
        var agg = SourceAggregator()
        let a = AccountID(rawValue: "a")
        let agy = AccountID(rawValue: "antigravity:gemini")

        let hub1 = HubSnapshot(observedAt: t1, accounts: [
            Account(id: a, provider: .claude, label: "a", status: .active, requestsServed: 10, recentRequests: [2], sourceID: "hub"),
        ])
        activity.observe(hub1)
        agg.observe(SourceSnapshot(sourceID: "hub", observedAt: t1, accounts: activity.ordered, quotas: [:], plans: [:], activeAccounts: activity.lastGrown))
        #expect(agg.busy == a)

        // Antigravity becomes busy.
        agg.observe(SourceSnapshot(
            sourceID: "antigravity",
            observedAt: t2,
            accounts: [Account(id: agy, provider: .antigravity, label: "Gemini", status: .active, requestsServed: 0, recentRequests: [], sourceID: "antigravity")],
            quotas: [:],
            plans: [:],
            activeAccounts: [agy]
        ))
        #expect(agg.busy == agy)

        // Same CLIProxy account A serves another request -> lastGrown contains A -> aggregator returns to A.
        let hub2 = HubSnapshot(observedAt: t2.addingTimeInterval(30), accounts: [
            Account(id: a, provider: .claude, label: "a", status: .active, requestsServed: 11, recentRequests: [3], sourceID: "hub"),
        ])
        activity.observe(hub2)
        #expect(activity.lastGrown == [a])
        agg.observe(SourceSnapshot(sourceID: "hub", observedAt: t2.addingTimeInterval(30), accounts: activity.ordered, quotas: [:], plans: [:], activeAccounts: activity.lastGrown))
        #expect(agg.busy == a)
    }
}
