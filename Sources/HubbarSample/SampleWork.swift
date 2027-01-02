import Foundation
import HubbarProgram

/// What the usage and development programs would read on one made up morning.
public extension Sample {
    static let usageProgram = ProgramText(name: "usage", text: Library.examples["usage"] ?? "")
    static let developmentProgram = ProgramText(name: "development", text: Library.examples["development"] ?? "")

    private static let at = now.timeIntervalSince1970
    private static let day = 86_400.0

    /// Two budgets and what is worked on. `used` is of Claude's week, `short` of its 5 hours.
    static func usageRecording(used: Double = 38, short: Double = 20, credits: Double? = nil, pressing budget: String? = nil) -> Recording {
        let midnight = today.timeIntervalSince1970
        func limit(_ name: String, _ used: Double, in left: Double, of length: Double) -> JSON {
            .object(["name": .text(name), "used": .number(used), "resets_at": .number(at + left), "seconds": .number(length)])
        }
        func plan(_ place: Double, _ provider: String, _ limits: [String: JSON], wanted: [Double], past: [Double], more: [String: JSON] = [:]) -> JSON {
            .object([
                "id": .text(provider), "place": .number(place), "provider": .text(provider), "short": .text(String(provider.prefix(2))), "plan": .text("Max"), "in_use": .flag(place == 0), "limits": .object(limits),
                "held_by": limits["5-hour"] != nil && short >= 80 ? .text("5-hour") : limits["main"].flatMap { place == 1 && credits != nil ? $0 : nil } != nil ? .text("Weekly") : .null,
                "accounts": .object(["studio": .object(["provider": .text(provider), "in_use": .flag(true), "limits": .object(limits)].merging(more) { $1 })]),
                "forecast": .object(["used_today": .number(4), "run_out_chance": .number(30), "spare": .number(12), "days": .list(wanted.enumerated().map { .object(["start": .number(midnight + Double($0.offset) * day), "usual": .number($0.element), "wanted": .number($0.element)]) })]),
                "spending": .object(["in_dollars": .flag(true), "dollars_per_percent": .number(10), "days": .list(past.enumerated().map { .object(["start": .number(midnight + Double($0.offset - past.count + 1) * day), "amount": .number($0.element * 10)]) })]),
            ])
        }
        let week = limit("Weekly", used, in: 4 * day, of: 7 * day), hours = limit("5-hour", short, in: 9000, of: 18_000)
        let codex = limit("Weekly", credits == nil ? 24 : 100, in: 5 * day, of: 7 * day)
        let budgets = JSON.object([
            "Claude": plan(0, "Claude", ["main": week, "Weekly": week, "5-hour": hours], wanted: [7, 15, 16, 14, 4], past: [12, 15, 9, 14, 16, 3, 1, 13, 17, 11, 15, 14, 2, 4], more: ["saved_resets": .number(1)]),
            "Codex": plan(1, "Codex", ["main": codex, "Weekly": codex], wanted: [2, 6, 7, 6, 5, 3], past: [4, 6, 5, 7, 3, 0, 0, 6, 8, 5, 4, 6, 1, 2], more: credits.map { ["credits": .number($0)] } ?? [:]),
        ])
        let done: [(String, Double)] = [
            ("Fix a typo in the welcome mail", 4), ("Sort the settings", 9), ("Try a darker theme", 14), ("Dates in the reader's own zone", 26), ("Search that forgives typos", 38),
            ("Import from a spreadsheet", 52), ("Faster start", 71), ("A calendar for the team", 118), ("Move to the new payment page", 240),
        ]
        /// `lately` is what it took in each 3 minutes of the last hour and a half, and `helped` what its helpers did.
        func piece(_ title: String, _ dollars: Double, running: Bool, on machine: String = "atlas", lately: [Double] = [], helped: [Double] = [], times: [(Double, Double)] = []) -> JSON {
            let steps = lately.indices.map { place -> JSON in
                let start = at - 5400 + Double(place) * 180
                return .object(["start": .number(start), "end": .number(start + 180), "own": .number(lately[place]), "helpers": .number(helped.indices.contains(place) ? helped[place] : 0)])
            }
            return .object([
                "id": .text(title), "title": .text(title), "machine": .text(machine), "start": .number(at - 3 * day), "last": .number(at), "running": .flag(running), "runs": .number(4), "helpers": .number(1), "worked": .number(5400),
                "dollars": .object(["Claude": .number(dollars), "Codex": .number(dollars / 4)]), "lately": .object(steps.isEmpty ? [:] : ["Claude": .list(steps)]),
                "times": .list(times.map { .object(["start": .number(at - $0.0 * 60), "end": .number(at - $0.1 * 60)]) }),
            ])
        }
        func run(_ title: String) -> JSON {
            .object(["piece": .text(title), "title": .text(title), "provider": .text("Claude"), "since": .number(at - 1500), "spent": .number(12), "helper": .flag(false)])
        }
        func none(_ count: Int) -> [Double] { Array(repeating: 0, count: count) }
        let most: [(String, Double)] = [("A calendar for the team", 118), ("Offline mode", 104), ("Faster start", 71), ("Rename everything", 60), ("Import from a spreadsheet", 52), ("New onboarding", 41), ("Search that forgives typos", 38)]
        let kinds: [(String, Double)] = [("Cache writes", 240), ("Cache reads", 160), ("Output", 99), ("New input", 1), ("Web searches", 0)]
        let work = JSON.object([
            "providers": .object(["Claude": .object([
                "running": .number(4), "elsewhere": .number(12), "divided": .number(0), "pace": .number(64), "next_hour": .number(70), "week": .number(500),
                "kinds": .list(kinds.map { .object(["name": .text($0.0), "dollars": .number($0.1)]) }), "most": .list(most.map { .object(["id": .text($0.0), "title": .text($0.0), "dollars": .number($0.1)]) }),
            ])]),
            "waiting": .list([
                .object(["piece": .text("w1"), "title": .text("Search in every language"), "machine": .text("forge"), "provider": .text("Claude"), "for": .text("checks"), "about": .text("atlas#48"), "since": .number(at - 900)]),
                .object(["piece": .text("w2"), "title": .text("Tidy the archive"), "machine": .text("atlas"), "provider": .text("Claude"), "for": .text("task"), "since": .number(at - 2400)]),
            ]),
            "running": .list([run("Offline mode"), run("Offline mode"), run("New onboarding"), run("Rename everything")]),
            "pieces": .list([
                piece("Offline mode", 160, running: true, lately: none(6) + [1, 2.2, 1.4, 0.8, 0, 0, 0.6, 1.8, 2.4, 1.2, 0.9, 1.5, 2, 1.1, 0.7, 0.4, 1.3, 1.9, 2.1, 0.8, 1, 1.6, 2.2, 1.4], helped: none(16) + [0.8, 1.6, 2, 2.2, 1.4, 0.6], times: [(74, 58), (55, 0)]),
                piece("New onboarding", 60, running: true, on: "forge", lately: none(20) + [3, 1.2, 0.5, 0.9, 1.4, 0.6, 1.1, 0.4, 0.8, 1], times: [(30, 0)]),
                piece("Rename everything", 90, running: true, lately: [0.3, 0.5, 0.4, 0.2] + none(18) + [0.6, 0.9, 0.3, 0.2, 0, 0.5, 0.4, 0.7], times: [(90, 76), (25, 0)]),
            ] + done.map { piece($0.0, $0.1, running: false) }),
            "rates": .object(["Claude": .object(["Weekly": .number(10), "5-hour": .number(3)]), "Codex": .object(["Weekly": .number(8)])]),
        ])
        let prepaid = JSON.object(["API": .object(["id": .text("api"), "provider": .text("Anthropic"), "left": .number(42.5), "month": .number(61), "today": .number(1.2), "days_left": .number(21)])])
        return Recording(moments: [Moment(at: at, replies: ["budgets": budgets, "work": work, "credits": prepaid], zone: "UTC")] + (budget.map { [Moment(at: at + 1, press: .init("budget", about: $0))] } ?? []))
    }

