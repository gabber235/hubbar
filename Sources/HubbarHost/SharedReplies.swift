import Foundation
import HubbarCore

/// What was answered to whom lately, so programs and the rest of hubbar don't ask a provider the
/// same thing twice: providers refuse accounts that are asked too often. Kept in memory only.
public actor SharedReplies {
    private struct Question: Hashable {
        let method: String?, url: URL?, headers: [String: String]?, body: Data?

        init(_ request: URLRequest) {
            (method, url, headers, body) = (request.httpMethod, request.url, request.allHTTPHeaderFields, request.httpBody)
        }
    }

    private struct Answer {
        let at: Date, data: Data, response: HTTPURLResponse
    }

    /// Nobody takes an answer older than this.
    static let longest = 600.0
    static let largest = 1 << 20

    private let transport: Transport
    private let clock: @Sendable () -> Date
    private var answers: [Question: Answer] = [:]
    private var asking: [Question: Task<(Data, HTTPURLResponse), any Error>] = [:]

    public init(_ transport: @escaping Transport = URLSession.shared.transport, clock: @escaping @Sendable () -> Date = { Date() }) {
        self.transport = transport
        self.clock = clock
    }

    /// Always asks, and lets others share the answer. For the engine, which has a pace of its own.
    public nonisolated var always: Transport {
        { [self] request in
            let (data, response) = try await transport(request)
            await keep(data, response, for: Question(request))
            return (data, response)
        }
    }

    /// Takes an answer of at most `age` seconds old, or waits along with who is asking already. Only
    /// for reading: what does something has to be sent each time.
    func reading(atMost age: Double) -> Transport {
        { [self] request in try await answer(request, atMost: age) }
    }

    private func answer(_ request: URLRequest, atMost age: Double) async throws -> (Data, HTTPURLResponse) {
        let question = Question(request)
        if let known = answers[question], (0 ... age).contains(clock().timeIntervalSince(known.at)) { return (known.data, known.response) }
        if let asked = asking[question] { return try await asked.value }
        let task = Task { [transport] in try await transport(request) }
        asking[question] = task
        defer { asking[question] = nil }
        let (data, response) = try await task.value
        keep(data, response, for: question)
        return (data, response)
    }

    private func keep(_ data: Data, _ response: HTTPURLResponse, for question: Question) {
        let now = clock()
        answers = answers.filter { now.timeIntervalSince($0.value.at) < Self.longest }
        // A refused key can be right the next time.
        guard data.count <= Self.largest, ![401, 403].contains(response.statusCode) else { return }
        answers[question] = Answer(at: now, data: data, response: response)
    }
}
