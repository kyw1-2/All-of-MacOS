import Foundation
import CoreGraphics
import CoreImage
import Vision
import VisionKit
import NaturalLanguage

public enum TextRecognitionFusion {
    /// How plausible `text` is as output of a pass reading `group`. A Korean
    /// pass that "reads" Katakana, or a Chinese pass that emits Cyrillic, is
    /// hallucinating; Latin from a CJK pass is merely less trustworthy.
    public static func scriptWeight(_ text: String, group: TextScriptGroup?) -> Double {
        let histogram = TextScriptClassifier.histogram(text)
        let letters = histogram.values.reduce(0, +)
        guard let group, letters > 0 else { return 1 }
        let native = group.nativeScripts
        var total = 0.0
        for (script, count) in histogram {
            let weight: Double
            if native.contains(script) {
                weight = 1
            } else if script == .latin || script == .cjkPunctuation {
                weight = group == .latin ? 1 : 0.8
            } else if script == .han && group == .hangul {
                weight = 0.5
            } else if script == .kana && (group == .chineseSimplified || group == .chineseTraditional) {
                weight = 0.4
            } else {
                weight = 0.25
            }
            total += weight * Double(count)
        }
        var factor = total / Double(letters)
        if group != .latin, histogram.keys.contains(where: { native.contains($0) && $0 != .cjkPunctuation }) {
            factor *= 1.1
        }
        return factor
    }

    /// Splits a recognised string into vote units: words, and runs of one
    /// script inside unspaced CJK text ("世界こんにちは" → "世界", "こんにちは").
    public static func tokenRanges(_ text: String) -> [Range<String.Index>] {
        func cls(_ c: Character) -> Int {
            switch TextScriptClassifier.script(of: c) {
            case .han: return 1
            case .kana: return 2
            case .hangul: return 3
            case .cjkPunctuation, .common: return -1
            default: return 0
            }
        }
        var ranges: [Range<String.Index>] = []
        var start: String.Index?
        var current = 0
        var index = text.startIndex
        while index < text.endIndex {
            let c = text[index]
            if c.isWhitespace {
                if let s = start { ranges.append(s..<index); start = nil }
            } else {
                let k = cls(c)
                if let s = start, k != -1, current != -1, k != current {
                    ranges.append(s..<index)
                    start = index
                    current = k
                } else if start == nil {
                    start = index
                    current = k
                } else if current == -1 {
                    current = k
                }
            }
            index = text.index(after: index)
        }
        if let s = start { ranges.append(s..<text.endIndex) }
        return ranges
    }

    // MARK: Token geometry

    /// Relative advance of a character, for distributing a run's width.
    private static func advance(_ c: Character) -> CGFloat {
        if c.isWhitespace { return 0.3 }
        return TextScriptClassifier.script(of: c).isCJK ? 1.0 : 0.55
    }

