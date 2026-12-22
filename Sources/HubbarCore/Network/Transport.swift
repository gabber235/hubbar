import Foundation

/// Sends one HTTP request and returns its answer, whatever the status. Every client takes one, so
/// tests answer requests without a network.
public typealias Transport = @Sendable (URLRequest) async throws -> (Data, HTTPURLResponse)

extension URLSession {
    /// This session as a `Transport`.
    public var transport: Transport {
        { request in
            let (data, response) = try await self.data(for: request)
            guard let http = response as? HTTPURLResponse else { throw HubError.malformed("Not an HTTP response") }
            return (data, http)
        }
    }
}
