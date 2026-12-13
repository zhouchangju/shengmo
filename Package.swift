// swift-tools-version: 5.10
import PackageDescription

let package = Package(
    name: "Shengmo",
    platforms: [.macOS(.v13)],
    products: [.executable(name: "Shengmo", targets: ["Shengmo"])],
    targets: [
        .systemLibrary(name: "CZlib"),
        .target(name: "ShengmoCore", dependencies: ["CZlib"]),
        .executableTarget(name: "Shengmo", dependencies: ["ShengmoCore"]),
        .testTarget(name: "ShengmoCoreTests", dependencies: ["ShengmoCore"], resources: [.copy("Fixtures")]),
        .testTarget(name: "ShengmoTests", dependencies: ["Shengmo", "ShengmoCore"])
    ]
)
