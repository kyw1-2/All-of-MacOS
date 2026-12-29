"""Static design token contract; no Swift compiler or window server involved."""
from pathlib import Path
import re
import sys
import time

RULE = re.compile(r"\.opacity\((action\.)?(isEnabled|isSelected|selected) \? 1 : 0?\.\d")


def main():
    if not RULE.search(".opacity(action.isEnabled ? 1 : 0.45)") or RULE.search(".opacity(AOMOpacity.secondary)"):
        raise RuntimeError("Broken opacity rule fixture")
    start = time.monotonic()
    root = Path(__file__).resolve().parents[1] / "AllOfMacOS/Views"
    files = sorted(root.rglob("*.swift"))
    if not files:
        raise RuntimeError(f"No view sources under {root}")
    failures = []
    for f in files:
        with f.open(encoding="utf-8") as source:
            failures += [f"{f.relative_to(root)}:{n}: {line.strip()}" for n, line in enumerate(source, 1)
                         if RULE.search(line)]
    print(f"Opacity token check: {len(files)} view files in {time.monotonic() - start:.3f}s")
    if failures:
        sys.exit("\n".join(failures))


if __name__ == "__main__":
    main()
