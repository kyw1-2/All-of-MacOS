import AOMCore
import Foundation
import AppKit
import CoreGraphics

/// 9.3.1: Auto Scroll puts the pointer over the area for each step, twice a
/// second, so a hand on its way to Pause or Finish had it taken away again and
/// again. A pointer that has left its place is let be until it rests.
struct ScrollingCapturePointer {
    static let rest: TimeInterval = 1.5
    private var aim: CGPoint?
    private var moved: (at: CGPoint, since: TimeInterval)?

    /// Auto Scroll left the pointer here.
    mutating func aimed(at point: CGPoint) { aim = point; moved = nil }

    /// Whether the person has it now.
    mutating func isTaken(_ pointer: CGPoint, at now: TimeInterval) -> Bool {
        func near(_ point: CGPoint) -> Bool { hypot(pointer.x - point.x, pointer.y - point.y) <= 4 }
        guard let aim, !near(aim) else { moved = nil; return false }
        if let moved, near(moved.at) { return now - moved.since < Self.rest }
        moved = (pointer, now)
        return true
    }
}

/// Interactive scrolling capture and conservative image overlap matching.
/// The session can observe manual scrolling or generate small automatic steps.
/// Unmatched movement is never appended; the session leaves finishing to the user.
@MainActor
final class ScrollingCaptureService {
    static let shared = ScrollingCaptureService()
    private init() {}

    enum Direction: Hashable { case vertical, horizontal }

    /// The manual session keeps the target app interactive; automatic scrolling
    /// is an explicit choice in the same preview and controls surface.
    func capture(area: CGRect, maxFrames: Int = 300, direction: Direction = .vertical) async throws -> CaptureResult {
        guard area.height >= 40, area.width >= 40 else { throw CaptureError.areaTooSmall }
        let session = ScrollingCaptureSession(area: area, direction: direction,
                                             maxFrames: maxFrames)
        return try await session.run()
    }

    /// Sends one scroll-wheel gesture to the pointer's current location.
    ///
    /// A synthetic wheel event is used rather than an AppleScript keystroke
    /// because it works on any app without accessibility scripting permission and
    /// respects the app's own scroll physics.
    func scrollOnce(at area: CGRect, direction: Direction) async throws -> Bool {
        guard let source = CGEventSource(stateID: .hidSystemState) else { return false }
        // Aim at the centre of the captured region so the scroll lands on the
        // intended window even if the pointer has drifted.
        let centre = CGPoint(x: area.midX, y: area.midY)

        guard let move = CGEvent(mouseEventSource: source, mouseType: .mouseMoved,
                                 mouseCursorPosition: centre, mouseButton: .left) else { return false }
        SyntheticInput.post(move, tap: .cghidEventTap)

        // A short, smooth scroll: a large jump would move past the overlap the
        // stitcher needs to find.
        let edge = direction == .vertical ? area.height : area.width
        let step = Int32(max(8, min(120, edge / 5)))
        guard let scroll = CGEvent(scrollWheelEvent2Source: source, units: .pixel,
                                   wheelCount: 2,
                                   wheel1: direction == .vertical ? -step : 0,
                                   wheel2: direction == .horizontal ? -step : 0,
                                   wheel3: 0) else { return false }
        scroll.location = centre
        SyntheticInput.post(scroll, tap: .cghidEventTap)
        return true
    }

    // MARK: - Stitching

    /// Finds how far `next` has scrolled relative to `current`, in pixels.
    ///
    /// After scrolling down by `shift` rows the content moves up, so the new
    /// frame's row `r` equals the old frame's row `r + shift`. The returned value
    /// is therefore the index in `current` where `next`'s first row is found.
    ///
    /// Only vertical shifts are searched, because a horizontal or diagonal scroll
    /// has no unambiguous single offset and would produce a torn image. Every
    /// shift is tried on small frames, and the best of those on the whole ones,
    /// which is much cheaper than a full correlation over every possible shift.
    ///
    /// Not actor-isolated: this is pure work over immutable images.
    nonisolated static func verticalShift(from current: CGImage, to next: CGImage) -> CGFloat? {
        guard current.width == next.width, current.height == next.height,
              let a = grayscaleRows(current), let b = grayscaleRows(next),
              let small = smallMatch(a, b) else { return nil }
        return fullShift(small, scale: min(1, CGFloat(160) / CGFloat(current.width))) { FullFrames(current, next) }
    }

