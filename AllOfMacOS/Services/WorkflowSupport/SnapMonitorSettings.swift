import AppKit
import SwiftUI
import IOKit.ps

// 7.27: split out of WorkflowSupport.swift (one type per file).

struct SnapMonitorSettings: Equatable {
    var zones: [CustomSnapZone]
    var requiresOption: Bool
    var showsPreview: Bool
    var displayIDs: [String]
}
