import AOMCore
import AppKit
import Combine
import SwiftUI

// 9.4: the sidebar shows what its tools hold. Where a tool has one thing of
// the moment — the last capture, a copied colour, a round of Focus — its tile
// is that thing, and the end of the row says the one value worth a glance.
// A warning always comes first and takes the value's place.
//
// Each tile and value follows its own source and publishes only when what it
// draws changes, so a copy or a capture never draws the whole sidebar again.
// Nothing here asks a tool to work: what isn't known is left out.

enum AOMSidebarContent {
    /// View › Show Content in Sidebar, on from the start. Off, every tile is
    /// its tool's icon and only warnings stand at the end of a row.
    static let key = "AOMSidebarShowsContent"
}

// MARK: - Tiles

/// A page's tile: its icon, or the thing it last held.
struct AOMSidebarTile: View {
    let tab: AOMMainTab
    let size: CGFloat
    @AppStorage(AOMSidebarContent.key) private var showsContent = true

    var body: some View {
        if showsContent {
            switch tab {
            case .home: AOMSidebarDayTile(size: size)
            case .capture: AOMSidebarCaptureTile(size: size)
            case .clipboard: AOMSidebarClipTile(size: size)
            case .focus: AOMSidebarFocusTile(size: size)
            default: AOMIconTile(identity: tab.identity, size: size)
            }
        } else {
            AOMIconTile(identity: tab.identity, size: size)
        }
    }
}

/// The square of `AOMIconTile` with something other than a symbol in it.
private struct AOMSidebarFace<Face: View>: View {
    let size: CGFloat
    let fill: Color
    @ViewBuilder let face: Face
    @Environment(\.aomContrast) private var contrast

    var body: some View {
        let shape = RoundedRectangle(cornerRadius: AOMIconTile.radius(size), style: .continuous)
        face
            .frame(width: size, height: size)
            .background(fill, in: shape)
            .clipShape(shape)
            .overlay {
                shape.strokeBorder(contrast == .increased ? AOMColor.strongLine : Color.black.opacity(0.12),
                                   lineWidth: contrast == .increased ? 1 : 0.5)
            }
            .accessibilityHidden(true)
    }
}

/// Today: the day of the month on the tool's own colour.
private struct AOMSidebarDayTile: View {
    let size: CGFloat
    @State private var day = Calendar.current.component(.day, from: Date())

    var body: some View {
        AOMSidebarFace(size: size, fill: AOMMainTab.home.identity.fill) {
            Text("\(day)")
                .font(.system(size: (size * 0.56).rounded(), weight: .bold))
                .monospacedDigit()
                .foregroundStyle(.white)
                .fixedSize()
        }
        .onReceive(NotificationCenter.default.publisher(for: .NSCalendarDayChanged).receive(on: DispatchQueue.main)) { _ in
            day = Calendar.current.component(.day, from: Date())
        }
    }
}

/// What the sidebar shows of the captures: which one was last, and how many
/// there are of today.
struct AOMSidebarCaptures: Equatable {
    var last: UUID?
    /// An edit keeps the capture and changes its picture.
    var picture: String?
    var today = 0

    @MainActor init(_ entries: [CaptureHistoryEntry], now: Date = Date()) {
        last = entries.first?.id
        picture = entries.first?.thumbnailKey
        let morning = Calendar.current.startOfDay(for: now)
        // Newest first: nothing after the first older one is of today.
        today = entries.prefix { $0.capturedAt >= morning }.count
    }
}

private extension WorkspaceValueProjection where Value == AOMSidebarCaptures {
    convenience init(lastOf captures: CaptureHistory) {
        self.init(initial: AOMSidebarCaptures(captures.entries),
                  publisher: captures.objectWillChange.receive(on: DispatchQueue.main)) { _ in AOMSidebarCaptures(captures.entries) }
    }
}

private struct AOMSidebarCaptureTile: View {
    let size: CGFloat
    @StateObject private var captures = WorkspaceValueProjection(lastOf: CaptureHistory.shared)

    var body: some View {
        if let id = captures.value.last, let entry = CaptureHistory.shared.entries.first(where: { $0.id == id }) {
            AOMSidebarFace(size: size, fill: AOMColor.object) {
                CaptureThumbnailView(entry: entry, contentMode: .fill)
            }
        } else {
            AOMIconTile(identity: AOMMainTab.capture.identity, size: size)
        }
    }
}

/// What the sidebar shows of the clipboard: which item came last and when,
/// never what it says.
struct AOMSidebarClip: Equatable {
    var last: UUID?
    var version: UUID?
    var copiedAt: Date?

