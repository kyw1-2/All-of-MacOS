import AOMCore
import SwiftUI

// MARK: - Calculator and unit conversion

struct AOMCalculatorSplitCard: View {
    let expression: String
    let expressionLabel: String
    let answer: String
    let answerLabel: String

    var body: some View {
        HStack(spacing: 0) {
            VStack(spacing: 4) {
                Text(expression)
                    .font(AOMFont.hero.weight(.medium))
                    .lineLimit(1)
                    .minimumScaleFactor(0.75)
                    .help(expression)
                Text(expressionLabel)
                    .aomText(AOMFont.caption, AOMCraftColor.inkSecondary)
            }
            .frame(maxWidth: .infinity)

            Image(systemName: "arrow.right")
                .aomText(AOMFont.body.weight(.semibold), .tertiary)
                .frame(width: 28)

            VStack(spacing: 4) {
                Text(answer)
                    .font(AOMFont.pageDisplay.weight(.semibold))
                    .monospacedDigit()
                    .lineLimit(1)
                    .minimumScaleFactor(0.7)
                    .help(answer)
                Text(answerLabel)
                    .aomText(AOMFont.caption.weight(.medium), AOMCraftColor.inkSecondary)
            }
            .frame(maxWidth: .infinity)
        }
        .padding(.horizontal, 16)
        .frame(height: 92)
        .background(
            RoundedRectangle(cornerRadius: AOMRadius.card, style: .continuous)
                .fill(Color.primary.opacity(0.055))
        )
        .overlay(
            RoundedRectangle(cornerRadius: AOMRadius.card, style: .continuous)
                .strokeBorder(AOMCraftColor.hairline, lineWidth: 0.5)
        )
        .padding(.horizontal, 12)
        .padding(.vertical, 6)
    }
}

// MARK: - Window placement

/// Window Management 하위 화면용 실시간 16:10 미니 모니터 프리뷰
struct AOMWindowLayoutMiniPreview: View {
    let normalizedTarget: CGRect
    let title: String
    let shortcut: String?
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        VStack(spacing: 14) {
            Spacer()
            GeometryReader { geo in
                let w = geo.size.width
                let h = geo.size.height
                ZStack(alignment: .topLeading) {
                    RoundedRectangle(cornerRadius: AOMRadius.control, style: .continuous)
                        .fill(AOMColor.chromeHover)
                        .overlay(
                            RoundedRectangle(cornerRadius: AOMRadius.control, style: .continuous)
                                .strokeBorder(AOMCraftColor.hairline, lineWidth: 1)
                        )
                    // 미니 메뉴바
                    Rectangle()
                        .fill(Color.primary.opacity(0.08))
                        .frame(height: 10)
                        .clipShape(UnevenRoundedRectangle(topLeadingRadius: AOMRadius.control, topTrailingRadius: AOMRadius.control))

                    // 창 스냅 영역 애니메이션
                    let inset: CGFloat = 5
                    let usableW = w - inset * 2
                    let usableH = h - 10 - inset * 2
                    RoundedRectangle(cornerRadius: AOMRadius.well, style: .continuous)
                        .fill(Color.accentColor.opacity(0.24))
                        .overlay(
                            RoundedRectangle(cornerRadius: AOMRadius.well, style: .continuous)
                                .strokeBorder(Color.accentColor, lineWidth: 1.5)
                        )
                        .frame(
                            width: max(12, usableW * normalizedTarget.width),
                            height: max(12, usableH * normalizedTarget.height)
                        )
                        .offset(
                            x: inset + usableW * normalizedTarget.minX,
                            y: 10 + inset + usableH * normalizedTarget.minY
                        )
                        .animation(AOMCraftMotion.resolve(AOMCraftMotion.stackPush, reduceMotion: reduceMotion), value: normalizedTarget)
                }
            }
            .aspectRatio(16.0 / 10.0, contentMode: .fit)
            .frame(maxWidth: 260)

            VStack(spacing: 4) {
                Text(title)
                    .font(AOMFont.section)
                if let shortcut {
                    AOMCraftKeycap(text: shortcut)
                }
            }
            Spacer()
        }
        .padding(20)
    }
}

// MARK: - Current context and keyboard actions

/// The launcher owns Return and ⌘K. These buttons display the actual
/// commands, without installing competing shortcuts on the search field.
struct AOMLauncherFooterBar: View {
    let breadcrumbSymbol: String
    let breadcrumbPath: String
    var subject: (verb: String, target: String)? = nil
    let primaryTitle: String?
    var primaryDestructive = false
    var status: String? = nil
    var offersActions = true
    var actionsOpen = false
    var editing = false
    var quick: QuickButton? = nil
    var favorite: AOMIconButton? = nil
    /// 8.11 (UX-01): the last command's result, in the breadcrumb's place.
    var feedback: LauncherFeedback? = nil
    let onPrimary: () -> Void
    let onActionsPanel: () -> Void
    /// 9.3 (U8): while something is recorded or pasted in turn, its key.
    @ObservedObject private var running = AOMRunningKeys.shared

    /// An existing alternate action now takes a single click. ⌘K still
    /// lists the complete set and remains the fallback on compact panels.
    struct QuickButton: View {
        let choice: QuickCommandPalette.QuickChoice
        let perform: () -> Void