    /// The small frames' best fits, tried on the whole frames.
    ///
    /// 7.27: the 160 px search is only accurate to 1/scale pixels (10 px on a
    /// 1600 px window), which left seams or repeated lines, so ±ceil(1/scale)
    /// around it is searched at full resolution. 9.3.1: around each of the
    /// small frames' fits, not only the best: rows that look alike (a list, a
    /// table) fit better one row off when the true shift falls between two
    /// small pixels, and the picture then missed a row or had one twice.
    nonisolated private static func fullShift(_ small: SmallMatch, scale: CGFloat, in whole: () -> FullFrames?) -> CGFloat? {
        guard let first = small.fits.first else { return nil }
        func isMatch(_ fit: Double) -> Bool { fit < 7 && fit < small.unmoved * 0.65 }
        func place(_ shift: Int) -> Int { Int((CGFloat(shift) / scale).rounded()) }
        guard scale < 1, let frames = whole() else { return isMatch(first.score) ? CGFloat(place(first.shift)) : nil }
        let radius = Int((1 / scale).rounded(.up)) + 1
        var best: (shift: Int, score: Double, fit: Double)?
        for fit in small.fits {
            let low = max(1, place(fit.shift) - radius), high = min(frames.longest, place(fit.shift) + radius)
            guard low <= high else { continue }
            for shift in low...high {
                if let score = frames.score(shift, under: best?.score ?? .infinity) { best = (shift, score, fit.score) }
            }
            // The same pixel for pixel: nothing fits better.
            if best?.score == 0 { break }
        }
        guard let best else { return isMatch(first.score) ? CGFloat(place(first.shift)) : nil }
        // Small text blurs into another grey when it lands between two small
        // pixels; the whole frames still tell that it is the same.
        guard isMatch(best.fit) || (best.score < 7 && best.score < frames.unmoved * 0.4) else { return nil }
        return CGFloat(best.shift)
    }

    /// Two whole frames in grey, compared over a central probe strip only: a
    /// shift costs a strip instead of a frame.
    private struct FullFrames {
        private let previous: [UInt8], next: [UInt8]
        private let width: Int, margin: Int, probe: Int, side: Int, step: Int, count: Int
        /// The furthest the strip can be looked for.
        let longest: Int
        /// How much the frames differ where they are.
        private(set) var unmoved = 0.0

        init?(_ before: CGImage, _ after: CGImage) {
            let height = before.height, width = before.width
            guard height == after.height, width == after.width, height > 32, width > 16,
                  let previous = grayscalePlane(before), let next = grayscalePlane(after) else { return nil }
            self.previous = previous
            self.next = next
            self.width = width
            margin = max(2, height / 6)
            probe = min(240, max(12, height / 3))
            side = max(1, width / 12)
            step = max(1, width / 400)
            count = ((probe + 1) / 2) * ((width - 2 * side + step - 1) / step)
            longest = height - margin - probe - 1
            unmoved = score(0, under: .infinity) ?? 0
        }

        /// The mean difference between the strip in `next` and the one `shift`
        /// rows further down in `previous`; nil once it isn't under `limit`.
        func score(_ shift: Int, under limit: Double) -> Double? {
            let most = limit * Double(count)
            var total = 0
            for row in stride(from: margin, to: margin + probe, by: 2) {
                let nextRow = row * width, previousRow = (row + shift) * width
                for column in stride(from: side, to: width - side, by: step) {
                    total += abs(Int(next[nextRow + column]) - Int(previous[previousRow + column]))
                }
                if Double(total) >= most { return nil }
            }
            return Double(total) / Double(count)
        }
    }

