import XCTest
@testable import AOMCore
@testable import AllOfMacOS

/// 7.40.2: an app's input source rule holds after the launcher. KakaoTalk
/// (두벌식) opened from the launcher while already in front kept the
/// launcher's English: no activation came, the one later check ran only
/// after a first switch that succeeded, and letting go of a modifier
/// cancelled it.
@MainActor
final class AOM7402Tests: XCTestCase {
    private let korean = "com.apple.inputmethod.Korean.2SetKorean"
    private let abc = "com.apple.keylayout.ABC"
    private let kakao = "com.kakao.KakaoTalkMac"

    // MARK: Policy — what the app wants, selected already or not

    func testWantedIgnoresTheCurrentSourceSoTheHoldStillChecks() {
        let rules = [AppInputSourcesRule(bundleID: kakao, appName: "KakaoTalk", inputSourceID: korean)]
        let enabled: Set = [korean, abc]
        XCTAssertEqual(AppInputSourcesPolicy.wanted(for: kakao, rules: rules, memory: [:], remembers: true,
                                                    fallback: nil, enabled: enabled), korean)
        XCTAssertNil(AppInputSourcesPolicy.target(for: kakao, rules: rules, memory: [:], remembers: true, fallback: nil,
                                                  current: korean, enabled: enabled),
                     "target still says nothing to switch when it is selected already")
        XCTAssertEqual(AppInputSourcesPolicy.target(for: kakao, rules: rules, memory: [:], remembers: true, fallback: nil,
                                                    current: abc, enabled: enabled), korean)
        XCTAssertNil(AppInputSourcesPolicy.wanted(for: kakao, rules: rules, memory: [:], remembers: true,
                                                  fallback: nil, enabled: [abc]), "a source no longer enabled")
        XCTAssertNil(AppInputSourcesPolicy.wanted(for: nil, rules: rules, memory: [:], remembers: true,
                                                  fallback: abc, enabled: enabled))
    }

    func testWantedKeepsTheOrderRuleThenMemoryThenFallback() {
        let rules = [AppInputSourcesRule(bundleID: kakao, appName: "KakaoTalk", inputSourceID: korean)]
        let enabled: Set = [korean, abc]
        XCTAssertEqual(AppInputSourcesPolicy.wanted(for: kakao, rules: rules, memory: [kakao: abc], remembers: true,
                                                    fallback: abc, enabled: enabled), korean, "a rule wins")
        XCTAssertEqual(AppInputSourcesPolicy.wanted(for: "x", rules: rules, memory: ["x": korean], remembers: true,
                                                    fallback: abc, enabled: enabled), korean)
        XCTAssertEqual(AppInputSourcesPolicy.wanted(for: "x", rules: rules, memory: ["x": korean], remembers: false,
                                                    fallback: abc, enabled: enabled), abc)
    }

    func testTheActivationChecksMoreThanOnceForOverASecond() {
        let delays = AppInputSourcesPolicy.checkDelays
        XCTAssertGreaterThanOrEqual(delays.count, 3)
        XCTAssertEqual(delays, delays.sorted())
        XCTAssertGreaterThanOrEqual(delays.last ?? 0, 1.0)
    }

    // MARK: The person's own switch, not a modifier let go

    func testOnlyAKeyJustBeforeTheChangeIsThePersonsSwitch() {
        // Caps Lock / 한/영 a moment before the change, after the hold began.
        XCTAssertTrue(AppInputSourcesPolicy.isPersonsSwitch(sinceKey: 9, sinceFlags: 0.02, sinceHoldBegan: 0.5))
        XCTAssertTrue(AppInputSourcesPolicy.isPersonsSwitch(sinceKey: 0.05, sinceFlags: 9, sinceHoldBegan: 0.5))
        // ⌘ let go after ⌘Tab or a hotkey, then macOS or the app switched back later.
        XCTAssertFalse(AppInputSourcesPolicy.isPersonsSwitch(sinceKey: 9, sinceFlags: 0.6, sinceHoldBegan: 0.8))
        // Typing on for a while: a change long after the last key isn't the person's.
        XCTAssertFalse(AppInputSourcesPolicy.isPersonsSwitch(sinceKey: 0.5, sinceFlags: 9, sinceHoldBegan: 1.2))
        // The key that opened the app (Return in the launcher, ⌘K) came before the hold.
        XCTAssertFalse(AppInputSourcesPolicy.isPersonsSwitch(sinceKey: 0.2, sinceFlags: 0.2, sinceHoldBegan: 0.1))
    }

    // MARK: The launcher hands its English back to the app's rule

    func testForgetWithoutAHoldHandsNothingOver() {
        PaletteInputSource.forget(toApp: true)
        XCTAssertFalse(PaletteInputSource.isHolding)
    }

    // MARK: A1–A3: results the screen states match what happened

