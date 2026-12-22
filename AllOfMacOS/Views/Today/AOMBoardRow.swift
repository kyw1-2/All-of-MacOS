import AOMCore
import SwiftUI

/// 9.0 (redesign spec, Today › "다음" board; Flighty's one line per flight):
/// one line for one thing — the time, a rule in its kind's colour (Calendar's
/// own way of telling events apart), what, and where or how. A word at the
/// end says it is going on, waiting or due; a planned row needs none, so the
/// list is no longer a column of "Planned". A past row steps back.
struct AOMBoardRow: View {
    let item: AOMBoardItem
    var now = Date()
    /// The menu bar's Now page: one line, smaller time.
    var compact = false
    var open: (() -> Void)?

    @State private var hovering = false

    private var past: Bool { item.status == .past }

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
        Button { open?() } label: {
            HStack(alignment: .center, spacing: compact ? AOMSpace.x2 : AOMSpace.x3) {
                Text(item.timeLabel(now: now))
                    .font(compact ? AOMFont.metric : AOMFont.boardValue)
                    .foregroundStyle(past ? AOMColor.textGuide : AOMColor.text)
                    .frame(width: compact ? AOMSize.boardTimeCompact : AOMSize.boardTime, alignment: .trailing)
                    .lineLimit(1)
                    .minimumScaleFactor(0.8)
                Capsule().fill(kindColor.opacity(past ? 0.35 : 1))
                    .frame(width: AOMSize.boardKindRule.width, height: AOMSize.boardKindRule.height)
                    .accessibilityHidden(true)
                VStack(alignment: .leading, spacing: 1) {
                    Text(item.title)
                        .font(compact ? AOMFont.body.weight(.medium) : AOMFont.headline.weight(.semibold))
                        .foregroundStyle(past ? AOMColor.textGuide : AOMColor.text)
                        .lineLimit(1)
                    if !item.detail.isEmpty {
                        Text(item.detail)
                            .font(AOMFont.caption)
                            .foregroundStyle(AOMColor.textGuide)
                            .lineLimit(1)
                    }
                }
                Spacer(minLength: AOMSpace.x2)
                if item.status != .planned { AOMBoardStatus(status: item.status) }
            }
            .padding(.trailing, AOMSpace.x2)
            .frame(minHeight: compact ? AOMSize.rowDetail : AOMSize.boardRow)
            .background(RoundedRectangle(cornerRadius: AOMRadius.well, style: .continuous)
                .fill(hovering ? AOMColor.rowHover : Color.clear))
            .contentShape(Rectangle())
        }
        .buttonStyle(LauncherChipPressStyle())
        .disabled(open == nil)
        .onHover { hovering = $0 && open != nil }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("\(item.timeLabel(now: now)), \(item.title)\(item.detail.isEmpty ? "" : ", \(item.detail)"), \(item.status.word)")
    }
}

/// The status word in a soft pill: Now and Waiting in the accent's and
/// green's ink, Due in orange, Planned and Past grey.
struct AOMBoardStatus: View {
    let status: AOMBoardItem.Status
    @Environment(\.colorSchemeContrast) private var contrast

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
