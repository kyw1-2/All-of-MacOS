import Foundation
import os

/// 7.40 (overhaul): the app's names, said once. `"com.kyw.allofmacos"` was
/// typed in 18 places and the Application Support folder was built in 27,
/// each with its own `urls(for:in:)[0]` and preview/test fallback; one copy
/// (Time Tracking) had drifted to "All of MacOS" and wrote beside the real
/// folder.
public enum AOMApp {
    /// The release bundle identifier. Previews and helpers carry it as a prefix.
    public static let bundleID = "com.kyw.allofmacos"
    /// The isolated UI-preview build.
    public static let previewBundleID = bundleID + ".preview"
    /// Both identities the app itself runs as (never a target of its own tools).
    public static let ownBundleIDs: Set<String> = [bundleID, previewBundleID]
    /// The name of the folder under Application Support.
    public static let supportFolderName = "AllOfMacOS"
    /// The display name other apps see (clipboard source, notifications).
    public static let displayName = "All of MacOS"
    /// Aggregate devices the audio engine builds around a process tap; output
    /// lists hide them (one prefix, was typed in three places).
    public static let tapAggregatePrefix = bundleID + ".tap."

    /// True for AOM itself, its preview build and its helpers.
    public static func isOwn(_ bundleID: String?) -> Bool {
        guard let bundleID, !bundleID.isEmpty else { return false }
        return bundleID.hasPrefix(Self.bundleID) || bundleID == Bundle.main.bundleIdentifier
    }

    /// A unified-logging channel. Replaces `NSLog`, which formats eagerly,
    /// always persists and can't be filtered by category in Console.
    public static func log(_ category: String) -> Logger {
        Logger(subsystem: bundleID, category: category)
    }
}

/// Where the app keeps its data. Every store asked for its folder separately;
/// now each names its subfolder and gets the same release, preview and test
/// behaviour.
public enum AOMSupportDirectory {
    /// The process's isolated folder under the temporary directory while a
    /// test host runs (the XCTest class is loaded), so no test touches real data.
    /// 7.40: read once (it was a class lookup on every call), and the one
    /// test check: Xcode sets the configuration variable from launch, and
    /// `swift test` has the class loaded before any app code runs.
    public static let isRunningTests: Bool =
        ProcessInfo.processInfo.environment["XCTestConfigurationFilePath"] != nil || NSClassFromString("XCTestCase") != nil

    /// `~/Library/Application Support/AllOfMacOS`. Not created here: writers
    /// create the folder they write to.
    public static let root: URL = {
        let base = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask).first
            ?? FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent("Library/Application Support", isDirectory: true)
        return base.appendingPathComponent(AOMApp.supportFolderName, isDirectory: true)
    }()

    /// A subfolder of the real support folder ("Files", "AI", "Diagnostics/audio-marks").
    public static func folder(_ path: String) -> URL {
        root.appendingPathComponent(path, isDirectory: true)
    }

    /// A file in the real support folder ("Links/links.json").
    public static func file(_ path: String) -> URL {
        root.appendingPathComponent(path, isDirectory: false)
    }

    /// A per-process temporary folder for tests, named like the old ones
    /// (`AOMTestFiles-<pid>`) so leftovers stay recognisable.
    public static func testFolder(_ name: String) -> URL {
        FileManager.default.temporaryDirectory
            .appendingPathComponent("AOMTest\(name)-\(ProcessInfo.processInfo.processIdentifier)", isDirectory: true)
    }

    /// The usual resolution: the UI preview's folder when one is given, a test
    /// folder under a test host, the real support folder otherwise.
    public static func resolve(_ path: String, preview: URL?, testName: String? = nil) -> URL {
        if let preview { return preview.appendingPathComponent(path, isDirectory: true) }
        if isRunningTests { return testFolder(testName ?? path.replacingOccurrences(of: "/", with: "")) }
        return folder(path)
    }
}

/// The isolated UI preview: `--aom-ui-preview <folder>`, a folder under the
/// temporary directory that holds the preview's data. 7.54: moved here from
/// `PresetManager`, which forwards to it, so the Files and Folder Rules
/// services in AOMCore ask the same question.
public enum AOMUIPreview {
    #if DEBUG || AOM_INTERNAL_PREVIEWS
    public static let directory: URL? = {
        let args = ProcessInfo.processInfo.arguments
        guard let index = args.firstIndex(of: "--aom-ui-preview"), args.indices.contains(index + 1) else { return nil }
        let directory = URL(fileURLWithPath: args[index + 1]).resolvingSymlinksInPath().standardizedFileURL
        let temporary = FileManager.default.temporaryDirectory.resolvingSymlinksInPath().standardizedFileURL.path + "/"
        return directory.path.hasPrefix(temporary) ? directory : nil
    }()
    public static let isActive = directory != nil
    #else
    public static let directory: URL? = nil
    @inlinable public static var isActive: Bool { false }
    #endif
}