    init(_ entries: [ClipboardEntry], now: Date = Date()) {
        guard let entry = entries.first(where: { !$0.hasExpired(at: now) }) else { return }
        last = entry.id
        version = entry.contentVersion
        copiedAt = entry.lastCopiedAt
    }

    /// The time of the last copy, when that was today.
    func time(now: Date = Date()) -> String? {
        guard let copiedAt, Calendar.current.isDate(copiedAt, inSameDayAs: now) else { return nil }
        return AOMDayRibbon.clock(AOMDayRibbon.hour(copiedAt, day: now))
    }
}

private extension WorkspaceValueProjection where Value == AOMSidebarClip {
    convenience init(lastOf clipboard: ClipboardStore) {
        self.init(initial: AOMSidebarClip(clipboard.visibleEntries()), publisher: clipboard.overviewChanges) { AOMSidebarClip($0) }
    }
}

/// Clipboard: a copied colour or picture is the tile. Words, links and files
/// say nothing at this size, so they leave the tool's icon.
private struct AOMSidebarClipTile: View {
    let size: CGFloat
    @StateObject private var clip = WorkspaceValueProjection(lastOf: ClipboardStore.shared)

    var body: some View {
        if let entry = shown {
            switch entry.kind {
            case .color:
                if let ink = entry.text.flatMap({ ClipboardColorEditor.color($0) }) {
                    AOMSidebarFace(size: size, fill: Color(nsColor: ink)) {
                        Image(systemName: "number")
                            .font(.system(size: (size * 0.5).rounded(), weight: .bold))
                            .foregroundStyle(AOMClipWords.prefersWhite(on: ink) ? Color.white : Color.black)
                    }
                } else { icon }
            case .image:
                AOMSidebarFace(size: size, fill: AOMColor.object) { AOMClipPicture(entry: entry, pixels: 96) }
            default: icon
            }
        } else { icon }
    }

    private var icon: some View { AOMIconTile(identity: AOMMainTab.clipboard.identity, size: size) }

    private var shown: ClipboardEntry? {
        guard let id = clip.value.last,
              let entry = ClipboardStore.shared.visibleEntries().first(where: { $0.id == id }),
              !ClipboardSecretDisplay.conceals(entry) else { return nil }
        return entry
    }
}

/// The round of Focus that runs, nil between rounds.
struct AOMSidebarRound: Equatable {
    let start: Date
    let end: Date
    let isBreak: Bool

    @MainActor static var current: Self? {
        let session = FocusSession.shared
        guard let run = session.run, !session.awaitsNextRound else { return nil }
        return Self(start: run.phaseStart, end: run.phaseEnd, isBreak: run.phase.isBreak)
    }

    func share(at now: Date) -> Double {
        let length = end.timeIntervalSince(start)
        return length > 0 ? min(1, max(0, now.timeIntervalSince(start) / length)) : 1
    }

    /// Whole minutes left, the one that runs counted.
    func minutes(at now: Date) -> Int { max(0, Int((end.timeIntervalSince(now) / 60).rounded(.up))) }
}

private extension WorkspaceValueProjection where Value == AOMSidebarRound? {
    convenience init(roundOf focus: FocusSession) {
        self.init(initial: AOMSidebarRound.current,
                  publisher: NotificationCenter.default.publisher(for: FocusSession.didChange).receive(on: DispatchQueue.main)) { _ in
            AOMSidebarRound.current
        }
    }
}

/// Focus: the round's ring while one runs. It moves twice a minute; the clock
/// that counts seconds is on the page and in the menu bar.
private struct AOMSidebarFocusTile: View {
    let size: CGFloat
    @StateObject private var round = WorkspaceValueProjection(roundOf: FocusSession.shared)

    var body: some View {
        if let run = round.value {
            TimelineView(.periodic(from: run.start, by: 30)) { context in
                FocusRing(progress: run.share(at: context.date), lineWidth: (size * 0.17).rounded(), isBreak: run.isBreak)
            }
            .frame(width: size, height: size)
        } else {
            AOMIconTile(identity: AOMMainTab.focus.identity, size: size)
        }
    }
}

// MARK: - Values

/// The end of a row when nothing there needs a warning.
struct AOMSidebarValue: View {
    let tab: AOMMainTab
    @AppStorage(AOMSidebarContent.key) private var showsContent = true

