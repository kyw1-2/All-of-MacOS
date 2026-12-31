import AOMCore
import SwiftUI

/// 7.30 (design spec v2, "tool windows"): the layout every tool window shares,
/// so Archives, Convert Media, Compare Files and 2FA Codes read as one app
/// with the Files tools instead of four plain forms:
///
/// - a **bar** on the canvas: the sources and the one primary action;
/// - one **focal line** at Title (22 pt): the object or the number the window
///   is about, never the window's own name again, with a Callout detail beside it and help behind ⓘ;
/// - the **work** in a section card;
/// - a **status line** at the bottom (progress, the last result).
///
/// Spacing comes from `AOMSpace`, type from `AOMFont`; there are no caption
/// sentences in the chrome (help is the ⓘ popover).
struct AOMToolScaffold<Bar: View, Content: View, Status: View>: View {
    var focus: String?
    var focusDetail: String?
    /// 7.37 (D5): what VoiceOver reads for a figure made of symbols
    /// (Compare Files' "−1  +2" is "1 line removed, 2 added").
    var focusLabel: String?
    var focusFont: Font = AOMFont.focus
    var help: String?
    var helpTopic: String?
    /// The status line is drawn only while it has something to say (an
    /// empty line under a divider read as unfinished).
    var showsStatus = true
    /// 9.3 (U1): what takes a while is in the status line's place, from its first
    /// second until the next thing is done.
    var job: AOMJob?
    /// 9.15: the tools stand on the focal line. For a window with one small
    /// button, which had an empty row to itself.
    var barOnFocus = false
    @ViewBuilder var bar: Bar
    @ViewBuilder var content: Content
    @ViewBuilder var status: Status

    init(focus: String? = nil, detail: String? = nil, focusLabel: String? = nil, focusFont: Font = AOMFont.focus,
         help: String? = nil, helpTopic: String? = nil, showsStatus: Bool = true, job: AOMJob? = nil, barOnFocus: Bool = false,
         @ViewBuilder bar: () -> Bar,
         @ViewBuilder content: () -> Content,
         @ViewBuilder status: () -> Status = { EmptyView() }) {
        self.focus = focus
        self.focusDetail = detail
        self.focusLabel = focusLabel
        self.focusFont = focusFont
        self.help = help
        self.helpTopic = helpTopic
        self.showsStatus = showsStatus
        self.job = job
        self.barOnFocus = barOnFocus
        self.bar = bar()
        self.content = content()
        self.status = status()
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            if !barOnFocus || focus == nil {
                HStack(spacing: AOMSpace.x2) {
                    bar
                    // 9.5.8: without a focal line ⓘ stands with the tools. It had a
                    // whole empty row to itself.
                    if focus == nil, let help { AOMInfoButton(help, topic: helpTopic, textStyle: AOMFont.callout) }
                }
                .controlSize(.regular)
                .padding(.horizontal, AOMSpace.x4)
                .padding(.vertical, AOMSpace.x3)
                AOMDivider()
            }
            VStack(alignment: .leading, spacing: AOMSpace.x3) {
                if let focus {
                    HStack(alignment: .firstTextBaseline, spacing: AOMSpace.x2) {
                        Text(focus).font(focusFont).foregroundStyle(AOMColor.text)
                            .lineLimit(1).truncationMode(.middle)
                            .help(focus)
                            .accessibilityAddTraits(.isHeader)
                            .accessibilityLabel(focusLabel ?? focus)
                        if let focusDetail, !focusDetail.isEmpty {
                            Text(focusDetail).font(AOMFont.callout).foregroundStyle(AOMColor.textGuide)
                                .lineLimit(1).help(focusDetail)
                        }
                        Spacer(minLength: AOMSpace.x2)
                        if barOnFocus { bar.controlSize(.regular) }
                        if let help { AOMInfoButton(help, topic: helpTopic, textStyle: AOMFont.callout) }
                    }
                    // On the line the sections' titles and rows start on.
                    .padding(.horizontal, AOMSpace.rowInset)
                }
                content
            }
            .padding([.horizontal, .top], AOMSpace.x4)
            // 9.16: a list runs on to the edge and rests above it. It was cut
            // off over an empty strip.
            .safeAreaPadding(.bottom, AOMSpace.x4)
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
            if let job { AOMJobFoot(job: job) { statusLine } } else { statusLine }
        }
        .background(AOMColor.canvas)
    }

    @ViewBuilder private var statusLine: some View {
        if showsStatus { AOMToolStatusLine { status } }
    }
}

/// The bottom line of a tool window: Callout, guide ink, one row high. Empty
/// when there is nothing to report, so the window doesn't jump.
struct AOMToolStatusLine<Content: View>: View {
    @ViewBuilder var content: Content

