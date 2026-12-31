import AOMCore
import AppKit
import Combine
import OSLog

/// What a menu bar script printed, in the format SwiftBar and xbar plugins
/// use: the first line is the title and the lines after the first `---` the
/// menu. `--` in front nests a line one submenu deeper, `-----` is a
/// separator inside one, and `| key=value …` after the text sets options.
struct MenuBarScriptOutput: Equatable {
    struct Line: Equatable {
        var text: String
        var depth = 0
        var params: [String: String] = [:]
        var isSeparator = false
    }

    var title: Line?
    var items: [Line] = []

    /// Pure. At most 500 lines are read.
    static func parse(_ output: String) -> MenuBarScriptOutput {
        var result = MenuBarScriptOutput()
        var inMenu = false
        for raw in output.split(separator: "\n", omittingEmptySubsequences: false).prefix(500) {
            var body = Substring(raw.trimmingCharacters(in: .whitespacesAndNewlines))
            var depth = 0
            while body.hasPrefix("--"), body != "---" { body = body.dropFirst(2); depth += 1 }
            if body == "---" {
                if depth == 0, !inMenu { inMenu = true } else if inMenu { result.items.append(Line(text: "", depth: depth, isSeparator: true)) }
                continue
            }
            let parts = body.split(separator: "|", maxSplits: 1, omittingEmptySubsequences: false)
            let line = Line(text: parts.first.map { $0.trimmingCharacters(in: .whitespaces) } ?? "", depth: depth,
                            params: parts.count > 1 ? params(String(parts[1])) : [:])
            guard !line.text.isEmpty || !line.params.isEmpty else { continue }
            if inMenu { result.items.append(line) } else if result.title == nil { result.title = line }
        }
        return result
    }

    /// Keep the comparison unambiguous even when plugin output contains
    /// control characters, and distinguish no error from an empty error.
    struct Signature: Equatable {
        let stdout: String
        let failure: String?
        let dark: Bool
    }

    static func signature(stdout: String, failure: String?, dark: Bool) -> Signature {
        Signature(stdout: stdout, failure: failure, dark: dark)
    }

    /// Pure: `key=value` pairs; a value in single or double quotes may hold spaces.
    static func params(_ text: String) -> [String: String] {
        var result: [String: String] = [:]
        var rest = Substring(text)
        while true {
            rest = rest.drop { $0 == " " || $0 == "\t" }
            guard let equals = rest.firstIndex(of: "=") else { break }
            let key = rest[..<equals].trimmingCharacters(in: .whitespaces).lowercased()
            rest = rest[rest.index(after: equals)...]
            let value: Substring
            if let quote = rest.first, quote == "\"" || quote == "'" {
                let inner = rest.dropFirst()
                let end = inner.firstIndex(of: quote) ?? inner.endIndex
                value = inner[..<end]
                rest = end < inner.endIndex ? inner[inner.index(after: end)...] : inner[end...]
            } else {
                let end = rest.firstIndex { $0 == " " || $0 == "\t" } ?? rest.endIndex
                value = rest[..<end]
                rest = rest[end...]
            }
            if !key.isEmpty, !key.contains(" ") { result[key] = String(value) }
        }
        return result
    }
}

/// AOM accepts the SwiftBar tag and delimiter, but publishes only complete
/// frames: terminate each update with `~~~`. A successful EOF can end a tail.
struct MenuBarStreamBuffer: Equatable {
    static let separator = "~~~"
    static let lineLimit = 500
    static let byteLimit = 256 * 1024
    private(set) var lines: [String] = []
    private(set) var bytes = 0

    var content: String { lines.joined(separator: "\n") }

    @discardableResult
    mutating func append(_ line: String) -> Bool {
        let cost = line.utf8.count + (lines.isEmpty ? 0 : 1)
        guard lines.count < Self.lineLimit, bytes + cost <= Self.byteLimit else { return false }
        lines.append(line)
        bytes += cost
        return true
    }

    static func isStreamable(header: String) -> Bool {
        header.range(of: "<swiftbar.type>streamable</swiftbar.type>", options: .caseInsensitive) != nil
    }
}

/// Keep only one candidate frame and the newest complete frame waiting to
/// draw. After losing any of a frame, discard it rather than publish actions
/// from a partial menu. The pipe never queues one main-thread task per line.
final class MenuBarStreamInbox: @unchecked Sendable {
    enum Limit: String, Sendable { case frame, stdoutLine, stderrLine, diagnosticCapture }

    static let captureLimit = 64 * 1024
    static let lineLimit = 64 * 1024
    private static let log = Logger(subsystem: "com.kyw.allofmacos", category: "menuBarScripts")
    private let onWarning: @Sendable (Limit) -> Void
    private let lock = NSLock()
    private var partial = MenuBarStreamBuffer()
    private var latest: MenuBarStreamBuffer?
    private var frameRejected = false
    private var warned = false
    private var scheduled = false
    private var closed = false
    private var drawnAt: TimeInterval = -.infinity

    /// The words in the menu bar change four times a second at most.
    static let pace: TimeInterval = 0.25

    init(onWarning: @escaping @Sendable (Limit) -> Void = { MenuBarStreamInbox.logLimit($0) }) {
        self.onWarning = onWarning
    }

    static func logLimit(_ reason: Limit) {
        log.warning("Menu bar stream output limited: reason=\(reason.rawValue, privacy: .public) frameBytes=\(MenuBarStreamBuffer.byteLimit, privacy: .public) frameLines=\(MenuBarStreamBuffer.lineLimit, privacy: .public) lineBytes=\(lineLimit, privacy: .public) retainedStderrBytes=\(captureLimit, privacy: .public)")
    }

