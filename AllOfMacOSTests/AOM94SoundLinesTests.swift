@testable import AllOfMacOS
@testable import AOMCore
import SwiftUI
import XCTest

/// 9.4 (U15, U10): the volume by ear, the sound lines and the curve's handles.
final class AOM94SoundLinesTests: XCTestCase {
    // MARK: The volume by ear

    func testThePercentIsByEarAndTheGainStays() {
        XCTAssertEqual(AOMVolumeScale.percent(1), 100)
        XCTAssertEqual(AOMVolumeScale.percent(0.5), 85, "half the gain is 6 dB less")
        XCTAssertEqual(AOMVolumeScale.gain(shown: 0.5), 0.1, accuracy: 0.0001, "half of 40 dB")
        XCTAssertEqual(AOMVolumeScale.percent(0), 0)
        XCTAssertEqual(AOMVolumeScale.gain(shown: 0), 0, "0 % is silent")
        XCTAssertEqual(AOMVolumeScale.percent(0.0001), 1, "what sounds is never 0 %")
        XCTAssertEqual(AOMVolumeScale.percent(2.5), 250, "the boost is as it was")
        for percent in 1...100 {
            XCTAssertEqual(AOMVolumeScale.percent(AOMVolumeScale.stored(AOMVolumeScale.gain(shown: Double(percent) / 100))), percent)
        }
    }

    func testDecibelsInWords() {
        XCTAssertEqual(AOMVolumeScale.decibels(1), "0 dB")
        XCTAssertEqual(AOMVolumeScale.decibels(0), "Silent")
        XCTAssertEqual(AOMVolumeScale.decibels(0.5), "−6 dB")
        XCTAssertEqual(AOMVolumeScale.decibels(1.5), "+\(3.5.formatted()) dB")
    }

    func testADragStopsAtHundredOnce() {
        XCTAssertEqual(AOMVolumeScale.dragged(from: 0.5, to: 0.9), 1, "from below it ends at 100 %")
        XCTAssertGreaterThan(AOMVolumeScale.dragged(from: 1, to: 0.9), 2, "the next one goes on")
        XCTAssertLessThan(AOMVolumeScale.dragged(from: 1, to: 0.3), 0.2)
    }

    /// An automation from before sounds as it did; a new one has the shown percent.
    func testTheVolumeStepOfAnAutomation() throws {
        var old = ActionParameters()
        old.levelPercent = 50
        XCTAssertEqual(old.appVolumeGain, 0.5)
        XCTAssertEqual(old.appVolumePercent, 85)
        old.appVolumePercent = 50
        XCTAssertEqual(old.appVolumeGain, 0.1, accuracy: 0.0001)
        let again = try JSONDecoder().decode(ActionParameters.self, from: JSONEncoder().encode(old))
        XCTAssertEqual(again.appVolumePercent, 50)
        XCTAssertEqual(ActionParameters().appVolumeGain, 1)
    }

    // MARK: The lines

    private func app(_ name: String, plays: Bool = true, output: String? = nil) -> AppAudioState {
        var app = AppAudioState(pid: pid_t(name.count + 100), name: name, bundleID: "test.\(name)", gain: 1, muted: false, tapped: false)
        app.isPlaying = plays
        app.outputDeviceUID = output
        return app
    }

    private let speakers = AudioOutputDevice(id: 1, uid: "speakers", name: "MacBook Speakers")
    private let headphones = AudioOutputDevice(id: 2, uid: "headphones", name: "Headphones")
    private let display = AudioOutputDevice(id: 3, uid: "display", name: "Studio Display")
    private var directory: AudioWorkspaceDirectory { .init(devices: [speakers, headphones, display], currentID: 1) }

    func testEachLineEndsAtItsOutput() {
        let music = app("Music"), safari = app("Safari", output: "display"), mail = app("Mail", plays: false), old = app("Podcasts", output: "gone")
        let plan = AudioSoundLinesPlan(apps: [music, safari, mail, old], directory: directory, selected: nil, opensQuiet: false, savedNames: ["gone": "Car"])
        XCTAssertEqual(plan.lines.map(\.name), ["Music", "Safari", "Podcasts"])
        XCTAssertEqual(plan.quiet.map(\.name), ["Mail"])
        XCTAssertEqual(plan.ends[music.id], "speakers")
        XCTAssertEqual(plan.ends[safari.id], "display")
        XCTAssertEqual(plan.cards.map(\.name), ["MacBook Speakers", "Studio Display", "Car", "Headphones"], "used ones first")
        XCTAssertEqual(plan.cards.map(\.isLarge), [true, true, true, false])
        XCTAssertNil(plan.cards[2].device, "a saved output that isn't there keeps its place")
        XCTAssertEqual(plan.neighbour(of: music, by: 1)?.uid, "display")
        XCTAssertEqual(plan.neighbour(of: safari, by: 1)?.uid, "headphones", "past the one that isn't connected")
        XCTAssertNil(plan.neighbour(of: music, by: -1))
    }