    /// One full-resolution luminance byte per pixel, top row first.
    nonisolated private static func grayscalePlane(_ image: CGImage) -> [UInt8]? {
        let width = image.width, height = image.height
        guard Int64(width) * Int64(height) <= 60_000_000 else { return nil }
        var buffer = [UInt8](repeating: 0, count: width * height)
        let drawn: Bool = buffer.withUnsafeMutableBytes { raw in
            guard let context = CGContext(data: raw.baseAddress, width: width, height: height,
                                          bitsPerComponent: 8, bytesPerRow: width,
                                          space: CGColorSpaceCreateDeviceGray(),
                                          bitmapInfo: CGImageAlphaInfo.none.rawValue) else { return false }
            context.interpolationQuality = .none
            context.draw(image, in: CGRect(x: 0, y: 0, width: width, height: height))
            return true
        }
        return drawn ? buffer : nil
    }

    nonisolated static func horizontalShift(from current: CGImage, to next: CGImage) -> CGFloat? {
        guard current.width == next.width, current.height == next.height,
              let a = grayscaleRows(current), let b = grayscaleRows(next),
              let width = a.first?.count else { return nil }
        let columnsA = (0..<width).map { column in a.map { $0[column] } }
        let columnsB = (0..<width).map { column in b.map { $0[column] } }
        guard let small = smallMatch(columnsA, columnsB) else { return nil }
        // 7.27: the same full-resolution refinement, on the transposed frames.
        return fullShift(small, scale: min(1, CGFloat(160) / CGFloat(current.width))) {
            guard let before = rotated(current), let after = rotated(next) else { return nil }
            return FullFrames(before, after)
        }
    }

    /// The image turned a quarter so its columns become rows.
    nonisolated private static func rotated(_ image: CGImage) -> CGImage? {
        let width = image.height, height = image.width
        guard let context = AOMBitmap.context(width: width, height: height, space: CGColorSpaceCreateDeviceGray(), alpha: .none) else { return nil }
        // 7.27.1: a quarter turn clockwise, so source column x becomes row x
        // (top first). The counter-clockwise turn made it row width-1-x, and
        // the refinement then searched the shift with the wrong sign.
        context.translateBy(x: 0, y: CGFloat(height))
        context.rotate(by: -.pi / 2)
        context.draw(image, in: CGRect(x: 0, y: 0, width: image.width, height: image.height))
        return context.makeImage()
    }

    /// What the small frames say: how much they differ where they are, and the
    /// shifts that fit better than those beside them, the best first.
    private struct SmallMatch {
        let unmoved: Double
        let fits: [(shift: Int, score: Double)]
    }

