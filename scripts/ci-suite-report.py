"""Read XCTest's serial event stream, keep timing/skip receipts without saving app data."""
from pathlib import Path
import os
import re
import sys
import threading
import time

EVENT = re.compile(r"Test Case '-\[(?:[\w]+\.)?([\w]+) ([\w]+)\]' (started|passed|skipped|failed)(?: \(([0-9.]+) seconds?\))?")
DEFAULT_ALLOW = Path(__file__).with_name("ci-suite-skips.txt")


class SuiteReport:
    def __init__(self, allowed=None, clock=time.monotonic):
        self.allowed = set(allowed) if allowed is not None else {
            line.split()[0] for line in DEFAULT_ALLOW.read_text().splitlines() if line and not line.startswith("#")
        }
        self.clock = clock
        self.current = None
        self.results = []
        self.lock = threading.Lock()

    def accept(self, line):
        m = EVENT.search(line)
        if m is None:
            return
        cls, method, status, seconds = m.groups()
        ident = cls + "/" + method
        with self.lock:
            if status == "started":
                self.current = (ident, self.clock())
            else:
                self.results.append((ident, status, float(seconds or "0")))
                if self.current and self.current[0] == ident:
                    self.current = None

    def over_budget(self, seconds):
        with self.lock:
            return self.current[0] if self.current and self.clock() - self.current[1] > seconds else None

    def summary(self):
        with self.lock:
            results = list(self.results)
        skipped = {i for i, state, _ in results if state == "skipped"}
        unexpected = sorted(skipped - self.allowed)
        slow = sorted(results, key=lambda r: r[2], reverse=True)[:6]
        rows = ["### Regression suite", f"- Observed {len(results)} XCTest completions; {len(skipped)} skipped.",
                "- Slowest: " + ", ".join(f"{i}: {s:.3f} s" for i, _, s in slow),
                "- Skipped: " + (", ".join(sorted(skipped)) or "none")]
        if unexpected:
            rows.append("- Unexpected skips: " + ", ".join(unexpected))
        print("\n".join(rows))
        if path := os.environ.get("GITHUB_STEP_SUMMARY"):
            with open(path, "a") as out:
                print("\n".join(rows), file=out)
        if not results:
            raise SystemExit("No XCTest result records; cannot verify suite skips.")
        if unexpected:
            raise SystemExit("Regression suite skipped an unapproved case (see summary).")

    def read(self, pipe):
        for line in pipe:
            sys.stdout.write(line)
            self.accept(line)
        sys.stdout.flush()
