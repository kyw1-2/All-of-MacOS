import XCTest
@testable import AOMCore
@testable import AllOfMacOS

/// 9.2 (re-review 02): what a recording keeps and how it is written.
final class AOM92RecordingTests: XCTestCase {
    private func movie() -> URL {
        let url = FileManager.default.temporaryDirectory.appendingPathComponent("aom-journal-\(UUID().uuidString).mp4")
        addTeardownBlock { AOMCursorJournal.remove(for: url) }
        return url
    }

    func testAJournalIsReadBackAsOneTrack() throws {
        let movie = movie(), journal = AOMCursorJournal(movie: movie)
        XCTAssertNil(AOMCursorJournal.read(for: movie))
        for second in 0..<3 {
            let base = Double(second)
            try journal.add(AOMCursorTrack(points: (0..<60).map { AOMCursorPoint(time: base + Double($0) / 60, x: 0.5, y: 0.25, visible: true) },
                                           clicks: [AOMClickEvent(time: base, x: 0.1, y: 0.2, button: 0)],
                                           keystrokes: [AOMKeystrokeEvent(time: base, label: "⌘C")], activity: [], pointerInVideo: false))
        }
        let track = try XCTUnwrap(AOMCursorJournal.read(for: movie))
        XCTAssertEqual(track.points.count, 180)
        XCTAssertEqual(track.clicks?.map(\.time), [0, 1, 2])
        XCTAssertEqual(track.keystrokes?.count, 3)
        XCTAssertEqual(track.pointerInVideo, false)
    }

    func testALineCutShortIsLeftOut() throws {
        let movie = movie(), journal = AOMCursorJournal(movie: movie)
        try journal.add(AOMCursorTrack(points: [AOMCursorPoint(time: 1, x: 0, y: 0)]))
        let file = try FileHandle(forWritingTo: AOMCursorJournal.url(for: movie))
        try file.seekToEnd()
        try file.write(contentsOf: Data(#"{"points":[{"time":2,"x"#.utf8))
        try file.close()
        XCTAssertEqual(AOMCursorJournal.read(for: movie)?.points.map(\.time), [1])
    }
}
