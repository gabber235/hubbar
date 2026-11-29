import Foundation

/// Sends `HubAPI` requests over the network.
public struct HubClient: Sendable {
    public let api: HubAPI
    let session: URLSession

    public init(api: HubAPI, session: URLSession = .shared) {
        self.api = api
        self.session = session
    }

    public func snapshot() async throws -> HubSnapshot {
        let (data, response) = try await send(api.accountsRequest())
        return try api.decodeAccounts(data, response: response)
    }

    /// The account's quota windows, or none when hubbar cannot read this provider's quota, with
    /// the plan when the same answer says it.
    public func usage(for account: Account) async throws -> AccountUsage {
        guard let probe = UsageProbe.for(account.provider) else { return AccountUsage(windows: []) }
        let (data, response) = try await send(api.usageRequest(probe, account: account.id))
        return try api.decodeUsage(probe, data: data, response: response)
    }

    /// The account's plan, for providers whose usage answer does not say it; nil for the others.
    public func plan(for account: Account) async throws -> String? {
        guard let probe = UsageProbe.for(account.provider), let request = api.planRequest(probe, account: account.id) else { return nil }
        let (data, response) = try await send(request)
        return try api.decodePlan(probe, data: data, response: response)
    }

    private func send(_ request: URLRequest) async throws -> (Data, HTTPURLResponse) {
        let (data, response) = try await session.data(for: request)
        guard let http = response as? HTTPURLResponse else { throw HubError.malformed("Not an HTTP response") }
        return (data, http)
    }
}
