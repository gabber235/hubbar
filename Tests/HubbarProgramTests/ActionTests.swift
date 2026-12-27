import Foundation
import HubbarCore
import Synchronization
import Testing
@testable import HubbarHost
@testable import HubbarProgram

/// A press that asks for something outside: whether that is allowed, asked, done and told.
@MainActor
struct ActionTests {
    private static let program = ProgramText(name: "machines", text: """
    show "bar.x" = choose {
      "busy" if waiting("restart", "Forge"): label("busy")
      "failed" if failed(answer("restart", "Forge")): label("{}", reason(answer("restart", "Forge")))
      "done" if known(answer("restart", "Forge")): label("done")
      else "idle": button("Restart", press: "restart", about: "Forge", asks: request("machine.restart", machine: "Forge"))
    }
    """)

    private struct Secrets: SecretStore {
        func read(_ item: KeychainItem) throws -> String? { ["action:machine.restart": "hush\n", "address:action:machine.restart": "https://door.test"][item.account] }
        func write(_ secret: String, to item: KeychainItem) throws {}
        func delete(_ item: KeychainItem) throws {}
    }

    private nonisolated static func grant(_ more: String = "") -> String {
        #"{"machine.restart": {"programs": ["machines"], "url": "https://door.test/v1/{machine}/restart", "headers": {"Authorization": "Bearer {secret}"}, "body": {"name": "{machine}"}\#(more)}}"#
    }

    /// The program running on what `written` allows, and every request that left.
    private func running(_ written: String?, status: Int = 200, _ work: (ProgramRunner, @Sendable () -> [URLRequest]) async throws -> Void) async throws {
        try await withFolder { folder in
            try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
            let file = folder.appending(path: "actions.json")
            if let written { try Data(written.utf8).write(to: file) }
            let left = Mutex<[URLRequest]>([])
            let actions = Actions(file: file, secrets: Secrets(), transport: { request in
                left.withLock { $0.append(request) }
                return try (Data(), answered(request, status))
            })
            let outside = Outside(read: { _, _ in .failure("no") }, permit: { await actions.permit($0, $1) }, carryOut: { await actions.carryOut($0, $1) })
            let runner = try ProgramRunner(Self.program, outside: outside)
            _ = runner.step()
            try await work(runner) { left.withLock { $0 } }
        }
    }

