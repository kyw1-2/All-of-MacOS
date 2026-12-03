import AppKit
import Combine

// 7.27: split out of WindowManager.swift (one type per file).

public struct SavedWindowLayout: Identifiable, Codable {
    public var id = UUID()
    public var name: String
    public var windows: [SavedWindowPlacement]

    public init(id: UUID = UUID(), name: String, windows: [SavedWindowPlacement]) { self.id = id; self.name = name; self.windows = windows }
}
