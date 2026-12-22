"""What only a preview build has must be called only inside its guard.

The tests and the picture runs compile with DEBUG or AOM_INTERNAL_PREVIEWS; the
release does not. A call to something declared inside `#if DEBUG ||
AOM_INTERNAL_PREVIEWS` that stands outside one compiles everywhere but there,
and stopped the 9.0.0 release after its tests had passed. This reads the
sources for it in a second."""
import glob
import os
import re
import unittest

ROOT = os.path.dirname(os.path.dirname(os.path.abspath(__file__)))
FOLDERS = ("AllOfMacOS", "AOMCore", "AOMMain")
FLAG = re.compile(r"\b(?:DEBUG|AOM_INTERNAL_PREVIEWS)\b")
DECLARATION = re.compile(
    r"^\s*(?:@\w+(?:\([^)]*\))?\s+)*"
    r"(?:(?:(?:private|fileprivate|internal|public|package|open)(?:\(set\))?|static|class(?=\s+(?:func|var))|final|nonisolated|mutating"
    r"|override|convenience|lazy|weak|indirect)\s+)*"
    r"(?P<kind>func|struct|class|enum|var|let|protocol|actor|typealias)\s+(?P<name>[A-Za-z_]\w*)")

# Not `== .inactive`: a member with no type before it may be any type's. A
# modifier at the start of a line is one of ours.
USE = re.compile(r"(?<![\s(\[,:=?]\.)(?<!\w)([A-Za-z_]\w*)|^\s*\.([A-Za-z_]\w*)")


def previews_only(source):
    """For each line, whether only a preview build compiles it."""
    stack, flags = [], []
    for line in source.split("\n"):
        word = line.strip()
        if word.startswith("#if "):
            stack.append(bool(FLAG.search(word)) and "!" not in word)
        elif word.startswith(("#else", "#elseif")) and stack:
            stack[-1] = False
        elif word.startswith("#endif") and stack:
            stack.pop()
        flags.append(any(stack))
    return flags


def unguarded(files):
    """`file:line: name` for every use outside a guard of a name declared only
    inside one. Short names are left out: a local often has the same."""
    inside, outside = set(), set()
    marked = {name: previews_only(source) for name, source in files.items()}
    for name, source in files.items():
        for line, only in zip(source.split("\n"), marked[name]):
            if match := DECLARATION.match(line):
                (inside if only else outside).add(match["name"])
    names = {name for name in inside - outside if len(name) > 5}
    found = []
    for name, source in files.items():
        for number, (line, only) in enumerate(zip(source.split("\n"), marked[name]), 1):
            if only:
                continue
            code = re.sub(r'"(?:\\.|[^"\\])*"|/\*.*?\*/', '""', line).split("//")[0]
            found += [f"{name}:{number}: {word}" for word in map("".join, USE.findall(code)) if word in names]
    return found


class PreviewGuards(unittest.TestCase):
    def test_nothing_calls_what_a_release_lacks(self):
        files = {}
        for folder in FOLDERS:
            for path in sorted(glob.glob(os.path.join(ROOT, folder, "**", "*.swift"), recursive=True)):
                with open(path, encoding="utf-8") as handle:
                    files[os.path.relpath(path, ROOT)] = handle.read()
        found = unguarded(files)
        self.assertEqual(found, [], "\n" + "\n".join(found))

    def test_a_guard_is_seen_and_a_missing_one_is_caught(self):
        guard = "#if DEBUG || AOM_INTERNAL_PREVIEWS\n"
        declared = guard + "extension View {\n    func receipt() -> some View { self }\n}\n#endif\n"
        self.assertEqual(unguarded({"A.swift": declared, "B.swift": guard + "x.receipt()\n#endif\n"}), [])
        self.assertEqual(unguarded({"A.swift": declared, "B.swift": "x\n    .receipt()\n"}), ["B.swift:2: receipt"])
        self.assertEqual(unguarded({"A.swift": declared, "B.swift": "let state = x == .receipt\n"}), [])
        self.assertEqual(unguarded({"A.swift": declared, "B.swift": "#if !DEBUG\nx.receipt()\n#endif\n"}), ["B.swift:2: receipt"])


if __name__ == "__main__":
    unittest.main()
