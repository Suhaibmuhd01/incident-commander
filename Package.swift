// swift-tools-version: 5.9
import PackageDescription

// Incident Commander simulation engine.
// Pure Swift with no Apple-framework imports, so it builds and tests on
// Windows and Linux as well as macOS. The SwiftUI app will depend on this
// package; the engine must never depend on the app.
let package = Package(
    name: "IncidentCommander",
    products: [
        .library(name: "SimulationEngine", targets: ["SimulationEngine"])
    ],
    targets: [
        .target(name: "SimulationEngine"),
        .testTarget(name: "SimulationEngineTests", dependencies: ["SimulationEngine"])
    ]
)
