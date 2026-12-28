import Foundation

/// HTTP client for a remote or local `hubbar-node` machine telemetry agent.
public struct MachineClient: Sendable {
    public let baseURL: URL
    public let token: String?
    private let transport: Transport

    public init(baseURL: URL, token: String? = nil, transport: @escaping Transport = URLSession.shared.transport) {
        self.baseURL = baseURL
        self.token = token?.trimmingCharacters(in: .whitespacesAndNewlines)
        self.transport = transport
    }

    public func snapshotRequest() -> URLRequest {
        request(path: "/v1/snapshot")
    }

    public func historyRequest(hours: Double = 24, maxPoints: Int = 180) -> URLRequest {
        let base = baseURL.appending(path: "v1/history")
        var url = base
        if var components = URLComponents(url: base, resolvingAgainstBaseURL: false) {
            components.queryItems = [
                URLQueryItem(name: "hours", value: String(hours)),
                URLQueryItem(name: "max_points", value: String(maxPoints)),
            ]
            if let built = components.url {
                url = built
            }
        }
        var req = URLRequest(url: url)
        req.timeoutInterval = 8
        applyAuth(&req)
        return req
    }

    public func snapshot() async throws -> MachineSnapshot {
        let (data, response) = try await transport(snapshotRequest())
        return try decodeSnapshot(data, response: response)
    }

    public func history(hours: Double = 24, maxPoints: Int = 180) async throws -> [MachineSample] {
        let (data, response) = try await transport(historyRequest(hours: hours, maxPoints: maxPoints))
        return try decodeHistory(data, response: response)
    }

    /// The runs that began after `since`, without those that ended before `changed`, and what waits
    /// now. Throws where no T3 Code is, or a `hubbar-node` from before it could tell: that is no answer, not an empty one.
    func runs(since: Date, changed: Date?) async throws -> (runs: [WorkRun], waiting: [WaitingThread]) {
        var request = request(path: "/v1/runs")
        request.url?.append(queryItems: [URLQueryItem(name: "since", value: since.formatted(.iso8601))] + (changed.map { [URLQueryItem(name: "changed", value: $0.formatted(.iso8601))] } ?? []))
        let (data, response) = try await transport(request)
        try checkHTTP(response)
        do {
            let told = try JSONDecoder().decode(RunsWire.self, from: data)
            return (told.runs.compactMap(\.run), (told.waiting ?? []).compactMap(\.waiting))
        } catch { throw HubError.malformed(error.localizedDescription) }
    }

    public func decodeSnapshot(_ data: Data, response: HTTPURLResponse) throws -> MachineSnapshot {
        try checkHTTP(response)
        let decoder = Self.makeDecoder()
        do {
            return try decoder.decode(MachineSnapshot.self, from: data)
        } catch {
            throw HubError.malformed(error.localizedDescription)
        }
    }

    public func decodeHistory(_ data: Data, response: HTTPURLResponse) throws -> [MachineSample] {
        try checkHTTP(response)
        let decoder = Self.makeDecoder()
        do {
            return try decoder.decode(HistoryWire.self, from: data).samples
        } catch {
            throw HubError.malformed(error.localizedDescription)
        }
    }

    private func request(path: String) -> URLRequest {
        let trimmed = path.hasPrefix("/") ? String(path.dropFirst()) : path
        var req = URLRequest(url: baseURL.appending(path: trimmed))
        req.timeoutInterval = 8
        applyAuth(&req)
        return req
    }

    private func applyAuth(_ request: inout URLRequest) {
        if let token, !token.isEmpty {
            request.setValue("Bearer \(token)", forHTTPHeaderField: "Authorization")
        }
    }

    private func checkHTTP(_ response: HTTPURLResponse) throws {
        if response.statusCode == 401 || response.statusCode == 403 { throw HubError.unauthorized }
        guard (200 ..< 300).contains(response.statusCode) else { throw HubError.http(status: response.statusCode) }
    }

    private static func makeDecoder() -> JSONDecoder {
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .secondsSince1970
        return decoder
    }

    private struct RunsWire: Decodable {
        let runs: [AgentTurn]
        /// Missing from a `hubbar-node` of before 1.5.
        let waiting: [AgentWait]?
    }

    private struct HistoryWire: Decodable {
        let samples: [MachineSample]
    }
}
