import AppKit
import XCTest

@MainActor
final class ZZGlassProbe: XCTestCase {
    func testProbe() throws {
        let screen = try XCTUnwrap(NSScreen.screens.first).frame
        let area = NSRect(x: 60, y: 60, width: 900, height: 600)
        func window(_ frame: NSRect, _ level: Int) -> NSWindow {
            let w = NSWindow(contentRect: frame, styleMask: .borderless, backing: .buffered, defer: false)
            w.isReleasedWhenClosed = false
            w.level = NSWindow.Level(rawValue: NSWindow.Level.floating.rawValue + level)
            return w
        }
        let desk = window(area, 0), glass = window(area.insetBy(dx: 150, dy: 100), 1)
        glass.isOpaque = false; glass.backgroundColor = .clear
        let effect = NSVisualEffectView()
        effect.material = .underWindowBackground; effect.blendingMode = .behindWindow; effect.state = .active
        glass.contentView = effect
        for look in [NSAppearance.Name.aqua, .darkAqua] {
            for (name, color) in [("white", NSColor.white), ("black", .black), ("blue", .systemBlue), ("grey", .gray)] {
                glass.appearance = NSAppearance(named: look)
                desk.backgroundColor = color
                desk.orderFrontRegardless(); glass.orderFrontRegardless()
                desk.display(); glass.display()
                RunLoop.main.run(until: Date().addingTimeInterval(1.2))
                let url = FileManager.default.temporaryDirectory.appendingPathComponent("probe-\(look.rawValue)-\(name).png")
                let mid = NSPoint(x: glass.frame.midX, y: screen.height - glass.frame.midY)
                let p = Process()
                p.executableURL = URL(fileURLWithPath: "/usr/sbin/screencapture")
                p.arguments = ["-x", "-R\(Int(mid.x) - 10),\(Int(mid.y) - 10),20,20", url.path]
                try p.run(); p.waitUntilExit()
                guard let data = try? Data(contentsOf: url), let rep = NSBitmapImageRep(data: data),
                      let c = rep.colorAt(x: rep.pixelsWide / 2, y: rep.pixelsHigh / 2)?.usingColorSpace(.sRGB) else {
                    print("PROBE \(look.rawValue) \(name) no picture"); continue
                }
                print("PROBE \(look.rawValue) \(name)", Int(c.redComponent * 255), Int(c.greenComponent * 255), Int(c.blueComponent * 255))
            }
        }
        desk.close(); glass.close()
    }
}
