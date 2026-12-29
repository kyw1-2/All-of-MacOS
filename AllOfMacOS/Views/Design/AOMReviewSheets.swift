import AOMCore
import SwiftUI

/// Only the middle scrolls. Escape, Return and eligibility belong to the same
/// production action whether a preview is showing two rows or a thousand.
private struct ReviewSheet<BodyContent: View>: View {
    let title: String
    let detail: String
    let action: String
    let blocked: Bool
    let cancel: () -> Void
    let confirm: () -> Void
    @ViewBuilder let content: () -> BodyContent

    var body: some View {
        VStack(alignment: .leading, spacing: AOMSpace.x4) {
            VStack(alignment: .leading, spacing: AOMSpace.x1) {
                Text(title).aomText(AOMFont.cardTitle, AOMColor.text)
                    .lineLimit(2).truncationMode(.middle).accessibilityAddTraits(.isHeader)
                if !detail.isEmpty {
                    Text(detail).aomText(AOMFont.body, AOMColor.textGuide).fixedSize(horizontal: false, vertical: true)
                }
            }
            content().frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
            HStack(spacing: AOMSpace.x3) {
                Spacer()
                Button("Cancel", action: cancel).keyboardShortcut(.cancelAction)
                Button(action, action: confirm).keyboardShortcut(.defaultAction).aomPrimaryButton().disabled(blocked)
            }
        }
        .controlSize(.regular)
        .padding(AOMSpace.x5)
        .aomButtonDefaults()
    }
}

private enum ReviewHeight {
    /// As high as what it lists, up to `most`; from there on the list scrolls.
    /// Two rows stood in a sheet made for five (9.9).
    static func of(rows: Int, beside: CGFloat, most: CGFloat) -> CGFloat {
        min(most, beside + 51 * CGFloat(max(1, rows)))
    }
}

private extension View {
    /// One quiet field. A white card on a white sheet was a broken line round
    /// its corners.
    func aomReviewList() -> some View {
        let shape = RoundedRectangle(cornerRadius: AOMRadius.well, style: .continuous)
        return listStyle(.plain).scrollContentBackground(.hidden).background(AOMColor.sunken).clipShape(shape)
    }
}

private struct ReviewLine: View {
    let name: String
    let result: String
    var skipped = false

    var body: some View {
        VStack(alignment: .leading, spacing: AOMSpace.x1) {
            Text(verbatim: name).aomText(AOMFont.headline, AOMColor.text).textSelection(.enabled)
            Text(verbatim: result).aomText(AOMFont.callout, skipped ? AOMColor.warningText : AOMColor.textGuide)
                .fixedSize(horizontal: false, vertical: true)
        }
        .padding(.vertical, AOMSpace.x1)
        .frame(maxWidth: .infinity, alignment: .leading)
        .accessibilityElement(children: .combine)
    }
}

/// "Run to Here" where steps that ran well would run once more (9.5.9). Reading
/// it runs nothing.
struct AOMStepReview: View {
    struct Request: Identifiable {
        let automation: AutomationEditorID
        let step: UUID
        let actions: [TriggerAction]
        let again: Set<UUID>
        let keptCount: Int
        var id: UUID { step }
        var running: [TriggerAction] { actions.filter(\.isEnabled) }
    }

    let request: Request
    let cancel: () -> Void
    let confirm: () -> Void

    static func detail(again: Int, kept: Int) -> String {
        let first = again == 1 ? "1 step ran the last time and will run again." : "\(again) steps ran the last time and will run again."
        return kept == 0 ? first : first + (kept == 1 ? " 1 is left as it was." : " \(kept) are left as they were.")
    }

    var body: some View {
        let running = request.running
        ReviewSheet(title: "Run to Here", detail: Self.detail(again: request.again.count, kept: request.keptCount),
                    action: running.count == 1 ? "Run 1 Step" : "Run \(running.count) Steps",
                    blocked: running.isEmpty, cancel: cancel, confirm: confirm) {
            List(running) { action in
                ReviewLine(name: action.displayName, result: request.again.contains(action.id) ? "Runs again" : "Runs",
                           skipped: request.again.contains(action.id))
            }
            .aomReviewList()
        }
        .frame(width: 440, height: ReviewHeight.of(rows: running.count, beside: 150, most: 420))
    }
}

struct AOMRewriteReview: View {
    let title: String
    let original: String
    let result: String
    let cancel: () -> Void
    let confirm: () -> Void

