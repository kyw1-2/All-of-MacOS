import CoreGraphics
import CoreImage
import Foundation
import Vision

/// Paste 7's "Remove Background": lifts the foreground subjects out of an
/// image with Vision's on-device subject mask and returns a new image with a
/// transparent background. The source image is never modified; callers add
/// the result as a new clipboard item or capture.
public enum BackgroundRemoval {
    public enum Failure: LocalizedError {
        case noSubject
        public var errorDescription: String? { "No subject was found in the image." }
    }

    private static let queue = DispatchQueue(label: "com.kyw.allofmacos.background-removal", qos: .userInitiated)

    /// Runs off the main thread.
    public static func removingBackground(_ image: CGImage) async throws -> CGImage {
        try await withCheckedThrowingContinuation { continuation in
            queue.async { continuation.resume(with: Result { try removingBackgroundSync(image) }) }
        }
    }

    private static let context = CIContext(options: [.useSoftwareRenderer: false, .cacheIntermediates: false])

    public static func removingBackgroundSync(_ image: CGImage) throws -> CGImage {
        let request = VNGenerateForegroundInstanceMaskRequest()
        let handler = VNImageRequestHandler(cgImage: image, options: [:])
        try handler.perform([request])
        guard let observation = request.results?.first, !observation.allInstances.isEmpty else { throw Failure.noSubject }
        let buffer = try observation.generateMaskedImage(ofInstances: observation.allInstances, from: handler,
                                                         croppedToInstancesExtent: false)
        let ciImage = CIImage(cvPixelBuffer: buffer)
        // 7.27: one shared context (thread-safe); a new one per image built
        // its Metal pipeline again each time. 9.3.1: the picture's textures
        // don't stay with it until the next one.
        defer { Self.context.clearCaches() }
        guard let output = Self.context.createCGImage(ciImage, from: ciImage.extent,
                                                 format: .RGBA8, colorSpace: CGColorSpace(name: CGColorSpace.sRGB)) else {
            throw Failure.noSubject
        }
        return output
    }
}
