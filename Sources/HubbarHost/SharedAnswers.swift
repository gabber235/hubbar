import Foundation

/// What was answered to each question lately. Who asks takes an answer that is not too old, waits
/// along with who is asking already, or asks.
actor SharedAnswers<Question: Hashable & Sendable, Answer: Sendable> {
    /// Nobody takes an answer older than this.
    static var longest: Double { 600 }

    private let clock: @Sendable () -> Date
    private let keeps: @Sendable (Answer) -> Bool
    private var answers: [Question: (at: Date, answer: Answer)] = [:]
    private var asking: [Question: Task<Answer, any Error>] = [:]

    /// An answer `keeps` says no to is only for who waited for it.
    init(clock: @escaping @Sendable () -> Date, keeps: @escaping @Sendable (Answer) -> Bool = { _ in true }) {
        self.clock = clock
        self.keeps = keeps
    }

    func answer(_ question: Question, atMost age: Double, ask: @escaping @Sendable () async throws -> Answer) async throws -> Answer {
        if let known = answers[question], (0 ... age).contains(clock().timeIntervalSince(known.at)) { return known.answer }
        if let asked = asking[question] { return try await asked.value }
        let task = Task { try await ask() }
        asking[question] = task
        defer { asking[question] = nil }
        let answer = try await task.value
        keep(answer, to: question)
        return answer
    }

    func keep(_ answer: Answer, to question: Question) {
        let now = clock()
        answers = answers.filter { now.timeIntervalSince($0.value.at) < Self.longest }
        if keeps(answer) { answers[question] = (now, answer) }
    }
}
