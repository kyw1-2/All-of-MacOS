import AOMCore
import AppKit
import Combine
import Foundation

/// AOM's own accesses while a part of the window shows them. 9.2 (re-review
/// 15-18): Today, the sidebar's badge and the Automation page each asked macOS
/// on a clock of their own; they share one now, and it stops with the last one
/// that can be seen.
@MainActor
final class AOMAccessWatch: ObservableObject {
    static let shared = AOMAccessWatch(screen: .shared)

    struct Entry: Equatable, Sendable {
        let permission: AOMPermission
        let status: AOMPermissionStatus
        var isMissing: Bool { status == .denied || status == .notDetermined }
    }

    /// The accesses AOM needs, in the order the Permissions page lists them;
    /// empty until they were asked for once.
    @Published private(set) var entries: [Entry] = []
    var missing: [AOMPermission] { entries.filter(\.isMissing).map(\.permission) }
    /// What stops automations: Accessibility, then Input Monitoring.
    var blocking: AOMPermission? { missing.first { $0 == .accessibility || $0 == .inputMonitoring } }

    nonisolated static let interval: TimeInterval = 5
    private let interval: TimeInterval
    private let ask: @Sendable () -> [Entry]
    private let screen: AOMScreenUse
    private var screenUse: AnyCancellable?
    private var followers = 0
    private var clock: Task<Void, Never>?

    init(screen: AOMScreenUse, interval: TimeInterval = AOMAccessWatch.interval, ask: @escaping @Sendable () -> [Entry] = AOMAccessWatch.askSystem) {
        self.screen = screen
        self.interval = interval
        self.ask = ask
    }

    nonisolated static func askSystem() -> [Entry] {
        AOMPermission.required.map { Entry(permission: $0, status: AOMPermissionCache.read($0)) }
    }

    /// Keeps `entries` up to date until the calling task is cancelled; a view
    /// awaits it in its `aomVisibleTask`.
    func follow() async {
        guard !Task.isCancelled else { return }
        followers += 1
        if followers == 1 {
            screenUse = screen.$isInUse.removeDuplicates().sink { [weak self] active in
                if active { self?.start(active: active) } else { self?.stop() }
            }
        }
        // A cancelled sleep ends at once.
        while !Task.isCancelled { try? await Task.sleep(for: .seconds(86_400)) }
        followers -= 1
        if followers == 0 { screenUse = nil; stop() }
    }

    private func stop() {
        // TCC IPC runs on a detached task and may not observe cancellation
        // until the current call returns. Keep the slot occupied meanwhile.
        clock?.cancel()
    }

    private func finished() {
        clock = nil
        start(active: screen.isInUse)
    }

    private func take(_ found: [Entry]) {
        if entries != found { entries = found }
    }

    private func start(active: Bool) {
        // @Published emits before assigning its property; use the delivered
        // value on the notification path, not the old screen.isInUse getter.
        guard clock == nil, followers > 0, active else { return }
        let interval = interval, ask = ask
        clock = Task { [weak self] in
            defer { self?.finished() }
            while !Task.isCancelled {
                let found = await Task.detached(priority: .utility) { ask() }.value
                guard !Task.isCancelled else { return }
                self?.take(found)
                do { try await Task.sleep(for: .seconds(interval), tolerance: .seconds(interval / 10)) } catch { return }
            }
        }
    }
}
