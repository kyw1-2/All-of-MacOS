import AppKit
import Carbon.HIToolbox
import SwiftUI
import XCTest
@testable import AOMCore
@testable import AllOfMacOS

final class LauncherCommandSpaceTests: XCTestCase {
    @MainActor
    func testSettingsSearchFindsTheLauncherShortcut() throws {
        let catalog = SettingsCatalog.items(sheet: .constant(nil))
        let row = try XCTUnwrap(catalog.first { $0.id == "launcherShortcut" })
        XCTAssertEqual(row.category, .shortcuts)
        for query in ["⌘Space", "cmd+space", "launchbar hotkey", "런치바 단축키", "커맨드 스페이스바"] {
            XCTAssertTrue(row.matchesSettingsQuery(query), query)
        }
        for query in ["cmd+space", " CMD + Space ", "Command-Space", "⌘Space", "⌘ Spacebar", "커맨드 스페이스바"] {
            let sections = SettingsSearch.sections(in: catalog, query: query, category: .general)
            XCTAssertEqual(sections.map(\.category), [.shortcuts], query)
            XCTAssertEqual(sections.flatMap(\.items).map(\.id), [row.id], query)
        }
    }

    @MainActor
    func testLiteralShortcutBeatsIncidentalWordsButDoesNotHijackOtherSearches() {
        // Exercise the same ordering as the Settings window with no keyboard
        // registration or preferences: General precedes Shortcuts.
        let appearance = SettingItem(id: "appearance", category: .general, title: "Appearance",
                                     subtitle: "Workspace", keywords: ["cmd", "CPU", "RAM"],
                                     content: AnyView(EmptyView()), group: "Appearance")
        let shortcut = SettingItem(id: "launcherShortcut", category: .shortcuts, title: "Launcher shortcut",
                                   subtitle: "", keywords: ["⌘Space"], content: AnyView(EmptyView()))
        func results(_ text: String) -> [String] {
            SettingsSearch.sections(in: [appearance, shortcut], query: text, category: .general)
                .flatMap(\.items).map(\.id)
        }
        XCTAssertEqual(results("cmd+space"), [shortcut.id])
        XCTAssertEqual(results("Launcher shortcut"), [shortcut.id])
        XCTAssertEqual(results("cmd+space appearance"), [appearance.id])
        XCTAssertEqual(results("CPU + RAM"), [appearance.id])
        XCTAssertEqual(results(""), [appearance.id])
        XCTAssertEqual(results("cmd+shift+space"), [])
    }

    func testCommandSpaceIsAnOptInLauncherKeyOnly() throws {
        let key = try XCTUnwrap(AOMLauncherShortcut(rawValue: "commandSpace"))
        XCTAssertTrue(AOMLauncherShortcut.allCases.contains(key))
        XCTAssertEqual(key.displayString, "⌘Space")
        XCTAssertEqual(key.keyCode, UInt32(kVK_Space))
        XCTAssertEqual(key.carbonModifiers, UInt32(cmdKey))
        let command = try XCTUnwrap(PaletteHotkeyRules.launcherShortcut(key))
        XCTAssertEqual(command.keyCode, UInt16(kVK_Space))
        XCTAssertEqual(command.modifiers, [.command])
        XCTAssertNotNil(PaletteHotkeyRules.problem(with: command), "Row hotkeys must not take the launcher's key")
        XCTAssertEqual(AOMLauncherShortcut.optionSpace.carbonModifiers, UInt32(optionKey))
        XCTAssertFalse(AOMLauncherShortcut.allCases.contains { $0.carbonModifiers == UInt32(controlKey | optionKey) })
    }

