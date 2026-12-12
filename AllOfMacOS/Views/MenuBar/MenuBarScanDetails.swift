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
                Label("Shared display area. Stop mirroring and read again to move icons.", systemImage: "rectangle.on.rectangle")
                    .font(AOMFont.callout).foregroundStyle(AOMColor.warningText)
                    .fixedSize(horizontal: false, vertical: true)
            }
            if review.stale {
                Label(review.summary, systemImage: "arrow.clockwise")
                    .font(AOMFont.callout).foregroundStyle(AOMColor.textGuide)
            } else if !review.positions.isEmpty {
                DisclosureGroup(isExpanded: $expanded) {
                    readings
                } label: {
                    HStack(spacing: AOMSpace.x1) {
                        Label(sample ? "Sample positions" : "Shown at last read",
                              systemImage: review.hasWarning ? "exclamationmark.triangle" : "display")
                            .font(AOMFont.callout.weight(.medium))
                        Text(review.summary)
                            .foregroundStyle(review.hasWarning ? AOMColor.warningText : AOMColor.textGuide)
                            .fixedSize(horizontal: false, vertical: true)
                    }
                }
                .help("Check where macOS reported each Shown icon")
                if !expanded { obstructionLinks }
            }
            if !review.gaps.isEmpty { missingApps }
        }
        .font(AOMFont.callout)
        .onChange(of: review.screens) { _, _ in selectedDisplay = nil }
    }

    /// Don't bury the affected names in a disclosure. Three direct links
    /// stay compact; additional results open the full, grouped scan.
    @ViewBuilder private var obstructionLinks: some View {
        let affected = review.obstructions(in: shown)
        if !affected.isEmpty {
            AOMFlowLayout(spacing: AOMSpace.x2) {
                ForEach(affected.prefix(3)) { entry in
                    let name = entry.item.layoutLaneName
                    let detail = review.positions[entry.id]?.label ?? name
                    Button { select(entry) } label: {
                        HStack(spacing: AOMSpace.x1) {
                            Text(name).lineLimit(2).frame(maxWidth: 174, alignment: .leading)
                            Image(systemName: "arrow.up.left").accessibilityHidden(true)
                        }
                        .frame(minHeight: AOMIcon.hitArea)
                        .contentShape(Rectangle())
                    }
                    .buttonStyle(.borderless)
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
                Picker("Readings on", selection: $selectedDisplay) {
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
                Text("Read Icons Again retries the scan. Not every app has an icon.")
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