        var body: some View {
            Button(action: perform) {
                HStack(spacing: AOMSpace.x1) {
                    Text(choice.verb)
                        .aomText(AOMFont.callout.weight(.medium), AOMColor.textGuide)
                        .lineLimit(1)
                    AOMCraftKeycap(text: "⌘↩")
                }
                .padding(.horizontal, AOMSpace.x1)
                .frame(minHeight: AOMSize.tokenHeight)
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .aomCalmHover(radius: AOMRadius.well)
            .fixedSize()
            .help("\(choice.verb) (⌘↩)")
            .accessibilityLabel("\(choice.verb), \(choice.subject), Command Return")
#if DEBUG || AOM_INTERNAL_PREVIEWS
            .aomPreviewSection("launcher.quick", ["kind": choice.role.rawValue, "key": "⌘↩"])
#endif
        }
    }

    var body: some View {
        HStack(spacing: AOMSpace.x2) {
            if let feedback {
                feedbackLine(feedback)
            } else {
                if let favorite {
                    favorite
                } else {
                    Image(systemName: breadcrumbSymbol)
                        .aomText(AOMFont.callout.weight(.medium), AOMCraftColor.inkSecondary)
                        .frame(width: AOMIcon.hitArea)
                        .accessibilityHidden(true)
                }
                Text(breadcrumbPath)
                    .aomText(AOMFont.callout, AOMColor.textGuide)
                    .lineLimit(1)
                    .truncationMode(.middle)
                    .help(breadcrumbPath)
            }
            Spacer(minLength: 0)
            if let status {
                Text(status)
                    .aomText(AOMFont.callout.weight(.medium), AOMColor.textGuide)
                    .lineLimit(1).layoutPriority(1)
            } else if let primaryTitle {
                if let hint = running.hints.first {
                    HStack(spacing: AOMSpace.x1) {
                        Text(hint.title).aomText(AOMFont.callout.weight(.medium), AOMColor.textGuide)
                        AOMCraftKeycap(text: hint.keys)
                    }
                    .lineLimit(1)
                    .fixedSize()
                    .accessibilityElement(children: .combine)
                } else if let quick {
                    quick
                }
                Button(role: primaryDestructive ? .destructive : nil, action: onPrimary) {
                    HStack(spacing: AOMSpace.x2) {
                        Text(primaryTitle)
                            .aomText(AOMFont.callout.weight(.semibold), primaryDestructive ? AOMColor.dangerText : AOMCraftColor.ink)
                            .lineLimit(1)
                        AOMCraftKeycap(text: "↩").fixedSize()
                    }
                    .padding(.horizontal, AOMSpace.x2)
                    .frame(minHeight: AOMSize.tokenHeight)
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .aomCalmHover(radius: AOMRadius.well)
                .layoutPriority(1)
                .help(primaryTitle)
                .accessibilityLabel(subject.map { "\($0.verb) \($0.target), Return" } ?? "\(primaryTitle), Return")
            }
            if offersActions {
                Divider().frame(height: AOMSpace.x4)
                Button(action: onActionsPanel) {
                    HStack(spacing: AOMSpace.x1) {
                        Text(editing ? "Back to Actions" : actionsOpen ? "Back" : "Actions")
                            .aomText(AOMFont.callout.weight(.medium), AOMColor.textGuide)
                        AOMCraftKeycap(text: editing ? "esc" : "⌘K")
                    }
                    .fixedSize()
                    .padding(.horizontal, AOMSpace.x1)
                    .frame(minHeight: AOMSize.tokenHeight)
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .aomCalmHover(radius: AOMRadius.well)
                .help(editing ? "Back to actions (Esc)" : actionsOpen ? "Close actions (⌘K)" : "Show actions (⌘K)")
                .accessibilityLabel(editing ? "Back to actions, Escape" : actionsOpen ? "Close actions, command K" : "Actions, command K")
            }
        }
        .padding(.horizontal, AOMSpace.x4)
        .frame(height: PaletteMetrics.actionBarHeight)
        .background(AOMCraftColor.well)
        .overlay(alignment: .top) { AOMDivider() }
    }

    /// ✓ and the result, ⚠ and the reason, or a spinner and the verb.
    /// Reduce Motion shows an hourglass instead of the spinner.
    @ViewBuilder
    private func feedbackLine(_ feedback: LauncherFeedback) -> some View {
        HStack(spacing: AOMSpace.x2) {
            switch feedback.kind {
            case .running:
                if AOMMotion.systemReduceMotion {
                    Image(systemName: "hourglass").aomText(AOMFont.callout.weight(.semibold), AOMColor.textGuide)
                } else {
                    ProgressView().controlSize(.small)
                }
            case .success:
                Image(systemName: "checkmark.circle.fill").aomText(AOMFont.callout.weight(.semibold), AOMColor.successText)
            case .failure:
                Image(systemName: "exclamationmark.triangle.fill").aomText(AOMFont.callout.weight(.semibold), AOMColor.warningText)
            }
            Text(feedback.text)
                .aomText(AOMFont.callout.weight(.medium), feedback.kind == .failure ? AOMColor.warningText : AOMCraftColor.ink)
                .lineLimit(1)
                .truncationMode(.tail)
                .help(feedback.text)
        }
        .frame(minWidth: AOMIcon.hitArea, alignment: .leading)
        .transition(.opacity)
        .accessibilityElement(children: .combine)
    }
}
