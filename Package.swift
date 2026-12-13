// swift-tools-version: 5.10
import PackageDescription

let package = Package(
    name: "ShimoVoice",
    platforms: [.macOS(.v13)],
    products: [.executable(name: "ShimoVoice", targets: ["ShimoVoice"])],
    targets: [
        .systemLibrary(name: "CZlib"),
        .target(name: "ShimoCore", dependencies: ["CZlib"]),
        .executableTarget(name: "ShimoVoice", dependencies: ["ShimoCore"]),
        .testTarget(name: "ShimoCoreTests", dependencies: ["ShimoCore"], resources: [.copy("Fixtures")]),
        .testTarget(name: "ShimoVoiceTests", dependencies: ["ShimoVoice", "ShimoCore"])
    ]
)
