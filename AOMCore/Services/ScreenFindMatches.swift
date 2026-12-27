import CoreGraphics
import Foundation

/// 9.6: where a word stands in the lines read off the screen. Pure; the lines
/// keep their own pixel space (top-left origin).
public enum ScreenFindMatches {
    /// More marks than this hide what they are on.
    public static let limit = 200

    /// Every place of `query`, in the lines' order. Upper and lower case,
    /// accents and full-width letters are alike. A line that has it only
    /// without its spaces counts: recognition loses and adds them, above all
    /// in Korean.
    public static func boxes(of query: String, in lines: [TextLayoutLine]) -> [CGRect] {
        let needle = query.trimmingCharacters(in: .whitespacesAndNewlines).precomposedStringWithCanonicalMapping
        guard !needle.isEmpty else { return [] }
        var found: [CGRect] = []
        for line in lines {
            let characters = Array(line.text.precomposedStringWithCanonicalMapping)
            var places = ranges(of: needle, in: characters, at: Array(characters.indices))
            // 9.6.2: beside those as typed; a line can have the word both ways.
            let compact = needle.filter { !$0.isWhitespace }
            if compact.count > 1, compact.count < needle.count || characters.contains(where: \.isWhitespace) {
                let kept = characters.indices.filter { !characters[$0].isWhitespace }
                let others = ranges(of: compact, in: kept.map { characters[$0] }, at: kept).filter { place in !places.contains { $0.overlaps(place) } }
                if !others.isEmpty { places = (places + others).sorted { $0.lowerBound < $1.lowerBound } }
            }
            guard !places.isEmpty else { continue }
            var edges: [CGFloat] = [0]
            for character in characters { edges.append(edges[edges.count - 1] + width(character)) }
            let total = max(edges[edges.count - 1], 0.01)
            for place in places {
                let left = edges[place.lowerBound] / total, right = edges[place.upperBound] / total
                found.append(CGRect(x: line.box.minX + line.box.width * left, y: line.box.minY,
                                    width: max(1, line.box.width * (right - left)), height: line.box.height))
                if found.count == limit { return found }
            }
        }
        return found
    }

    /// The place `step` further on, round again at either end.
    public static func index(_ index: Int, moved step: Int, of count: Int) -> Int {
        guard count > 0 else { return 0 }
        return ((index + step) % count + count) % count
    }

    /// Image pixels to points on the screen, for a picture that covers `rect`.
    public static func onScreen(_ box: CGRect, imageSize: CGSize, rect: CGRect) -> CGRect {
        guard imageSize.width > 0, imageSize.height > 0 else { return .zero }
        let across = rect.width / imageSize.width, down = rect.height / imageSize.height
        return CGRect(x: rect.minX + box.minX * across, y: rect.minY + box.minY * down, width: box.width * across, height: box.height * down)
    }

    /// Places of `needle` in `characters`, as places in the whole line (`at`).
    private static func ranges(of needle: String, in characters: [Character], at places: [Int]) -> [Range<Int>] {
        let text = String(characters)
        var found: [Range<Int>] = [], from = text.startIndex
        while from < text.endIndex,
              let range = text.range(of: needle, options: [.caseInsensitive, .diacriticInsensitive, .widthInsensitive], range: from..<text.endIndex) {
            let first = text.distance(from: text.startIndex, to: range.lowerBound)
            let last = text.distance(from: text.startIndex, to: range.upperBound) - 1
            if first >= 0, last >= first, places.indices.contains(last) { found.append(places[first]..<places[last] + 1) }
            from = range.upperBound > from ? range.upperBound : text.index(after: from)
        }
        return found
    }

    /// About how wide a character is beside the others of its line: a Hangul
    /// syllable takes nearly two Latin letters.
    static func width(_ character: Character) -> CGFloat {
        guard let scalar = character.unicodeScalars.first else { return 0.5 }
        if character.isWhitespace { return 0.3 }
        if "iljtfrI.,:;'|!()[]".contains(character) { return 0.32 }
        if "mwMW@%".contains(character) { return 0.85 }
        switch scalar.value {
        case 0x1100...0x11FF, 0x2E80...0x9FFF, 0xAC00...0xD7A3, 0xF900...0xFAFF, 0xFF01...0xFF60: return 1
        default: return character.isUppercase ? 0.68 : 0.55
        }
    }
}