    var body: some View {
        VStack(spacing: 0) {
            AOMDivider()
            HStack(spacing: AOMSpace.x2) { content }
                .aomText(AOMFont.callout, AOMColor.textGuide)
                .lineLimit(1)
                .padding(.horizontal, AOMSpace.x4)
                .frame(maxWidth: .infinity, minHeight: AOMSize.actionBarHeight, alignment: .leading)
        }
    }
}

/// A list in a tool window: the rows on the card surface, hairlines between
/// them, an empty state inside the card when there is nothing yet.
struct AOMToolListCard<Content: View, Empty: View>: View {
    let title: String
    var detail: String?
    var isEmpty: Bool
    @ViewBuilder var content: Content
    @ViewBuilder var empty: Empty

    init(_ title: String, detail: String? = nil, isEmpty: Bool,
         @ViewBuilder content: () -> Content, @ViewBuilder empty: () -> Empty) {
        self.title = title
        self.detail = detail
        self.isEmpty = isEmpty
        self.content = content()
        self.empty = empty()
    }

    var body: some View {
        AOMSection(title, detail: detail, fillsHeight: true) {
            if isEmpty {
                empty.frame(maxWidth: .infinity, minHeight: 160)
            } else {
                content
            }
        }
    }
}

/// A file or folder chosen as a tool's source: its icon, the role word over
/// the name. One button, so the whole well picks again.
struct AOMSourceWell: View {
    let role: String
    let url: URL?
    var symbol = "doc"
    var placeholder = "Choose…"
    let choose: () -> Void
    @State private var hovering = false
    @Environment(\.aomContrast) private var contrast

    // 7.38: the name, symbol, border and texts as typed values, the label on
    // its own (0.7–1.2 s to type-check as one chain).
    private var shape: RoundedRectangle { RoundedRectangle(cornerRadius: AOMRadius.well, style: .continuous) }
    private var name: String { url?.lastPathComponent ?? placeholder }
    private var iconName: String { url == nil ? symbol : (url!.hasDirectoryPath ? "folder" : symbol) }
    private var border: Color { contrast == .increased ? AOMColor.strongLine : AOMColor.hairline }
    private var borderWidth: CGFloat { contrast == .increased ? CGFloat(1) : CGFloat(0.5) }
    private var accessibilityText: LocalizedStringKey { "\(role): \(name)" }
    private var tooltip: String { url?.path ?? "Choose the \(role.lowercased())" }

    private var label: some View {
        HStack(spacing: AOMSpace.x2) {
            Image(systemName: iconName)
                .aomText(AOMFont.body, AOMColor.textSecondary)
                .frame(width: AOMIcon.row)
            VStack(alignment: .leading, spacing: 0) {
                Text(role).font(AOMFont.badge).foregroundStyle(AOMColor.textGuide)
                Text(name)
                    .aomText(AOMFont.body, url == nil ? AOMColor.textGuide : AOMColor.text)
                    .lineLimit(1).truncationMode(.middle)
            }
            Spacer(minLength: 0)
            Image(systemName: "chevron.up.chevron.down")
                .aomText(AOMFont.badge, hovering ? AOMColor.textSecondary : AOMColor.textTertiary)
        }
        .padding(.horizontal, AOMSpace.x2)
        .padding(.vertical, AOMSpace.x1)
        .frame(maxWidth: .infinity, alignment: .leading)
        // 7.30.0 review: a well on the surface with a hairline, not the
        // default bezel (which read as an oversized push button).
        .background(AOMColor.surface, in: shape)
        .overlay { shape.strokeBorder(border, lineWidth: borderWidth) }
        .contentShape(shape)
    }

    var body: some View {
        Button(action: choose) {
            label
        }
        .buttonStyle(.plain)
        .onHover { hovering = $0 }
        .aomAnimation(.quick, value: hovering)
        .accessibilityLabel(accessibilityText)
        .help(tooltip)
    }
}

/// 7.30 (design spec v2, copy): a short note in the chrome, at most 60
/// characters, with the full explanation behind ⓘ. Replaces caption
/// sentences that read like documentation.
struct AOMFootnote: View {
    let text: String
    let detail: String

    init(_ text: String, detail: String) {
        self.text = text
        self.detail = detail
    }

    var body: some View {
        HStack(alignment: .firstTextBaseline, spacing: AOMSpace.x1) {
            Text(text)
            // 9.16: no taller than its line, or a row with one stood higher.
            AOMInfoButton(detail, textStyle: AOMFont.caption).padding(.vertical, -AOMSpace.x1)
        }
        // No `.help(detail)`: HIG tooltips stay within 60–75 characters; the
        // detail is the ⓘ popover's.
    }
}
