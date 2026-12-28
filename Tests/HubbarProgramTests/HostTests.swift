import Foundation
import HubbarCore
import Synchronization
import Testing
@testable import HubbarHost
@testable import HubbarProgram

/// A clock a test moves by hand.
final class HandClock: Sendable {
    private let time = Mutex(1_000_000.0)
    var now: Date { Date(timeIntervalSince1970: time.withLock { $0 }) }
    func move(_ seconds: Double) { time.withLock { $0 += seconds } }
}

nonisolated(nonsending) func withFolder(_ work: nonisolated(nonsending) (URL) async throws -> Void) async throws {
    let folder = FileManager.default.temporaryDirectory.appending(path: "hubbar-programs-\(UUID().uuidString)")
    defer { try? FileManager.default.removeItem(at: folder) }
    try await work(folder)
}

private func store(in folder: URL) -> ProgramStore { ProgramStore(folder: folder.appending(path: "programs"), data: folder.appending(path: "data")) }

@MainActor
struct ProgramRunnerTests {
    /// Memory that goes up and down, and every fifth time no answer.
    private func machines() -> @Sendable (String) async -> Reply {
        let asked = Mutex(0)
        return { _ in
            let count = asked.withLock { $0 += 1; return $0 }
            if count % 5 == 0 { return .failure("took too long to answer") }
            return .reply(.object(["Atlas": machine(memory: Double(count * 17 % 100)), "Forge": machine(memory: Double(count * 29 % 100))]))
        }
    }

