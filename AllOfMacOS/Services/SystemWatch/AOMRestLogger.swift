import AOMCore
import AppKit
import os

/// Keeps `AOMRestLog`: one short write as the Mac falls asleep or wakes, and
/// as AOM quits or starts. Nothing in between.
@MainActor
final class AOMRestLogger {
    static let shared = AOMRestLogger(url: AOMSupportDirectory.file("Insights/rest.json"))

    private let url: URL
    private var startedAt: Date?
    private var history = AOMRestLog()
    var log: AOMRestLog { finishStart(); return history }
    /// Told apart by Recap, which draws the week again when it changes.
    private var changes = 0
    var revision: Int { finishStart(); return changes }
    private var observers: [NSObjectProtocol] = []
    private var savesBlocked = false

    init(url: URL) {
        self.url = url
    }

    func start(now: Date = Date()) {
        guard observers.isEmpty, !PresetManager.isUIPreview else { return }
        startedAt = now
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

    /// Listen immediately, but read after window registration unless Recap,
    /// sleep or quit needs the history first. Close the rest at launch time.
    func finishStart() {
        guard let startedAt else { return }
        self.startedAt = nil
        let restored = AOMCheckedFile.load(url, owner: "Recap") { try JSONDecoder().decode(AOMRestLog.self, from: $0) }
        savesBlocked = restored.problem("Rest history")?.blocksSaving == true
        if savesBlocked { AOMApp.log("recap").error("Rest history is unreadable; leaving it untouched") }
        if let kept = restored.value { history = kept }
        record { $0.end(startedAt) }
    }

    /// AOM quits: from here on nothing runs.
    func stop(now: Date = Date()) {
        guard !observers.isEmpty else { return }
        observers.forEach(NSWorkspace.shared.notificationCenter.removeObserver)
        observers = []
        change { $0.begin(now) }
    }

    private func change(_ work: (inout AOMRestLog) -> Void) {
        finishStart()
        record(work)
    }

    private func record(_ work: (inout AOMRestLog) -> Void) {
        let before = history
        work(&history)
        guard history != before else { return }
        changes += 1
        guard !savesBlocked else { return }
        do {
            try FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
            try JSONEncoder().encode(history).write(to: url, options: .atomic)
        } catch { AOMApp.log("recap").error("Couldn't save rest history: \(error.localizedDescription)") }
    }
}
