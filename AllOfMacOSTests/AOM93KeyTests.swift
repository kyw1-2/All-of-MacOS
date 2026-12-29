import AOMCore
import AppKit
import XCTest
@testable import AllOfMacOS

/// 9.3 (U8): keys that can be changed are read from one place, those that do two
/// things are found, and F6 goes round the window.
@MainActor
final class AOM93KeyTests: XCTestCase {
    private func key(_ code: UInt16, _ flags: NSEvent.ModifierFlags) -> KeyboardShortcut { KeyboardShortcut(keyCode: code, modifiers: flags) }

    /// A key that can be changed, written on a screen, is wrong once it is.
    func testNoScreenWritesDownAKeyThatCanBeChanged() throws {
        let app = URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent().appendingPathComponent("AllOfMacOS")
        let files = try XCTUnwrap(FileManager.default.enumerator(at: app, includingPropertiesForKeys: nil)).compactMap { $0 as? URL }
        let usual = CaptureShortcutAction.allCases.compactMap(\.defaultShortcut) + TextCaptureShortcutAction.allCases.compactMap(\.defaultShortcut)
            + ClipboardShortcuts.Command.allCases.compactMap(\.initial)
        var keys = Set(usual.map(\.displayString)).union(["⌥Space", "⌃⌥N"])
        // The Capture and Clipboard windows' own Copy, which can't be changed.
        keys.remove("⇧⌘C")
        XCTAssertGreaterThan(keys.count, 10)
        // What a release said; words the search takes; macOS's own keys.
        let mayName = ["WhatsNewPanel.swift", "SettingsCatalog.swift"]
        var written: [String] = []
        for file in files where file.pathExtension == "swift" && !mayName.contains(file.lastPathComponent) {
            for line in try String(contentsOf: file, encoding: .utf8).components(separatedBy: "\n") {
                let code = line.trimmingCharacters(in: .whitespaces)
                guard !code.hasPrefix("//"), !code.contains("System Settings") else { continue }
                let quoted = code.components(separatedBy: "\"").enumerated().filter { $0.offset % 2 == 1 }.map(\.element)
                // ⌥⇧⌘S holds ⇧⌘S: the whole combination counts.
                for text in quoted {
                    for key in keys where text.ranges(of: key).contains(where: { range in
                        let before = range.lowerBound > text.startIndex ? text[text.index(before: range.lowerBound)] : " "
                        let after = range.upperBound < text.endIndex ? text[range.upperBound] : " "
                        return !"⌃⌥⇧⌘".contains(before) && !after.isLetter && !after.isNumber && after != "/"
                    }) { written.append("\(file.lastPathComponent): \(key) in \(text)") }
                }
            }
        }
        XCTAssertEqual(written, [])
    }

    func testEveryKeyIsInTheList() {
        let all = AOMKey.all
        XCTAssertEqual(Set(all.map(\.id)).count, all.count)
        XCTAssertGreaterThanOrEqual(all.count, 2 + CaptureShortcutAction.allCases.count + ClipboardShortcuts.Command.allCases.count + TextCaptureShortcutAction.allCases.count)
        XCTAssertEqual(AOMKey.capture(.history).keys, CaptureShortcuts.shared.shortcut(for: .history)?.displayString)
        XCTAssertEqual(AOMKey.overlaps().filter { $0.keys.count > 1 }, [], "The keys AOM comes with don't share one.")
    }

    func testAKeyThatDoesTwoThingsIsFoundOnce() {
        let a = key(9, [.command, .shift]), b = key(8, [.command, .shift])
        let overlaps = AOMKey.overlaps([(.clip(.history), a), (.capture(.ocr), b), (.capture(.history), key(9, [.command, .shift]))],
                                       others: [("Automation: Paste", b), ("Automation: Other", key(1, .command))])
        XCTAssertEqual(overlaps.map(\.keys), [[.clip(.history), .capture(.history)], [.capture(.ocr)]])
        XCTAssertEqual(overlaps.last?.others, ["Automation: Paste"])
        XCTAssertEqual(AOMKeyOverlapsSection.rest(of: overlaps[0], except: .clip(.history)), "Capture History")
        XCTAssertEqual(AOMKeyOverlapsRow.line(set: 14, overlaps: 0), "14 set, none used twice")
        XCTAssertEqual(AOMKeyOverlapsRow.line(set: 14, overlaps: 2), "14 set, 2 used more than once")
    }

