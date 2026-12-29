import AOMCore
import AppKit
import Foundation

/// AOM's own accesses while a part of the window shows them. 9.2 (re-review
/// 15-18): Today, the sidebar's badge and the Automation page each asked macOS
/// on a clock of their own; they share one now, and it stops with the last one
/// that can be seen.
@MainActor
final class AOMAccessWatch: ObservableObject {
    static let shared = AOMAccessWatch()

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
    private var followers = 0
    private var clock: Task<Void, Never>?

    init(interval: TimeInterval = AOMAccessWatch.interval, ask: @escaping @Sendable () -> [Entry] = AOMAccessWatch.askSystem) {
        self.interval = interval
        self.ask = ask
    }

    nonisolated static func askSystem() -> [Entry] {
        AOMPermission.required.map { Entry(permission: $0, status: AOMPermissionCache.read($0)) }
    }

    /// Keeps `entries` up to date until the calling task is cancelled; a view
    /// awaits it in its `aomVisibleTask`.
    func follow() async {
        followers += 1
        if clock == nil { start() }
        // A cancelled sleep ends at once.
        while !Task.isCancelled { try? await Task.sleep(for: .seconds(86_400)) }
        followers -= 1
        if followers == 0 { clock?.cancel(); clock = nil }
    }

    private func take(_ found: [Entry]) {
        if entries != found { entries = found }
    }

    private func start() {
        let interval = interval, ask = ask
        clock = Task { [weak self] in
            while !Task.isCancelled {
                let found = await Task.detached(priority: .utility) { ask() }.value
                guard !Task.isCancelled else { return }
                self?.take(found)
                do { try await Task.sleep(for: .seconds(interval), tolerance: .seconds(interval / 10)) } catch { return }
            }
        }
    }
}