    var body: some View {
        if showsContent {
            switch tab {
            case .home: AOMSidebarWaitingValue()
            case .capture: AOMSidebarCaptureValue()
            case .clipboard: AOMSidebarClipValue()
            case .audio: AOMSidebarPlayingValue()
            case .focus: AOMSidebarFocusValue()
            case .tools: AOMSidebarDiskValue()
            default: EmptyView()
            }
        }
    }
}

private struct AOMSidebarValueText: View {
    let text: String
    let spoken: String
    @Environment(\.backgroundProminence) private var prominence

    init(_ text: String, spoken: String) {
        self.text = text
        self.spoken = spoken
    }

    var body: some View {
        Text(text)
            .font(AOMFont.callout)
            .monospacedDigit()
            .foregroundStyle(prominence == .increased ? AnyShapeStyle(.primary) : AnyShapeStyle(AOMColor.textGuide))
            .lineLimit(1)
            // A long name gives way before the page's own.
            .layoutPriority(-1)
            .help(spoken)
            .accessibilityLabel(spoken)
    }
}

/// How many agents wait for an answer now.
private struct AOMSidebarWaitingValue: View {
    @StateObject private var waiting = WorkspaceValueProjection<Int>(
        initial: Self.count, publisher: NotificationCenter.default.publisher(for: AgentAlerts.didChange).receive(on: DispatchQueue.main)) { _ in Self.count }

    private static var count: Int {
        PresetManager.isUIPreview ? 1 : AgentAlerts.shared.board.lines.filter { $0.signal.state == .waiting }.count
    }

    var body: some View {
        if waiting.value > 0 {
            AOMSidebarValueText("\(waiting.value) waiting", spoken: waiting.value == 1 ? "1 agent waits for you" : "\(waiting.value) agents wait for you")
        }
    }
}

private struct AOMSidebarCaptureValue: View {
    @StateObject private var captures = WorkspaceValueProjection(lastOf: CaptureHistory.shared)

    var body: some View {
        let today = captures.value.today
        if today > 0 { AOMSidebarValueText("\(today)", spoken: today == 1 ? "1 capture today" : "\(today) captures today") }
    }
}

private struct AOMSidebarClipValue: View {
    @StateObject private var clip = WorkspaceValueProjection(lastOf: ClipboardStore.shared)

    var body: some View {
        if let time = clip.value.time() { AOMSidebarValueText(time, spoken: "Last copy at \(time)") }
    }
}

/// The app that plays, when the mixer knows of one. Nothing is asked for it:
/// the name comes with the changes the mixer already announces.
private struct AOMSidebarPlayingValue: View {
    @StateObject private var playing = WorkspaceValueProjection<String?>(
        initial: Self.name, publisher: NotificationCenter.default.publisher(for: .aomAudioAppsChanged).receive(on: DispatchQueue.main)) { _ in Self.name }

    @MainActor private static var name: String? {
        if PresetManager.isUIPreview { return AppAudioMixerService.previewSamples?.first(where: \.isPlaying)?.name }
        guard #available(macOS 14.2, *) else { return nil }
        let engine = AppAudioEngine.shared
        return engine.appIdentitySnapshot.first { engine.playingPIDs.contains($0.pid) }?.name
    }

    var body: some View {
        if let name = playing.value { AOMSidebarValueText(name, spoken: "\(name) is playing") }
    }
}

private struct AOMSidebarFocusValue: View {
    @StateObject private var round = WorkspaceValueProjection(roundOf: FocusSession.shared)

    var body: some View {
        if let run = round.value {
            TimelineView(.periodic(from: run.start, by: 30)) { context in
                let left = run.minutes(at: context.date)
                AOMSidebarValueText("\(left) min", spoken: "\(left) minutes left of the \(run.isBreak ? "break" : "round")")
            }
        }
    }
}

/// Free space on the startup disk, read off the main thread when the sidebar
/// is on screen and every quarter of an hour.
private struct AOMSidebarDiskValue: View {
    @State private var free: Int64?

    var body: some View {
        HStack(spacing: 0) {
            if let free {
                let gigabytes = "\((free / 1_000_000_000).formatted()) GB"
                AOMSidebarValueText("\(gigabytes) free", spoken: "\(gigabytes) free on this Mac")
            }
        }
        .aomVisibleTask {
            if PresetManager.isUIPreview { free = 96_000_000_000; return }
            while !Task.isCancelled {
                free = await Task.detached(priority: .utility) { SystemStatus.startupDisk()?.available }.value
                try? await Task.sleep(for: .seconds(900))
            }
        }
    }
}
