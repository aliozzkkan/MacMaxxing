// swift-tools-version: 6.0
import PackageDescription

let package = Package(
    name: "MacMaxxing",
    defaultLocalization: "tr",
    platforms: [
        .macOS(.v14)
    ],
    products: [
        .library(name: "MacMaxxingCore", targets: ["MacMaxxingCore"]),
        .library(name: "MacMaxxingWidgetFoundation", targets: ["MacMaxxingWidgetFoundation"]),
        .library(name: "MacMaxxingWidgetTooling", targets: ["MacMaxxingWidgetTooling"]),
        .executable(name: "mxwidget", targets: ["MacMaxxingWidgetCLI"]),
        .executable(name: "MacMaxxing", targets: ["MacMaxxingApp"]),
        .executable(name: "MacMaxxingNetworkGuard", targets: ["MacMaxxingNetworkGuard"])
    ],
    dependencies: [
        .package(url: "https://github.com/sparkle-project/Sparkle", exact: "2.10.1")
    ],
    targets: [
        .target(name: "MacMaxxingCore", resources: [.process("Resources")]),
        .target(
            name: "SonyHeadphonesKit",
            dependencies: ["MacMaxxingCore"],
            swiftSettings: [.swiftLanguageMode(.v5)],
            linkerSettings: [.linkedFramework("IOBluetooth")]
        ),
        .target(name: "MacMaxxingWidgetFoundation", dependencies: ["MacMaxxingCore"]),
        // Shared by the app and the Network Guard system extension: rules, XPC, app identity.
        .target(name: "MacMaxxingNetworkGuardShared"),
        .executableTarget(
            name: "MacMaxxingNetworkGuard",
            dependencies: ["MacMaxxingNetworkGuardShared"],
            linkerSettings: [.linkedFramework("NetworkExtension")]
        ),
        .target(
            name: "MacMaxxingWidgetRuntime",
            dependencies: ["MacMaxxingCore"],
            linkerSettings: [.linkedFramework("JavaScriptCore")]
        ),
        .target(
            name: "MacMaxxingWidgetTooling",
            dependencies: ["MacMaxxingCore", "MacMaxxingWidgetRuntime", "MacMaxxingWidgetFoundation"]
        ),
        .executableTarget(
            name: "MacMaxxingWidgetCLI",
            dependencies: ["MacMaxxingWidgetTooling", "MacMaxxingCore"]
        ),
        .executableTarget(
            name: "MacMaxxingApp",
            dependencies: [
                "MacMaxxingCore", "MacMaxxingWidgetFoundation", "MacMaxxingWidgetRuntime", "SonyHeadphonesKit",
                "MacMaxxingWidgetTooling", "MacMaxxingNetworkGuardShared",
                .product(name: "Sparkle", package: "Sparkle")
            ],
            linkerSettings: [
                .unsafeFlags(["-Xlinker", "-rpath", "-Xlinker", "@executable_path/../Frameworks"]),
                .linkedFramework("NetworkExtension"),
                .linkedFramework("SystemExtensions"),
                .linkedFramework("IOBluetooth")
            ]
        ),
        .testTarget(
            name: "SonyHeadphonesKitTests",
            dependencies: ["SonyHeadphonesKit"]
        ),
        .testTarget(
            name: "MacMaxxingNetworkGuardSharedTests",
            dependencies: ["MacMaxxingNetworkGuardShared"]
        ),
        .testTarget(
            name: "MacMaxxingCoreTests",
            dependencies: ["MacMaxxingCore"],
            // Catalog fixtures are read from the repository by path.
            exclude: ["Fixtures"]
        ),
        .testTarget(
            name: "MacMaxxingWidgetsTests",
            dependencies: ["MacMaxxingCore", "MacMaxxingWidgetFoundation"],
            resources: [.copy("Fixtures")]
        ),
        .testTarget(
            name: "MacMaxxingWidgetRuntimeTests",
            dependencies: ["MacMaxxingWidgetRuntime", "MacMaxxingCore"]
        ),
        .testTarget(
            name: "MacMaxxingWidgetToolingTests",
            dependencies: ["MacMaxxingWidgetTooling", "MacMaxxingCore"],
            exclude: ["Fixtures"]
        ),
        .testTarget(
            name: "MacMaxxingAppTests",
            dependencies: ["MacMaxxingApp", "MacMaxxingCore"],
            // Package state fixtures are read from the repository by path.
            exclude: ["Fixtures"]
        )
    ]
)
