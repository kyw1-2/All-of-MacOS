import AOMCore
import XCTest

/// 9.4 (U9): the parts of a recording under the hand.
final class AOM94TimelineTests: XCTestCase {
    private let parts = [AOMStudioClip(start: 0, end: 4), AOMStudioClip(start: 6, end: 10)]

    private func ranges(_ clips: [AOMStudioClip]) -> [[Double]] { clips.map { [$0.start, $0.end] } }

    func testAnEdgeStopsAtItsNeighbourAndAtTheShortest() {
        let far = AOMTimelineEdit.trimmed(parts, id: parts[1].id, edge: .start, to: 1, duration: 12)
        XCTAssertEqual(ranges(far.clips), [[0, 4], [4, 10]])
        XCTAssertFalse(far.isShortest)
        let short = AOMTimelineEdit.trimmed(parts, id: parts[1].id, edge: .start, to: 11, duration: 12)
        XCTAssertEqual(short.clips[1].duration, AOMTimelineEdit.shortest, accuracy: 0.0001)
        XCTAssertTrue(short.isShortest)
        XCTAssertEqual(ranges(AOMTimelineEdit.trimmed(parts, id: parts[1].id, edge: .end, to: 40, duration: 12).clips), [[0, 4], [6, 12]])
        XCTAssertEqual(ranges(AOMTimelineEdit.trimmed(parts, id: parts[0].id, edge: .end, to: 8, duration: 12).clips), [[0, 6], [6, 10]])
        XCTAssertTrue(AOMTimelineEdit.trimmed(parts, id: parts[0].id, edge: .end, to: -3, duration: 12).isShortest)
        XCTAssertEqual(AOMTimelineEdit.trimmed(parts, id: UUID(), edge: .end, to: 3, duration: 12).clips, parts)
    }

    func testACutComesBackAlone() {
        XCTAssertEqual(AOMTimelineEdit.cuts(parts, duration: 12), [4...6, 10...12])
        XCTAssertEqual(ranges(AOMTimelineEdit.restoring(4...6, in: parts)), [[0, 10]])
        XCTAssertEqual(ranges(AOMTimelineEdit.restoring(10...12, in: parts)), [[0, 4], [6, 12]])
        XCTAssertEqual(ranges(AOMTimelineEdit.restoring(4...6, in: Array(parts.reversed()))), [[6, 10], [0, 6]], "in another order they stay two")
        XCTAssertEqual(ranges(AOMTimelineEdit.restoring(5...5.5, in: parts)), [[0, 4], [5, 5.5], [6, 10]])
        XCTAssertEqual(AOMTimelineEdit.cuts([AOMStudioClip(start: 0, end: 12)], duration: 12), [])
    }

    func testTheArrowsGoFromSeamToSeam() {
        XCTAssertEqual(AOMTimelineEdit.seam(parts, from: 0, forward: true), 4)
        XCTAssertEqual(AOMTimelineEdit.seam(parts, from: 4, forward: true), 6)
        XCTAssertEqual(AOMTimelineEdit.seam(parts, from: 5, forward: false), 4)
        XCTAssertNil(AOMTimelineEdit.seam(parts, from: 10, forward: true))
    }

    func testALabelStaysInTheRecording() {
        let key = AOMKeystrokeEvent(time: 2, label: "⌘C")
        XCTAssertEqual(AOMTimelineEdit.moved(key, to: 40, duration: 12).time, 11.8, accuracy: 0.0001)
        XCTAssertEqual(AOMTimelineEdit.moved(key, to: -1, duration: 12).time, 0)
        XCTAssertEqual(AOMTimelineEdit.ending(key, at: 5).duration, 3)
        XCTAssertEqual(AOMTimelineEdit.ending(key, at: 1).duration, AOMTimelineEdit.shortest)
        XCTAssertEqual(AOMTimelineEdit.ending(key, at: 90).duration, 10)
    }

    func testTheEnlargedPartAndTheWords() {
        XCTAssertEqual(AOMTimelineEdit.window(around: 1, duration: 100), 0...12.5)
        XCTAssertEqual(AOMTimelineEdit.window(around: 99, duration: 100), 87.5...100)
        XCTAssertEqual(AOMTimelineEdit.window(around: 2, duration: 4), 0...4)
        XCTAssertEqual(AOMTimelineEdit.words(pauses: 12, seconds: 41.2), "12 pauses, 0:41 shorter")
        XCTAssertEqual(AOMTimelineEdit.words(pauses: 1, seconds: 0.64), "1 pause, 0.6 s shorter")
        XCTAssertEqual(AOMTimelineEdit.words(pauses: 3, seconds: 125), "3 pauses, 2:05 shorter")
    }
}
