// swift-tools-version: 5.9
import PackageDescription

let package = Package(
    name: "Skyfall",
    platforms: [.macOS(.v14)],
    targets: [
        .executableTarget(name: "Skyfall", resources: [.copy("Orb.html")]),
        .testTarget(name: "SkyfallTests", dependencies: ["Skyfall"])
    ]
)
