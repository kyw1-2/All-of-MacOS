import XCTest
@testable import AllOfMacOS

final class AudioEQImportTests: XCTestCase {
    func testImportDoesNotReplaceAnotherOutputsCurveOrShadowBuiltIns() throws {
        let suite = "aom.eq.\(UUID().uuidString)"
        let defaults = try XCTUnwrap(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent(suite)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: false)
        defer { try? FileManager.default.removeItem(at: folder) }
        let file = folder.appendingPathComponent("Rock ParametricEQ.txt")
        try "Filter 1: ON PK Fc 1000 Hz Gain 5 dB Q 1.1".write(to: file, atomically: true, encoding: .utf8)
        AudioDeviceEQ.assign("Rock", uid: "speakers", defaults: defaults)
        AudioDeviceEQ.savePreset(name: "Rock (2)", gains: [-5], defaults: defaults)
        AudioDeviceEQ.assign("Rock (2)", uid: "headphones", defaults: defaults)

        for _ in 0..<2 {
            let imported = try AutoEQImport.importFile(at: file, defaults: defaults)
            XCTAssertEqual(imported.name, "Rock (3)")
            XCTAssertEqual(AudioDeviceEQ.userPresets(defaults: defaults)[imported.name], imported.fit.gains)
        }
        XCTAssertEqual(AudioDeviceEQ.deviceGains(uid: "speakers", defaults: defaults), AudioEQ.presets["Rock"]!)
        XCTAssertEqual(AudioDeviceEQ.deviceGains(uid: "headphones", defaults: defaults), AudioEQ.clamped([-5]))
        defaults.set(["legacy": "unknown"], forKey: AudioDeviceEQ.presetsKey)
        XCTAssertThrowsError(try AutoEQImport.importFile(at: file, defaults: defaults))
        XCTAssertEqual(defaults.dictionary(forKey: AudioDeviceEQ.presetsKey)?["legacy"] as? String, "unknown")
    }
}
