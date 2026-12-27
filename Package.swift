// swift-tools-version: 6.2
import PackageDescription

let package = Package(
    name: "Hubbar",
    platforms: [.macOS(.v26)],
    products: [
        .executable(name: "Hubbar", targets: ["Hubbar"]),
        .executable(name: "hubbarctl", targets: ["HubbarCLI"]),
    ],
    dependencies: [
        // SQLite for the local usage history.
        .package(url: "https://github.com/groue/GRDB.swift", from: "7.12.0"),
    ],
    targets: [
        // Everything that is not UI: hub and Usage Keeper clients, models, history, forecasting.
        .target(name: "HubbarCore", dependencies: [.product(name: "GRDB", package: "GRDB.swift")]),
        // The programs of docs/programs.md: their language, and a runtime that works them out. It
        // has no clock, network or files, so the same recording always gives the same result.
        .target(
            name: "HubbarProgram",
            resources: [.embedInCode("Library/std.hub"), .embedInCode("Library/blocks.hub"), .embedInCode("Library/forecast.hub"), .embedInCode("Library/budgets.hub"), .embedInCode("Library/machines.hub"), .embedInCode("Library/codex.hub"), .embedInCode("Library/runs.hub"), .embedInCode("Library/usage.hub"), .embedInCode("Library/development.hub")]
        ),
        // Runs programs live: reads their connections, wakes them, records them and stores them.
        .target(name: "HubbarHost", dependencies: ["HubbarProgram", "HubbarCore"]),
        // The views, drawn from plain values so the app and the look tool show the same thing.
        .target(name: "HubbarUI", dependencies: ["HubbarCore", "HubbarProgram"]),
        // Fixed sample data on a pinned clock, for the look tool and the app's `--look` launch.
        .target(name: "HubbarSample", dependencies: ["HubbarCore", "HubbarProgram", "HubbarUI"]),
        // A stage to try the views on without disturbing anyone: a quiet window, its elements to read
        // and press, and the studio over sample state. The tests, the plays and the films share it.
        .target(name: "HubbarStage", dependencies: ["HubbarCore", "HubbarUI", "HubbarSample"]),
        // The menu bar app.
        .executableTarget(name: "Hubbar", dependencies: ["HubbarCore", "HubbarHost", "HubbarUI", "HubbarSample"]),
        // The command line for programs: learn, check, replay, explain, draw, apply and undo.
        .executableTarget(name: "HubbarCLI", dependencies: ["HubbarCore", "HubbarProgram", "HubbarHost", "HubbarUI"], swiftSettings: [.defaultIsolation(MainActor.self)]),
        // Draws the stills, plays real pointer and key events into the studio, and films both.
        .executableTarget(
            name: "HubbarLook",
            dependencies: ["HubbarCore", "HubbarProgram", "HubbarUI", "HubbarSample", "HubbarStage"],
            swiftSettings: [.defaultIsolation(MainActor.self)]
        ),
        // Logic without views: parsing, forecasts, config, history, the layout document.
        .testTarget(
            name: "HubbarCoreTests",
            dependencies: ["HubbarCore"],
            resources: [.copy("Fixtures")]
        ),
        // Programs: the language, what a recording gives, running live, storing and undoing.
        .testTarget(name: "HubbarProgramTests", dependencies: ["HubbarProgram", "HubbarHost", "HubbarCore", "HubbarSample"]),
        // The views: what they work out (Models), what pressing them does (Interaction), and what
        // they draw (Rendering).
        .testTarget(
            name: "HubbarUITests",
            dependencies: ["HubbarCore", "HubbarHost", "HubbarProgram", "HubbarUI", "HubbarSample", "HubbarStage"]
        ),
    ]
)
