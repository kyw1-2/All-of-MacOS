import AOMCore
import AppKit

/// Keeps `AOMRestLog`: one short write as the Mac falls asleep or wakes, and
/// as AOM quits or starts. Nothing in between.
@MainActor
final class AOMRestLogger {
    static let shared = AOMRestLogger(url: AOMSupportDirectory.file("Insights/rest.json"))

    private let url: URL
    private(set) var log = AOMRestLog()
    /// Told apart by Recap, which draws the week again when it changes.
    private(set) var revision = 0
    private var observers: [NSObjectProtocol] = []

    init(url: URL) {
        self.url = url
    }

    func start(now: Date = Date()) {
        guard observers.isEmpty, !PresetManager.isUIPreview else { return }
        if let data = try? Data(contentsOf: url), let kept = try? JSONDecoder().decode(AOMRestLog.self, from: data) { log = kept }
        change { $0.end(now) }
        let center = NSWorkspace.shared.notificationCenter
        observers = [
            center.addObserver(forName: NSWorkspace.willSleepNotification, object: nil, queue: .main) { [weak self] _ in
                MainActor.assumeIsolated { self?.change { $0.begin(Date()) } }
            },
            center.addObserver(forName: NSWorkspace.didWakeNotification, object: nil, queue: .main) { [weak self] _ in
                MainActor.assumeIsolated { self?.change { $0.end(Date()) } }
            }
        ]
    }

    /// AOM quits: from here on nothing runs.
    func stop(now: Date = Date()) {
        guard !observers.isEmpty else { return }
        observers.forEach(NSWorkspace.shared.notificationCenter.removeObserver)
        observers = []
        change { $0.begin(now) }
    }

    private func change(_ work: (inout AOMRestLog) -> Void) {
        let before = log
        work(&log)
        guard log != before else { return }
        revision += 1
        try? FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
        if let data = try? JSONEncoder().encode(log) { try? data.write(to: url, options: .atomic) }
    }
}
