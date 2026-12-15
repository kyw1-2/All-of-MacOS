import AppKit
import SwiftUI
import Combine
import XCTest
@testable import AOMCore
@testable import AllOfMacOS

// Measurement-only branch: exact 99b8a111 attribution and index, renamed to coexist with the patch.
enum OldWorkspaceRunAttribution {
    static func resolve(_ event: GestureEvent, byID: [UUID: Trigger],
                        byInput: [String: [Trigger]]) -> (trigger: Trigger?, groupKey: String) {
        if let id = event.triggerID { return (byID[id], "run.\(id.uuidString)") }
        if let only = byInput[event.gesture], only.count == 1, let trigger = only.first {
            return (trigger, "run.\(trigger.id.uuidString)")
        }
        return (nil, "run.input.\(event.gesture)")
    }

    /// The activity line for a run.
    static func title(_ event: GestureEvent, trigger: Trigger?) -> String {
        if let trigger { return "Ran “\(trigger.displayName)”" }
        if let name = event.triggerName, !name.isEmpty {
            return event.triggerID == nil ? "Ran “\(name)”" : "Ran “\(name)” (deleted)"
        }
        if event.triggerID != nil { return "Ran a deleted automation (\(event.gesture))" }
        return "Ran \(event.gesture)"
    }
}

/// One render-local index for the status and Continue. Most logs use IDs
/// exclusively; resolving a shortcut display name is only needed for old
/// entries. A deleted ID never falls back to a similarly named trigger.
struct OldWorkspaceRunIndex {
    private let byID: [UUID: Trigger]
    private let byInput: [String: [Trigger]]
    let latest: Date?

    init(triggers: [Trigger], events: [GestureEvent]) {
        guard !events.isEmpty, !triggers.isEmpty else {
            byID = [:]
            byInput = [:]
            latest = nil
            return
        }
        let ids = Dictionary(triggers.lazy.map { ($0.id, $0) }, uniquingKeysWith: { first, _ in first })
        var inputs: [String: [Trigger]]?
        var newest: Date?
        // The log is usually chronological but restored timestamps can be
        // out of order. Older entries need no lookup once a newer one matches.
        for event in events.reversed() where event.fired {
            if event.triggerID == nil && inputs == nil {
                inputs = Dictionary(grouping: triggers, by: \.input.displayName)
            }
            if let newest, newest >= event.timestamp { continue }
            if let id = event.triggerID {
                guard ids[id] != nil else { continue }
            } else {
                guard inputs?[event.gesture]?.count == 1 else { continue }
            }
            newest = event.timestamp
        }
        byID = ids
        byInput = inputs ?? [:]
        latest = newest
    }

    func resolve(_ event: GestureEvent) -> (trigger: Trigger?, groupKey: String) {
        OldWorkspaceRunAttribution.resolve(event, byID: byID, byInput: byInput)
    }
}


struct OldWorkspaceActivity: Identifiable {
    let id: String
    let module: AOMModule
    let title: String
    /// The latest time, for a grouped line.
    let date: Date
    let open: () -> Void
    var menu: [(String, () -> Void)] = []
    var openLabel = "Open"
    /// 7.36: every time of a grouped line, newest first (empty: just `date`).
    var dates: [Date] = []
    /// 7.37 (D1): what makes two lines the same — a run's trigger
    /// ("run.<id>", or "run.input.<name>" for an older record), a capture's
    /// or a clip's own id. Lines without one join by title.
    var groupKey: String? = nil

    var count: Int { max(1, dates.count) }

