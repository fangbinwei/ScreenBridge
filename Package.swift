// swift-tools-version: 5.9
import PackageDescription

let package = Package(
    name: "ScreenBridge",
    defaultLocalization: "en",
    platforms: [.macOS(.v13)],
    products: [.executable(name: "ScreenBridge", targets: ["ScreenBridge"])],
    dependencies: [
        .package(url: "https://github.com/fangbinwei/swift-app-services.git", .upToNextMinor(from: "0.8.0")),
        .package(url: "https://github.com/fangbinwei/swift-app-services-sparkle.git", .upToNextMinor(from: "0.1.0"))
    ],
    targets: [
        .target(name: "BridgeCore"),
        .target(name: "PointerTransport", publicHeadersPath: "include", linkerSettings: [.linkedFramework("IOKit")]),
        .executableTarget(
            name: "ScreenBridge",
            dependencies: [
                "BridgeCore", "PointerTransport", .product(name: "AppSparkle", package: "swift-app-services-sparkle"),
                .product(name: "UpdatePolicy", package: "swift-app-services"),
                .product(name: "DiagnosticPolicy", package: "swift-app-services")
            ],
            resources: [.process("Resources")],
            linkerSettings: [.unsafeFlags(["-Xlinker", "-rpath", "-Xlinker", "@executable_path/../Frameworks"])]
        ),
        .executableTarget(name: "MappingChecks", dependencies: ["BridgeCore"], path: "Tests/BridgeCoreTests"),
        .testTarget(name: "ScreenBridgeTests", dependencies: ["ScreenBridge", "BridgeCore", .product(name: "AppSparkle", package: "swift-app-services-sparkle")],
                    resources: [.copy("Fixtures/apple-cases.v1.json"), .copy("Fixtures/apple-cases.v2.json"),
                        .copy("Fixtures/cases.v4.json")])
    ]
)
