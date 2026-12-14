import AppKit
import SwiftUI
import IOKit.ps

struct SnapMonitorSettings: Equatable {
    var zones: [CustomSnapZone]
    var requiresOption: Bool
    var showsPreview: Bool
    var displayIDs: [String]
}
