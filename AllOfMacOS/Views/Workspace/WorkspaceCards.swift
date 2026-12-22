import AOMCore
import AppKit
import SwiftUI

// Pieces of the home page that others share or tests cover: the setup card,
// the recording clock, what a pin or a quick action does, and what is said
// when the clipboard history can't be saved.

// MARK: - Setup card

/// One first-run step.
struct WorkspaceSetupItem: Identifiable {
    var id: Int { number }
    let number: Int
    let title: String
    let detail: String
    let done: Bool
    let actionTitle: String
    let action: () -> Void
}

/// First-run setup (HIG Onboarding: short, optional, teach by doing): a
/// header with determinate progress, Show the Tour and Skip, then the three
/// steps side by side, each with its real button. The next step's button is
/// the prominent one. "Hide Steps" folds it to the header and the next step.
struct WorkspaceSetupCard: View {
    let steps: [WorkspaceSetupItem]
    @Binding var expanded: Bool
    var prominentNext = true
    let skip: () -> Void
    let tour: () -> Void

    private var doneCount: Int { steps.filter(\.done).count }
    private var next: WorkspaceSetupItem? { steps.first { !$0.done } }

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            header
            if expanded {
                AOMDivider()
                HStack(alignment: .top, spacing: 0) {
                    ForEach(Array(steps.enumerated()), id: \.element.id) { index, step in
                        if index > 0 { AOMDivider(axis: .vertical).padding(.vertical, AOMSpace.x3) }
                        WorkspaceSetupStep(item: step, isNext: step.number == next?.number, prominent: prominentNext)
                    }
                }
                .fixedSize(horizontal: false, vertical: true)
                .transition(.opacity)
            }
        }
        .aomCard(padding: 0)
        .accessibilityElement(children: .contain)
        .accessibilityLabel("Set up AOM, \(doneCount) of \(steps.count) done")
    }

    private var header: some View {
        HStack(spacing: AOMSpace.x3) {
            VStack(alignment: .leading, spacing: AOMSpace.x0_5) {
                Text("Set up AOM")
                    .aomText(AOMFont.headline, AOMColor.text)
                HStack(spacing: AOMSpace.x2) {
                    ProgressView(value: Double(doneCount), total: Double(max(1, steps.count)))
                        .progressViewStyle(.linear)
                        .controlSize(.small)
                        .frame(width: 96)
                        .accessibilityHidden(true)
                    Text(expanded || next == nil ? "\(doneCount) of \(steps.count) done · about a minute"
                         : "\(doneCount) of \(steps.count) done · Next: \(next?.title ?? "")")
                        .aomText(AOMFont.callout, AOMColor.textSecondary)
                        .monospacedDigit()
                        .lineLimit(1)
                }
            }
            .layoutPriority(1)
            Spacer(minLength: AOMSpace.x2)
            if let next, !expanded {
                if prominentNext {
                    Button(next.actionTitle, action: next.action).aomPrimaryButton().help(next.detail)
                } else {
                    Button(next.actionTitle, action: next.action).buttonStyle(AOMSoftButtonStyle()).help(next.detail)
                }
            }
            Button("Show the Tour", action: tour)
                .buttonStyle(.link)
                .help("A short tour of the main window. Help › Show Welcome Again opens it later.")
            Button("Skip", action: skip)
                .buttonStyle(AOMSoftButtonStyle())
                .help("Hide setup. Help › Show Welcome Again opens the tour.")
            AOMCardLink(expanded ? "Hide Steps" : "Show Steps", symbol: expanded ? "chevron.up" : "chevron.down") {
                withAnimation(AOMMotion.standard) { expanded.toggle() }
            }
        }
        .padding(.horizontal, AOMSpace.cardPadding)
        .padding(.vertical, AOMSpace.x3)
    }
}

/// One setup step as a column: number (or check) and title, the one-line
/// reason, then its button at the bottom so the three buttons line up.
private struct WorkspaceSetupStep: View {
    let item: WorkspaceSetupItem
    let isNext: Bool
    var prominent = true

    var body: some View {
        VStack(alignment: .leading, spacing: AOMSpace.x2) {
            HStack(spacing: AOMSpace.x2) {
                ZStack {
                    Circle().fill(item.done ? AOMColor.success : (isNext ? AOMColor.accent : AOMColor.sunken))
                    if item.done {
                        Image(systemName: "checkmark").font(AOMFont.caption.weight(.bold)).foregroundStyle(.white)
                    } else {
                        Text("\(item.number)").font(AOMFont.caption.weight(.semibold))
                            .foregroundStyle(isNext ? Color.white : AOMColor.textGuide)
                    }
                }
                .frame(width: AOMIcon.row + AOMSpace.x0_5, height: AOMIcon.row + AOMSpace.x0_5)
                .accessibilityHidden(true)
                // Two lines in narrow windows instead of a truncated title.
                Text(item.title)
                    .aomText(AOMFont.headline, item.done ? AOMColor.textSecondary : AOMColor.text)
                    .lineLimit(2)
                    .fixedSize(horizontal: false, vertical: true)
            }
            Text(item.detail)
                .aomText(AOMFont.callout, AOMColor.textSecondary)
                .lineLimit(2)
                .fixedSize(horizontal: false, vertical: true)
            Spacer(minLength: 0)
            if item.done {
                Label("Done", systemImage: "checkmark.circle.fill")
                    .aomText(AOMFont.body, AOMColor.successText)
                    .frame(minHeight: AOMIcon.hitArea - AOMSpace.x0_5)
            } else if isNext && prominent {
                Button(item.actionTitle, action: item.action).aomPrimaryButton()
            } else {
                Button(item.actionTitle, action: item.action).buttonStyle(AOMSoftButtonStyle())
            }
        }
        .padding(AOMSpace.cardPadding)
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        .accessibilityElement(children: .contain)
        .accessibilityLabel("Step \(item.number): \(item.title)\(item.done ? ", done" : "")")
    }
}

