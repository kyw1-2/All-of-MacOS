import AOMCore
import AppKit
import ImageIO
import SwiftUI
import UniformTypeIdentifiers

@MainActor
enum FileConflictReviewWindow {
    static func show(_ job: AOMJob, question: AOMJobQuestion, review: FileConflictReview) {
        let window = "file-conflict-" + job.id.uuidString
        AOMToolWindows.shared.show(window, title: "Compare Conflicting Files", size: NSSize(width: 840, height: 560),
                                   minSize: NSSize(width: 600, height: 420), autosave: "AOMFileConflictReviewWindow") {
            FileConflictReviewView(job: job, question: question, review: review, close: { AOMToolWindows.shared.close(window) })
        }
    }
}

private struct FileConflictReviewView: View {
    @ObservedObject var job: AOMJob
    let question: AOMJobQuestion
    let review: FileConflictReview
    let close: () -> Void
    @State private var selected: Int?
    @State private var checked: [Int: FileConflictReview.Status] = [:]
    @State private var detail: ConflictPreview?
    @State private var stop: AOMCancelFlag?
    @State private var confirmsReplace = false

    private var chosen: FileConflictReview.Item? { review.items.first { $0.id == selected } }
    private var current: Bool { job.state.question == question && job.conflictReview == review }

    var body: some View {
        VStack(alignment: .leading, spacing: AOMSpace.x3) {
            Text("Compare the incoming files with the ones already there").aomText(AOMFont.section, AOMColor.text)
            Text("Reads only selected local files, up to 128 MB each. No folders, links or online-only files. Same bytes does not mean all file metadata is the same.").aomText(AOMFont.callout, AOMColor.textGuide)
            HSplitView {
                List(selection: $selected) {
                    ForEach(review.items) { item in
                        VStack(alignment: .leading, spacing: AOMSpace.x1) {
                            Text(item.source.url.lastPathComponent).aomText(AOMFont.body, AOMColor.text)
                            Text(checked[item.id]?.label ?? "Not yet checked").aomText(AOMFont.caption, AOMColor.textGuide)
                        }.tag(item.id)
                    }
                }.frame(minWidth: 200)
                VStack(alignment: .leading, spacing: AOMSpace.x2) {
                    if let chosen {
                        HStack(alignment: .top, spacing: AOMSpace.x3) {
                            side(chosen.source, "Incoming")
                            side(chosen.destination, "Existing")
                        }
                        HStack {
                            Button("Compare Selected") { inspect(chosen) }.disabled(stop != nil || !current)
                            if stop != nil { Button("Cancel Check") { cancel() } }
                        }
                        if let detail { preview(detail) }
                        else { Text(checked[chosen.id]?.label ?? "Compare to check the contents.").aomText(AOMFont.callout, AOMColor.textGuide) }
                    } else {
                        Text("Choose a conflicting file.").aomText(AOMFont.callout, AOMColor.textGuide)
                    }
                    Spacer(minLength: 0)
                }.padding(AOMSpace.x2).frame(minWidth: 350, maxWidth: .infinity)
            }
            Text("\(checked.count) of \(review.items.count) checked; values reflect the versions seen when the question was asked. The transfer separately rechecks them before acting.").aomText(AOMFont.caption, AOMColor.textGuide)
            HStack {
                Button("Close") { close() }.keyboardShortcut(.cancelAction)
                Spacer()
                Button("Skip Conflicts") { answer(.skip) }.disabled(!current || stop != nil)
                Button("Replace…", role: .destructive) { confirmsReplace = true }.disabled(!current || stop != nil)
                Button("Keep Both") { answer(.keepBoth) }.aomPrimaryButton().keyboardShortcut(.defaultAction).disabled(!current || stop != nil)
            }
        }
        .padding(AOMSpace.x4)
        .onAppear { selected = review.items.first?.id }
        .onChange(of: selected) { _, _ in cancel(); detail = nil }
        .onChange(of: current) { _, isCurrent in if !isCurrent { cancel(); detail = nil; close() } }
        .onDisappear { cancel(); detail = nil }
        .alert("Replace all conflicting files?", isPresented: $confirmsReplace) {
            Button("Cancel", role: .cancel) {}
            Button("Replace", role: .destructive) { answer(.replace) }
        } message: { Text(question.detail + " Any unchecked file remains unchecked. The transfer will refuse stale selections.") }
    }

    private func side(_ side: FileConflictReview.Side, _ title: String) -> some View {
        VStack(alignment: .leading, spacing: AOMSpace.x1) {
            Text(title).aomText(AOMFont.headline, AOMColor.text)
            Text(side.url.deletingLastPathComponent().lastPathComponent + "/" + side.url.lastPathComponent)
                .aomText(AOMFont.caption, AOMColor.text).help(side.url.path)
            Text(side.kind + " · " + (side.bytes.map { ByteCountFormatter.string(fromByteCount: $0, countStyle: .file) } ?? "Size unknown"))
                .aomText(AOMFont.caption, AOMColor.textGuide)
            Text(side.date.map { $0.formatted(date: .abbreviated, time: .shortened) } ?? "Date unknown")
                .aomText(AOMFont.caption, AOMColor.textGuide)
        }.frame(maxWidth: .infinity, alignment: .leading)
    }

    private func inspect(_ item: FileConflictReview.Item) {
        guard current, stop == nil else { return }
        let flag = AOMCancelFlag()
        stop = flag; detail = nil; checked[item.id] = nil
        let review = self.review
        Task {
            let result = await Task.detached(priority: .utility) {
                let comparison = review.inspect(item, isCancelled: { flag.isSet })
                return (comparison.status, ConflictPreview.make(item: item, inspection: comparison, cancelled: { flag.isSet }))
            }.value
            guard stop === flag, !flag.isSet, current, selected == item.id else { return }
            stop = nil
            checked[item.id] = result.0
            detail = result.1
        }
    }

