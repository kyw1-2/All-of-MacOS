@testable import AllOfMacOS
import AOMCore
import SwiftUI
import XCTest

/// U12: every setting of the window can be put back on its own, and what
/// changed is named with who did it.
@MainActor
final class AOM94SettingsChangedTests: XCTestCase {
    private func defaults() -> (UserDefaults, String) {
        let suite = "AOM94SettingsChangedTests.\(UUID().uuidString)", defaults = UserDefaults(suiteName: suite)!
        addTeardownBlock { defaults.removePersistentDomain(forName: suite) }
        return (defaults, suite)
    }

    func testEveryRowSaysWhatItKeepsOrWhyItKeepsNothing() {
        let items = SettingsCatalog.items(sheet: .constant(nil))
        let silent = items.filter { !$0.navigationOnly && $0.stored.isEmpty && SettingKeys.withoutValue[$0.id] == nil }.map(\.id)
        XCTAssertEqual(silent, [])
        let ids = Set(items.map(\.id))
        XCTAssertEqual(Set(SettingKeys.special.keys).subtracting(ids), [], "a row that is gone")
        XCTAssertEqual(Set(SettingKeys.withoutValue.keys).subtracting(ids), [], "a row that is gone")
    }

    /// Done when: every registered setting can be put back one by one.
    func testEveryRowGoesBackToItsDefaultAlone() throws {
        let (defaults, suite) = defaults()
        let items = SettingsCatalog.items(sheet: .constant(nil)).filter { !$0.stored.isEmpty }
        XCTAssertGreaterThan(items.count, 90)
        for item in items {
            for one in item.stored {
                switch one.usual {
                case .flag(let usual): defaults.set(!usual, forKey: one.key)
                case .number(let usual): defaults.set(usual + 1, forKey: one.key)
                case .text(let usual): defaults.set(usual + "x", forKey: one.key)
                default: defaults.set(["something"], forKey: one.key)
                }
                XCTAssertTrue(one.isChanged(in: defaults), "\(item.id): \(one.key)")
            }
        }
        let model = SettingsChangedModel(defaults: defaults, domain: suite)
        model.follow(items)
        XCTAssertEqual(model.rows, Set(items.map(\.id)))
        for item in items {
            model.putBack(item)
            XCTAssertFalse(model.rows.contains(item.id), item.id)
            for one in item.stored { XCTAssertNil(defaults.object(forKey: one.key), one.key) }
        }
        XCTAssertEqual(model.rows, [])
        model.rest()
    }

    func testTheUsualValueIsNoChange() {
        let (defaults, _) = defaults()
        for item in SettingsCatalog.items(sheet: .constant(nil)) {
            for one in item.stored {
                XCTAssertFalse(one.isChanged(in: defaults), "\(item.id): nothing is saved")
                switch one.usual {
                case .flag(let usual): defaults.set(usual, forKey: one.key)
                case .number(let usual): defaults.set(usual, forKey: one.key)
                case .text(let usual): defaults.set(usual, forKey: one.key)
                default: continue
                }
                XCTAssertFalse(one.isChanged(in: defaults), "\(item.id): \(one.key)")
            }
        }
        // A switch written as a number by another tool.
        defaults.set(1, forKey: "AOMReverseMouseWheel")
        XCTAssertTrue(SettingStored.flag("AOMReverseMouseWheel").isChanged(in: defaults))
        XCTAssertFalse(SettingStored.flag("AOMReverseMouseWheel", true).isChanged(in: defaults))
    }

    func testValuesReadInTheRowsWords() {
        let format = SettingStored.text("k", "png", [("PNG", "png"), ("JPEG", "jpeg")])
        XCTAssertEqual(format.words("jpeg"), "JPEG")
        XCTAssertEqual(format.words(nil), "PNG", "not saved: the usual one")
        XCTAssertNil(format.words("a private text"))
        XCTAssertEqual(SettingStored.flag("k").words(true), "On")
        XCTAssertEqual(SettingStored.flag("k").words(1), "On")
        XCTAssertEqual(SettingStored.number("k", 0.5, percent: true).words(0.68), "68%")
        XCTAssertEqual(SettingStored.number("k", 0.6, decimals: 2).words(0.25), "0.25")
        XCTAssertEqual(SettingStored.any("k").words(["a", "b"]), "2 items")
        XCTAssertEqual(SettingStored.any("k").words(nil), "Not set")
    }