    func testOnlyTheEnabledExactSystemBindingBlocksCommandSpace() {
        func entry(_ code: Int, _ flags: Int, enabled: Bool) -> [String: Any] {
            [kHISymbolicHotKeyCode: NSNumber(value: code),
             kHISymbolicHotKeyModifiers: NSNumber(value: flags),
             kHISymbolicHotKeyEnabled: NSNumber(value: enabled)]
        }
        let otherKeys = [entry(kVK_Space, cmdKey, enabled: false),
                         entry(kVK_Space, cmdKey | optionKey, enabled: true),
                         entry(kVK_ANSI_K, cmdKey, enabled: true)]
        XCTAssertFalse(AOMLauncherShortcut.systemUsesCommandSpace(otherKeys))
        XCTAssertTrue(AOMLauncherShortcut.systemUsesCommandSpace(otherKeys + [entry(kVK_Space, cmdKey, enabled: true)]))
    }

    func testReservationRefusalAndRetryKeepTheWorkingKeyUntilSuccess() {
        var binding = LauncherHotKeyBinding<String>()
        var events: [String] = []
        let inUse = OSStatus(eventHotKeyExistsErr)
        func select(_ key: AOMLauncherShortcut, reserved: Bool = false, refused: Bool = false) -> GlobalHotKeyManager.Status {
            binding.apply(key, checkCommandSpace: {
                events.append("check")
                return reserved ? inUse : noErr
            }, register: { code, modifiers, options in
                XCTAssertEqual(code, UInt32(kVK_Space))
                XCTAssertEqual(modifiers, key.carbonModifiers)
                XCTAssertEqual(options, key == .commandSpace ? OptionBits(kEventHotKeyExclusive) : 0)
                events.append("register \(key.rawValue)")
                return refused ? (inUse, nil) : (noErr, key.rawValue)
            }, unregister: { events.append("release \($0)") }, remember: { events.append("save \($0.rawValue)") })
        }

        XCTAssertNil(binding.registeredShortcut)
        XCTAssertEqual(select(.optionSpace), .active)
        XCTAssertEqual(binding.registeredShortcut, .optionSpace)
        XCTAssertEqual(events, ["register optionSpace", "save optionSpace"])
        events.removeAll()
        XCTAssertEqual(select(.commandSpace, reserved: true), .failed(inUse))
        XCTAssertEqual(events, ["check"], "Spotlight holds it; no registration, save or release")
        events.removeAll()
        XCTAssertEqual(select(.commandSpace, refused: true), .failed(inUse))
        XCTAssertEqual(binding.registeredShortcut, .optionSpace, "A failed replacement keeps the live hint")
        XCTAssertEqual(select(.optionSpace), .active)
        XCTAssertEqual(events, ["check", "register commandSpace"], "A refused key must not displace the old one")
        events.removeAll()
        XCTAssertEqual(select(.commandSpace), .active)
        XCTAssertEqual(binding.registeredShortcut, .commandSpace)
        XCTAssertEqual(events, ["check", "register commandSpace", "release optionSpace", "save commandSpace"])
        events.removeAll()
        XCTAssertEqual(select(.off), .off)
        XCTAssertNil(binding.registeredShortcut)
        XCTAssertEqual(events, ["release commandSpace", "save off"])
    }

    func testMissingReferenceIsNotSuccessAndAClashExplainsHowToRetry() throws {
        var binding = LauncherHotKeyBinding<String>()
        let result = binding.apply(.commandSpace, checkCommandSpace: { noErr },
                                   register: { _, _, _ in (noErr, nil) },
                                   unregister: { _ in XCTFail("No key to release") },
                                   remember: { _ in XCTFail("Nothing registered") })
        XCTAssertEqual(result, .failed(OSStatus(paramErr)))
        let message = try XCTUnwrap(ShortcutClashMessage.make("⌘Space", status: .failed(OSStatus(eventHotKeyExistsErr))))
        XCTAssertTrue(message.why.contains("Keyboard Shortcuts › Spotlight"))
        XCTAssertTrue(message.fix.contains("retry"))
        XCTAssertNil(ShortcutClashMessage.make("⌘Space", status: .active))
    }
}
