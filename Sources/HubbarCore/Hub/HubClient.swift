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

    /// The account's quota windows, or an empty list when hubbar cannot read this provider's quota.
    public func quota(for account: Account) async throws -> [QuotaWindow] {
        guard let probe = UsageProbe.for(account.provider) else { return [] }
        let (data, response) = try await send(api.usageRequest(probe, account: account.id))
        return try api.decodeUsage(probe, data: data, response: response)
    }

    private func send(_ request: URLRequest) async throws -> (Data, HTTPURLResponse) {
        let (data, response) = try await session.data(for: request)
        guard let http = response as? HTTPURLResponse else { throw HubError.malformed("Not an HTTP response") }
        return (data, http)
    }
}
