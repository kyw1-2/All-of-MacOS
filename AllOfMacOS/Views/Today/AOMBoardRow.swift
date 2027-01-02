import AOMCore
import SwiftUI

/// One line for one thing, as an airport board gives a flight (9.0-p; N014):
/// the time, the name with where or how after it,
/// and a word or a button at the end. Today gives a place its own line.
/// The panel and the activity log keep the compact, single-line layout.
struct AOMBoardLine<End: View>: View {
    let time: String
    let title: String
    var detail = ""
    var past = false
    /// The menu bar's Now page.
    var compact = false
    var agendaKind: AOMBoardItem.Kind?
    /// 9.24: Today's lines under its lead: the kind's dot, and name and place on one line.
    var dense = false
    @ViewBuilder let end: End

    var body: some View {
        HStack(spacing: compact ? AOMSpace.x2 : AOMSpace.x3) {
            Text(time)
                .aomText(AOMFont.body.monospacedDigit(), AOMColor.textGuide)
                .frame(width: compact ? AOMSize.boardTimeCompact : AOMSize.boardTime, alignment: .leading)
                // The dot the day's line below has before the same name.
                .overlay(alignment: .trailing) {
                    if let agendaKind {
                        Circle()
                            .fill(AOMTint.Day(agendaKind).color.opacity(past ? 0.4 : 1))
                            .frame(width: AOMIcon.dot, height: AOMIcon.dot)
                            .accessibilityHidden(true)
                    }
                }
            let words = agendaKind == nil || dense
                ? AnyLayout(HStackLayout(alignment: .firstTextBaseline, spacing: AOMSpace.x2))
                : AnyLayout(VStackLayout(alignment: .leading, spacing: AOMSpace.x0_5))
            words {
                Text(title)
                    .aomText(compact || dense ? AOMFont.body.weight(.medium) : AOMFont.headline.weight(.semibold), past ? AOMColor.textGuide : AOMColor.text)
                    .layoutPriority(1)
                if !detail.isEmpty { Text(detail).aomText(AOMFont.callout, AOMColor.textGuide) }
            }
            Spacer(minLength: AOMSpace.x2)
            end
        }
        .lineLimit(1)
        .padding(.horizontal, AOMSpace.x2)
        .frame(minHeight: compact || dense ? AOMSize.boardRowCompact : agendaKind == nil ? AOMSize.boardRow : AOMSize.rowDouble + AOMSpace.x3)
        .contentShape(Rectangle())
    }
}

/// A line of what is on, next or past; a click opens it where it lives.
struct AOMBoardRow: View {
    let item: AOMBoardItem
    var now = Date()
    /// The menu bar's Now page: smaller, with where or how in the tip.
    var compact = false
    /// 9.24: under Today's lead.
    var dense = false
    var open: (() -> Void)?
    /// 9.8: a file to come back to is done or moved on from its row. The first
    /// has a button of its own.
    var actions: (@MainActor () -> [AOMBarAction])?

    var body: some View {
        if let actions {
            HStack(spacing: 0) {
                row
                if !compact { AOMRowActions(target: "File", symbols: Array(actions().prefix(1)), actions: actions) }
            }
            .aomActionMenu(ring: AOMRadius.control, actions)
        } else {
            row
        }
    }

    @ViewBuilder private var row: some View {
        let ending = AOMTodayBoard.ending(of: item, now: now)
        // How far off a day is ends its line; it is said once.
        let detail = item.detail == ending ? "" : item.detail
        let line = AOMBoardLine(time: item.timeLabel(now: now), title: item.title, detail: compact ? "" : detail,
                                past: item.status == .past, compact: compact, agendaKind: compact || dense ? nil : item.kind, dense: dense) {
            switch item.status {
            case .now, .waiting, .due: AOMBoardStatus(status: item.status)
            case .planned, .past: Text(ending).aomText(AOMFont.callout.monospacedDigit(), AOMColor.textGuide).fixedSize()
            }
        }
        // A line with nothing to open is no button, and reads as well as one.
        Group {
            if let open { Button(action: open) { line }.buttonStyle(AOMRowButtonStyle()) } else { line }
        }
        // The name too: a long one is cut, on the menu bar's page most of all (9.3.1).
        .help([item.title, detail].filter { !$0.isEmpty }.joined(separator: AOMMeta.separator))
        .accessibilityElement(children: .ignore)
        .accessibilityLabel([item.timeLabel(now: now), item.title, detail, ending].filter { !$0.isEmpty }.joined(separator: ", "))
        .accessibilityAddTraits(.aomIf(open != nil, .isButton))
    }
}

/// The status word in a soft pill: Now and Waiting in the accent's and
/// green's ink, Due in orange.
struct AOMBoardStatus: View {
    let status: AOMBoardItem.Status
    @Environment(\.aomContrast) private var contrast

    private var tone: AOMTone {
        switch status {
        case .now: .info
        case .waiting: .success
        case .due: .warning
        case .planned, .past: .neutral
        }
    }

    var body: some View {
        Text(status.word)
            .font(AOMFont.badge)
            .foregroundStyle(tone.textColor)
            .padding(.horizontal, AOMSpace.x2)
            .frame(height: AOMSize.tokenHeight)
            .background(Capsule().fill(tone.wash(increasedContrast: contrast == .increased)))
            .fixedSize()
    }
}
