import Foundation

public enum LogLevel {
    case detect   // gesture detected (blue)
    case fire     // trigger matched & fired (green)
    case action   // action being executed (orange)
    case noMatch  // gesture with no trigger (gray)
    case error    // something went wrong (red)
}

public struct GestureLogEntry: Identifiable {
    public let id = UUID()
    public let timestamp: Date
    public let message: String
    public let level: LogLevel
}

@MainActor
public class GestureLog: ObservableObject {
    /// 7.38: nonisolated, so engine callbacks reach `logFromAnyThread`
    /// without reading a main-actor static; `log` still runs on the main
    /// actor (66 warnings were this one reference).
    public nonisolated static let shared = GestureLog()

    public nonisolated init() {}

    @Published public var entries: [GestureLogEntry] = []

    public func log(_ message: String, level: LogLevel = .detect) {
        let entry = GestureLogEntry(timestamp: Date(), message: message, level: level)
        entries.append(entry)
        if entries.count > 50 {
            entries.removeFirst(entries.count - 50)
        }
    }

    public nonisolated func logFromAnyThread(_ message: String, level: LogLevel = .detect) {
        Task { @MainActor in
            self.log(message, level: level)
        }
    }
}