    /// Token boxes inside one observation. Vision's sub-range boxes are good
    /// for Latin words but often span the rest of the line for CJK runs; a
    /// box that is far wider than its share, or overlaps its neighbour, is
    /// discarded and re-estimated by distributing the free span between the
    /// reliable neighbours in proportion to character advances.
    public static func layoutTokens(text: String, ranges: [Range<String.Index>], measured: [CGRect?],
                             lineBox: CGRect) -> [CGRect] {
        guard !ranges.isEmpty else { return [] }
        let totalAdvance = max(0.01, text.reduce(0) { $0 + advance($1) })
        func share(_ r: Range<String.Index>) -> CGFloat { text[r].reduce(0) { $0 + advance($1) } / totalAdvance }
        var boxes: [CGRect?] = measured
        // Colliding measured boxes are both untrustworthy (Vision reports
        // "rest of the line" for each CJK sub-range).
        for i in measured.indices.dropLast() {
            guard let a = measured[i], let b = measured[i + 1] else { continue }
            let o = max(0, min(a.maxX, b.maxX) - max(a.minX, b.minX))
            if o > 0.3 * min(a.width, b.width) {
                boxes[i] = nil
                boxes[i + 1] = nil
            }
        }
        for i in boxes.indices {
            guard let b = boxes[i] else { continue }
            let expected = lineBox.width * share(ranges[i])
            if b.width > max(expected * 1.7, expected + lineBox.height * 0.5) || b.minX < lineBox.minX - lineBox.height
                || b.maxX > lineBox.maxX + lineBox.height {
                boxes[i] = nil
            }
        }
        var result = [CGRect](repeating: .zero, count: ranges.count)
        var i = 0
        while i < ranges.count {
            if let b = boxes[i] {
                result[i] = CGRect(x: b.minX, y: lineBox.minY, width: b.width, height: lineBox.height)
                i += 1
                continue
            }
            var j = i
            while j < ranges.count, boxes[j] == nil { j += 1 }
            let left = i == 0 ? lineBox.minX : (boxes[i - 1]?.maxX ?? lineBox.minX)
            let right = j == ranges.count ? lineBox.maxX : (boxes[j]?.minX ?? lineBox.maxX)
            // Advance of the characters from the end of token i-1 to the start of token j.
            let runStart = i == 0 ? text.startIndex : ranges[i - 1].upperBound
            let runEnd = j == ranges.count ? text.endIndex : ranges[j].lowerBound
            let runAdvance = max(0.01, text[runStart..<runEnd].reduce(0) { $0 + advance($1) })
            let span = max(1, right - left)
            for k in i..<j {
                let before = text[runStart..<ranges[k].lowerBound].reduce(0) { $0 + advance($1) }
                let own = text[ranges[k]].reduce(0) { $0 + advance($1) }
                result[k] = CGRect(x: left + span * before / runAdvance, y: lineBox.minY,
                                   width: max(1, span * own / runAdvance), height: lineBox.height)
            }
            i = j
        }
        return result
    }

    // MARK: Voting

    public struct Alternative {
        public var key: String
        public var text: String
        public var box: CGRect
        public var score: Double
        public var bestWeight: Double
        public var leadingSpace: Bool
    }

    public struct Cluster {
        public var box: CGRect
        public var alternatives: [Alternative]   // best first
    }

    public struct Slot {
        public var clusters: [Cluster]           // left to right
        public var memberCount: Int
    }

    private final class UnionFind {
        var parent: [Int]
        init(_ n: Int) { parent = Array(0..<n) }
        func find(_ x: Int) -> Int {
            var x = x
            while parent[x] != x { parent[x] = parent[parent[x]]; x = parent[x] }
            return x
        }
        func union(_ a: Int, _ b: Int) { parent[find(a)] = find(b) }
        func groups() -> [[Int]] {
            var map: [Int: [Int]] = [:]
            for i in parent.indices { map[find(i), default: []].append(i) }
            return map.values.sorted { $0[0] < $1[0] }
        }
    }

    private static func overlap(_ a0: CGFloat, _ a1: CGFloat, _ b0: CGFloat, _ b1: CGFloat) -> CGFloat {
        max(0, min(a1, b1) - max(a0, b0))
    }

    private static func key(_ s: String) -> String {
        s.precomposedStringWithCanonicalMapping.filter { !$0.isWhitespace }
    }

