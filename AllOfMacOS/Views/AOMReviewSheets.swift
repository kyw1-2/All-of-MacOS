import AOMCore
import SwiftUI

/// Production review surfaces. CI supplies sample values and inert actions.
struct AOMRewriteReview: View {
    let title: String
    let original: String
    let result: String
    let cancel: () -> Void
    let confirm: () -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: AOMSpace.x3) {
            Text(title).aomText(AOMFont.cardTitle, AOMColor.text)
            HStack(alignment: .top, spacing: AOMSpace.x3) {
                rewriteColumn("Original", original)
                Divider()
                rewriteColumn("Result", result)
            }
            HStack {
                Spacer()
                Button("Cancel") { cancel() }.keyboardShortcut(.cancelAction)
                Button("Copy Result") {
                    confirm()
                }.keyboardShortcut(.defaultAction)
            }
        }
        .padding(AOMSpace.x5)
        .frame(minWidth: 540, idealWidth: 660, minHeight: 300, idealHeight: 400)
    }

    private func rewriteColumn(_ title: String, _ text: String) -> some View {
        VStack(alignment: .leading, spacing: AOMSpace.x2) {
            Text(title).aomText(AOMFont.headline, AOMColor.text)
            ScrollView {
                Text(verbatim: String(text.prefix(4000))).textSelection(.enabled)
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
        VStack(alignment: .leading, spacing: AOMSpace.x3) {
            Text(layout.name).aomText(AOMFont.cardTitle, AOMColor.text)
            if plan.displaysChanged { Text("The display arrangement changed.") }
            let unknown = plan.skipped.filter { $0.reason == .windowNotFound || $0.reason == .displayAmbiguous }.count
            Text("\(plan.moves.count) can move · \(plan.skipped.count - unknown) skipped · \(unknown) unmatched")
            AOMDeskCover(layout: layout)
            List {
                ForEach(plan.moves, id: \.placement) { move in
                    Text("\(name(layout.windows[move.placement])) → Display \(move.display + 1)")
                }
                ForEach(plan.skipped, id: \.placement) { skip in
                    Text("\(name(layout.windows[skip.placement])) · \(skip.reason.text)")
                }
            }
            HStack {
                Spacer()
                Button("Cancel") { cancel() }.keyboardShortcut(.cancelAction)
                Button(plan.moves.count == 1 ? "Move 1 Window" : "Move \(plan.moves.count) Windows") {
                    confirm()
                }
                .keyboardShortcut(.defaultAction)
                .disabled(plan.moves.isEmpty)
            }
        }
        .padding(AOMSpace.x5)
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
        VStack(alignment: .leading, spacing: AOMSpace.x3) {
            Text("Run “\(name)” on \(rows.count == 1 ? "1 item" : "\(rows.count) items")?")
                .aomText(AOMFont.headline, AOMColor.text)
            if offPage > 0 { Text("\(offPage) selected on other pages") }
            Text(summary)
                .aomText(AOMFont.callout, AOMColor.textGuide)
            List(rows.indices, id: \.self) { index in
                let item = rows[index]
                VStack(alignment: .leading) {
                    Text(item.name)
                    Text(item.steps).aomText(AOMFont.callout, AOMColor.textGuide)
                }
            }
            HStack {
                Spacer()
                Button("Cancel") { cancel() }.keyboardShortcut(.cancelAction)
                Button("Run Once") { confirm() }
                    .keyboardShortcut(.defaultAction)
                    .disabled(blocked)
            }
        }
        .padding(AOMSpace.x5)
        .frame(minWidth: 470, idealWidth: 550, minHeight: 340, idealHeight: 460)
    }
}
