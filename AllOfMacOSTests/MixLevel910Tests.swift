import AOMCore
import XCTest
@testable import AllOfMacOS

/// Compare every sample and ending ramp position, including the mono path.
final class MixLevel910Tests: XCTestCase {
    private func old(_ box: MixerBox, _ count: Int, _ balanced: Bool) {
        for index in 0..<count {
            let gain = box.gainRamp.next()
            let l = box.leftBalanceRamp.next(), r = box.rightBalanceRamp.next()
            box.left[index] *= balanced ? gain * l : gain
            box.right[index] *= balanced ? gain * r : gain
        }
    }

    func testSteadyAndChangingLevelsAreBitIdentical() {
        let a = MixerBox(gain: 1, muted: false), b = MixerBox(gain: 1, muted: false)
        for block in 0..<50 {
            let count = [1, 127, 128, 240, 512][block % 5]
            let stereo = block % 3 != 0
            for box in [a, b] {
                if block % 6 == 0 { box.gain = block % 12 == 0 ? 0.7 : 1 }
                if block % 8 == 0 { box.balance = block % 16 == 0 ? -0.4 : 0.6 }
                box.muted = (13...18).contains(block)
                box.beginRender()
                for i in 0..<count {
                    box.left[i] = Float(i - 200) / 900
                    box.right[i] = -Float(i) / 700
                }
            }
            old(a, count, stereo)
            Mixer.applyLevels(b, frames: count, balanced: stereo)
            for i in 0..<count {
                XCTAssertEqual(a.left[i].bitPattern, b.left[i].bitPattern)
                XCTAssertEqual(a.right[i].bitPattern, b.right[i].bitPattern)
            }
            XCTAssertEqual(a.gainRamp.current, b.gainRamp.current)
            XCTAssertEqual(a.leftBalanceRamp.current, b.leftBalanceRamp.current)
            XCTAssertEqual(a.rightBalanceRamp.current, b.rightBalanceRamp.current)
        }
    }

    func testOneSecondOfStereoGain() {
        let samples = (0..<128).map { Float($0 - 64) / 128 }
        for gain: Float in [1, 0.7] {
            let box = MixerBox(gain: gain, muted: false)
            box.balance = gain == 1 ? 0 : 0.25
            box.beginRender()
            func run(_ optimized: Bool) -> Float {
                var sum: Float = 0
                samples.withUnsafeBufferPointer { input in
                    for block in 0..<375 {
                        box.left.update(from: input.baseAddress!, count: 128)
                        box.right.update(from: input.baseAddress!, count: 128)
                        if optimized { Mixer.applyLevels(box, frames: 128, balanced: true) }
                        else { old(box, 128, true) }
                        sum += box.left[block % 128] + box.right[block % 128]
                    }
                }
                return sum
            }
            Speed99.compare("stereo-48000-gain-\(gain)", before: { run(false) }, after: { run(true) })
        }
    }
}