    /// Groups every pass's observations into slots (same text run) and the
    /// slots' tokens into clusters (same position), with tallied votes.
    public static func slots(_ passes: [OCRPass], liveTextLines: [String] = []) -> [Slot] {
        struct Obs { let pass: Int; let o: OCRPassObservation }
        var all: [Obs] = []
        for (p, pass) in passes.enumerated() {
            for o in pass.observations where !key(o.text).isEmpty && o.box.width > 0 && o.box.height > 0 {
                all.append(Obs(pass: p, o: o))
            }
        }
        guard !all.isEmpty else { return [] }

        let slotsUF = UnionFind(all.count)
        // From top to bottom, so a line is compared with those level with it
        // (9.2: with every line of every pass).
        let down = all.indices.sorted { all[$0].o.box.minY < all[$1].o.box.minY }
        for (place, i) in down.enumerated() {
            let a = all[i].o.box
            for j in down[(place + 1)...] {
                let b = all[j].o.box
                if b.minY >= a.maxY { break }
                let v = overlap(a.minY, a.maxY, b.minY, b.maxY)
                let h = overlap(a.minX, a.maxX, b.minX, b.maxX)
                if v >= 0.5 * min(a.height, b.height), h >= 0.1 * min(a.width, b.width) {
                    slotsUF.union(i, j)
                }
            }
        }
        let vkKeys = liveTextLines.map(key).filter { !$0.isEmpty }

        var result: [Slot] = []
        for slotIndices in slotsUF.groups() {
            // Passes that read this run identically are one voter, not several.
            var members: [Obs] = []
            for m in slotIndices.map({ all[$0] }).sorted(by: { $0.o.confidence > $1.o.confidence }) {
                if !members.contains(where: { $0.pass != m.pass && key($0.o.text) == key(m.o.text) }) {
                    members.append(m)
                }
            }
            struct Tok { let pass: Int; let token: OCRToken; let weight: Double }
            var tokens: [Tok] = []
            for m in members {
                let group = passes[m.pass].group
                for t in m.o.tokens where !key(t.text).isEmpty {
                    tokens.append(Tok(pass: m.pass, token: t,
                                      weight: Double(m.o.confidence) * scriptWeight(t.text, group: group)))
                }
            }
            guard !tokens.isEmpty else { continue }
            tokens.sort { $0.token.box.minX < $1.token.box.minX }
            let tokUF = UnionFind(tokens.count)
            for i in tokens.indices {
                for j in (i + 1)..<max(i + 1, tokens.count) {
                    let a = tokens[i].token.box, b = tokens[j].token.box
                    if b.minX > a.maxX { break }
                    if overlap(a.minX, a.maxX, b.minX, b.maxX) >= 0.5 * min(a.width, b.width) {
                        tokUF.union(i, j)
                    }
                }
            }
            var vkKey: String?
            if !vkKeys.isEmpty {
                var best = 0.0
                for m in members {
                    for candidate in vkKeys {
                        let s = TextPostProcessor.similarity(m.o.text, candidate, above: best)
                        if s > best { best = s; vkKey = candidate }
                    }
                }
                if best < 0.45 { vkKey = nil }
            }

            var clusters: [Cluster] = []
            for cluster in tokUF.groups() {
                var perPass: [Int: [Tok]] = [:]
                for index in cluster { perPass[tokens[index].pass, default: []].append(tokens[index]) }
                var tallies: [String: Alternative] = [:]
                for (_, toks) in perPass {
                    let ordered = toks.sorted { $0.token.box.minX < $1.token.box.minX }
                    var text = ""
                    for t in ordered {
                        text += text.isEmpty ? "" : TextSpacing.lineJoinSeparator(text, t.token.text)
                        text += t.token.text
                    }
                    let weight = ordered.map(\.weight).reduce(0, +) / Double(ordered.count)
                    let box = ordered.dropFirst().reduce(ordered[0].token.box) { $0.union($1.token.box) }
                    let k = key(text)
                    let spaced = ordered[0].token.leadingSpace
                    var entry = tallies[k] ?? Alternative(key: k, text: text, box: box, score: 0, bestWeight: 0,
                                                          leadingSpace: spaced)
                    entry.score += weight
                    if weight > entry.bestWeight {
                        entry.bestWeight = weight; entry.text = text; entry.box = box; entry.leadingSpace = spaced
                    }
                    tallies[k] = entry
                }
                if let vkKey {
                    for k in tallies.keys where vkKey.contains(k) {
                        // Whole-line Live Text guesses scripts too, so it only nudges.
                        tallies[k]!.score += k.count >= 2 ? 0.4 : 0.15
                    }
                }
                let box = cluster.map { tokens[$0].token.box }.dropFirst()
                    .reduce(tokens[cluster[0]].token.box) { $0.union($1) }
                clusters.append(Cluster(box: box, alternatives: tallies.values.sorted(by: better)))
            }
            clusters.sort { $0.box.minX < $1.box.minX }
            result.append(Slot(clusters: clusters, memberCount: members.count))
        }
        return result
    }

