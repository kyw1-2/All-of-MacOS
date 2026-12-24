import AOMCore
import AppKit
import Combine
import SwiftUI

/// 9.0-a: the theme's numbers as dynamic `NSColor`s. Each role resolves per
/// appearance — Light, Dark, and both Increase Contrast forms, which use the
/// same theme at contrast 100 — and is cached until the theme changes.
enum AOMThemePalette {
    private struct Key: Hashable {
        let role: AOMTheme.Role
        let step: Int
        let dark: Bool
        let increased: Bool
    }

    private static let lock = NSLock()
    nonisolated(unsafe) private static var theme = AOMTheme.load()
    nonisolated(unsafe) private static var cache: [Key: NSColor] = [:]

    static var current: AOMTheme { lock.withLock { theme } }

    static func use(_ next: AOMTheme) {
        lock.withLock {
            theme = next.clamped
            cache.removeAll()
        }
    }

    /// One lightness step for hover (1) and press (2): darker in Light,
    /// lighter in Dark — never a change of hue.
    static let hoverStep = (light: -0.022, dark: 0.025)

    static func resolved(_ role: AOMTheme.Role, step: Int = 0, dark: Bool, increased: Bool) -> NSColor {
        lock.withLock {
            let key = Key(role: role, step: step, dark: dark, increased: increased)
            if let hit = cache[key] { return hit }
            var color = (increased ? theme.increased : theme).oklch(role, dark: dark)
            if step != 0 {
                color.l = min(1, max(0, color.l + Double(step) * (dark ? hoverStep.dark : hoverStep.light)))
            }
            let rgb = AOMColorMath.srgb(color)
            let made = NSColor(srgbRed: rgb.r, green: rgb.g, blue: rgb.b, alpha: 1)
            cache[key] = made
            return made
        }
    }

    static func variant(of appearance: NSAppearance) -> (dark: Bool, increased: Bool) {
        switch appearance.bestMatch(from: AOMColorVariant.names) {
        case .darkAqua?: return (true, false)
        case .accessibilityHighContrastDarkAqua?: return (true, true)
        case .accessibilityHighContrastAqua?: return (false, true)
        default: return (false, false)
        }
    }

    static func dynamic(_ role: AOMTheme.Role, step: Int = 0) -> NSColor {
        NSColor(name: nil) { appearance in
            let variant = variant(of: appearance)
            return resolved(role, step: step, dark: variant.dark, increased: variant.increased)
        }
    }

    static func color(_ role: AOMTheme.Role, step: Int = 0) -> Color { Color(nsColor: dynamic(role, step: step)) }
}

/// 9.0-a: the theme a person sets in Settings › Appearance. Changing it
/// re-resolves every dynamic colour: the palette drops its cache, and each
/// AOM window is asked to redraw under its own appearance again.
@MainActor
final class AOMThemeStore: ObservableObject {
    static let shared = AOMThemeStore()

    @Published private(set) var theme: AOMTheme
    /// Bumps with every change, for views that key a redraw on it.
    @Published private(set) var revision = 0
    /// The theme a slider is on its way to. The sliders' own figures and the
    /// two thumbnails follow it; every window redraws once, when it is applied
    /// (9.2: one drag used to save the theme and redraw them hundreds of times).
    @Published private(set) var draft: AOMTheme?
    var shown: AOMTheme { draft ?? theme }

    private let defaults: UserDefaults

    init(defaults: UserDefaults = .standard) {
        self.defaults = defaults
        theme = AOMTheme.load(defaults)
    }

    func reset() { update { $0 = .standard } }

    /// After the saved theme was put back from Settings › Changed.
    func reload() {
        let saved = AOMTheme.load(defaults)
        guard saved != theme else { return }
        draft = nil
        theme = saved
        AOMThemePalette.use(saved)
        revision += 1
        Self.redrawWindows()
    }

    func choose(_ change: (inout AOMTheme) -> Void) {
        var next = shown
        change(&next)
        next = next.clamped
        if next != shown { draft = next }
    }

    func applyDraft() {
        guard let chosen = draft else { return }
        update { $0 = chosen }
    }

    func update(_ change: (inout AOMTheme) -> Void) {
        draft = nil
        var next = theme
        change(&next)
        next = next.clamped
        guard next != theme else { return }
        theme = next
        next.save(defaults)
        AOMThemePalette.use(next)
        revision += 1
        Self.redrawWindows()
    }

    /// Dynamic colours resolve again when a view draws; an appearance
    /// round trip makes every window and its SwiftUI content do so now.
    static func redrawWindows() {
        for window in NSApp?.windows ?? [] {
            let appearance = window.appearance
            window.appearance = appearance == nil ? NSAppearance(named: window.effectiveAppearance.name) : nil
            window.appearance = appearance
            window.contentView?.needsDisplay = true
            window.invalidateShadow()
        }
    }
}
