"""9.0-o "Quiet Native": what the second pass drew as decoration stays out.

- Four corners (N015, N016, N026): `AOMRadius` has 8, 12, 18 and 26 and no
  other; a view names one instead of a number, in a shape, in `.cornerRadius()`
  and as the `radius:` of a card or a constant (9.2). Marks drawn at 4 pt or
  less (a bar in a chart, a resize handle) keep theirs, and so does a radius
  that is no corner: a blur's, a shadow's, an arc's.
- No glow (N012, N021): a shadow is black, never a colour of its own.
- No sparkles (N012, N022, N024): a symbol says what the thing is.
- Rounded is for figures (N003, P426): a view sets no rounded type of its own
  except with steady digits.
- Capsules come from one place (9.10; P410, N023): buttons, pop-ups and segments
  take the shape from AOMControls and AOMDesignKit, and no view sets it itself.
- A mark is a symbol (9.0-s; N006, N002): no check, cross, warning, pause,
  return, angle or dot typed into a string. VoiceOver reads a character by its Unicode name and
  the text's weight and colour never fit it."""
import glob
import os
import re
import unittest

ROOT = os.path.dirname(os.path.dirname(os.path.abspath(__file__)))
CORNERS = {"control": 8, "well": 12, "card": 18, "panel": 26}
TOKENS = "AllOfMacOS/Views/Design/AOMTokens.swift"
# Where the controls' shape is given, for every view.
CAPSULE_BUTTON = ("AllOfMacOS/Views/Design/AOMDesignKit.swift", "AllOfMacOS/Views/Design/AOMControls.swift")
# Click Hints' halo is part of a hint style a person picks.
# Where the character is the content: what a person types, copies or searches
# for, a password's dots, and a list pasted into a preview.
MARKS = re.compile("[\u2713\u2714\u2717\u2715\u2716\u26a0\u275a\u2022\u25cf\u25cb\u2611\u2705\u274c\u23ce\u23f8\u276e\u276f]")
MARK_FILES = {
    "AllOfMacOS/Services/Palette/PaletteEmoji.swift", "AOMCore/Services/Palette/PaletteSymbols.swift",
    "AOMCore/Services/Palette/AOMCalculatorParser.swift", "AOMCore/Services/TextCaptureLayout.swift",
    "AOMCore/Services/Clipboard/ClipboardRecipes.swift", "AllOfMacOS/Services/AI/AOMAI.swift",
    "AllOfMacOS/Views/Clipboard/PasteRecipeStudio.swift",
    "AllOfMacOS/Views/Automation/AOMWorkbenchPreviewData.swift", "AllOfMacOS/Views/Launcher/AOMLauncherAI.swift",
    "AOMCore/Services/Clipboard/PasteRecipes.swift", "AOMCore/Services/ClipboardSecretScanner.swift",
    "AOMCore/Services/SystemTools/HomebrewCommands.swift",
}
SHADOW_INKS = r"\s*(?:Color)?\.black|\s*AOMColor\.cardShadow|\s*AOMFeatureColor\.(?:onMediaShadow|pinShadow)|\s*style\.halo|\s*interaction\.hasShadow"


# What a `radius:` that rounds no corner belongs to.
ROUNDS_NOTHING = {"shadow", "blur", "addArc", "appendArc", "appendArcWithCenter", "arc", "RadialGradient", "AngularGradient"}


def call_round(source, index):
    """The name of the call whose brackets hold `index`; empty outside one."""
    depth = 0
    while index > 0:
        index -= 1
        if source[index] in ")]}":
            depth += 1
        elif source[index] in "([{":
            if depth == 0:
                name = re.search(r"(\w+)\s*$", source[:index]) if source[index] == "(" else None
                return name.group(1) if name else ""
            depth -= 1
    return ""


def sources():
    for folder in ("AllOfMacOS", "AOMCore"):
        for path in sorted(glob.glob(os.path.join(ROOT, folder, "**", "*.swift"), recursive=True)):
            with open(path, encoding="utf-8") as handle:
                yield os.path.relpath(path, ROOT), handle.read()


