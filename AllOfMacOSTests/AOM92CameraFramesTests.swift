import AVFoundation
import CoreImage
import XCTest
@testable import AOMCore

/// 9.2 (re-review 01-7): the camera's movie is read in order.
final class AOM92CameraFramesTests: XCTestCase {
    /// A movie whose pictures, one each tenth of a second from 0.5 s on, get
    /// brighter with their number.
    private func recording(pictures: Int) async throws -> URL {
        let source = FileManager.default.temporaryDirectory.appendingPathComponent("aom-camera-\(UUID().uuidString).mov")
        let url = AOMStudioCameraFrames.url(for: source)
        addTeardownBlock { try? FileManager.default.removeItem(at: url) }
        let writer = try AVAssetWriter(outputURL: url, fileType: .mp4)
        let input = AVAssetWriterInput(mediaType: .video, outputSettings: [AVVideoCodecKey: AVVideoCodecType.h264, AVVideoWidthKey: 64, AVVideoHeightKey: 64])
        let adaptor = AVAssetWriterInputPixelBufferAdaptor(assetWriterInput: input, sourcePixelBufferAttributes: [
            kCVPixelBufferPixelFormatTypeKey as String: kCVPixelFormatType_32BGRA, kCVPixelBufferWidthKey as String: 64, kCVPixelBufferHeightKey as String: 64])
        writer.add(input)
        XCTAssertTrue(writer.startWriting())
        writer.startSession(atSourceTime: .zero)
        for index in 0..<pictures {
            var buffer: CVPixelBuffer?
            CVPixelBufferPoolCreatePixelBuffer(nil, try XCTUnwrap(adaptor.pixelBufferPool), &buffer)
            let pixels = try XCTUnwrap(buffer)
            CVPixelBufferLockBaseAddress(pixels, [])
            memset(CVPixelBufferGetBaseAddress(pixels), Int32(40 + index * 10), CVPixelBufferGetDataSize(pixels))
            CVPixelBufferUnlockBaseAddress(pixels, [])
            while !input.isReadyForMoreMediaData { try await Task.sleep(nanoseconds: 5_000_000) }
            XCTAssertTrue(adaptor.append(pixels, withPresentationTime: CMTime(value: Int64(5 + index), timescale: 10)))
        }
        input.markAsFinished()
        await writer.finishWriting()
        XCTAssertEqual(writer.status, .completed)
        return source
    }

    private func brightness(_ image: CIImage?) throws -> Int {
        var pixel = [UInt8](repeating: 0, count: 4)
        CIContext().render(try XCTUnwrap(image), toBitmap: &pixel, rowBytes: 4, bounds: CGRect(x: 32, y: 32, width: 1, height: 1),
                           format: .RGBA8, colorSpace: CGColorSpaceCreateDeviceRGB())
        return Int(pixel[0])
    }

    func testThePictureOfATimeIsTheLastOneUntilThen() async throws {
        let source = try await recording(pictures: 20)
        let camera = try XCTUnwrap(AOMStudioCameraFrames(source: source))
        XCTAssertNil(camera.frame(at: 0), "the camera came later")
        XCTAssertNil(camera.frame(at: 0.2))
        let first = try brightness(camera.frame(at: 0.5))
        XCTAssertEqual(try brightness(camera.frame(at: 0.55)), first)
        let fifth = try brightness(camera.frame(at: 1.0))
        XCTAssertGreaterThan(fifth, first + 25)
        let last = try brightness(camera.frame(at: 2.4))
        XCTAssertGreaterThan(last, fifth + 60)
        XCTAssertNotNil(camera.frame(at: 2.6), "the end of the last picture")
        XCTAssertNil(camera.frame(at: 9), "the camera went first")
        // Back again, as when the playhead is moved.
        XCTAssertEqual(try brightness(camera.frame(at: 1.0)), fifth, accuracy: 3)
        XCTAssertEqual(try brightness(camera.frame(at: 0.5)), first, accuracy: 3)
        XCTAssertNil(camera.frame(at: 0.1))
    }

    func testARecordingWithoutACameraHasNoPictures() {
        XCTAssertNil(AOMStudioCameraFrames(source: URL(fileURLWithPath: "/nowhere/recording.mov")))
    }
}
