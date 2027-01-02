import AOMCore
import AppKit
import Combine
import EventKit
import SwiftUI

/// One countdown readout for the short status item, VoiceOver and tooltip.
/// The title can be shortened for width; the timing and spoken title never are.
struct MenuBarMeetingCountdown: Equatable {
    let minutes: Int
    let fullTitle: String
    let hasJoinLink: Bool

    init(title: String, startsAt: Date, now: Date, hasJoinLink: Bool) {
        minutes = Self.minutes(until: startsAt, now: now)
        let line = title.split(whereSeparator: \.isNewline).map {
            $0.trimmingCharacters(in: .whitespaces)
        }.filter { !$0.isEmpty }.joined(separator: " ")
        fullTitle = line.isEmpty ? "Meeting" : line
        self.hasJoinLink = hasJoinLink
    }

    static func minutes(until start: Date, now: Date) -> Int {
        let duration = start.timeIntervalSince(now)
        guard duration.isFinite, duration > 0 else { return 0 }
        return Int(min((duration / 60).rounded(.up), Double(Int.max / 2)))
    }

    static func token(_ minutes: Int) -> String { minutes > 0 ? "\(minutes)m" : "Now" }
    static func minuteLabel(_ minutes: Int) -> String { "\(minutes) minute\(minutes == 1 ? "" : "s")" }

    var compactTitle: String {
        let title = fullTitle.count > 18 ? String(fullTitle.prefix(17)).trimmingCharacters(in: .whitespaces) + "…" : fullTitle
        return "\(Self.token(minutes)) \(title)"
    }

    var spokenTitle: String {
        minutes == 0 ? "\(fullTitle), in progress" : "\(fullTitle), starts in \(Self.minuteLabel(minutes))"
    }

    var help: String { spokenTitle + (hasJoinLink ? ". Click to join." : ". Click to open in Calendar.") }
}

/// 7.4 (In Your Face, Meeter, Itsycal): the next meeting counts down in the
/// menu bar from 30 minutes before, and a full-screen alert covers every
/// display a minute before it starts, with Join when the event has a
/// meeting link. Events come from My Schedule's calendar reading.
@MainActor
final class MeetingAlerts: NSObject {
    static let shared = MeetingAlerts()

    static let leadKey = "AOMMeetingAlerts.leadSeconds"
    static let countdownMinutes = 30
    static var leadSeconds: Double {
        get { UserDefaults.standard.object(forKey: leadKey) as? Double ?? 60 }
        set { UserDefaults.standard.set(min(900, max(0, newValue)), forKey: leadKey) }
    }

    private var timer: Timer?
    private var statusItem: NSStatusItem?
    private var statusEvent: PaletteSchedule.Event?
    private var statusReadout: MenuBarMeetingCountdown?
    private var alerted: Set<String> = []
    private var snoozed: [String: Date] = [:]
    private var panels: [NSPanel] = []
    private var shownEvent: PaletteSchedule.Event?
    /// 7.5 (Codex D06): the alerts' own read, around now — not My
    /// Schedule's week, so neither replaces the other, and an event just
    /// after midnight is read at 23:50.
    private var feed: [PaletteSchedule.Event] = []
    private var feedLoadedAt: Date?
    private var feedLoading = false
    /// The calendar changed while a read was running: read again when it ends.
    private var feedStale = false
    /// 7.6 (Codex CA01): bumped on stop and when access goes, so a read
    /// started before can't bring old events back.
    private var feedGeneration = 0
    private var storeObserver: NSObjectProtocol?
    private var accessWatch: AnyCancellable?
    private var screen: AnyCancellable?
    private var checkedAccess = false

    func start() {
        guard screen == nil else { return }
        screen = AOMScreenUse.shared.$isInUse.sink { [weak self] inUse in
            guard let self else { return }
            if inUse { self.resume(); return }
            // An open reminder wasn't dismissed. Restore it only if a
            // fresh calendar read still has that occurrence running.
            if let shown = self.shownEvent { self.snoozed[Self.key(shown)] = Date() }
            self.suspend()
        }
    }

