import AOMCore
import AppKit
import Darwin

/// 8.18 (spec U01; NotchNook Pro's agent approvals): Claude Code, Codex and
/// other coding agents say through a hook that they wait for an approval,
/// work or are done. Each agent gets one line in the band under the notch;
/// clicking it brings its terminal — the very tab, in Terminal and iTerm2 —
/// to the front. v1 only tells and takes you there: the approval itself
/// stays in the terminal, and no command text or code is shown.
@MainActor
final class AgentAlerts: ObservableObject {
    static let shared = AgentAlerts()
    static let didChange = Notification.Name("AOMAgentAlertsDidChange")
    static let enabledKey = "AOMAgentAlerts.enabled"

    /// On unless turned off; nothing shows until a hook sends something.
    static var isEnabled: Bool {
        get { UserDefaults.standard.object(forKey: enabledKey) as? Bool ?? true }
        set {
            UserDefaults.standard.set(newValue, forKey: enabledKey)
            if !newValue { shared.clearAll() }
        }
    }

    @Published private(set) var board = AgentBoard()
    private var pruneTimer: Timer?
    private var wakeObserver: NSObjectProtocol?

    /// The hook lines for Settings, with Copy buttons. `$PPID` is the agent:
    /// the hook's shell is its child. 9.3.1: only its question for a permission
    /// is one. Claude Code also notifies when nobody has written for a minute,
    /// and an agent that was done was "Waiting for approval" from then on.
    static func claudeHooks() -> String {
        """
        "hooks": {
          "Notification": [{ "matcher": "permission_prompt", "hooks": [{ "type": "command", "command": "open -g 'aom://agent?state=waiting&agent=claude&pid='$PPID" }] }],
          "UserPromptSubmit": [{ "hooks": [{ "type": "command", "command": "open -g 'aom://agent?state=working&agent=claude&pid='$PPID" }] }],
          "Stop": [{ "hooks": [{ "type": "command", "command": "open -g 'aom://agent?state=done&agent=claude&pid='$PPID" }] }]
        }
        """
    }

    static func codexNotify() -> String {
        #"notify = ["sh", "-c", "open -g 'aom://agent?state=done&agent=codex&pid='$PPID", "aom"]"#
    }

    func receive(_ signal: AgentSignal) {
        guard Self.isEnabled, !PresetManager.isUIPreview else { return }
        let peek = signal.pid.flatMap(AgentProcessPeek.inspect)
        // A pid that is already gone (a late "done") clears its line.
        if let pid = signal.pid, peek == nil, signal.state != .clear {
            board.remove(AgentBoard.key(for: AgentSignal(state: .clear, agent: signal.agent, pid: pid)))
            changed()
            return
        }
        board.apply(signal, host: peek?.hostName, tty: peek?.tty, folder: peek?.folder, now: Date())
        RepositoriesModel.shared.noteAgent(folder: signal.pid.flatMap(AgentProcessPeek.workingFolder))
        if signal.state == .waiting {
            let line = board.lines.first { $0.id == AgentBoard.key(for: signal) }
            NSAccessibility.post(element: NSApp as Any, notification: .announcementRequested,
                                 userInfo: [.announcement: "\(signal.agentName) is waiting for approval\(line.map { ", \($0.place)" } ?? "")",
                                            .priority: NSAccessibilityPriorityLevel.high.rawValue])
        }
        changed()
    }

    /// Brings the agent's terminal forward; a finished line goes once opened.
    func open(_ id: String) {
        guard let line = board.lines.first(where: { $0.id == id }) else { return }
        if line.signal.state == .done { board.remove(id); changed() }
        guard let pid = line.signal.pid else { return }
        AgentProcessPeek.bringForward(pid: pid, tty: line.tty)
    }

    func dismiss(_ id: String) {
        board.remove(id)
        changed()
    }

    func clearAll() {
        guard !board.lines.isEmpty else { return }
        board = AgentBoard()
        changed()
    }

    /// PID-less hooks can only expire. Keep the existing liveness cadence
    /// for processes and never postpone a check when another hook arrives.
    nonisolated static func nextCheck(_ board: AgentBoard, now: Date) -> Date? {
        board.lines.map { line in
            let lifetime = line.signal.state == .done ? AgentBoard.doneLifetime : AgentBoard.staleLifetime
            let expiry = line.updated.addingTimeInterval(lifetime + 1)
            return line.signal.pid == nil ? expiry : min(expiry, now.addingTimeInterval(10))
        }.min()
    }

    private func schedulePrune() {
        let center = NSWorkspace.shared.notificationCenter
        guard let next = Self.nextCheck(board, now: Date()) else {
            pruneTimer?.invalidate()
            pruneTimer = nil
            if let wakeObserver { center.removeObserver(wakeObserver) }
            wakeObserver = nil
            return
        }
        if wakeObserver == nil {
            wakeObserver = center.addObserver(forName: NSWorkspace.didWakeNotification, object: nil, queue: .main) { [weak self] _ in
                MainActor.assumeIsolated { self?.prune() }
            }
        }
        if let timer = pruneTimer, timer.isValid, timer.fireDate <= next,
           board.lines.contains(where: { $0.signal.pid != nil }) || timer.fireDate == next { return }
        pruneTimer?.invalidate()
        let timer = Timer(fire: next, interval: 0, repeats: false) { [weak self] _ in
            MainActor.assumeIsolated { self?.prune() }
        }
        timer.tolerance = 3
        RunLoop.main.add(timer, forMode: .common)
        pruneTimer = timer
    }

