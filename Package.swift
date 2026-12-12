// swift-tools-version:5.9
import PackageDescription

let package = Package(
    name: "AllOfMacOS",
    platforms: [.macOS(.v14)],
    products: [
        .executable(name: "AllOfMacOS", targets: ["AllOfMacOS"]),
    ],
    targets: [
        // 7.10: macOS 27's menu bar visibility restriction (see its header).
        .target(
            name: "AOMMenuBarNative",
            path: "AOMMenuBarNative",
            exclude: ["LICENSE-HiddenBar.txt"],
            cSettings: [.unsafeFlags(["-fobjc-arc"])],
            // 7.29 (DeepSeek R4): the system libarchive (AOMArchive.h).
            linkerSettings: [.linkedLibrary("archive")]
        ),
        // Unsigned profiling pilot: independent of AOMCore and the app.
        // Keep the source under a product root covered by the existing CI checks.
        .target(
            name: "AOMTextProcessing",
            path: "AOMCore/TextProcessing"
        ),
        // 7.38: the layer that names no window, panel, view model or app
        // delegate — models, stores, parsers, audio and hardware policy. The
        // app imports it and it can't import the app, so the compiler keeps
        // this layer free of cycles through the UI.
        .target(
            name: "AOMCore",
            dependencies: ["AOMMenuBarNative"],
            path: "AOMCore",
            exclude: ["TextProcessing"],
            // 7.29: HardwareController / SMCWriteSession belong to the helper;
            // debug builds keep them for AllOfMacOSTests.
            swiftSettings: [.define("AOM_HELPER_TESTS", .when(configuration: .debug))]
        ),
        .executableTarget(
            name: "AllOfMacOS",
            dependencies: ["AOMCore", "AOMMenuBarNative", "AOMTextProcessing"],
            path: "AllOfMacOS",
            exclude: ["App/Info.plist", "App/AllOfMacOS.sdef", "AllOfMacOS.entitlements", "Assets.xcassets"]
        ),
        .testTarget(
            name: "AllOfMacOSTests",
            dependencies: ["AllOfMacOS", "AOMCore", "AOMTextProcessing"],
            path: "AllOfMacOSTests"
        ),
    ]
)
