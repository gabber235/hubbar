// Draws hubbar for people to look at, all from fixed sample data.
//
//   HubbarLook <folder> [name ...]   draws the stills, or only those named (Stills/)
//   HubbarLook motion <folder>       films a program while its data changes
//   HubbarLook list                  names every still

import AppKit
import HubbarSample

let arguments = Array(CommandLine.arguments.dropFirst())
NSTimeZone.default = Sample.utc
// Each line reaches the log as it happens, so a run that stops part way shows where.
setlinebuf(stdout)

func folder(_ path: String) -> URL { URL(filePath: path, directoryHint: .isDirectory) }

func run() async throws {
    let rest = Array(arguments.dropFirst())
    switch arguments.first {
    case "list":
        print("stills: \(stills.map(\.name).joined(separator: " "))")
    case "motion":
        guard let path = rest.first else { throw UsageError() }
        try await filmMotion(to: folder(path))
    case let path?:
        try drawStills(rest, into: folder(path))
    case nil:
        throw UsageError()
    }
}

struct UsageError: Error, CustomStringConvertible {
    let description = "say what to do: a folder for stills, motion <folder> or list"
}

struct UnknownName: Error, CustomStringConvertible {
    let description: String
    init(_ names: [String], of kind: String, known: [String]) {
        description = "no \(kind) named \(names.joined(separator: ", ")); there are: \(known.joined(separator: ", "))"
    }
}

MainActor.assumeIsolated {
    // Never in the Dock, never the active app.
    NSApplication.shared.setActivationPolicy(.accessory)
    Task { @MainActor in
        do {
            try await run()
            exit(0)
        } catch {
            FileHandle.standardError.write(Data("HubbarLook: \(error)\n".utf8))
            exit(1)
        }
    }
    NSApplication.shared.run()
}