    func testTheChosenAppHasALineAndEightAreTheMost() {
        let quiet = app("Mail", plays: false)
        XCTAssertEqual(AudioSoundLinesPlan(apps: [app("Music"), quiet], directory: directory, selected: quiet.bundleID, opensQuiet: false).lines.count, 2)
        XCTAssertEqual(AudioSoundLinesPlan(apps: [quiet], directory: directory, selected: nil, opensQuiet: false).lines.count, 1, "nobody plays: not one folded row")
        let many = (1...12).map { app(String(repeating: "a", count: $0)) }
        let plan = AudioSoundLinesPlan(apps: many, directory: directory, selected: nil, opensQuiet: true)
        XCTAssertEqual(plan.lines.count, 8)
        XCTAssertEqual(plan.quiet.count, 4)
        XCTAssertEqual(plan.cards[0].apps.count, 8)
    }

    func testWithNoOutputEveryLineStillEndsSomewhere() {
        let music = app("Music")
        let plan = AudioSoundLinesPlan(apps: [music], directory: AudioWorkspaceDirectory(), selected: nil, opensQuiet: false)
        XCTAssertEqual(plan.ends[music.id], AudioSoundLinesPlan.systemUID)
        XCTAssertEqual(plan.cards.map(\.name), ["No output"])
    }

    func testTheLineIsStillAtBothEnds() {
        let from = CGPoint(x: 0, y: 10), to = CGPoint(x: 100, y: 80)
        for level in [0, 0.6, 1.0] {
            let path = AudioSoundLineShape.path(from: from, to: to, level: level, phase: 2)
            XCTAssertEqual(path.currentPoint?.y ?? 0, 80, accuracy: 0.01)
            XCTAssertLessThan(path.boundingRect.maxX, 100.01)
        }
        XCTAssertLessThan(AudioSoundLineShape.width(volume: 0), AudioSoundLineShape.width(volume: 1))
        XCTAssertEqual(AudioSoundLineShape.width(volume: 1), AudioSoundLineShape.width(volume: 4), "a boost isn't drawn thicker")
    }

    // MARK: The curve's handles

    private func points(_ ys: [Double], step: Double = 1) -> [AOMCurvePoint] { ys.enumerated().map { .init(x: Double($0) * step, y: $1) } }

    func testABandMovesAloneOrWithAll() {
        let rules = AOMCurveRules(x: 0...3, y: -12...12)
        let flat = points([0, 0, 0, 3])
        XCTAssertEqual(rules.moved(flat, 1, to: .init(x: 9, y: 20)).map(\.y), [0, 12, 0, 3], "held at the edge")
        XCTAssertEqual(rules.moved(flat, 1, to: .init(x: 9, y: 20)).map(\.x), [0, 1, 2, 3], "a band stays where it is across")
        XCTAssertEqual(rules.moved(flat, 0, to: .init(x: 0, y: 11), all: true).map(\.y), [9, 9, 9, 12], "the highest stops all")
        XCTAssertEqual(rules.moved(flat, 7, to: .init(x: 0, y: 1)), flat)
        XCTAssertEqual(rules.moved(flat, 0, to: .init(x: 0, y: .nan)), flat)
    }

    func testAFanPointPushesItsNeighbours() {
        let rules = AOMCurveRules(x: 25...90, y: 500...6000, xStep: 1, yStep: 50, gap: 2, rises: true, floor: 1000)
        let curve: [AOMCurvePoint] = [.init(x: 40, y: 1200), .init(x: 60, y: 2500), .init(x: 80, y: 5000)]
        let up = rules.moved(curve, 1, to: .init(x: 85, y: 5500))
        XCTAssertEqual(up.map(\.x), [40, 85, 87])
        XCTAssertEqual(up.map(\.y), [1200, 5500, 5500])
        let down = rules.moved(curve, 1, to: .init(x: 10, y: 100))
        XCTAssertEqual(down.map(\.x), [25, 27, 80])
        XCTAssertEqual(down.map(\.y), [1000, 1000, 5000], "never under the floor")
        XCTAssertEqual(rules.moved(curve, 2, to: .init(x: 200, y: 9000)).map(\.x), [40, 60, 90])
    }

    func testStepsReadAsNumbers() {
        let rules = AOMCurveRules(x: 0...9, y: -12...12)
        XCTAssertEqual(rules.rounded(.init(x: 1, y: 3.4999), fine: true).y, 3.5)
        XCTAssertEqual(rules.rounded(.init(x: 1, y: 3.4999), fine: false).y, 3)
        XCTAssertEqual(AudioEqualizerControls.gainText(-0.04), "0")
        XCTAssertEqual(AudioEqualizerControls.gainText(3), "+3")
        XCTAssertEqual(AudioEqualizerControls.gainText(-12), "−12")
    }
}
