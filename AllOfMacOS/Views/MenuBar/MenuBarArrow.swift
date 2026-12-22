import SwiftUI

/// 9.0-n (N006, N001): the one name for AOM's own control in the menu bar.
/// Sentences say it in words, which is what tooltips, notices and VoiceOver
/// give. On screen `Text(guide:)` draws the words as the symbol the menu bar
/// shows, so the picture in the sentence is the picture to click.
enum MenuBarArrow {
    static let name = "the hide arrow"

    /// The sentence around each mention, with nothing between two pieces but
    /// the control itself.
    static func pieces(_ sentence: String) -> [String] {
        var pieces: [String] = []
        var rest = sentence[...]
        while let mention = rest.range(of: name, options: .caseInsensitive) {
            pieces.append(String(rest[..<mention.lowerBound]))
            rest = rest[mention.upperBound...]
        }
        return pieces + [String(rest)]
    }
}

extension Text {
    init(guide sentence: String) {
        let pieces = MenuBarArrow.pieces(sentence)
        guard pieces.count > 1 else { self.init(verbatim: sentence); return }
        let symbol = Image(systemName: MenuBarPrefs.toggleIcon.symbols.collapsed)
        let drawn = pieces.dropFirst().reduce(Text(verbatim: pieces[0])) { Text("\($0)\(symbol)\(Text(verbatim: $1))") }
        self = drawn.accessibilityLabel(sentence)
    }
}
