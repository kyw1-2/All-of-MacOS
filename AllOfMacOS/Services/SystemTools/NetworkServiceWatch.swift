import Foundation
import SystemConfiguration

/// Tells when a network service of this Mac comes, goes or changes, from
/// macOS's own store: a VPN that connects or disconnects changes its entry
/// there. Told on the main thread, for as long as it is kept.
final class NetworkServiceWatch {
    static let keys = ["State:/Network/Service/.*", "Setup:/Network/Service/[^/]+"]
    private let told: () -> Void
    private var store: SCDynamicStore?

    init?(told: @escaping () -> Void) {
        self.told = told
        var context = SCDynamicStoreContext(version: 0, info: Unmanaged.passUnretained(self).toOpaque(),
                                            retain: nil, release: nil, copyDescription: nil)
        let made = SCDynamicStoreCreate(kCFAllocatorDefault, "All of MacOS" as CFString, { _, _, info in
            guard let info else { return }
            Unmanaged<NetworkServiceWatch>.fromOpaque(info).takeUnretainedValue().told()
        }, &context)
        guard let live = made, SCDynamicStoreSetNotificationKeys(live, nil, Self.keys as CFArray),
              SCDynamicStoreSetDispatchQueue(live, DispatchQueue.main) else { return nil }
        store = live
    }

    /// Ends it. Call on the main thread, where it tells.
    func stop() {
        guard let store else { return }
        SCDynamicStoreSetDispatchQueue(store, nil)
        self.store = nil
    }

    deinit { stop() }
}
