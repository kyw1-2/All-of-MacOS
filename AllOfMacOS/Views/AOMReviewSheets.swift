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
                .listStyle(.plain)
                .scrollContentBackground(.hidden)
                .aomCardBackground(radius: AOMRadius.well)
            }
        }
        .frame(width: 480, height: 420)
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
            .listStyle(.plain)
            .scrollContentBackground(.hidden)
            .aomCardBackground(radius: AOMRadius.well)
        }
        .frame(minWidth: 470, idealWidth: 550, minHeight: 340, idealHeight: 460)
    }
}
