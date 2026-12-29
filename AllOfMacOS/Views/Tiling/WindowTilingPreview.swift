#if DEBUG || AOM_INTERNAL_PREVIEWS
import Foundation

/// Opt-in screenshot data, never a saved preset, monitor registration or
/// window placement. Negative display IDs cannot be real CGDirectDisplayIDs.
enum WindowTilingPreview {
    static let enabled = shouldEnable(isolated: PresetManager.isUIPreview, arguments: CommandLine.arguments)

    static func shouldEnable(isolated: Bool, arguments: [String]) -> Bool {
        isolated && arguments.contains("--aom-preview-sample-data") && arguments.contains("--aom-preview-tiling-profile")
    }

    static let monitors = [
        AOMMonitorInfo(id: -1, name: "Built-in Display", frame: CGRect(x: 0, y: 0, width: 1440, height: 900),
                       visibleFrame: CGRect(x: 0, y: 60, width: 1440, height: 808), isMain: true),
        AOMMonitorInfo(id: -2, name: "Desk Display", frame: CGRect(x: 1440, y: 0, width: 1920, height: 1080),
                       visibleFrame: CGRect(x: 1440, y: 0, width: 1920, height: 1056), isMain: false)
    ]

    static let profile: SnapLayoutProfile = {
        var reference = CustomSnapZone.Layout.nextDisplay.zone()
        reference.name = "참고 자료"
        var editor = CustomSnapZone.Layout.leftTwoThirds.zone()
        editor.name = "문서 편집"
        return SnapLayoutProfile(name: "집중 작업과 참고 자료를 나누는 듀얼 디스플레이",
                                 displayIDs: ["sample-built-in", "sample-desk"], zones: [reference, editor],
                                 requiresOption: true, showsPreview: true)
    }()
}
#endif