    @Test func `replaying what was recorded gives what the program showed, also past a full file`() async throws {
        try await withFolder { folder in
            let clock = HandClock(), recorder = Recorder(folder: folder, largest: 12_000)
            let runner = try ProgramRunner(machinesProgram, recorder: recorder, clock: { clock.now }, read: machines())
            for second in 0 ..< 400 {
                _ = runner.step()
                await runner.settle()
                if second % 37 == 0, let button = runner.surfaces["menu.machines"]?.buttons.randomElement() { runner.press(button) }
                clock.move(1)
            }
            #expect(runner.problem == nil)
            // Ticks wait in memory a while; stopping writes them.
            runner.stop()
            let recording = try #require(try recorder.recording())
            #expect(recording.moments.count > 5)
            #expect(FileManager.default.fileExists(atPath: folder.appending(path: "recording.earlier.jsonl").path))
            let replay = try Simulation(#require(recording.start).program.compile(), recording)
            #expect(replay.end == runner.runtime.state)
            let last = try #require(replay.steps.last)
            for (surface, view) in runner.surfaces { #expect(last.frame[surface] == view) }
        }
    }

    @Test func `a source is asked at its own pace, and not again while it is still answering`() async throws {
        let asked = Mutex(0), clock = HandClock()
        let program = ProgramText(name: "x", text: "show \"bar.x\" = label(\"{}\", number(source(\"s\", every: 30s), \"n\"))")
        let runner = try ProgramRunner(program, clock: { clock.now }, read: { _ in asked.withLock { $0 += 1 }; return .reply(.object(["n": .number(1)])) })
        #expect(runner.step() == 30)
        #expect(runner.step() == 30)
        await runner.settle()
        #expect(asked.withLock { $0 } == 1)
        clock.move(29)
        #expect(runner.step() == 1)
        clock.move(1)
        _ = runner.step()
        await runner.settle()
        #expect(asked.withLock { $0 } == 2)
        #expect(runner.surfaces["bar.x"]?.description == "[1]")
    }

    @Test func `a recording is for its owner only`() async throws {
        try await withFolder { folder in
            let recorder = Recorder(folder: folder)
            _ = try ProgramRunner(machinesProgram, recorder: recorder, read: { _ in .failure("no") })
            let mode = try FileManager.default.attributesOfItem(atPath: recorder.file.path)[.posixPermissions] as? Int
            #expect(mode == 0o600)
        }
    }

    // MARK: Following the files

    @Test func `a changed program takes over with what it remembers, a broken one does not, and a restart goes on`() async throws {
        try await withFolder { folder in
            let store = store(in: folder), clock = HandClock()
            let text = "use \"std\"\nlet on = toggled(\"on\", pressed(\"go\"))\nshow \"bar.x\" = button(choose { \"on\" if on: \"On\" else \"off\": \"Off\" }, press: \"go\")"
            try store.apply(text, to: "x", base: nil)
            @MainActor func host() -> ProgramHost { ProgramHost(store: store, clock: { clock.now }, outside: Outside(read: { _, _ in .failure("no") })) }
            let first = host()
            await first.sync()
            let runner = try #require(first.runners["x"])
            runner.press(try #require(runner.surfaces["bar.x"]?.buttons.first))
            #expect(runner.surfaces["bar.x"]?.description == "<On>")

            try store.apply(text.replacing("\"On\"", with: "\"Still on\""), to: "x", base: ProgramStore.version(text))
            await first.sync()
            #expect(first.runners["x"]?.surfaces["bar.x"]?.description == "<Still on>")

            try Data("show".utf8).write(to: store.file("x"))
            await first.sync()
            #expect(first.problems["x"]?.contains("x.hub:1") == true)
            #expect(first.runners["x"]?.surfaces["bar.x"]?.description == "<Still on>")

            // Put back what still runs: nothing is wrong any more.
            try store.write(text.replacing("\"On\"", with: "\"Still on\""), to: "x")
            await first.sync()
            #expect(first.problems.isEmpty)

            try store.write(text, to: "x")
            await first.sync()
            first.stop()
            let second = host()
            await second.sync()
            #expect(second.runners["x"]?.surfaces["bar.x"]?.description == "<On>")

            try FileManager.default.removeItem(at: store.file("x"))
            await second.sync()
            #expect(second.runners.isEmpty)
        }
    }
}

@MainActor
struct RecorderTests {
    /// Looks at the time each second, so moments wait in memory, and counts its presses.
    private func counting(_ word: String) -> String {
        """
        let count = previous("count", starting: 0) + choose { "pressed" if pressed("more"): 1 else "not": 0 }
        keep "count" = count
        show "bar.x" = row([label("\(word) {} {0}", count, now(every: 1s)), button("More", press: "more")])
        """
    }

    @Test func `the past goes on through a change and a restart, and each program did exactly what is written`() async throws {
        try await withFolder { folder in
            let store = store(in: folder), clock = HandClock()
            @MainActor func host() -> ProgramHost { ProgramHost(store: store, clock: { clock.now }, outside: Outside(read: { _, _ in .failure("no") })) }
            @MainActor func live(_ host: ProgramHost, seconds: Int) throws {
                let runner = try #require(host.runners["x"]), button = try #require(runner.surfaces["bar.x"]?.buttons.first)
                runner.press(button)
                for _ in 0 ..< seconds { clock.move(1); _ = runner.step() }
            }
            try store.write(counting("one"), to: "x")
            let first = host()
            await first.sync()
            try live(first, seconds: 5)
            // Several ticks still wait to be written when the next one takes over.
            try store.write(counting("two"), to: "x")
            await first.sync()
            try live(first, seconds: 5)
            first.stop()

            let second = host()
            await second.sync()
            try live(second, seconds: 3)
            let runner = try #require(second.runners["x"])
            second.stop()

            let recorder = store.recorder("x"), history = try recorder.history()
            #expect(history.map { $0.start?.program.text } == [counting("one"), counting("two")])
            let latest = try #require(try recorder.recording())
            #expect(try Simulation.end(of: latest, runner.graph) == runner.runtime.state)
            #expect(runner.surfaces["bar.x"]?.spoken.hasPrefix("two 3 ") == true)

            // What the window looks back through, each moment with the program of that time.
            let past = try Simulation.past(history, most: 100)
            #expect(past.first?.step.frame["bar.x"]?.spoken.hasPrefix("one 0 ") == true)
            #expect(past.last?.step.frame["bar.x"] == runner.surfaces["bar.x"])
            #expect(Set(past.map(\.graph.fingerprint)).count == 2)
        }
    }

    @Test func `a long recording is read from its end, and gives exactly what the app has`() async throws {
        try await withFolder { folder in
            let program = ProgramText(name: "x", text: counting("one")), clock = HandClock(), recorder = Recorder(folder: folder)
            let runner = try ProgramRunner(program, recorder: recorder, clock: { clock.now }, read: { _ in .failure("no") })
            let more = try #require(runner.surfaces["bar.x"]?.buttons.first)
            for _ in 0 ..< 500 { clock.move(60); runner.press(more) }
            runner.stop()
            // Eight hours and some, in stretches of one.
            let all = try recorder.history()
            #expect(all.count == 9)
            #expect(try recorder.history(seconds: 7000).count == 3)
            #expect(try recorder.history(moments: 70).count == 2)
            for part in [try recorder.recording().map { [$0] } ?? [], Array(all.suffix(3)), all] {
                #expect(try Simulation.end(of: Recording(part), runner.graph) == runner.runtime.state)
            }
            #expect(try Recorder(folder: folder).recording()?.moments.count ?? 0 < 70)
        }
    }

    @Test func `a reply that didn't change is not written out again, and replays the same`() async throws {
        try await withFolder { folder in
            let program = ProgramText(name: "x", text: """
            let s = source("s", every: 1m)
            let seen = previous("seen", starting: 0) + choose { "a reply" if arrived(s): number(s, "n") else "none": 0 }
            keep "seen" = seen
            show "bar.x" = label("{}", seen)
            """), clock = HandClock(), recorder = Recorder(folder: folder), long = String(repeating: "long ", count: 200)
            let runner = try ProgramRunner(program, recorder: recorder, clock: { clock.now }, read: { _ in .reply(.object(["n": .number(2), "words": .text(long)])) })
            for _ in 0 ..< 3 {
                _ = runner.step()
                await runner.settle()
                clock.move(61)
            }
            runner.stop()
            #expect(runner.surfaces["bar.x"]?.spoken == "6")
            #expect(try String(contentsOf: recorder.file, encoding: .utf8).ranges(of: long).count == 1)
            let recording = try #require(try recorder.recording())
            #expect(try Simulation.end(of: recording, runner.graph) == runner.runtime.state)
        }
    }

    @Test func `a line that was cut off is dropped, and the recording goes on after it`() async throws {
        try await withFolder { folder in
            let program = ProgramText(name: "x", text: counting("one")), clock = HandClock()
            let recorder = Recorder(folder: folder)
            try ProgramRunner(program, recorder: recorder, clock: { clock.now }, read: { _ in .failure("no") }).stop()
            let handle = try FileHandle(forWritingTo: recorder.file)
            try handle.seekToEnd()
            try handle.write(contentsOf: Data(#"{"at": 17"#.utf8))
            try handle.close()

            let next = Recorder(folder: folder)
            clock.move(5)
            let runner = try ProgramRunner(program, from: next.resume(), recorder: next, clock: { clock.now }, read: { _ in .failure("no") })
            runner.stop()
            #expect(try next.history().count == 1)
            let recording = try #require(try next.recording())
            #expect(try Simulation.end(of: recording, runner.graph) == runner.runtime.state)
        }
    }

    @Test func `a program that looks at its menu hears when it opens, and one that takes over still knows`() async throws {
        try await withFolder { folder in
            let store = store(in: folder)
            let looks = "show \"bar.x\" = label(\"{}\", choose { \"open\" if menu_open(\"x\"): \"open\" else \"not\": \"closed\" })\nshow \"menu.x\" = label(\"menu\")"
            try store.write(looks, to: "x")
            let host = ProgramHost(store: store, outside: Outside(read: { _, _ in .failure("no") }))
            await host.sync()
            #expect(host.runners["x"]?.surfaces["bar.x"]?.spoken == "closed")
            host.runners["x"]?.menu("x", isOpen: true)
            #expect(host.runners["x"]?.surfaces["bar.x"]?.spoken == "open")
            try store.write(looks.replacing("\"menu\")", with: "\"other\")"), to: "x")
            await host.sync()
            #expect(host.runners["x"]?.surfaces["bar.x"]?.spoken == "open")
            host.runners["x"]?.menu("x", isOpen: false)
            #expect(host.runners["x"]?.surfaces["bar.x"]?.spoken == "closed")
            host.stop()
            // The same is in the recording.
            let runner = try #require(host.runners["x"]), recording = try #require(try store.recorder("x").recording())
            #expect(try Simulation.end(of: recording, runner.graph) == runner.runtime.state)
        }
    }

    @Test func `a program that can't be recorded still runs, and says so`() async throws {
        try await withFolder { folder in
            try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
            let taken = folder.appending(path: "taken")
            try Data().write(to: taken)
            let runner = try ProgramRunner(ProgramText(name: "x", text: counting("one")), recorder: Recorder(folder: taken), read: { _ in .failure("no") })
            #expect(runner.problem == nil)
            #expect(runner.unrecorded != nil)
            #expect(runner.surfaces["bar.x"] != nil)
        }
    }
}

private extension ProgramStore {
    /// An edit from outside, such as in a text editor.
    func write(_ text: String, to name: String) throws {
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        try Data(text.utf8).write(to: file(name))
    }
}

struct ProgramStoreTests {
    private let one = "show \"bar.x\" = label(\"one\")", two = "show \"bar.x\" = label(\"two\")", three = "show \"bar.x\" = label(\"three\")"

    @Test func `changes go back one by one, to nothing at last`() async throws {
        try await withFolder { folder in
            let store = store(in: folder)
            try store.apply(one, to: "x", base: nil)
            try store.apply(two, to: "x", base: ProgramStore.version(one))
            #expect(try store.undo("x") == one)
            #expect(try store.text("x") == one)
            #expect(try store.undo("x") == nil)
            #expect(store.names().isEmpty)
            #expect(throws: StoreProblem.self) { try store.undo("x") }
        }
    }

    @Test func `nobody's work is written over`() async throws {
        try await withFolder { folder in
            let store = store(in: folder)
            try store.apply(one, to: "x", base: nil)
            #expect(throws: StoreProblem.self) { try store.apply(two, to: "x", base: nil) }
            try Data(three.utf8).write(to: store.file("x"))
            #expect(throws: StoreProblem.self) { try store.apply(two, to: "x", base: ProgramStore.version(one)) }
            #expect(throws: StoreProblem.self) { try store.undo("x") }
            #expect(try store.text("x") == three)
        }
    }

    @Test(arguments: ["../x", "", "a/b", ".hidden"])
    func `a name is never a path`(name: String) async throws {
        try await withFolder { folder in #expect(throws: StoreProblem.self) { try store(in: folder).apply(one, to: name, base: nil) } }
    }

    @Test func `a program linked from elsewhere stays a link`() async throws {
        try await withFolder { folder in
            let store = store(in: folder), real = folder.appending(path: "dotfiles.hub")
            try FileManager.default.createDirectory(at: store.folder, withIntermediateDirectories: true)
            try Data(one.utf8).write(to: real)
            try FileManager.default.createSymbolicLink(at: store.file("x"), withDestinationURL: real)
            try store.apply(two, to: "x", base: ProgramStore.version(one))
            #expect(try String(contentsOf: real, encoding: .utf8) == two)
            #expect(try FileManager.default.destinationOfSymbolicLink(atPath: store.file("x").path) == real.path)
        }
    }

    @Test func `a library of one's own is found beside the programs`() async throws {
        try await withFolder { folder in
            let store = store(in: folder)
            try FileManager.default.createDirectory(at: store.folder.appending(path: "lib"), withIntermediateDirectories: true)
            try Data("use \"deeper\"\nfunc hello(x) { greet(\"hello\", x) }".utf8).write(to: store.folder.appending(path: "lib/mine.hub"))
            try Data("use \"mine\"\nfunc greet(word, x) { label(\"{} {}\", word, x) }".utf8).write(to: store.folder.appending(path: "lib/deeper.hub"))
            try store.apply("use \"mine\"\nshow \"bar.x\" = hello(\"you\")", to: "x", base: nil)
            #expect(try Runtime.replay(store.program("x").compile(), [Moment(at: 0)])[0]["bar.x"]?.description == "[hello you]")
        }
    }
}

struct ConnectionsTests {
    private struct Secrets: SecretStore {
        let kept: [String: String]
        func read(_ item: KeychainItem) throws -> String? { kept[item.account] }
        func write(_ secret: String, to item: KeychainItem) throws {}
        func delete(_ item: KeychainItem) throws {}
    }

    private func connections(_ folder: URL, _ config: Config, _ written: String? = nil, secrets: [String: String] = [:], transport: @escaping Transport) throws -> Connections {
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        let file = folder.appending(path: "hubbar.json")
        try JSONEncoder().encode(config).write(to: file)
        if let written { try Data(written.utf8).write(to: folder.appending(path: "connections.json")) }
        return Connections(config: ConfigStore(file: file), secrets: Secrets(kept: secrets), replies: SharedReplies(transport))
    }

    private static func answer(_ request: URLRequest, _ status: Int, _ body: String) throws -> (Data, HTTPURLResponse) {
        let url = try #require(request.url)
        return try (Data(body.utf8), #require(HTTPURLResponse(url: url, statusCode: status, httpVersion: nil, headerFields: nil)))
    }

    @Test func `the machines of the studio come as one reply, and each fails alone`() async throws {
        try await withFolder { folder in
            let machines = [("a", "Atlas"), ("b", "Forge")].map { SourceConfig(id: $0.0, kind: .machine, name: $0.1, options: ["url": "http://\($0.0).test"]) }
            let seen = Mutex<[String: String]>([:])
            let all = try connections(folder, Config(sources: machines), secrets: ["source:a:token": "hush\n", "address:source:a:token": "http://a.test"]) { request in
                let host = request.url?.host() ?? ""
                seen.withLock { $0[host] = request.value(forHTTPHeaderField: "Authorization") ?? "none" }
                return try host == "a.test" ? Self.answer(request, 200, #"{"cpu_percent": 4}"#) : Self.answer(request, 503, "")
            }
            #expect(await all.read("machines") == .reply(.object(["Atlas": .object(["cpu_percent": .number(4)]), "Forge": .failed("answered with error 503")])))
            #expect(seen.withLock { $0 } == ["a.test": "Bearer hush", "b.test": "none"])
        }
    }

    @Test func `an account comes with all its provider says, also what hubbar has no word for`() async throws {
        try await withFolder { folder in
            let hub = try SourceConfig.cliProxy(url: #require(URL(string: "http://hub.test")))
            let all = try connections(folder, Config(sources: [hub]), secrets: ["source:hub:management-key": "key", "address:source:hub:management-key": "http://hub.test"]) { request in
                if request.url?.lastPathComponent == "auth-files" {
                    return try Self.answer(request, 200, String(decoding: Data(contentsOf: #require(Self.fixtures).appending(path: "auth-files.json")), as: UTF8.self))
                }
                let asked = String(decoding: request.httpBody ?? Data(), as: UTF8.self)
                if asked.contains("reset-credits") { return try Self.answer(request, 200, #"{"status_code": 500, "header": {}, "body": ""}"#) }
                return try Self.answer(request, 200, #"{"status_code": 200, "header": {}, "body": "{\"credits\": {\"balance\": \"2450\"}, \"rate_limit\": {\"primary_window\": {\"used_percent\": 100}}}"}"#)
            }
            guard case let .reply(.object(accounts)) = await all.read("accounts") else { Issue.record("no accounts"); return }
            let codex = accounts.values.filter { if case let .object(fields) = $0 { fields["provider"] == .text("Codex") } else { false } }
            guard case let .object(fields)? = codex.first else { Issue.record("no Codex account in \(accounts.keys)"); return }
            #expect(fields["resets"] == .failed("the provider answered with error 500"))
            let text = try #require(Library.examples["codex"])
            let frame = try Runtime.replay(ProgramText(name: "codex", text: text).compile(), [Moment(at: 0, replies: ["accounts": .object(accounts)])])[0]
            #expect(frame["bar.codex"]?.spoken.contains("2,450 cr") == true)
        }
    }

    @Test func `the accounts of several hubs are one list, and a hub that fails does so alone`() async throws {
        try await withFolder { folder in
            let hubs = ["one", "two", "three"].map { SourceConfig(id: $0, kind: .cliProxy, name: $0, options: ["url": "http://\($0).test"]) }
            let all = try connections(folder, Config(sources: hubs), secrets: Dictionary(uniqueKeysWithValues: hubs.flatMap { [("source:\($0.id):management-key", "key"), ("address:source:\($0.id):management-key", "http://\($0.id).test")] })) { request in
                if request.url?.host() == "three.test" { return try Self.answer(request, 503, "") }
                if request.url?.lastPathComponent == "auth-files" {
                    return try Self.answer(request, 200, String(decoding: Data(contentsOf: #require(Self.fixtures).appending(path: "auth-files.json")), as: UTF8.self))
                }
                return try Self.answer(request, 200, #"{"status_code": 200, "header": {}, "body": "{}"}"#)
            }
            guard case let .reply(.object(accounts)) = await all.read("accounts") else { Issue.record("no accounts"); return }
            #expect(accounts["three"] == .failed("answered with error 503"))
            let of = accounts.values.compactMap { if case let .object(fields) = $0 { fields["hub"] } else { nil } }
            #expect(of.filter { $0 == .text("one") }.count == of.filter { $0 == .text("two") }.count)
            #expect(of.count == accounts.count - 1 && of.count >= 2)
        }
    }

    @Test func `a file on this Mac is a connection like any other`() async throws {
        try await withFolder { folder in
            let all = try connections(folder, Config(), "{\"notes\": {\"file\": \"\(folder.path)/notes.json\"}}", transport: { _ in throw URLError(.timedOut) })
            #expect(await all.read("notes") == .failure("there is no such file"))
            try Data(#"{"left": 3}"#.utf8).write(to: folder.appending(path: "notes.json"))
            #expect(await all.read("notes") == .reply(.object(["left": .number(3)])))
            try Data("left: 3".utf8).write(to: folder.appending(path: "notes.json"))
            #expect(await all.read("notes") == .failure("the file holds no JSON that can be read"))
        }
    }

    @Test func `a connection of one's own gets its key from the Keychain, and no problem ever names it`() async throws {
        try await withFolder { folder in
            let written = #"{"weather": {"url": "https://weather.test/now?key=hush", "headers": {"X-Key": "{secret}"}}, "files": {"url": "file:///etc/passwd"}}"#
            let good = #"{"weather": {"url": "https://weather.test/now?key=hush", "headers": {"X-Key": "{secret}"}}}"#
            let bad = try connections(folder, Config(), written, transport: { _ in throw URLError(.timedOut) })
            // One that is written wrong fails alone.
            #expect(await bad.read("files") == .failure("needs a url starting with http"))
            #expect(await bad.read("weather") == .failure("needs its Key"))
            let all = try connections(folder, Config(), good, secrets: ["connection:weather": "hush", "address:connection:weather": "https://weather.test"]) { request in
                #expect(request.value(forHTTPHeaderField: "X-Key") == "hush")
                throw URLError(.timedOut, userInfo: [NSLocalizedDescriptionKey: request.url?.absoluteString ?? ""])
            }
            #expect(await all.read("weather") == .failure("took too long to answer"))
            guard case let .failure(unknown) = await all.read("tides") else { Issue.record("there is no such connection"); return }
            #expect(unknown.contains("There is: weather"))
        }
    }

    private static let fixtures: URL? = URL(filePath: #filePath).deletingLastPathComponent().deletingLastPathComponent().appending(path: "HubbarCoreTests/Fixtures")
}

struct FirstProgramTests {
    @Test func `a new hubbar starts with a program, and one whose programs were taken away does not`() async throws {
        try await withFolder { folder in
            let store = store(in: folder)
            try store.startWithExamples()
            #expect(store.names() == ["usage"])
            _ = try store.program("usage").compile()
            _ = try store.undo("usage")
            try store.startWithExamples()
            #expect(store.names().isEmpty)
        }
    }
}
