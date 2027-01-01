import AOMCore
import AppKit
import SwiftUI

/// 7.65 (halving report §5 #10): one Compare window for files, folders and
/// PDFs. The picker at the top says what the two sides are; each kind keeps
/// its own sides and result while the window is open, so switching back
/// finds them as they were.
enum CompareKind: String, CaseIterable, Identifiable {
    case files, folders, pdfs

    var title: String {
        switch self {
        case .files: return "Files"
        case .folders: return "Folders"
        case .pdfs: return "PDFs"
        }
    }
}

@MainActor
final class CompareModel: ObservableObject {
    /// Its window's.
    let key = "compare:" + UUID().uuidString
    @Published var kind: CompareKind
    let files = FileCompareModel()
    let folders = FolderCompareModel()
    let pdfs = PDFCompareModel()

    init(kind: CompareKind) {
        self.kind = kind
        folders.host = self
        files.openPDFs = { [weak self] left, right in
            guard let self else { return }
            self.kind = .pdfs
            self.pdfs.open(left, side: .left)
            self.pdfs.open(right, side: .right)
        }
    }

    /// The first two items on their kind's sides, compared at once when both are there.
    func load(_ urls: [URL]) {
        let left = urls.first, right = urls.count > 1 ? urls[1] : nil
        switch kind {
        case .files:
            files.left = left
            files.right = right
            files.compareIfReady()
        case .folders:
            folders.left = left
            folders.right = right
            if left != nil, right != nil { folders.compare() }
        case .pdfs:
            if let left { pdfs.open(left, side: .left) }
            if let right { pdfs.open(right, side: .right) }
        }
    }
}

struct CompareView: View {
    @ObservedObject var model: CompareModel

    var body: some View {
        VStack(spacing: 0) {
            AOMSegmented("Compare", selection: .after(model, \.kind), CompareKind.allCases) { Text($0.title).tag($0) }
                .labelsHidden()
                .fixedSize()
                .padding(.vertical, AOMSpace.x2)
            AOMDivider()
            switch model.kind {
            case .files: FileCompareView(model: model.files)
            case .folders: FolderCompareView(model: model.folders)
            case .pdfs: PDFCompareView(model: model.pdfs)
            }
        }
        .background(AOMColor.canvas)
        .frame(minWidth: 760, minHeight: 480)
        // Another kind chosen above keeps a comparison going; closing the window doesn't.
        .onDisappear { model.folders.windowClosed() }
    }
}

extension AOMFileToolsLauncher {
    /// The Compare window on `kind`, with the items given already on its sides.
    static func compare(_ urls: [URL] = [], as kind: CompareKind) {
        let model = CompareModel(kind: kind)
        model.load(Array(urls.prefix(2)))
        show(model)
    }

    /// A window for it, or the one it has.
    static func show(_ model: CompareModel) {
        AOMToolWindows.shared.show(model.key, title: "Compare", size: NSSize(width: 1080, height: 700),
                                   minSize: NSSize(width: 760, height: 520), autosave: "AOMCompareWindow") {
            CompareView(model: model)
        }
    }

    static func compareFiles(_ urls: [URL] = []) { compare(urls, as: .files) }
    static func compareFolders(_ urls: [URL] = []) { compare(urls, as: .folders) }
    static func comparePDFs(_ urls: [URL] = []) { compare(urls, as: .pdfs) }
}
