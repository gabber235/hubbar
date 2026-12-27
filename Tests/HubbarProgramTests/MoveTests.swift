import Foundation
import GRDB
import HubbarCore
import Testing
@testable import HubbarHost
@testable import HubbarProgram

/// The studio's layout as programs, over what the engine holds.
struct MoveTests {
    private static let now = Date(timeIntervalSince1970: 1_766_743_200)
    private static let machines = [SourceConfig(id: "m1", kind: .machine, name: "Forge", options: ["url": "http://forge.test"])]

    private static let own: OwnSources.Now = {
        let (a, b) = (AccountID(rawValue: "a"), AccountID(rawValue: "b"))
        var readings = HubbarEngine.Readings.empty
        readings.accounts = [Account(id: a, provider: .claude, label: "Studio A", status: .active, requestsServed: 0, recentRequests: []), Account(id: b, provider: .codex, label: "Studio B", status: .active, requestsServed: 0, recentRequests: [])]
        readings.busy = b
        readings.quotas = [
            a: [QuotaWindow(length: .weekly, usedPercent: 30, resetsAt: now + 86_400)],
            b: [QuotaWindow(length: .fiveHours, usedPercent: 10, resetsAt: now + 3600), QuotaWindow(length: .weekly, usedPercent: 60, resetsAt: now + 2 * 86_400)],
        ]
        readings.savedResets = [b: SavedResets(count: 2)]
        readings.pools = [Pool(id: "claude", name: "Claude", accounts: [a]), Pool(id: "codex", name: "Codex", accounts: [b])]
        return .init(at: now, readings: readings, outlooks: ["codex": PoolOutlook(pool: "codex", runOutChance: 0.1, runsOutAt: nil, spareAtReset: [b: 20])])
    }()

    private func reply(_ name: String) async throws -> JSON { try await OwnSources(now: { Self.own }, history: { nil }).read(name) }