    func testClipboardSaysItSavesOnlyWhenItDoes() {
        func status(engine: Bool = true, paused: Bool = false, loading: Bool = false,
                    storage: ClipboardStore.StorageStatus = .ok) -> ClipboardSavingStatus {
            ClipboardSavingStatus.resolve(engineOn: engine, paused: paused, resumesSoon: false, loading: loading, storage: storage)
        }
        XCTAssertEqual(status(), .saving)
        XCTAssertTrue(status().isSaving)
        XCTAssertEqual(status(engine: false), .pausedWithAOM, "AOM paused stops collecting")
        XCTAssertEqual(status(storage: .transientFailure), .locked, "a locked Keychain keeps copies in memory only")
        XCTAssertEqual(status(storage: .transientFailure).tileStatus, "Locked, Try Again")
        XCTAssertEqual(status(storage: .unreadableArchive), .unreadable)
        XCTAssertEqual(status(paused: true), .paused(resumesSoon: false))
        XCTAssertFalse(status(engine: false).isSaving)
        XCTAssertEqual(AOMPanelTileState.clipboard(on: true, loading: false, locked: false, expiring: 0, engineOn: false),
                       "Paused with AOM")
    }

    // MARK: A5: What's New says this version

    func testWhatsNewShowsOnlyWhatIsNewSinceTheLastVersion() {
        XCTAssertEqual(WhatsNew.compare("7.40.10", "7.40.9"), .orderedDescending)
        XCTAssertEqual(WhatsNew.compare("7.40", "7.40.0"), .orderedSame)
        let fromPrevious = WhatsNew.items(since: "7.62.0", upTo: "7.63.0")
        XCTAssertFalse(fromPrevious.isEmpty)
        XCTAssertTrue(fromPrevious.allSatisfy { $0.version == "7.63.0" })
        let fromOlder = Set(WhatsNew.items(since: "7.61.0", upTo: "7.63.0").map(\.version))
        XCTAssertEqual(fromOlder, ["7.62.0", "7.63.0"])
        XCTAssertTrue(WhatsNew.items(since: "7.63.0", upTo: "7.63.0").isEmpty, "a re-launch shows nothing")
        XCTAssertTrue(WhatsNew.items(since: "7.39.0", upTo: "7.39.5").isEmpty, "nothing from the future")
    }

    // MARK: B6, B9, B10: one Find, page shortcuts in sidebar order

    func testPageShortcutsFollowTheSidebar() {
        let order = AOMMainTab.displayOrder
        XCTAssertEqual(order.count, AOMMainTab.allCases.count)
        XCTAssertEqual(Set(order), Set(AOMMainTab.allCases))
        XCTAssertEqual(order.first, .home)
        XCTAssertEqual(AOMMainTab.home.pageShortcutLabel, "⌘1")
        // 9.0-d: Now holds Today and Recap; Make starts at ⌘3.
        XCTAssertEqual(AOMMainTab.insights.pageShortcutLabel, "⌘2", "Recap, beside Today in Now")
        XCTAssertEqual(AOMMainTab.capture.pageShortcutLabel, "⌘3", "the first page of Make")
        XCTAssertTrue(AOMMainTab.allCases.allSatisfy { $0.pageShortcut != nil }, "every page has a shortcut")
        XCTAssertEqual(Set(AOMMainTab.allCases.compactMap(\.pageShortcutLabel)).count, AOMMainTab.allCases.count, "no two alike")
        XCTAssertEqual(AOMMainTab.displayOrder[9].pageShortcutLabel, "⌥⌘1")
    }

    // MARK: C11: an activity line says what ran

    func testARunOfADeletedAutomationStillSaysWhatRan() {
        let id = UUID()
        let named = GestureEvent(gesture: "⌘K", timestamp: Date(), fired: true, triggerID: id, triggerName: "Open KakaoTalk")
        XCTAssertEqual(WorkspaceRunAttribution.title(named, trigger: nil), "Ran “Open KakaoTalk” (deleted)")
        let unnamed = GestureEvent(gesture: "⌘K", timestamp: Date(), fired: true, triggerID: id)
        XCTAssertEqual(WorkspaceRunAttribution.title(unnamed, trigger: nil), "Ran a deleted automation (⌘K)")
        let trigger = Trigger(name: "Open KakaoTalk", input: .keyboardShortcut(KeyboardShortcut(keyCode: 40, modifiers: .command)))
        XCTAssertEqual(WorkspaceRunAttribution.title(unnamed, trigger: trigger), "Ran “\(trigger.displayName)”")
        let old = GestureEvent(gesture: "Three-Finger Tap", timestamp: Date(), fired: true)
        XCTAssertEqual(WorkspaceRunAttribution.title(old, trigger: nil), "Ran Three-Finger Tap")
    }

    // MARK: D15, D16: deleting a preset asks; Undo outlives the toast

    func testAnUndoToastReplacedByAnotherGoesToEditUndo() {
        let toast = AOMToastModel()
        var undone = false
        toast.show("First", action: { undone = true })
        toast.show("Second")
        XCTAssertEqual(toast.message, "Second")
        XCTAssertNil(toast.action)
        XCTAssertFalse(undone, "handing it over doesn't run it")
    }
}