    func receive(_ line: String) -> Bool {
        lock.lock()
        var warning: Limit?
        defer { lock.unlock(); if let warning { onWarning(warning) } }
        guard !closed else { return false }
        if line.trimmingCharacters(in: .whitespaces) == MenuBarStreamBuffer.separator {
            defer { partial = MenuBarStreamBuffer(); frameRejected = false }
            guard !frameRejected else { return false }
            latest = partial
            guard !scheduled else { return false }
            scheduled = true
            return true
        }
        if !frameRejected, !partial.append(line) { warning = recordLimit(.frame) }
        return false
    }

    func limit(_ reason: Limit) {
        lock.lock()
        let warning = closed ? nil : recordLimit(reason)
        lock.unlock()
        if let warning { onWarning(warning) }
    }

    // Call with the inbox lock held. A diagnostic-only loss does not taint stdout.
    private func recordLimit(_ reason: Limit) -> Limit? {
        if reason == .stdoutLine || reason == .frame {
            frameRejected = true
            partial = MenuBarStreamBuffer()
        }
        guard !warned else { return nil }
        warned = true
        return reason
    }

    /// How long the frame that just came waits to be drawn.
    var wait: TimeInterval {
        lock.lock()
        defer { lock.unlock() }
        return max(0.05, drawnAt + Self.pace - ProcessInfo.processInfo.systemUptime)
    }

    func drain(screenInUse: Bool = true) -> MenuBarStreamBuffer? {
        lock.lock()
        defer { lock.unlock() }
        // Leave scheduled set while away. The pipe keeps draining, but
        // replaces the pending frame without waking main for every update.
        guard screenInUse else { return nil }
        scheduled = false
        drawnAt = ProcessInfo.processInfo.systemUptime
        let next = latest
        latest = nil
        return next
    }

    func finish(completeTail: Bool = false) -> MenuBarStreamBuffer? {
        lock.lock()
        defer { lock.unlock() }
        guard !closed else { return nil }
        closed = true
        let hasTail = partial.lines.contains { !$0.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty }
        let last = completeTail && !frameRejected && hasTail ? partial : latest
        partial = MenuBarStreamBuffer()
        latest = nil
        return last
    }
}

/// One retirement per running command; repeated Refresh replaces the
/// pending request, while revocation supersedes any queued restart.
struct MenuBarStreamRetirement<Request> {
    private(set) var isRetiring = false
    private(set) var next: Request?

    mutating func request(_ restart: Request?) -> Bool {
        next = restart
        guard !isRetiring else { return false }
        isRetiring = true
        return true
    }
}

/// 7.61 (SwiftBar and xbar, from the Oracle review of 40 reference apps): a
/// script in the Menu Bar Scripts folder becomes a menu bar item. It is named
/// as their plugins are — `cpu.10s.sh` runs every ten seconds (ms, s, m, h,
/// d), `notes.sh` when it loads and on Refresh — so theirs run here. Nothing
/// runs until approved in Menu Bar › Scripts, and an edited file waits for a
/// new approval (the launcher's Script Commands rule). Off, it costs nothing.
@MainActor
final class MenuBarScripts: NSObject, ObservableObject {
    static let shared = MenuBarScripts()
    static let enabledKey = "AOMMenuBarScriptsEnabled"
    static let trustKey = "AOMMenuBarScriptsTrusted"
    static var folder: URL { AOMSupportDirectory.folder("Menu Bar Scripts") }

    struct Script: Identifiable, Equatable {
        let url: URL
        let name: String
        /// Seconds between runs; nil runs on load and on Refresh only.
        let interval: TimeInterval?
        /// 8.0.2: runs until stopped and redraws on each `~~~` block; ignores `interval`.
        var isStreamable = false
        var id: String { url.path }
        // An old interval approval did not authorize a seven-day process.
        var streamingApprovalKey: String { "streamable:" + id }
        var approvalKey: String { isStreamable ? streamingApprovalKey : id }
    }

    struct Approval {
        let script: Script
        let fingerprint: String
    }

    enum Status: Equatable {
        case needsApproval, changed, running, shown, finished, failed(String)
    }

    @Published private(set) var scripts: [Script] = []
    @Published private(set) var statuses: [String: Status] = [:]

    /// A script's item and its latest menu, which is made when it opens; on
    /// macOS 27 the press opens it (a permanent `item.menu` there doesn't
    /// close on a second press).
    @MainActor private struct Shown {
        let item: NSStatusItem
        var menu = NSMenu()
        let presenter = StatusMenuPresenter()
        /// 8.0.2: what the item shows now (`MenuBarScriptOutput.signature`).
        var signature: MenuBarScriptOutput.Signature?
        var menuRevision = UUID()
    }

    private var shown: [String: Shown] = [:]
    private var timers: [String: Timer] = [:]
    private var lastRun: [String: Date] = [:]
    private var screenUse: AnyCancellable?
    private var screenInUse = true
    private var deferredRuns = Set<String>()
    private var inFlight: Set<String> = []
    /// The runs under way, ended when their script is switched off (9.6.2).
    private var runs: [String: StreamingCommand] = [:]
    private var ending: Set<String> = []
    private var afterIntervalRun: [String: Script] = [:]
    @MainActor private final class LiveScript {
        let script: Script
        let command: StreamingCommand
        let inbox: MenuBarStreamInbox
        var watcher: DispatchSourceFileSystemObject?
        var retirement = MenuBarStreamRetirement<Script>()

