// swift-tools-version: 5.9
import PackageDescription

let package = Package(
    name: "Torture",
    platforms: [.macOS(.v13)],
    products: [.executable(name: "Torture", targets: ["TortureApp"]),
               .executable(name: "PlaybackSmoke", targets: ["PlaybackSmoke"])],
    targets: [
        .target(name: "TortureCore"),
        .systemLibrary(name: "VLCABI"),
        .target(name: "TorturePlayer", dependencies: ["TortureCore", "VLCABI"]),
        .executableTarget(name: "TortureApp", dependencies: ["TortureCore", "TorturePlayer"]),
        .executableTarget(name: "PlaybackSmoke", dependencies: ["TorturePlayer"]),
        .testTarget(name: "TortureCoreTests", dependencies: ["TortureCore"], resources: [.copy("Fixtures")])
    ]
)