    private func prune() {
        pruneTimer?.invalidate()
        pruneTimer = nil
        var next = board
        if next.prune(now: Date(), isAlive: { kill($0, 0) == 0 || errno == EPERM }) {
            board = next
            changed()
        } else {
            schedulePrune()
        }
    }

    private func changed() {
        schedulePrune()
        NotificationCenter.default.post(name: Self.didChange, object: nil)
    }
}

/// What AOM can read about an agent's process without asking it anything:
/// its terminal tab, its folder and the app it runs in.
enum AgentProcessPeek {
    struct Info: Equatable {
        var tty: String?
        var folder: String?
        var hostPID: pid_t?
        var hostName: String?
    }

    static func inspect(_ pid: Int32) -> Info? {
        guard pid > 1, let bsd = bsdInfo(pid) else { return nil }
        var info = Info()
        if bsd.e_tdev != UInt32.max, bsd.e_tdev != 0, let name = devname(dev_t(bitPattern: bsd.e_tdev), S_IFCHR) {
            info.tty = String(cString: name)
        }
        info.folder = workingFolder(pid).map { URL(fileURLWithPath: $0).lastPathComponent }
        if let host = hostApp(of: pid) {
            info.hostPID = host.processIdentifier
            info.hostName = host.localizedName
        }
        return info
    }

    static func bsdInfo(_ pid: Int32) -> proc_bsdinfo? {
        var info = proc_bsdinfo()
        let size = Int32(MemoryLayout<proc_bsdinfo>.size)
        return proc_pidinfo(pid, PROC_PIDTBSDINFO, 0, &info, size) == size ? info : nil
    }

    static func workingFolder(_ pid: Int32) -> String? {
        var info = proc_vnodepathinfo()
        let size = Int32(MemoryLayout<proc_vnodepathinfo>.size)
        guard proc_pidinfo(pid, PROC_PIDVNODEPATHINFO, 0, &info, size) == size else { return nil }
        let path = withUnsafeBytes(of: info.pvi_cdir.vip_path) { raw -> String in
            let bytes = raw.bindMemory(to: CChar.self)
            return String(cString: bytes.baseAddress!)
        }
        return path.isEmpty || path == "/" ? nil : path
    }

    /// The first ancestor that is an app in the Dock (Terminal, iTerm2,
    /// Ghostty, an editor), 32 levels at most.
    static func hostApp(of pid: Int32) -> NSRunningApplication? {
        var current = pid
        for _ in 0..<32 {
            if let app = NSRunningApplication(processIdentifier: current), app.activationPolicy == .regular,
               !AOMApp.isOwn(app.bundleIdentifier ?? "") {
                return app
            }
            guard let parent = bsdInfo(current).map({ pid_t($0.pbi_ppid) }), parent > 1, parent != current else { break }
            current = parent
        }
        return nil
    }

    /// Terminal and iTerm2 select the agent's tab by its tty; other apps come
    /// forward as they are.
    @MainActor static func bringForward(pid: Int32, tty: String?) {
        guard let app = hostApp(of: pid) else {
            GestureHUD.shared.show(title: "Agent's Window Not Found", detail: "Its terminal may have closed.")
            return
        }
        let device = tty.map { "/dev/" + $0 }
        let id = app.bundleIdentifier ?? ""
        if let device, let script = selectTabScript(bundleID: id, device: device) {
            Task { @MainActor in
                let result = await AOMProcessRunner.run("/usr/bin/osascript", ["-e", script, device],
                                                        timeout: 10, outputLimit: 1024)
                if !result.succeeded { app.activate() }
            }
            return
        }
        app.activate()
    }

    /// AppleScript that selects the tab whose tty is `device`. The device
    /// comes from devname() ("/dev/ttys003"), never from the link.
    static func selectTabScript(bundleID: String, device: String) -> String? {
        guard device.range(of: #"\A/dev/tty[a-z]*[0-9]+\z"#, options: .regularExpression) != nil else { return nil }
        switch bundleID {
        case "com.apple.Terminal":
            return """
            on run argv
            set wantedDevice to item 1 of argv
            tell application "Terminal"
                repeat with w in windows
                    repeat with t in tabs of w
                        if tty of t is wantedDevice then
                            set selected tab of w to t
                            set index of w to 1
                        end if
                    end repeat
                end repeat
                activate
            end tell
            end run
            """
        case "com.googlecode.iterm2":
            return """
            on run argv
            set wantedDevice to item 1 of argv
            tell application id "com.googlecode.iterm2"
                repeat with w in windows
                    repeat with t in tabs of w
                        repeat with s in sessions of t
                            if tty of s is wantedDevice then
                                select w
                                tell t to select
                                tell s to select
                            end if
                        end repeat
                    end repeat
                end repeat
                activate
            end tell
            end run
            """
        default:
            return nil
        }
    }
}
