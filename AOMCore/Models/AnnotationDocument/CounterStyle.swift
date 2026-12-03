import Foundation
import AppKit
import CoreGraphics
import CoreImage

// 7.27: split out of AnnotationDocument.swift (one type per file).

/// Counter sequence formatting styles.
public enum CounterStyle: String, CaseIterable, Identifiable, Codable {
    case numbers, upperAlpha, lowerAlpha, roman
    public var id: Self { self }
    public var displayName: String {
        switch self {
        case .numbers: return "1, 2, 3"
        case .upperAlpha: return "A, B, C"
        case .lowerAlpha: return "a, b, c"
        case .roman: return "I, II, III"
        }
    }
    public func format(_ value: Int) -> String {
        switch self {
        case .numbers: return "\(value)"
        case .upperAlpha:
            let clamped = max(1, min(702, value))
            return Self.toAlpha(clamped, uppercase: true)
        case .lowerAlpha:
            let clamped = max(1, min(702, value))
            return Self.toAlpha(clamped, uppercase: false)
        case .roman:
            return Self.toRoman(max(1, min(3999, value)))
        }
    }
    private static func toAlpha(_ num: Int, uppercase: Bool) -> String {
        var n = num
        var s = ""
        while n > 0 {
            n -= 1
            let char = Character(UnicodeScalar((uppercase ? 65 : 97) + (n % 26))!)
            s = String(char) + s
            n /= 26
        }
        return s
    }
    private static func toRoman(_ num: Int) -> String {
        let mapping: [(Int, String)] = [
            (1000, "M"), (900, "CM"), (500, "D"), (400, "CD"),
            (100, "C"), (90, "XC"), (50, "L"), (40, "XL"),
            (10, "X"), (9, "IX"), (5, "V"), (4, "IV"), (1, "I")
        ]
        var n = num
        var result = ""
        for (value, numeral) in mapping {
            while n >= value {
                result += numeral
                n -= value
            }
        }
        return result
    }
}
