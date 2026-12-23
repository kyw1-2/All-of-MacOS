import Foundation

// 9.0-a (AOM 9.0 redesign spec, "토큰과 테마"): AOM's colours come from three
// numbers — a base hue, an accent and a contrast — instead of a table of
// fixed values per role (Linear's 2024 move from 98 variables to 3, in LCH).
// Surfaces step only in lightness, so a different hue never changes how far
// apart the canvas, a group and an object sit. Pure: no AppKit, so the
// contrast rules are tested here and the app only turns the numbers into
// `NSColor`s (AOMTokens.swift).

/// A colour in OKLCH: lightness 0…1, chroma, hue in degrees.
public struct AOMOKLCH: Equatable, Sendable {
    public var l: Double
    public var c: Double
    public var h: Double

    public init(_ l: Double, _ c: Double, _ h: Double) {
        self.l = l
        self.c = c
        self.h = h
    }
}

/// Gamma-encoded sRGB, each channel 0…1.
public struct AOMRGB: Equatable, Sendable {
    public var r: Double
    public var g: Double
    public var b: Double

    public init(_ r: Double, _ g: Double, _ b: Double) {
        self.r = r
        self.g = g
        self.b = b
    }

    /// "#RRGGBB", rounded per channel.
    public var hex: String {
        String(format: "#%02X%02X%02X", Self.byte(r), Self.byte(g), Self.byte(b))
    }

    static func byte(_ value: Double) -> Int { Int((min(1, max(0, value)) * 255).rounded()) }
}

public enum AOMColorMath {
    /// OKLCH → gamma-encoded sRGB, clipped to the gamut (Björn Ottosson's
    /// published OKLab matrices).
    public static func srgb(_ color: AOMOKLCH) -> AOMRGB {
        let linear = linearSRGB(color)
        return AOMRGB(encode(linear.0), encode(linear.1), encode(linear.2))
    }

    static func linearSRGB(_ color: AOMOKLCH) -> (Double, Double, Double) {
        let radians = color.h * .pi / 180
        let a = color.c * cos(radians)
        let b = color.c * sin(radians)
        let l1 = color.l + 0.3963377774 * a + 0.2158037573 * b
        let m1 = color.l - 0.1055613458 * a - 0.0638541728 * b
        let s1 = color.l - 0.0894841775 * a - 1.2914855480 * b
        let (l, m, s) = (l1 * l1 * l1, m1 * m1 * m1, s1 * s1 * s1)
        let r = 4.0767416621 * l - 3.3077115913 * m + 0.2309699292 * s
        let g = -1.2684380046 * l + 2.6097574011 * m - 0.3413193965 * s
        let bl = -0.0041960863 * l - 0.7034186147 * m + 1.7076147010 * s
        return (clip(r), clip(g), clip(bl))
    }

    static func clip(_ value: Double) -> Double { min(1, max(0, value)) }

    static func encode(_ value: Double) -> Double {
        value <= 0.0031308 ? 12.92 * value : 1.055 * pow(value, 1 / 2.4) - 0.055
    }

    static func linear(_ value: Double) -> Double { decode(clip(value)) }

    static func decode(_ value: Double) -> Double {
        value <= 0.04045 ? value / 12.92 : pow((value + 0.055) / 1.055, 2.4)
    }

    /// WCAG relative luminance of a gamma-encoded colour.
    public static func luminance(_ color: AOMRGB) -> Double {
        0.2126 * decode(clip(color.r)) + 0.7152 * decode(clip(color.g)) + 0.0722 * decode(clip(color.b))
    }

    /// WCAG contrast ratio, 1…21.
    public static func contrast(_ a: AOMRGB, _ b: AOMRGB) -> Double {
        let (x, y) = (luminance(a), luminance(b))
        return (max(x, y) + 0.05) / (min(x, y) + 0.05)
    }

    /// How far apart two colours look: the distance in OKLab, about 0.02 for
    /// a difference one can just see side by side.
    public static func distance(_ a: AOMRGB, _ b: AOMRGB) -> Double {
        let (x, y) = (oklab(a), oklab(b))
        return ((x.0 - y.0) * (x.0 - y.0) + (x.1 - y.1) * (x.1 - y.1) + (x.2 - y.2) * (x.2 - y.2)).squareRoot()
    }

    private static func oklab(_ color: AOMRGB) -> (Double, Double, Double) {
        let (r, g, b) = (linear(color.r), linear(color.g), linear(color.b))
        let l = cbrt(0.4122214708 * r + 0.5363325363 * g + 0.0514459929 * b)
        let m = cbrt(0.2119034982 * r + 0.6806995451 * g + 0.1073969566 * b)
        let s = cbrt(0.0883024619 * r + 0.2817188376 * g + 0.6299787005 * b)
        return (0.2104542553 * l + 0.7936177850 * m - 0.0040720468 * s,
                1.9779984951 * l - 2.4285922050 * m + 0.4505937099 * s,
                0.0259040371 * l + 0.7827717662 * m - 0.8086757660 * s)
    }
}

