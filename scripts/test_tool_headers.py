"""9.0-h (spec §9): a tool page header is one line — its title, a status
pill and at most three actions (AOMSize.toolHeaderActions). Counts the
controls placed directly in each AOMPageHeader's trailing closure, looking
through `if`/`else` and plain stacks but not into a Menu's or a Picker's
own items."""
import glob
import os
import re
import unittest

ROOT = os.path.dirname(os.path.dirname(os.path.abspath(__file__)))
LIMIT = 3
CONTROL = re.compile(r'\b(Button|Menu|Toggle|Picker|AOMPicker|ShareLink|SettingsLink)\s*[({]')
TRANSPARENT = {"if", "else", "Group", "HStack", "ViewThatFits"}


def closing(text, start, open_char, close_char):
    depth = 0
    for index in range(start, len(text)):
        if text[index] == open_char:
            depth += 1
        elif text[index] == close_char:
            depth -= 1
            if depth == 0:
                return index
    return len(text) - 1


def owner(text, brace):
    line_start = text.rfind("\n", 0, brace) + 1
    words = re.findall(r'[A-Za-z_.]+', text[line_start:brace].lstrip("} "))
    return words[0] if words else ""


def header_actions(text):
    """(line, count) for each AOMPageHeader with a trailing closure."""
    found = []
    for match in re.finditer(r'AOMPageHeader\(', text):
        paren = text.find("(", match.start())
        end = closing(text, paren, "(", ")")
        rest = text[end + 1:]
        if not rest.lstrip().startswith("{"):
            continue
        body_start = end + 1 + (len(rest) - len(rest.lstrip()))
        body_end = closing(text, body_start, "{", "}")
        owners = []
        count = 0
        index = body_start + 1
        while index < body_end:
            char = text[index]
            if char == "{":
                owners.append(owner(text, index))
            elif char == "}":
                if owners:
                    owners.pop()
            elif all(o in TRANSPARENT for o in owners):
                control = CONTROL.match(text, index)
                if control and (index == 0 or not (text[index - 1].isalnum() or text[index - 1] in "_.")):
                    count += 1
                    index = control.end() - 1
                    continue
            index += 1
        found.append((text[:match.start()].count("\n") + 1, count))
    return found


class ToolHeaderTests(unittest.TestCase):
    def test_every_page_header_keeps_three_actions_or_fewer(self):
        over = []
        for path in glob.glob(os.path.join(ROOT, "AllOfMacOS", "Views", "**", "*.swift"), recursive=True):
            with open(path, encoding="utf-8") as handle:
                text = handle.read()
            for line, count in header_actions(text):
                if count > LIMIT:
                    over.append(f"{os.path.relpath(path, ROOT)}:{line} has {count}")
        self.assertEqual(over, [])

    def test_counter_reads_menus_and_conditions(self):
        sample = '''AOMPageHeader("Tiling", status: nil) {
            Picker("Placement", selection: $x) { Text("A").tag(0); Text("B").tag(1) }
            if let run { Button("Undo", action: run) }
            Menu("Tools") { Button("One") {}; Button("Two") {}; Button("Three") {} }
            Button { go() } label: { Label("Go", systemImage: "play") }
        }'''
        self.assertEqual(header_actions(sample), [(1, 4)])


if __name__ == "__main__":
    unittest.main()
