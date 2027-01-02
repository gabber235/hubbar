import Foundation
@testable import HubbarCore
import os
import Testing

struct MachineRunsTests {
    private let start = Date(timeIntervalSince1970: 1_796_472_000)

    /// A machine that tells `answers` one after the other, and remembers what it was asked.
    private func machine(_ answers: [(Int, String)]) -> (client: MachineClient, asked: OSAllocatedUnfairLock<[URL]>) {
        let asked = OSAllocatedUnfairLock(initialState: [URL]())
        let client = MachineClient(baseURL: URL(string: "http://forge.test:9410")!, token: "hush") { request in
            #expect(request.value(forHTTPHeaderField: "Authorization") == "Bearer hush")
            let place = asked.withLock { $0.append(request.url!); return $0.count - 1 }
            let (status, body) = answers[min(place, answers.count - 1)]
            return (Data(body.utf8), HTTPURLResponse(url: request.url!, statusCode: status, httpVersion: nil, headerFields: nil)!)
        }
        return (client, asked)
    }

    private func told(_ id: String, minutes: Double, status: String = "running", end: Double? = nil) -> String {
        func time(_ minutes: Double) -> String { start.addingTimeInterval(minutes * 60).formatted(Date.ISO8601FormatStyle(includingFractionalSeconds: true)) }
        return """
        {"id": "\(id)", "thread": "\(id)", "piece": "root", "title": "Offline mode", "project": "Atlas", "driver": "codex", "model": null, "status": "\(status)",
         "started_at": "\(time(minutes))", "completed_at": \(end.map { "\"\(time($0))\"" } ?? "null"), "input_tokens": null, "output_tokens": null, "cache_read_tokens": null, "cache_write_tokens": null}
        """
    }

    @Test func `runs are asked for once a minute, then only what changed, and one cut off goes`() async throws {
        let (client, asked) = machine([
            (200, "{\"runs\": [\(told("a", minutes: -30, status: "completed", end: -20)), \(told("b", minutes: -10)), \(told("c", minutes: -5))]}"),
            (200, "{\"runs\": [\(told("b", minutes: -10, status: "completed", end: 1))]}"),
        ])
        var runs = MachineRuns()
        await runs.read(from: client, now: start)
        #expect(Set(runs.known(at: start).map(\.id)) == ["a", "b", "c"])
        await runs.read(from: client, now: start + 30)
        #expect(asked.withLock { $0.count } == 1)
        await runs.read(from: client, now: start + 90)
        #expect(Set(runs.known(at: start + 90).map(\.id)) == ["a", "b"])
        #expect(runs.known(at: start + 90).allSatisfy { $0.end != nil })
        let urls = asked.withLock { $0 }
        #expect(urls[0].query()?.contains("changed") == false)
        #expect(urls[1].query()?.contains("changed=\((start - 300).formatted(.iso8601))") == true)
    }

    @Test func `what waits is told anew each time, and forgotten when the machine falls silent`() async {
        func wait(_ kind: String) -> String { "{\"thread\": \"\(kind)\", \"piece\": \"root\", \"title\": \"Offline mode\", \"project\": null, \"driver\": \"codex\", \"kind\": \"\(kind)\", \"about\": null, \"since\": \"2026-12-01T08:00:00.000Z\"}" }
        let (client, _) = machine([(200, "{\"runs\": [], \"waiting\": [\(wait("task")), \(wait("something new"))]}"), (200, "{\"runs\": [], \"waiting\": [\(wait("checks"))]}"), (500, "{}")])
        var runs = MachineRuns()
        await runs.read(from: client, now: start)
        #expect(runs.waiting(at: start).map(\.cause) == [.task])
        await runs.read(from: client, now: start + 90)
        #expect(runs.waiting(at: start + 90).map(\.cause) == [.checks])
        await runs.read(from: client, now: start + 180)
        #expect(runs.waiting(at: start + 180).count == 1)
        #expect(runs.waiting(at: start + 900).isEmpty)
    }

    @Test func `a machine that falls silent keeps what ended and forgets what ran`() async {
        let (client, _) = machine([(200, "{\"runs\": [\(told("a", minutes: -30, status: "completed", end: -20)), \(told("b", minutes: -10))]}"), (500, "{}")])
        var runs = MachineRuns()
        await runs.read(from: client, now: start)
        await runs.read(from: client, now: start + 120)
        #expect(runs.known(at: start + 120).count == 2)
        #expect(runs.known(at: start + 900).map(\.id) == ["a"])
    }

