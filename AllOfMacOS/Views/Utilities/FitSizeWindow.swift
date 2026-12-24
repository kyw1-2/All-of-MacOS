import AOMCore
import SwiftUI

/// 9.4: Fit to a Size, in the window that Convert Media has: files in, the
/// size they may have, copies next to the originals.
extension AOMFileToolsLauncher {
    static func fitToSize(_ urls: [URL] = []) {
        let model = MediaConvertModel(fitWork)
        model.convert = { try await FitToSize.copy(of: $0, under: Int($1.id.dropFirst(fitPrefix.count)) ?? 0, progress: $2) }
        model.add(urls)
        let last = UserDefaults.standard.integer(forKey: lastFitKey)
        if last > 0 { _ = model.choose(FitSizePlan.name(last)) }
        show(model)
    }

    private static let fitPrefix = "fit-"
    private static let lastFitKey = "AOMFitSizeLast"

    static func fitPreset(_ bytes: Int) -> MediaConverter.Preset { .init(id: fitPrefix + String(bytes), title: FitSizePlan.name(bytes), kind: .image, fileExtension: "") }

    static var fitWork: MediaConvertModel.Work {
        var work = MediaConvertModel.Work()
        (work.title, work.choose, work.act, work.acting, work.done) = ("Fit to a Size", "No larger than", "Fit", "Making copies", "made to fit")
        (work.symbols, work.asks) = (["photo", "doc.richtext", "film"], "Drop pictures, PDFs, films or sounds")
        work.types = FitToSize.types
        work.takes = { FitToSize.kind(of: $0) != nil }
        work.note = "Pictures become JPEG (PNG where they are see-through), films MP4 and sounds M4A, which open everywhere. "
            + "A PDF keeps its text unless only pictures of its pages are small enough; the row says so then."
        work.presets = FitSizePlan.usual.map(fitPreset)
        work.typed = { FitSizePlan.bytes($0).map(fitPreset) }
        work.chosen = { UserDefaults.standard.set(Int($0.dropFirst(fitPrefix.count)) ?? 0, forKey: lastFitKey) }
        work.says = { job, output, size in
            if output == job.source { return "Small enough as it is" }
            let words = "\(output.lastPathComponent) · \(MediaConvertModel.change(from: job.size, to: size))"
            return FitToSize.pictured.withValue { $0.contains(output) } ? "Pages are pictures now · " + words : words
        }
        return work
    }
}

extension AppDelegate {
    @objc func fitFilesToSize(_ pasteboard: NSPasteboard, userData: String?, error: AutoreleasingUnsafeMutablePointer<NSString?>) {
        let files = files(on: pasteboard)
        guard files.contains(where: { FitToSize.kind(of: $0) != nil }) else { error.pointee = "Select pictures, PDFs, films or sounds."; return }
        Task { @MainActor in AOMFileToolsLauncher.fitToSize(files) }
    }
}
