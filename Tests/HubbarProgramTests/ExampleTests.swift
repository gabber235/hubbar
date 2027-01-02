import Foundation
import HubbarSample
import Testing
@testable import HubbarProgram

/// The usage and development examples, over one made up morning.
struct ExampleTests {
    private func usage(_ recording: Recording) throws -> Frame { try #require(Simulation(Sample.usageProgram.compile(), recording).steps.last).frame }
    private func menu(_ frame: Frame, _ name: String) throws -> String { try #require(frame["menu.\(name)"]).spoken }

    @Test func `usage tells what is left after the agents at work, in days and in work of your own`() throws {
        // 38% used, and 70 dollars at 10 a percent in the coming hour.
        let frame = try usage(Sample.usageRecording())
        #expect(frame["bar.usage"]?.spoken == "Cl 55% 62→55% Co 76% 76%")
        let menu = try menu(frame, "usage")
        // 7, 15, 16 and 14 are 52 of the 55 left; the last 4 no longer fit.
        #expect(menu.contains("Enough for 3.9 usual days"))
        #expect(menu.contains("At work $64 an hour now"))
        #expect(menu.contains("Offline mode on atlas $160"))
        #expect(menu.contains("Rename everything on atlas $90"))
        #expect(menu.contains("Usual Search that forgives typos −3.8%"))
        // Beside a size stands the other work that took about as much.
        #expect(menu.contains("2 threads wait and go on by themselves"))
        let beside = try #require(frame["menu.usage"]).details.map(\.spoken)
        #expect(beside.contains("Lately about this much Dates in the reader's own zone 2.6% Search that forgives typos 3.8% Import from a spreadsheet 5.2% Faster start 7.1%"))
        #expect(beside.contains("Waiting Search in every language for the checks of atlas#48 Tidy the archive for what it started"))
        #expect(menu.contains("1 saved reset"))
        #expect(menu.contains("12% of Claude's use"))
    }

    @Test func `usage tells beside the past days what took most, and what it was for`() throws {
        let beside = try #require(usage(Sample.usageRecording())["menu.usage"]).details.map(\.spoken)
        let most = try #require(beside.first { $0.hasPrefix("What took most") })
        #expect(most.hasPrefix("What took most past 7 days $500"))
        // New input is a dollar of the 500, too little to tell.
        #expect(most.contains("Cache writes") && most.contains("Cache reads") && !most.contains("New input"))
        #expect(most.contains("A calendar for the team $118 24%"))
        // The six that took most are 446 of the 500. The seventh is part of the rest.
        #expect(most.contains("Everything else $54 11%") && !most.contains("Search that forgives typos"))
        #expect(!most.contains("estimate"))
    }

    @Test func `usage leads with the 5 hours when those are what holds you back`() throws {
        let frame = try usage(Sample.usageRecording(short: 92))
        #expect(frame["bar.usage"]?.spoken.hasPrefix("Cl 0% 5h 0%") == true)
        #expect(try menu(frame, "usage").contains("5-hour limit almost full Only small things fit in the next 2h 30m"))
    }

    @Test func `a limit that is close is not out, and tells what will fill it`() throws {
        // 81% of the 5 hours is used, and the agents will take 23% more.
        let menu = try menu(usage(Sample.usageRecording(short: 81)), "usage")
        #expect(menu.contains("Agents will fill the 5 hours"))
        #expect(!menu.contains("Out until"))
        #expect(menu.contains("If you start something now"))
    }

    @Test func `a budget that can't be read leaves the others as they were`() throws {
        var recording = Sample.usageRecording()
        guard case var .object(budgets)? = recording.moments[0].replies["budgets"] else { return }
        budgets["Codex"] = .object(["id": .text("x"), "place": .number(1), "provider": .text("Claude"), "short": .text("Co")])
        recording.moments[0].replies["budgets"] = .object(budgets)
        let frame = try usage(recording)
        #expect(frame["bar.usage"]?.spoken == "Cl 55% 62→55%")
        #expect(try menu(frame, "usage").contains("Enough for 3.9 usual days"))
        #expect(try menu(frame, "usage").contains("not read yet"))
    }

    @Test func `usage tells of credits once a budget is out, and shows the budget you press`() throws {
        let frame = try usage(Sample.usageRecording(credits: 350, pressing: "Codex"))
        #expect(frame["bar.usage"]?.spoken.hasSuffix("Co 350") == true)
        let menu = try menu(frame, "usage")
        #expect(menu.contains("350 credits after that"))
        #expect(menu.contains("Out until"))
    }

    @Test func `usage works without knowing what agents do, and says so`() throws {
        var recording = Sample.usageRecording()
        recording.moments[0].replies["work"] = nil
        recording.moments[0].failures["work"] = "T3 Code keeps no threads on this Mac"
        let frame = try usage(recording)
        #expect(frame["bar.usage"]?.spoken == "Cl 62% 62% Co 76% 76%")
        #expect(try menu(frame, "usage").contains("T3 Code keeps no threads on this Mac"))
    }

    @Test func `development shows what just happened, and opens on the page of that`() throws {
        let recording = Sample.developmentRecording()
        var moments = recording.moments
        // The check that failed 5 minutes ago weighs more than the pod.
        moments.append(Moment(at: moments[0].at + 2, open: ["development"]))
        let steps = try Simulation(Sample.developmentProgram.compile(), Recording(moments: moments)).steps
        let frame = try #require(steps.last).frame
        #expect(frame["bar.development"]?.spoken == "atlas #44 tests failed")
        let menu = try menu(frame, "development")
        #expect(menu.contains("1 ready, 2 failing, 5 open"))
        #expect(menu.contains("Asked of you"))
        #expect(menu.contains("2 of 3 pass"))
        // What asks the least of you comes last, and what runs is told apart.
        let titles = ["Search that forgives typos", "Offline mode", "Import from a spreadsheet", "Move to the new payment page", "Checks at work", "Faster start"]
        let places = titles.compactMap { menu.range(of: $0)?.lowerBound }
        #expect(places.count == titles.count && places == places.sorted())
    }

    @Test func `development tells what is wrong in the cluster`() throws {
        let frame = try #require(Simulation(Sample.developmentProgram.compile(), Sample.developmentRecording(page: "cluster")).steps.last).frame
        let menu = try menu(frame, "development")
        for words in ["2 problems shop checkout-0 CrashLoopBackOff", "web site 1 of 2 up", "Restarted today", "OOMKilled", "orders"] { #expect(menu.contains(words), "\(words) in \(menu)") }
    }

    @Test func `development says when a feed went quiet, and that nothing was read yet`() throws {
        var moments = Sample.developmentRecording(page: "github").moments
        moments.append(Moment(at: moments[0].at + 600))
        let old = try #require(Simulation(Sample.developmentProgram.compile(), Recording(moments: moments)).steps.last).frame
        #expect(try menu(old, "development").contains("ago: its script stopped"))
        moments[0].replies["github"] = nil
        moments[0].failures["github"] = "there is no such file"
        let none = try #require(Simulation(Sample.developmentProgram.compile(), Recording(moments: moments)).steps.last).frame
        #expect(try menu(none, "development").contains("GitHub can't be read"))
    }

    @Test func `pressing a pull request asks to open it, and nothing else`() throws {
        var moments = Sample.developmentRecording(page: "github").moments
        moments.append(Moment(at: moments[1].at + 1, press: .init("open", about: "studio/atlas#44")))
        let frame = try #require(Simulation(Sample.developmentProgram.compile(), Recording(moments: moments)).steps.last).frame
        #expect(frame.asking?.request.description == "open(url: https://github.test/studio/atlas/pull/44)")
    }
}