    /// Three machines, some pull requests and a small cluster in which one pod is down.
    static func developmentRecording(page: String? = nil) -> Recording {
        func checks(_ state: String, failed: [String] = [], done: Double = 9, ended: Double = 7200) -> JSON {
            .object(["state": .text(state), "total": .number(9), "done": .number(done), "failed": .list(failed.map(JSON.text)), "ended": .number(at - ended)])
        }
        func pull(_ repo: String, _ number: Double, _ title: String, _ checks: JSON, updated: Double, more: [String: JSON] = [:]) -> (String, JSON) {
            ("studio/\(repo)#\(Int(number))", .object([
                "repo": .text(repo), "number": .number(number), "title": .text(title), "url": .text("https://github.test/studio/\(repo)/pull/\(Int(number))"), "updated": .number(at - updated),
                "draft": .flag(false), "conflict": .flag(false), "ready": .flag(false), "review": .text(""), "checks": checks,
            ].merging(more) { $1 }))
        }
        func branch(_ repo: String, _ message: String, _ checks: JSON) -> (String, JSON) {
            ("studio/\(repo)", .object(["repo": .text(repo), "branch": .text("main"), "message": .text(message), "url": .text("https://github.test/studio/\(repo)/actions"), "checks": checks]))
        }
        let github = JSON.object([
            "at": .number(at - 30),
            "pulls": .object(Dictionary(uniqueKeysWithValues: [
                pull("atlas", 41, "Search that forgives typos", checks("passed", ended: 5000), updated: 4800, more: ["ready": .flag(true)]),
                pull("atlas", 44, "Offline mode", checks("failed", failed: ["tests"], ended: 300), updated: 280),
                pull("forge", 12, "Import from a spreadsheet", checks("failed", failed: ["lint", "tests"]), updated: 90_000),
                pull("forge", 15, "Faster start", checks("running", done: 5), updated: 240),
                pull("harbor", 7, "Move to the new payment page", checks("passed"), updated: 200_000, more: ["conflict": .flag(true)]),
            ])),
            "asked": .object(Dictionary(uniqueKeysWithValues: [pull("harbor", 9, "Dates in the reader's own zone", checks("passed"), updated: 9000)])),
            "branches": .object(Dictionary(uniqueKeysWithValues: [branch("atlas", "Sort the settings", checks("passed")), branch("forge", "Try a darker theme", checks("failed", failed: ["deploy"])), branch("harbor", "Release 2.4", checks("passed"))])),
        ])
        func space(_ memory: Double) -> JSON { .object(["pods": .number(4), "cpu": .number(0.1), "memory": .number(memory * 1e9)]) }
        func part(_ name: String) -> (String, JSON) { (name, .object(["name": .text(name), "ready": .flag(true), "busy": .flag(false), "paused": .flag(false), "since": .number(at - 4000)])) }
        let cluster = JSON.object([
            "at": .number(at - 30),
            "nodes": .object(["node-1": .object(["ready": .flag(true), "cpu": .number(22), "memory": .number(71), "disk": .number(48), "memory_used": .number(22.7e9), "memory_total": .number(32e9)])]),
            "pods": .object(["total": .number(31), "ready": .number(30)]),
            "unwell": .object(["shop/checkout-0": .object(["name": .text("checkout-0"), "namespace": .text("shop"), "ready": .flag(false), "since": .number(at - 900), "why": .text("CrashLoopBackOff")])]),
            "restarted": .object(["shop/checkout-0": .object(["name": .text("checkout-0"), "namespace": .text("shop"), "at": .number(at - 960), "ended_by": .text("OOMKilled")])]),
            "workloads": .object(["web/site": .object(["name": .text("site"), "namespace": .text("web"), "ready": .number(1), "wanted": .number(2)])]), "certificates": .object(["web/site": .object(["name": .text("site"), "until": .number(at + 60 * day)])]),
            "flux": .object(Dictionary(uniqueKeysWithValues: [part("apps"), part("infrastructure"), part("monitoring")])),
            "volumes": .object(["shop/orders": .object(["name": .text("orders"), "used": .number(83), "free": .number(3.4e9), "total": .number(20e9)]), "web/uploads": .object(["name": .text("uploads"), "used": .number(41), "free": .number(29e9), "total": .number(50e9)])]),
            "namespaces": .object(["shop": space(9), "web": space(5), "monitoring": space(3)]),
        ])
        let machines = machinesRecording.moments.last?.replies["machines"] ?? .object([:])
        // Written in steps with named types: as one expression it is too much for GitHub's compiler.
        func reading(_ step: Int) -> JSON {
            let x = Double(step)
            let cpu: Double = 30 + 20 * sin(x / 6)
            let memory: Double = 55 + 8 * sin(x / 11)
            let gpu: Double = 28 + 24 * sin(x / 8)
            return .object(["at": .number(at - (72 - x) * 300), "cpu": .number(cpu), "memory": .number(memory), "gpu": .number(gpu)])
        }
        let readings = JSON.list((0 ..< 72).map(reading))
        let past = JSON.object(["atlas": readings, "forge": readings, "vault": readings])
        let pressed: [Moment] = page.map { [Moment(at: at + 1, press: .init("page", about: $0))] } ?? []
        let replies: [String: JSON] = ["machines": machines, "machine-history": past, "github": github, "kubernetes": cluster]
        return Recording(moments: [Moment(at: at, replies: replies, zone: "UTC")] + pressed)
    }
}