        init(script: Script, command: StreamingCommand, inbox: MenuBarStreamInbox) {
            self.script = script
            self.command = command
            self.inbox = inbox
        }

        func cancelWatch() {
            watcher?.cancel()
            watcher = nil
        }
    }

    private var streams: [String: LiveScript] = [:]
    /// Do not relaunch an exited/failed revision on an unrelated folder change.
    private var attemptedStreams: [String: String] = [:]
    /// A streamable script runs at most this long before Refresh starts it again.
    static let streamTimeout: TimeInterval = 7 * 86_400
    private var watcher: DispatchSourceFileSystemObject?
    private var themeObserver: NSObjectProtocol?

    var isEnabled: Bool { UserDefaults.standard.bool(forKey: Self.enabledKey) }

    func setEnabled(_ on: Bool) {
        UserDefaults.standard.set(on, forKey: Self.enabledKey)
        objectWillChange.send()
        refresh()
    }

    /// At launch, and when the switch, the folder or an approval changes.
    func refresh() {
        guard isEnabled, !AOMSupportDirectory.isRunningTests else { stop(); return }
        watch()
        if screenUse == nil {
            screenInUse = AOMScreenUse.shared.isInUse
            screenUse = AOMScreenUse.shared.$isInUse.dropFirst().sink { [weak self] in self?.screen(isInUse: $0) }
        }
        let found = Self.scan(Self.folder)
        if found != scripts { scripts = found }
        let recognized = Dictionary(grouping: found, by: \.id)
        for path in Set(shown.keys).union(timers.keys).union(streams.keys).union(attemptedStreams.keys).union(runs.keys).union(deferredRuns) {
            if let candidates = recognized[path], candidates.count == 1, let script = candidates.first, trusted(script) { continue }
            if let previous = streams[path]?.script, !trusted(previous) { revokeChanged(previous) }
            else { remove(path) }
        }
        for script in found {
            guard recognized[script.id]?.count == 1 else {
                setStatus(.failed("Several scripts have the same path identity."), script)
                continue
            }
            guard trusted(script) else {
                if statuses[script.id] != .changed { setStatus(trustStatus(script), script) }
                continue
            }
            guard screenInUse else { continue }
            let deferred = deferredRuns.remove(script.id) != nil
            if script.isStreamable {
                if let approved = trustTable[script.approvalKey], deferred || attemptedStreams[script.id] != approved {
                    run(script)
                }
                continue
            }
            let runNow = deferred || shown[script.id] == nil
            if let interval = script.interval, timers[script.id] == nil {
                let now = Date(), last = runNow ? now : lastRun[script.id, default: now]
                let due = last.addingTimeInterval(interval)
                let timer = Timer(fire: max(due, now), interval: interval, repeats: true) { [weak self] _ in
                    MainActor.assumeIsolated { self?.run(script) }
                }
                timer.tolerance = interval * 0.1
                RunLoop.main.add(timer, forMode: .common)
                timers[script.id] = timer
            }
            if runNow { run(script) }
        }
    }

    /// Nobody sees the menu bar of a locked or dark screen: the timers rest,
    /// and a run that came due meanwhile comes at once.
    private func screen(isInUse: Bool) {
        guard isInUse != screenInUse else { return }
        screenInUse = isInUse
        timers.values.forEach { $0.invalidate() }
        timers = [:]
        if isInUse {
            refresh()
            for session in streams.values { drawStream(session) }
        }
    }

    func approval(for script: Script) -> Approval? {
        guard let fingerprint = PaletteScripts.fingerprint(script.url) else { return nil }
        return Approval(script: script, fingerprint: fingerprint)
    }

    func approve(_ review: Approval) {
        let script = review.script
        guard let now = Contents(script.url), now.fingerprint == review.fingerprint, now.isStreamable == script.isStreamable else {
            revokeChanged(script)
            return
        }
        var table = trustTable
        table[script.approvalKey] = review.fingerprint
        UserDefaults.standard.set(table, forKey: Self.trustKey)
        refresh()
    }

    func revoke(_ script: Script) {
        var table = trustTable
        table[script.id] = nil
        table[script.streamingApprovalKey] = nil
        UserDefaults.standard.set(table, forKey: Self.trustKey)
        remove(script.id)
        setStatus(.needsApproval, script)
    }

    /// Runs `script` now unless a run is under way; its output replaces the item's.
    func run(_ script: Script) {
        guard isEnabled, script.isStreamable || !inFlight.contains(script.id) || ending.contains(script.id) else { return }
        guard screenInUse else { deferredRuns.insert(script.id); return }
        // Do not use a UI fingerprint cache as execution authorization.
        guard let contents = approved(script) else { revokeChanged(script); return }
        if let previous = streams[script.id] {
            // Cancel is asynchronous. Start a replacement only after this
            // exact command reports termination and drains its pipes.
            retire(previous, restart: script)
            return
        }
        if inFlight.contains(script.id) {
            if script.isStreamable || ending.contains(script.id) { afterIntervalRun[script.id] = script }
            return
        }
        if script.isStreamable { startStream(script, contents); return }
        inFlight.insert(script.id)
        lastRun[script.id] = Date()
        if shown[script.id] == nil { setStatus(.running, script) }
        let command = Self.command(script.url, firstLine: contents.firstLine, arguments: [], timeout: 60)
        runs[script.id] = command
        Task { @MainActor in
            let result: StreamingCommand.Result
            do { result = try await command.run(onLine: nil) }
            catch { result = .init(status: -1, stdout: "", stderr: error.localizedDescription, timedOut: false, cancelled: false) }
            self.inFlight.remove(script.id)
            self.runs[script.id] = nil
            let wasEnded = self.ending.remove(script.id) != nil
            if let pending = self.afterIntervalRun.removeValue(forKey: script.id) {
                self.run(pending)
                return
            }
            // Turned off, revoked or edited meanwhile: nothing to show.
            guard !wasEnded, self.isEnabled, self.trusted(script) else { return }
            self.show(script, result: result)
        }
    }

