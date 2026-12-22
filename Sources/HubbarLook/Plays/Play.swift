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

let plays: [Play] = [wires, areas, budget, menu, find, addHere, scroll, camera]

/// Runs the named plays, or all of them. Films them only when given a folder, and then at a pace
/// a person can follow.
func runPlays(_ names: [String], filmingInto folder: URL?) async throws {
    let unknown = names.filter { name in name != "probe" && !plays.contains { $0.name == name } }
    guard unknown.isEmpty else { throw UnknownName(unknown, of: "play", known: plays.map(\.name)) }
    PlayWatchdog.start()
    PlayKeys.install()
    var failed: [String] = []
    var rounds = plays.filter { names.isEmpty || names.contains($0.name) }.map { (play: $0, folder: folder, round: "") }
    if names.isEmpty, let folder {
        // Temporary, until it is known why a click in `areas` and the typing in `budget` were lost
        // on CI's macOS 26 and nowhere else. Filmed beside the folder, so none is a film to review.
        let again = folder.deletingLastPathComponent().appending(path: "\(folder.lastPathComponent)-again")
        for round in 2 ... 5 {
            rounds += [areas, budget].map { ($0, again.appending(path: "\(round)"), ", round \(round)") }
        }
    }
    for (play, folder, round) in rounds {
        let began = ContinuousClock.now
        let player = Player(play, filmingInto: folder)
        do {
            try await player.film?.start()
            try await play.script(player)
        } catch {
            player.fail("\(error)")
        }
        try await player.finish()
        let seconds = String(format: "%.1f", (ContinuousClock.now - began) / .seconds(1))
        print("\(player.failures.isEmpty ? "passed" : "FAILED") \(play.name)\(round)  \(seconds) s")
        failed += player.failures.map { "\(play.name)\(round): \($0)" }
    }
    if names.isEmpty || names == ["probe"] { await probeHits() }
    guard failed.isEmpty else { throw StageError("\(failed.count) checks failed\n" + failed.joined(separator: "\n")) }
}
