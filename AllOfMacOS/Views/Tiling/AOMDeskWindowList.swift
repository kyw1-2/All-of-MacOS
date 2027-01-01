import AOMCore
import SwiftUI

/// 9.16.0: every window that can be placed, by display, app and title, beside
/// the picture of the displays. A window behind others, or two with one name,
/// can be found and chosen here; what is chosen in one is chosen in both.
struct AOMDeskWindowList: View {
    struct Row: Identifiable, Equatable {
        let id: Int
        let bundleID: String
        let title: String
        let app: String
        /// "Left Half · 756 × 875", and "1 of 2" where the name isn't enough.
        let detail: String
    }

    struct Group: Identifiable, Equatable {
        let id: Int
        let display: String
        let rows: [Row]
    }

    let groups: [Group]
    let total: Int
    let showsDisplays: Bool
    @Binding var query: String
    @Binding var chosen: Int?
    /// Return: to the picture, whose arrows place the window.
    let place: () -> Void
    @FocusState private var focused: Bool

    /// The front window first on each display; `place`: the named place it stands in.
    static func groups(_ windows: [AOMDesk.Window], displays: [(id: Int, name: String)], query: String,
                       home: (AOMDesk.Window) -> Int?, place: (AOMDesk.Window) -> String?) -> [Group] {
        let words = query.split(whereSeparator: \.isWhitespace).map(String.init)
        var seen: [String: Int] = [:], twins: [String: Int] = [:]
        func key(_ window: AOMDesk.Window) -> String { window.bundleID + "\n" + window.title }
        for window in windows { twins[key(window), default: 0] += 1 }
        var rows: [Int: [Row]] = [:]
        for window in windows.reversed() {
            let of = twins[key(window)] ?? 1
            seen[key(window), default: 0] += 1
            let size = "\(Int(window.frame.width)) × \(Int(window.frame.height))"
            let name = window.title.isEmpty ? window.app : window.title
            let detail = [window.title.isEmpty ? nil : window.app, of > 1 ? "\(seen[key(window)] ?? 1) of \(of)" : nil, place(window), size]
                .compactMap { $0 }.joined(separator: " · ")
            guard let display = home(window) else { continue }
            let text = [name, window.app, displays.first { $0.id == display }?.name].compactMap { $0 }.joined(separator: " ")
            guard words.allSatisfy({ text.localizedStandardContains($0) }) else { continue }
            rows[display, default: []].append(Row(id: window.id, bundleID: window.bundleID, title: name, app: window.app, detail: detail))
        }
        return displays.compactMap { display in rows[display.id].map { Group(id: display.id, display: display.name, rows: $0) } }
    }

    var body: some View {
        VStack(alignment: .leading, spacing: AOMSpace.x2) {
            HStack(spacing: AOMSpace.x3) {
                Text("Open Windows").aomText(AOMFont.headline, AOMColor.text).accessibilityAddTraits(.isHeader)
                Text("\(total)").aomText(AOMFont.callout.monospacedDigit(), AOMColor.textGuide)
                Spacer(minLength: AOMSpace.x2)
                TextField("Search these windows", text: $query)
                    .accessibilityLabel("Search the open windows")
                    .aomSearchBox($query)
                    .frame(maxWidth: 260)
                    .onKeyPress(.downArrow) { step(1) ? .handled : .ignored }
                    .onKeyPress(.upArrow) { step(-1) ? .handled : .ignored }
                    .onSubmit { if step(0) { place() } }
            }
            if groups.isEmpty {
                Text("No open window has “\(query)” in its title, app or display.")
                    .aomText(AOMFont.callout, AOMColor.textGuide)
                    .frame(maxWidth: .infinity, minHeight: AOMSize.rowDetail, alignment: .leading)
            } else {
                VStack(alignment: .leading, spacing: AOMSpace.x0_5) {
                    ForEach(groups) { group in
                        if showsDisplays {
                            Text(group.display).aomText(AOMFont.caption.weight(.semibold), AOMColor.textGuide)
                                .padding(.horizontal, AOMSpace.x2).padding(.top, AOMSpace.x1)
                                .accessibilityAddTraits(.isHeader)
                        }
                        ForEach(group.rows) { row($0, on: group.display) }
                    }
                }
                .focusable()
                .focusEffectDisabled()
                .focused($focused)
                .onKeyPress(phases: [.down, .repeat]) { press in
                    switch press.key {
                    case .downArrow: return step(1) ? .handled : .ignored
                    case .upArrow: return step(-1) ? .handled : .ignored
                    case .return where chosen != nil: place(); return .handled
                    default: return .ignored
                    }
                }
                .accessibilityElement(children: .contain)
                .accessibilityLabel("Open windows")
                Text("↑ and ↓ choose a window. Return, then an arrow key, places it.")
                    .aomText(AOMFont.caption, AOMColor.textGuide)
            }
        }
        .padding(AOMSpace.x3)
        .frame(maxWidth: .infinity, alignment: .leading)
        .aomCardBackground()
    }

    private func row(_ row: Row, on display: String) -> some View {
        let isChosen = chosen == row.id
        return Button { chosen = row.id; focused = true } label: {
            HStack(spacing: AOMSpace.x2) {
                AOMDeskIcon(bundleID: row.bundleID).frame(width: AOMIcon.row, height: AOMIcon.row).accessibilityHidden(true)
                Text(row.title).aomText(AOMFont.body.weight(isChosen ? .semibold : .regular), AOMColor.text).lineLimit(1).truncationMode(.middle)
                Spacer(minLength: AOMSpace.x3)
                Text(row.detail).aomText(AOMFont.callout.monospacedDigit(), AOMColor.textGuide).lineLimit(1).layoutPriority(1)
            }
            .padding(.horizontal, AOMSpace.x2)
            .frame(minHeight: AOMSize.rowStandard)
            .background { if isChosen { AOMRowPlate(selected: true) } }
            .overlay {
                if isChosen, focused, AOMFocusVisibility.shared.keyboardDriven {
                    RoundedRectangle(cornerRadius: AOMRadius.well, style: .continuous).strokeBorder(AOMColor.accent, lineWidth: 2)
                }
            }
            .contentShape(Rectangle())
        }
        .buttonStyle(AOMRowButtonStyle())
        .help("\(row.title), \(row.detail), \(display)")
        .accessibilityLabel("\(row.title), \(row.detail)\(showsDisplays ? ", \(display)" : "")")
        .accessibilityAddTraits(.aomSelected(isChosen))
    }

    /// 0: the one chosen, or the first. False when nothing is listed.
    private func step(_ offset: Int) -> Bool {
        guard (NSApp.keyWindow?.firstResponder as? NSTextView)?.hasMarkedText() != true else { return false }
        let ids = groups.flatMap(\.rows).map(\.id)
        guard !ids.isEmpty else { return false }
        guard let at = chosen.flatMap(ids.firstIndex(of:)) else { chosen = ids[0]; return true }
        chosen = ids[min(max(at + offset, 0), ids.count - 1)]
        return true
    }
}
