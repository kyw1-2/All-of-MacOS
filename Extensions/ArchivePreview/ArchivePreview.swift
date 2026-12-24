import Foundation
import QuickLookUI
import UniformTypeIdentifiers

/// Space on a zip or tar shows what is inside (9.4). The page is made here from
/// the archive's list; nothing is unpacked and no script runs in it.
final class ArchivePreview: QLPreviewProvider, QLPreviewingController {
    func providePreview(for request: QLFilePreviewRequest) async throws -> QLPreviewReply {
        let url = request.fileURL
        let reply = QLPreviewReply(dataOfContentType: .html, contentSize: CGSize(width: 760, height: 560)) { reply in
            reply.stringEncoding = .utf8
            let page = (try? ArchivePage.read(url))?.html(name: url.lastPathComponent) ?? ArchivePage.apology(name: url.lastPathComponent)
            return Data(page.utf8)
        }
        reply.title = url.lastPathComponent
        return reply
    }
}