/// 7.53: the recording strip's clock observes the recorder on its own, so
/// its tick each second redraws this text and not the whole Workspace page.
struct WorkspaceRecordingClock: View {
    @ObservedObject private var recording = ScreenRecordingService.shared

    var body: some View {
        Text(AOMFormatters.clock(recording.elapsedSeconds))
            .aomText(AOMFont.callout.monospacedDigit(), AOMColor.textGuide)
            .accessibilityLabel(FocusDurationFormat.spoken(TimeInterval(recording.elapsedSeconds)))
    }
}

enum WorkspaceGreeting {
    /// The first name of an account's full name; nil when it is an account's
    /// short name instead ("kim-yong", "user1") or too long for a heading.
    static func name(_ full: String) -> String? {
        guard let first = full.split(separator: " ").first.map(String.init), first.count <= 12,
              first.allSatisfy(\.isLetter), first.first.map({ $0.isUppercase || !$0.isASCII }) == true else { return nil }
        return first
    }

    static func greeting(at date: Date, calendar: Calendar = .current) -> String {
        switch calendar.component(.hour, from: date) {
        case 5..<12: return "Good morning"
        case 12..<18: return "Good afternoon"
        default: return "Good evening"
        }
    }
}

// MARK: - Commands

/// A pin that only opens its editor must not advertise a keyboard shortcut
/// for running it. The label, context menu and click share this decision.
struct WorkspacePinnedCommand {
    let canRun: Bool
    let label: String
    let shortcut: String?

    init(_ trigger: Trigger) {
        canRun = trigger.isEnabled && !trigger.actions.isEmpty && !trigger.aomTypesText
        label = canRun ? "Run “\(trigger.displayName)”" : "Open “\(trigger.displayName)” in Automation"
        if canRun, case .keyboardShortcut(let keys) = trigger.input {
            shortcut = keys.displayString
        } else {
            shortcut = nil
        }
    }
}

/// Resolve the command once for the menu, the tile and VoiceOver.
struct WorkspaceCommand {
    let kind: WorkspaceQuickActionKind
    private let engaged: Bool

    init(_ kind: WorkspaceQuickActionKind, recording: Bool, muted: Bool) {
        self.kind = kind
        switch kind {
        case .recordScreen: engaged = recording
        case .muteMicrophone: engaged = muted
        default: engaged = false
        }
    }

    var opensPanel: Bool {
        switch kind {
        case .clipboardHistory, .dropShelf, .windowSwitcher: return true
        default: return false
        }
    }

    var endsRecording: Bool { kind == .recordScreen && engaged }

    var title: String {
        guard engaged else { return kind.title }
        switch kind {
        case .recordScreen: return "Stop Recording"
        case .muteMicrophone: return "Unmute Microphone"
        default: return kind.title
        }
    }

    var symbol: String {
        guard engaged else { return kind.symbol }
        return kind == .muteMicrophone ? "mic" : "stop.fill"
    }

    var help: String { engaged ? title : kind.help }

    func matches(recording: Bool, muted: Bool) -> Bool {
        engaged == Self(kind, recording: recording, muted: muted).engaged
    }
}

// MARK: - Clipboard storage

/// Workspace never authorizes a replacement archive. Even if an old retry
/// button is clicked after the status changes, only the store's transient-only
/// retry is reachable. Clipboard owns the separate recovery confirmation.
enum WorkspaceStorageNotice: Equatable {
    case retry, reading, review

    init?(status: ClipboardStore.StorageStatus, loading: Bool) {
        switch status {
        case .ok: return nil
        case .transientFailure: self = loading ? .reading : .retry
        case .unreadableArchive: self = .review
        }
    }

    var message: String {
        switch self {
        case .retry: return "Clipboard history is locked"
        case .reading: return "Unlocking clipboard history"
        case .review: return "Clipboard history can’t be read"
        }
    }

    var detail: String {
        switch self {
        case .retry: return "New copies are only in memory."
        case .reading: return "New copies are not yet saved."
        case .review: return "Review recovery in Clipboard."
        }
    }

    var actionTitle: String {
        self == .retry ? "Try Again" : "Open Clipboard"
    }

    func perform(openClipboard: () -> Void, retry: () -> Void) {
        switch self {
        case .retry: retry()
        case .reading, .review: openClipboard()
        }
    }
}
