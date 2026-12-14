import AppKit
import Combine

public struct SavedWindowLayout: Identifiable, Codable {
    public var id = UUID()
    public var name: String
    public var windows: [SavedWindowPlacement]

    public init(id: UUID = UUID(), name: String, windows: [SavedWindowPlacement]) { self.id = id; self.name = name; self.windows = windows }
}
