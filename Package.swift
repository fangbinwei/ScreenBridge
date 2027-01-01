// swift-tools-version: 5.9
import PackageDescription

let package = Package(
    name: "ScreenBridge",
    defaultLocalization: "en",
    platforms: [.macOS(.v13)],
    products: [.executable(name: "ScreenBridge", targets: ["ScreenBridge"])],
    dependencies: [
        .package(url: "https://github.com/fangbinwei/swift-app-services.git", .upToNextMinor(from: "0.8.0"))
    ],
    targets: [
        .binaryTarget(name: "Sparkle",
                      url: "https://github.com/sparkle-project/Sparkle/releases/download/2.11.1/Sparkle-for-Swift-Package-Manager.zip",
                      checksum: "a2117a9371eae8058cee212525e16c0613b553ab068e66e70642e3b0a3ef9628"),
        .target(name: "BridgeCore"),
        .target(name: "PointerTransport", publicHeadersPath: "include", linkerSettings: [.linkedFramework("IOKit")]),
        .executableTarget(
            name: "ScreenBridge",
            dependencies: [
                "BridgeCore", "PointerTransport", "Sparkle",
                .product(name: "UpdatePolicy", package: "swift-app-services"),
                .product(name: "DiagnosticPolicy", package: "swift-app-services")
            ],
            resources: [.process("Resources")],
            linkerSettings: [.unsafeFlags(["-Xlinker", "-rpath", "-Xlinker", "@executable_path/../Frameworks"])]
        ),
        .executableTarget(name: "MappingChecks", dependencies: ["BridgeCore"], path: "Tests/BridgeCoreTests"),
        .testTarget(name: "ScreenBridgeTests", dependencies: ["ScreenBridge", "BridgeCore", "Sparkle"],
                    resources: [.copy("Fixtures/apple-cases.v1.json"), .copy("Fixtures/apple-cases.v2.json"),
                        .copy("Fixtures/cases.v4.json")])
    ]
)