    private static func better(_ a: Alternative, _ b: Alternative) -> Bool {
        a.score == b.score ? a.key.count > b.key.count : a.score > b.score
    }

    /// The slots with the re-reads of disputed regions counted in. A re-read of
    /// an exact region (Live Text on a crop) is the strongest evidence there is.
    public static func slots(_ slots: [Slot], hearing regionHints: [(region: CGRect, text: String)]) -> [Slot] {
        guard !regionHints.isEmpty else { return slots }
        var slots = slots
        for s in slots.indices {
            for c in slots[s].clusters.indices {
                let box = slots[s].clusters[c].box
                var heard = false
                for hint in regionHints {
                    let i = box.intersection(hint.region)
                    guard !i.isNull, i.width * i.height >= 0.5 * box.width * box.height else { continue }
                    heard = true
                    for a in slots[s].clusters[c].alternatives.indices {
                        slots[s].clusters[c].alternatives[a].score +=
                            1.5 * TextPostProcessor.containment(slots[s].clusters[c].alternatives[a].key, in: hint.text)
                    }
                }
                if heard { slots[s].clusters[c].alternatives.sort(by: better) }
            }
        }
        return slots
    }

    /// Regions where passes reading different scripts disagree closely
    /// enough that a re-read of just that region should decide.
    public static func disputedRegions(_ slots: [Slot], limit: Int = 6) -> [CGRect] {
        var regions: [CGRect] = []
        for slot in slots {
            for cluster in slot.clusters where cluster.alternatives.count >= 2 {
                let first = cluster.alternatives[0], second = cluster.alternatives[1]
                guard second.bestWeight >= 0.3 || second.score >= 0.5 * first.score,
                      let s1 = TextScriptClassifier.dominantScript(first.text),
                      let s2 = TextScriptClassifier.dominantScript(second.text), s1 != s2 else { continue }
                regions.append(cluster.box)
            }
        }
        return Array(regions.prefix(limit))
    }

    /// Fuses several passes over the same image into line segments. `slots`:
    /// theirs, if they were already made (9.2: they were made twice).
    public static func fuse(_ passes: [OCRPass], slots known: [Slot]? = nil, liveTextLines: [String] = [],
                     regionHints: [(region: CGRect, text: String)] = []) -> [TextLayoutLine] {
        if passes.count == 1 {
            return passes[0].observations.filter { !key($0.text).isEmpty }
                .map { TextLayoutLine(text: $0.text, box: $0.box, confidence: $0.confidence) }
        }
        var lines: [TextLayoutLine] = []
        for slot in slots(known ?? slots(passes, liveTextLines: liveTextLines), hearing: regionHints) {
            let winners = slot.clusters.compactMap { cluster -> Alternative? in
                guard let best = cluster.alternatives.first, best.score >= 0.12 else { return nil }
                return best
            }
            guard !winners.isEmpty else { continue }
            var text = ""
            var previous: Alternative?
            for w in winners {
                if let previous {
                    let gap = w.box.minX - previous.box.maxX
                    let h = max(previous.box.height, w.box.height)
                    let sep = TextSpacing.lineJoinSeparator(previous.text, w.text)
                    // The winning reading's own spacing decides; geometry only
                    // fills in where that reading started mid-run.
                    if w.leadingSpace { text += " " }
                    else if gap > h * (sep.isEmpty ? 0.5 : 0.3) { text += " " }
                }
                text += w.text
                previous = w
            }
            let box = winners.dropFirst().reduce(winners[0].box) { $0.union($1.box) }
            let mean = winners.map(\.score).reduce(0, +) / Double(winners.count)
            let confidence = Float(min(1, mean / Double(max(1, slot.memberCount)) * 1.5))
            lines.append(TextLayoutLine(text: text, box: box, confidence: confidence))
        }
        return lines
    }
}
