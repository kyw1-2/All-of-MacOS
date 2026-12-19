import AOMCore
import SwiftUI

/// 8.13 (feature spec E22): Copy Path As, beside Copy Path in every Files
/// context menu — the same paths written for a Terminal, a document or a link.
struct CopyPathAsMenu: View {
    let urls: () -> [URL]
    var onCopied: ((FileReferenceFormat, Int) -> Void)? = nil

    init(_ urls: @autoclosure @escaping () -> [URL], onCopied: ((FileReferenceFormat, Int) -> Void)? = nil) {
        self.urls = urls
        self.onCopied = onCopied
    }

    var body: some View {
        Menu("Copy Path As") {
            ForEach(FileReferenceFormat.allCases.filter { $0 != .path }) { format in
                Button(format.title) {
                    let targets = urls()
                    guard !targets.isEmpty else { return }
                    FilesFileActions.copyPaths(targets, as: format)
                    onCopied?(format, targets.count)
                }
                .help(format.example)
            }
        }
    }

    /// "Copied as File URL", "Copied 3 paths quoted for Terminal".
    static func status(_ format: FileReferenceFormat, count: Int) -> String {
        let what = count == 1 ? "Copied" : "Copied \(count) paths"
        switch format {
        case .path: return count == 1 ? "Copied the path" : "Copied \(count) paths"
        case .shellQuoted: return "\(what) quoted for Terminal"
        default: return "\(what) as \(format.title)"
        }
    }
}
