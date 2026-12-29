// swift-tools-version:5.9
import PackageDescription

// 9.5.2: as one whole, the app's 816 files are optimised by one compiler on one of the runner's three cores,
// 21 to 32 minutes of a release. File by file they are spread over all of them (docs/design-9.5.2-build.md).
// Only build-and-sign.sh asks for it: Swift Build, the default engine, can't build a package that way.
let compiledByFile = Context.environment["AOM_COMPILE_BY_FILE"] == "1"

// Experiment only: the production default remains WMO until the paired CI gate passes.
let coreByFile = compiledByFile && Context.environment["AOM_EXPERIMENT_CORE_FILES"] == "1"

let package = Package(
    name: "AllOfMacOS",
    platforms: [.macOS(.v14)],
    products: [
        .executable(name: "AllOfMacOS", targets: ["AOMMain"]),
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
        // 7.38: the layer that names no window, panel, view model or app
        // delegate — models, stores, parsers, audio and hardware policy. The
        // app imports it and it can't import the app, so the compiler keeps
        // this layer free of cycles through the UI.
        .target(
            name: "AOMCore",
            dependencies: ["AOMMenuBarNative"],
            path: "AOMCore",
            // 7.29: HardwareController / SMCWriteSession belong to the helper;
            // debug builds keep them for AllOfMacOSTests.
            swiftSettings: [.define("AOM_HELPER_TESTS", .when(configuration: .debug))] + (coreByFile
                ? [.unsafeFlags(["-no-whole-module-optimization", "-enable-batch-mode"], .when(configuration: .release))] : [])
        ),
        // 7.57: the app is a library and the executable one call into it. As an executable target the tests'
        // build compiled the whole app twice, the executable and a testable copy of it (578 + 578 objects in
        // docs/AOM-Core-Split-Experiment.md); a library is compiled once and linked by both.
        .target(
            name: "AllOfMacOS",
            dependencies: ["AOMCore", "AOMMenuBarNative"],
            path: "AllOfMacOS",
            exclude: ["App/Info.plist", "App/AllOfMacOS.sdef", "AllOfMacOS.entitlements", "Assets.xcassets"],
            swiftSettings: compiledByFile
                ? [.unsafeFlags(["-no-whole-module-optimization", "-enable-batch-mode"], .when(configuration: .release))] : []
        ),
        .executableTarget(
            name: "AOMMain",
            dependencies: ["AllOfMacOS"],
            path: "AOMMain"
        ),
        .testTarget(
            name: "AllOfMacOSTests",
            dependencies: ["AllOfMacOS", "AOMCore"],
            path: "AllOfMacOSTests"
        ),
    ]
)