    /// Pure (Codex Workspace P2): neighbours with the same module and key
    /// — "Ran “Button 4”" five times in a row — become one line with their
    /// count and latest time; `events` is newest first. Two captures or two
    /// clips with the same title stay two lines (their ids differ), and so
    /// do two automations with the same name.
    static func grouped(_ events: [OldWorkspaceActivity]) -> [OldWorkspaceActivity] {
        var result: [OldWorkspaceActivity] = []
        for event in events {
            guard let i = result.indices.last, result[i].module == event.module,
                  (result[i].groupKey ?? result[i].title) == (event.groupKey ?? event.title) else {
                result.append(event)
                continue
            }
            if result[i].dates.isEmpty { result[i].dates.append(result[i].date) }
            if event.dates.isEmpty { result[i].dates.append(event.date) }
            else { result[i].dates.append(contentsOf: event.dates) }
        }
        return result
    }
}


struct OldWorkspaceClipboardSummary: Equatable {
    static let window: TimeInterval = 8 * 86_400

    var count = 0
    var pinned = 0
    /// When the recent items were first copied, and last copied.
    var created: [Date] = []
    var copied: [Date] = []
    /// The newest items, as the recent activity lists them.
    var head: [ClipboardEntry] = []

    init() {}

    init(_ entries: [ClipboardEntry], now: Date = Date(), headCount: Int = 5) {
        count = entries.count
        let since = now.addingTimeInterval(-Self.window)
        for entry in entries {
            if !entry.pinboardIDs.isEmpty { pinned += 1 }
            if entry.createdAt >= since { created.append(entry.createdAt) }
            if entry.lastCopiedAt >= since { copied.append(entry.lastCopiedAt) }
        }
        head = Array(entries.prefix(headCount))
    }
}

/// What Workspace shows from the capture history, read once per change.
struct OldWorkspaceCaptureSummary: Equatable {
    var count = 0
    /// When the recent captures were taken (the last eight days).
    var recent: [Date] = []
    /// The newest captures, as the recent activity lists them.
    var head: [UUID] = []

    init() {}

    init(_ entries: [CaptureHistoryEntry], now: Date = Date(), headCount: Int = 5) {
        count = entries.count
        let since = now.addingTimeInterval(-OldWorkspaceClipboardSummary.window)
        recent = entries.compactMap { $0.capturedAt >= since ? $0.capturedAt : nil }
        head = entries.prefix(headCount).map(\.id)
    }

    func capturedToday(now: Date = Date(), calendar: Calendar = .current) -> Int {
        let today = calendar.startOfDay(for: now)
        return recent.filter { $0 >= today }.count
    }
}

@MainActor
final class WorkspaceRecentPairedProbeTests: XCTestCase {
    private var owner: UUID?
    private static let recentLimit = 5
    private static let runLookback = 8

    // Source-extracted projection with no effects: callback bodies only record synthetic owners.
    private func rows(using index: OldWorkspaceRunIndex, history: [GestureEvent], captures: [CaptureHistoryEntry], clips: [ClipboardEntry]) -> [OldWorkspaceActivity] {
        var events: [OldWorkspaceActivity] = []
        // 7.36 (Codex Workspace P2): runs of one automation in a row are
        // one line with a count, so read further back than the list shows.
        // 7.62 (Ghidra report N15/U14): a run's line is known by its automation
        // and time, not its place in the log, so a new run doesn't re-identify
        // every line below it (the list flickered).
        var seen: [String: Int] = [:]
        for event in history.suffix(Self.recentLimit * Self.runLookback).reversed() {
            let attribution = index.resolve(event)
            let base = "\(attribution.groupKey).\(event.timestamp.timeIntervalSince1970)"
            let repeats = seen[base, default: 0]
            seen[base] = repeats + 1
            let trigger = attribution.trigger
            // 7.40.2: an automation deleted since keeps the name it ran under,
            // or says it was deleted, instead of only its input ("Ran ⌘K").
            let title = OldWorkspaceRunAttribution.title(event, trigger: trigger)
            events.append(OldWorkspaceActivity(id: repeats == 0 ? base : "\(base).\(repeats)", module: .automation,
                                            title: title, date: event.timestamp,
                                            open: { self.owner = trigger?.id },
                                            groupKey: attribution.groupKey))
        }
        for entry in captures.prefix(Self.recentLimit) {
            let verb = entry.kind == .videoRecording ? "Recorded" : "Captured"
            events.append(OldWorkspaceActivity(id: "capture.\(entry.id)", module: .capture,
                                            title: "\(verb) \(entry.displayName)", date: entry.capturedAt,
                                            open: { self.owner = entry.id },
                                            menu: [("Copy", {
                                                self.owner = entry.id }),
                                                   ("Show in Capture", {  })],
                                            openLabel: "Edit", groupKey: "capture.\(entry.id)"))
        }
        for entry in clips.prefix(Self.recentLimit) {
            let source = entry.sourceName.map { " from \($0)" } ?? ""
            // 7.40.1: a hidden secret's title is the start of its value; the
            // activity line names it by the lock label, as Clipboard's list does.
            events.append(OldWorkspaceActivity(id: "clip.\(entry.id)", module: .clipboard,
                                            title: "Copied “\(ClipboardSecretDisplay.title(entry).prefix(48))”\(source)", date: entry.lastCopiedAt,
                                            open: { self.owner = entry.id },
                                            menu: [("Show in Clipboard", {  })],
                                            openLabel: "Copy", groupKey: "clip.\(entry.id)"))
        }
        return Array(OldWorkspaceActivity.grouped(events.sorted { $0.date > $1.date }).prefix(Self.recentLimit))
    }