    private func cancel() { stop?.set(); stop = nil }

    private func answer(_ choice: FilesConflictChoice) {
        guard current, stop == nil else { return }
        let flag = AOMCancelFlag()
        stop = flag
        let reviewed = review.items.filter { checked[$0.id] != nil }
        let review = self.review
        Task {
            let stale = await Task.detached(priority: .utility) {
                reviewed.filter { !flag.isSet && !review.stillMatches($0) }.map(\.id)
            }.value
            guard stop === flag, !flag.isSet, current else { return }
            stop = nil
            guard stale.isEmpty else {
                for id in stale { checked[id] = .unknown("file changed; stop and start a new transfer") }
                detail = nil
                return
            }
            job.answer(choice.rawValue, for: question)
            close()
        }
    }

    @ViewBuilder private func preview(_ value: ConflictPreview) -> some View {
        Text(chosen.flatMap { checked[$0.id]?.label } ?? "").aomText(AOMFont.headline, AOMColor.text)
        switch value {
        case .unavailable:
            Text("No visual preview for this item. The byte comparison, when available, is independent of a preview.").aomText(AOMFont.caption, AOMColor.textGuide)
        case .text(let rows, let total):
            Text("Changed lines (\(min(total, rows.count)) of \(total))").aomText(AOMFont.caption, AOMColor.textGuide)
            ScrollView {
                LazyVStack(alignment: .leading) {
                    ForEach(Array(rows.enumerated()), id: \.offset) { _, row in
                        HStack(alignment: .top, spacing: AOMSpace.x2) {
                            Text(row.left.map { "\(row.leftNumber ?? 0): " + $0 } ?? "—").frame(maxWidth: .infinity, alignment: .leading)
                            Text(row.right.map { "\(row.rightNumber ?? 0): " + $0 } ?? "—").frame(maxWidth: .infinity, alignment: .leading)
                        }.font(.system(.caption, design: .monospaced)).textSelection(.enabled)
                        Divider()
                    }
                }
            }
        case .pictures(let a, let b, let title):
            Text(title).aomText(AOMFont.caption, AOMColor.textGuide)
            HStack {
                Image(decorative: a, scale: 1).resizable().scaledToFit()
                Image(decorative: b, scale: 1).resizable().scaledToFit()
            }
        }
    }
}

private enum ConflictPreview {
    case unavailable
    case text([TextDiff.Row], Int)
    case pictures(CGImage, CGImage, String)

    static func make(item: FileConflictReview.Item, inspection: FileConflictReview.Inspection, cancelled: () -> Bool) -> Self {
        guard !cancelled(), let a = inspection.sourcePreview, let b = inspection.destinationPreview else { return .unavailable }
        let type = UTType(filenameExtension: item.source.url.pathExtension)
        if type?.conforms(to: .image) == true {
            guard let x = thumbnail(a), let y = thumbnail(b), !cancelled() else { return .unavailable }
            return .pictures(x, y, "Image previews, scaled to fit")
        }
        if type?.conforms(to: .pdf) == true {
            guard let x = pdfPage(a), let y = pdfPage(b), !cancelled() else { return .unavailable }
            return .pictures(x, y, "First page only; byte result covers both complete files")
        }
        if type?.conforms(to: .text) == true, max(a.count, b.count) <= 256 << 10,
           let left = String(data: a, encoding: .utf8), let right = String(data: b, encoding: .utf8),
           let diff = TextDiff.diff(TextDiff.lines(left), TextDiff.lines(right), deadline: Date().addingTimeInterval(0.4), tracePositions: 250_000),
           !cancelled() {
            let changed = TextDiff.rows(diff).filter(\.changed)
            return .text(Array(changed.prefix(200)), changed.count)
        }
        return .unavailable
    }

    private static func thumbnail(_ data: Data) -> CGImage? {
        guard let source = CGImageSourceCreateWithData(data as CFData, [kCGImageSourceShouldCache: false] as CFDictionary) else { return nil }
        return CGImageSourceCreateThumbnailAtIndex(source, 0, [
            kCGImageSourceCreateThumbnailFromImageAlways: true,
            kCGImageSourceCreateThumbnailWithTransform: true,
            kCGImageSourceThumbnailMaxPixelSize: 900
        ] as CFDictionary)
    }

    private static func pdfPage(_ data: Data) -> CGImage? {
        guard let provider = CGDataProvider(data: data as CFData), let pdf = CGPDFDocument(provider), let page = pdf.page(at: 1) else { return nil }
        let box = page.getBoxRect(.cropBox)
        guard box.width.isFinite, box.height.isFinite, box.width > 0, box.height > 0 else { return nil }
        let factor = min(900 / max(box.width, box.height), 1.0)
        let w = max(1, Int(box.width * factor)), h = max(1, Int(box.height * factor))
        guard let ctx = CGContext(data: nil, width: w, height: h, bitsPerComponent: 8, bytesPerRow: 0,
                                  space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue) else { return nil }
        let rect = CGRect(x: 0, y: 0, width: CGFloat(w), height: CGFloat(h))
        ctx.setFillColor(CGColor(gray: 1, alpha: 1)); ctx.fill(rect)
        ctx.concatenate(page.getDrawingTransform(.cropBox, rect: rect, rotate: 0, preserveAspectRatio: true))
        ctx.drawPDFPage(page)
        return ctx.makeImage()
    }
}
