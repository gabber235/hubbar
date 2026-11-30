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
        // The menu bar app.
        .executableTarget(name: "Hubbar", dependencies: ["HubbarCore", "HubbarUI", "HubbarSample"]),
        // Draws the views from fixed sample data into PNG stills for Fearlezz to compare, and with
        // `motion` records short videos of them while the data changes.
        .executableTarget(name: "HubbarLook", dependencies: ["HubbarCore", "HubbarUI", "HubbarSample"]),
        .testTarget(
            name: "HubbarCoreTests",
            dependencies: ["HubbarCore", "HubbarUI"],
            resources: [.copy("Fixtures")]
        ),
    ]
)
