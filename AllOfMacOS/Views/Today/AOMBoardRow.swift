import AOMCore
import SwiftUI

/// One line for one thing, as an airport board gives a flight (9.0-p; N014):
/// the time, a rule in its kind's colour, the name with where or how after it,
/// and a word or a button at the end. Nothing wraps; a long place gives way
/// to the name.
struct AOMBoardLine<End: View>: View {
    let time: String
    let color: Color
    let title: String
    var detail = ""
    var past = false
    /// The menu bar's Now page.
    var compact = false
    @ViewBuilder let end: End

    var body: some View {
        HStack(spacing: compact ? AOMSpace.x2 : AOMSpace.x3) {
            Text(time)
                .aomText(compact ? AOMFont.metric : AOMFont.boardValue, past ? AOMColor.textGuide : AOMColor.text)
                .minimumScaleFactor(0.8)
                .frame(width: compact ? AOMSize.boardTimeCompact : AOMSize.boardTime, alignment: .leading)
            Capsule().fill(color.opacity(past ? 0.35 : 1))
                .frame(width: AOMSize.boardKindRule.width, height: AOMSize.boardKindRule.height)
                .accessibilityHidden(true)
            HStack(alignment: .firstTextBaseline, spacing: AOMSpace.x2) {
                Text(title)
                    .aomText(compact ? AOMFont.body.weight(.medium) : AOMFont.headline.weight(.semibold), past ? AOMColor.textGuide : AOMColor.text)
                    .layoutPriority(1)
                if !detail.isEmpty { Text(detail).aomText(AOMFont.callout, AOMColor.textGuide) }
            }
            Spacer(minLength: AOMSpace.x2)
            end
        }
        .lineLimit(1)
        .padding(.horizontal, AOMSpace.x2)
        .frame(minHeight: compact ? AOMSize.boardRowCompact : AOMSize.boardRow)
        .contentShape(Rectangle())
    }
}

/// A line of what is on, next or past; a click opens it where it lives.
struct AOMBoardRow: View {
    let item: AOMBoardItem
    var now = Date()
    /// The menu bar's Now page: smaller, with where or how in the tip.
    var compact = false
    var open: (() -> Void)?

    private var kindColor: Color {
        switch item.kind {
        case .event: AOMTint.orange.bottomColor
        case .focus: AOMTint.indigo.bottomColor
        case .dday: AOMTint.rose.bottomColor
        case .agent: AOMTint.green.bottomColor
        case .automation: AOMTint.amber.bottomColor
        }
    }

    var body: some View {
        let ending = AOMTodayBoard.ending(of: item, now: now)
        // How far off a day is ends its line; it is said once.
        let detail = item.detail == ending ? "" : item.detail
        Button { open?() } label: {
            AOMBoardLine(time: item.timeLabel(now: now), color: kindColor, title: item.title, detail: compact ? "" : detail,
                         past: item.status == .past, compact: compact) {
                switch item.status {
                case .now, .waiting, .due: AOMBoardStatus(status: item.status)
                case .planned, .past: Text(ending).aomText(AOMFont.callout.monospacedDigit(), AOMColor.textGuide).fixedSize()
                }
            }
        }
        .buttonStyle(AOMRowButtonStyle())
        .disabled(open == nil)
        .help(detail)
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
