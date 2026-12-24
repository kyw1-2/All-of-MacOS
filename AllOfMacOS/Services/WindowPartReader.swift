import AOMCore
import AppKit
import ApplicationServices

/// 9.4: asks the app under the pointer what is there, one question at a time
/// and off the main thread. While one is out only the newest waits. An app
/// that doesn't answer leaves the window as the only choice.
@MainActor
final class WindowPartReader {
    struct Found: Equatable {
        let window: WindowHitSnapshot.Identity
        var steps: [CGRect]
        var index: Int
        var frame: CGRect { steps[index] }
        /// All of the window: captured as a window, with its corners and shadow.
        var isWindow: Bool { index == steps.count - 1 }
    }

    private static let queue = DispatchQueue(label: "com.kyw.allofmacos.window-parts", qos: .userInteractive)
    /// Containers that show only what is inside them.
    nonisolated private static let clipping: Set<String> = [kAXScrollAreaRole as String, "AXWebArea"]

    private var isAsking = false
    private var next: (WindowHitSnapshot.Candidate, CGPoint)?
    /// Apps that were asked to build their tree, and how to let them stop.
    private var opened: [pid_t: () -> Void] = [:]
    private var askedToOpen = Set<pid_t>()
    private var isOver = false
    var found: ((WindowHitSnapshot.Candidate, [CGRect]) -> Void)?

    static var isAllowed: Bool { AXIsProcessTrusted() }

    func ask(_ window: WindowHitSnapshot.Candidate, at point: CGPoint) {
        guard !isOver else { return }
        guard !isAsking else { next = (window, point); return }
        isAsking = true
        let pid = window.identity.ownerPID, isFirst = askedToOpen.insert(pid).inserted
        // AOM's own windows answer on the main thread, under this overlay.
        guard pid != ProcessInfo.processInfo.processIdentifier else { answered(window, [], nil); return }
        Self.queue.async {
            let app = AXUIElementCreateApplication(pid)
            AXUIElementSetMessagingTimeout(app, 0.25)
            // Electron and Chromium build theirs when asked.
            let close = isFirst ? ClickHintsScanner.enableAccessibility(app) : nil
            let layers = Self.layers(in: app, at: point)
            DispatchQueue.main.async { MainActor.assumeIsolated { self.answered(window, layers, close) } }
        }
    }

    private func answered(_ window: WindowHitSnapshot.Candidate, _ layers: [WindowParts.Layer], _ close: (() -> Void)?) {
        isAsking = false
        if let close {
            if isOver { Self.queue.async(execute: close) } else { opened[window.identity.ownerPID] = close }
        }
        guard !isOver else { return }
        found?(window, WindowParts.steps(layers, in: window.frame))
        if let (window, point) = next {
            next = nil
            ask(window, at: point)
        }
    }

    func stop() {
        isOver = true
        next = nil
        found = nil
        for close in opened.values { Self.queue.async(execute: close) }
        opened = [:]
    }

    nonisolated private static func layers(in app: AXUIElement, at point: CGPoint) -> [WindowParts.Layer] {
        var hit: AXUIElement?
        guard AXUIElementCopyElementAtPosition(app, Float(point.x), Float(point.y), &hit) == .success, var current = hit else { return [] }
        let deadline = ProcessInfo.processInfo.systemUptime + 0.4
        var layers: [WindowParts.Layer] = []
        for _ in 0..<48 {
            AXUIElementSetMessagingTimeout(current, 0.15)
            guard let answers = AOMAX.values(current, [kAXRoleAttribute, kAXPositionAttribute, kAXSizeAttribute, kAXParentAttribute]),
                  let role = answers[0] as? String, role != kAXWindowRole, role != kAXApplicationRole else { break }
            // A menu or a list that is open covers the window: all of it counts, but not what it hangs from.
            if let frame = AOMAX.frame(position: answers[1], size: answers[2]), frame.contains(point) || clipping.contains(role) {
                layers.append(.init(frame: frame, clips: clipping.contains(role)))
            }
            guard ProcessInfo.processInfo.systemUptime < deadline, let parent = AOMAX.cast(answers[3]) else { break }
            current = parent
        }
        return layers
    }
}