    func testTheRecorderSaysWhoHasTheKey() {
        typealias R = AOMKeyRecorder
        XCTAssertEqual(R.answer(to: key(53, []), owners: { _ in [] }), .cancel)
        XCTAssertEqual(R.answer(to: key(51, []), owners: { _ in [] }), .clear)
        XCTAssertEqual(R.answer(to: key(9, []), owners: { _ in [] }), .wait)
        XCTAssertEqual(R.answer(to: key(9, [.command, .shift]), owners: { _ in [] }), .take)
        XCTAssertEqual(R.answer(to: key(9, [.command, .shift]), owners: { _ in ["Clipboard History"] }), .refuse("⇧⌘V is in use: Clipboard History."))
        XCTAssertEqual(AOMKey.owners(of: key(9, [.command, .shift]), except: .clip(.history)), [])
        XCTAssertEqual(AOMKey.owners(of: key(9, [.command, .shift]), except: .capture(.ocr)), ["Clipboard History"])
    }

    func testWhatIsGoingOnComesFirstInTheHints() {
        let keys: (AOMKey) -> String? = { $0 == .capture(.pauseRecording) ? nil : "K" }
        let running = AOMKeyHint.running(isRecording: true, isPaused: false, stack: 3, key: keys)
        XCTAssertEqual(running.map(\.title), ["Stop Recording", "Paste Next of 3"], "A key that was cleared has no hint.")
        XCTAssertEqual(AOMKeyHint.running(isRecording: false, isPaused: false, stack: 0, key: keys), [])
        let usual = (1...5).map { AOMKeyHint(keys: "\($0)", title: "T\($0)") }
        XCTAssertEqual(AOMKeyHint.shown(running, usual).map(\.keys), ["K", "K", "1", "2", "3"])
    }

    func testTheArrowsStayInTheBar() {
        let ids = ["copy", "save", "share"]
        XCTAssertEqual(AOMBarStrip.next("copy", in: ids, by: 1), "save")
        XCTAssertEqual(AOMBarStrip.next("share", in: ids, by: 1), "share")
        XCTAssertEqual(AOMBarStrip.next("copy", in: ids, by: -1), "copy")
        XCTAssertEqual(AOMBarStrip.next("gone", in: ids, by: 1), "copy")
    }

    func testF6GoesRoundTheWindow() {
        typealias W = AOMWindowParts
        XCTAssertEqual(W.order(from: nil, backwards: false), [.sidebar, .list, .inspector, .bar])
        XCTAssertEqual(W.order(from: .list, backwards: false), [.inspector, .bar, .sidebar])
        XCTAssertEqual(W.order(from: .sidebar, backwards: true), [.bar, .inspector, .list])

        let window = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 600, height: 400), styleMask: [.titled], backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false
        let content = window.contentView!
        func add(_ part: W.Part, _ frame: NSRect, _ view: NSView?, take: (() -> Void)? = nil) {
            let marker = W.Marker(frame: frame)
            (marker.part, marker.take) = (part, take)
            content.addSubview(marker)
            if let view { view.frame = frame.insetBy(dx: 4, dy: 4); content.addSubview(view) }
        }
        // A list stands in a scroll view, which gives it its size.
        let sidebar = NSTableView(), scroll = NSScrollView(), field = NSTextField(string: "")
        sidebar.addTableColumn(NSTableColumn(identifier: .init("name")))
        scroll.documentView = sidebar
        var barTook = 0
        add(.sidebar, NSRect(x: 0, y: 0, width: 150, height: 400), scroll)
        add(.list, NSRect(x: 150, y: 40, width: 450, height: 360), nil)
        add(.inspector, NSRect(x: 450, y: 40, width: 150, height: 360), field)
        add(.bar, NSRect(x: 150, y: 0, width: 450, height: 40), nil) { barTook += 1 }
        W.move(in: window)
        XCTAssertTrue(window.firstResponder === sidebar)
        XCTAssertEqual(W.current(in: window), .sidebar)
        // The page has nothing that takes keys but the inspector's field.
        W.move(in: window)
        XCTAssertEqual(W.current(in: window), .inspector)
        W.move(in: window)
        XCTAssertEqual(barTook, 1)
        window.close()
    }
}
