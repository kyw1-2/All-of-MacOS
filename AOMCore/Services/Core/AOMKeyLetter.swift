import AppKit

/// Which letter a key stands for in a shortcut, whatever input source is on.
///
/// 9.2: with Korean, Russian or Greek on, `charactersIgnoringModifiers`
/// and SwiftUI's `KeyPress` say "ㅊ" for ⌘C, and a shortcut compared with them
/// is deaf until another input source is chosen. A menu isn't: with ⌘ held
/// such an input source has Latin letters, and the menu asks for those.
public enum AOMKeyLetter {
    /// The letter in lower case; what the key types when it is no letter.
    public static func of(_ event: NSEvent) -> String {
        latin(event.charactersIgnoringModifiers) { event.characters(byApplyingModifiers: .command) }
    }

    /// `typed`: without modifiers. `command`: with ⌘ held, asked only when it matters.
    static func latin(_ typed: String?, command: () -> String?) -> String {
        let typed = (typed ?? "").lowercased()
        guard isForeign(typed), let latin = command()?.lowercased(), !latin.isEmpty, latin.allSatisfy(\.isASCII) else { return typed }
        return latin
    }

    /// A letter of another alphabet. The arrows and F1 are characters too, of
    /// no alphabet.
    public static func isForeign(_ text: String) -> Bool {
        text.unicodeScalars.contains { !$0.isASCII && $0.properties.isAlphabetic }
    }
}
