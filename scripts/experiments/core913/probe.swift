// Copied into the app module by the isolated CI experiment AFTER timing the unchanged release.
// The normal product and its package contain no benchmark entry point.
import AOMCore
import AppKit
import QuartzCore

@MainActor enum Core913Probe {
    static var state: AppState?
    static var expected: AOMMainTab?
    static var measurements: [String: Double] = [:]
    static var selectedAt: UInt64 = 0
    static var start: UInt64? { ProcessInfo.processInfo.environment["AOM_BUILD_PROBE_START"].flatMap(UInt64.init) }
    static func now() -> UInt64 { DispatchTime.now().uptimeNanoseconds }
    static func elapsed(_ t: UInt64) -> Double { Double(now() - t) / 1e6 }
    static func begin(_ model: AppState) {
        guard state == nil, start != nil, ProcessInfo.processInfo.environment["GITHUB_ACTIONS"] == "true",
              PresetManager.isRunningTests else { return }
        state = model
        DispatchQueue.main.async { ready(0) }
    }
    static var window: NSWindow? {
        NSApp.windows.first { $0.isVisible && $0.canBecomeMain && !($0 is NSPanel) && $0.frame.width > 600 }
    }
    static func ready(_ retry: Int) {
        guard let root = window?.contentView, let model = state, let start else {
            if retry < 300 { DispatchQueue.main.asyncAfter(deadline: .now() + 0.02) { ready(retry + 1) } }
            return
        }
        root.layoutSubtreeIfNeeded()
        window?.displayIfNeeded()
        CATransaction.flush()
        measurements["startup-ms"] = elapsed(start)
        // A new process and pristine test defaults for every sample.
        guard model.selectedMainTab != .files else { fail("Files was not a cold visit") }
        select(.files)
    }
    static func select(_ tab: AOMMainTab) {
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.15) {
            expected = tab
            selectedAt = now()
            state?.selectedMainTab = tab
        }
    }
    // The real page appeared, not merely its skeleton or the changed selection.
    static func appeared(_ tab: AOMMainTab) {
        guard expected == tab, state?.selectedMainTab == tab else { return }
        expected = nil
        DispatchQueue.main.async {
            guard let w = window, let v = w.contentView else { fail("lost main window") }
            v.layoutSubtreeIfNeeded(); w.displayIfNeeded(); CATransaction.flush()
            measurements["ui-" + tab.rawValue + "-ms"] = elapsed(selectedAt)
            if tab == .files { select(.audio) }
            else { finish() }
        }
    }
    static func fail(_ s: String) -> Never {
        FileHandle.standardError.write(Data(("probe: " + s + "\n").utf8)); exit(70)
    }
    // Release-optimised production stereo EQ and the AOMCore gain-ramp/atomic handoff.
    // Synthetic non-silent blocks only; no IO, OS audio endpoint, or permission required.
    @inline(never) static func audio() -> (Double, UInt64) {
        let frames = 256, blocks = 3_750 // 20 s at 48 kHz; one lane per channel
        let processor = AudioEQProcessor(AudioEQ(gains: [2,-1,3,-2,4,-3,1,-1,2,-2], sampleRate: 48_000))
        guard processor.sectionCount > 0 else { fail("empty EQ") }
        let left = UnsafeMutablePointer<Float>.allocate(capacity: frames)
        let right = UnsafeMutablePointer<Float>.allocate(capacity: frames)
        defer { left.deallocate(); right.deallocate() }
        let seed = (0..<frames).map { Float(($0 * 37 % 241) - 120)/512 }
        let epoch = AudioSeqCstWord(0)
        var gain = AudioGainRamp(0.73), checksum: UInt64 = 0
        let t = now()
        for block in 0..<blocks {
            epoch.store(UInt64(block))
            let b = AudioBalance.sideGains(Float(Int(epoch.load() % 13) - 6)/10)
            gain.setTarget(block.isMultiple(of: 2) ? 0.73 : 0.51)
            for i in 0..<frames {
                let g = gain.next()
                left[i] = seed[i] * g * b.left
                right[i] = seed[frames-1-i] * g * b.right
            }
            processor.process(left: left, right: right, frames: frames)
            let j = block % frames
            guard left[j].isFinite && right[j].isFinite else { fail("nonfinite audio") }
            checksum &+= UInt64(left[j].bitPattern) &+ UInt64(right[j].bitPattern)
        }
        return (elapsed(t)*1e6/Double(blocks * frames), checksum)
    }
    static func finish() {
        _ = audio() // Warm up before six measurements of identical work.
        var times: [Double] = []
        var sum: UInt64?
        for _ in 0..<6 {
            let (timing, check) = audio()
            guard (sum == nil || sum == check), check > 0 else { fail("nonreproducible audio") }
            times.append(timing); sum = check
        }
        measurements["audio-ns/frame"] = (times.sorted()[2] + times.sorted()[3]) / 2
        do {
            let doc: [String: Any] = ["timings": measurements, "checksum": String(sum!), "framesPerTrial": 960000]
            let out = try JSONSerialization.data(withJSONObject: doc, options: [.sortedKeys])
            guard let path = ProcessInfo.processInfo.environment["AOM_BUILD_PROBE_OUT"] else { fail("missing destination") }
            try out.write(to: URL(fileURLWithPath: path), options: .atomic)
            exit(0)
        } catch { fail(String(describing: error)) }
    }
}