    private func shown(_ runner: ProgramRunner) -> String? { runner.surfaces["bar.x"]?.description }
    private func press(_ runner: ProgramRunner) async throws {
        runner.press(try #require(runner.surfaces["bar.x"]?.buttons.first))
        await runner.settle()
    }

    @Test func `nothing leaves before the person says yes, and then exactly what they wrote`() async throws {
        try await running(Self.grant(#", "ask": "Restart {machine}?""#)) { runner, left in
            try await press(runner)
            #expect(shown(runner) == "[busy]")
            #expect(runner.questions.map(\.words) == ["Restart Forge?"])
            #expect(left().isEmpty)
            runner.answer(true)
            await runner.settle()
            #expect(shown(runner) == "[done]")
            let request = try #require(left().first)
            #expect(left().count == 1)
            #expect(request.url?.absoluteString == "https://door.test/v1/Forge/restart")
            #expect(request.httpMethod == "POST")
            #expect(request.value(forHTTPHeaderField: "Authorization") == "Bearer hush")
            #expect(request.httpBody.map { String(decoding: $0, as: UTF8.self) } == #"{"name":"Forge"}"#)
        }
    }

    @Test func `saying no, or closing the menu, does nothing and leaves the button`() async throws {
        try await running(Self.grant()) { runner, left in
            try await press(runner)
            #expect(runner.questions.map(\.words) == ["Do machine.restart(machine: Forge)?"])
            runner.declineAll()
            #expect(shown(runner) == "<Restart>")
            #expect(left().isEmpty)
        }
    }

    @Test(arguments: [nil, "{}", #"{"machine.restart": {"programs": ["other"], "url": "https://door.test/", "ask": false}}"#, grant(#", "ask": false, "only": {"machine": ["Atlas"]}"#), "nonsense"])
    func `without permission for this program and this machine nothing is done, and it says so`(written: String?) async throws {
        try await running(written) { runner, left in
            try await press(runner)
            #expect(runner.surfaces["bar.x"]?.spoken.contains(/allowed|can't be read/) == true)
            #expect(runner.questions.isEmpty)
            #expect(left().isEmpty)
        }
    }

    @Test func `what went wrong is told without the address`() async throws {
        try await running(Self.grant(#", "ask": false"#), status: 503) { runner, _ in
            try await press(runner)
            #expect(shown(runner) == "[answered with error 503]")
        }
    }

    @Test(arguments: [("https://door.test/{m}/x", "a/../b", "https://door.test/a%2F..%2Fb/x"), ("https://door.test/{m}/x", "..", nil), ("https://door.test/{m}", "", nil), ("https://{m}/x", "evil.test", nil), ("https://door.test{m}/x", ".evil.test", nil), ("https://door.test/?q={m}", "1&admin=yes", "https://door.test/?q=1%26admin%3Dyes"), ("file:///{m}", "passwd", nil)])
    func `an argument can't change who is asked or for what`(url: String, value: String, expected: String?) throws {
        let grant = try JSONDecoder().decode(Actions.Grant.self, from: JSONEncoder().encode(["programs": JSON.list([.text("x")]), "url": .text(url)]))
        let call = try? Actions.call(grant, Request(action: "go", arguments: ["m": value]), secret: nil)
        #expect(call?.url?.absoluteString == expected)
    }

    @Test(arguments: [("https://door.test/a", true), ("HTTPS://door.test", true), ("http://door.test", false), ("file:///etc/passwd", false), ("ssh://door.test", false), ("https://", false)])
    func `opening is for allowed programs, and only for https addresses`(address: String, opens: Bool) async throws {
        try await withFolder { folder in
            try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
            let file = folder.appending(path: "actions.json"), opened = Mutex<[String]>([])
            try Data(#"{"open": {"programs": ["x"], "ask": false}}"#.utf8).write(to: file)
            let actions = Actions(file: file, secrets: Secrets(), transport: { _ in throw URLError(.timedOut) }, own: .init(copy: { _ in }, open: { url in opened.withLock { $0.append(url.absoluteString) } }))
            let request = Request(action: "open", arguments: ["url": address])
            let reply = await actions.carryOut("x", request)
            #expect((reply == .reply(.flag(true))) == opens)
            guard case .failure = await actions.carryOut("other", request) else { Issue.record("done for a program that may not"); return }
            #expect(opened.withLock { $0 } == (opens ? [address] : []))
        }
    }

    @Test func `a request nobody waited for comes back as failed, not as busy forever`() async throws {
        try await running(Self.grant()) { runner, _ in
            try await press(runner)
            let again = try ProgramRunner(Self.program, from: runner.runtime.state, read: { _ in .failure("no") })
            #expect(shown(again)?.contains("started again before an answer came") == true)
        }
    }

    @Test func `refresh reads everything again at once and needs no permission`() async throws {
        let asked = Mutex(0)
        let program = ProgramText(name: "x", text: """
        let n = number(source("s", every: 1h), "n")
        show "bar.x" = row([label("{}", n), button("Refresh", press: "refresh", asks: request("refresh"))])
        """)
        let runner = try ProgramRunner(program, read: { _ in .reply(.object(["n": .number(Double(asked.withLock { $0 += 1; return $0 }))])) })
        _ = runner.step()
        await runner.settle()
        runner.press(try #require(runner.surfaces["bar.x"]?.buttons.first))
        await runner.settle()
        #expect(runner.surfaces["bar.x"]?.spoken.contains("2") == true)
    }

    @Test func `a message is told once each time it becomes due`() async throws {
        let clock = HandClock(), told = Mutex<[String]>([]), used = Mutex(0.0)
        let program = ProgramText(name: "x", text: """
        let n = number(source("s", every: 1s), "n")
        show "bar.x" = label("{}", n)
        show "notify.disk" = message("Disk is full", words("{0}% used", n), when: n > 90)
        """)
        let outside = Outside(read: { _, _ in .reply(.object(["n": .number(used.withLock { $0 })])) }, tell: { program, notice in told.withLock { $0.append("\(program) \(notice.name): \(notice.title), \(notice.body)") } })
        let runner = try ProgramRunner(program, clock: { clock.now }, outside: outside)
        for value in [50.0, 95, 96, 40, 91] {
            used.withLock { $0 = value }
            _ = runner.step()
            await runner.settle()
            clock.move(1)
        }
        #expect(told.withLock { $0 } == ["x disk: Disk is full, 95% used", "x disk: Disk is full, 91% used"])
        #expect(runner.surfaces["notify.disk"] == nil)
    }
}

struct SharedRepliesTests {
    private static let request = URLRequest(url: URL(filePath: "/x"))

    private func shared(_ asked: Counter, _ clock: HandClock) -> SharedReplies {
        SharedReplies({ request in
            let count = asked.next()
            try await Task.sleep(for: .milliseconds(20))
            return try (Data("\(count)".utf8), answered(request, 200))
        }, clock: { clock.now })
    }

    @Test func `an answer that is young enough, or already on its way, is not asked for again`() async throws {
        let asked = Counter(), clock = HandClock(), shared = shared(asked, clock)
        func read(_ age: Double) async throws -> String { String(decoding: try await shared.reading(atMost: age)(Self.request).0, as: UTF8.self) }
        async let one = read(5), other = read(5)
        #expect(try await [one, other] == ["1", "1"])
        clock.move(4)
        #expect(try await read(5) == "1")
        clock.move(4)
        #expect(try await read(5) == "2")
        // What the engine asks for itself always goes out, and serves the programs too.
        _ = try await shared.always(Self.request)
        #expect(try await read(5) == "3")
        var another = Self.request
        another.setValue("Bearer other", forHTTPHeaderField: "Authorization")
        #expect(String(decoding: try await shared.reading(atMost: 5)(another).0, as: UTF8.self) == "4")
    }
}

private func answered(_ request: URLRequest, _ status: Int) throws -> HTTPURLResponse {
    let url = try #require(request.url)
    return try #require(HTTPURLResponse(url: url, statusCode: status, httpVersion: nil, headerFields: nil))
}

/// Counts from 1.
private final class Counter: Sendable {
    private let count = Mutex(0)
    func next() -> Int { count.withLock { $0 += 1; return $0 } }
}
