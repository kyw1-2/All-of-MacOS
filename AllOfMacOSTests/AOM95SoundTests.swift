import XCTest
@testable import AOMCore
@testable import AllOfMacOS

/// 9.5: sound into a file, and automations when an app plays.
final class AOM95SoundTests: XCTestCase {
    private typealias Event = AppSoundChanges.Event

    func testAnAppBeginsAndStops() {
        var changes = AppSoundChanges()
        let start = Date(timeIntervalSince1970: 1_000)
        XCTAssertEqual(changes.read(["a"], at: start).events, [], "what plays already hasn't begun now")
        XCTAssertEqual(changes.read(["a", "b"], at: start + 1).events, [Event(bundleID: "b", isPlaying: true)])
        // Between two songs.
        let quiet = changes.read(["a"], at: start + 2)
        XCTAssertEqual(quiet.events, [])
        XCTAssertEqual(quiet.again ?? 0, 2.05, accuracy: 0.01)
        XCTAssertEqual(changes.read(["a", "b"], at: start + 3).events, [])
        XCTAssertNil(changes.read(["a", "b"], at: start + 3.5).again)
        _ = changes.read(["a"], at: start + 4)
        XCTAssertEqual(changes.read(["a"], at: start + 6.05).events, [Event(bundleID: "b", isPlaying: false)])
        // The last one, and then the first.
        _ = changes.read([], at: start + 7)
        XCTAssertEqual(changes.read([], at: start + 9.1).events, [Event(bundleID: "a", isPlaying: false), Event(bundleID: "", isPlaying: false)])
        XCTAssertEqual(changes.read(["c"], at: start + 10).events, [Event(bundleID: "c", isPlaying: true), Event(bundleID: "", isPlaying: true)])
    }

    func testTheTriggerGoesByTheApp() throws {
        let music = SystemTriggerKind.appSound("com.apple.Music", playing: true), any = SystemTriggerKind.appSound("", playing: false)
        XCTAssertTrue(SystemSignalMatcher.matches(music, .appSound(bundleID: "com.apple.Music", playing: true)))
        XCTAssertFalse(SystemSignalMatcher.matches(music, .appSound(bundleID: "com.apple.Music", playing: false)))
        XCTAssertFalse(SystemSignalMatcher.matches(music, .appSound(bundleID: "", playing: true)))
        XCTAssertTrue(SystemSignalMatcher.matches(any, .appSound(bundleID: "", playing: false)))
        XCTAssertFalse(SystemSignalMatcher.matches(any, .appSound(bundleID: "com.apple.Music", playing: false)))
        XCTAssertEqual(SignalSource.needs(for: [music, any]), [.appSound])
        XCTAssertEqual(try JSONDecoder().decode(SystemTriggerKind.self, from: JSONEncoder().encode(music)), music)
        XCTAssertEqual(any.displayName, "No app plays sound any more")
    }

    func testTheFileSaysWhatItIs() {
        let name = SoundRecorder.fileName(.app(bundleID: "a.b", name: "A/B: C"), at: Date())
        XCTAssertTrue(name.hasPrefix("Sound of A-B- C 2"), name)
        XCTAssertTrue(name.hasSuffix(".m4a"))
        XCTAssertFalse(name.contains(":"))
    }
}
