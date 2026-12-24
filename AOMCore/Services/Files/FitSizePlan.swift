import CoreGraphics
import Foundation

/// 9.4: "10 MB at most" for a file that is to be sent or handed in. Pure: how
/// good a copy can be and still fit; the encoders are in `FitToSize`.
public enum FitSizePlan {
    /// Offered at once: what mail, chats and hand-in pages take.
    public static let usual = [25_000_000, 10_000_000, 5_000_000, 2_000_000, 1_000_000, 500_000]
    public static let smallest = 20_000
    public static let largest = 4_000_000_000

    /// A size typed in megabytes: "7", "7.5", "7,5"; "300 kb" as well.
    public static func bytes(_ text: String) -> Int? {
        let typed = text.lowercased().replacingOccurrences(of: ",", with: ".").replacingOccurrences(of: " ", with: "")
        let units: [(String, Double)] = [("kb", 1_000), ("mb", 1_000_000), ("gb", 1_000_000_000), ("k", 1_000), ("m", 1_000_000), ("g", 1_000_000_000), ("", 1_000_000)]
        guard let (unit, factor) = units.first(where: { typed.hasSuffix($0.0) }), let number = Double(typed.dropLast(unit.count)), number.isFinite,
              number > 0, number * factor <= Double(largest) else { return nil }
        let bytes = Int((number * factor).rounded())
        return bytes >= smallest ? bytes : nil
    }

    /// "10 MB", "500 KB", "7.5 MB": a thousand is a thousand, so that a page
    /// that counts in 1,024 takes the copy as well.
    public static func name(_ bytes: Int) -> String {
        let (number, unit) = bytes >= 1_000_000_000 ? (Double(bytes) / 1_000_000_000, "GB") : bytes >= 1_000_000 ? (Double(bytes) / 1_000_000, "MB") : (Double(bytes) / 1_000, "KB")
        return number.formatted(.number.precision(.fractionLength(0...1)).grouping(.never).locale(Locale(identifier: "en_US_POSIX"))) + " " + unit
    }

    // MARK: Pictures

    public enum Fit<Copy> {
        case made(Copy)
        /// None fits; the smallest that was made had this many bytes.
        case least(Int)
    }

    static let quality = 0.5...0.95
    static let leastSide = 160

    /// The largest picture that fits at a quality that still looks right, then
    /// the best quality for it. `make` encodes one: its longer side in pixels
    /// and its quality, which a lossless format leaves aside.
    public static func picture<Copy>(under target: Int, longSide: Int, isLossless: Bool = false,
                                     make: (_ longSide: Int, _ quality: Double) throws -> (Copy, Int)) rethrows -> Fit<Copy> {
        var side = longSide, least = Int.max
        for _ in 0..<12 {
            let (small, bytes) = try make(side, quality.lowerBound)
            least = min(least, bytes)
            guard bytes > target else {
                if isLossless { return .made(small) }
                var best = small, low = quality.lowerBound, high = quality.upperBound
                for step in 0..<5 {
                    // The best first: most pictures that are already small take it.
                    let middle = step == 0 ? high : (low + high) / 2
                    let (copy, bytes) = try make(side, middle)
                    if bytes <= target {
                        (best, low) = (copy, middle)
                        if step == 0 { break }
                    } else {
                        high = middle
                    }
                }
                return .made(best)
            }
            guard side > leastSide else { break }
            // Bytes go with the area, a little less than that when it shrinks.
            side = max(leastSide, min(side * 9 / 10, Int(Double(side) * (Double(target) / Double(bytes)).squareRoot() * 0.97)))
        }
        return .least(least)
    }

    // MARK: Films and sounds

    public struct Movie: Equatable, Sendable {
        public var width = 0, height = 0
        public var frameRate = 0.0
        /// Bits a second.
        public var videoRate = 0
        public var soundRate = 0
        public var channels: Int { soundRate >= 64_000 ? 2 : 1 }
        /// Samples a second. At 44,100 the encoder makes nothing under 32 kbps:
        /// it says yes to the settings and fails at the first piece of sound.
        public var sampleRate: Int { soundRate >= 32_000 ? 44_100 : 22_050 }
        public init() {}
    }

    /// Below these a film or a voice can't be made out.
    static let leastVideoRate = 90_000
    public static let soundRates = [192_000, 128_000, 96_000, 64_000, 48_000, 32_000, 24_000]
    /// What the container adds, and what an encoder goes over by.
    static let share = 0.96

    private static func rate(_ target: Int, _ seconds: Double) -> Double { Double(target) * 8 * share / max(seconds, 0.1) }

    /// The smallest a film or a sound of this length comes to.
    public static func least(seconds: Double, hasVideo: Bool, hasSound: Bool) -> Int {
        Int(Double((hasVideo ? leastVideoRate : 0) + (hasSound ? soundRates.last ?? 0 : 0)) * seconds / 8 / share)
    }

    public static func movie(under target: Int, seconds: Double, size: CGSize, frameRate: Double, hasSound: Bool) -> Movie? {
        let all = rate(target, seconds)
        var plan = Movie()
        if hasSound {
            let part = all > 4_000_000 ? 128_000 : all > 900_000 ? 96_000 : all > 450_000 ? 64_000 : all > 200_000 ? 32_000 : 24_000
            plan.soundRate = part
        }
        let video = all - Double(plan.soundRate)
        guard video >= Double(leastVideoRate), size.width > 0, size.height > 0 else { return nil }
        plan.frameRate = frameRate > 0 ? min(frameRate, 60) : 30
        let longest = max(size.width, size.height)
        // A sharp small picture beats a large one in blocks: this many bits for each dot.
        func isEnough(_ side: CGFloat, _ frames: Double) -> Bool {
            let scale = min(1, side / longest)
            return video / (Double(size.width * scale * size.height * scale) * frames) >= 0.055
        }
        if !isEnough(min(longest, 1920), plan.frameRate) { plan.frameRate = min(plan.frameRate, 30) }
        let sides: [CGFloat] = ([min(longest, 3840)] + [2560, 1920, 1280, 960, 640, 480, 320].filter { $0 < longest })
        let side = sides.first { isEnough($0, plan.frameRate) } ?? sides.last ?? longest
        let scale = min(1, side / longest)
        func even(_ length: CGFloat) -> Int { max(16, Int((length * scale / 2).rounded()) * 2) }
        (plan.width, plan.height) = (even(size.width), even(size.height))
        // No more than looks perfect: a short film needn't fill the size.
        plan.videoRate = Int(min(video, Double(plan.width * plan.height) * plan.frameRate * 0.35))
        return plan
    }

    /// The best rate for a sound alone; nil: it is too long.
    public static func sound(under target: Int, seconds: Double) -> Int? {
        let all = rate(target, seconds)
        return soundRates.first { Double($0) <= all }
    }

    /// It came out too large: the rate for the next try.
    public static func corrected(_ rate: Int, got: Int, target: Int) -> Int { Int(Double(rate) * Double(target) / Double(max(got, 1)) * 0.95) }

    // MARK: PDFs

    /// Dots an inch and quality of the pictures in it, tried in this order.
    public static let pages: [(dpi: Int, quality: Double)] = [(200, 0.7), (150, 0.6), (110, 0.5), (84, 0.42), (60, 0.35)]
}