    /// Match an interior strip so a small fixed toolbar or scrollbar does not
    /// dominate the match. A real shift must improve on the zero-shift baseline;
    /// flat or unchanged frames cannot fabricate extra rows of content.
    nonisolated private static func smallMatch(_ previous: [[UInt8]], _ next: [[UInt8]]) -> SmallMatch? {
        guard previous.count == next.count, previous.count > 16,
              let width = previous.first?.count, width > 8 else { return nil }
        let height = previous.count
        let margin = max(2, height / 6)
        let probeHeight = min(120, max(6, height / 3))
        let maximum = height - margin - probeHeight - 1
        guard maximum >= 2 else { return nil }
        let sideMargin = max(1, width / 12)
        func score(_ shift: Int, rows: Range<Int>) -> Double {
            var total = 0
            var count = 0
            for row in rows {
                for column in stride(from: sideMargin, to: width - sideMargin, by: 2) {
                    total += abs(Int(next[row][column]) - Int(previous[row + shift][column]))
                    count += 1
                }
            }
            return Double(total) / Double(max(1, count))
        }
        let probe = margin..<(margin + probeHeight)
        let unmoved = score(0, rows: probe)
        guard unmoved > 1.25 else { return nil }
        // 9.3.1: every shift. Only the odd ones were tried, then two on each
        // side of the best of them: an even one was found only when the rows
        // beside it looked alike too, and small text and lists don't.
        let scores = [unmoved] + (1...maximum).map { score($0, rows: probe) }
        let dips = (1...maximum).filter { shift in
            (shift == 1 || scores[shift] <= scores[shift - 1]) && (shift == maximum || scores[shift] <= scores[shift + 1])
        }
        var fits = Array(dips.sorted { (scores[$0], $0) < (scores[$1], $1) }.prefix(20))
        // Repeated rows can match the interior strip exactly at several offsets.
        // Break ties using the rest of the overlap before cropping a band. Keep
        // the smaller shift if there is no further evidence either way.
        if let first = fits.first {
            let ties = fits.prefix { scores[$0] == scores[first] }
            if ties.count > 1 {
                let ranked = ties.map { shift in
                    (score(shift, rows: probe.upperBound..<(height - shift)), shift)
                }.sorted { $0 < $1 }
                fits.replaceSubrange(ties.indices, with: ranked.map { $0.1 })
            }
        }
        return SmallMatch(unmoved: unmoved, fits: fits.map { (shift: $0, score: scores[$0]) })
    }


    // MARK: - Band stitching (7.27)

    /// Keeps the first frame and each new band, and draws the final image
    /// once. Re-drawing the growing image for every frame copied O(N²) pixels
    /// (hundreds of MB per frame near the limit).
    struct BandStitcher {
        let direction: Direction
        private(set) var first: CGImage
        private(set) var bands: [CGImage] = []
        /// The first frame and the bands, small.
        private var small: [CGImage]
        private(set) var length: Int
        /// 9.3.1: what came last didn't fit any more: this is as long as one
        /// picture can be.
        private(set) var isFull = false

        init(first: CGImage, direction: Direction) {
            self.first = first; self.direction = direction
            length = direction == .vertical ? first.height : first.width
            small = [Self.reduced(first, across: direction == .vertical ? first.width : first.height)]
        }

        var pixelSize: CGSize {
            direction == .vertical ? CGSize(width: first.width, height: length)
                : CGSize(width: length, height: first.height)
        }

        /// Adds the part of `next` that `previous` did not show. Returns the
        /// shift, or nil when no movement matched or the image limit is hit.
        mutating func add(_ next: CGImage, after previous: CGImage) -> Int? {
            let detected: CGFloat?
            switch direction {
            case .vertical: detected = verticalShift(from: previous, to: next)
            case .horizontal: detected = horizontalShift(from: previous, to: next)
            }
            guard let detected, detected > 0 else { return nil }
            let shift = Int(detected.rounded())
            let edge = direction == .vertical ? next.height : next.width
            guard shift > 0, shift < edge else { return nil }
            let total = length + shift
            let other = direction == .vertical ? first.width : first.height
            guard total <= 16384, Int64(total) * Int64(other) <= 100_000_000 else { isFull = true; return nil }
            let rect = direction == .vertical
                ? CGRect(x: 0, y: next.height - shift, width: next.width, height: shift)
                : CGRect(x: next.width - shift, y: 0, width: shift, height: next.height)
            // A copy, so the band does not keep the whole frame alive.
            guard let cropped = next.cropping(to: rect), let band = Self.copy(cropped) else { return nil }
            bands.append(band)
            small.append(Self.reduced(band, across: other))
            length = total
            return shift
        }

        /// Draws every band once into an image of the final size.
        func compose() -> CGImage? { drawn([first] + bands, scale: 1) }

        /// The session used a detached draw which kept running and returned
        /// a picture even when its parent was stopped during composition.
        func composedForExport() async throws -> CGImage? {
            try Task.checkCancellation()
            let worker = Task.detached(priority: .userInitiated) { self.compose() }
            let image = await withTaskCancellationHandler {
                await worker.value
            } onCancel: { worker.cancel() }
            try Task.checkCancellation()
            return image
        }

