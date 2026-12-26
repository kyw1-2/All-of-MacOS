import AppKit
import Combine

public struct SavedWindowLayout: Identifiable, Codable {
    public var id = UUID()
    public var name: String
    public var windows: [SavedWindowPlacement]
    /// Older layouts contain no arrangement. Keep their per-window display checks.
    public var displayFrames: [String: CGRect]?

    public func changedDisplays(_ current: [String: CGRect]) -> Bool {
        guard let displayFrames else { return false }
        return displayFrames != current
    }

    public init(id: UUID = UUID(), name: String, windows: [SavedWindowPlacement]) { self.id = id; self.name = name; self.windows = windows }
}
