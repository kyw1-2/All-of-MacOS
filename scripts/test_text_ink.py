"""9.0-n (N001 HIG Accessibility, N419 WCAG 1.4.3): quiet words are 4.5:1.

`textTertiary` and the system's `.tertiary` and `.quaternary` are about 2:1 on
a card: they are for a glyph that only decorates, a disclosure chevron, a drag
handle, a rule. `textSecondary` and `.secondary` are 3.9:1 on white: they are
for symbols. Words that step back use `textGuide`, or `.aomGuide` in a row the
system may paint, and no text is set in a weight lighter than regular (N003).
A symbol that is all a button shows is a control, so it takes `textSecondary`
at least (9.2, WCAG 1.4.11: 3:1): a clear button in `textTertiary` was 2:1.

For every one of these greys this finds the view the modifier belongs to by
walking its chain back to the constructor. The faint ones may be on an image or
a shape and nowhere else: not on a container that may hold words, nor passed on
by a function or a constant. The others may not be on words."""
import glob
import os
import re
import unittest

ROOT = os.path.dirname(os.path.dirname(os.path.abspath(__file__)))
GLYPHS = {"Image", "Capsule", "Circle", "Rectangle", "RoundedRectangle", "UnevenRoundedRectangle", "Ellipse", "Path", "Divider"}
WORDS = {"Text", "Label", "AOMFootnote"}
# The system's styles have names other things have too; there they count only
# as an ink, inside one of these calls.
INKS = {"foregroundStyle", "foregroundColor", "aomText", "AnyShapeStyle"}
FAINT = r"\btextTertiary\b|(?<![\w)\]?])\.(?:tertiary|quaternary)\b"
QUIET = r"\btextSecondary\b|\bColor\.secondary\b|(?<![\w)\]?])\.secondary\b"
THIN = r"\.(?:ultraLight|thin|light)\b"


def blank(text):
    """The source with comments and string contents spaced out, same length."""
    out = list(text)
    index = 0
    while index < len(text):
        if text.startswith("//", index):
            end = text.find("\n", index)
            end = len(text) if end < 0 else end
            out[index:end] = " " * (end - index)
            index = end
        elif text.startswith('"""', index):
            end = text.find('"""', index + 3)
            end = len(text) if end < 0 else end + 3
            out[index:end] = [c if c == "\n" else " " for c in text[index:end]]
            index = end
        elif text[index] == '"':
            end = index + 1
            while end < len(text) and text[end] not in '"\n':
                end += 2 if text[end] == "\\" else 1
            out[index:end + 1] = '"' + " " * (end - index - 1) + '"'
            index = end + 1
        else:
            index += 1
    return "".join(out)


def opening(text, index):
    """The bracket that `text[index]`, a closing one, belongs to."""
    depth = 0
    while index >= 0:
        if text[index] in ")]}":
            depth += 1
        elif text[index] in "([{":
            depth -= 1
            if depth == 0:
                return index
        index -= 1
    return 0


def enclosing(text, index):
    """The `(` round `index`, or -1 where a brace comes first."""
    depth = 0
    while index >= 0:
        if text[index] in ")]}":
            depth += 1
        elif text[index] in "([{":
            if depth == 0:
                return index if text[index] == "(" else -1
            depth -= 1
        index -= 1
    return -1


def owner(text, index):
    """The view whose chain holds the modifier call round `index`."""
    paren = enclosing(text, index)
    if paren < 0:
        return ""
    while True:
        name = re.search(r"(\.?)\s*([A-Za-z_]\w*)\s*$", text[:paren])
        if not name:
            return ""
        if not name.group(1):
            return name.group(2)
        before = len(text[:name.start(1)].rstrip()) - 1
        # Step back over `{ … }`, `label: { … }` and `( … )` to the call itself.
        while before >= 0 and text[before] in ")}":
            paren = opening(text, before)
            before = len(text[:paren].rstrip()) - 1
            if text[paren] == "{":
                label = re.search(r"\b[a-z]\w*:\s*$", text[:paren])
                if label:
                    before = len(text[:label.start()].rstrip()) - 1
                    continue
                if text[before] == ")":
                    continue
                paren = before + 1
            break
        else:
            return re.search(r"([A-Za-z_]\w*)$", text[:before + 1]).group(1) if before >= 0 and re.search(r"([A-Za-z_]\w*)$", text[:before + 1]) else ""


