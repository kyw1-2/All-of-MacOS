import AOMCore
import AppKit
import SwiftUI
import Combine

/// State and warnings are readable words, with a glyph as a second cue
/// when needed. Selected ink comes from the native list, including inactive.
struct AOMSidebarStatusBadge: View {
    let text: String
    var tone: AOMTone = .neutral
    var symbol: String?
    @Environment(\.backgroundProminence) private var prominence

    private var warning: Bool { tone == .warning || tone == .recording || tone == .danger }

    var body: some View {
        HStack(spacing: AOMSpace.x0_5) {
            if let symbol { Image(systemName: symbol).imageScale(.small) }
            Text(text).monospacedDigit()
        }
        .font(AOMFont.caption.weight(warning ? .semibold : .regular))
        .foregroundStyle(prominence == .increased || warning ? AnyShapeStyle(.primary) : AnyShapeStyle(AOMColor.textGuide))
        .lineLimit(1)
        .fixedSize()
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(text)
    }
}

/// Workspace: the number of problems that need fixing now (missing
/// permissions), polled like the Workspace hero does.
struct AOMWorkspaceSidebarBadge<Value: View>: View {
    @ObservedObject private var access = AOMAccessWatch.shared
    @ViewBuilder let value: Value

    var body: some View {
        let missing = access.missing.count
        HStack(spacing: 0) {
            if missing > 0 {
                AOMSidebarStatusBadge(text: "\(missing)", tone: .warning, symbol: "exclamationmark.triangle.fill")
                    .accessibilityLabel("\(missing) to fix")
                    .help(missing == 1 ? "1 permission needs your attention" : "\(missing) permissions need your attention")
            } else {
                value
            }
        }
        // 7.12: only while the window is on screen. A hidden main window kept
        // asking tccd twice every 5 s for as long as AOM ran.
        .aomVisibleTask { await AOMAccessWatch.shared.follow() }
    }
}

/// A Productivity module: ⚠ while it needs something (its `attention`), and
/// otherwise the value of its row, if it has one.
struct AOMModuleSidebarBadge<Value: View>: View {
    @ObservedObject var status: AOMModuleStatus
    @ViewBuilder let value: Value

    var body: some View {
        if let attention = status.attention, !attention.isEmpty {
            AOMSidebarStatusBadge(text: "1", tone: .warning, symbol: "exclamationmark.triangle.fill")
                .help(attention)
                .accessibilityLabel("Needs attention: \(attention)")
        } else {
            value
        }
    }
}

struct AOMSidebarSignal: Equatable {
    let text: String
    let detail: String
    var tone: AOMTone = .neutral

    static func recording(active: Bool, paused: Bool) -> Self? {
        guard active else { return nil }
        return Self(text: paused ? "Paused" : "Rec",
                    detail: paused ? "Recording paused" : "Recording screen", tone: .recording)
    }

    static func history(_ state: WorkspaceHistoryState) -> Self? {
        // AOM paused is shown by the parent, without an active subscription.
        switch state.status(engineOn: true) {
        case .historyOff: return Self(text: "History off", detail: "Clipboard History is off in Settings")
        case .paused: return Self(text: "Paused", detail: "Clipboard history paused")
        case .locked where !state.loading:
            return Self(text: "Locked", detail: "Help unlock clipboard history in Clipboard", tone: .warning)
        case .unreadable:
            return Self(text: "Review", detail: "History needs review before copies can be saved", tone: .warning)
        case .pausedWithAOM, .loading, .locked, .saving: return nil
        }
    }

    static func audio(enabled: Bool, bypassed: Bool, processing: Bool, effects: Bool) -> Self? {
        if !enabled { return Self(text: "Mixing off", detail: "App mixing is off") }
        if bypassed { return Self(text: "Direct", detail: "AirPlay bypasses app mixing") }
        if processing { return Self(text: "AirPlay", detail: "Processing AirPlay audio", tone: .success) }
        if effects { return Self(text: "Effects", detail: "Audio effects enabled", tone: .success) }
        return nil
    }
}

private enum AOMSidebarSource { case recording, clipboard, audio }

/// A signal of the tool, or the value of its row while there is none.
struct AOMLiveSidebarBadge<Value: View>: View {
    @StateObject private var display: WorkspaceValueProjection<AOMSidebarSignal?>
    private let value: Value

    init(_ source: AOMSidebarSource, @ViewBuilder value: () -> Value) {
        _display = StateObject(wrappedValue: Self.projection(source))
        self.value = value()
    }

    private static func projection(_ source: AOMSidebarSource) -> WorkspaceValueProjection<AOMSidebarSignal?> {
        switch source {
        case .recording:
            let recorder = ScreenRecordingService.shared
            return .init(initial: nil, publisher: recorder.$isRecording.combineLatest(recorder.$isPaused)) {
                AOMSidebarSignal.recording(active: $0.0, paused: $0.1)
            }
        case .clipboard:
            return .init(initial: nil, publisher: WorkspaceHistoryState.changes(.shared), project: AOMSidebarSignal.history)
        case .audio:
            let audio = AppAudioMixerService.shared
            let effects = audio.$eqEnabled.combineLatest(audio.$allAppsBoostEnabled)
                .map { $0.0 || $0.1 }.removeDuplicates()
            let flags = audio.$soundEnabled.combineLatest(audio.$airPlayBypassed, audio.$airPlayProcessingActive, effects)
            return .init(initial: nil, publisher: flags) {
                AOMSidebarSignal.audio(enabled: $0.0, bypassed: $0.1, processing: $0.2, effects: $0.3)
            }
        }
    }

    var body: some View {
        if let signal = display.value {
            AOMSidebarStatusBadge(text: signal.text, tone: signal.tone)
                .help(signal.detail)
                .accessibilityLabel(signal.detail)
        } else {
            value
        }
    }
}

/// 7.14 (mock-up M02): the sidebar's Favorites, stored as route raw values.
enum AOMSidebarFavorites {
    static let key = "AOMSidebarFavorites"
    static let limit = 6

    /// Known pages only, Workspace never, no repeats, at most six.
    static func decode(_ raw: String) -> [AOMMainTab] {
        normalized(raw.split(separator: ",").lazy.compactMap { AOMMainTab(rawValue: String($0)) })
    }

    private static func normalized<T: Sequence>(_ tabs: T) -> [AOMMainTab] where T.Element == AOMMainTab {
        var seen = Set<AOMMainTab>()
        var result: [AOMMainTab] = []
        for tab in tabs where tab != .home && seen.insert(tab).inserted {
            result.append(tab)
            if result.count == limit { break }
        }
        return result
    }

    /// A menu or drag can outlive the order its indices refer to.
    static func moving(_ raw: String, expected: [AOMMainTab], from source: IndexSet, to destination: Int) -> String {
        guard decode(raw) == expected, !source.isEmpty, source.allSatisfy({ expected.indices.contains($0) }),
              (0...expected.count).contains(destination) else { return raw }
        var next = expected
        next.move(fromOffsets: source, toOffset: destination)
        return encode(next)
    }

    static func updating(_ raw: String, tab: AOMMainTab, pinned: Bool) -> String {
        let current = decode(raw)
        if pinned {
            return encode(current + [tab])
        }
        return encode(current.filter { $0 != tab })
    }

    static func encode(_ tabs: [AOMMainTab]) -> String {
        normalized(tabs).map(\.rawValue).joined(separator: ",")
    }
}
