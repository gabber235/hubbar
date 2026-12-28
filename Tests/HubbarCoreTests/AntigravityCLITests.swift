import Foundation
import Testing
@testable import HubbarCore

struct AntigravityCLITests {
    let now = date("2026-12-05T00:00:00Z")

    @Test func decodesGroupsWithHighPrecisionAndUntouchedEpochZeroWindows() throws {
        let data = try fixture("antigravity-usage")
        let cli = AntigravityCLI(sourceID: "antigravity")
        let snapshot = try cli.decode(data, observedAt: now)

        #expect(snapshot.sourceID == "antigravity")
        #expect(snapshot.accounts.count == 2)

        let gemini = try #require(snapshot.accounts.first { $0.id == AccountID(rawValue: "antigravity:gemini-models") })
        #expect(gemini.provider == .antigravity)
        #expect(gemini.label == "Gemini Models")
        #expect(gemini.status == .active)
        #expect(gemini.sourceID == "antigravity")
        #expect(snapshot.plans[gemini.id] == "Antigravity")

        let geminiWindows = try #require(snapshot.quotas[gemini.id])
        #expect(geminiWindows.count == 2)
        // Sorted shortest-first: 5h then weekly.
        #expect(geminiWindows[0].length == .fiveHours)
        #expect(abs(geminiWindows[0].usedPercent - 2.00666785240173) < 1e-6)
        #expect(geminiWindows[0].resetsAt == date("2026-12-05T04:31:32Z"))

        #expect(geminiWindows[1].length == .weekly)
        #expect(abs(geminiWindows[1].usedPercent - 1.0016679763794) < 1e-6)
        #expect(geminiWindows[1].resetsAt == date("2026-12-11T23:31:32Z"))

        let thirdParty = try #require(snapshot.accounts.first { $0.id == AccountID(rawValue: "antigravity:claude-and-gpt-models") })
        let thirdPartyWindows = try #require(snapshot.quotas[thirdParty.id])
        // Epoch 0 reset_time means the window has not started yet.
        #expect(thirdPartyWindows.allSatisfy { $0.usedPercent == 0 && $0.resetsAt == nil })
    }

    @Test func detectsActiveGroupWhenUsedPercentIncreases() throws {
        let data = try fixture("antigravity-usage")
        let cli = AntigravityCLI(sourceID: "antigravity")
        let geminiID = AccountID(rawValue: "antigravity:gemini-models")
        let previous: [AccountID: [QuotaWindow]] = [
            geminiID: [
                QuotaWindow(length: .fiveHours, usedPercent: 1.5, resetsAt: date("2026-12-05T04:31:32Z")),
                QuotaWindow(length: .weekly, usedPercent: 0.8, resetsAt: date("2026-12-11T23:31:32Z")),
            ],
        ]
        let snapshot = try cli.decode(data, observedAt: now, previousQuotas: previous)
        #expect(snapshot.activeAccounts == [geminiID])
    }

    @Test func marksExhaustedGroupUnavailableUntilEarliestReset() throws {
        let json = Data("""
        {
          "status": "SUCCESS",
          "command": {
            "name": "usage",
            "data": {
              "groups": [{
                "name": "Gemini Models",
                "buckets": [
                  {"window": "5h", "remaining_fraction": 0.0, "reset_time": "2026-12-05T04:00:00Z"},
                  {"window": "weekly", "remaining_fraction": 0.5, "reset_time": "2026-12-11T23:00:00Z"}
                ]
              }]
            }
          }
        }
        """.utf8)
        let snapshot = try AntigravityCLI().decode(json, observedAt: now)
        #expect(snapshot.accounts.first?.status == .unavailable(until: date("2026-12-05T04:00:00Z")))
    }