    @Test func `an item of the studio shows the same as a program`() async throws {
        let layout = Layout(items: [MenuBarEntry(id: "one", name: "My \"Main\"", menuBar: [Block(.name, width: .compact), Block(.used, options: ["count": "down"])], columns: [
            MenuColumn(title: "Active", blocks: [Block(.outlook, width: .wide), Block(.pace), Block(.used, about: .pool("claude"))]),
            MenuColumn(blocks: [Block(each: .budget), Block(.cpu, about: .machine("m1"), options: ["look": "bar"]), Block(.balance, about: .follow(.credit))]),
        ])])
        let move = try #require(LayoutMove.all(layout, Self.machines).first)
        #expect(move.name == "my-main")
        #expect(move.leftOut.isEmpty)
        let machines = JSON.object(["Forge": machine(cpu: 34, memory: 40), "Barn": machine(cpu: 99, memory: 40)])
        let (budgets, credits) = try await (reply("budgets"), reply("credits"))
        let frame = try #require(Runtime.replay(ProgramText(name: move.name, text: move.text).compile(), [
            Moment(at: Self.now.timeIntervalSince1970, replies: ["budgets": budgets, "credits": credits, "machines": machines]),
        ]).last)
        // The budget in use, though another comes first.
        #expect(frame["bar.my-main"]?.spoken == "Codex 40% 40%")
        let menu = try #require(frame["menu.my-main"]?.spoken)
        for words in ["Active", "20% to spare", "Weekly 30% used", "Studio A", "2 saved resets", "CPU 34%"] { #expect(menu.contains(words), "\(words) in \(menu)") }
        #expect(!menu.contains("99%"))
    }

    @Test func `the budgets example follows the budget in use, or the one that is pinned`() async throws {
        let program = ProgramText(name: "budgets", text: try #require(Library.examples["budgets"]))
        let budgets = try await reply("budgets"), start = Self.now.timeIntervalSince1970
        let frames = try Runtime.replay(program.compile(), [
            Moment(at: start, replies: ["budgets": budgets]),
            Moment(at: start + 5, press: .init("pin", about: "Claude")),
            Moment(at: start + 6, press: .init("unpin", about: "Claude")),
        ])
        #expect(frames.map { $0["bar.budgets"]?.spoken } == ["Codex 20% spare", "Claude 30% used", "Codex 20% spare"])
        #expect(try #require(frames[0]["menu.budgets"]?.spoken).contains("2 saved resets"))
    }

    @Test func `every metric the studio has becomes something that builds`() throws {
        let metrics: [Block.Topic: [Metric]] = [
            .budget: [.name, .provider, .plan, .used, .outlook, .pace, .perDay, .today, .days, .pastDays, .spend, .models, .chance, .reset, .savedResets],
            .machine: [.name, .cpu, .memory, .disk, .network, .threads, .processes],
            .credit: [.name, .balance, .runway, .spend, .burn, .breakdown],
        ]
        for (topic, all) in metrics {
            let layout = Layout(items: [MenuBarEntry(id: "x", name: "x", columns: [MenuColumn(blocks: all.map { Block($0, about: .each(topic)) })])])
            let move = try #require(LayoutMove.all(layout, Self.machines).first)
            #expect(move.leftOut.isEmpty)
            _ = try ProgramText(name: "x", text: move.text).compile()
        }
    }

    @Test func `work tells what agents cost, and what a percent of each limit is worth`() async throws {
        let folder = FileManager.default.temporaryDirectory.appending(path: "work-\(UUID())")
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: folder) }
        let file = folder.appending(path: "t3.sqlite"), at = Self.now - 3600
        try await DatabaseQueue(path: file.path).write { db in
            try db.execute(sql: """
                CREATE TABLE orchestration_v2_projection_provider_turns (provider_turn_id TEXT, thread_id TEXT, status TEXT, started_at TEXT, completed_at TEXT, payload_json TEXT);
                CREATE TABLE orchestration_v2_projection_threads (thread_id TEXT, project_id TEXT, title TEXT, payload_json TEXT);
                CREATE TABLE projection_projects (project_id TEXT, title TEXT);
                INSERT INTO orchestration_v2_projection_threads VALUES ('one', NULL, 'Offline mode', '{}');
                INSERT INTO orchestration_v2_projection_provider_turns VALUES ('1', 'one', 'running', '\(at.formatted(Date.ISO8601FormatStyle(includingFractionalSeconds: true)))', NULL, '{"nativeTurnRef":{"driver":"codex"}}');
                """)
        }
        let history = try HistoryStore(file: nil)
        func event(_ id: String, _ time: Date) -> UsageEvent { UsageEvent(id: "keeper:\(id)", timestamp: time, account: AccountID(rawValue: "b"), model: "gpt-5", tokens: TokenCounts(input: 1_000_000, output: 0, cacheRead: 0, cacheWrite: 0)) }
        try history.insert([event("1", at + 60), event("2", at - 86_400)])
        let price = ListPrice.of(model: "gpt-5").dollars(TokenCounts(input: 1_000_000, output: 0, cacheRead: 0, cacheWrite: 0))
        let work = try await OwnSources(threads: T3Threads(file: file), now: { Self.own }, history: { history }).read("work")
        let graph = try compile("""
        let work = source("work", every: 1m)
        let agents = for place, one in list(work, "running") { give view: label("{} {2} {}", text(one, "title"), number(one, "spent"), choose { "untold" if missing(number(one, "expected")): "untold" else "told": "told" }) }
        show "bar.x" = views(agents, "view")
        show "menu.x" = label("{0} {0}", number(work, "providers.Codex.elsewhere"), count(list(work, "pieces")))
        """)
        let frame = try #require(Runtime.replay(graph, [Moment(at: 0, replies: ["work": work])]).last)
        #expect(frame["bar.x"]?.spoken == "Offline mode \(price.formatted(.number.precision(.fractionLength(0 ... 2)).locale(Locale(identifier: "en_US")))) untold")
        #expect(frame["menu.x"]?.spoken == "50 1")
        await #expect(throws: ConnectionProblem.self) { try await OwnSources(threads: T3Threads(file: folder.appending(path: "none")), now: { Self.own }, history: { history }).read("work") }
    }

    @Test func `credits an account has left are told apart from having none`() async throws {
        var readings = Self.own.readings
        readings.spareCredits = [AccountID(rawValue: "b"): SpareCredits(balance: 350)]
        let now = OwnSources.Now(at: Self.now, readings: readings)
        let budgets = try await OwnSources(now: { now }, history: { nil }).read("budgets")
        let frame = try #require(Runtime.replay(compile("""
        let budgets = source("budgets", every: 1m)
        func credits(budget) { let rows = for name, one in list(budget, "accounts") { give amount: number(one, "credits") }
          at(rows, 0, "amount") }
        show "bar.x" = label("{} {}", credits(pick("Codex", budgets)), choose { "none" if missing(credits(pick("Claude", budgets))): "none" else "some": "some" })
        """), [Moment(at: 0, replies: ["budgets": budgets])]).last)
        #expect(frame["bar.x"]?.spoken == "350 none")
    }

    @Test func `a machine's past comes as averages over 5 minutes`() async throws {
        var readings = Self.own.readings
        let samples = (0 ..< 60).map { MachineSample(observedAt: Date(timeIntervalSince1970: 3000 + Double($0) * 10), cpuPercent: Double($0 % 30), memoryUsedBytes: 1, memoryTotalBytes: 2) }
        readings.machines = [MachineState(id: "m1", name: "Forge", snapshot: MachineSnapshot(hostname: "forge", observedAt: Self.now, cpuPercent: 0, memoryUsedBytes: 1, memoryTotalBytes: 2), history: samples)]
        let now = OwnSources.Now(at: Self.now, readings: readings)
        guard case let .object(all) = try await OwnSources(now: { now }, history: { nil }).read("machine-history"), case let .list(steps)? = all.values.first else { Issue.record("no history"); return }
        #expect(steps == [3000, 3300].map { .object(["at": .number($0), "cpu": .number(14.5), "memory": .number(50)]) })
    }

    @Test func `a choice the program doesn't follow is told`() throws {
        let block = Block(.used, options: ["count": "down", "look": "bar", "window": "short", "number": "off"])
        let move = try #require(LayoutMove.all(Layout(items: [MenuBarEntry(id: "x", name: "x", menuBar: [block], columns: [MenuColumn(blocks: [block])])]), []).first)
        #expect(move.leftOut == [
            "the choice look: bar of used in the menu bar, which has the usual one", "the choice number: off of used in the menu bar, which has the usual one",
            "the choice window: short of used in the menu bar, which has the usual one", "the choice count: down of used, which has the usual one", "the choice number: off of used, which has the usual one",
        ])
    }

    @Test func `a program stands in for an item only while it runs`() async throws {
        try await withFolder { folder in
            let store = ProgramStore(folder: folder.appending(path: "programs"), data: folder.appending(path: "data"))
            try store.apply("show \"bar.x\" = label(\"x\")", to: "x", base: nil)
            try store.setInstead("x", of: "one")
            let host = await ProgramHost(store: store, outside: Outside(read: { _, _ in .failure("no") }))
            await host.sync()
            #expect(await host.replaced.keys.sorted() == ["one"])
            _ = try store.undo("x")
            await host.sync()
            #expect(await host.replaced.isEmpty)
            try store.setInstead(nil, of: "one")
            #expect(try store.instead().isEmpty)
        }
    }

    @Test func `a file that can't be read is not written over`() async throws {
        try await withFolder { folder in
            let store = ProgramStore(folder: folder, data: folder.appending(path: "data")), file = folder.appending(path: "instead.json")
            try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
            try Data(#"{"one": "x",, }"#.utf8).write(to: file)
            #expect(throws: StoreProblem.self) { try store.setInstead("y", of: "two") }
            #expect(try String(contentsOf: file, encoding: .utf8) == #"{"one": "x",, }"#)
        }
    }
}