    func testAKeyReadsAsWords() {
        XCTAssertEqual(SettingDefaults.readable("AOMTitleBarSnapGrid"), "Title bar snap grid")
        XCTAssertEqual(SettingDefaults.readable("AOMHUDMode"), "HUD mode")
        XCTAssertEqual(SettingDefaults.readable("AOMWindowGrab.raises"), "Window grab raises")
        XCTAssertEqual(SettingDefaults.readable("AOMModules.v1"), "Modules")
        XCTAssertEqual(SettingDefaults.readable("AOMExtra.windowGrab"), "Window grab")
    }

    // MARK: Who changed what

    private func change(_ key: String, _ old: Any?, _ new: Any?, _ at: TimeInterval, _ author: SettingsChange.Author = .you) -> SettingsChange {
        SettingsChange(key: key, at: Date(timeIntervalSince1970: at), author: author, old: SettingsChange.data(old), new: SettingsChange.data(new))
    }

    func testDifferencesAreFoundBothWays() {
        let found = SettingsChangeLog.differences(["a": 1, "b": true, "c": "x"], ["a": 2, "b": true, "d": ["y"]])
        XCTAssertEqual(found.map(\.key), ["a", "c", "d"])
        XCTAssertNil(found[1].new)
        XCTAssertNil(found[2].old)
    }

    func testStepsOfASliderAreOneChangeAndThereAndBackIsNone() {
        var list = SettingsChangeLog.adding([change("size", 1, 2, 0)], to: [])
        list = SettingsChangeLog.adding([change("size", 2, 3, 5)], to: list)
        XCTAssertEqual(list.count, 1)
        XCTAssertEqual(list[0].oldValue as? Int, 1)
        XCTAssertEqual(list[0].newValue as? Int, 3)
        list = SettingsChangeLog.adding([change("size", 3, 1, 9)], to: list)
        XCTAssertEqual(list, [])
        // Another hand, or later, is a change of its own.
        list = SettingsChangeLog.adding([change("size", 1, 2, 0), change("size", 2, 3, 5, .automation("Lecture"))], to: [])
        XCTAssertEqual(list.map(\.author), [.automation("Lecture"), .you])
        list = SettingsChangeLog.adding([change("size", 3, 4, 500, .automation("Lecture"))], to: list)
        XCTAssertEqual(list.count, 3)
        let many = (0..<150).map { change("k\($0)", 0, 1, Double($0)) }
        XCTAssertEqual(SettingsChangeLog.adding(many, to: []).count, SettingsChangeLog.kept)
    }

    func testTheAuthorIsTheAutomationThatJustRan() {
        let now = Date()
        XCTAssertEqual(SettingsChangeLog.author(run: ("Lecture", now.addingTimeInterval(-1)), now: now, isInFront: true), .automation("Lecture"))
        XCTAssertEqual(SettingsChangeLog.author(run: ("Lecture", now.addingTimeInterval(-9)), now: now, isInFront: true), .you)
        XCTAssertEqual(SettingsChangeLog.author(run: nil, now: now, isInFront: false), .aom)
        XCTAssertEqual(SettingsChange.Author.automation("Lecture").title, "Automation “Lecture”")
    }

    func testOneChangeIsUndoneToTheValueBefore() {
        let (defaults, suite) = defaults()
        defaults.set("jpeg", forKey: "AOMCaptureFormat")
        let model = SettingsChangedModel(defaults: defaults, domain: suite)
        model.undo(change("AOMCaptureFormat", "heic", "jpeg", 0))
        XCTAssertEqual(defaults.string(forKey: "AOMCaptureFormat"), "heic")
        model.undo(change("AOMCaptureFormat", nil, "heic", 0))
        XCTAssertNil(defaults.object(forKey: "AOMCaptureFormat"))
    }

