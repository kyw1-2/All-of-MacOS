@testable import AOMCore
@testable import AllOfMacOS
import XCTest

/// 9.4: the gallery as a wall of pictures, and the days down its edge.
final class AOM94CaptureTests: XCTestCase {
    private let shapes = [1.6, 1.5, 1.54, 1.29, 0.62, 1.4, 1.56, 1.0, 1.58, 1.54, 1.58, 1.5]

    func testEveryLineIsAsWideAsThePageAndEveryPictureItsOwnShape() {
        let wall = AOMPictureWall(shapes: shapes, groups: [0..<7, 7..<12], width: 1_000, target: 164, gap: 12)
        XCTAssertEqual(wall.groups.count, 2)
        for (group, range) in zip(wall.groups, [0..<7, 7..<12]) {
            XCTAssertEqual(group.flatMap { Array($0.range) }, Array(range), "each once and in order")
            for line in group {
                for (width, index) in zip(line.widths, line.range) { XCTAssertEqual(width / line.height, shapes[index], accuracy: 1e-9) }
                let across = line.widths.reduce(0, +) + 12 * Double(line.widths.count - 1)
                if line != group.last { XCTAssertEqual(across, 1_000, accuracy: 1e-6) } else { XCTAssertLessThanOrEqual(across, 1_000 + 1e-6) }
                XCTAssertGreaterThan(line.height, 164 * 0.6)
                XCTAssertLessThan(line.height, 164 * 1.6)
            }
        }
        XCTAssertEqual(AOMPictureWall(shapes: shapes, groups: [0..<12], width: 0, target: 164, gap: 12).groups, [[]])
    }

    /// The last line is no higher than the others would be: one picture alone
    /// doesn't fill the page.
    func testAShortLastLineKeepsItsHeight() {
        let line = AOMPictureWall(shapes: [1.5], groups: [0..<1], width: 1_000, target: 164, gap: 12).groups[0][0]
        XCTAssertEqual(line.height, 164)
        XCTAssertEqual(line.widths, [246])
    }

    func testALongPageAndAThinStripStayPictures() {
        XCTAssertEqual(AOMPictureWall.shape(width: 800, height: 9_000), AOMPictureWall.shapes.lowerBound)
        XCTAssertEqual(AOMPictureWall.shape(width: 3_000, height: 40), AOMPictureWall.shapes.upperBound)
        XCTAssertEqual(AOMPictureWall.shape(width: 0, height: 0), 1.5)
    }

    func testUpAndDownGoToWhatIsUnderTheMiddle() {
        let wall = AOMPictureWall(shapes: Array(repeating: 1.5, count: 12), groups: [0..<12], width: 1_000, target: 164, gap: 12)
        let first = wall.groups[0][0], second = wall.groups[0][1]
        XCTAssertEqual(wall.vertical(from: 0, down: true), second.range.lowerBound)
        XCTAssertEqual(wall.vertical(from: second.range.lowerBound, down: false), 0)
        XCTAssertEqual(wall.vertical(from: 0, down: false), 0, "the first line stays")
        XCTAssertEqual(wall.vertical(from: 11, down: true), 11)
        XCTAssertEqual(wall.line(of: first.range.upperBound)?.id, second.id)
        XCTAssertNil(wall.line(of: 12))
    }

    func testTheRailHasADayForEachWithSomething() {
        let day = Calendar.current.startOfDay(for: Date(timeIntervalSince1970: 1_800_000_000))
        let days = AOMDayRail.days([20, 9, 1, -5, -60].map { day.addingTimeInterval($0 * 3600) })
        XCTAssertEqual(days.map(\.count), [3, 1, 1])
        XCTAssertEqual(days.map(\.first), [0, 3, 4])
        XCTAssertEqual(AOMDayRail.index(at: 30, step: 26, count: 3), 1)
        XCTAssertEqual(AOMDayRail.index(at: 900, step: 26, count: 3), 2)
        XCTAssertNil(AOMDayRail.index(at: 3, step: 26, count: 0))
    }
}
