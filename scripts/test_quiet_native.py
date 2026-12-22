"""9.0-o "Quiet Native": what the second pass drew as decoration stays out.

- Four corners (N015, N016, N026): `AOMRadius` has 8, 12, 18 and 26 and no
  other; a view names one instead of a number. Marks drawn at 4 pt or less (a
  bar in a chart, a resize handle) keep theirs.
- No glow (N012, N021): a shadow is black, never a colour of its own.
- No sparkles (N012, N022, N024): a symbol says what the thing is.
- Rounded is for figures (N003, P426): a view sets no rounded type of its own
  except with steady digits.
- Capsules are the filled button's (P410, N023): no view gives a bordered
  button that shape, and fields, pop-ups and segments are the system's."""
import glob
import os
import re
import unittest

ROOT = os.path.dirname(os.path.dirname(os.path.abspath(__file__)))
CORNERS = {"control": 8, "well": 12, "card": 18, "panel": 26}
TOKENS = "AllOfMacOS/Views/AOMTokens.swift"
# The shape of the one filled button, on systems before Liquid Glass.
CAPSULE_BUTTON = "AllOfMacOS/Views/AOMDesignKit.swift"
# Click Hints' halo is part of a hint style a person picks.
SHADOW_INKS = r"\s*(?:Color)?\.black|\s*AOMColor\.cardShadow|\s*AOMFeatureColor\.(?:onMediaShadow|pinShadow)|\s*style\.halo|\s*interaction\.hasShadow"


def sources():
    for path in sorted(glob.glob(os.path.join(ROOT, "AllOfMacOS", "**", "*.swift"), recursive=True)):
        with open(path, encoding="utf-8") as handle:
            yield os.path.relpath(path, ROOT), handle.read()


def problems(name, source):
    """What this file does that the rules above don't allow, as `line: why`."""
    found = []

    def note(match, why):
        found.append(f"{name}:{source.count(chr(10), 0, match.start()) + 1}: {why}")

    for match in re.finditer(r"\b(?:cornerRadius|topLeadingRadius|topTrailingRadius|bottomLeadingRadius|bottomTrailingRadius|xRadius|yRadius)\s*[:=]\s*(\d+(?:\.\d+)?)", source):
        if float(match.group(1)) > 4:
            note(match, f"a corner of {match.group(1)}: use AOMRadius")
    for match in re.finditer(r"\.shadow\(\s*color:(?!" + SHADOW_INKS + ")", source):
        note(match, "a shadow with a colour is a glow")
    for match in re.finditer(r'"[a-z0-9.]*sparkle[a-z0-9.]*"', source):
        note(match, f"{match.group(0)} says nothing: use a symbol of what it is")
    if name != TOKENS:
        for match in re.finditer(r"design:\s*\.rounded", source):
            if "monospacedDigit" not in source[match.start():match.start() + 160]:
                note(match, "rounded type is for figures (monospacedDigit)")
    if name != CAPSULE_BUTTON:
        for match in re.finditer(r"buttonBorderShape\(\s*\.capsule", source):
            note(match, "only the filled button is a capsule")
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
            "a glow": ".shadow(color: tint.opacity(0.3), radius: 8)",
            "a sparkle": 'Image(systemName: "wand.and.sparkles")',
            "a rounded title": ".font(.system(.title, design: .rounded))",
            "a capsule button": ".buttonBorderShape(.capsule)",
        }
        for name, line in bad.items():
            self.assertNotEqual(problems("View.swift", line), [], name)
        fine = ["RoundedRectangle(cornerRadius: 3)", ".shadow(color: .black.opacity(0.3), radius: 4)",
                ".font(.system(.title, design: .rounded).monospacedDigit())", "RoundedRectangle(cornerRadius: AOMRadius.card)"]
        for line in fine:
            self.assertEqual(problems("View.swift", line), [], line)


if __name__ == "__main__":
    unittest.main()
