import Foundation

/// Sends `HubAPI` requests over the network.
public struct HubClient: Sendable {
    public let api: HubAPI
    let transport: Transport

    public init(api: HubAPI, transport: @escaping Transport = URLSession.shared.transport) {
        self.api = api
        self.transport = transport
    }

    public func snapshot() async throws -> HubSnapshot {
        let (data, response) = try await transport(api.accountsRequest())
        return try api.decodeAccounts(data, response: response)
    }

    /// The account's limits, or none when hubbar cannot read this provider's quota, with the plan
    /// and saved resets when the same answer says them. When saved resets expire takes a second
    /// question; without an answer to it that stays unknown.
    public func usage(for account: Account, now: Date) async throws -> AccountUsage {
        guard let probe = UsageProbe.for(account.provider) else { return AccountUsage(windows: []) }
        let (data, response) = try await transport(api.usageRequest(probe, account: account.id))
        var usage = try api.decodeUsage(probe, data: data, response: response)
        if let saved = usage.savedResets, saved.count > 0, let request = api.savedResetsRequest(probe, account: account.id),
           let (data, response) = try? await transport(request) {
            usage.savedResets?.soonestExpiry = try? api.decodeSoonestExpiry(probe, data: data, response: response, now: now)
        }
        return usage
    }

    /// The account's plan, for providers whose usage answer does not say it; nil for the others.
    public func plan(for account: Account) async throws -> String? {
        guard let probe = UsageProbe.for(account.provider), let request = api.planRequest(probe, account: account.id) else { return nil }
        let (data, response) = try await transport(request)
        return try api.decodePlan(probe, data: data, response: response)
    }
}
