// swift-tools-version: 6.2
import PackageDescription

let package = Package(
    name: "Hubbar",
    platforms: [.macOS("27.0")],
    products: [
        .executable(name: "Hubbar", targets: ["Hubbar"]),
    ],
    targets: [
        // Everything that is not UI: hub and Usage Keeper clients, models, forecasting.
        .target(name: "HubbarCore"),
        // The views, drawn from plain values so the app and the look tool show the same thing.
        .target(name: "HubbarUI", dependencies: ["HubbarCore"]),
        // The menu bar app.
        .executableTarget(name: "Hubbar", dependencies: ["HubbarCore", "HubbarUI"]),
        // Draws the views from fixed sample data into PNG stills for Fearlezz to compare.
        .executableTarget(name: "HubbarLook", dependencies: ["HubbarCore", "HubbarUI"]),
        .testTarget(
            name: "HubbarCoreTests",
            dependencies: ["HubbarCore"],
            resources: [.copy("Fixtures")]
        ),
    ]
)
