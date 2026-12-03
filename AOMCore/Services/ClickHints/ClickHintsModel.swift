import AppKit
import ApplicationServices

// Shared value types of Click Hints. Frames are in Accessibility (Quartz)
// coordinates: global points, origin at the top-left of the primary display,
// y growing downwards.

/// What one Accessibility element reported, read in one batch request.
public struct ClickHintsAttributes: Equatable {
    public var role: String
    public var subrole: String? = nil
    /// nil when the element has no position or size.
    public var frame: CGRect? = nil
    /// nil when the element doesn't report AXEnabled (treated as enabled).
    public var enabled: Bool? = nil
    public var title: String? = nil
    /// AXDescription.
    public var label: String? = nil
    public var placeholder: String? = nil
    public var help: String? = nil

    /// The words search mode matches, best first.
    public var searchText: String {
        [title, label, placeholder, help]
            .compactMap { $0?.trimmingCharacters(in: .whitespacesAndNewlines) }
            .filter { !$0.isEmpty }
            .joined(separator: " ")
    }
}

/// Why an element gets a hint.
public enum ClickHintsKind: Int, Equatable, Comparable {
    /// Buttons, links, checkboxes, pop-ups, tabs, sliders, menu bar and Dock items…
    case control = 0
    /// Text fields and text areas: acting focuses them.
    case text = 1
    /// A table or outline row (or a cell outside one) that can be selected.
    case row = 2
    /// Any other element that offers AXPress, AXConfirm or AXPick.
    case pressable = 3

    public static func < (lhs: ClickHintsKind, rhs: ClickHintsKind) -> Bool { lhs.rawValue < rhs.rawValue }
}

/// Where a target comes from; window content gets the shortest labels.
public enum ClickHintsTier: Int, Equatable, Comparable {
    case window = 0, menuBar = 1, dock = 2

    public static func < (lhs: ClickHintsTier, rhs: ClickHintsTier) -> Bool { lhs.rawValue < rhs.rawValue }
}

/// One element that gets a hint. `element` is nil in tests.
public struct ClickHintsTarget: @unchecked Sendable {
    public var element: AXUIElement?
    public var attributes: ClickHintsAttributes
    public var kind: ClickHintsKind
    public var tier: ClickHintsTier
    /// The element's frame.
    public var frame: CGRect
    /// The part of the frame inside the window (or screen) that is visible:
    /// pills sit on its top-left corner and clicks land at its centre.
    public var visibleFrame: CGRect
    /// The element's actions when they were read; nil when not read yet.
    public var actions: [String]?
    /// Fixture node id (tests) or a running number.
    public var id: Int

    public var role: String { attributes.role }
    public var clickPoint: CGPoint { CGPoint(x: visibleFrame.midX, y: visibleFrame.midY) }
}

/// What typing a complete label does.
public enum ClickHintsClickKind: Equatable {
    /// The element's own action (AXPress…), focus for text, else a click.
    case press
    /// AXShowMenu or a right-click at the centre (⇧ or ⌃).
    case rightClick
    /// A ⌘-click at the centre (⌘): opens links in a new tab in browsers.
    case commandClick
    /// Moves the pointer to the centre without clicking (⌥).
    case movePointer

    /// ⌥ wins, then ⌘, then ⇧ or ⌃ (both mean a secondary click on macOS).
    public init(modifiers: ClickHintsModifiers) {
        if modifiers.contains(.option) {
            self = .movePointer
        } else if modifiers.contains(.command) {
            self = .commandClick
        } else if modifiers.contains(.shift) || modifiers.contains(.control) {
            self = .rightClick
        } else {
            self = .press
        }
    }

    public var title: String {
        switch self {
        case .press: return "Click"
        case .rightClick: return "Right-Click"
        case .commandClick: return "⌘-Click"
        case .movePointer: return "Move Pointer"
        }
    }
}

/// The modifier keys held with a hint key.
public struct ClickHintsModifiers: OptionSet, Equatable {
    public let rawValue: Int
    public static let shift = ClickHintsModifiers(rawValue: 1 << 0)
    public static let control = ClickHintsModifiers(rawValue: 1 << 1)
    public static let option = ClickHintsModifiers(rawValue: 1 << 2)
    public static let command = ClickHintsModifiers(rawValue: 1 << 3)

    public init(rawValue: Int) { self.rawValue = rawValue }

    public init(_ flags: NSEvent.ModifierFlags) {
        var value: ClickHintsModifiers = []
        if flags.contains(.shift) { value.insert(.shift) }
        if flags.contains(.control) { value.insert(.control) }
        if flags.contains(.option) { value.insert(.option) }
        if flags.contains(.command) { value.insert(.command) }
        self = value
    }
}

/// Accessibility names the collector and the performer use.
public enum ClickHintsAX {
    public static let press = kAXPressAction as String
    public static let confirm = kAXConfirmAction as String
    public static let pick = kAXPickAction as String
    public static let showMenu = kAXShowMenuAction as String
    /// The element's own activation actions, in the order they are tried.
    public static let activationActions = [press, confirm, pick]

    public static let secureTextField = kAXSecureTextFieldSubrole as String
    public static let dockItem = "AXDockItem"
    public static let separatorDockItem = "AXSeparatorDockItem"
}