    private func rows(using index: WorkspaceRunIndex, captures: [WorkspaceCaptureSummary.Item], clips: [WorkspaceClipboardSummary.Item]) -> [WorkspaceActivity] {
        let order = index.recent(captures: captures, clips: clips, limit: Self.recentLimit, lookback: Self.runLookback)
        return order.rows.map { row in
            switch row.source {
            case .run(let offset):
                let event = index.events[offset]
                let trigger = index.resolve(event).trigger
                let title = WorkspaceRunAttribution.title(event, trigger: trigger)
                return WorkspaceActivity(id: row.id, module: row.module, title: title, date: row.date,
                                         open: { self.owner = trigger?.id },
                                         dates: row.dates, groupKey: row.groupingKey, subject: trigger?.displayName)
            case .capture(let offset):
                let entry = captures[offset]
                let verb = entry.kind == .videoRecording ? "Recorded" : "Captured"
                return WorkspaceActivity(id: row.id, module: row.module, title: "\(verb) \(entry.displayName)", date: row.date,
                                         open: { self.owner = entry.id },
                                         menu: [("Copy", { self.owner = entry.id }),
                                                ("Show in Capture", {  })],
                                         openLabel: "Edit", dates: row.dates,
                                         groupKey: row.groupingKey, subject: entry.displayName)
            case .clip(let offset):
                let entry = clips[offset]
                let source = entry.sourceName.map { " from \($0)" } ?? ""
                let label = "“\(entry.title)”\(source)"
                return WorkspaceActivity(id: row.id, module: row.module, title: "Copied \(label)", date: row.date,
                                         open: { self.owner = entry.id },
                                         menu: [("Show in Clipboard", {  })],
                                         openLabel: "Copy", dates: row.dates, groupKey: row.groupingKey, subject: label)
            }
        }
    }

    struct Stamp: Equatable {
        let id: String
        let module: AOMModule
        let title: String
        let date: Date
        let dates: [Date]
        let key: String?
        let label: String
        let menu: [String]
        let owner: UUID?
        let copyOwner: UUID?
    }

    enum Visible {
        case old([OldWorkspaceActivity])
        case new([WorkspaceActivity])

        var count: Int {
            switch self {
            case .old(let lines): return lines.count
            case .new(let lines): return lines.count
            }
        }
    }

