import Foundation
import HubbarCore

/// What was answered to whom lately, so programs and the rest of hubbar don't ask a provider the
/// same thing twice: providers refuse accounts that are asked too often. Kept in memory only.
public struct SharedReplies: Sendable {
    private struct Question: Hashable {
        let method: String?, url: URL?, headers: [String: String]?, body: Data?

        init(_ request: URLRequest) {
            (method, url, headers, body) = (request.httpMethod, request.url, request.allHTTPHeaderFields, request.httpBody)
        }
    }

    static let largest = 1 << 20

    private let transport: Transport
    private let answers: SharedAnswers<Question, (Data, HTTPURLResponse)>

    public init(_ transport: @escaping Transport = URLSession.shared.transport, clock: @escaping @Sendable () -> Date = { Date() }) {
        self.transport = transport
        // A refused key can be right the next time.
        answers = SharedAnswers(clock: clock) { data, response in data.count <= Self.largest && ![401, 403].contains(response.statusCode) }
    }

    /// Always asks, and lets others share the answer. For the engine, which has a pace of its own.
    public var always: Transport {
        { [transport, answers] request in
            let answer = try await transport(request)
            await answers.keep(answer, to: Question(request))
            return answer
        }
    }

    /// Takes an answer of at most `age` seconds old, or waits along with who is asking already. Only
    /// for reading: what does something has to be sent each time.
    func reading(atMost age: Double) -> Transport {
        { [transport, answers] request in try await answers.answer(Question(request), atMost: age) { try await transport(request) } }
    }
}