def problems(name, source):
    """What this file does that the rules above don't allow, as `line: why`."""
    found = []

    def note(match, why):
        found.append(f"{name}:{source.count(chr(10), 0, match.start()) + 1}: {why}")

    # AOMCore can't see the app's tokens, so a view there writes the step.
    def odd(number):
        return float(number) > 4 and not (name.startswith("AOMCore/") and float(number) in CORNERS.values())

    for match in re.finditer(r"\b(?:cornerRadius|topLeadingRadius|topTrailingRadius|bottomLeadingRadius|bottomTrailingRadius|xRadius|yRadius)\s*[:=]\s*(\d+(?:\.\d+)?)", source):
        if odd(match.group(1)):
            note(match, f"a corner of {match.group(1)}: use AOMRadius")
    for match in re.finditer(r"\.cornerRadius\(\s*(\d+(?:\.\d+)?)", source):
        if odd(match.group(1)):
            note(match, f"a corner of {match.group(1)}: use AOMRadius")
    for match in re.finditer(r"\bradius:\s*(\d+(?:\.\d+)?)\b", source):
        if odd(match.group(1)) and call_round(source, match.start()) not in ROUNDS_NOTHING:
            note(match, f"a radius of {match.group(1)}: use AOMRadius")
    for match in re.finditer(r"\bstatic let radius(?::\s*CGFloat)?\s*=\s*(\d+(?:\.\d+)?)\b", source):
        if odd(match.group(1)):
            note(match, f"a radius of {match.group(1)}: use AOMRadius")
    for match in re.finditer(r"\.shadow\(\s*color:(?!" + SHADOW_INKS + ")", source):
        note(match, "a shadow with a colour is a glow")
    for match in re.finditer(r'"[a-z0-9.]*sparkle[a-z0-9.]*"', source):
        note(match, f"{match.group(0)} says nothing: use a symbol of what it is")
    if name not in MARK_FILES:
        for number, line in enumerate(source.split("\n"), 1):
            if MARKS.search(line) and not line.lstrip().startswith("//"):
                for text in re.findall(r'"((?:\\.|[^"\\])*)"', line):
                    if MARKS.search(text):
                        found.append(f"{name}:{number}: a character for a mark in {text[:40]!r}: use an SF Symbol and a word")
    if name != TOKENS:
        for match in re.finditer(r"design:\s*\.rounded", source):
            if "monospacedDigit" not in source[match.start():match.start() + 160]:
                note(match, "rounded type is for figures (monospacedDigit)")
        for match in re.finditer(r"\.fontDesign\(\s*\.rounded", source):
            if "monospacedDigit" not in source[max(0, match.start() - 160):match.start() + 160]:
                note(match, "rounded type is for figures (monospacedDigit)")
    if name not in CAPSULE_BUTTON:
        for match in re.finditer(r"buttonBorderShape\(\s*\.capsule", source):
            note(match, "the capsule comes from AOMControls")
    return found


class QuietNative(unittest.TestCase):
    def test_there_are_four_corners(self):
        with open(os.path.join(ROOT, TOKENS), encoding="utf-8") as handle:
            source = handle.read()
        body = source[source.index("enum AOMRadius {"):]
        body = body[:body.index("\n}")]
        declared = dict(re.findall(r"static let (\w+): CGFloat = (\d+(?:\.\d+)?)", body))
        self.assertEqual({name: float(value) for name, value in declared.items()}, CORNERS)

    def test_nothing_decorates(self):
        found = [line for name, source in sources() for line in problems(name, source)]
        self.assertEqual(found, [], "\n" + "\n".join(found))

    def test_the_rules_catch_what_they_name(self):
        bad = {
            "a corner": "RoundedRectangle(cornerRadius: 24, style: .continuous)",
            "a path": "NSBezierPath(roundedRect: rect, xRadius: 10, yRadius: 10)",
            "a modifier": ".cornerRadius(14)",
            "a card": ".aomContentCard(radius: 14, padding: 0)",
            "a constant": "static let radius: CGFloat = 10",
            "a glow": ".shadow(color: tint.opacity(0.3), radius: 8)",
            "a sparkle": 'Image(systemName: "wand.and.sparkles")',
            "a rounded title": ".font(.system(.title, design: .rounded))",
            "a rounded page": ".fontDesign(.rounded)",
            "a capsule button": ".buttonBorderShape(.capsule)",
            "a typed check": 'accessory: "\u2713 Current"',
            "a typed return": 'Text("line\u23ce")',
            "a typed pause": 'title: "\u23f8 Recording"',
            "a typed angle": 'Text("\u276e Back")',
        }
        for name, line in bad.items():
            self.assertNotEqual(problems("View.swift", line), [], name)
        fine = ["RoundedRectangle(cornerRadius: 3)", ".shadow(color: .black.opacity(0.3), radius: 4)",
                ".font(.system(.title, design: .rounded).monospacedDigit())", "RoundedRectangle(cornerRadius: AOMRadius.card)",
                ".blur(radius: 20)", ".aomContentCard(radius: AOMRadius.card)", ".monospacedDigit().fontDesign(.rounded)"]
        for line in fine:
            self.assertEqual(problems("View.swift", line), [], line)


if __name__ == "__main__":
    unittest.main()
