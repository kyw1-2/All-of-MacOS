import AppKit
import Combine

public struct SavedWindowPlacement: Codable, Equatable {
    public var bundleID: String
    public var title: String
    public var identifier: String
    public var displayID: String
    public var normalizedFrame: CGRect
    public static func uniqueMatch(_ wanted: SavedWindowPlacement, in candidates: [SavedWindowPlacement]) -> Int? {
        let matching = candidates.indices.filter {
            candidates[$0].bundleID == wanted.bundleID &&
            (wanted.identifier.isEmpty ? candidates[$0].title == wanted.title : candidates[$0].identifier == wanted.identifier)
        }
        return matching.count == 1 ? matching[0] : nil
    }

    public init(bundleID: String, title: String, identifier: String, displayID: String, normalizedFrame: CGRect) {
        self.bundleID = bundleID; self.title = title; self.identifier = identifier; self.displayID = displayID
        self.normalizedFrame = normalizedFrame
    }
}