/// The three numbers a person sets in Settings › Appearance.
public struct AOMTheme: Equatable, Codable, Sendable {
    /// The hue the greys lean toward, in both appearances. 286 is the faint
    /// blue in macOS's own greys (#F4F4F7 / #1C1C1E); 85 is warm paper.
    public var baseHue: Double
    /// 0…100. 30 is the default; 100 is what Increase Contrast uses.
    public var contrast: Double

    /// The accent is the third number: the app's accent choice
    /// (`AccentColorChoice`, Settings › Appearance), applied as the tint.
    public init(baseHue: Double = AOMTheme.neutralHue, contrast: Double = AOMTheme.defaultContrast) {
        self.baseHue = baseHue
        self.contrast = contrast
    }

    /// The hue of the system's neutral greys.
    public static let neutralHue: Double = 286
    public static let standard = AOMTheme()
    public static let defaultsKey = "AOMTheme9"
    public static let contrastRange: ClosedRange<Double> = 0...100
    /// The hue slider's range in degrees (360 wraps to 0).
    public static let hueRange: ClosedRange<Double> = 0...359
    public static let defaultContrast: Double = 30

    /// The same hue and accent at full contrast, for Increase Contrast.
    public var increased: AOMTheme {
        AOMTheme(baseHue: baseHue, contrast: Self.contrastRange.upperBound)
    }

    public enum Role: String, CaseIterable, Sendable {
        case canvas, sidebarWash, group, object, overlay, text, textGuide
    }

    /// How far above (`up`) or below (`down`) the default contrast, 0…1 each.
    var steps: (up: Double, down: Double) {
        let value = min(Self.contrastRange.upperBound, max(Self.contrastRange.lowerBound, contrast))
        let def = Self.defaultContrast
        return value >= def ? ((value - def) / (100 - def), 0) : (0, (def - value) / def)
    }

    static func wrap(_ hue: Double) -> Double {
        let h = hue.truncatingRemainder(dividingBy: 360)
        return h < 0 ? h + 360 : h
    }

    /// The role's OKLCH. 9.0 (second pass): the grouped look of System
    /// Settings, Health and Wallet — white cards on a neutral grey canvas in
    /// Light, lighter cards on a near-black one in Dark — so a group stands
    /// *above* the page. The first pass drew groups darker than the page, and
    /// every page read as a wireframe. At the default theme: canvas #F4F4F7 /
    /// #1C1C1E, group #FFFFFF / #29292C, text #1D1D1F / #F5F5F6.
    public func oklch(_ role: Role, dark: Bool) -> AOMOKLCH {
        let (up, down) = steps
        let hue = Self.wrap(baseHue)
        if dark {
            let canvas = 0.228 - 0.04 * up
            let spread = 1 + 0.1 * up - 0.3 * down
            let surface = { (offset: Double, chroma: Double) in
                AOMOKLCH(min(1, max(0, canvas + offset * spread)), chroma, hue)
            }
            switch role {
            case .canvas: return AOMOKLCH(canvas, 0.004, hue)
            case .sidebarWash: return surface(-0.02, 0.004)
            case .group: return surface(0.055, 0.006)
            case .object: return surface(0.072, 0.006)
            case .overlay: return surface(0.117, 0.007)
            case .text: return AOMOKLCH(min(1, 0.97 + 0.03 * up - 0.03 * down), 0.002, hue)
            case .textGuide: return AOMOKLCH(0.715 + 0.17 * up, 0.008, hue)
            }
        }
        // More contrast darkens the page behind the white cards; less lets
        // the two run together.
        let canvas = 0.967 - 0.017 * up + 0.010 * down
        let spread = 1 + 0.6 * up - 0.3 * down
        switch role {
        case .canvas: return AOMOKLCH(canvas, 0.004, hue)
        case .sidebarWash: return AOMOKLCH(canvas - 0.025 * spread, 0.005, hue)
        // Plain white, never tinted.
        case .group, .object, .overlay: return AOMOKLCH(1, 0, hue)
        case .text: return AOMOKLCH(0.232 - 0.13 * up + 0.04 * down, 0.004, hue)
        case .textGuide: return AOMOKLCH(0.50 - 0.15 * up + 0.015 * down, 0.007, hue)
        }
    }

    public func rgb(_ role: Role, dark: Bool) -> AOMRGB { AOMColorMath.srgb(oklch(role, dark: dark)) }

    /// The roles text sits on.
    public static let grounds: [Role] = [.canvas, .sidebarWash, .group, .object, .overlay]

