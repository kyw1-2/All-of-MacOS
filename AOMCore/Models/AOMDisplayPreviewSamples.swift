#if DEBUG || AOM_INTERNAL_PREVIEWS
/// Values only, for isolated display snapshots. Never enumerate or configure a display.
package enum AOMDisplayPreviewSamples {
    package static func pair() -> [(target: DisplayTarget, mode: DisplayModeOption)] {
        let mode = DisplayModeOption(pointWidth: 1920, pointHeight: 1080,
                                     pixelWidth: 3840, pixelHeight: 2160, refreshRate: 60)
        return [UInt32.max - 1, UInt32.max - 2].map { id in
            let target = DisplayTarget(id: "aom-display-sample-\(id)", displayID: id,
                                       name: "Studio Display", isBuiltIn: false)
            return (target, mode)
        }
    }
}
#endif
