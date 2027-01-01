import AOMCore
import AppKit
import os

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
    private var savesBlocked = false

    init(url: URL) {
        self.url = url
    }

    func start(now: Date = Date()) {
        guard observers.isEmpty, !PresetManager.isUIPreview else { return }
        let restored = AOMCheckedFile.load(url, owner: "Recap") { try JSONDecoder().decode(AOMRestLog.self, from: $0) }
        savesBlocked = restored.problem("Rest history")?.blocksSaving == true
        if savesBlocked { AOMApp.log("recap").error("Rest history is unreadable; leaving it untouched") }
        if let kept = restored.value { log = kept }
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
        guard !savesBlocked else { return }
        do {
            try FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
            try JSONEncoder().encode(log).write(to: url, options: .atomic)
        } catch { AOMApp.log("recap").error("Couldn't save rest history: \(error.localizedDescription)") }
    }
}