    /// The lowest ratio of a text role over every ground.
    public func minimumContrast(of ink: Role, dark: Bool) -> Double {
        Self.grounds.map { AOMColorMath.contrast(rgb(ink, dark: dark), rgb($0, dark: dark)) }.min() ?? 1
    }

    // MARK: Stored

    public static func load(_ defaults: UserDefaults = .standard) -> AOMTheme {
        guard let data = defaults.data(forKey: defaultsKey),
              let theme = try? JSONDecoder().decode(AOMTheme.self, from: data) else { return .standard }
        return theme.clamped
    }

    public func save(_ defaults: UserDefaults = .standard) {
        if let data = try? JSONEncoder().encode(clamped) { defaults.set(data, forKey: Self.defaultsKey) }
    }

    public var clamped: AOMTheme {
        AOMTheme(baseHue: Self.wrap(baseHue.isFinite ? baseHue : Self.neutralHue),
                 contrast: min(100, max(0, contrast.isFinite ? contrast : Self.defaultContrast)))
    }
}

/// 9.0 (spec "맥락 색"): which part of the day AOM is in. Its colour marks its
/// own icon, the island's 1 pt rim at 60 % and a 4 pt dot on AOM's menu bar
/// icon — never buttons, text or cards, and not the last two under Increase
/// Contrast. (The first pass washed the sidebar in it, over macOS's glass.)
public enum AOMContextKind: String, CaseIterable, Codable, Identifiable, Sendable {
    case classwork = "class", build, everyday

    public var id: String { rawValue }

    public var title: String {
        switch self {
        case .classwork: "Class"
        case .build: "Build"
        case .everyday: "Everyday"
        }
    }

    /// Class #488ACB, Build #44A781, Everyday #DB9152.
    public var oklch: AOMOKLCH {
        switch self {
        case .classwork: AOMOKLCH(0.62, 0.12, 250)
        case .build: AOMOKLCH(0.66, 0.11, 165)
        case .everyday: AOMOKLCH(0.72, 0.12, 60)
        }
    }

    public var rgb: AOMRGB { AOMColorMath.srgb(oklch) }

    /// ⌃⌥1…⌃⌥3 in the context switcher.
    public var shortcutDigit: Int { (Self.allCases.firstIndex(of: self) ?? 0) + 1 }

    /// The alpha each place paints the context colour at.
    public enum Place: Sendable { case islandRim, menuDot }

    public static func alpha(_ place: Place, increaseContrast: Bool) -> Double {
        guard !increaseContrast else { return 0 }
        switch place {
        case .islandRim: return 0.6
        case .menuDot: return 1
        }
    }
}

/// The context in use: chosen by hand, or guessed from the time and what is
/// open (auto). Auto is a guess, so the switcher draws it with a dashed rim.
public struct AOMContextState: Equatable, Codable, Sendable {
    public var manual: AOMContextKind?
    public var auto: AOMContextKind

    public init(manual: AOMContextKind? = nil, auto: AOMContextKind = .everyday) {
        self.manual = manual
        self.auto = auto
    }

    public var current: AOMContextKind { manual ?? auto }
    public var isAuto: Bool { manual == nil }

    public static let defaultsKey = "AOMContextManual"

    /// Pure: the auto guess. A class within the next 10 minutes or now wins;
    /// a frontmost developer tool means Build; otherwise Everyday.
    public static func guess(classSoon: Bool, developerToolFront: Bool) -> AOMContextKind {
        if classSoon { return .classwork }
        if developerToolFront { return .build }
        return .everyday
    }

    /// A class counts from ten minutes before it begins until it is over.
    public static let classLead: TimeInterval = 600

    public static func isClassSoon(_ events: [AOMDayEvent], now: Date) -> Bool {
        events.contains { $0.isClass && !$0.allDay && $0.end > now && $0.start.timeIntervalSince(now) <= classLead }
    }

    /// When the answer to that changes next.
    public static func nextClassChange(_ events: [AOMDayEvent], now: Date) -> Date? {
        events.filter { $0.isClass && !$0.allDay }.flatMap { [$0.start.addingTimeInterval(-classLead), $0.end] }.filter { $0 > now }.min()
    }

    /// Bundle identifiers that count as developer tools for the auto guess.
    public static let developerTools: Set<String> = [
        "com.apple.dt.Xcode", "com.microsoft.VSCode", "com.apple.Terminal", "com.googlecode.iterm2",
        "dev.warp.Warp-Stable", "com.mitchellh.ghostty", "com.todesktop.230313mzl4w4u92", "dev.zed.Zed",
        "com.jetbrains.intellij", "com.github.GitHubClient", "com.anthropic.claudefordesktop",
    ]
}
