import Foundation

/// Sends one HTTP request and returns its answer, whatever the status. Every client takes one, so
/// tests answer requests without a network.
public typealias Transport = @Sendable (URLRequest) async throws -> (Data, HTTPURLResponse)

extension URLSession {
    /// This session as a `Transport`.
    public var transport: Transport {
        { request in
            let (data, response) = try await self.data(for: request, delegate: KeepsKeysHome())
            guard let http = response as? HTTPURLResponse else { throw HubError.malformed("Not an HTTP response") }
            return (data, http)
        }
    }
}

/// A server can point to another one, but not hand it the key it was sent.
final class KeepsKeysHome: NSObject, URLSessionTaskDelegate {
    func urlSession(_: URLSession, task: URLSessionTask, willPerformHTTPRedirection _: HTTPURLResponse, newRequest request: URLRequest) async -> URLRequest? {
        Self.next(request, from: task.originalRequest?.url)
    }

    /// The request to follow a redirect with. Another address gets no headers of the first request, and
    /// nothing at all when there is something to send along. The same host on https is no other address.
    static func next(_ request: URLRequest, from first: URL?) -> URLRequest? {
        guard let first, let url = request.url, let to = KeyAddress(url) else { return nil }
        var secured = URLComponents(url: first, resolvingAgainstBaseURL: false)
        if secured?.scheme == "http", secured?.port == nil { secured?.scheme = "https" }
        guard to != KeyAddress(first), to != secured?.url.flatMap(KeyAddress.init) else { return request }
        guard request.httpBody == nil, request.httpBodyStream == nil else { return nil }
        var bare = URLRequest(url: url, timeoutInterval: request.timeoutInterval)
        bare.httpMethod = request.httpMethod
        return bare
    }
}
