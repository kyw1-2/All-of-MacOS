import XCTest
@testable import AllOfMacOS

final class EQHeadroom910Tests: XCTestCase {
    func testEveryCurveAndRateIsPartOfTheKey() {
        let flat = AudioEQ.presetFlat
        let curve = AudioEQ.presets["Rock"]!
        let cache = AudioEQ.HeadroomCache()
        for rate: Double in [44100, 48000, 96000, 44100] {
            for index in 0..<12 {
                var values = curve
                values[index % 10] = Float(index - 6)
                let app = AudioEQ(gains: values, sampleRate: rate)
                let master = AudioEQ(gains: index % 2 == 0 ? flat : curve, sampleRate: rate,
                                     deviceGains: index % 3 == 0 ? values : flat)
                let expected = AudioEQ.computeHeadroom(app: app, master: master)
                XCTAssertEqual(cache.gain(app: app, master: master).bitPattern, expected.bitPattern)
                XCTAssertEqual(cache.gain(app: app, master: master).bitPattern, expected.bitPattern)
                XCTAssertEqual(AudioEQ.headroomGain(app: app, master: master).bitPattern, expected.bitPattern)
            }
        }
    }

    func testSharedMasterAcrossSessions() {
        let app = AudioEQ()
        let master = AudioEQ(gains: AudioEQ.presets["Rock"]!, deviceGains: AudioEQ.presets["Vocal"]!)
        Speed99.compare("eq-shared-8-cold", before: {
            (0..<8).map { _ in AudioEQ.computeHeadroom(app: app, master: master) }
        }, after: {
            let cache = AudioEQ.HeadroomCache()
            return (0..<8).map { _ in cache.gain(app: app, master: master) }
        })
        Speed99.compare("eq-repeated-8-warm", before: {
            (0..<8).map { _ in AudioEQ.computeHeadroom(app: app, master: master) }
        }, after: {
            (0..<8).map { _ in AudioEQ.headroomGain(app: app, master: master) }
        })
    }
}
