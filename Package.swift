// swift-tools-version: 5.9
import PackageDescription

let package = Package(
    name: "ScreenBridge",
    defaultLocalization: "en",
    platforms: [.macOS(.v13)],
    products: [.executable(name: "ScreenBridge", targets: ["ScreenBridge"])],
    targets: [
        .binaryTarget(name: "Sparkle",
                      url: "https://github.com/sparkle-project/Sparkle/releases/download/2.11.1/Sparkle-for-Swift-Package-Manager.zip",
                      checksum: "a2117a9371eae8058cee212525e16c0613b553ab068e66e70642e3b0a3ef9628"),
        .target(name: "BridgeCore"),
        .target(name: "UpdatePolicy", sources: ["UpdateSchedule.swift"]),
        .target(name: "PointerTransport", publicHeadersPath: "include", linkerSettings: [.linkedFramework("IOKit")]),
        .executableTarget(name: "ScreenBridge",
                          dependencies: ["BridgeCore", "PointerTransport", "Sparkle", "UpdatePolicy"],
                          resources: [.process("Resources")],
                          linkerSettings: [.unsafeFlags(["-Xlinker", "-rpath", "-Xlinker", "@executable_path/../Frameworks"])]),
        .executableTarget(name: "MappingChecks", dependencies: ["BridgeCore"], path: "Tests/BridgeCoreTests"),
        .testTarget(name: "ScreenBridgeTests", dependencies: ["ScreenBridge", "BridgeCore"],
                    resources: [.copy("Fixtures/apple-cases.v1.json"), .copy("Fixtures/apple-cases.v2.json")])
    ]
)