    var body: some View {
        ReviewSheet(title: title, detail: "", action: "Copy Result", blocked: false, cancel: cancel, confirm: confirm) {
            HStack(alignment: .top, spacing: AOMSpace.x4) {
                rewriteColumn("Original", original)
                Divider()
                rewriteColumn("Result", result)
            }
            .padding(AOMSpace.x4)
            .aomCardBackground(radius: AOMRadius.well)
        }
        .frame(minWidth: 540, idealWidth: 660, minHeight: 300, idealHeight: 400)
    }

    private func rewriteColumn(_ title: String, _ text: String) -> some View {
        VStack(alignment: .leading, spacing: AOMSpace.x2) {
            Text(title).aomText(AOMFont.headline, AOMColor.text).accessibilityAddTraits(.isHeader)
            ScrollView {
                Text(verbatim: String(text.prefix(4000))).textSelection(.enabled)
                    .aomText(AOMFont.body, AOMColor.text)
                    .frame(maxWidth: .infinity, alignment: .leading)
            }
            if text.prefix(4001).count > 4000 {
                Text("First 4,000 characters shown").aomText(AOMFont.caption, AOMColor.textGuide)
            }
        }.frame(maxWidth: .infinity)
    }

}

struct AOMLayoutReview: View {
    let layout: SavedWindowLayout
    let plan: SavedWindowRestorePlan
    let cancel: () -> Void
    let confirm: () -> Void

    var body: some View {
        let unknown = plan.skipped.filter { $0.reason == .windowNotFound || $0.reason == .displayAmbiguous }.count
        let counts = "\(plan.moves.count) can move · \(plan.skipped.count - unknown) skipped · \(unknown) unmatched"
        let button = plan.moves.count == 1 ? "Move 1 Window" : "Move \(plan.moves.count) Windows"
        ReviewSheet(title: layout.name, detail: counts, action: button,
                    blocked: plan.moves.isEmpty, cancel: cancel, confirm: confirm) {
            VStack(alignment: .leading, spacing: AOMSpace.x2) {
                HStack(spacing: AOMSpace.x3) {
                    AOMDeskCover(layout: layout, showsName: false).accessibilityHidden(true)
                    Text(plan.displaysChanged ? "The display arrangement changed." : "A saved display could not be matched.")
                        .aomText(AOMFont.body, AOMColor.text).fixedSize(horizontal: false, vertical: true)
                }
                List {
                    ForEach(plan.moves, id: \.placement) { move in
                        ReviewLine(name: name(layout.windows[move.placement]), result: "Move to Display \(move.display + 1)")
                    }
                    ForEach(plan.skipped, id: \.placement) { skip in
                        ReviewLine(name: name(layout.windows[skip.placement]), result: "Skip · \(skip.reason.text)", skipped: true)
                    }
                }
                .aomReviewList()
            }
        }
        .frame(width: 480, height: ReviewHeight.of(rows: plan.moves.count + plan.skipped.count, beside: 260, most: 480))
    }

    private func name(_ window: SavedWindowPlacement) -> String {
        let app = AOMAppDisplayName.name(window.bundleID)
        return window.title.isEmpty ? app : "\(app): \(window.title)"
    }
}

struct AOMFolderReview: View {
    let name: String
    let offPage: Int
    let summary: String
    let rows: [(name: String, steps: String)]
    let blocked: Bool
    let cancel: () -> Void
    let confirm: () -> Void

    var body: some View {
        let count = rows.count == 1 ? "1 item" : "\(rows.count) items"
        let scope = offPage > 0 ? "\(count) · \(offPage) selected on other pages" : count
        ReviewSheet(title: "Run “\(name)”", detail: scope, action: "Run Once",
                    blocked: blocked, cancel: cancel, confirm: confirm) {
            List {
                if !summary.isEmpty {
                    Text(summary).aomText(AOMFont.body, AOMColor.text).fixedSize(horizontal: false, vertical: true)
                        .padding(.vertical, AOMSpace.x2)
                }
                ForEach(rows.indices, id: \.self) { index in
                    ReviewLine(name: rows[index].name, result: rows[index].steps)
                }
            }
            .aomReviewList()
        }
        .frame(width: 540, height: ReviewHeight.of(rows: rows.count, beside: summary.isEmpty ? 155 : 200, most: 460))
    }
}
