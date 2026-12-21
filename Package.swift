// swift-tools-version: 5.9
import PackageDescription

let package = Package(
    name: "ScreenBridge",
    platforms: [.macOS(.v13)],
    products: [.executable(name: "ScreenBridge", targets: ["ScreenBridge"])],
    targets: [
        .target(name: "BridgeCore"),
        .target(name: "PointerTransport", publicHeadersPath: "include", linkerSettings: [.linkedFramework("IOKit")]),
        .executableTarget(name: "ScreenBridge", dependencies: ["BridgeCore", "PointerTransport"]),
        .executableTarget(name: "MappingChecks", dependencies: ["BridgeCore"], path: "Tests/BridgeCoreTests"),
        .testTarget(name: "ScreenBridgeTests", dependencies: ["ScreenBridge", "BridgeCore"])
    ]
)
