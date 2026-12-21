"""CI only: put the runner's virtual display in its largest mode, so a
1320 x 860 window fits and `screencapture` can take the window as the window
server shows it (9.0). Best effort: prints what it did and always exits 0."""
import ctypes
import os
import sys

if os.environ.get("GITHUB_ACTIONS") != "true":
    sys.exit("Runs on GitHub-hosted macOS only.")

CG = ctypes.CDLL("/System/Library/Frameworks/CoreGraphics.framework/CoreGraphics")
CF = ctypes.CDLL("/System/Library/Frameworks/CoreFoundation.framework/CoreFoundation")
CG.CGMainDisplayID.restype = ctypes.c_uint32
CG.CGDisplayCopyAllDisplayModes.restype = ctypes.c_void_p
CG.CGDisplayCopyAllDisplayModes.argtypes = [ctypes.c_uint32, ctypes.c_void_p]
CG.CGDisplayCopyDisplayMode.restype = ctypes.c_void_p
CG.CGDisplayCopyDisplayMode.argtypes = [ctypes.c_uint32]
for name in ("CGDisplayModeGetWidth", "CGDisplayModeGetHeight"):
    getattr(CG, name).restype = ctypes.c_size_t
    getattr(CG, name).argtypes = [ctypes.c_void_p]
# A mode set directly lasts as long as this process; a configuration lasts the
# login session.
CG.CGBeginDisplayConfiguration.restype = ctypes.c_int32
CG.CGBeginDisplayConfiguration.argtypes = [ctypes.POINTER(ctypes.c_void_p)]
CG.CGConfigureDisplayWithDisplayMode.restype = ctypes.c_int32
CG.CGConfigureDisplayWithDisplayMode.argtypes = [ctypes.c_void_p, ctypes.c_uint32, ctypes.c_void_p, ctypes.c_void_p]
CG.CGCompleteDisplayConfiguration.restype = ctypes.c_int32
CG.CGCompleteDisplayConfiguration.argtypes = [ctypes.c_void_p, ctypes.c_int]
FOR_SESSION = 1
CF.CFArrayGetCount.restype = ctypes.c_long
CF.CFArrayGetCount.argtypes = [ctypes.c_void_p]
CF.CFArrayGetValueAtIndex.restype = ctypes.c_void_p
CF.CFArrayGetValueAtIndex.argtypes = [ctypes.c_void_p, ctypes.c_long]


def size(mode):
    return CG.CGDisplayModeGetWidth(mode), CG.CGDisplayModeGetHeight(mode)


display = CG.CGMainDisplayID()
now = CG.CGDisplayCopyDisplayMode(display)
print("display now:", size(now) if now else "none")
modes = CG.CGDisplayCopyAllDisplayModes(display, None)
found = [CF.CFArrayGetValueAtIndex(modes, i) for i in range(CF.CFArrayGetCount(modes))] if modes else []
print("modes:", sorted({size(m) for m in found}))
usable = [m for m in found if 1400 <= size(m)[0] <= 2600]
if usable:
    best = max(usable, key=lambda m: size(m)[0] * size(m)[1])
    config = ctypes.c_void_p()
    error = CG.CGBeginDisplayConfiguration(ctypes.byref(config))
    if not error:
        error = CG.CGConfigureDisplayWithDisplayMode(config, display, best, None)
        error = CG.CGCompleteDisplayConfiguration(config, FOR_SESSION) or error
    after = CG.CGDisplayCopyDisplayMode(display)
    print("asked for", size(best), "error", error, "now", size(after) if after else "none")
else:
    print("no larger mode offered")