def is_ink(text, match):
    """A theme colour anywhere, or a system style where it colours a view."""
    if not match.group().startswith("."):
        return True
    call = re.search(r"([A-Za-z_]\w*)\s*$", text[:max(0, enclosing(text, match.start()))])
    return bool(call) and call.group(1) in INKS


def offences(text):
    """(line, what is wrong) for each grey where it does not belong."""
    plain = blank(text)
    found = []
    for match in re.finditer(FAINT, plain):
        name = owner(plain, match.start())
        if name not in GLYPHS and is_ink(plain, match):
            found.append((match.start(), "faint " + (name or "a value")))
    # Only the words tell a button that is a symbol from one that has a title.
    for match in re.finditer(r"xmark\.circle(?:\.fill)?\"\)(?:\s*\.\w+\([^()]*\))*?\s*\.(?:foregroundStyle|aomText)\([^()]*textTertiary", text):
        found.append((match.start(), "faint clear button"))
    for match in re.finditer(QUIET, plain):
        name = owner(plain, match.start())
        if name in WORDS and is_ink(plain, match):
            found.append((match.start(), "quiet " + name))
    for match in re.finditer(r"\b(?:weight|fontWeight)(?::\s*|\(\s*)", plain):
        if re.match(THIN, plain[match.end():]):
            found.append((match.start(), "thin"))
    return [(text.count("\n", 0, spot) + 1, what) for spot, what in sorted(found)]


class TextInk(unittest.TestCase):
    def test_the_walk_finds_the_view(self):
        source = '''
            Text("a").font(x).foregroundStyle(on ? AOMColor.accent : AOMColor.textTertiary)
            Image(systemName: "chevron.right")
                .aomText(AOMFont.caption, AOMColor.textTertiary)
            Label { Text("b") } icon: { Image("c") }.foregroundStyle(AOMColor.textTertiary)
            Capsule().fill(AOMColor.textTertiary)
            HStack(spacing: 2) { Text("d") }
                .foregroundStyle(.tertiary)
            Button(title) { act() }.foregroundStyle(AOMColor.textSecondary)
            Text("e").foregroundStyle(.secondary)
            Text("f").background(.quaternary.opacity(0.4), in: Capsule())
            Image("g").foregroundStyle(.secondary)
            Text("h").font(.system(.title2, weight: .light)).foregroundStyle(.aomGuide)
            Text("i").fontWeight(.light)
            Text("j").foregroundStyle(Color.secondary)
            Image(systemName: "xmark.circle.fill")
                .foregroundStyle(AOMColor.textTertiary)
            return AOMColor.textTertiary
        '''
        self.assertEqual([what for _, what in offences(source)],
                         ["faint Text", "faint Label", "faint HStack", "quiet Text", "thin", "thin", "quiet Text", "faint clear button", "faint a value"])

    def test_words_keep_their_ink(self):
        wrong = []
        for path in sorted(path for folder in ("AllOfMacOS", "AOMCore")
                           for path in glob.glob(os.path.join(ROOT, folder, "**", "*.swift"), recursive=True)):
            if path.endswith("AOMTokens.swift"):
                continue
            with open(path, encoding="utf-8") as handle:
                text = handle.read()
            wrong += ["%s:%d %s" % (os.path.relpath(path, ROOT), line, what) for line, what in offences(text)]
        self.assertEqual(wrong, [], "words take AOMColor.text or textGuide (4.5:1), in regular weight or heavier")


if __name__ == "__main__":
    unittest.main()
