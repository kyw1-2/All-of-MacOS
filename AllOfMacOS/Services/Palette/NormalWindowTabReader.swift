import AOMCore
import AppKit

/// 9.8: tabs of windows that are surely not private. A window's mode is asked
/// before anything in it.
enum NormalWindowTabReader {
    struct Read: Equatable, Sendable {
        var tabs: [OpenTab] = []
        /// Normal windows read whole.
        var windows = 0
        /// Windows whose tabs couldn't be read; private ones aren't counted.
        var failedWindows = 0
        /// Words for the person: "Chrome: allow AOM in System Settings › …".
        var problems: [String] = []
        /// macOS refused control of a browser.
        var isRefused = false
    }

    enum Shown: Equatable, Sendable {
        case shown
        /// Moved, closed or on another page now: read again.
        case changed
        case failed(String)
    }

    /// The names of the running browsers that can be read this way.
    @MainActor static func running() -> [String] { [] }

    /// Once, when the person asks.
    static func read() async -> Read { Read() }

    static func show(_ tab: OpenTab) async -> Shown { .changed }

    /// The front window's active tab, for Copy with Source; nil when private or unsure.
    static func active(in bundleID: String) async -> OpenTab? { nil }
}