    @Test func pollInvokesRunnerAndHandlesFailures() async throws {
        let data = try fixture("antigravity-usage")
        let ok = AntigravityCLI(executablePath: "/fake/agy") { exe, args, _ in
            #expect(exe == "/fake/agy")
            #expect(args == ["usage", "--json"])
            return CommandOutput(exitCode: 0, stdout: data)
        }
        let snapshot = try await ok.poll(now: now)
        #expect(snapshot.accounts.count == 2)

        let failed = AntigravityCLI(executablePath: "/fake/agy") { _, _, _ in
            CommandOutput(exitCode: 2, stdout: Data(), stderr: Data("not logged in\n".utf8))
        }
        await #expect(throws: SourceError.cliFailed(exitCode: 2, stderr: "not logged in")) {
            _ = try await failed.poll(now: now)
        }

        let badStatus = Data(#"{"status":"ERROR","command":{"data":{"groups":[]}}}"#.utf8)
        #expect(throws: SourceError.self) {
            _ = try ok.decode(badStatus, observedAt: now)
        }
        #expect(throws: SourceError.self) {
            _ = try ok.decode(Data("not json".utf8), observedAt: now)
        }
    }

    @Test func parsesWindowLengthsAndDiscoversExecutable() {
        #expect(AntigravityCLI.windowLength("5h") == .fiveHours)
        #expect(AntigravityCLI.windowLength("weekly") == .weekly)
        #expect(AntigravityCLI.windowLength("24h") == .seconds(86_400))
        #expect(AntigravityCLI.windowLength("30d") == .seconds(30 * 86_400))
        #expect(AntigravityCLI.windowLength("90m") == .seconds(5_400))
        #expect(AntigravityCLI.windowLength("unknown") == .weekly)
        #expect(AntigravityCLI.slug("Gemini Models") == "gemini-models")
        #expect(AntigravityCLI.slug("!!!") == "group")

        let found = AntigravityCLI.discoverExecutable(
            configuredPath: nil,
            searchPaths: ["/missing/agy", "/opt/homebrew/bin/agy"],
            isExecutable: { $0 == "/opt/homebrew/bin/agy" }
        )
        #expect(found == "/opt/homebrew/bin/agy")

        let configured = AntigravityCLI.discoverExecutable(
            configuredPath: "/custom/agy",
            searchPaths: [],
            isExecutable: { $0 == "/custom/agy" }
        )
        #expect(configured == "/custom/agy")
    }

    @Test func runProcessHandlesMissingExecutableLargeOutputTimeoutAndCancellation() async throws {
        // Missing executable throws cliNotFound cleanly without crashing libdispatch.
        await #expect(throws: SourceError.cliNotFound("/nonexistent/hubbar-missing-agy")) {
            _ = try await AntigravityCLI.runProcess(
                executable: "/nonexistent/hubbar-missing-agy",
                arguments: [],
                timeout: .seconds(5)
            )
        }

        // Large output (>128 KB) drains concurrently without deadlocking on the OS pipe buffer.
        // The time is only there to end a deadlock: a busy machine may start the command late.
        let large = try await AntigravityCLI.runProcess(
            executable: "/bin/sh",
            arguments: ["-c", "head -c 140000 /dev/zero | tr '\\0' 'a'"],
            timeout: .seconds(60)
        )
        #expect(large.exitCode == 0)
        #expect(large.stdout.count == 140_000)

        // Hanging process times out cleanly.
        await #expect(throws: SourceError.timeout("sleep")) {
            _ = try await AntigravityCLI.runProcess(
                executable: "/bin/sleep",
                arguments: ["5"],
                timeout: .milliseconds(150)
            )
        }

        // Cancelling the calling Task terminates the subprocess cleanly.
        let task = Task {
            try await AntigravityCLI.runProcess(
                executable: "/bin/sleep",
                arguments: ["5"],
                timeout: .seconds(5)
            )
        }
        try await Task.sleep(for: .milliseconds(50))
        task.cancel()
        do {
            _ = try await task.value
            Issue.record("Expected cancelled task to throw")
        } catch {
            // Cancellation terminates the child and throws CancellationError or non-zero exit.
        }
    }
}
