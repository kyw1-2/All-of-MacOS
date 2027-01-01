import SwiftUI

/// The scan is an index back into the one editable map. Selecting a reading
/// never opens another app, reveals a hidden icon or changes a section.
struct MenuBarScanDetails: View {
    let review: MenuBarPositionReview
    let lanes: [MenuBarSection: [MenuBarLayoutItem]]
    let sample: Bool
    let select: (MenuBarLayoutItem) -> Void
    @State private var expanded = false
    @State private var showGaps = false
    @State private var selectedDisplay: UInt32?

    var body: some View {
        VStack(alignment: .leading, spacing: AOMSpace.x1) {
            if review.mirrored {
                Label("Displays are mirrored. Stop mirroring and read again to move icons.", systemImage: "rectangle.on.rectangle")
                    .font(AOMFont.callout).foregroundStyle(AOMColor.warningText)
                    .fixedSize(horizontal: false, vertical: true)
            }
            if review.stale {
                Label(review.summary, systemImage: "arrow.clockwise")
                    .font(AOMFont.callout).foregroundStyle(AOMColor.textGuide)
            } else if !review.positions.isEmpty {
                HStack(spacing: AOMSpace.x3) {
                    if let screen = previewScreen {
                        MenuBarScreenReading(screen: screen, review: review, entries: shown)
                            .frame(width: 156, height: 30)
                            .accessibilityHidden(true)
                            .help("\(screen.name) · Last reported positions of Shown icons")
                    }
                    VStack(alignment: .leading, spacing: AOMSpace.x0_5) {
                        HStack(spacing: AOMSpace.x1) {
                            Image(systemName: review.hasWarning ? "exclamationmark.triangle.fill" : "display")
                                .foregroundStyle(review.hasWarning ? AOMColor.warningText : AOMColor.textGuide)
                                .accessibilityHidden(true)
                            Text(sample ? "Sample positions" : review.headline)
                                .font(AOMFont.headline)
                        }
                        Text(review.summary)
                            .foregroundStyle(review.hasWarning ? AOMColor.warningText : AOMColor.textGuide)
                            .fixedSize(horizontal: false, vertical: true)
                    }
                    Spacer(minLength: AOMSpace.x1)
                    if !expanded { obstructionLinks }
                    Button {
                        expanded.toggle()
                    } label: {
                        Label(expanded ? "Hide Details" : "Show Details", systemImage: expanded ? "chevron.up" : "chevron.down")
                            .frame(minHeight: AOMIcon.hitArea)
                            .contentShape(Rectangle())
                    }
                    .controlSize(.small)
                    .fixedSize()
                    .help("Check where macOS reported each Shown icon")
                    .accessibilityValue(expanded ? "Expanded" : "Collapsed")
                }
                if expanded { readings }
            }
            if !review.gaps.isEmpty {
                // 9.16.0: Read Again stands in the line that says how the read went.
                missingApps
            }
        }
        .font(AOMFont.callout)
        .onChange(of: review.screens) { _, _ in selectedDisplay = nil }
    }

    /// A diagram is meaningful only for one unambiguous display. The
    /// disclosure retains all screens and the unassigned readings.
    private var previewScreen: MenuBarPositionReview.Screen? {
        guard !review.mirrored, !review.stale else { return nil }
        if let selectedDisplay, expanded {
            return review.screens.first { $0.id == selectedDisplay }
        }
        return review.screens.count == 1 ? review.screens.first : nil
    }

    /// Don't bury the affected names in a disclosure. Three direct links
    /// stay compact; additional results open the full, grouped scan.
    @ViewBuilder private var obstructionLinks: some View {
        let affected = review.obstructions(in: shown)
        if !affected.isEmpty {
            AOMFlowLayout(spacing: AOMSpace.x1) {
                ForEach(affected.prefix(3)) { entry in
                    let name = entry.item.layoutLaneName
                    let detail = review.positions[entry.id]?.label ?? name
                    Button { select(entry) } label: {
                        HStack(spacing: AOMSpace.x1) {
                            Text(name).lineLimit(2).frame(maxWidth: 174, alignment: .leading)
                            Image(systemName: "arrow.up.forward").font(AOMFont.caption).accessibilityHidden(true)
                        }
                    }
                    .buttonStyle(AOMSoftButtonStyle())
                    .controlSize(.small)
                    .help(detail)
                    .accessibilityLabel("Select \(name), \(detail)")
                }
                if affected.count > 3 {
                    Button("Review All \(affected.count)") { selectedDisplay = nil; expanded = true }
                        .controlSize(.small)
                }
            }
        }
    }