    private func stamp(_ result: Visible) -> [Stamp] {
        func target(_ action: (() -> Void)?) -> UUID? {
            owner = nil
            action?()
            return owner
        }
        switch result {
        case .old(let lines):
            return lines.map {
                Stamp(id: $0.id, module: $0.module, title: $0.title, date: $0.date, dates: $0.dates, key: $0.groupKey,
                      label: $0.openLabel, menu: $0.menu.map { $0.0 },
                      owner: target($0.open), copyOwner: target($0.menu.first { $0.0 == "Copy" }?.1))
            }
        case .new(let lines):
            return lines.map {
                Stamp(id: $0.id, module: $0.module, title: $0.title, date: $0.date, dates: $0.dates, key: $0.groupKey,
                      label: $0.openLabel, menu: $0.menu.map { $0.0 },
                      owner: target($0.open), copyOwner: target($0.menu.first { $0.0 == "Copy" }?.1))
            }
        }
    }

    private struct Projection {
        var on: Bool
        var enabled: Int
        var pinCount: Int
        var visible: [Trigger]
        var latest: Date?
        var timestamps: [Date]
        var recent: Visible
        var checksum: Int {
            enabled + pinCount + visible.count + (on ? 1 : 0)
                + timestamps.count + Int(latest?.timeIntervalSince1970 ?? 0) + recent.count
        }
    }
    private struct Media {
        let captures: [CaptureHistoryEntry]
        let clips: [ClipboardEntry]
        let beforeClips: OldWorkspaceClipboardSummary
        let beforeCaptures: OldWorkspaceCaptureSummary
        let afterClips: WorkspaceClipboardSummary
        let afterCaptures: WorkspaceCaptureSummary

        @MainActor init(alternate: Bool) throws {
            let ctx = try XCTUnwrap(CGContext(data: nil, width: 4, height: 2, bitsPerComponent: 8, bytesPerRow: 0,
                                              space: CGColorSpaceCreateDeviceRGB(),
                                              bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue))
            let image = try XCTUnwrap(ctx.makeImage())
            let base = alternate ? 2048.5 : 2047.75
            captures = (0..<5).map { n in
                CaptureHistoryEntry(id: UUID(), image: image, kind: .area, capturedAt: Date(timeIntervalSince1970: base - Double(n * 6)),
                                    windowTitle: "Sample \(n)", fileURL: nil)
            }
            clips = (0..<5).map { n in
                let date = Date(timeIntervalSince1970: base - Double(n * 5) - 0.25)
                return ClipboardEntry(title: "Sample text \(n)", sourceName: "Fixture", createdAt: date, lastCopiedAt: date, items: [])
            }
            beforeClips = OldWorkspaceClipboardSummary(clips)
            beforeCaptures = OldWorkspaceCaptureSummary(captures)
            afterClips = WorkspaceClipboardSummary(clips)
            afterCaptures = WorkspaceCaptureSummary(captures)
        }
    }

    @inline(never)
    private func before(_ app: AppState, _ history: WorkspaceValueProjection<[GestureEvent]>,
                        media: Media, fresh: Bool) -> Projection {
        let triggers = app.currentPreset.triggers
        let events = history.value
        let index = OldWorkspaceRunIndex(triggers: triggers, events: events)
        let pins = triggers.filter(\.isFavorite)
        let clips = fresh ? OldWorkspaceClipboardSummary(media.clips) : media.beforeClips
        let captures = fresh ? OldWorkspaceCaptureSummary(media.captures) : media.beforeCaptures
        precondition(captures.count == 5)
        let recent = rows(using: index, history: events, captures: media.captures, clips: clips.head)
        return Projection(on: triggers.contains(where: \.isEnabled), enabled: triggers.filter(\.isEnabled).count,
                          pinCount: pins.count, visible: Array(pins.prefix(4)), latest: index.latest,
                          timestamps: events.map(\.timestamp), recent: .old(recent))
    }