    private func resume() {
        let schedule = PaletteSchedule.shared
        if !checkedAccess, schedule.access == .notDetermined {
            Task { _ = await schedule.requestAccess(); self.tick() }
        } else if !checkedAccess, schedule.access == .denied {
            GestureHUD.shared.show(title: "Meeting Alerts", detail: "Needs Calendar access: System Settings › Privacy & Security › Calendars.")
        }
        checkedAccess = true
        let timer = Timer(timeInterval: 15, repeats: true) { [weak self] _ in
            MainActor.assumeIsolated { self?.tick() }
        }
        timer.tolerance = 3
        RunLoop.main.add(timer, forMode: .common)
        self.timer = timer
        accessWatch = schedule.accessChanged.sink { [weak self] access in
            if access == .granted { AOMMain.async { self?.tick() } }
            else { self?.clearCalendar() }
        }
        storeObserver = NotificationCenter.default.addObserver(forName: .EKEventStoreChanged, object: nil, queue: .main) { [weak self] _ in
            MainActor.assumeIsolated { self?.feedLoadedAt = nil; self?.feedStale = true; self?.tick() }
        }
        tick()
    }

    func stop() {
        screen = nil
        checkedAccess = false
        suspend()
    }

    private func suspend() {
        timer?.invalidate()
        timer = nil
        accessWatch = nil
        if let storeObserver { NotificationCenter.default.removeObserver(storeObserver) }
        storeObserver = nil
        clearCalendar()
    }

    private func clearCalendar() {
        feed = []
        feedLoadedAt = nil
        feedStale = false
        feedGeneration += 1
        updateStatus(nil, now: Date())
        announce()
        dismissAlert()
    }

    // MARK: Pure

    /// Event identity for one occurrence (a repeating event shares its id).
    nonisolated static func key(_ event: PaletteSchedule.Event) -> String { "\(event.id)|\(event.start.timeIntervalSince1970)" }

    /// 7.27: a key whose event started more than a day ago; the alerted,
    /// snoozed and offered sets drop these instead of growing for as long as
    /// AOM runs.
    nonisolated static func isStale(_ key: String, now: Date) -> Bool {
        guard let bar = key.lastIndex(of: "|"), let start = Double(key[key.index(after: bar)...]) else { return true }
        return now.timeIntervalSince1970 - start > 24 * 3600
    }

    /// The next timed event that hasn't ended, starting within `window`.
    nonisolated static func next(_ events: [PaletteSchedule.Event], now: Date, window: TimeInterval) -> PaletteSchedule.Event? {
        events.filter { !$0.isAllDay && $0.end > now && $0.start > now.addingTimeInterval(-300) && $0.start.timeIntervalSince(now) <= window }
            .min { $0.start < $1.start }
    }

    /// "12m Standup", "Now Standup"; the title cut to 18 characters.
    nonisolated static func countdown(_ event: PaletteSchedule.Event, now: Date) -> String {
        readout(event, now: now).compactTitle
    }

    nonisolated static func readout(_ event: PaletteSchedule.Event, now: Date) -> MenuBarMeetingCountdown {
        .init(title: event.title, startsAt: event.start, now: now, hasJoinLink: event.meetingLink != nil)
    }

    /// Whether the alert is due: inside the lead time, not shown yet, or a snooze ran out.
    nonisolated static func alertDue(_ event: PaletteSchedule.Event, now: Date, lead: TimeInterval,
                                     alerted: Set<String>, snoozedUntil: Date?) -> Bool {
        guard event.start.timeIntervalSince(now) <= lead, event.end > now else { return false }
        if let snoozedUntil { return now >= snoozedUntil }
        return !alerted.contains(key(event))
    }

    /// 7.5 (Codex D05): the alert to show now, picked on its own — the
    /// menu bar's next event may be one already shown. Timed events not
    /// shown yet (or whose snooze ran out), earliest first, then by key;
    /// one never shown that started over five minutes ago is let go.
    nonisolated static func dueAlert(_ events: [PaletteSchedule.Event], now: Date, lead: TimeInterval,
                                     alerted: Set<String>, snoozed: [String: Date]) -> PaletteSchedule.Event? {
        events.filter { event in
            guard !event.isAllDay else { return false }
            let until = snoozed[key(event)]
            if until == nil, event.start <= now.addingTimeInterval(-300) { return false }
            return alertDue(event, now: now, lead: lead, alerted: alerted, snoozedUntil: until)
        }
        .min { ($0.start, key($0)) < ($1.start, key($1)) }
    }

    /// The range the alerts read: from 12 hours back (a snoozed event
    /// still running) to two hours ahead, from now rather than midnight.
    nonisolated static func feedRange(now: Date) -> (start: Date, end: Date) {
        (now.addingTimeInterval(-12 * 3600), now.addingTimeInterval(2 * 3600))
    }

