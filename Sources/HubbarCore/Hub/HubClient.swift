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

    /// The account's quota windows, or none when hubbar cannot read this provider's quota. The plan
    /// is looked up too unless `knownPlan` already holds it; failing to read it keeps the windows.
    public func usage(for account: Account, knownPlan: String?) async throws -> AccountUsage {
        guard let probe = UsageProbe.for(account.provider) else { return AccountUsage(windows: []) }
        let (data, response) = try await send(api.usageRequest(probe, account: account.id))
        var usage = try api.decodeUsage(probe, data: data, response: response)
        if usage.plan == nil {
            usage.plan = knownPlan
        }
        if usage.plan == nil, let request = api.planRequest(probe, account: account.id),
           let (data, response) = try? await send(request) {
            usage.plan = try? api.decodePlan(probe, data: data, response: response)
        }
        return usage
    }

    private func send(_ request: URLRequest) async throws -> (Data, HTTPURLResponse) {
        let (data, response) = try await session.data(for: request)
        guard let http = response as? HTTPURLResponse else { throw HubError.malformed("Not an HTTP response") }
        return (data, http)
    }
}