    private var readings: some View {
        VStack(alignment: .leading, spacing: AOMSpace.x2) {
            Text("One shared layout. Select an icon to find it on the map.")
                .foregroundStyle(AOMColor.textGuide)
                .fixedSize(horizontal: false, vertical: true)
            let displays = review.screens.filter { !$0.mirrored }
            if displays.count > 1 {
                AOMPopUp("Readings on", selection: $selectedDisplay) {
                    Text("All Displays").tag(Optional<UInt32>.none)
                    ForEach(displays) { screen in
                        let n = shown.filter { review.positions[$0.id]?.screen?.id == screen.id }.count
                        Text("\(screen.name) (\(n))").tag(Optional(screen.id))
                    }
                }
                .controlSize(.small)
                .help("Filter only the readings. Icon positions are shared across displays.")
            }
            ForEach(displays.filter { selectedDisplay == nil || $0.id == selectedDisplay }) { screen in
                let entries = shown.filter { review.positions[$0.id]?.screen?.id == screen.id }
                if !entries.isEmpty {
                    row(screen.name, entries: entries)
                } else {
                    Text("\(screen.name): no positions reported")
                        .foregroundStyle(AOMColor.textGuide)
                }
            }
            ForEach([MenuBarPositionReview.State.edge, .outside, .missing, .mirrored], id: \.self) { state in
                let entries = shown.filter { review.positions[$0.id]?.state == state }
                if selectedDisplay == nil && !entries.isEmpty { row(state.rawValue, entries: entries) }
            }
        }
        .padding(.vertical, AOMSpace.x1)
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    private var shown: [MenuBarLayoutItem] { lanes[.shown] ?? [] }

    private func row(_ name: String, entries: [MenuBarLayoutItem]) -> some View {
        VStack(alignment: .leading, spacing: AOMSpace.x1) {
            Text("\(name) (\(entries.count))").font(AOMFont.callout.weight(.semibold))
                .fixedSize(horizontal: false, vertical: true)
            AOMFlowLayout {
                ForEach(entries) { entry in
                    let reading = review.positions[entry.id]
                    let overlaps = reading?.state == .notch
                    let label = MenuBarMap.accessibilityName(entry, in: lanes, review: review)
                    Button {
                        expanded = false
                        select(entry)
                    } label: {
                        HStack(spacing: AOMSpace.x1) {
                            MenuBarItemGlyph(item: entry.item, size: 16)
                            Text(entry.item.displayName).lineLimit(2).frame(maxWidth: 174)
                            if overlaps {
                                Label("Notch", systemImage: "exclamationmark.triangle")
                                    .foregroundStyle(AOMColor.warningText)
                            }
                        }
                        .frame(minHeight: 22)
                        .contentShape(Rectangle())
                    }
                    .controlSize(.small)
                    .help(label)
                    .accessibilityLabel(label)
                    .accessibilityHint("Selects this icon on the map")
                }
            }
        }
    }

    private var missingApps: some View {
        DisclosureGroup(isExpanded: $showGaps) {
            VStack(alignment: .leading, spacing: AOMSpace.x1) {
                ForEach([AOMMenuShelfProbe.Gap.Reason.partial, .deadline, .limit], id: \.self) { reason in
                    let names = review.gaps.filter { $0.reason == reason }.map(\.name)
                    if !names.isEmpty {
                        Text("\(reason.rawValue): \(names.joined(separator: ", "))")
                            .fixedSize(horizontal: false, vertical: true)
                    }
                }
                Text("These are apps, not a count of missing icons.")
                    .foregroundStyle(AOMColor.textGuide)
                    .fixedSize(horizontal: false, vertical: true)
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            .textSelection(.enabled)
        } label: {
            let n = review.gaps.count
            Label("\(n) app\(n == 1 ? "" : "s") not fully checked", systemImage: "exclamationmark.triangle")
                .foregroundStyle(AOMColor.warningText)
        }
    }
}

/// A narrow slice of the actual screen. The upper cutout and lower marks
/// share an X axis, so a mark is still readable when it intersects the notch.
/// Hidden lanes and missing positions never acquire a fabricated coordinate.
private struct MenuBarScreenReading: View {
    let screen: MenuBarPositionReview.Screen
    let review: MenuBarPositionReview
    let entries: [MenuBarLayoutItem]

    var body: some View {
        GeometryReader { geometry in
            let width = geometry.size.width
            ZStack(alignment: .topLeading) {
                RoundedRectangle(cornerRadius: AOMRadius.control, style: .continuous)
                    .fill(AOMColor.sunken)
                if let notch = screen.span(of: screen.geometry.notch, width: width) {
                    UnevenRoundedRectangle(bottomLeadingRadius: 3, bottomTrailingRadius: 3)
                        .fill(AOMColor.text)
                        .frame(width: notch.upperBound - notch.lowerBound, height: 10)
                        .offset(x: notch.lowerBound)
                }
                ForEach(entries) { entry in
                    if let reading = review.positions[entry.id], reading.screen?.id == screen.id,
                       let span = screen.span(of: entry.item.frame, width: width) {
                        let marked = reading.isObstructed
                        Capsule()
                            .fill(marked ? AOMColor.warningText : AOMColor.textGuide)
                            .frame(width: max(1, span.upperBound - span.lowerBound - 1), height: marked ? 13 : 8)
                            .offset(x: span.lowerBound, y: marked ? 12 : 17)
                    }
                }
            }
            .clipped()
        }
    }
}

/// 9.16.0: how the last read went, in one line: how many icons, how many apps
/// it couldn't read through, and when. A partial read and a whole one are told
/// apart in words, and reading again is beside them.
struct MenuBarReadSummary: Equatable {
    enum Outcome: Equatable { case reading, never, partial, whole, sample }
    let outcome: Outcome
    let icons: Int
    /// Apps, not icons: how many icons an unread app has isn't known.
    let unread: Int

    init(icons: Int, unread: Int, isComplete: Bool, isReading: Bool, wasRead: Bool, isSample: Bool = false) {
        self.icons = icons
        self.unread = unread
        outcome = isSample ? .sample : isReading ? .reading : !wasRead ? .never : isComplete && unread == 0 ? .whole : .partial
    }

    private var iconWords: String { icons == 1 ? "1 icon" : "\(icons) icons" }

    var text: String {
        switch outcome {
        case .reading: return "Reading the menu bar…"
        case .never: return "Not read yet"
        case .sample: return "Sample: \(iconWords)"
        case .whole: return "All read: \(iconWords)"
        case .partial:
            return unread == 0 ? "Partly read: \(iconWords), some may be missing"
                : "Partly read: \(iconWords), \(unread == 1 ? "1 app" : "\(unread) apps") not fully checked"
        }
    }

    var symbol: String {
        switch outcome {
        case .reading: return "arrow.triangle.2.circlepath"
        case .never: return "questionmark.circle"
        case .partial: return "exclamationmark.triangle"
        case .whole, .sample: return "checkmark.circle"
        }
    }
}

struct MenuBarReadLine: View {
    let summary: MenuBarReadSummary
    let read: Date?
    let again: () -> Void

    var body: some View {
        HStack(spacing: AOMSpace.x2) {
            Image(systemName: summary.symbol)
                .foregroundStyle(summary.outcome == .partial ? AOMColor.warningText : AOMColor.textGuide)
                .accessibilityHidden(true)
            Text(summary.text).aomText(AOMFont.callout, summary.outcome == .partial ? AOMColor.warningText : AOMColor.text)
                .fixedSize(horizontal: false, vertical: true)
            if let read, summary.outcome == .whole || summary.outcome == .partial {
                (Text(read, style: .relative) + Text(" ago")).aomText(AOMFont.callout.monospacedDigit(), AOMColor.textGuide).lineLimit(1)
            }
            if summary.outcome != .sample {
                Button("Read Icons Again", systemImage: "arrow.clockwise", action: again)
                    .disabled(summary.outcome == .reading)
                    .help("Read the menu bar again. No icon moves.")
            }
        }
        .accessibilityElement(children: .contain)
    }
}
