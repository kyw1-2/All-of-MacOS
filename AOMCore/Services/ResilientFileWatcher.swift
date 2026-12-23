import Foundation
import Darwin

/// Watches the target inode and its parent. The parent event re-arms a replaced
/// inode. Polling checks every 30 s while the parent is armed, and backs off
/// from 1 s to 30 s while the parent watch is unavailable (8.19).
/// All callbacks run on main, and stop cancels every source before release.
///
/// 9.2 (re-review 11-21): a change is the file being another one, another size
/// or written anew, and is told once writing rests. A new permission or tag
/// counted too, and a log being written was told of four times a second.
public final class ResilientFileWatcher {
    private let path: String
    private let onChange: () -> Void
    private var fileSource: DispatchSourceFileSystemObject?
    private var parentSource: DispatchSourceFileSystemObject?
    private var timer: Timer?
    private var signature: Signature?
    private var active = false
    /// A change waits for half a second without another one; a file written to
    /// all the time is told of every five seconds.
    static let settle: TimeInterval = 0.5
    static let longestWait: TimeInterval = 5
    private var firstChange: TimeInterval?
    private var lastChange: TimeInterval = 0
    private var telling: DispatchWorkItem?
    private struct Signature: Equatable {
        var inode: UInt64
        var size: UInt64
        var modified: Double
    }
    public init(path: String, onChange: @escaping () -> Void) { self.path = path; self.onChange = onChange }
    public func start() {
        stop(); active = true; missedChecks = 0; signature = currentSignature(); armFile(); armParent()
        updatePollingTimer()
    }
    public func stop() {
        active = false; timer?.invalidate(); timer = nil
        telling?.cancel(); telling = nil; firstChange = nil
        fileSource?.cancel(); fileSource = nil; parentSource?.cancel(); parentSource = nil
    }
    deinit { stop() }
    private var missedChecks = 0
    private func updatePollingTimer() {
        guard active else { return }
        missedChecks = parentSource == nil ? missedChecks + 1 : 0
        let interval = FileWatcherPolling.interval(fileArmed: fileSource != nil, parentArmed: parentSource != nil,
                                                   missedChecks: missedChecks - 1)
        guard timer?.timeInterval != interval else { return }
        timer?.invalidate()
        let timer = Timer(timeInterval: interval, repeats: true) { [weak self] _ in self?.reconcile() }
        timer.tolerance = interval * 0.2
        self.timer = timer
        RunLoop.main.add(timer, forMode: .common)
    }
    private func currentSignature() -> Signature? {
        guard let attributes = try? FileManager.default.attributesOfItem(atPath: path),
              let inode = attributes[.systemFileNumber] as? NSNumber,
              let size = attributes[.size] as? NSNumber,
              let date = attributes[.modificationDate] as? Date else { return nil }
        return Signature(inode: inode.uint64Value, size: size.uint64Value, modified: date.timeIntervalSince1970)
    }
    private func source(_ watched: String, handler: @escaping (DispatchSourceFileSystemObject) -> Void) -> DispatchSourceFileSystemObject? {
        let fd = open(watched, O_EVTONLY)
        guard fd >= 0 else { return nil }
        let source = DispatchSource.makeFileSystemObjectSource(fileDescriptor: fd,
            eventMask: [.write, .extend, .attrib, .delete, .rename, .link], queue: .main)
        source.setEventHandler { [weak source] in if let source { handler(source) } }
        source.setCancelHandler { close(fd) }; source.resume(); return source
    }
    private func armFile() {
        guard active, fileSource == nil else { return }
        fileSource = source(path) { [weak self] source in
            guard let self, self.active else { return }
            if !source.data.isDisjoint(with: [.delete, .rename]) {
                self.fileSource?.cancel(); self.fileSource = nil
            }
            self.look(); self.armFile(); self.updatePollingTimer()
        }
    }
    private func armParent() {
        guard active, parentSource == nil else { return }
        parentSource = source((path as NSString).deletingLastPathComponent) { [weak self] source in
            guard let self, self.active else { return }
            if !source.data.isDisjoint(with: [.delete, .rename]) { self.parentSource?.cancel(); self.parentSource = nil }
            self.reconcile()
        }
    }
    private func reconcile() {
        guard active else { return }
        let inode = signature?.inode
        if look(), signature?.inode != inode { fileSource?.cancel(); fileSource = nil }
        armFile(); armParent(); updatePollingTimer()
    }

    /// True when the file isn't what it was.
    @discardableResult private func look() -> Bool {
        let next = currentSignature()
        guard next != signature else { return false }
        signature = next
        lastChange = ProcessInfo.processInfo.systemUptime
        if firstChange == nil {
            firstChange = lastChange
            tell(after: Self.settle)
        }
        return true
    }

    private func tell(after delay: TimeInterval) {
        let work = DispatchWorkItem { [weak self] in
            guard let self, self.active, let first = self.firstChange else { return }
            if let rest = Self.wait(first: first, last: self.lastChange, now: ProcessInfo.processInfo.systemUptime) {
                self.tell(after: rest)
            } else {
                self.telling = nil
                self.firstChange = nil
                self.onChange()
            }
        }
        telling = work
        DispatchQueue.main.asyncAfter(deadline: .now() + delay, execute: work)
    }

    /// Pure: how much longer a change waits; nil when it is told now.
    static func wait(first: TimeInterval, last: TimeInterval, now: TimeInterval) -> TimeInterval? {
        let rest = min(last + settle, first + longestWait) - now
        return rest > 0.005 ? rest : nil
    }
}
