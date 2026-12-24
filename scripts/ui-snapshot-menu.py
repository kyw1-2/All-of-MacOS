"""Validate isolated menu bar snapshots, from frames measured in the live views."""
from itertools import combinations
import json
import math
from pathlib import Path
import sys


def require(value, message):
    if not value:
        raise ValueError(message)


def check_lanes(info, selection=False, mode=None):
    data = info["layout"]
    sample = info["menuBarSample"]
    lanes = [sample[k] for k in ("shown", "hidden", "alwaysHidden")]
    require([len(lane) for lane in lanes] == [9, 6, 3], "unexpected layout sample")
    board = data["Menu Bar"]
    width, height = board["laneSize"]
    require(board["names"] and 0 < width <= info["contentLayoutRect"][0] and height > 0, "unexpected board size")
    if selection:
        require(board.get("selected") == lanes[0][0], "KakaoTalk inspector missing")
        # Every icon can lie inside its local lane while the entire last lane
        # is below the scroll viewport. Require the live board itself as well:
        # with the page at the selected icon, the smallest window has room.
        marker = info.get("sections", {}).get("menu.placementBoard", {})
        require(marker.get("groups") == len(lanes) and marker.get("selected") is True
                and mode in ("light", "dark") and marker.get("appearance") == mode,
                "missing selected board or wrong appearance")
        for label in ("size", "visible"):
            measured = marker.get(label)
            require(isinstance(measured, list) and len(measured) == 2
                    and all(type(n) in (int, float) and math.isfinite(n) and n > 0 for n in measured)
                    and all(abs(actual - expected) <= 1 for actual, expected in zip(measured, (width, height))),
                    f"configured lanes clipped in the menu viewport: {label} {measured} vs {width}x{height}")
    frames = data["Menu Bar Lanes"]
    require(len(frames) == 18 and set(frames) == {key for lane in lanes for key in lane}, "incomplete icon frames")
    for key, (x, y, w, h) in frames.items():
        require(all(map(math.isfinite, [x, y, w, h])), "invalid frame")
        require(x >= -1 and y >= -1 and w > 0 and h > 0 and x+w <= width+1 and y+h <= height+1,
                f"icon outside its configured lanes: {key} {frames[key]} vs {width}x{height}")
    for left, right in combinations(frames, 2):
        x, y, w, h = frames[left]
        a, b, c, d = frames[right]
        require(x+w <= a+1 or a+c <= x+1 or y+h <= b+1 or b+d <= y+1, f"overlap: {left}, {right}")


def check(folder, prefix):
    panel = prefix.startswith(("menubarpanel-", "menu-live-"))
    expected = "AOM Menu Bar Panel" if panel else "Menu Bar"
    reports = []
    for path in sorted(folder.glob(prefix + "-w*.json")):
        info = json.loads(path.read_text())
        if info.get("title") == expected and path.with_suffix(".png").is_file():
            reports.append(info)
    require(reports, f"no {expected} screenshot: {prefix}")
    for info in reports:
        if panel:
            # The preview window lays the three pages side by side; each
            # page itself is what has to stay the panel's 360 pt.
            page = info.get("sections", {}).get("menu.page", {})
            require(page.get("size", [0])[0] == 360, f"panel page width changed: {page.get('size')}")
            if prefix.startswith("menu-live-"):
                live = info["layout"]["Menu Bar Live"]
                require(live["sessions"] == ["rec", "mic"] and live["shelfCount"] == 8
                        and live["clipboard"] == "History unreadable", "incomplete live panel")
        elif prefix.startswith("menu-customize-"):
            preview = info["layout"]["Menu Bar Customization"]
            require(3 <= preview["columns"] <= 5 and 0 < preview["tiles"] <= preview["slots"], "no preset keys")
        elif prefix.startswith(("tab13-", "menu-selection-")):
            check_lanes(info, selection=prefix.startswith("menu-selection-"), mode=prefix.rsplit("-", 1)[-1])
    print(f"{prefix}: {len(reports)} {expected} frame(s) verified")


if __name__ == "__main__":
    check(Path(sys.argv[1]), sys.argv[2])
