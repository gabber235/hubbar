import AppKit
import HubbarStage

/// A script of real pointer and key events for the studio, for what only real events prove: who
/// gets a scroll, a drag, a key or a right click. What a plain press does belongs in a test
/// (Tests/HubbarUITests/Interaction), which needs no window on screen.
struct Play {
    let name: String
    /// What the studio starts from.
    let stage: @MainActor () -> StudioStage
    let script: @MainActor (Player) async throws -> Void
}

let plays: [Play] = [wires, areas, budget, menu, find, addHere, scroll, camera, picking, keys, typing]

/// Runs the named plays, or all of them. Films them only when given a folder: a picture after
/// each step, drawn by the window itself, so filming records no screen and takes no longer.
func runPlays(_ names: [String], filmingInto folder: URL?) async throws {
    let unknown = names.filter { name in !plays.contains { $0.name == name } }
    guard unknown.isEmpty else { throw UnknownName(unknown, of: "play", known: plays.map(\.name)) }
    PlayWatchdog.start()
    PlayKeys.install()
    var failed: [String] = []
    for play in plays where names.isEmpty || names.contains(play.name) {
        let began = ContinuousClock.now
        let player = try Player(play, filmingInto: folder)
        do {
            // SwiftUI may put the canvas in the window a moment after it shows, and until then a
            // press on a bare spot lands on nothing.
            _ = try await player.element("source:hub")
            try await player.film?.beat(1)
            try await play.script(player)
        } catch {
            player.fail("\(error)")
        }
        // A film that fails fails its play; the plays after it still run.
        do { try await player.finish() } catch { player.fail("\(error)") }
        let seconds = String(format: "%.1f", (ContinuousClock.now - began) / .seconds(1))
        print("\(player.failures.isEmpty ? "passed" : "FAILED") \(play.name)  \(seconds) s")
        failed += player.failures.map { "\(play.name): \($0)" }
    }
    guard failed.isEmpty else { throw StageError("\(failed.count) checks failed\n" + failed.joined(separator: "\n")) }
}
