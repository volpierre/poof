// swift-tools-version:5.9
import PackageDescription

let package = Package(
    name: "Poof",
    platforms: [.macOS(.v13)],
    targets: [
        .target(name: "PoofCore"),
        .executableTarget(name: "Poof", dependencies: ["PoofCore"]),
        .executableTarget(name: "poof-check", dependencies: ["PoofCore"]),
    ]
)
