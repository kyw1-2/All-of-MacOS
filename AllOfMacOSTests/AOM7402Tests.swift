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
    private func source(_ path: String) throws -> String {
        try String(contentsOf: AOMSourceTree.repository.appendingPathComponent(path), encoding: .utf8)
    }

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

    func testTheLauncherHandsItsEnglishToTheAppsRule() throws {
        let launcher = try source("AllOfMacOS/Views/AOMLauncherController.swift")
        XCTAssertTrue(launcher.contains("if !restoresInput { PaletteInputSource.forget(toApp: true) }"),
                      "an action that closes the launcher gives the app in front its rule again")
        let palette = try source("AllOfMacOS/Services/Palette/PaletteInputSource.swift")
        XCTAssertTrue(palette.contains("AppInputSources.shared.launcherReleased(english: english)"))
        XCTAssertTrue(palette.contains("static var isHolding: Bool { selected != nil }"))
        let module = try source("AllOfMacOS/Services/InputSources/AppInputSourcesModule.swift")
        XCTAssertFalse(module.contains("typedSince"), "a modifier let go no longer cancels the check")
        XCTAssertTrue(module.contains("guard !PaletteInputSource.isHolding else { return }"),
                      "the launcher's English is never remembered as the app's source")
    }

    func testForgetWithoutAHoldHandsNothingOver() {
        PaletteInputSource.forget(toApp: true)
        XCTAssertFalse(PaletteInputSource.isHolding)
    }
}
