import AppKit
import AVFoundation
import XCTest
@testable import AllOfMacOS
@testable import AOMCore

/// 9.3.1: what the full read of the app's core (its second part) put right.
final class AOM931Read06Tests: XCTestCase {
    // MARK: Pauses in a recording

    /// One second in AAC: a tone, or nothing with `loudness` 0.
    private func sound(loudness: Float, in folder: URL) throws -> URL {
        let url = folder.appendingPathComponent("\(loudness).m4a")
        let file = try AVAudioFile(forWriting: url, settings: [AVFormatIDKey: kAudioFormatMPEG4AAC, AVSampleRateKey: 48_000, AVNumberOfChannelsKey: 1])
        let buffer = try XCTUnwrap(AVAudioPCMBuffer(pcmFormat: file.processingFormat, frameCapacity: 48_000))
        buffer.frameLength = 48_000
        let samples = try XCTUnwrap(buffer.floatChannelData)[0]
        for frame in 0..<48_000 { samples[frame] = Float(sin(2 * .pi * 440 * Double(frame) / 48_000)) * loudness }
        try file.write(from: buffer)
        return url
    }

    func testTheSecondTrackOfARecordingIsHeardToo() async throws {
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent("AOM931Read06-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: folder) }
        let composition = AVMutableComposition(), second = CMTimeRange(start: .zero, duration: CMTime(value: 1, timescale: 1))
        // The computer's sound, silent, then the microphone's.
        for loudness: Float in [0, 0.3] {
            let asset = AVURLAsset(url: try sound(loudness: loudness, in: folder))
            let original = try await asset.loadTracks(withMediaType: .audio).first
            let track = try XCTUnwrap(composition.addMutableTrack(withMediaType: .audio, preferredTrackID: kCMPersistentTrackID_Invalid))
            try track.insertTimeRange(second, of: try XCTUnwrap(original), at: .zero)
            withExtendedLifetime(asset) {}
        }
        let levels = try await AOMSilenceCutter.levels(of: composition)
        XCTAssertEqual(Double(levels.count), 100, accuracy: 5)
        XCTAssertGreaterThan(levels[levels.count / 2], -30, "somebody speaks")
    }

    func testTimeWithoutSoundIsSilence() {
        XCTAssertEqual(AOMSilenceCutter.missingFrames(before: 0.5, read: 0), 50, "the sound starts after the picture")
        XCTAssertEqual(AOMSilenceCutter.missingFrames(before: 1.02, read: 1), 0, "rounding is no gap")
        XCTAssertEqual(AOMSilenceCutter.missingFrames(before: 0.9, read: 1), 0)
        XCTAssertEqual(AOMSilenceCutter.missingFrames(before: .nan, read: 0), 0)
    }

    // MARK: Linked Items

    @MainActor
    func testLinkedItemsCannotReplaceAnUnreadableLibraryAfterPermissionsReturn() throws {
        let fm = FileManager.default
        let folder = fm.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? fm.removeItem(at: folder) }
        let file = folder.appendingPathComponent("links.json")
        try fm.createDirectory(at: file, withIntermediateDirectories: true)
        let store = ItemLinks(fileURL: file)
        var failures = 0
        store.reportFailure = { _ in failures += 1 }
        try fm.removeItem(at: file)
        let original = Data(#"{"items":[],"links":[]}"#.utf8)
        try original.write(to: file)
        store.unlink(UUID(), UUID())
        XCTAssertEqual(failures, 1)
        XCTAssertEqual(try Data(contentsOf: file), original)
        let broken = Data("{".utf8)
        try broken.write(to: file)
        let clean = ItemLinks(fileURL: file)
        clean.unlink(UUID(), UUID())
        let kept = try fm.contentsOfDirectory(at: folder, includingPropertiesForKeys: nil)
        XCTAssertEqual(try Data(contentsOf: XCTUnwrap(kept.first { $0.lastPathComponent.contains("unreadable") })), broken)
    }

    @MainActor
    func testUnlinkingTwoItemsKeepsBothInTheListOfAThird() throws {
        let file = FileManager.default.temporaryDirectory.appendingPathComponent("AOM931Read06-\(UUID().uuidString)/links.json")
        defer { try? FileManager.default.removeItem(at: file.deletingLastPathComponent()) }
        let items = ["https://example.com/a", "https://example.com/b", "https://example.com/c"].map {
            ItemLinks.Item(id: UUID(), title: $0, url: $0, bookmark: nil, added: Date(timeIntervalSince1970: 0))
        }
        var library = ItemLinks.Library()
        library = ItemLinks.linking(library, items[0], items[1], now: Date(timeIntervalSince1970: 1))
        library = ItemLinks.linking(library, items[0], items[2], now: Date(timeIntervalSince1970: 2))
        library = ItemLinks.linking(library, items[1], items[2], now: Date(timeIntervalSince1970: 3))
        XCTAssertEqual(Set(library.links.map(\.id)).count, 3, "a row for each link")
        let encoder = JSONEncoder()
        encoder.dateEncodingStrategy = .iso8601
        try AOMAtomicFileStore.write(encoder.encode(library), to: file)

        let links = ItemLinks(fileURL: file)
        links.follow(try XCTUnwrap(URL(string: items[0].url)), title: "a")
        XCTAssertEqual(links.related.map(\.id), [items[2].id, items[1].id])
        links.unlink(items[1].id, items[2].id)
        XCTAssertEqual(links.related.map(\.id), [items[2].id, items[1].id], "both are still linked to it")
        links.unlink(items[0].id, items[1].id)
        XCTAssertEqual(links.related.map(\.id), [items[2].id])
        XCTAssertEqual(ItemLinks(fileURL: file).library.links.count, 1, "and kept")
    }

    // MARK: A Bluetooth device that connects

    func testTheBatteryShownIsTheOneOfTheDeviceThatConnected() {
        func device(_ name: String, _ address: String, connected: Bool = true, levels: [Int] = []) -> BluetoothBatteries.Device {
            .init(name: name, address: address, kind: "", connected: connected, levels: levels.map { .init(part: "", percent: $0) })
        }
        let mouse = device("Mouse", "AA:BB:CC:00:11:22", levels: [60]), speaker = device("거실 스피커", "10:20:30:40:50:6F")
        let away = device("Keyboard", "0A:0B:0C:0D:0E:0F", connected: false, levels: [90])
        let all = [mouse, speaker, away]
        XCTAssertEqual(BluetoothBatteries.connected(name: "", address: "10-20-30-40-50-6f", in: all), speaker, "by its address, however it is written")
        XCTAssertEqual(BluetoothBatteries.connected(name: "Mouse", address: "", in: all), mouse, "by its name without one")
        XCTAssertNil(BluetoothBatteries.connected(name: "Mouse", address: "ff-ff-ff-ff-ff-ff", in: all))
        XCTAssertNil(BluetoothBatteries.connected(name: "Mouse", address: "", in: all + [device("Mouse", "11:22:33:44:55:66")]))
        XCTAssertNil(BluetoothBatteries.connected(name: "Headset", address: "ff-ff-ff-ff-ff-ff", in: all), "never another device's battery")
        XCTAssertNil(BluetoothBatteries.connected(name: "Keyboard", address: "0a-0b-0c-0d-0e-0f", in: all))
        XCTAssertNil(BluetoothBatteries.connected(name: "", address: "", in: all))
    }
}
