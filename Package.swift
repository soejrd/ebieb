// swift-tools-version: 6.2
import PackageDescription

let package = Package(
    name: "ebieb",
    defaultLocalization: "nl",
    platforms: [.macOS(.v26)],
    targets: [
        // Everything that touches files, ePubs and the Kobo. No UI.
        .target(name: "EbiebCore", linkerSettings: [.linkedLibrary("sqlite3"), .linkedLibrary("compression")]),
        .executableTarget(
            name: "ebieb",
            dependencies: ["EbiebCore"],
            swiftSettings: [.defaultIsolation(MainActor.self)]
        ),
        .testTarget(name: "EbiebCoreTests", dependencies: ["EbiebCore"]),
    ]
)
