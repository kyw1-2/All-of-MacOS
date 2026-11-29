import AppKit
import Combine

// 7.27: split out of WindowManager.swift (one type per file).

struct SavedWindowPlacement: Codable, Equatable {
    var bundleID: String
    var title: String
    var identifier: String
    var displayID: String
    var normalizedFrame: CGRect
    static func uniqueMatch(_ wanted: SavedWindowPlacement, in candidates: [SavedWindowPlacement]) -> Int? {
        let matching = candidates.indices.filter {
            candidates[$0].bundleID == wanted.bundleID &&
            (wanted.identifier.isEmpty ? candidates[$0].title == wanted.title : candidates[$0].identifier == wanted.identifier)
        }
        return matching.count == 1 ? matching[0] : nil
    }
}
