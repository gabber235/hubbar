// swift-tools-version: 6.2
import PackageDescription

let package = Package(
    name: "Hubbar",
    platforms: [.macOS(.v26)],
    products: [
        .executable(name: "Hubbar", targets: ["Hubbar"]),
    ],
    dependencies: [
        // SQLite for the local usage history.
        .package(url: "https://github.com/groue/GRDB.swift", from: "7.12.0"),
    ],
    targets: [
        // Everything that is not UI: hub and Usage Keeper clients, models, history, forecasting.
        .target(name: "HubbarCore", dependencies: [.product(name: "GRDB", package: "GRDB.swift")]),
        // The views, drawn from plain values so the app and the look tool show the same thing.
        .target(name: "HubbarUI", dependencies: ["HubbarCore"]),
        // Fixed sample data on a pinned clock, for the look tool and the app's `--look` launch.
        .target(name: "HubbarSample", dependencies: ["HubbarCore", "HubbarUI"]),
        // A stage to try the views on without disturbing anyone: a quiet window, its elements to read
        // and press, and the studio over sample state. The tests, the plays and the films share it.
        .target(name: "HubbarStage", dependencies: ["HubbarCore", "HubbarUI", "HubbarSample"]),
        // The menu bar app.
        .executableTarget(name: "Hubbar", dependencies: ["HubbarCore", "HubbarUI", "HubbarSample"]),
        // Draws the stills, plays real pointer and key events into the studio, and films both.
        .executableTarget(
            name: "HubbarLook",
            dependencies: ["HubbarCore", "HubbarUI", "HubbarSample", "HubbarStage"],
            swiftSettings: [.defaultIsolation(MainActor.self)]
        ),
        // Logic without views: parsing, forecasts, config, history, the layout document.
        .testTarget(
            name: "HubbarCoreTests",
            dependencies: ["HubbarCore"],
            resources: [.copy("Fixtures")]
        ),
        // The views: what they work out (Models), what pressing them does (Interaction), and what
        // they draw (Rendering).
        .testTarget(
            name: "HubbarUITests",
            dependencies: ["HubbarCore", "HubbarUI", "HubbarSample", "HubbarStage"]
        ),
    ]
)