    func testUnreadablePreferencesSurviveEditsWithoutDuplicatingRecoveryCopies() throws {
        let (defaults, _) = defaults()
        let bad = Data("[".utf8)
        let keys = [CopyRuleStore.defaultsKey, SmartPinboardRuleStore.defaultsKey,
                    PaletteFolderFavorites.key, PaletteHotkeyStore.key]
        for key in keys { defaults.set(bad, forKey: key) }
        _ = PaletteHotkeyStore(defaults: defaults)
        let rules = CopyRuleStore(defaults: defaults)
        _ = CopyRuleStore(defaults: defaults)
        let boards = SmartPinboardRuleStore(defaults: defaults)
        let favorites = PaletteFolderFavorites(defaults: defaults)
        rules.save([])
        boards.setRules([], for: UUID())
        favorites.add(URL(fileURLWithPath: "/Synthetic"), query: "example")
        for key in keys {
            XCTAssertEqual(defaults.data(forKey: key + ".unreadable"), bad)
            XCTAssertNil(defaults.object(forKey: key + ".unreadable.2"))
        }
        XCTAssertEqual(PaletteFolderFavorites(defaults: defaults).items.count, 1)
        defaults.set(Data("[]".utf8), forKey: "valid")
        XCTAssertEqual(StoredPreference.read([Int].self, key: "valid", in: defaults), [])
        XCTAssertNil(defaults.object(forKey: "valid.unreadable"))
    }