    private func startStream(_ script: Script, _ contents: Contents) {
        guard let fingerprint = trustTable[script.approvalKey] else { return }
        attemptedStreams[script.id] = fingerprint
        let inbox = MenuBarStreamInbox()
        let command = Self.command(script.url, firstLine: contents.firstLine, arguments: [], timeout: Self.streamTimeout,
                                   captureLimit: MenuBarStreamInbox.captureLimit, captureStdout: false,
                                   liveLineLimit: MenuBarStreamInbox.lineLimit, onOutputLimit: { limit in
            switch limit {
            case .capture: inbox.limit(.diagnosticCapture)
            case .line(.stdout): inbox.limit(.stdoutLine)
            case .line(.stderr): inbox.limit(.stderrLine)
            }
        })
        let session = LiveScript(script: script, command: command, inbox: inbox)
        session.watcher = watchStream(session)
        guard session.watcher != nil else {
            setStatus(.failed("Couldn't watch the script for changes."), script)
            return
        }
        guard approved(script) != nil else {
            session.cancelWatch()
            revokeChanged(script)
            return
        }
        streams[script.id] = session
        if shown[script.id] == nil { setStatus(.running, script) }

        Task { @MainActor [weak self, weak session] in
            let result: StreamingCommand.Result
            do {
                result = try await command.run { [weak self, weak session] stream, line in
                    guard stream == .stdout, inbox.receive(line) else { return }
                    DispatchQueue.main.asyncAfter(deadline: .now() + inbox.wait) {
                        MainActor.assumeIsolated {
                            guard let self, let session else { return }
                            self.drawStream(session)
                        }
                    }
                }
            } catch {
                result = .init(status: -1, stdout: "", stderr: error.localizedDescription, timedOut: false, cancelled: false)
            }
            guard let self, let session else { return }
            self.streamEnded(session, result: result)
        }
    }

    private func retire(_ session: LiveScript, restart: Script? = nil) {
        guard session.retirement.request(restart) else { return }
        session.cancelWatch()
        _ = session.inbox.finish()
        session.command.cancel()
    }

    private func drawStream(_ session: LiveScript) {
        let script = session.script
        guard streams[script.id] === session, !session.retirement.isRetiring, isEnabled else { return }
        guard let next = session.inbox.drain(screenInUse: screenInUse) else { return }
        guard trusted(script) else { revokeChanged(script); return }
        showStreamBlock(next, script)
    }

