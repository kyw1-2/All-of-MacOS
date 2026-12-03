import AppKit
import ApplicationServices

// 7.27: split out of TrackpadUtilityGestures.swift (one type per file).

/// The one thing the Dock pinch needs from an app: the polite quit request and
/// enough state to tell whether it took effect. `NSRunningApplication`
/// conforms; tests substitute a fake so no real app is ever asked to quit.
/// There is deliberately no force-terminate requirement here.
public protocol PoliteQuitTarget: AnyObject {
    var localizedName: String? { get }
    var isTerminated: Bool { get }
    @discardableResult func terminate() -> Bool
}
