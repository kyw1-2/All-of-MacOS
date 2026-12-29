import AOMCore
import AVFoundation
import ImageIO
import PDFKit
import UniformTypeIdentifiers
import XCTest
@testable import AllOfMacOS

/// 9.4: copies that are no larger than asked.
final class FitToSizeTests: XCTestCase {
    private var folder: URL!

    override func setUpWithError() throws {
        folder = FileManager.default.temporaryDirectory.appendingPathComponent("aom-fit-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
    }

    override func tearDown() { try? FileManager.default.removeItem(at: folder) }

    // MARK: The plan

    func testSizesAsTheyAreTyped() {
        XCTAssertEqual(FitSizePlan.bytes("10"), 10_000_000)
        XCTAssertEqual(FitSizePlan.bytes("7.5 MB"), 7_500_000)
        XCTAssertEqual(FitSizePlan.bytes("7,5"), 7_500_000)
        XCTAssertEqual(FitSizePlan.bytes("300kb"), 300_000)
        for wrong in ["", "abc", "0", "-3", "1 kb", "9999 gb", "nan", "inf"] { XCTAssertNil(FitSizePlan.bytes(wrong), wrong) }
        XCTAssertEqual(FitSizePlan.usual.map(FitSizePlan.name), ["25 MB", "10 MB", "5 MB", "2 MB", "1 MB", "500 KB"])
        for size in FitSizePlan.usual + [7_500_000, 300_000] { XCTAssertEqual(FitSizePlan.bytes(FitSizePlan.name(size)), size) }
    }

    func testAPictureIsAsLargeAsItCanBe() {
        // Bytes as an encoder's would go: with the area and the quality.
        func bytes(_ side: Int, _ quality: Double) -> Int { Int(Double(side * side) * quality * 0.4) }
        func fit(_ target: Int, _ side: Int) -> (Int, Double)? {
            if case .made(let copy) = FitSizePlan.picture(under: target, longSide: side, make: { (($0, $1), bytes($0, $1)) }) { return copy }
            return nil
        }
        let easy = fit(10_000_000, 1000)
        XCTAssertEqual(easy?.0, 1000)
        XCTAssertEqual(easy?.1 ?? 0, 0.95, accuracy: 0.001)
        let middling = fit(300_000, 1000)
        XCTAssertEqual(middling?.0, 1000, "a lower quality is enough")
        XCTAssertEqual(middling?.1 ?? 0, 0.74, accuracy: 0.03)
        let small = fit(100_000, 4000)
        XCTAssertLessThanOrEqual(bytes(small?.0 ?? 9999, small?.1 ?? 1), 100_000)
        XCTAssertGreaterThan(bytes(small?.0 ?? 0, small?.1 ?? 0), 80_000, "not smaller than it has to be")
        if case .least(let least) = FitSizePlan.picture(under: 100, longSide: 4000, make: { (0, bytes($0, $1)) }) {
            XCTAssertEqual(least, bytes(160, 0.5))
        } else { XCTFail("nothing fits in 100 bytes") }
    }

    func testAFilmsPlan() throws {
        let hd = CGSize(width: 1920, height: 1080)
        let short = try XCTUnwrap(FitSizePlan.movie(under: 25_000_000, seconds: 30, size: hd, frameRate: 60, hasSound: true))
        XCTAssertEqual([short.width, short.height], [1920, 1080])
        XCTAssertEqual(short.soundRate, 128_000)
        let long = try XCTUnwrap(FitSizePlan.movie(under: 10_000_000, seconds: 300, size: hd, frameRate: 60, hasSound: true))
        XCTAssertLessThan(long.width, 1000)
        XCTAssertEqual(long.width % 2 + long.height % 2, 0)
        XCTAssertEqual(long.frameRate, 30)
        XCTAssertLessThan(Double(long.videoRate + long.soundRate) * 300 / 8, 10_000_000)
        XCTAssertNil(FitSizePlan.movie(under: 1_000_000, seconds: 3600, size: hd, frameRate: 30, hasSound: true))
        XCTAssertGreaterThan(FitSizePlan.least(seconds: 3600, hasVideo: true, hasSound: true), 40_000_000)
        let huge = try XCTUnwrap(FitSizePlan.movie(under: 4_000_000_000, seconds: 10, size: CGSize(width: 7680, height: 4320), frameRate: 30, hasSound: false))
        XCTAssertEqual(huge.width, 3840, "what H.264 takes")
        XCTAssertEqual(huge.soundRate, 0)
        // An hour of a lecture in 20 MB; not in 5.
        XCTAssertEqual(FitSizePlan.sound(under: 20_000_000, seconds: 3600), 32_000)
        XCTAssertNil(FitSizePlan.sound(under: 5_000_000, seconds: 3600))
        XCTAssertLessThan(FitSizePlan.corrected(1_000_000, got: 2_000_000, target: 1_000_000), 500_000)
    }

    // MARK: Files

    /// Dots at random: the hardest there is to make small.
    private func noise(_ width: Int, _ height: Int, clear: Bool = false) throws -> CGImage {
        var state: UInt32 = 7
        var bytes = [UInt8](repeating: 255, count: width * height * 4)
        for at in 0..<bytes.count where at % 4 != 3 {
            state = state &* 1_664_525 &+ 1_013_904_223
            bytes[at] = UInt8(truncatingIfNeeded: state >> 24)
        }
        if clear { for at in stride(from: 3, to: bytes.count / 2, by: 4) { bytes[at] = 0; bytes[at - 1] = 0; bytes[at - 2] = 0; bytes[at - 3] = 0 } }
        let provider = try XCTUnwrap(CGDataProvider(data: Data(bytes) as CFData))
        return try XCTUnwrap(CGImage(width: width, height: height, bitsPerComponent: 8, bitsPerPixel: 32, bytesPerRow: width * 4,
                                     space: CGColorSpace(name: CGColorSpace.sRGB)!, bitmapInfo: CGBitmapInfo(rawValue: CGImageAlphaInfo.premultipliedLast.rawValue),
                                     provider: provider, decode: nil, shouldInterpolate: false, intent: .defaultIntent))
    }

    private func save(_ image: CGImage, _ name: String, _ type: UTType, _ facts: [CFString: Any] = [:]) throws -> URL {
        let url = folder.appendingPathComponent(name)
        let destination = try XCTUnwrap(CGImageDestinationCreateWithURL(url as CFURL, type.identifier as CFString, 1, nil))
        CGImageDestinationAddImage(destination, image, facts as CFDictionary)
        XCTAssertTrue(CGImageDestinationFinalize(destination))
        return url
    }

    private func size(_ url: URL) -> Int { FitToSize.bytes(url) ?? .max }

    func testAPictureUnderItsLimit() async throws {
        let photo = try save(try noise(1200, 800), "사진.jpg", .jpeg, [kCGImagePropertyOrientation: 6, kCGImageDestinationLossyCompressionQuality: 0.95])
        let before = try Data(contentsOf: photo)
        let copy = try await FitToSize.copy(of: photo, under: 200_000)
        XCTAssertEqual(copy.lastPathComponent, "사진 (under 200 KB).jpg")
        XCTAssertLessThanOrEqual(size(copy), 200_000)
        XCTAssertGreaterThan(size(copy), 120_000)
        XCTAssertEqual(try Data(contentsOf: photo), before, "the original stays as it is")
        let picture = try XCTUnwrap(CGImageSourceCreateWithURL(copy as CFURL, nil).flatMap { CGImageSourceCreateImageAtIndex($0, 0, nil) })
        XCTAssertGreaterThan(picture.height, picture.width, "a photo on its side is turned upright")
        let again = try await FitToSize.copy(of: photo, under: 200_000)
        XCTAssertEqual(again.lastPathComponent, "사진 (under 200 KB 2).jpg")
        XCTAssertEqual(try FileManager.default.contentsOfDirectory(atPath: folder.path).count, 3, "nothing else is left behind")
        let same = try await FitToSize.copy(of: photo, under: 25_000_000)
        XCTAssertEqual(same, photo)
    }

    func testASeeThroughPictureStaysSo() async throws {
        let logo = try save(try noise(600, 600, clear: true), "logo.png", .png)
        let copy = try await FitToSize.copy(of: logo, under: 100_000)
        XCTAssertEqual(copy.pathExtension, "png")
        XCTAssertLessThanOrEqual(size(copy), 100_000)
        let picture = try XCTUnwrap(CGImageSourceCreateWithURL(copy as CFURL, nil).flatMap { CGImageSourceCreateImageAtIndex($0, 0, nil) })
        XCTAssertTrue(CompressionEngine.hasTransparency(picture))
    }

    func testStopDuringPDFFittingSkipsTheRemainingPassesAndRemovesStaging() async throws {
        let url = folder.appendingPathComponent("fixture.pdf")
        var page = CGRect(x: 0, y: 0, width: 90, height: 80)
        let context = try XCTUnwrap(CGContext(url as CFURL, mediaBox: &page, nil))
        context.beginPDFPage(nil)
        context.fill(page)
        context.endPDFPage()
        context.closePDF()
        let original = try Data(contentsOf: url)
        let calls = AOMLocked(0)
        let ready = DispatchSemaphore(value: 0)
        let pending = AOMLocked<Task<URL, Error>?>(nil)
        let task = Task {
            try await FitToSize.copy(of: url, under: 1) { _ in
                let number = calls.withValue { count in count += 1; return count }
                if number == 1 {
                    XCTAssertEqual(ready.wait(timeout: .now() + 3), .success)
                    pending.value?.cancel()
                }
            }
        }
        pending.value = task
        ready.signal()
        do { _ = try await task.value; XCTFail("A stopped copy finished") }
        catch is CancellationError {}
        XCTAssertEqual(calls.value, 1)
        XCTAssertEqual(try Data(contentsOf: url), original)
        XCTAssertEqual(try FileManager.default.contentsOfDirectory(atPath: folder.path), ["fixture.pdf"])
    }

    func testFailedOrShortPDFIsNeverACompressionCandidate() throws {
        let staged = folder.appendingPathComponent("copy")
        let pdf = PDFDocument()
        pdf.insert(PDFPage(), at: 0)
        XCTAssertTrue(pdf.write(to: staged))
        XCTAssertNil(FitToSize.checkedPDFSize(staged, written: false, pages: 1))
        XCTAssertFalse(FileManager.default.fileExists(atPath: staged.path))
        XCTAssertTrue(pdf.write(to: staged))
        XCTAssertNil(FitToSize.checkedPDFSize(staged, written: true, pages: 2))
        XCTAssertFalse(FileManager.default.fileExists(atPath: staged.path))
        XCTAssertTrue(pdf.write(to: staged))
        XCTAssertEqual(FitToSize.checkedPDFSize(staged, written: true, pages: 1), size(staged))
        XCTAssertTrue(FileManager.default.fileExists(atPath: staged.path))
    }

    func testAPDFKeepsItsTextWhileItCan() async throws {
        let url = folder.appendingPathComponent("보고서.pdf")
        var page = CGRect(x: 0, y: 0, width: 595, height: 842)
        let context = try XCTUnwrap(CGContext(url as CFURL, mediaBox: &page, nil))
        for number in 1...2 {
            context.beginPDFPage(nil)
            context.draw(try noise(1240, 1240), in: CGRect(x: 0, y: 200, width: 595, height: 595))
            let line = CTLineCreateWithAttributedString(NSAttributedString(string: "Page \(number) of the report", attributes: [.font: NSFont.systemFont(ofSize: 24)]))
            context.textPosition = CGPoint(x: 40, y: 80)
            CTLineDraw(line, context)
            context.endPDFPage()
        }
        context.closePDF()
        XCTAssertGreaterThan(size(url), 3_000_000)
        for target in [1_500_000, 500_000, 150_000] {
            do {
                let copy = try await FitToSize.copy(of: url, under: target)
                XCTAssertLessThanOrEqual(size(copy), target)
                let document = try XCTUnwrap(PDFDocument(url: copy))
                XCTAssertEqual(document.pageCount, 2)
                let hasText = document.string?.contains("of the report") == true, isPictured = FitToSize.pictured.withValue { $0.contains(copy) }
                print("PROBE PDF under \(target): \(size(copy)) bytes, text \(hasText), pictured \(isPictured)")
                XCTAssertNotEqual(hasText, isPictured, "it says so when the text is gone")
                if target == 1_500_000 { XCTAssertTrue(hasText) }
            } catch let failure as FitToSize.Failure {
                guard case .least(let least, _) = failure else { throw failure }
                print("PROBE PDF under \(target): at least \(least)")
                XCTAssertGreaterThan(least, target)
                XCTAssertLessThan(target, 500_000)
            }
        }
        // Ours is Apple's own filter with other numbers: the same keys.
        let apple = try XCTUnwrap(FileManager.default.contents(atPath: "/System/Library/Filters/Reduce File Size.qfilter"))
        let read = try XCTUnwrap(PropertyListSerialization.propertyList(from: apple, format: nil) as? [String: Any])
        func names(_ value: Any) -> Set<String> {
            guard let table = value as? [AnyHashable: Any] else { return [] }
            return table.reduce(into: []) { $0.formUnion(names($1.value).union(["\($1.key)"])) }
        }
        print("PROBE FILTER \(names(read).sorted())")
        XCTAssertTrue(names(FitToSize.filterProperties(dpi: 144, quality: 0.7)).isSuperset(of: ["FilterData", "ColorSettings", "ImageSettings", "Compression Quality", "ImageCompression"]))
    }

    /// Four seconds that move, with a tone.
    private func film() async throws -> URL {
        let url = folder.appendingPathComponent("영상.mov"), writer = try AVAssetWriter(outputURL: url, fileType: .mov)
        let video = AVAssetWriterInput(mediaType: .video, outputSettings: [AVVideoCodecKey: AVVideoCodecType.h264, AVVideoWidthKey: 1280, AVVideoHeightKey: 720,
                                                                           AVVideoCompressionPropertiesKey: [AVVideoAverageBitRateKey: 12_000_000]])
        let sound = AVAssetWriterInput(mediaType: .audio, outputSettings: [AVFormatIDKey: kAudioFormatMPEG4AAC, AVSampleRateKey: 48_000, AVNumberOfChannelsKey: 2, AVEncoderBitRateKey: 128_000])
        let frames = AVAssetWriterInputPixelBufferAdaptor(assetWriterInput: video, sourcePixelBufferAttributes: [
            kCVPixelBufferPixelFormatTypeKey as String: kCVPixelFormatType_32BGRA, kCVPixelBufferWidthKey as String: 1280, kCVPixelBufferHeightKey as String: 720])
        writer.add(video)
        writer.add(sound)
        XCTAssertTrue(writer.startWriting())
        writer.startSession(atSourceTime: .zero)
        let format = try XCTUnwrap(AVAudioFormat(commonFormat: .pcmFormatInt16, sampleRate: 48_000, channels: 2, interleaved: true))
        func addTone(_ second: Int) throws {
            let tone = try XCTUnwrap(AVAudioPCMBuffer(pcmFormat: format, frameCapacity: 48_000))
            tone.frameLength = 48_000
            for at in 0..<96_000 { tone.int16ChannelData?[0][at] = Int16(8_000 * sin(Double(at / 2) * 440 * 2 * .pi / 48_000)) }
            var sample: CMSampleBuffer?
            var timing = CMSampleTimingInfo(duration: CMTime(value: 1, timescale: 48_000), presentationTimeStamp: CMTime(value: CMTimeValue(second), timescale: 1), decodeTimeStamp: .invalid)
            CMSampleBufferCreate(allocator: nil, dataBuffer: nil, dataReady: false, makeDataReadyCallback: nil, refcon: nil, formatDescription: format.formatDescription,
                                 sampleCount: 48_000, sampleTimingEntryCount: 1, sampleTimingArray: &timing, sampleSizeEntryCount: 0, sampleSizeArray: nil, sampleBufferOut: &sample)
            let ready = try XCTUnwrap(sample)
            CMSampleBufferSetDataBufferFromAudioBufferList(ready, blockBufferAllocator: nil, blockBufferMemoryAllocator: nil, flags: 0, bufferList: tone.audioBufferList)
            XCTAssertTrue(sound.append(ready))
        }
        let picture = try noise(1400, 800)
        func addFrame(_ frame: Int) throws {
            var buffer: CVPixelBuffer?
            CVPixelBufferPoolCreatePixelBuffer(nil, try XCTUnwrap(frames.pixelBufferPool), &buffer)
            let pixels = try XCTUnwrap(buffer)
            CVPixelBufferLockBaseAddress(pixels, [])
            CGContext(data: CVPixelBufferGetBaseAddress(pixels), width: 1280, height: 720, bitsPerComponent: 8, bytesPerRow: CVPixelBufferGetBytesPerRow(pixels),
                      space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGImageAlphaInfo.premultipliedFirst.rawValue | CGBitmapInfo.byteOrder32Little.rawValue)?
                .draw(picture, in: CGRect(x: -frame, y: -frame / 2, width: 1400, height: 800))
            CVPixelBufferUnlockBaseAddress(pixels, [])
            XCTAssertTrue(frames.append(pixels, withPresentationTime: CMTime(value: CMTimeValue(frame), timescale: 30)))
        }
        // Whichever of the two is ready gets its next piece: a writer holds one
        // back until it has the other's, and an encoder keeps frames to itself.
        var frame = 0, second = 0
        let end = Date().addingTimeInterval(60)
        while frame < 120 || second < 4 {
            guard writer.status == .writing, Date() < end else { throw writer.error ?? CocoaError(.fileWriteUnknown, userInfo: [NSLocalizedDescriptionKey: "at frame \(frame), second \(second)"]) }
            var added = false
            if frame < 120, video.isReadyForMoreMediaData {
                try addFrame(frame)
                (frame, added) = (frame + 1, true)
                if frame == 120 { video.markAsFinished() }
            }
            if second < 4, sound.isReadyForMoreMediaData {
                try addTone(second)
                (second, added) = (second + 1, true)
                if second == 4 { sound.markAsFinished() }
            }
            if !added { try await Task.sleep(nanoseconds: 2_000_000) }
        }
        await writer.finishWriting()
        XCTAssertEqual(writer.status, .completed)
        return url
    }

    func testAFilmAndItsSoundUnderTheirLimit() async throws {
        let film = try await film()
        XCTAssertGreaterThan(size(film), 2_000_000)
        for target in [1_000_000, 250_000] {
            let copy = try await FitToSize.copy(of: film, under: target)
            XCTAssertEqual(copy.pathExtension, "mp4")
            XCTAssertLessThanOrEqual(size(copy), target)
            let asset = AVURLAsset(url: copy)
            let seconds = try await asset.load(.duration).seconds
            XCTAssertEqual(seconds, 4, accuracy: 0.2)
            let tracks = try await asset.load(.tracks).map(\.mediaType)
            XCTAssertEqual(Set(tracks), [.video, .audio])
            print("PROBE FILM under \(target): \(size(copy))")
        }
        // 9.4: the lowest sound rate is one the encoder takes. A film may not go
        // into so little, but that is the only reason there is.
        for target in [100_000, 80_000] {
            do {
                let copy = try await FitToSize.copy(of: film, under: target)
                XCTAssertLessThanOrEqual(size(copy), target)
            } catch FitToSize.Failure.least {}
        }
        do {
            _ = try await FitToSize.copy(of: film, under: 30_000)
            XCTFail("four seconds don't go into 30 KB")
        } catch FitToSize.Failure.least(let least, _) { XCTAssertGreaterThan(least, 30_000) }

        let preset = try XCTUnwrap(MediaConverter.presets(for: .video).first { $0.id == "m4a" })
        let sound = try await MediaConverter.convert(film, preset: preset)
        let small = try await FitToSize.copy(of: sound, under: 25_000)
        XCTAssertEqual(small.pathExtension, "m4a")
        XCTAssertLessThanOrEqual(size(small), 25_000)
        let least = try await FitToSize.copy(of: sound, under: 14_000)
        XCTAssertLessThanOrEqual(size(least), 14_000)
        let seconds = try await AVURLAsset(url: small).load(.duration).seconds
        XCTAssertEqual(seconds, 4, accuracy: 0.3)
    }

    // MARK: The window

    @MainActor func testTheWindowTakesEverythingAndASizeOfItsOwn() {
        let model = MediaConvertModel(AOMFileToolsLauncher.fitWork)
        model.add(["a.jpg", "b.pdf", "c.mov", "d.m4a", "e.txt"].map { folder.appendingPathComponent($0) })
        XCTAssertEqual(model.jobs.count, 4)
        XCTAssertEqual(model.presets.map(\.title), ["25 MB", "10 MB", "5 MB", "2 MB", "1 MB", "500 KB"])
        XCTAssertTrue(model.choose("7.5"))
        XCTAssertEqual(model.presets.first?.title, "7.5 MB")
        XCTAssertEqual(model.presetID, "fit-7500000")
        XCTAssertTrue(model.choose("10 mb"))
        XCTAssertEqual(model.presetID, "fit-10000000")
        XCTAssertFalse(model.choose("large"))
        XCTAssertEqual(MediaConvertModel().work.title, "Convert Media")
        XCTAssertFalse(MediaConvertModel().choose("10"))
    }
}
