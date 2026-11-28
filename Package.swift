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
        // The menu bar app.
        .executableTarget(name: "Hubbar", dependencies: ["HubbarCore"]),
        .testTarget(
            name: "HubbarCoreTests",
            dependencies: ["HubbarCore"],
            resources: [.copy("Fixtures")]
        ),
    ]
)
