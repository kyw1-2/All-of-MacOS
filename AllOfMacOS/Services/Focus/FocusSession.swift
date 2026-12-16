import AOMCore
import AppKit

/// 8.7 (from 8.5, Raycast Focus): a timed session that keeps distracting apps away.
/// While it runs, a messaging, social or video app that comes to the front
/// is hidden at once, with a HUD saying how long is left; those already
/// open are hidden when it starts. Nothing is quit and nothing is stored:
/// the session ends at its time, from the launcher, or when AOM quits.
/// It belongs to the Focus module (its launcher rows leave when Focus is off).
@MainActor
final class FocusSession {
    static let shared = FocusSession()

    /// Bundle IDs kept away during a session.
    static let blockedApps: Set<String> = [
        // Messaging
        "com.apple.MobileSMS", "com.kakao.KakaoTalkMac", "com.tinyspeck.slackmacgap", "com.hnc.Discord",
        "ru.keepcoder.Telegram", "net.whatsapp.WhatsApp", "jp.naver.line.mac", "com.facebook.archon",
        // Social and news
        "com.apple.news", "maccatalyst.com.atebits.Tweetie2", "com.reddit.Reddit", "com.burbn.instagram",
        // Video, music and games
        "com.apple.TV", "com.apple.Music", "com.spotify.client", "com.netflix.Netflix", "com.apple.podcasts",
        "com.valvesoftware.steam", "com.apple.Arcade",
    ]

    private(set) var endsAt: Date?
    private var observer: NSObjectProtocol?
    private var timer: Timer?

    func start(minutes: Int) {
        stop(announce: false)
        let seconds = TimeInterval(minutes * 60)
        let end = Date().addingTimeInterval(seconds)
        endsAt = end
        let system = FocusEnvironment.shared.system
        for app in system.runningApps() where Self.blockedApps.contains(app.bundleID) && !app.isHidden {
            _ = system.hide(pid: app.pid)
        }
        observer = NSWorkspace.shared.notificationCenter.addObserver(
            forName: NSWorkspace.didActivateApplicationNotification, object: nil, queue: .main) { note in
            let app = note.userInfo?[NSWorkspace.applicationUserInfoKey] as? NSRunningApplication
            MainActor.assumeIsolated { FocusSession.shared.activated(app) }
        }
        timer = Timer.scheduledTimer(withTimeInterval: seconds, repeats: false) { _ in
            MainActor.assumeIsolated { FocusSession.shared.stop(announce: true) }
        }
        system.showHUD(symbol: "moon.fill", title: "Focus for \(KeepAwakeDurationQuery.title(minutes: minutes))",
                       detail: "Until \(end.formatted(date: .omitted, time: .shortened)) · messaging, social and video apps stay hidden",
                       seconds: 2)
    }

    /// Minutes left, rounded up; nil when no session runs.
    var minutesLeft: Int? {
        endsAt.map { max(1, Int(($0.timeIntervalSinceNow / 60).rounded(.up))) }
    }

    func stop(announce: Bool) {
        let wasRunning = endsAt != nil
        if let observer { NSWorkspace.shared.notificationCenter.removeObserver(observer) }
        observer = nil
        timer?.invalidate()
        timer = nil
        endsAt = nil
        if announce, wasRunning {
            FocusEnvironment.shared.system.showHUD(symbol: "moon.zzz", title: "Focus Session Ended",
                                                   detail: "Every app opens as usual", seconds: 1.6)
        }
    }

    private func activated(_ app: NSRunningApplication?) {
        guard endsAt != nil, let app, let id = app.bundleIdentifier, Self.blockedApps.contains(id) else { return }
        let system = FocusEnvironment.shared.system
        guard system.hide(pid: app.processIdentifier) else { return }
        system.showHUD(symbol: "moon.fill", title: "\(app.localizedName ?? "This app") waits for Focus",
                       detail: "\(KeepAwakeDurationQuery.title(minutes: minutesLeft ?? 1)) left · End Focus Session in the launcher",
                       seconds: 1.6)
    }
}
