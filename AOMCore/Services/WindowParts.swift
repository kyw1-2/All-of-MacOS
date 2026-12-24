import CoreGraphics

/// 9.4: the parts of a window that the pointer is on, from the button out to
/// the window, for capturing one of them. Pure; global top-left coordinates.
public enum WindowParts {
    /// A thing under the pointer as Accessibility gives it, inner before outer.
    public struct Layer: Equatable, Sendable {
        public let frame: CGRect
        /// Shows only what is inside it: a list that scrolls, a page.
        public let clips: Bool

        public init(frame: CGRect, clips: Bool = false) { (self.frame, self.clips) = (frame, clips) }
    }

    /// Smaller than this it is a hairline, not a part.
    static let smallest: CGFloat = 8
    /// Two frames nearer than this look the same.
    static let same: CGFloat = 3

    /// What can be picked, smallest first; the window itself comes last.
    public static func steps(_ layers: [Layer], in window: CGRect) -> [CGRect] {
        var found: [CGRect] = []
        for layer in layers {
            // What is scrolled out of sight isn't on the screen.
            if layer.clips { found = found.map { $0.intersection(layer.frame) } }
            found.append(layer.frame)
        }
        var steps: [CGRect] = []
        for frame in found.map({ $0.intersection(window) }) where frame.width >= smallest && frame.height >= smallest {
            // An outer one that is no larger adds no step.
            if let last = steps.last, frame.width * frame.height <= last.width * last.height || looksSame(frame, last) { continue }
            steps.append(frame)
        }
        steps.removeAll { looksSame($0, window) }
        return steps + [window]
    }

    static func looksSame(_ a: CGRect, _ b: CGRect) -> Bool {
        abs(a.minX - b.minX) < same && abs(a.minY - b.minY) < same && abs(a.maxX - b.maxX) < same && abs(a.maxY - b.maxY) < same
    }

    /// The part picked before, when the pointer is still on it; else the smallest.
    public static func kept(_ before: CGRect?, in steps: [CGRect]) -> Int {
        before.flatMap { old in steps.firstIndex { looksSame($0, old) } } ?? 0
    }

    public static func moved(_ index: Int, by steps: Int, of count: Int) -> Int { max(0, min(count - 1, index + steps)) }
}