    // MARK: Loop

    private func refreshFeed(now: Date) {
        guard !feedLoading else { return }
        feedLoading = true
        feedStale = false
        let range = Self.feedRange(now: now)
        let generation = feedGeneration
        Task { [weak self] in
            let events = await PaletteSchedule.shared.events(from: range.start, to: range.end)
            guard let self else { return }
            self.feedLoading = false
            guard self.timer != nil, PaletteSchedule.shared.checkAccess() == .granted else { return }
            guard generation == self.feedGeneration, !self.feedStale, let events else { self.tick(); return }
            self.feed = events
            // A change that came in during this read is read now, not in five minutes.
            self.feedLoadedAt = Date()
            self.tick(fresh: true)
        }
    }

    private func tick(fresh: Bool = false) {
        guard timer != nil else { return }
        let schedule = PaletteSchedule.shared
        guard schedule.checkAccess() == .granted else { return }
        let now = Date()
        if feedLoadedAt.map({ abs(now.timeIntervalSince($0)) > 300 }) ?? true {
            refreshFeed(now: now)
            alerted = alerted.filter { !Self.isStale($0, now: now) }
            snoozed = snoozed.filter { !Self.isStale($0.key, now: now) }
        }
        // A Calendar update invalidated the old occurrence. Don't fire its
        // alert (and mark it seen) just before the replacement arrives.
        guard feedLoadedAt != nil else { return }
        let next = Self.next(feed, now: now, window: Double(Self.countdownMinutes) * 60)
        updateStatus(next, now: now)
        announce(now: now)
        // An open alert whose event ended, or that a fresh read no longer
        // has (canceled, moved), closes so the next one can show.
        if let shown = shownEvent {
            if fresh, let current = feed.first(where: { Self.key($0) == Self.key(shown) }),
               !current.isAllDay, current.end > now {
                if current != shown { showAlert(current, playSound: false) }
                return
            }
            guard shown.end <= now || fresh else { return }
            dismissAlert()
        }
        guard let event = Self.dueAlert(feed, now: now, lead: Self.leadSeconds, alerted: alerted, snoozed: snoozed) else { return }
        let key = Self.key(event)
        alerted.insert(key)
        snoozed[key] = nil
        showAlert(event)
    }

    /// The user closed the alert: another one due at the same time shows next.
    private func closeAndContinue() {
        dismissAlert()
        DispatchQueue.main.async { [weak self] in self?.tick() }
    }

    /// 7.42.2: minutes to the next meeting inside the countdown window, for
    /// AOM's own icon; nil when there is none (or no calendar access).
    var minutesToNext: Int? {
        let now = Date()
        guard let event = Self.next(feed, now: now, window: Double(Self.countdownMinutes) * 60) else { return nil }
        return MenuBarMeetingCountdown.minutes(until: event.start, now: now)
    }

    /// The countdown has its own menu bar item right now.
    var showsCountdownItem: Bool { statusItem != nil }

    /// 8.18: the next event is another one or a minute nearer, so the band
    /// under the notch, Today and the menu bar's next-event token follow
    /// without a timer of their own. 9.2: it was posted every 15 seconds all
    /// day, next event or none, and each of them worked out the same again.
    static let didUpdate = Notification.Name("AOMMeetingAlertsDidUpdate")

    /// What the others show of the meetings.
    struct Standing: Equatable {
        var event: PaletteSchedule.Event?
        var minutes: Int?
        var hasOwnItem = false

        init(event: PaletteSchedule.Event? = nil, now: Date = Date(), hasOwnItem: Bool = false) {
            self.event = event
            minutes = event.map { MenuBarMeetingCountdown.minutes(until: $0.start, now: now) }
            self.hasOwnItem = hasOwnItem
        }
    }
    private var announced = Standing()

    private func announce(now: Date = Date()) {
        let standing = Standing(event: upcoming, now: now, hasOwnItem: showsCountdownItem)
        guard standing != announced else { return }
        announced = standing
        NotificationCenter.default.post(name: Self.didUpdate, object: nil)
    }

    /// 8.18 (spec UI 2): the next timed event in the two hours the alerts read.
    var upcoming: PaletteSchedule.Event? { Self.next(feed, now: Date(), window: 2 * 3600) }

    /// The Island may still display the old occurrence while a calendar edit
    /// is being read. Don't use that copy's link or substitute the next one.
    func openUpcoming(_ event: PaletteSchedule.Event) {
        guard feedLoadedAt != nil, upcoming == event else { return }
        Self.open(event)
    }