    @inline(never)
    private func after(_ app: AppState, _ history: WorkspaceValueProjection<[GestureEvent]>,
                       cache: WorkspaceRunCache, media: Media, fresh: Bool) -> Projection {
        let index = cache.index(state: app, activity: history)
        let clips = fresh ? WorkspaceClipboardSummary(media.clips) : media.afterClips
        let captures = fresh ? WorkspaceCaptureSummary(media.captures) : media.afterCaptures
        precondition(captures.count == 5)
        let recent = rows(using: index, captures: captures.head, clips: clips.head)
        return Projection(on: index.plan.enabledCount > 0, enabled: index.plan.enabledCount,
                          pinCount: index.plan.pinOffsets.count, visible: index.pins(limit: 4), latest: index.latest,
                          timestamps: index.plan.timestamps, recent: .new(recent))
    }

    private func sample(count: Int, legacy: Bool) throws {
        var triggers: [Trigger] = []
        for n in 0..<count {
            var trigger = Trigger(name: "Automation \(n)", input: .namedTrigger("Key \(n % (count - 4))"))
            trigger.isFavorite = n.isMultiple(of: 11)
            trigger.isEnabled = !n.isMultiple(of: 7)
            trigger.actions = [TriggerAction(actionType: .moveWindowLeft)]
            triggers.append(trigger)
        }
        var events: [GestureEvent] = []
        for n in 0..<2048 {
            let trigger = triggers[((n == 2046 ? 2047 : n) * 17) % count]
            let old = legacy && n.isMultiple(of: 4)
            let id = old ? nil : (n.isMultiple(of: 13) ? UUID() : trigger.id)
            let second = n.isMultiple(of: 127) ? n + 1000 : n
            events.append(GestureEvent(gesture: trigger.input.displayName, timestamp: Date(timeIntervalSince1970: Double(second)),
                                       fired: true, triggerID: id))
        }
        let state = AppState(navigation: AOMNavigation(history: nil, persistsLastPage: false))
        state.currentPreset.triggers = triggers
        let history = WorkspaceValueProjection(initial: events, publisher: Empty<[GestureEvent], Never>(), project: { $0 })
        let cache = WorkspaceRunCache()
        let a = OldWorkspaceRunIndex(triggers: triggers, events: events)
        let b = cache.index(state: state, activity: history)
        for event in events {
            let old = a.resolve(event)
            let new = b.resolve(event)
            XCTAssertEqual(old.trigger, new.trigger)
            XCTAssertEqual(old.groupKey, new.groupKey)
        }
        let fixtures = [try Media(alternate: false), try Media(alternate: true)]
        for (mode, calls) in [("cold", 1), ("warm", 12), ("media-refresh", 6)] {
            let fresh = mode != "warm"
            func old(_ slot: Int) -> Projection { before(state, history, media: fixtures[slot], fresh: fresh) }
            func new(_ slot: Int) -> Projection {
                after(state, history, cache: mode == "cold" ? WorkspaceRunCache() : cache, media: fixtures[slot], fresh: fresh)
            }
            for slot in 0...1 {
                let first = old(slot)
                let second = new(slot)
                XCTAssertEqual(first.on, second.on)
                XCTAssertEqual(first.enabled, second.enabled)
                XCTAssertEqual(first.pinCount, second.pinCount)
                XCTAssertEqual(first.visible, second.visible)
                XCTAssertEqual(first.latest, second.latest)
                XCTAssertEqual(first.timestamps.sorted(), second.timestamps.sorted())
                let expected = stamp(first.recent)
                let actual = stamp(second.recent)
                XCTAssertEqual(expected.count, 5)
                XCTAssertEqual(expected, actual)
                XCTAssertTrue(actual.contains { $0.module == .automation && $0.dates.count == 2 })
                XCTAssertTrue(actual.contains { $0.module == .capture && $0.copyOwner != nil && $0.copyOwner == $0.owner })
                XCTAssertTrue(actual.contains { $0.module == .clipboard && $0.owner != nil })
                XCTAssertEqual(stamp(new(slot).recent), expected)
            }
            func measureCall(_ body: (Int) -> Projection) -> (Int, Int) {
                var digest = 0
                let start = DispatchTime.now().uptimeNanoseconds
                for i in 0..<calls { digest &+= body(mode == "media-refresh" ? i % 2 : 0).checksum }
                let elapsed = DispatchTime.now().uptimeNanoseconds - start
                return (Int(elapsed) / calls, digest)
            }
            var aSamples: [Int] = []
            var bSamples: [Int] = []
            var checksum = 0
            for pair in 0..<37 {
                let x: (Int, Int)
                let y: (Int, Int)
                if pair.isMultiple(of: 2) { x = measureCall(old); y = measureCall(new) }
                else { y = measureCall(new); x = measureCall(old) }
                XCTAssertEqual(x.1, y.1)
                if pair < 6 { continue }
                checksum &+= y.1
                aSamples.append(x.0)
                bSamples.append(y.0)
            }
            let meta = "triggers=\(count) events=\(events.count) legacy=\(legacy) mode=\(mode) pairs=31 warmup=6 calls=\(calls) checksum=\(checksum)"
            print("WORKSPACE_RECENT_NS \(meta) A=\(aSamples) B=\(bSamples)")
        }
    }