    private func showStreamBlock(_ output: MenuBarStreamBuffer, _ script: Script) {
        let content = output.content
        if content.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
            removeShown(script.id)
            setStatus(.running, script)
        } else {
            show(script, result: .init(status: 0, stdout: content, stderr: "", timedOut: false, cancelled: false))
        }
    }

    private func streamEnded(_ session: LiveScript, result: StreamingCommand.Result) {
        let script = session.script
        guard streams[script.id] === session else { return }
        session.cancelWatch()
        streams[script.id] = nil
        let final = session.inbox.finish(completeTail: result.succeeded && result.stdoutReachedEOF)
        guard isEnabled else { return }
        if let restart = session.retirement.next {
            run(restart)
            return
        }
        guard !session.retirement.isRetiring, !result.cancelled else { return }
        guard approved(script) != nil else { revokeChanged(script); return }
        if result.succeeded {
            // EOF can arrive before the live draw; do not drop its
            // final menu or leave Settings marked Running indefinitely.
            if let final { showStreamBlock(final, script) }
            setStatus(.finished, script)
        } else {
            let reason = result.timedOut ? "Stopped after 7 days. Choose Refresh to start it again." : result.stderr
            show(script, result: .init(status: result.status == 0 ? 1 : result.status, stdout: "",
                                       stderr: reason, timedOut: false, cancelled: false))
        }
    }

    private func revokeChanged(_ script: Script) {
        var table = trustTable
        let wasApproved = table.removeValue(forKey: script.approvalKey) != nil
        if wasApproved { UserDefaults.standard.set(table, forKey: Self.trustKey) }
        remove(script.id)
        setStatus(wasApproved || statuses[script.id] == .changed ? .changed : .needsApproval, script)
    }

    private func watchStream(_ session: LiveScript) -> DispatchSourceFileSystemObject? {
        let fd = open(session.script.url.path, O_EVTONLY | O_CLOEXEC)
        guard fd >= 0 else { return nil }
        let source = DispatchSource.makeFileSystemObjectSource(fileDescriptor: fd,
            eventMask: [.write, .extend, .rename, .delete, .revoke], queue: .main)
        source.setEventHandler { [weak self, weak session] in
            MainActor.assumeIsolated {
                guard let self, let session, !session.retirement.isRetiring, self.streams[session.script.id] === session else { return }
                self.revokeChanged(session.script)
            }
        }
        source.setCancelHandler { close(fd) }
        source.resume()
        return source
    }

    func createExample() throws -> URL {
        try FileManager.default.createDirectory(at: Self.folder, withIntermediateDirectories: true)
        // The time stays the second-to-last part of the name: clock-2.1m.sh.
        var url = Self.folder.appendingPathComponent("clock.1m.sh")
        var number = 2
        while FileManager.default.fileExists(atPath: url.path) {
            url = Self.folder.appendingPathComponent("clock-\(number).1m.sh")
            number += 1
        }
        let text = """
        #!/bin/zsh
        # An AOM menu bar script. The first line is the title; the lines after
        # --- are the menu. "clock.1m.sh" runs every minute.
        date +%H:%M
        echo "---"
        echo "Open Calendar | bash=/usr/bin/open param1=-a param2=Calendar terminal=false"
        echo "Refresh | refresh=true"

        """
        try Data(text.utf8).write(to: url)
        try FileManager.default.setAttributes([.posixPermissions: 0o755], ofItemAtPath: url.path)
        return url
    }

    // MARK: Scanning and trust

    /// Pure: "cpu.10s.sh" → ("cpu", 10); "notes.sh" → ("notes", nil).
    nonisolated static func nameAndInterval(_ fileName: String) -> (name: String, interval: TimeInterval?) {
        let parts = fileName.split(separator: ".").map(String.init)
        guard parts.count >= 3, let interval = interval(parts[parts.count - 2]) else {
            return (parts.count >= 2 ? parts.dropLast().joined(separator: ".") : fileName, nil)
        }
        return (parts.dropLast(2).joined(separator: "."), interval)
    }

    /// Pure: "500ms", "10s", "5m", "1h", "1d"; at least a second.
    nonisolated static func interval(_ text: String) -> TimeInterval? {
        let units: [(String, Double)] = [("ms", 0.001), ("s", 1), ("m", 60), ("h", 3_600), ("d", 86_400)]
        for (unit, seconds) in units where text.hasSuffix(unit) {
            guard let count = Double(text.dropLast(unit.count)), count > 0, count.isFinite else { return nil }
            let duration = count * seconds
            return duration.isFinite ? max(1, duration) : nil
        }
        return nil
    }

    /// Runnable files in `folder`: executable, or starting with "#!". A
    /// README or a data file beside the scripts is not one.
    static func scan(_ folder: URL) -> [Script] {
        let urls = (try? FileManager.default.contentsOfDirectory(at: folder, includingPropertiesForKeys: [.isRegularFileKey],
                                                                 options: [.skipsHiddenFiles])) ?? []
        return urls.compactMap { url -> Script? in
            guard (try? url.resolvingSymlinksInPath().resourceValues(forKeys: [.isRegularFileKey]))?.isRegularFile == true else { return nil }
            let head = head(url)
            guard FileManager.default.isExecutableFile(atPath: url.path) || firstLine(head).hasPrefix("#!") else { return nil }
            let parsed = nameAndInterval(url.lastPathComponent)
            return Script(url: url, name: parsed.name, interval: parsed.interval,
                          isStreamable: MenuBarStreamBuffer.isStreamable(header: header(head)))
        }
        .sorted { $0.name.localizedStandardCompare($1.name) == .orderedAscending }
    }

    private var trustTable: [String: String] {
        UserDefaults.standard.dictionary(forKey: Self.trustKey) as? [String: String] ?? [:]
    }

    /// Approved, and unchanged since (the hash is kept per inode, size and
    /// modification time, so an unedited file isn't read again).
    private func trusted(_ script: Script) -> Bool {
        trustTable[script.approvalKey].map { $0 == PaletteScripts.cachedFingerprint(script.url) } ?? false
    }

    /// A script's file, read once for all that a run asks of it (9.2, re-review
    /// 05-12: every run opened it three times).
    private struct Contents {
        let fingerprint: String
        let isStreamable: Bool
        let firstLine: String

        init?(_ url: URL) {
            guard let data = try? Data(contentsOf: url) else { return nil }
            fingerprint = PaletteScripts.fingerprint(data)
            isStreamable = MenuBarStreamBuffer.isStreamable(header: MenuBarScripts.header(data))
            firstLine = MenuBarScripts.firstLine(data)
        }
    }

    /// What is in the file now, if it is still what was approved. Read anew
    /// each time: this is what lets a script run.
    private func approved(_ script: Script) -> Contents? {
        guard let approval = trustTable[script.approvalKey], let now = Contents(script.url),
              now.fingerprint == approval, now.isStreamable == script.isStreamable else { return nil }
        return now
    }

    private func trustStatus(_ script: Script) -> Status {
        trustTable[script.approvalKey] == nil ? .needsApproval : .changed
    }

    private func setStatus(_ status: Status, _ script: Script) {
        if statuses[script.id] != status { statuses[script.id] = status }
    }

    // MARK: Running

    /// The first 4 KB, where SwiftBar keeps a plugin's metadata.
    nonisolated static func header(_ data: Data) -> String { String(decoding: data.prefix(4_096), as: UTF8.self) }

    nonisolated static func firstLine(_ data: Data) -> String {
        String(decoding: data.prefix(512), as: UTF8.self).split(separator: "\n").first.map(String.init) ?? ""
    }

    private nonisolated static func head(_ url: URL) -> Data {
        guard let handle = try? FileHandle(forReadingFrom: url) else { return Data() }
        defer { try? handle.close() }
        return (try? handle.read(upToCount: 4_096)) ?? Data()
    }

    /// A script or a menu line's `bash=` command, in the script's folder with
    /// Homebrew on the PATH and the appearance the plugins of both apps read.
    static func command(_ url: URL, firstLine: String, arguments: [String], timeout: TimeInterval,
                        captureLimit: Int = StreamingCommand.storedLimit, captureStdout: Bool = true, liveLineLimit: Int? = nil,
                        onOutputLimit: (@Sendable (StreamingCommand.OutputLimit) -> Void)? = nil) -> StreamingCommand {
        let start = PaletteScripts.invocation(for: url, firstLine: firstLine,
                                              isExecutable: FileManager.default.isExecutableFile(atPath: url.path))
        var environment = ProcessInfo.processInfo.environment
        environment["PATH"] = "/opt/homebrew/bin:/usr/local/bin:" + (environment["PATH"] ?? "/usr/bin:/bin:/usr/sbin:/sbin")
        let dark = NSApp.effectiveAppearance.bestMatch(from: [.darkAqua, .aqua]) == .darkAqua
        environment["OS_APPEARANCE"] = dark ? "Dark" : "Light"
        environment["XBARDarkMode"] = dark ? "true" : "false"
        environment["AOM_MENU_BAR_SCRIPT"] = "1"
        return StreamingCommand(start.executable, start.arguments + arguments, environment: environment, timeout: timeout,
                                currentDirectory: url.deletingLastPathComponent(),
                                captureLimit: captureLimit, captureStdout: captureStdout,
                                liveLineLimit: liveLineLimit, onOutputLimit: onOutputLimit)
    }

    private func show(_ script: Script, result: StreamingCommand.Result) {
        let failure: String? = result.status == 0 && !result.timedOut ? nil
            : result.timedOut ? "Stopped after a minute"
            : (result.stderr.split(separator: "\n").last.map(String.init) ?? "Exit code \(result.status)")
        // 8.0.2: an interval script that printed the same thing again leaves
        // the item and its menu as they are.
        let dark = NSApp.effectiveAppearance.bestMatch(from: [.darkAqua, .aqua]) == .darkAqua
        let signature = MenuBarScriptOutput.signature(stdout: result.stdout, failure: failure, dark: dark)
        if shown[script.id]?.signature == signature {
            setStatus(failure.map(Status.failed) ?? .shown, script)
            return
        }
        var entry = shown[script.id] ?? newEntry(script)
        entry.signature = signature
        let output = failure == nil ? MenuBarScriptOutput.parse(result.stdout) : MenuBarScriptOutput()
        setStatus(failure.map(Status.failed) ?? .shown, script)
        if let button = entry.item.button {
            let title = output.title ?? .init(text: script.name)
            let style = Self.style(title, base: .menuBarFont(ofSize: 0))
            let image = failure == nil ? Self.image(title.params, height: 18)
                : NSImage(systemSymbolName: "exclamationmark.triangle", accessibilityDescription: "Failed")
            // Never an item nobody can see or click.
            let text = style.text.isEmpty && image == nil ? script.name : style.text
            button.image = image
            button.imagePosition = text.isEmpty ? .imageOnly : .imageLeading
            if let color = style.color {
                button.attributedTitle = NSAttributedString(string: text, attributes: [
                    .font: style.font ?? NSFont.menuBarFont(ofSize: 0), .foregroundColor: color,
                ])
            } else {
                button.font = style.font ?? NSFont.menuBarFont(ofSize: 0)
                button.title = text
            }
            button.toolTip = script.url.lastPathComponent
            button.setAccessibilityLabel(text.isEmpty ? script.name : text)
        }
        let revision = UUID()
        entry.menuRevision = revision
        entry.menu = AOMOpeningMenu { [weak self] menu in
            self?.fill(menu, for: script, output: output, failure: failure, revision: revision)
        }
        if #unavailable(macOS 27) { entry.item.menu = entry.menu }
        shown[script.id] = entry
    }

    private func newEntry(_ script: Script) -> Shown {
        let item = NSStatusBar.system.statusItem(withLength: NSStatusItem.variableLength)
        item.autosaveName = "AOMMenuBarScript.\(script.url.lastPathComponent)"
        if #available(macOS 27, *), let button = item.button {
            button.target = self
            button.action = #selector(pressed(_:))
            button.sendAction(on: [.leftMouseDown, .rightMouseDown])
        }
        return Shown(item: item)
    }

    @objc private func pressed(_ sender: NSStatusBarButton) {
        guard let entry = shown.values.first(where: { $0.item.button === sender }) else { return }
        entry.presenter.toggle(from: sender) { entry.menu }
    }

    private func fill(_ root: NSMenu, for script: Script, output: MenuBarScriptOutput, failure: String?, revision: UUID) {
        var parents: [NSMenu] = [root]
        var last: NSMenuItem?
        for line in output.items {
            // A line deeper than the one before opens a submenu under it.
            if line.depth >= parents.count, let last {
                let submenu = NSMenu()
                submenu.autoenablesItems = false
                last.submenu = submenu
                parents.append(submenu)
            }
            parents.removeLast(max(0, parents.count - line.depth - 1))
            let menu = parents[parents.count - 1]
            if line.isSeparator { menu.addItem(.separator()); last = nil; continue }
            let item = menuItem(line, script: script, revision: revision)
            menu.addItem(item)
            last = item
        }
        if let failure {
            let item = NSMenuItem(title: "Failed: \(failure.prefix(120))", action: nil, keyEquivalent: "")
            item.isEnabled = false
            root.addItem(item)
        }
        if !root.items.isEmpty { root.addItem(.separator()) }
        root.addItem(SystemToolMenuItem(title: "Refresh") { [weak self] in
            guard let self, self.canUseMenu(script, revision: revision) else { return }
            self.run(script)
        })
        root.addItem(SystemToolMenuItem(title: "Show in Finder") { NSWorkspace.shared.activateFileViewerSelecting([script.url]) })
    }

    private func canUseMenu(_ script: Script, revision: UUID) -> Bool {
        guard isEnabled, shown[script.id]?.menuRevision == revision else { return false }
        guard approved(script) != nil else { revokeChanged(script); return false }
        return true
    }

    /// One line: `href=` opens a link, `bash=` (or `shell=`) with `param1=`…
    /// runs a command (in Terminal unless `terminal=false`), `refresh=true`
    /// runs the script again; `checked`, `disabled`, `alternate`, `color`,
    /// `font`, `size`, `length`, `sfimage`, `image` and `templateImage` as in theirs.
    private func menuItem(_ line: MenuBarScriptOutput.Line, script: Script, revision: UUID) -> NSMenuItem {
        let p = line.params
        let link = p["href"].flatMap { URL(string: $0) }
        let shell = (p["bash"] ?? p["shell"]).map { URL(fileURLWithPath: ($0 as NSString).expandingTildeInPath) }
        let arguments = p.keys.compactMap { key -> (Int, String)? in
            guard key.hasPrefix("param"), let index = Int(key.dropFirst(5)) else { return nil }
            return (index, p[key] ?? "")
        }.sorted { $0.0 < $1.0 }.map { $0.1 }
        let refreshes = p["refresh"] == "true"
        let style = Self.style(line, base: .menuFont(ofSize: 0))
        let item: NSMenuItem
        if link != nil || shell != nil || refreshes {
            item = SystemToolMenuItem(title: style.text) { [weak self] in
                guard let self, self.canUseMenu(script, revision: revision) else { return }
                if let link { NSWorkspace.shared.open(link) }
                let again: (() -> Void)? = refreshes ? { [weak self] in
                    guard let self, self.canUseMenu(script, revision: revision) else { return }
                    self.run(script)
                } : nil
                if let shell { Self.launch(shell, arguments: arguments, inTerminal: p["terminal"] != "false", then: again) } else { again?() }
            }
        } else {
            item = NSMenuItem(title: style.text, action: nil, keyEquivalent: "")
        }
        if style.font != nil || style.color != nil {
            var attributes: [NSAttributedString.Key: Any] = [.font: style.font ?? NSFont.menuFont(ofSize: 0)]
            attributes[.foregroundColor] = style.color
            item.attributedTitle = NSAttributedString(string: style.text, attributes: attributes)
        }
        item.isEnabled = p["disabled"] != "true"
        item.image = Self.image(p, height: 16)
        item.state = p["checked"] == "true" ? .on : .off
        if p["alternate"] == "true" {
            item.isAlternate = true
            item.keyEquivalentModifierMask = .option
        }
        return item
    }

    /// Arguments can be private. Never expose them before chmod or replace
    /// an existing file, and discard partial commands even on write failure.
    nonisolated static func writeTerminalCommand(_ data: Data, to file: URL) throws {
        let fd = open(file.path, O_WRONLY | O_CREAT | O_EXCL | O_CLOEXEC | O_NOFOLLOW, mode_t(0o700))
        guard fd >= 0 else { throw POSIXError(POSIXErrorCode(rawValue: errno) ?? .EIO) }
        let handle = FileHandle(fileDescriptor: fd, closeOnDealloc: true)
        do {
            try handle.write(contentsOf: data)
            try handle.close()
        } catch {
            try? FileManager.default.removeItem(at: file)
            throw error
        }
    }

    /// A line's `bash=` command: in a Terminal window as both apps do by
    /// default, or in the background with the HUD only when it fails.
    private static func launch(_ executable: URL, arguments: [String], inTerminal: Bool, then done: (() -> Void)?) {
        guard inTerminal else {
            let command = Self.command(executable, firstLine: firstLine(head(executable)), arguments: arguments, timeout: 120)
            Task { @MainActor in
                let result = try? await command.run(onLine: nil)
                if result?.status != 0 || result?.timedOut != false {
                    let reason = result?.stderr.split(separator: "\n").last.map(String.init) ?? "exit code \(result?.status ?? -1)"
                    GestureHUD.shared.show(title: executable.lastPathComponent, detail: String("Failed: \(reason)".prefix(160)))
                }
                done?()
            }
            return
        }
        let quoted = ([executable.path] + arguments).map { "'" + $0.replacingOccurrences(of: "'", with: "'\\''") + "'" }
        let file = FileManager.default.temporaryDirectory.appendingPathComponent("AOM Menu Bar Script \(UUID().uuidString).command")
        let data = Data(("#!/bin/zsh\n" + quoted.joined(separator: " ") + "\n").utf8)
        guard let terminal = NSWorkspace.shared.urlForApplication(withBundleIdentifier: "com.apple.Terminal"),
              (try? writeTerminalCommand(data, to: file)) != nil else {
            // 9.3.1: said, as a command in the background says it; the line
            // looked as if it had been missed.
            GestureHUD.shared.show(title: executable.lastPathComponent, detail: "Couldn't open Terminal for it", kind: .failure)
            return
        }
        let name = executable.lastPathComponent
        NSWorkspace.shared.open([file], withApplicationAt: terminal, configuration: NSWorkspace.OpenConfiguration()) { _, error in
            guard let error else { return }
            try? FileManager.default.removeItem(at: file)
            GestureHUD.shared.show(title: name, detail: "Couldn't open Terminal: \(error.localizedDescription)", kind: .failure)
        }
        DispatchQueue.main.asyncAfter(deadline: .now() + 60) { try? FileManager.default.removeItem(at: file) }
        done?()
    }

    nonisolated static func fontSize(_ value: String) -> CGFloat? {
        guard let size = Double(value), size.isFinite, size > 0 else { return nil }
        return CGFloat(size)
    }

    /// The text after `length=`, and the font and colour a line asks for
    /// (nil: the standard ones, which follow the appearance).
    private static func style(_ line: MenuBarScriptOutput.Line, base: NSFont) -> (text: String, font: NSFont?, color: NSColor?) {
        let p = line.params
        var text = line.text
        if let length = p["length"].flatMap(Int.init), length > 0, text.count > length { text = String(text.prefix(length)) + "…" }
        let size = p["size"].flatMap(Self.fontSize)
        let font = p["font"].flatMap { NSFont(name: $0, size: size ?? base.pointSize) } ?? size.map { base.withSize($0) }
        return (text, font, p["color"].flatMap(Self.color))
    }

    /// `#rrggbb` or one of the common names.
    private static func color(_ text: String) -> NSColor? {
        let named: [String: NSColor] = ["red": .systemRed, "orange": .systemOrange, "yellow": .systemYellow, "green": .systemGreen,
                                        "blue": .systemBlue, "purple": .systemPurple, "pink": .systemPink, "gray": .systemGray,
                                        "grey": .systemGray, "black": .black, "white": .white, "brown": .systemBrown]
        if let color = named[text.lowercased()] { return color }
        let hex = text.hasPrefix("#") ? String(text.dropFirst()) : text
        guard hex.count == 6, let value = UInt32(hex, radix: 16) else { return nil }
        return NSColor(srgbRed: CGFloat(value >> 16 & 0xff) / 255, green: CGFloat(value >> 8 & 0xff) / 255,
                       blue: CGFloat(value & 0xff) / 255, alpha: 1)
    }

    /// `sfimage=`, or a base64 `image=` / `templateImage=`, at most `height` points tall.
    private static func image(_ p: [String: String], height: CGFloat) -> NSImage? {
        let image: NSImage
        if let symbol = p["sfimage"].flatMap({ NSImage(systemSymbolName: $0, accessibilityDescription: nil) }) {
            image = symbol
        } else if let encoded = p["templateimage"] ?? p["image"], let data = Data(base64Encoded: encoded), let decoded = NSImage(data: data) {
            decoded.isTemplate = p["templateimage"] != nil
            image = decoded
        } else {
            return nil
        }
        if image.size.height > height {
            image.size = NSSize(width: image.size.width * height / image.size.height, height: height)
        }
        return image
    }

    // MARK: Lifecycle

    private func remove(_ path: String) {
        deferredRuns.remove(path)
        timers.removeValue(forKey: path)?.invalidate()
        attemptedStreams[path] = nil
        afterIntervalRun[path] = nil
        lastRun[path] = nil
        if let session = streams[path] { retire(session) }
        if let run = runs[path], ending.insert(path).inserted { run.cancel() }
        removeShown(path)
    }

    private func removeShown(_ path: String) {
        guard let entry = shown.removeValue(forKey: path) else { return }
        entry.presenter.cancel()
        NSStatusBar.system.removeStatusItem(entry.item)
    }

    func stopForTermination() { stop() }

    private func stop() {
        for path in Set(shown.keys).union(timers.keys).union(streams.keys).union(afterIntervalRun.keys).union(runs.keys) { remove(path) }
        attemptedStreams.removeAll()
        deferredRuns.removeAll()
        screenUse = nil
        if !scripts.isEmpty { scripts = [] }
        if !statuses.isEmpty { statuses = [:] }
        watcher?.cancel()
        watcher = nil
        if let themeObserver { DistributedNotificationCenter.default().removeObserver(themeObserver) }
        themeObserver = nil
    }

    /// Rescans when a file is added, removed or renamed in the folder, and
    /// runs the shown scripts again when the appearance changes.
    private func watch() {
        if themeObserver == nil {
            themeObserver = DistributedNotificationCenter.default().addObserver(
                forName: Notification.Name("AppleInterfaceThemeChangedNotification"), object: nil, queue: .main) { [weak self] _ in
                MainActor.assumeIsolated {
                    guard let self else { return }
                    // A streamable script keeps running; its next block follows the new appearance.
                    for script in self.scripts where self.shown[script.id] != nil && !script.isStreamable { self.run(script) }
                }
            }
        }
        guard watcher == nil else { return }
        try? FileManager.default.createDirectory(at: Self.folder, withIntermediateDirectories: true)
        let descriptor = open(Self.folder.path, O_EVTONLY)
        guard descriptor >= 0 else { return }
        let source = DispatchSource.makeFileSystemObjectSource(fileDescriptor: descriptor, eventMask: [.write, .rename, .delete], queue: .main)
        source.setEventHandler { [weak self] in
            MainActor.assumeIsolated {
                guard let self, let watcher = self.watcher else { return }
                // The folder itself moved or went away: watch the one refresh makes.
                if !watcher.data.isDisjoint(with: [.rename, .delete]) { watcher.cancel(); self.watcher = nil }
                self.refresh()
            }
        }
        source.setCancelHandler { close(descriptor) }
        source.resume()
        watcher = source
    }
}
