// GitHub's Mac has a black desktop, and AOM's translucent windows take their
// light from what is behind them. This puts a soft picture there, so preview
// pictures are as bright as on a Mac somebody uses.
// usage: xcrun swift scripts/ci-wallpaper.swift
import AppKit

let image = NSImage(size: NSSize(width: 1920, height: 1080), flipped: false) { rect in
    NSGradient(colors: [NSColor(srgbRed: 0.46, green: 0.66, blue: 0.94, alpha: 1), NSColor(srgbRed: 0.94, green: 0.70, blue: 0.76, alpha: 1)])?
        .draw(in: rect, angle: -60)
    return true
}
guard let tiff = image.tiffRepresentation, let png = NSBitmapImageRep(data: tiff)?.representation(using: .png, properties: [:]) else { exit(1) }
let file = URL(fileURLWithPath: NSTemporaryDirectory()).appendingPathComponent("aom-ci-desktop.png")
try png.write(to: file)
for screen in NSScreen.screens { try NSWorkspace.shared.setDesktopImageURL(file, for: screen) }
print("desktop picture set on \(NSScreen.screens.count) display(s)")
