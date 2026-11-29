import AppKit
import Combine

// 7.27: split out of WindowManager.swift (one type per file).

struct SavedWindowLayout: Identifiable, Codable {
    var id = UUID()
    var name: String
    var windows: [SavedWindowPlacement]
}
