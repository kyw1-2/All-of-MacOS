import SwiftUI

fileprivate struct AOMAccessibilityFixture: Sendable {
    var reduceTransparency = false
    var increaseContrast = false
    var reduceMotion = false
}

private struct AOMAccessibilityFixtureKey: EnvironmentKey {
#if DEBUG || AOM_INTERNAL_PREVIEWS
    /// 9.1: in every window of a preview. Only the main window's root was
    /// told, so the panel and the launcher were drawn as if nothing was set.
    static let defaultValue: AOMAccessibilityFixture? = AOMPreviewAccessibility.fixture
#else
    static let defaultValue: AOMAccessibilityFixture? = nil
#endif
}

extension EnvironmentValues {
    /// Use the system values unless an isolated screenshot explicitly injects
    /// a test scenario. SwiftUI's public accessibility environment is read-only.
    var aomReduceTransparency: Bool {
        self[AOMAccessibilityFixtureKey.self]?.reduceTransparency ?? accessibilityReduceTransparency
    }
    var aomContrast: ColorSchemeContrast {
        guard let flags = self[AOMAccessibilityFixtureKey.self] else { return colorSchemeContrast }
        return flags.increaseContrast ? .increased : .standard
    }
    var aomReduceMotion: Bool {
        self[AOMAccessibilityFixtureKey.self]?.reduceMotion ?? accessibilityReduceMotion
    }
}

extension View {
    @MainActor @ViewBuilder
    func aomAccessibilityPreview() -> some View {
#if DEBUG || AOM_INTERNAL_PREVIEWS
        if AOMPreviewAccessibility.mode != nil {
            modifier(AOMPreviewAccessibility.Receipt())
                .environment(\.aomAccessibilityFixture, AOMPreviewAccessibility.fixture)
        } else {
            self
        }
#else
        self
#endif
    }
}

#if DEBUG || AOM_INTERNAL_PREVIEWS
import AOMCore
import AppKit

private extension EnvironmentValues {
    var aomAccessibilityFixture: AOMAccessibilityFixture? {
        get { self[AOMAccessibilityFixtureKey.self] }
        set { self[AOMAccessibilityFixtureKey.self] = newValue }
    }
}

extension AOMAccessibilityFixture: Equatable {
    fileprivate static var system: Self {
        let workspace = NSWorkspace.shared
        return Self(reduceTransparency: workspace.accessibilityDisplayShouldReduceTransparency,
                    increaseContrast: workspace.accessibilityDisplayShouldIncreaseContrast,
                    reduceMotion: workspace.accessibilityDisplayShouldReduceMotion)
    }

    fileprivate var json: [String: Bool] {
        ["reduceTransparency": reduceTransparency, "increaseContrast": increaseContrast, "reduceMotion": reduceMotion]
    }

    /// macOS may enable reduced transparency together with increased contrast.
    fileprivate func matches(_ requested: Self) -> Bool {
        reduceMotion == requested.reduceMotion && increaseContrast == requested.increaseContrast
            && (reduceTransparency == requested.reduceTransparency
                || (requested.increaseContrast && reduceTransparency))
    }
}

/// Per-process observer, not a setter. Only a CI host script can attempt OS
/// preferences. If those don't take effect, exercise AOM's shared branches
/// without asserting that the system blur, ink or animation itself changed.
@MainActor
enum AOMPreviewAccessibility {
    enum Mode: String {
        case standard, reduceTransparency = "reduce-transparency", increaseContrast = "increase-contrast"
        case reduceMotion = "reduce-motion", combined
        /// Comparison only: never override the same OS flags the baseline sees.
        case runnerNative = "runner-native"

        fileprivate var flags: AOMAccessibilityFixture? {
            switch self {
            case .standard: .init()
            case .reduceTransparency: .init(reduceTransparency: true)
            case .increaseContrast: .init(increaseContrast: true)
            case .reduceMotion: .init(reduceMotion: true)
            case .combined: .init(reduceTransparency: true, increaseContrast: true, reduceMotion: true)
            case .runnerNative: nil
            }
        }
    }

    nonisolated static let mode: Mode? = {
        guard PresetManager.isUIPreview,
              let index = CommandLine.arguments.lastIndex(of: "--aom-preview-accessibility"),
              CommandLine.arguments.indices.contains(index + 1) else { return nil }
        return Mode(rawValue: CommandLine.arguments[index + 1])
    }()

    nonisolated fileprivate static let fixture: AOMAccessibilityFixture? = {
        guard let flags = mode?.flags, !AOMAccessibilityFixture.system.matches(flags) else { return nil }
        return flags
    }()

    static var report: [String: Any] {
        ["requested": mode?.rawValue ?? "standard",
         "source": fixture == nil ? "system" : "app-fixture",
         "system": AOMAccessibilityFixture.system.json]
    }

    struct Receipt: ViewModifier {
        @Environment(\.aomReduceTransparency) private var reduceTransparency
        @Environment(\.aomContrast) private var contrast
        @Environment(\.aomReduceMotion) private var reduceMotion

        func body(content: Content) -> some View {
            content.aomPreviewSection("accessibility", [
                "reduceTransparency": reduceTransparency,
                "increaseContrast": contrast == .increased,
                "reduceMotion": reduceMotion
            ])
        }
    }
}
#endif
