import XCTest
@testable import AOMCore
@testable import AllOfMacOS

/// 7.46 data audit: quit-time writes and state that a capture or dictation
/// can leave behind. The behaviour needs the running app (quit, Finder,
/// the microphone), so these pin the source the fixes live in.
@MainActor
final class AOM746AuditDataTests: XCTestCase {
    private func source(_ path: String) throws -> String {
        try String(contentsOf: AOMSourceTree.repository.appendingPathComponent(path), encoding: .utf8)
    }

    /// Clipboard history used to wait 0.8 s after the last change before writing, and
    /// applicationWillTerminate never flushed it: a copy made just before Quit was lost.
    func testQuitWritesClipboardHistoryBeforeExit() throws {
        let delegate = try source("AllOfMacOS/App/AppDelegate.swift")
        XCTAssertTrue(delegate.contains("ClipboardStore.shared.flushForQuit()"))
        let store = try source("AllOfMacOS/Services/ClipboardStore.swift")
        XCTAssertTrue(store.contains("func flushForQuit()"))
        // 7.53.5: still on the same serial queue, behind an in-flight save, but
        // waited for at most `quitWait` (a keychain prompt once hung Quit).
        XCTAssertTrue(store.contains("Self.run(on: queue, waitingAtMost: Self.quitWait) {\n            written.success = Self.writeIndex("),
                      "the quit write must queue behind an in-flight save")
        XCTAssertTrue(store.contains("nonisolated private static func writeIndex("))
    }

    /// A capture that hid the Finder desktop icons and never finished left them hidden: the
    /// restore lived only in a defer inside the capture Task.
    func testInterruptedCaptureRestoresDesktopIconsAtLaunchAndQuit() throws {
        let delegate = try source("AllOfMacOS/App/AppDelegate.swift")
        let launch = try XCTUnwrap(delegate.range(of: "func applicationDidFinishLaunching"))
        let quit = try XCTUnwrap(delegate.range(of: "func applicationWillTerminate"))
        XCTAssertTrue(delegate[launch.lowerBound..<quit.lowerBound].contains("restoreInterruptedDesktopIcons()"))
        XCTAssertTrue(delegate[quit.lowerBound...].contains("restoreInterruptedDesktopIcons()"))
        let coordinator = try source("AllOfMacOS/Services/CaptureCoordinator.swift")
        XCTAssertTrue(coordinator.contains("AOMCaptureDesktopIconsRestore"))
        XCTAssertTrue(coordinator.contains("UserDefaults.standard.removeObject(forKey: Self.desktopIconsRestoreKey)"))
    }

    /// Index saves and cache deletions are queued on a background queue; quit must let them land.
    func testQuitDrainsCaptureHistoryWrites() throws {
        let delegate = try source("AllOfMacOS/App/AppDelegate.swift")
        XCTAssertTrue(delegate.contains("CaptureHistory.drainPendingWritesForQuit()"))
        let history = try source("AllOfMacOS/Services/CaptureHistory.swift")
        XCTAssertTrue(history.contains("static func drainPendingWritesForQuit() { captureHistoryIOQueue.sync {} }"))
    }

    /// AVAudioEngine stops when the input device changes; the recognizer then hears silence
    /// while the HUD still says Listening. Dictation must stop and say so.
    func testDictationStopsWhenMicrophoneChanges() throws {
        let controller = try source("AllOfMacOS/Services/Dictation/DictationController.swift")
        XCTAssertTrue(controller.contains("forName: .AVAudioEngineConfigurationChange, object: engine"))
        XCTAssertTrue(controller.contains("self?.failed(DictationError.inputChanged, id: id)"))
        let stop = try XCTUnwrap(controller.range(of: "private func stopCapture()"))
        XCTAssertTrue(controller[stop.lowerBound...].prefix(400).contains("removeObserver(configurationObserver)"))
        XCTAssertFalse(DictationError.inputChanged.localizedDescription.isEmpty)
    }
}
