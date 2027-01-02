import Foundation
import GRDB
@testable import HubbarCore
import Testing

/// The engine from the outside: sources are read side by side, and a change to one is felt by that
/// one alone.
@MainActor
struct HubbarEngineTests {
    /// A hub with two Claude accounts and a Codex one, whose providers answer with quotas.
    func answerAsHub(_ web: FakeWeb, _ host: String) throws {
        let (accounts, claude) = try (fixture("auth-files"), fixture("claude-usage"))
        web.answer(host) { request in
            if request.url!.path.hasSuffix("auth-files") { return (200, accounts) }
            let asked = String(decoding: request.httpBody ?? Data(), as: UTF8.self)
            guard asked.contains("oauth") && asked.contains("usage") else { return (200, Data(#"{"status_code":404,"body":""}"#.utf8)) }
            return (200, claude)
        }
    }

    func rig(_ sources: SourceConfig...) throws -> EngineRig {
        try EngineRig(Config(sources: sources), secrets: ["source:hub:management-key": "key"])
    }

    let hub = SourceConfig.cliProxy(url: URL(string: "http://hub.test")!)

    @Test func everyKindIsReadIntoOneView() async throws {
        let credits = SourceConfig(id: "oc", kind: .cloudCredits, options: ["provider": "opencode", "url": "http://credits.test"])
        let rig = try rig(hub, .machine("build", host: "build.test"), credits)
        try answerAsHub(rig.web, "hub.test")
        rig.web.answer("build.test", json: EngineRig.machineJSON("build-01"))
        rig.web.answer("credits.test", json: #"{"remaining": 25}"#)
        rig.engine.start()
        #expect(rig.engine.health == .connecting)
        try await rig.until("all sources answer") { rig.engine.readings.lastSeen.count == 3 }

        let readings = rig.engine.readings
        #expect(readings.accounts.count == 3 && readings.accounts.allSatisfy { $0.sourceID == "hub" })
        #expect(readings.quotas[AccountID(rawValue: "aaaa1111bbbb2222")]?.isEmpty == false)
        #expect(readings.pools.count == 3)
        #expect(readings.machines.map(\.name) == ["build-01"])
        #expect(readings.credits.map(\.remainingDollars) == [25])
        #expect(rig.engine.health.isLive && rig.engine.problem == nil)
        // Quotas read are kept; a quota nobody gave is not made up.
        #expect(try rig.history.quotaSamples(account: AccountID(rawValue: "aaaa1111bbbb2222")).isEmpty == false)
        #expect(try rig.history.quotaSamples(account: AccountID(rawValue: "eeee5555ffff6666")).isEmpty)
    }

    @Test func aFailingSourceLeavesTheOthersAloneAndKeepsItsLastNumbers() async throws {
        let rig = try rig(.machine("a", host: "a.test"), .machine("b", host: "b.test"))
        rig.web.answer("a.test", json: EngineRig.machineJSON("a"))
        rig.web.answer("b.test", json: EngineRig.machineJSON("b"))
        rig.engine.start()
        try await rig.until("both answer, and wait") { rig.engine.readings.machines.count == 2 && rig.clock.waiting == 2 }

        rig.web.answer("a.test") { _ in throw URLError(.cannotConnectToHost) }
        rig.clock.advance(120)
        try await rig.until("a fails and b goes on") {
            rig.engine.readings.health["a"]?.errorMessage != nil && rig.engine.readings.lastSeen["b"] == rig.clock.now
        }
        #expect(rig.engine.readings.machines.map(\.id) == ["a", "b"])
        #expect(rig.engine.health.isLive)
        #expect(rig.engine.problem == "Machine: Nothing answers at a.test. Check that hubbar-node is running and the port is right. Its numbers are from 2 min ago.")

        rig.web.answer("a.test", json: EngineRig.machineJSON("a", cpu: 50))
        try await rig.until("both wait") { rig.clock.waiting == 2 }
        rig.clock.advance(10)
        try await rig.until("a is back") { rig.engine.readings.machines.first?.snapshot.cpuPercent == 50 }
        #expect(rig.engine.problem == nil)
    }

    @Test func whatNeedsEveryMachineWaitsForTheSlowestToAnswerOrFail() async throws {
        let rig = try rig(.machine("quick", host: "quick.test"), .machine("slow", host: "slow.test"), .machine("off", host: "off.test"))
        rig.web.answer("quick.test", json: EngineRig.machineJSON("quick"))
        rig.web.answer("slow.test", json: EngineRig.machineJSON("slow"))
        rig.web.hold("slow.test")
        rig.engine.start()
        var seen: [String]?
        let asked = Task { await rig.engine.machinesAnswered(); seen = rig.engine.readings.machines.map(\.name) }
        try await rig.until("the others answer or fail") { rig.engine.readings.machines.count == 1 && rig.engine.readings.health["off"]?.errorMessage != nil }
        #expect(seen == nil)
        rig.web.letGo("slow.test")
        await asked.value
        #expect(seen == ["quick", "slow"])
        // From then on nothing waits, also not while one fails.
        await rig.engine.machinesAnswered()
    }

    @Test func aRefreshReadsEverySourceNowAndIsOverOnceAllAnsweredOrFailed() async throws {
        let rig = try rig(.machine("a", host: "a.test"), .machine("b", host: "b.test"))
        rig.web.answer("a.test", json: EngineRig.machineJSON("a"))
        rig.web.answer("b.test", json: EngineRig.machineJSON("b"))
        rig.engine.start()
        try await rig.until("both answer, and wait") { rig.engine.readings.machines.count == 2 && rig.clock.waiting == 2 }
        #expect(!rig.engine.refreshing)

        rig.web.answer("a.test", json: EngineRig.machineJSON("a", cpu: 50))
        rig.web.answer("b.test") { _ in throw URLError(.cannotConnectToHost) }
        rig.web.hold("b.test")
        // The clock stands still: only the refresh can bring the new number.
        rig.engine.refresh()
        #expect(rig.engine.refreshing)
        try await rig.until("a is new") { rig.engine.readings.machines.first?.snapshot.cpuPercent == 50 }
        #expect(rig.engine.refreshing)
        rig.web.letGo("b.test")
        try await rig.until("b failed") { rig.engine.readings.health["b"]?.errorMessage != nil }
        #expect(!rig.engine.refreshing)
    }

    @Test func editingOneSourceRestartsOnlyThatOne() async throws {
        let rig = try rig(hub, .machine("build", host: "old.test"))
        try answerAsHub(rig.web, "hub.test")
        rig.web.answer("old.test", json: EngineRig.machineJSON("old"))
        rig.web.answer("new.test", json: EngineRig.machineJSON("new"))
        rig.engine.start()
        try await rig.until("both answer") { rig.engine.readings.lastSeen.count == 2 && rig.clock.waiting == 2 }
        let (hubRequests, before) = (rig.web.requests("hub.test").count, rig.engine.readings)

        #expect(rig.engine.upsertSource(.machine("build", host: "new.test"), secrets: ["token": "t"]) == nil)
        // At once, before anything answers: the hub shows all it did, and the machine starts over.
        #expect(rig.engine.readings.accounts == before.accounts)
        #expect(rig.engine.readings.quotas == before.quotas)
        #expect(rig.engine.readings.health["hub"] == before.health["hub"])
        #expect(rig.engine.readings.health["build"] == .connecting)
        #expect(rig.engine.readings.machines.isEmpty)

        try await rig.until("the new machine answers") { rig.engine.readings.machines.first?.name == "new" }
        #expect(rig.web.requests("hub.test").count == hubRequests)
        #expect(rig.web.requests("new.test").first?.value(forHTTPHeaderField: "Authorization") == "Bearer t")
        #expect(try rig.saved().sources[1].url?.host() == "new.test")
    }

    @Test func anAnswerFromBeforeAChangeIsDropped() async throws {
        let rig = try rig(.machine("build", host: "old.test"))
        rig.web.answer("old.test", json: EngineRig.machineJSON("old"))
        rig.web.answer("new.test", json: EngineRig.machineJSON("new"))
        rig.web.hold("old.test")
        rig.engine.start()
        try await rig.until("the old machine is asked") { !rig.web.requests("old.test").isEmpty }

        #expect(rig.engine.upsertSource(.machine("build", host: "new.test"), secrets: [:]) == nil)
        try await rig.until("the new machine answers") { rig.engine.readings.machines.first?.name == "new" }
        rig.web.letGo("old.test")
        // A machine is asked for its reading, its history, and its agents' runs and requests.
        try await rig.until("the old answer comes in") { rig.web.answered("old.test") == 4 }
        try await Task.sleep(for: .milliseconds(50))
        #expect(rig.engine.readings.machines.map(\.name) == ["new"])
    }

    @Test func aRemovedOrTurnedOffSourceStopsAndLeavesNothing() async throws {
        let rig = try rig(.machine("a", host: "a.test"), .machine("b", host: "b.test"))
        rig.web.answer("a.test", json: EngineRig.machineJSON("a"))
        rig.web.answer("b.test", json: EngineRig.machineJSON("b"))
        #expect(rig.engine.upsertSource(.machine("a", host: "a.test"), secrets: ["token": "t"]) == nil)
        try await rig.until("both answer, and wait") { rig.engine.readings.machines.count == 2 && rig.clock.waiting == 2 }

        #expect(rig.engine.replaceSources([.machine("b", host: "b.test")]).problem == nil)
        #expect(rig.engine.readings.machines.map(\.id) == ["b"])
        #expect(rig.engine.readings.health["a"] == nil)
        #expect(rig.secrets.all["source:a:token"] == nil)
        #expect(try rig.saved().sources.map(\.id) == ["b"])

        var off = SourceConfig.machine("b", host: "b.test")
        off.enabled = false
        #expect(rig.engine.upsertSource(off, secrets: [:]) == nil)
        #expect(rig.engine.readings.machines.isEmpty)
        #expect(rig.engine.health == .idle)

        try await rig.until("nothing waits") { rig.clock.waiting == 0 }
        let asked = rig.web.requests("a.test").count + rig.web.requests("b.test").count
        rig.clock.advance(3600)
        try await Task.sleep(for: .milliseconds(50))
        #expect(rig.web.requests("a.test").count + rig.web.requests("b.test").count == asked)
    }

    @Test func aSourceIsReadAtItsOwnPace() async throws {
        let rig = try rig(.machine("build", host: "build.test", options: ["pollSeconds": "30"]))
        rig.web.answer("build.test", json: EngineRig.machineJSON("build"))
        rig.engine.start()
        try await rig.until("it answers, and waits") { rig.engine.readings.machines.count == 1 && rig.clock.waiting == 1 }
        rig.clock.advance(29)
        #expect(rig.clock.waiting == 1)
        rig.clock.advance(1)
        try await rig.until("it is read again") { rig.engine.lastPoll == rig.clock.now }
    }

    @Test func whatIsMissingIsSaid() async throws {
        let unknown = SourceConfig(id: "x", kind: .init(rawValue: "newer"), options: ["keep": "me"])
        let rig = try EngineRig(Config(sources: [hub, SourceConfig(id: "m", kind: .machine), unknown]))
        rig.engine.start()
        try await rig.until("both fail") { rig.engine.readings.health.values.filter { $0.errorMessage != nil }.count == 2 }
        #expect(rig.engine.readings.health == [
            "hub": .failed("No management key yet. Paste it under Connections."),
            "m": .failed("hubbar-node's address is missing or not one hubbar can use. Check it under Connections."),
        ])
        #expect(rig.engine.health == .failed("No management key yet. Paste it under Connections."))

        // A key that is typed later is all it takes. A kind only a newer version knows is kept.
        try answerAsHub(rig.web, "hub.test")
        #expect(rig.engine.upsertSource(hub, secrets: ["management-key": "key"]) == nil)
        try await rig.until("the hub answers") { rig.engine.readings.health["hub"]?.isLive == true }
        #expect(try rig.saved().sources.last == unknown)
    }

    @Test func aLockedKeychainFailsOnlySourcesAndIsTriedAgainOnAChange() async throws {
        let rig = try rig(hub)
        try answerAsHub(rig.web, "hub.test")
        rig.secrets.trouble.withLock { $0 = .refusesReads }
        rig.engine.start()
        #expect(rig.engine.readings.health["hub"]?.errorMessage?.hasPrefix("Can't read the key from the Keychain") == true)
        rig.secrets.trouble.withLock { $0 = nil }
        rig.engine.reorderAccounts(["b"])
        try await rig.until("the hub answers") { rig.engine.health.isLive }
    }

    @Test func aBrokenConfigIsToldAndNotWrittenOver() throws {
        let rig = try EngineRig(file: "{ not json")
        rig.engine.start()
        #expect(rig.engine.health.errorMessage?.contains("unreadable") == true)
        #expect(rig.engine.upsertSource(hub, secrets: [:]) != nil)
        #expect(rig.engine.replaceSources([]).problem?.hasPrefix("Could not save the sources") == true)
        #expect(try String(contentsOf: rig.file, encoding: .utf8) == "{ not json")
    }

    /// The setup of someone who never changed anything since hubbar's first version.
    @Test func anOldSetupWorksOnAndLosesNothing() async throws {
        let old = #"{"hub":{"url":"http://hub.test"},"usageKeeper":{"url":"http://keeper.test"},"pools":[{"id":"main","name":"Main","accounts":["aaaa1111bbbb2222"],"overflow":"spare"},{"id":"spare","name":"Spare","accounts":["cccc3333dddd4444"]}]}"#
        let rig = try EngineRig(file: old, secrets: ["management-key": "key", "usage-keeper-password": "pw"])
        try answerAsHub(rig.web, "hub.test")
        rig.engine.start()
        try await rig.until("the hub answers") { rig.engine.health.isLive }
        try await rig.until("Usage Keeper is asked") { !rig.web.requests("keeper.test").isEmpty }

        #expect(rig.web.requests("hub.test").first?.value(forHTTPHeaderField: "Authorization") == "Bearer key")
        #expect(rig.engine.readings.pools.prefix(2).map(\.id) == ["main", "spare"])
        #expect(rig.engine.readings.pools[0].accounts == [AccountID(rawValue: "aaaa1111bbbb2222")])
        #expect(rig.engine.readings.pools[0].overflow == "spare")
        #expect(rig.secrets.all == ["source:hub:management-key": "key", "source:hub:usage-keeper-password": "pw"])

        // Only reading wrote nothing; the first change keeps the old file beside the new one.
        #expect(try String(contentsOf: rig.file, encoding: .utf8) == old)
        rig.engine.rename(rig.engine.readings.pools[0], name: "Work", short: "W")
        #expect(rig.engine.editProblem == nil)
        #expect(try String(contentsOf: rig.file.appendingPathExtension("old"), encoding: .utf8) == old)
        let saved = try rig.saved()
        #expect(saved.sources == [.cliProxy(url: URL(string: "http://hub.test")!, usageKeeperURL: URL(string: "http://keeper.test")!)])
        #expect(saved.budgets.map(\.name) == ["Work", "Spare"])
    }

    @Test func budgetsAndOrdersAreSavedAndShownAtOnce() async throws {
        let rig = try rig(hub)
        try answerAsHub(rig.web, "hub.test")
        rig.engine.start()
        try await rig.until("the hub answers") { rig.engine.health.isLive }

        let (one, two) = ("aaaa1111bbbb2222", "cccc3333dddd4444")
        let steps = Config.Budget(id: "main", name: "Main", steps: [.accounts([one]), .accounts([two])])
        #expect(rig.engine.replaceBudgets([steps]) == nil)
        #expect(rig.engine.readings.pools.prefix(2).map(\.id) == ["main", "main/2"])
        #expect(rig.engine.replaceBudgets([Config.Budget(id: "x", name: "X", steps: [])])?.contains("no accounts") == true)

        rig.engine.reorderPools(["main/2", "main"])
        #expect(rig.engine.readings.pools.prefix(2).map(\.id) == ["main/2", "main"])
        rig.engine.reorderAccounts([two])
        #expect(rig.engine.readings.accounts.first?.id.rawValue == two)

        // The second step becomes the first, so its place in the order goes by the new id.
        #expect(rig.engine.replaceBudgets([Config.Budget(id: "main", name: "Main", steps: [.accounts([two])])]) == nil)
        #expect(try rig.saved().poolOrder == ["main"])
        #expect(rig.engine.config == (try rig.saved()))
        rig.engine.reorderPools([])
        #expect(try rig.saved().poolOrder == nil)
    }

    @Test func aTopUpCountsAtOnce() async throws {
        let rig = try rig(SourceConfig(id: "google", kind: .cloudCredits, options: ["provider": "google"]))
        rig.engine.start()
        try await rig.until("it answers") { rig.engine.readings.credits.count == 1 }
        #expect(rig.engine.readings.credits[0].remainingDollars == nil)
        #expect(rig.engine.addCreditTopUp(sourceID: "google", dollars: 40, note: "Dec") == nil)
        try await rig.until("the top-up counts") { rig.engine.readings.credits[0].remainingDollars == 40 }
    }

    @Test func aTestReadsLikePollingAndKeepsNothing() async throws {
        let rig = try rig(hub)
        try answerAsHub(rig.web, "hub.test")
        rig.web.answer("node.test", json: EngineRig.machineJSON("node"))

        // The saved key serves until another is typed.
        #expect(await rig.engine.testSource(hub, secrets: ["management-key": ""]).words == "Connected. 3 accounts.")
        #expect(await rig.engine.testSource(hub, secrets: ["management-key": "typed"]).ok)
        #expect(Set(rig.web.requests("hub.test").compactMap { $0.value(forHTTPHeaderField: "Authorization") }) == ["Bearer key", "Bearer typed"])
        #expect(await rig.engine.testSource(.machine("new", host: "node.test"), secrets: [:]).words == "Connected to node: 8 cores, 1 disk.")

        #expect(rig.engine.readings == HubbarEngine.Readings())
        #expect(rig.secrets.all == ["source:hub:management-key": "key"])
        #expect(try rig.history.machineSamples(machineID: "new", since: .distantPast).isEmpty)
        #expect(try rig.history.quotaSamples(account: AccountID(rawValue: "aaaa1111bbbb2222")).isEmpty)
    }

    @Test func anAlertIsToldOnceAndRemembered() async throws {
        let rig = try rig(.machine("build", host: "build.test", options: ["alertDisk": "90"]))
        rig.web.answer("build.test", json: EngineRig.machineJSON("build"))
        rig.engine.start()
        try await rig.until("it answers, and waits") { rig.engine.readings.machines.count == 1 && rig.clock.waiting == 1 }
        rig.clock.advance(10)
        try await rig.until("it answers again") { rig.engine.lastPoll == rig.clock.now }
        #expect(rig.told == ["machine:build:disk"])
        #expect(rig.engine.alerts.map(\.id) == ["machine:build:disk"])
        #expect(rig.held.ids.withLock { $0 } == ["machine:build:disk"])
    }

    /// The forecast of a hub stands while a machine is edited, and follows a budget as it changes.
    @Test func forecastsStandWhileAnotherSourceIsEdited() async throws {
        let rig = try rig(hub, .machine("build", host: "build.test"))
        try answerAsHub(rig.web, "hub.test")
        rig.web.answer("build.test", json: EngineRig.machineJSON("build"))
        let one = AccountID(rawValue: "aaaa1111bbbb2222")
        for day in 1 ... 6 {
            let start = rig.clock.now.addingTimeInterval(Double(-day) * 86_400)
            try rig.history.record([0.0, 5].map { used in
                QuotaSample(account: one, observedAt: start + used * 60, window: QuotaWindow(length: .weekly, usedPercent: Double(10 * (6 - day)) + used, resetsAt: rig.clock.now + 86_400))
            })
        }
        rig.engine.start()
        try await rig.until("there are stats") { rig.engine.stats[one.rawValue] != nil }

        #expect(rig.engine.upsertSource(.machine("build", host: "build.test", options: ["pollSeconds": "60"]), secrets: [:]) == nil)
        #expect(rig.engine.stats[one.rawValue] != nil)

        #expect(rig.engine.replaceBudgets([Config.Budget(id: "main", name: "Main", steps: [.accounts([one.rawValue])])]) == nil)
        try await rig.until("the budget has stats, without waiting for a read") { rig.engine.stats["main"] != nil }
        #expect(rig.engine.stats[one.rawValue] == nil)
    }

    @Test func addingSourcesLeavesTheOnesThereAlone() async throws {
        let usage = try fixture("antigravity-usage")
        let rig = try EngineRig(Config(sources: [.machine("build", host: "build.test")]), runCommand: { _, _, _ in CommandOutput(exitCode: 0, stdout: usage) })
        rig.web.answer("build.test", json: EngineRig.machineJSON("build"))
        rig.engine.start()
        try await rig.until("the machine answers") { rig.engine.readings.machines.count == 1 }
        let asked = rig.web.requests("build.test").count

        #expect(rig.engine.upsertSource(SourceConfig(id: "agy", kind: .antigravity, options: ["cliPath": "/fake/agy"]), secrets: [:]) == nil)
        try await rig.until("Antigravity answers") { rig.engine.readings.accounts.count == 2 }
        #expect(rig.web.requests("build.test").count == asked)
        #expect(try rig.saved().sources.map(\.id) == ["build", "agy"])
        let account = try #require(rig.engine.readings.accounts.first { rig.engine.readings.quotas[$0.id]?.isEmpty == false })
        #expect(try !rig.history.quotaSamples(account: account.id).isEmpty)
    }

    @Test func sourcesAreShownWhenTheHistoryCannotBeOpened() async throws {
        let rig = try EngineRig(Config(sources: [.machine("build", host: "build.test")]), historyOpens: false)
        rig.web.answer("build.test", json: EngineRig.machineJSON("build"))
        rig.engine.start()
        try await rig.until("the machine answers") { rig.engine.readings.machines.count == 1 }
        #expect(rig.engine.health.isLive)
        #expect(rig.engine.problem?.hasPrefix("Could not open the local history store") == true)
        #expect(rig.engine.addCreditTopUp(sourceID: "x", dollars: 5, note: nil) == "Local history store is unavailable.")
    }

    @Test func aRefusedUsageKeeperIsToldAndTriedAgainWhenAsked() async throws {
        let keeper = SourceConfig.cliProxy(url: URL(string: "http://hub.test")!, usageKeeperURL: URL(string: "http://keeper.test")!)
        let rig = try EngineRig(Config(sources: [keeper]), secrets: ["source:hub:management-key": "key", "source:hub:usage-keeper-password": "pw"])
        try answerAsHub(rig.web, "hub.test")
        rig.web.answer("keeper.test") { _ in (401, Data()) }
        rig.engine.start()
        try await rig.until("the refusal is told") { rig.engine.problem == "Usage Keeper refused the password." }
        try await rig.until("the hub answers all the same") { rig.engine.readings.accounts.count == 3 }

        let events = try fixture("keeper-events")
        rig.web.answer("keeper.test") { request in
            let isLastPage = request.url!.query()?.contains("cursor=older-page") == true
            return (200, isLastPage ? Data(#"{"events": [], "has_more": false}"#.utf8) : events)
        }
        rig.engine.syncHistoryNow()
        try await rig.until("the problem is gone") { rig.engine.problem == nil && rig.engine.health.isLive }
        #expect(try rig.history.events(from: date("2026-11-28T00:00:00Z"), to: date("2026-11-29T00:00:00Z")).count == 2)
    }

    @Test func aHistoryThatStopsWorkingIsToldWhileNumbersGoOn() async throws {
        let folder = FileManager.default.temporaryDirectory.appending(path: "hubbar-tests-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: folder) }
        let file = folder.appending(path: "history.sqlite")
        let credits = SourceConfig(id: "oc", kind: .cloudCredits, options: ["provider": "opencode", "url": "http://credits.test"])
        let rig = try EngineRig(Config(sources: [hub, .machine("build", host: "build.test"), credits]), secrets: ["source:hub:management-key": "key"], historyFile: file)
        try await DatabaseQueue(path: file.path).write { db in
            for table in try String.fetchAll(db, sql: "SELECT name FROM sqlite_master WHERE type = 'table' AND name NOT LIKE 'sqlite_%'") {
                try db.execute(sql: "DROP TABLE \"\(table)\"")
            }
        }
        try answerAsHub(rig.web, "hub.test")
        rig.web.answer("build.test", json: EngineRig.machineJSON("build"))
        rig.web.answer("credits.test", json: #"{"remaining": 25}"#)
        rig.engine.start()
        try await rig.until("all sources answer") { rig.engine.readings.lastSeen.count == 3 }

        #expect(rig.engine.readings.accounts.count == 3 && rig.engine.readings.credits.map(\.remainingDollars) == [25])
        #expect(rig.engine.readings.machines.map(\.name) == ["build"])
        #expect(rig.engine.problem?.hasPrefix("Could not update machine history") == true)
        #expect(rig.engine.addCreditTopUp(sourceID: "oc", dollars: 5, note: nil)?.hasPrefix("Could not save credit top-up") == true)

        // Each source tells its own, so one that goes takes its problem along.
        #expect(try rig.engine.replaceSources(rig.saved().sources.filter { $0.id != "build" }).problem == nil)
        #expect(rig.engine.problem?.hasPrefix("Could not store a quota reading") == true)
        #expect(try rig.engine.replaceSources(rig.saved().sources.filter { $0.id != "hub" }).problem == nil)
        #expect(rig.engine.problem?.contains("credit") == true)
    }

    @Test func anOrderThatCannotBeSavedIsToldAndNotShown() throws {
        let rig = try rig(.machine("build", host: "build.test"))
        rig.engine.start()
        let folder = rig.file.deletingLastPathComponent().path
        try FileManager.default.setAttributes([.posixPermissions: 0o500], ofItemAtPath: folder)
        defer { try? FileManager.default.setAttributes([.posixPermissions: 0o700], ofItemAtPath: folder) }
        rig.engine.reorderPools(["b", "a"])
        #expect(rig.engine.editProblem?.hasPrefix("Could not save budget order") == true)
        #expect(rig.engine.config.poolOrder == nil)
    }

    @Test func shadowSyncUsesTheExistingBatchAndLeavesForecastsAlone() async throws {
        let dir = FileManager.default.temporaryDirectory.appending(path: UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: dir) }
        let source = SourceConfig.cliProxy(url: URL(string: "http://hub.test")!, usageKeeperURL: URL(string: "http://keeper.test")!)
        let rig = try EngineRig(Config(sources: [source]), secrets: [
            "source:hub:management-key": "key", "source:hub:usage-keeper-password": "pw"
        ], evaluationFolder: dir)
        try answerAsHub(rig.web, "hub.test")
        rig.web.hold("keeper.test")
        rig.web.answer("keeper.test", json: #"{"events":[],"has_more":false}"#)
        rig.engine.start()
        try await rig.until("hub available") { rig.engine.readings.accounts.count == 3 }
        let original = rig.engine.readings
        rig.web.letGo("keeper.test")
        try await rig.until("completed a local shadow evaluation") { rig.engine.evaluationReport != nil }
        #expect(rig.engine.readings == original)
        #expect(rig.engine.problem == nil)
        #expect(rig.web.requests("keeper.test").filter { $0.url?.path.hasSuffix("/events") == true }.count == 1)
        guard case .missingCoverage = rig.engine.evaluationReport?.simulated else {
            Issue.record("A first observation cannot prove continuous coverage")
            return
        }
    }
}