    func testSettingsPreloadCannotUndoAnEarlyEditOrClear() async throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: root) }
        let file = root.appendingPathComponent("changes.json")
        let old = try JSONEncoder().encode([change("a", 1, 2, 0)])
        for action in ["open", "edit", "clear"] {
            try old.write(to: file)
            let history = SettingsChangeLog(file: file)
            let pending = try XCTUnwrap(history.preload { _ in
                XCTAssertFalse(Thread.isMainThread)
                return old
            })
            if action == "edit" { history.note([change("b", 3, 4, 1)]) }
            if action == "clear" { history.clear() }
            await pending.value
            history.finishWrites()
            let keys = action == "open" ? ["a"] : action == "edit" ? ["b", "a"] : []
            XCTAssertEqual(history.changes.map(\.key), keys)
            XCTAssertEqual(try JSONDecoder().decode([SettingsChange].self, from: Data(contentsOf: file)).map(\.key), keys)
        }
    }

    func testSettingsHistoryPreservesDamageAndMergesEarlyChanges() throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: root) }
        let url = root.appendingPathComponent("changes.json")
        let old = change("a", 1, 2, 0)
        try JSONEncoder().encode([old]).write(to: url)
        let early = SettingsChangeLog(file: url)
        early.note([change("b", 2, 3, 1)])
        early.finishWrites()
        XCTAssertEqual(early.changes.map(\.key), ["b", "a"])
        let broken = Data("[{".utf8)
        try broken.write(to: url)
        let log = SettingsChangeLog(file: url)
        log.note([old])
        log.finishWrites()
        let saved = try FileManager.default.contentsOfDirectory(at: root, includingPropertiesForKeys: nil)
        let aside = try XCTUnwrap(saved.first { $0.lastPathComponent.contains("unreadable") })
        XCTAssertEqual(try Data(contentsOf: aside), broken)
        XCTAssertEqual(try JSONDecoder().decode([SettingsChange].self, from: Data(contentsOf: url)).map(\.key), ["a"])
    }

    func testChangeHistoryReportsFailedSaveAndClearUntilRecovery() async throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: root) }
        try Data().write(to: root)
        let log = SettingsChangeLog(file: root.appendingPathComponent("changes.json"))
        var notices: [String] = []
        log.reportFailure = { notices.append($0) }
        log.note([change("a", 1, 2, 0)])
        for _ in 0..<200 where notices.isEmpty { try await Task.sleep(for: .milliseconds(10)) }
        XCTAssertEqual(notices.count, 1)
        XCTAssertEqual(log.changes.count, 1)
        log.clear()
        for _ in 0..<200 where notices.count < 2 { try await Task.sleep(for: .milliseconds(10)) }
        XCTAssertTrue(notices.last?.contains("clear") == true)
        try FileManager.default.removeItem(at: root)
        log.note([change("b", 0, 1, 1)])
        for _ in 0..<200 where log.saveProblem != nil { try await Task.sleep(for: .milliseconds(10)) }
        XCTAssertNil(log.saveProblem)
        XCTAssertEqual(notices.count, 2)
    }

    func testUndoOfAnOmittedOldValueNeverDeletesItsReplacement() throws {
        let (defaults, suite) = defaults()
        let model = SettingsChangedModel(defaults: defaults, domain: suite)
        let key = "AOMCaptureFormat"
        let first = SettingsChange.record(key: key, author: .you, old: String(repeating: "x", count: 5000), new: "jpeg")
        let next = SettingsChange.record(key: key, author: .you, old: "jpeg", new: "png")
        let merged = try XCTUnwrap(SettingsChangeLog.adding([next], to: [first]).first)
        let saved = try JSONDecoder().decode(SettingsChange.self, from: JSONEncoder().encode(merged))
        XCTAssertFalse(saved.canRestore)
        defaults.set("png", forKey: key)
        model.undo(saved)
        XCTAssertEqual(defaults.string(forKey: key), "png")
        XCTAssertTrue(change(key, nil, "png", 0).canRestore)
    }

    func testAChangeIsKeptAsAFileAndALongValueIsnt() throws {
        let one = change("a", true, ["x": 1], 0, .automation(nil))
        XCTAssertEqual(try JSONDecoder().decode(SettingsChange.self, from: JSONEncoder().encode(one)), one)
        XCTAssertNil(SettingsChange.data(String(repeating: "x", count: 5_000)))
    }

    /// Traces of use and this Mac's own state are no settings.
    func testOnlyPreferencesAreListed() {
        XCTAssertTrue(SettingDefaults.isPreference("AOMCaptureFormat"))
        for key in ["AOMSettingsLastCategory", "AOMSessionStart", "AOMGestureEvents", "NSWindow Frame main", "AOMMCPEnabled"] {
            XCTAssertFalse(SettingDefaults.isPreference(key), key)
        }
    }

    // MARK: Setups for recordings

    func testASetupSaysWhatChangesAndGoesBack() {
        let (defaults, _) = defaults()
        defaults.set("gif", forKey: CaptureSettings.PreferenceKey.recordingOutputFormat)
        let changes = CaptureSetup.lecture.changes(in: defaults)
        XCTAssertEqual(changes.first, .init(title: "Recording format", before: "GIF", after: "MP4"))
        XCTAssertFalse(changes.contains { $0.title == "Frame rate" }, "it is 30 already")
        let before = CaptureSetup.lecture.apply(to: defaults)
        XCTAssertEqual(before.count, changes.count)
        XCTAssertEqual(CaptureSetup.lecture.changes(in: defaults), [])
        XCTAssertTrue(defaults.bool(forKey: CaptureSettings.PreferenceKey.recordingCameraOverlay))
        CaptureSetup.putBack(before, in: defaults)
        XCTAssertEqual(defaults.string(forKey: CaptureSettings.PreferenceKey.recordingOutputFormat), "gif")
        XCTAssertNil(defaults.object(forKey: CaptureSettings.PreferenceKey.recordingCameraOverlay))
        for setup in CaptureSetup.allCases {
            XCTAssertEqual(Set(setup.parts.map(\.title)).count, setup.parts.count)
            XCTAssertLessThanOrEqual(setup.detail.count, 60)
        }
    }

    /// A folded line names what is behind it, and every name is a section.
    func testFoldedSectionsNameWhatTheyHold() throws {
        let root = URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent()
        let capture = try String(contentsOf: root.appendingPathComponent("AllOfMacOS/Views/Capture/CaptureSettingsView.swift"), encoding: .utf8)
        for (title, names) in CaptureSettingsView.folded {
            XCTAssertTrue(capture.contains("AOMSection(\"\(title)\""), title)
            XCTAssertLessThanOrEqual(names.count, 60)
        }
        let clipboard = try ["ClipboardSettingsView", "ClipboardIntelligenceSettingsView"].map {
            try String(contentsOf: root.appendingPathComponent("AllOfMacOS/Views/Clipboard/\($0).swift"), encoding: .utf8)
        }.joined()
        for (title, names) in ClipboardSettingsView.folded {
            XCTAssertTrue(clipboard.contains("AOMSection(\"\(title)\""), title)
            XCTAssertLessThanOrEqual(names.count, 60)
        }
    }

    func testALinkNamesItsRow() {
        let items = SettingsCatalog.items(sheet: .constant(nil))
        for place in AOMSettingsLink.rows {
            let parts = place.split(separator: "#").map(String.init)
            XCTAssertEqual(parts.count, 2, place)
            XCTAssertTrue(items.contains { $0.category.rawValue == parts[0] && $0.id == parts[1] }, place)
        }
    }
}
