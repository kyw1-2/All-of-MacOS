import AOMCore
import AppKit
import Combine

/// 9.2 (re-review 04-8, 04-9, 04-25): the places at a screen's edge that open
/// something when the pointer rests there: the Bar at the top center, the
/// Scratchpad at the right edge. One pointer watch serves them all, and only
/// while there are any. A movement compares one point with rectangles made when
/// the displays last changed; anything else is asked once the pointer has rested.
@MainActor
final class AOMRestZones {
    static let shared = AOMRestZones()

    struct Zone {
        /// The part of a display that counts.
        let area: (CGRect) -> CGRect
        let delay: TimeInterval
        /// Of two at one place the higher one counts (9.4: a stashed window
        /// over what opens at the edge it is behind).
        var rank = 0
        let rested: () -> Void
    }

    private var zones: [String: Zone] = [:]
    private var areas: [(id: String, rect: CGRect)] = []
    private var monitors: [Any] = []
    private var displays: AnyCancellable?
    private var screen: AnyCancellable?
    /// Where the pointer is. After it opened something it has to leave first.
    private var inside: String?
    private var rest: DispatchWorkItem?

    /// nil takes the place away.
    func set(_ zone: Zone?, for id: String) {
        zones[id] = zone
        if inside == id { leave() }
        if zones.isEmpty {
            screen = nil
            stop()
        } else if screen == nil {
            screen = AOMScreenUse.shared.$isInUse.sink { [weak self] inUse in
                if inUse { self?.measure(); self?.start() } else { self?.stop() }
            }
        } else if displays != nil { measure() }
    }

    private func start() {
        let moved: () -> Void = { [weak self] in self?.moved(to: NSEvent.mouseLocation) }
        let everywhere = NSEvent.addGlobalMonitorForEvents(matching: .mouseMoved) { _ in MainActor.assumeIsolated(moved) }
        let here = NSEvent.addLocalMonitorForEvents(matching: .mouseMoved) { event in
            MainActor.assumeIsolated(moved)
            return event
        }
        monitors = [everywhere, here].compactMap { $0 }
        displays = NotificationCenter.default.publisher(for: NSApplication.didChangeScreenParametersNotification)
            .merge(with: NSWorkspace.shared.notificationCenter.publisher(for: NSWorkspace.activeSpaceDidChangeNotification))
            .sink { [weak self] _ in
                self?.leave()
                self?.measure()
            }
    }

    private func stop() {
        monitors.forEach(NSEvent.removeMonitor)
        monitors = []
        displays = nil
        areas = []
        leave()
    }

    private func measure() {
        let ranked = zones.sorted { ($1.value.rank, $0.key) < ($0.value.rank, $1.key) }
        areas = NSScreen.screens.flatMap { screen in ranked.map { (id: $0.key, rect: $0.value.area(screen.frame)) }.filter { !$0.rect.isNull } }
    }

    private func leave() {
        rest?.cancel()
        rest = nil
        inside = nil
    }

    private func moved(to point: CGPoint) {
        let place = Self.place(of: point, in: areas)
        guard place != inside else { return }
        leave()
        guard let place, let zone = zones[place] else { return }
        inside = place
        let work = DispatchWorkItem { [weak self] in
            MainActor.assumeIsolated {
                guard let self, self.inside == place else { return }
                self.rest = nil
                guard NSEvent.pressedMouseButtons == 0,
                      Self.place(of: NSEvent.mouseLocation, in: self.areas) == place else { return }
                zone.rested()
            }
        }
        rest = work
        DispatchQueue.main.asyncAfter(deadline: .now() + zone.delay, execute: work)
    }

    /// The last row and column of a display count, which `contains` leaves out.
    nonisolated static func place(of point: CGPoint, in areas: [(id: String, rect: CGRect)]) -> String? {
        areas.first { _, rect in
            point.x >= rect.minX && point.x <= rect.maxX && point.y >= rect.minY && point.y <= rect.maxY
        }?.id
    }
}
