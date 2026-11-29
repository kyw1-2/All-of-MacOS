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
        .executableTarget(
            name: "AllOfMacOS",
            dependencies: ["AOMMenuBarNative"],
            path: "AllOfMacOS",
            exclude: ["App/Info.plist", "App/AllOfMacOS.sdef", "AllOfMacOS.entitlements", "Assets.xcassets"],
            // 7.29: HardwareController / SMCWriteSession belong to the helper;
            // debug builds keep them for AllOfMacOSTests.
            swiftSettings: [.define("AOM_HELPER_TESTS", .when(configuration: .debug))]
        ),
        .testTarget(
            name: "AllOfMacOSTests",
            dependencies: ["AllOfMacOS"],
            path: "AllOfMacOSTests"
        ),
    ]
)
