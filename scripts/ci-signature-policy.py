#!/usr/bin/env python3
"""Audit the final signatures, by architecture, not just the build flags.

Run after codesign --verify --deep --strict. This is additional policy, not a
replacement for signature/authority/identity validation. Audit every Mach-O in
the product, including nested XPC, helper tools, extensions and bundled codecs.
"""
import argparse
import pathlib
import plistlib
import re
import subprocess
import sys


MAGICS = {bytes.fromhex(s) for s in ("feedface", "cefaedfe", "feedfacf", "cffaedfe",
                                    "cafebabe", "bebafeca", "cafebabf", "bfbafeca")}
FORBIDDEN = {
    "com.apple.security.cs.disable-library-validation",
    "com.apple.security.cs.allow-dyld-environment-variables",
    "com.apple.security.cs.allow-unsigned-executable-memory",
    "com.apple.security.cs.allow-jit",
    "com.apple.security.cs.disable-executable-page-protection",
    "com.apple.security.get-task-allow",
}
# Do not mistake, e.g., DYLD_LIBRARY_VALIDATION for CS_RUNTIME.
RUNTIME_BIT = 0x10000


def signature_flags(display):
    match = re.search(r"^CodeDirectory .*?\bflags=0x([0-9a-fA-F]+)\b", display, re.M)
    if not match:
        raise ValueError("missing or unrecognized CodeDirectory flags")
    return int(match[1], 16)


def macho_files(contents):
    for path in sorted(contents.rglob("*")):
        if not path.is_file() or path.is_symlink():
            continue
        with path.open("rb") as handle:
            if handle.read(4) in MAGICS:
                yield path


def text(args):
    return subprocess.run(args, stdout=subprocess.PIPE, stderr=subprocess.STDOUT, text=True, check=True).stdout


def audit(app, require_runtime):
    contents = app / "Contents"
    main = contents / "MacOS" / plistlib.loads((contents / "Info.plist").read_bytes())["CFBundleExecutable"]
    files = list(macho_files(contents))
    if main not in files:
        raise ValueError("main executable absent from code inventory")
    lines = ["### Hardened-runtime inventory", "", "| Code in app | Arch | CS_RUNTIME | Entitlement exceptions |",
             "| --- | --- | --- | --- |"]
    failures = 0
    for path in files:
        relative = path.relative_to(contents)
        arches = text(["/usr/bin/lipo", "-archs", path]).split()
        if not arches:
            raise ValueError(f"no architecture for {relative}")
        for arch in arches:
            flags = signature_flags(text(["/usr/bin/codesign", "-d", "--arch", arch, "--verbose=4", path]))
            raw = subprocess.run(["/usr/bin/codesign", "-d", "--arch", arch, "--xml", "--entitlements", "-", path],
                                 stdout=subprocess.PIPE, stderr=subprocess.PIPE, check=True).stdout
            entitlements = plistlib.loads(raw) if raw.strip() else {}
            unsafe = sorted(key for key in FORBIDDEN if entitlements.get(key))
            on = bool(flags & RUNTIME_BIT)
            failures += int(bool(unsafe) or (require_runtime and not on))
            lines.append(f"| `{relative}` | {arch} | {'on' if on else 'off'} | {', '.join(unsafe) or 'none'} |")
    lines.extend(["", f"{len(files)} Mach-O files inspected. An 'off' binary is **not** hardened. "
                  "Library-loading and TCC compatibility require separate checks."])
    return lines, failures


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("app", type=pathlib.Path)
    parser.add_argument("--require-runtime", action="store_true", help="Reject any non-hardened slice (candidate gate)")
    args = parser.parse_args()
    lines, failures = audit(args.app, args.require_runtime)
    print("\n".join(lines))
    return bool(failures)


if __name__ == "__main__":
    sys.exit(main())