    @Test func `an agent from before it could tell is asked for everything once it can`() async {
        let (client, asked) = machine([(404, "{\"error\": \"Unknown endpoint\"}"), (200, "{\"runs\": [\(told("a", minutes: -30, status: "completed", end: -20))]}")])
        var runs = MachineRuns()
        await runs.read(from: client, now: start)
        #expect(runs.known(at: start).isEmpty)
        await runs.read(from: client, now: start + 90)
        #expect(runs.known(at: start + 90).map(\.id) == ["a"])
        #expect(asked.withLock { $0 }.allSatisfy { $0.query()?.contains("changed") == false })
    }
}

struct MachineRequestsTests {
    private let start = Date(timeIntervalSince1970: 1_796_472_000)

    /// A machine that answers what was asked for with `answers`, one after the other.
    private func machine(_ answers: [(Int, String)]) -> (client: MachineClient, asked: OSAllocatedUnfairLock<[String]>) {
        let asked = OSAllocatedUnfairLock(initialState: [String]())
        let client = MachineClient(baseURL: URL(string: "http://forge.test:9410")!) { request in
            let place = asked.withLock { $0.append(request.url!.query()!); return $0.count - 1 }
            let (status, body) = answers[min(place, answers.count - 1)]
            return (Data(body.utf8), HTTPURLResponse(url: request.url!, statusCode: status, httpVersion: nil, headerFields: nil)!)
        }
        return (client, asked)
    }

    private func told(_ requests: [String], last: Int, log: String = "1", more: Bool = false, complete: Bool = true) -> (Int, String) {
        (200, "{\"log\": \"\(log)\", \"complete\": \(complete), \"last\": \(last), \"more\": \(more), \"models\": [\"claude-opus-5-6\", \"gpt-6-luna\"], \"threads\": [\"t\"], \"requests\": [\(requests.joined(separator: ","))]}")
    }
    private func request(_ id: Int, minutes: Double, output: Int, thread: String = "0") -> String { "[\(id), \(start.timeIntervalSince1970 + minutes * 60), 1, \(thread), 1, 3, \(output), 900, 20, 15, 0, 2]" }

    @Test func `every part is asked for, then only what is new, and one told again takes the place of the first`() async throws {
        let (client, asked) = machine([told([request(1, minutes: -5, output: 7)], last: 4, more: true), told([request(2, minutes: -9, output: 8, thread: "null")], last: 6), told([request(1, minutes: -5, output: 70)], last: 9)])
        var requests = MachineRequests()
        await requests.read(from: client, now: start)
        let known = try #require(requests.known)
        #expect(known.map(\.charge.tokens.output) == [8, 7])
        #expect(known[1] == AgentRequest(charge: Charge(at: start - 300, model: "gpt-6-luna", tokens: TokenCounts(input: 3, output: 7, cacheRead: 900, cacheWrite: 20), hourWrites: 15, searches: 2), thread: "t", isHelper: true))
        #expect(known[0].thread == nil)
        await requests.read(from: client, now: start + 30)
        await requests.read(from: client, now: start + 90)
        #expect(requests.known?.map(\.charge.tokens.output) == [8, 70])
        #expect(asked.withLock { $0 }.map { $0.split(separator: "after=").last } == ["0", "4", "6"])
    }

    @Test func `a machine that still reads, or is from before it could, tells nothing yet`() async {
        let (client, _) = machine([(404, "{}"), told([request(1, minutes: -5, output: 7)], last: 1, complete: false), told([], last: 1), (500, "{}")])
        var requests = MachineRequests()
        for minute in 0 ... 1 {
            await requests.read(from: client, now: start + Double(minute) * 90)
            #expect(requests.known == nil)
        }
        await requests.read(from: client, now: start + 180)
        #expect(requests.known?.count == 1)
        // One that falls silent keeps what it told.
        await requests.read(from: client, now: start + 270)
        #expect(requests.known?.count == 1)
    }

    @Test func `a machine that started over is asked for everything again`() async {
        let (client, asked) = machine([told([request(1, minutes: -5, output: 7)], last: 9), told([], last: 9, log: "2"), told([request(1, minutes: -3, output: 5)], last: 1, log: "2")])
        var requests = MachineRequests()
        await requests.read(from: client, now: start)
        await requests.read(from: client, now: start + 90)
        #expect(requests.known?.map(\.charge.tokens.output) == [5])
        #expect(asked.withLock { $0 }.map { $0.split(separator: "after=").last } == ["0", "9", "0"])
    }
}
