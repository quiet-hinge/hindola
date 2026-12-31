// swift-tools-version:5.9
import PackageDescription

let package = Package(
    name: "HindolaCore",
    platforms: [.macOS(.v13)],
    products: [
        .library(name: "HindolaCore", targets: ["HindolaCore"]),
        .library(name: "HindolaEngine", targets: ["HindolaEngine"]),
        .executable(name: "hindola-sim", targets: ["hindola-sim"]),
    ],
    targets: [
        // Pure model: strips, layout, motion, settings, projects, licences.
        .target(name: "HindolaCore"),
        // The window manager itself, talking to macOS only through `Platform`.
        .target(name: "HindolaEngine", dependencies: ["HindolaCore"]),
        // A simulated Mac for the engine: fake apps, windows, displays, input.
        .target(name: "HindolaSim", dependencies: ["HindolaEngine"]),
        .executableTarget(name: "hindola-sim", dependencies: ["HindolaSim"]),
        .testTarget(name: "HindolaCoreTests", dependencies: ["HindolaCore"]),
        .testTarget(name: "HindolaSimTests", dependencies: ["HindolaSim"]),
    ]
)
