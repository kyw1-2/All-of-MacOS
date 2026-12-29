import AppKit
import AVFoundation
import ImageIO
import XCTest
@testable import AOMCore
@testable import AllOfMacOS

/// 9.3.1, reader 21: recordings and their export, the selection overlay, the
/// ruler, scrolling capture and Capture Text.
@MainActor
final class AOM931Read21Tests: XCTestCase {
    private func folder() throws -> URL {
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent("aom-read21-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        addTeardownBlock { try? FileManager.default.removeItem(at: folder) }
        return folder
    }

    private func picture(gray: CGFloat, width: Int = 64, height: Int = 40) throws -> CGImage {
        let context = try XCTUnwrap(CGContext(data: nil, width: width, height: height, bitsPerComponent: 8, bytesPerRow: 0,
                                              space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue))
        // In the picture's own colours: `CGColor(red:green:blue:alpha:)` is in
        // another space, and 0.5 of it is 0.57 here.
        context.setFillColor(try XCTUnwrap(CGColor(colorSpace: CGColorSpaceCreateDeviceRGB(), components: [gray, gray, gray, 1])))
        context.fill(CGRect(x: 0, y: 0, width: width, height: height))
        return try XCTUnwrap(context.makeImage())
    }

    // MARK: GIF

    private func delay(_ source: CGImageSource, _ index: Int) throws -> Double {
        let properties = try XCTUnwrap(CGImageSourceCopyPropertiesAtIndex(source, index, nil) as? [CFString: Any])
        let gif = try XCTUnwrap(properties[kCGImagePropertyGIFDictionary] as? [CFString: Any])
        return try XCTUnwrap(gif[kCGImagePropertyGIFUnclampedDelayTime] as? Double)
    }

    private func brightness(_ source: CGImageSource, _ index: Int) throws -> CGFloat {
        let image = try XCTUnwrap(CGImageSourceCreateImageAtIndex(source, index, nil))
        // The value in the file, not turned into another space on the way.
        return try XCTUnwrap(NSBitmapImageRep(cgImage: image).colorAt(x: image.width / 2, y: image.height / 2)).redComponent
    }

    func testAGIFKeepsItsPicturesAndTheirSpeed() throws {
        let url = try folder().appendingPathComponent("three.gif")
        let writer = try AOMGIFWriter(url: url, loops: true)
        let grays: [CGFloat] = [0, 0.5, 1]
        for (index, gray) in grays.enumerated() {
            try writer.add(try picture(gray: gray), hundredths: AOMGIFWriter.hundredths(of: index, fps: 30))
        }
        try writer.finish()
        let source = try XCTUnwrap(CGImageSourceCreateWithURL(url as CFURL, nil))
        XCTAssertEqual(CGImageSourceGetStatus(source), .statusComplete)
        XCTAssertEqual(CGImageSourceGetCount(source), 3)
        XCTAssertEqual(try (0..<3).map { try delay(source, $0) }.reduce(0, +), 0.1, accuracy: 0.001)
        for (index, gray) in grays.enumerated() { XCTAssertEqual(try brightness(source, index), gray, accuracy: 0.01) }
        let first = try XCTUnwrap(CGImageSourceCreateImageAtIndex(source, 0, nil))
        XCTAssertEqual([first.width, first.height], [64, 40])
    }

    func testThirtyPicturesASecondLastASecond() {
        for fps in [1, 7, 8, 15, 24, 30] {
            XCTAssertEqual((0..<fps).map { AOMGIFWriter.hundredths(of: $0, fps: fps) }.reduce(0, +), 100, "\(fps) a second")
        }
        XCTAssertEqual((0..<3).map { AOMGIFWriter.hundredths(of: $0, fps: 30) }, [3, 4, 3])
    }

    func testWhatIsNoGIFIsNotTakenForOne() {
        XCTAssertNil(AOMGIFWriter.frame(of: Data(), hundredths: 3))
        XCTAssertNil(AOMGIFWriter.frame(of: Data("GIF89a".utf8) + Data(repeating: 0xFF, count: 40), hundredths: 3))
    }

    /// Ten pictures, a tenth of a second each, from black to nearly white.
    private func movie(in folder: URL) async throws -> URL {
        let url = folder.appendingPathComponent("movie.mp4")
        let writer = try AVAssetWriter(outputURL: url, fileType: .mp4)
        let input = AVAssetWriterInput(mediaType: .video, outputSettings: [
            AVVideoCodecKey: AVVideoCodecType.h264, AVVideoWidthKey: 128, AVVideoHeightKey: 72])
        let adaptor = AVAssetWriterInputPixelBufferAdaptor(assetWriterInput: input, sourcePixelBufferAttributes: [
            kCVPixelBufferPixelFormatTypeKey as String: kCVPixelFormatType_32BGRA,
            kCVPixelBufferWidthKey as String: 128, kCVPixelBufferHeightKey as String: 72])
        writer.add(input)
        XCTAssertTrue(writer.startWriting(), "\(String(describing: writer.error))")
        writer.startSession(atSourceTime: .zero)
        let pool = try XCTUnwrap(adaptor.pixelBufferPool)
        for frame in 0..<10 {
            while !input.isReadyForMoreMediaData { try await Task.sleep(for: .milliseconds(5)) }
            var buffer: CVPixelBuffer?
            CVPixelBufferPoolCreatePixelBuffer(nil, pool, &buffer)
            let pixels = try XCTUnwrap(buffer)
            CVPixelBufferLockBaseAddress(pixels, [])
            memset(CVPixelBufferGetBaseAddress(pixels), Int32(frame * 25), CVPixelBufferGetDataSize(pixels))
            CVPixelBufferUnlockBaseAddress(pixels, [])
            XCTAssertTrue(adaptor.append(pixels, withPresentationTime: CMTime(value: CMTimeValue(frame), timescale: 10)))
        }
        input.markAsFinished()
        writer.endSession(atSourceTime: CMTime(value: 10, timescale: 10))
        await writer.finishWriting()
        XCTAssertEqual(writer.status, .completed, "\(String(describing: writer.error))")
        return url
    }

    func testCancelledRenderAndRecoveryLeaveOnlyTheSource() async throws {
        let directory = try folder()
        let source = try await movie(in: directory)
        let before = try Data(contentsOf: source)
        for recovery in [false, true] {
            let task = Task {
                withUnsafeCurrentTask { $0?.cancel() }
                if recovery { return try await RecordingExportService.recoverInterrupted(source: source) }
                return try await RecordingExportService.render(source: source, start: 0, end: 1,
                                                               muteAudio: true, quality: .compact)
            }
            do { _ = try await task.value; XCTFail("A cancelled export finished") }
            catch { XCTAssertTrue(error is CancellationError) }
            XCTAssertEqual(try Data(contentsOf: source), before)
            XCTAssertEqual(try FileManager.default.contentsOfDirectory(atPath: directory.path), [source.lastPathComponent])
        }
    }

    func testConvertedGIFKeepsTimingAndStopsWithoutPublishing() async throws {
        let directory = try folder()
        let source = try await movie(in: directory)
        let preset = try XCTUnwrap(MediaConverter.videoPresets.first { $0.id == "gif" })
        let gif = try await MediaConverter.convert(source, preset: preset)
        let frames = try XCTUnwrap(CGImageSourceCreateWithURL(gif as CFURL, nil))
        XCTAssertEqual(CGImageSourceGetCount(frames), 10)
        for i in 0..<10 { XCTAssertEqual(try delay(frames, i), 0.1, accuracy: 0.001) }
        XCTAssertLessThan(try brightness(frames, 0), 0.15)
        XCTAssertGreaterThan(try brightness(frames, 9), 0.7)
        let properties = try XCTUnwrap(CGImageSourceCopyProperties(frames, nil) as? [CFString: Any])
        let animation = try XCTUnwrap(properties[kCGImagePropertyGIFDictionary] as? [CFString: Any])
        XCTAssertEqual(animation[kCGImagePropertyGIFLoopCount] as? Int, 0)
        let task = Task {
            try await MediaConverter.convert(source, preset: preset) { part in
                if part >= 0.5 { withUnsafeCurrentTask { $0?.cancel() } }
            }
        }
        do { _ = try await task.value; XCTFail("Cancelled GIF was published") }
        catch { XCTAssertEqual(error as? MediaConverter.Failure, .cancelled) }
        XCTAssertEqual(try FileManager.default.contentsOfDirectory(atPath: directory.path).sorted(),
                       [source.lastPathComponent, gif.lastPathComponent].sorted())
    }

    func testARecordingAsAGIF() async throws {
        let movie = try await movie(in: try folder())
        // The last part is in it twice, and the first comes after it.
        let clips = [AOMStudioClip(start: 0.8, end: 1), AOMStudioClip(start: 0.8, end: 1), AOMStudioClip(start: 0, end: 0.4)]
        let gif = try await RecordingExportService.gif(source: movie, start: 0, end: 1, fps: 10, clips: clips, loops: false)
        let source = try XCTUnwrap(CGImageSourceCreateWithURL(gif as CFURL, nil))
        XCTAssertEqual(CGImageSourceGetCount(source), 8)
        XCTAssertEqual(try (0..<8).map { try delay(source, $0) }.reduce(0, +), 0.8, accuracy: 0.001)
        XCTAssertGreaterThan(try brightness(source, 0), 0.6)
        XCTAssertEqual(try brightness(source, 0), try brightness(source, 2), accuracy: 0.05)
        XCTAssertLessThan(try brightness(source, 4), 0.2)
        XCTAssertGreaterThan(try brightness(source, 7), try brightness(source, 5))
    }

    // MARK: Scrolling capture

    func testAHandOnThePointerIsLetBeUntilItRests() {
        var pointer = ScrollingCapturePointer()
        let button = CGPoint(x: 900, y: 80)
        XCTAssertFalse(pointer.isTaken(button, at: 0), "Auto Scroll was just turned on, with the pointer on its switch")
        pointer.aimed(at: CGPoint(x: 400, y: 300))
        XCTAssertFalse(pointer.isTaken(CGPoint(x: 401, y: 299), at: 0.5), "where Auto Scroll put it")
        XCTAssertTrue(pointer.isTaken(CGPoint(x: 600, y: 200), at: 1))
        XCTAssertTrue(pointer.isTaken(button, at: 2), "still on its way")
        XCTAssertTrue(pointer.isTaken(button, at: 3))
        XCTAssertFalse(pointer.isTaken(button, at: 3.6), "it rests")
        pointer.aimed(at: CGPoint(x: 400, y: 300))
        XCTAssertFalse(pointer.isTaken(CGPoint(x: 400, y: 300), at: 4))
    }

    // MARK: Capture Text

    func testALineThatCantBeCloserIsNotCompared() {
        let line = "안녕하세요 AOM", other = "안녕하세요 A0M", short = "안녕"
        let whole = TextPostProcessor.similarity(line, other)
        XCTAssertEqual(TextPostProcessor.similarity(line, other, above: 0.5), whole)
        XCTAssertEqual(TextPostProcessor.similarity(line, short, above: whole), 0, "at best 4 of its 10 characters")
        XCTAssertGreaterThan(TextPostProcessor.similarity(line, short, above: 0), 0)
        XCTAssertEqual(TextPostProcessor.similarity("", "", above: 1), 1)
    }

    func testOneCharacterIsOne() {
        XCTAssertEqual(TextCaptureHUDModel.characters(1), "1 character")
        XCTAssertEqual(TextCaptureHUDModel.characters(0), "0 characters")
        XCTAssertEqual(TextCaptureHUDModel.characters(24), "24 characters")
    }

    // MARK: Selection

    func testACustomRatioKeepsItsFraction() throws {
        let film = try XCTUnwrap(SelectionAspectRatio(storageValue: "custom:2.35:1"))
        XCTAssertEqual([SelectionAspectRatio.format(film.width), SelectionAspectRatio.format(film.height)], ["2.35", "1"])
    }

    func testASelectionOverTwoDisplaysMovesAsOne() throws {
        let both = CGRect(x: 0, y: 0, width: 3_000, height: 1_000), selection = CGRect(x: 1_300, y: 200, width: 400, height: 300)
        let moved = try XCTUnwrap(AllInOneSelection.nudged(selection, keyCode: 124, large: true, within: both))
        XCTAssertEqual(moved, selection.offsetBy(dx: 10, dy: 0))
        // With no screen there, nothing is under it.
        XCTAssertNil(NSScreen.span(under: CGRect(x: 900_000, y: 900_000, width: 10, height: 10)))
    }
}
