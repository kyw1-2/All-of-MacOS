import AOMCore
import SwiftUI

/// 9.0 (redesign spec, Today › "다음" board; Flighty's one line per flight):
/// a departure board row. The time in Expanded figures, what, where or how,
/// and the state in a word. In progress draws a 2 pt accent rule on the
/// left; a past row is set in the guide colour; selected takes the system
/// selection. The status is always a word; its colour only repeats it.
struct AOMBoardRow: View {
    let item: AOMBoardItem
    var now = Date()
    var selected = false
    /// The menu bar's Now page: one line, smaller time.
    var compact = false
    var open: (() -> Void)?

    @State private var hovering = false

    private var past: Bool { item.status == .past }

    var body: some View {
        Button { open?() } label: {
            HStack(alignment: .center, spacing: compact ? AOMSpace.x2 : AOMSpace.x3) {
                Text(item.timeLabel(now: now))
                    .font(compact ? AOMFont.metric : AOMFont.boardValue)
                    .foregroundStyle(past ? AOMColor.textGuide : AOMColor.text)
                    .frame(width: compact ? AOMSize.boardTimeCompact : AOMSize.boardTime, alignment: .leading)
                    .lineLimit(1)
                VStack(alignment: .leading, spacing: 1) {
                    Text(item.title)
                        .font(compact ? AOMFont.body : AOMFont.headline)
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
                AOMBoardStatus(status: item.status)
            }
            .padding(.leading, AOMSpace.x3)
            .padding(.trailing, AOMSpace.x2)
            .frame(minHeight: compact ? AOMSize.rowDetail : AOMSize.boardRow)
            .background(alignment: .leading) {
                if item.status == .now {
                    Rectangle().fill(AOMColor.accent).frame(width: AOMSize.boardRule).padding(.vertical, AOMSpace.x2)
                }
            }
            .background(RoundedRectangle(cornerRadius: AOMRadius.well, style: .continuous)
                .fill(selected ? AOMColor.selection.opacity(0.2) : hovering ? AOMColor.groupHover : Color.clear))
            .contentShape(Rectangle())
        }
        .buttonStyle(AOMBoardPressStyle())
        .disabled(open == nil)
        .onHover { hovering = $0 && open != nil }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("\(item.timeLabel(now: now)), \(item.title)\(item.detail.isEmpty ? "" : ", \(item.detail)"), \(item.status.word)")
        .accessibilityAddTraits(selected ? .isSelected : [])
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

private struct AOMBoardPressStyle: ButtonStyle {
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .scaleEffect(configuration.isPressed && !reduceMotion ? AOMMotion.pressScale : 1)
            .animation(reduceMotion ? nil : AOMMotion.hoverCurve, value: configuration.isPressed)
    }
}
