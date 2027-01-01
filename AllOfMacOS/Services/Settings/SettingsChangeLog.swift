import AOMCore
import AppKit
import Combine

/// One change of a preference, for "why is this different from yesterday".
struct SettingsChange: Codable, Equatable, Identifiable {
    enum Author: Codable, Equatable {
        case you
        case automation(String?)
        case reset, restore
        /// AOM's own doing, with nobody at its windows.
        case aom

        var title: String {
            switch self {
            case .you: "You"
            case .automation(let name): name.map { "Automation “\($0)”" } ?? "An automation"
            case .reset: "Reset Preferences"
            case .restore: "A restored backup"
            case .aom: "AOM"
            }
        }
    }

    var id = UUID()
    let key: String
    var at: Date
    var author: Author
    /// The value before and after as a property list; nil: not set.
    var old: Data?
    var new: Data?

    var oldOmitted: Bool?
    var newOmitted: Bool?
    var canRestore: Bool { oldOmitted != true && (old == nil || oldValue != nil) }

    static func record(key: String, author: Author, old: Any?, new: Any?) -> Self {
        let before = data(old), after = data(new)
        return Self(key: key, at: Date(), author: author, old: before, new: after,
                    oldOmitted: old != nil && before == nil, newOmitted: new != nil && after == nil)
    }

    var oldValue: Any? { Self.value(old) }
    var newValue: Any? { Self.value(new) }

    /// A long value (a theme, a table of keys) isn't kept twice.
    static let longest = 4_096

    static func data(_ value: Any?) -> Data? {
        guard let value, let data = try? PropertyListSerialization.data(fromPropertyList: [value], format: .binary, options: 0),
              data.count <= longest else { return nil }
        return data
    }

    private static func value(_ data: Data?) -> Any? {
        data.flatMap { try? PropertyListSerialization.propertyList(from: $0, options: [], format: nil) as? [Any] }?.first
    }
}

/// The last hundred changes of preferences and who made each. It listens; no
/// timer runs, and it is written once after a change.
@MainActor
final class SettingsChangeLog: ObservableObject {
    static let shared = SettingsChangeLog(file: AOMSupportDirectory.file("Settings/changes.json"))
    static let kept = 100
    /// A slider's steps are one change, and so is a switch flipped twice.
    static let oneChange: TimeInterval = 60

    /// The newest first.
    @Published private(set) var changes: [SettingsChange] = []

    @Published private(set) var saveProblem: String?
    var reportFailure: (String) -> Void = { detail in
        GestureHUD.shared.show(title: "Settings History Not Saved", detail: detail, kind: .failure)
    }

    private let file: URL?
    private var known: [String: Any] = [:]
    private var watching: [AnyCancellable] = []
    private var looking: Task<Void, Never>?
    private var next: SettingsChange.Author?
    private var lastRun: (name: String?, at: Date)?

    init(file: URL?) { self.file = file }

    /// From here on. `name`: what an automation is called.
    func start(name: @escaping @MainActor (UUID) -> String?) {
        guard watching.isEmpty, !PresetManager.isRunningTests, !PresetManager.isUIPreview else { return }
        preload()
        known = SettingDefaults.saved()
        let center = NotificationCenter.default
        watching = [
            center.publisher(for: NSApplication.willTerminateNotification).sink { [weak self] _ in
                MainActor.assumeIsolated {
                    self?.looking?.cancel()
                    self?.look()
                    self?.finishWrites()
                }
            },
            center.publisher(for: .aomSettingChanged).merge(with: center.publisher(for: UserDefaults.didChangeNotification))
                .receive(on: DispatchQueue.main)
                .sink { [weak self] _ in MainActor.assumeIsolated { self?.lookSoon() } },
            AutomationRuns.shared.changed.sink { [weak self] trigger in
                MainActor.assumeIsolated {
                    guard let run = AutomationRuns.shared.runs(of: trigger).first, !run.isMiss else { return }
                    self?.lastRun = (name(trigger), Date())
                }
            }
        ]
    }

    /// Who makes the changes that follow at once.
    func by(_ author: SettingsChange.Author) {
        if !watching.isEmpty { look() }
        next = author
    }

    /// Once for all that is written in half a second.
    private func lookSoon() {
        guard looking == nil else { return }
        looking = Task { [weak self] in
            try? await Task.sleep(for: .seconds(0.6))
            guard !Task.isCancelled else { return }
            self?.looking = nil
            self?.look()
        }
    }

    private func look() {
        let now = SettingDefaults.saved()
        let author = next ?? Self.author(run: lastRun, now: Date(), isInFront: NSApp.isActive || NSApp.keyWindow != nil)
        let found = Self.differences(known, now)
        known = now
        // Also when nothing changed: whoever wrote what was there already
        // isn't who changes something later.
        next = nil
        guard !found.isEmpty else { return }
        note(found.map { SettingsChange.record(key: $0.key, author: author, old: $0.old, new: $0.new) })
    }