        /// The same no larger than `limit` pixels, from small copies: 300
        /// frames of a Retina window were drawn whole for each new one.
        func preview(limit: CGFloat = 1_000) -> CGImage? {
            drawn(small, scale: min(1, limit / max(1, max(pixelSize.width, pixelSize.height))))
        }

        private func drawn(_ pictures: [CGImage], scale: CGFloat) -> CGImage? {
            guard !Task.isCancelled else { return nil }
            let size = pixelSize
            let width = max(1, Int((size.width * scale).rounded())), height = max(1, Int((size.height * scale).rounded()))
            guard let context = AOMBitmap.context(width: width, height: height, alpha: .premultipliedFirst) else { return nil }
            context.interpolationQuality = scale < 1 ? .medium : .none
            context.scaleBy(x: scale, y: scale)
            var start: CGFloat = 0
            for (picture, part) in zip(pictures, [length(of: first)] + bands.map(length)) {
                guard !Task.isCancelled else { return nil }
                let extent = CGFloat(part)
                // CoreGraphics is bottom-up: the first frame sits at the top.
                context.draw(picture, in: direction == .vertical ? CGRect(x: 0, y: size.height - start - extent, width: size.width, height: extent)
                    : CGRect(x: start, y: 0, width: extent, height: size.height))
                start += extent
            }
            return context.makeImage()
        }

        private func length(of image: CGImage) -> Int { direction == .vertical ? image.height : image.width }

        /// 700 pixels across at most, twice what the preview is wide.
        private static func reduced(_ image: CGImage, across: Int) -> CGImage {
            let factor = min(1, 700 / CGFloat(max(1, across)))
            guard factor < 1, let context = AOMBitmap.context(width: max(1, Int((CGFloat(image.width) * factor).rounded())),
                                                              height: max(1, Int((CGFloat(image.height) * factor).rounded())),
                                                              alpha: .premultipliedFirst) else { return image }
            context.interpolationQuality = .medium
            context.draw(image, in: CGRect(x: 0, y: 0, width: context.width, height: context.height))
            return context.makeImage() ?? image
        }

        private static func copy(_ image: CGImage) -> CGImage? {
            guard let context = AOMBitmap.context(width: image.width, height: image.height, alpha: .premultipliedFirst) else { return nil }
            context.draw(image, in: CGRect(x: 0, y: 0, width: image.width, height: image.height))
            return context.makeImage()
        }
    }

    // MARK: - Pixel helpers

    /// Reduces an image to one luminance value per pixel, downsampled to a
    /// manageable width so the offset search stays fast on a Retina capture.
    ///
    /// The returned rows are in top-down order: row 0 is the top of the image.
    /// A `CGContext` bitmap is bottom-up, so the draw below flips it — the offset
    /// search compares rows directly and would silently invert if this did not.
    nonisolated private static func grayscaleRows(_ image: CGImage, targetWidth: Int = 160) -> [[UInt8]]? {
        let scale = min(1, CGFloat(targetWidth) / CGFloat(image.width))
        let width = max(8, Int((CGFloat(image.width) * scale).rounded()))
        let height = max(8, Int((CGFloat(image.height) * scale).rounded()))
        var buffer = [UInt8](repeating: 0, count: width * height)
        guard let context = CGContext(data: &buffer, width: width, height: height,
                                      bitsPerComponent: 8, bytesPerRow: width,
                                      space: CGColorSpaceCreateDeviceGray(),
                                      bitmapInfo: CGImageAlphaInfo.none.rawValue) else { return nil }
        context.interpolationQuality = .low
        context.draw(image, in: CGRect(x: 0, y: 0, width: width, height: height))
        return (0..<height).map { row in Array(buffer[(row * width)..<((row + 1) * width)]) }
    }

}