    func testModelProjections() throws {
        for count in [64, 1000] {
            try sample(count: count, legacy: false)
            try sample(count: count, legacy: true)
        }
    }

    /// An in-process inspection, not a hardware Tab traversal or a VoiceOver session.
    func testSyntheticHostRoles() async {
        guard ProcessInfo.processInfo.environment["GITHUB_ACTIONS"] == "true" else { return }
        _ = NSApplication.shared
        let now = Date()
        let activity = WorkspaceActivity(id: "sample", module: .automation, title: "Ran Open Notes", date: now,
                                         open: {}, dates: [now, now.addingTimeInterval(-1)], subject: "Open Notes")
        let suggestion = WorkspaceAttention(id: "fixture", kind: .suggestion, tone: .info,
                                              text: "Enable Drag to Snap.", actionTitle: "Turn On", action: {})
        let content = VStack(spacing: 8) {
            WorkspaceActivityRow(event: activity)
            WorkspaceDestinationKey(title: "Displays", symbol: "display", action: {})
            WorkspaceDestinationKey(title: "Audio", symbol: "waveform", action: {})
            WorkspaceDestinationKey(title: "Files", symbol: "folder", action: {})
            WorkspaceAttentionRow(item: suggestion, showsDivider: false, dismiss: {})
        }.frame(width: 520, height: 360)
        let host = NSHostingView(rootView: content)
        let panel = NSPanel(contentRect: NSRect(x: 30, y: 30, width: 520, height: 360),
                            styleMask: [.nonactivatingPanel, .borderless], backing: .buffered, defer: false)
        panel.isReleasedWhenClosed = false
        panel.contentView = host
        panel.orderFront(nil)
        defer { panel.orderOut(nil); panel.contentView = nil; panel.close() }
        host.layoutSubtreeIfNeeded()
        try? await Task.sleep(nanoseconds: 120_000_000)
        var seen = Set<ObjectIdentifier>()
        var labels: [String] = []
        func get(_ object: NSObject, _ name: String) -> AnyObject? {
            let selector = NSSelectorFromString(name)
            guard object.responds(to: selector) else { return nil }
            return object.perform(selector)?.takeUnretainedValue()
        }
        func visit(_ object: NSObject, depth: Int) {
            guard depth < 18, seen.count < 100, seen.insert(ObjectIdentifier(object)).inserted else { return }
            let role = (get(object, "accessibilityRole") as? String) ?? "?"
            if role == "AXButton" {
                let label = (get(object, "accessibilityLabel") as? String) ?? (get(object, "accessibilityTitle") as? String) ?? "?"
                labels.append(label)
            }
            guard let children = get(object, "accessibilityChildren") as? [NSObject] else { return }
            for child in children { visit(child, depth: depth + 1) }
        }
        visit(host, depth: 0)
        if labels.isEmpty { visit(panel, depth: 0) }
        print("WORKSPACE_AX_HOST nodes=\(seen.count) buttons=\(labels.count) labels=\(labels)")
    }
}