    /// Pure: an automation that ran a moment ago, else whoever is at AOM's windows.
    static func author(run: (name: String?, at: Date)?, now: Date, isInFront: Bool) -> SettingsChange.Author {
        if let run, now.timeIntervalSince(run.at) < 3 { return .automation(run.name) }
        return isInFront ? .you : .aom
    }

    /// Pure: what differs, in the order of the names.
    static func differences(_ before: [String: Any], _ after: [String: Any]) -> [(key: String, old: Any?, new: Any?)] {
        Set(before.keys).union(after.keys).sorted().compactMap { key in
            let old = before[key], new = after[key]
            if let old = old as? NSObject, let new = new as? NSObject, old.isEqual(new) { return nil }
            return (key, old, new)
        }
    }

    /// Pure: the list with `new` at its head. Changes of one value by the same
    /// hand within a minute are one, and none if it ends where it began.
    static func adding(_ new: [SettingsChange], to list: [SettingsChange]) -> [SettingsChange] {
        var list = list
        for change in new {
            var change = change
            if let index = list.firstIndex(where: { $0.key == change.key }), list[index].author == change.author,
               change.at.timeIntervalSince(list[index].at) < oneChange {
                change.old = list[index].old
                change.oldOmitted = list[index].oldOmitted
                list.remove(at: index)
                if change.oldOmitted != true && change.newOmitted != true && change.old == change.new { continue }
            }
            list.insert(change, at: 0)
        }
        return Array(list.prefix(kept))
    }

    func note(_ new: [SettingsChange]) {
        loadIfNeeded()
        changes = Self.adding(new, to: changes)
        save()
    }

    func clear() {
        loadIfNeeded()
        changes = []
        save()
    }

    private var loaded = false
    private var blocked = false

    // Speculative reads must never move a damaged file: an early edit or
    // clear still owns the checked read and may already have saved a new one.
    private var preloadID: UUID?

    @discardableResult
    func preload(read: @escaping @Sendable (URL) throws -> Data? = { try AOMCheckedFile.readIfPresent($0) }) -> Task<Void, Never>? {
        guard !loaded, preloadID == nil, let file else { return nil }
        let id = UUID()
        preloadID = id
        let pending = Task.detached(priority: .utility) { () -> [SettingsChange]? in
            do {
                guard let data = try read(file) else { return [] }
                return try JSONDecoder().decode([SettingsChange].self, from: data)
            } catch { return nil }
        }
        return Task { [weak self] in
            let kept = await pending.value
            guard let self, preloadID == id else { return }
            preloadID = nil
            guard let kept else { loadIfNeeded(); return }
            loaded = true
            if !kept.isEmpty { changes = kept }
        }
    }

    private func loadIfNeeded() {
        preloadID = nil
        guard !loaded, let file else { return }
        loaded = true
        let result = AOMCheckedFile.load(file, owner: "Settings History") { try JSONDecoder().decode([SettingsChange].self, from: $0) }
        if let kept = result.value {
            changes = changes.isEmpty ? kept : Self.adding(Array(changes.reversed()), to: kept)
        }
        if let problem = result.problem("Settings History"), problem.blocksSaving {
            // A file in place of the directory is a retryable write failure.
            // Re-read before the next edit in case the repaired folder has history.
            if AOMCheckedFile.parentIsRegularFile(file) {
                loaded = false
                return
            }
            blocked = true
            saveProblem = problem.detail
            reportFailure(problem.detail)
        }
    }

    func finishWrites() { Self.writing.sync {} }

    private static let writing = DispatchQueue(label: "com.kyw.allofmacos.settings-changes", qos: .utility)

    private func save() {
        guard !blocked else { return }
        // Never write a snapshot taken before we could check the destination.
        let changes = changes, file = loaded ? self.file : nil
        // 9.6.2: in their order; a slow one came back over a cleared list.
        Self.writing.async { [weak self] in
            let problem: String?
            do {
                guard let file else { throw CocoaError(.fileWriteUnknown) }
                let data = try JSONEncoder().encode(changes)
                try FileManager.default.createDirectory(at: file.deletingLastPathComponent(), withIntermediateDirectories: true)
                try data.write(to: file, options: .atomic)
                try FileManager.default.setAttributes([.posixPermissions: 0o600], ofItemAtPath: file.path)
                problem = nil
            } catch {
                problem = changes.isEmpty ? "The history couldn't be cleared on disk. Check storage and try again."
                    : "Recent changes may be missing from history after you quit. Check available space and permissions."
            }
            AOMMain.async { [weak self] in
                guard let self, self.saveProblem != problem else { return }
                self.saveProblem = problem
                if let problem { self.reportFailure(problem) }
            }
        }
    }

#if DEBUG || AOM_INTERNAL_PREVIEWS
    func showPreview(_ changes: [SettingsChange]) { self.changes = changes }
#endif
}
