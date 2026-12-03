#!/usr/bin/env python3
"""CI checks for the design review board (spec §5, BRD-03/13/15/16/18 and QA-02–05).

- docs/design-board.json: 16 screens, unique ids, a known status each, `missing` on every partial,
  every note filled, headlines that are short noun phrases;
- every image the JSON or the page refers to exists; the page is what the generator writes and ≤300 KB;
- the board's colours keep 4.5:1 for text and 3:1 for borders in both appearances;
- no board text under 11 px.
Exit 1 with one line per problem.
"""
import importlib.util
import json
import pathlib
import re
import sys

ROOT = pathlib.Path(__file__).resolve().parent.parent
DOCS = ROOT / "docs"
spec = importlib.util.spec_from_file_location("board", pathlib.Path(__file__).with_name("build-design-board.py"))
board = importlib.util.module_from_spec(spec)
spec.loader.exec_module(board)

REQUIRED = ("id", "name", "headline", "status", "observed", "direction", "move", "act", "narrow", "check", "source",
            "images", "design", "snapshot")


def luminance(hex_colour):
    channels = [int(hex_colour[i:i + 2], 16) / 255 for i in (1, 3, 5)]
    linear = [c / 12.92 if c <= 0.04045 else ((c + 0.055) / 1.055) ** 2.4 for c in channels]
    return 0.2126 * linear[0] + 0.7152 * linear[1] + 0.0722 * linear[2]


def contrast(a, b):
    la, lb = sorted((luminance(a), luminance(b)), reverse=True)
    return (la + 0.05) / (lb + 0.05)


def main():
    problems = []
    doc = json.loads((DOCS / "design-board.json").read_text(encoding="utf-8"))
    screens = doc.get("screens", [])
    if len(screens) != 16:
        problems.append(f"{len(screens)} screens; the spec has 16")
    ids = [s.get("id") for s in screens]
    if len(set(ids)) != len(ids):
        problems.append("screen ids repeat")
    counts = {k: 0 for k in board.STATUSES}
    for s in screens:
        where = s.get("id", "?")
        for key in REQUIRED:
            if not s.get(key):
                problems.append(f"{where}: {key} is empty")
        status = s.get("status")
        if status not in board.STATUSES:
            problems.append(f"{where}: status {status!r} is not one of {', '.join(board.STATUSES)}")
            continue
        counts[status] += 1
        if status == "partial" and not s.get("missing"):
            problems.append(f"{where}: a partial screen names what is missing")
        if status == "verified" and not s.get("verifiedOnDevice"):
            problems.append(f"{where}: verified needs verifiedOnDevice")
        headline = s.get("headline", "")
        if len(headline) > 20 or re.search(r"[—·]", headline):
            problems.append(f"{where}: headline {headline!r} is over 20 characters or joins words with — or ·")
        for group in ("before", "after"):
            for mode, path in s.get("images", {}).get(group, {}).items():
                if not (DOCS / path).exists():
                    problems.append(f"{where}: {group}/{mode} image {path} is missing")
                    continue
                # P1-08: a picture of another window (the main window in place
                # of Settings) has another width; the screen's own is in the JSON.
                # 7.37 (D6): the after pictures of a 1320 pt window are 1320 wide
                # (`afterWidth`); 7.33's before pictures stay at `width`.
                expected = s.get("afterWidth", s.get("width")) if group == "after" else s.get("width")
                width, _ = board.webp_size(DOCS / path)
                if width != expected:
                    problems.append(f"{where}: {group}/{mode} image is {width} px wide, the window is {expected}")
        for path in re.findall(r'src="(images/[^"]+)"', s.get("design", "")):
            if not (DOCS / path).exists():
                problems.append(f"{where}: mockup image {path} is missing")
    if sum(counts.values()) != len(screens):
        problems.append("status counts do not add up to the screen count")

    page_path = DOCS / "design-board.html"
    expected = board.render(doc)
    if not page_path.exists() or page_path.read_text(encoding="utf-8") != expected:
        problems.append("docs/design-board.html is not what scripts/build-design-board.py writes")
    size = len(expected.encode())
    if size > 300 * 1024:
        problems.append(f"the page is {size} bytes; the limit is 300 KB")
    if "base64," in expected:
        problems.append("the page embeds an image; images stay in docs/images/board")

    for mode, colours in board.PALETTE.items():
        for text in ("ink", "sub", "muted", "accent", "implemented", "verified", "partial", "unstarted"):
            for ground in ("surface", "ground"):
                ratio = contrast(colours[text], colours[ground])
                if ratio < 4.5:
                    problems.append(f"{mode}: {text} on {ground} is {ratio:.2f}:1 (text needs 4.5)")
        ratio = contrast(colours["onAccent"], colours["accent"])
        if ratio < 4.5:
            problems.append(f"{mode}: onAccent on accent is {ratio:.2f}:1")
        for ground in ("surface", "ground"):
            ratio = contrast(colours["border"], colours[ground])
            if ratio < 3:
                problems.append(f"{mode}: border on {ground} is {ratio:.2f}:1 (borders need 3)")

    for size_px in re.findall(r"font(?:-size)?:[^;}]*?(\d+(?:\.\d+)?)px", board.BOARD_CSS):
        if float(size_px) < 11:
            problems.append(f"board CSS sets {size_px}px text; the floor is 11")

    for line in problems:
        print(line)
    if problems:
        return 1
    print(f"design board: {len(screens)} screens ({', '.join(f'{board.LABELS[k]} {v}' for k, v in counts.items())}), "
          f"page {size} bytes, colours and links checked")
    return 0


if __name__ == "__main__":
    sys.exit(main())
