import Foundation
import CoreGraphics
import CoreImage
import AppKit
import AVFoundation
import ImageIO

// 7.27: split out of AOMStudioRenderer.swift (one type per file).

struct AOMStudioSettings: Codable, Equatable {
    var keyframes: [AOMStudioZoomKeyframe] = []
    var backdrop: AOMStudioBackdrop = .none
    var paddingFraction: Double = 0
    var motionBlurRadius: Double = 0
    var cursorPoints: [AOMCursorPoint] = []
    var cursorOverlaySize: Double = 1

    var clicks: [AOMClickEvent] = []
    var showClickRipples = true
    var cursorStyle: AOMStudioCursorStyle = .arrow
    var keystrokes: [AOMKeystrokeEvent] = []
    var showKeystrokes = true
    var keystrokeScale: Double = 1
    var keystrokeY: Double = 0.9
    var showCamera = true
    var cameraSize: Double = 0.24
    var cameraX: Double = 0.84
    var cameraY: Double = 0.84
    var cameraRoundness: Double = 0.18
    var aspect: AOMStudioAspect = .source
    var resolution: AOMStudioResolution = .source
    /// Light or dark key badges. Optional so Studio projects saved before
    /// 2.3 still decode (nil draws the original dark badge).
    var keystrokeStyle: AOMKeystrokeStyle?
    /// 3.3.3 (C05): canvas background. When set it supersedes `backdrop` and
    /// `paddingFraction`; nil keeps the pre-3.3.3 rendering of old projects.
    var background: AOMVideoBackground?
    /// Click shape, left/right colours, size and duration.
    /// nil keeps the original blue ring.
    var clickStyle: AOMClickStyle?
    /// A halo under the pointer; nil is off.
    var cursorHighlight: AOMCursorHighlight?
    /// 7.22 (DeepSeek 7.21 report §4.4, Screen Studio's auto zoom): while
    /// zoomed in, the camera follows the pointer (low-passed, ~120 ms)
    /// instead of staying on the keyframe's focus. nil in older projects = off.
    var followsCursor: Bool? = nil
    /// 7.23 (Screen Studio's hideDuringSilenceMs 1388): source-time pauses
    /// during which the camera layer fades out. nil in older projects = always shown.
    var cameraHiddenRanges: [[Double]]? = nil
    /// 7.23: the cursor's Smooth ↔ Precise slider; nil = 0.5.
    var cursorSmoothing: Double? = nil

    var isActive: Bool {
        !keyframes.isEmpty || (backdrop != .none && paddingFraction > 0) || background?.isActive == true
            || !cursorPoints.isEmpty || !clicks.isEmpty || !keystrokes.isEmpty || aspect != .source || resolution != .source
    }
}

extension AOMStudioSettings {
    var isValid: Bool {
        let scalars = [paddingFraction, motionBlurRadius, cursorOverlaySize, keystrokeScale, keystrokeY, cameraSize, cameraX, cameraY, cameraRoundness]
        return scalars.allSatisfy { $0.isFinite } && keyframes.count <= 400 &&
            keyframes.allSatisfy { $0.time.isFinite && $0.time >= 0 && $0.magnification.isFinite && $0.focusX.isFinite && $0.focusY.isFinite } &&
            (background?.isValid ?? true) && (clickStyle?.isValid ?? true) && (cursorHighlight?.isValid ?? true) &&
            AOMCursorTrack(points: cursorPoints, clicks: clicks, keystrokes: keystrokes).isValid
    }
    func outputSize(source: CGSize) -> CGSize {
        var ratio = source.width / max(1, source.height)
        switch aspect { case .source: break; case .landscape: ratio = 16 / 9; case .standard: ratio = 4 / 3; case .portrait: ratio = 9 / 16; case .square: ratio = 1 }
        let edge: Double
        switch resolution { case .source: edge = max(source.width, source.height); case .hd720: edge = 1280; case .hd1080: edge = 1920; case .uhd2160: edge = 3840 }
        return CGSize(width: max(2, floor((ratio >= 1 ? edge : edge * ratio) / 2) * 2), height: max(2, floor((ratio >= 1 ? edge / ratio : edge) / 2) * 2))
    }
}
