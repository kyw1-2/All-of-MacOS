import AppKit
import ApplicationServices

// 7.27: split out of TrackpadUtilityGestures.swift (one type per file).

extension SwishSnap.Direction {
    /// A utility-gesture swipe as a title-bar direction (the display picker
    /// works in Accessibility coordinates, where up is towards smaller y).
    init(_ direction: UtilityGestureRecognizer.Direction) {
        switch direction {
        case .left: self = .left
        case .right: self = .right
        case .up: self = .up
        case .down: self = .down
        }
    }
}