    /// Opens the event's meeting link, or the event in Calendar.
    /// Whether pressing an event joins its call: from two hours before it
    /// starts until it is over. At any other time Calendar shows it.
    nonisolated static func joins(_ event: PaletteSchedule.Event, now: Date) -> Bool {
        event.meetingLink != nil && event.end > now && event.start <= now.addingTimeInterval(2 * 3600)
    }

    static func open(_ event: PaletteSchedule.Event) {
        guard PaletteSchedule.shared.checkAccess() == .granted else { return }
        if let link = event.meetingLink { NSWorkspace.shared.open(link) } else { PaletteSchedule.open(event) }
    }

    private func updateStatus(_ event: PaletteSchedule.Event?, now: Date) {
        statusEvent = event
        guard let event else {
            if let statusItem { NSStatusBar.system.removeStatusItem(statusItem) }
            statusItem = nil
            statusReadout = nil
            return
        }
        if statusItem == nil {
            let item = NSStatusBar.system.statusItem(withLength: NSStatusItem.variableLength)
            statusItem = item
            let font = NSFont.menuBarFont(ofSize: 0)
            item.button?.font = .monospacedDigitSystemFont(ofSize: font.pointSize, weight: .regular)
            item.button?.image = NSImage(systemSymbolName: "calendar.badge.clock", accessibilityDescription: nil)
            item.button?.imagePosition = .imageLeading
            item.button?.target = self
            item.button?.action = #selector(statusClicked)
        }
        let reading = Self.readout(event, now: now)
        guard reading != statusReadout else { return }
        statusReadout = reading
        statusItem?.button?.title = reading.compactTitle
        statusItem?.button?.toolTip = reading.help
        statusItem?.button?.setAccessibilityLabel(reading.spokenTitle)
    }

    @objc private func statusClicked() {
        guard PaletteSchedule.shared.checkAccess() == .granted, feedLoadedAt != nil, let shown = statusEvent else { return }
        let now = Date()
        let current = Self.next(feed, now: now, window: Double(Self.countdownMinutes) * 60)
        // Don't silently join a different meeting if the one displayed ended.
        guard current == shown else { updateStatus(current, now: now); return }
        if let link = shown.meetingLink { NSWorkspace.shared.open(link) } else { PaletteSchedule.open(shown) }
    }

    // MARK: Alert

    private func showAlert(_ event: PaletteSchedule.Event, playSound: Bool = true) {
        dismissAlert()
        shownEvent = event
        let main = NSScreen.underPointer
        for screen in NSScreen.screens {
            let panel = MeetingAlertPanel(contentRect: screen.frame, styleMask: [.borderless, .nonactivatingPanel], backing: .buffered, defer: false)
            panel.level = .screenSaver
            panel.isOpaque = false
            panel.backgroundColor = .clear
            panel.hidesOnDeactivate = false
            panel.isReleasedWhenClosed = false
            panel.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .stationary]
            let view = MeetingAlertView(event: event, join: event.meetingLink == nil ? nil : { [weak self] in
                guard let self, PaletteSchedule.shared.checkAccess() == .granted, self.feedLoadedAt != nil,
                      self.shownEvent == event, event.end > Date() else { return }
                if let link = event.meetingLink { NSWorkspace.shared.open(link) }
                self.closeAndContinue()
            }, snooze: { [weak self] in
                guard let self, self.shownEvent == event else { return }
                self.snoozed[Self.key(event)] = Date().addingTimeInterval(60)
                self.closeAndContinue()
            }, dismiss: { [weak self] in
                guard let self, self.shownEvent == event else { return }
                self.closeAndContinue()
            })
            panel.contentView = NSHostingView(rootView: view)
            panel.setFrame(screen.frame, display: true)
            // The pointer's display takes the keys (↩ Join, esc Dismiss)
            // without bringing AOM forward.
            if screen == main { panel.makeKeyAndOrderFront(nil) } else { panel.orderFrontRegardless() }
            panels.append(panel)
        }
        if playSound { AOMSystemSound.play("Glass") }
    }

    private func dismissAlert() {
        for panel in panels { panel.orderOut(nil) }
        panels = []
        shownEvent = nil
    }
}

/// A borderless panel can't be key by default, which would leave the
/// alert's ↩ and esc dead.
final class MeetingAlertPanel: NSPanel {
    override var canBecomeKey: Bool { true }
}
