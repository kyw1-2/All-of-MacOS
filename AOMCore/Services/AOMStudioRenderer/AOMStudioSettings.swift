import Foundation
import CoreGraphics
import CoreImage
import AppKit
import AVFoundation
import ImageIO

// 7.27: split out of AOMStudioRenderer.swift (one type per file).

public struct AOMStudioSettings: Codable, Equatable, Sendable {
    public var keyframes: [AOMStudioZoomKeyframe] = []
    public var backdrop: AOMStudioBackdrop = .none
    public var paddingFraction: Double = 0
    public var motionBlurRadius: Double = 0
    public var cursorPoints: [AOMCursorPoint] = []
    public var cursorOverlaySize: Double = 1

    public var clicks: [AOMClickEvent] = []
    public var showClickRipples = true
    public var cursorStyle: AOMStudioCursorStyle = .arrow
    public var keystrokes: [AOMKeystrokeEvent] = []
    public var showKeystrokes = true
    public var keystrokeScale: Double = 1
    public var keystrokeY: Double = 0.9
    public var showCamera = true
    public var cameraSize: Double = 0.24
    public var cameraX: Double = 0.84
    public var cameraY: Double = 0.84
    public var cameraRoundness: Double = 0.18
    public var aspect: AOMStudioAspect = .source
    public var resolution: AOMStudioResolution = .source
    /// Light or dark key badges. Optional so Studio projects saved before
    /// 2.3 still decode (nil draws the original dark badge).
    public var keystrokeStyle: AOMKeystrokeStyle?
    /// 3.3.3 (C05): canvas background. When set it supersedes `backdrop` and
    /// `paddingFraction`; nil keeps the pre-3.3.3 rendering of old projects.
    public var background: AOMVideoBackground?
    /// Click shape, left/right colours, size and duration.
    /// nil keeps the original blue ring.
    public var clickStyle: AOMClickStyle?
    /// A halo under the pointer; nil is off.
    public var cursorHighlight: AOMCursorHighlight?
    /// 7.22 (DeepSeek 7.21 report §4.4, Screen Studio's auto zoom): while
    /// zoomed in, the camera follows the pointer (low-passed, ~120 ms)
    /// instead of staying on the keyframe's focus. nil in older projects = off.
    public var followsCursor: Bool? = nil
    /// 7.23 (Screen Studio's hideDuringSilenceMs 1388): source-time pauses
    /// during which the camera layer fades out. nil in older projects = always shown.
    public var cameraHiddenRanges: [[Double]]? = nil
    /// 7.23: the cursor's Smooth ↔ Precise slider; nil = 0.5.
    public var cursorSmoothing: Double? = nil

    public var isActive: Bool {
        !keyframes.isEmpty || (backdrop != .none && paddingFraction > 0) || background?.isActive == true
            || !cursorPoints.isEmpty || !clicks.isEmpty || !keystrokes.isEmpty || aspect != .source || resolution != .source
    }

    public init(keyframes: [AOMStudioZoomKeyframe] = [], backdrop: AOMStudioBackdrop = .none,
                paddingFraction: Double = 0, motionBlurRadius: Double = 0, cursorPoints: [AOMCursorPoint] = [],
                cursorOverlaySize: Double = 1, clicks: [AOMClickEvent] = [], showClickRipples: Bool = true,
                cursorStyle: AOMStudioCursorStyle = .arrow, keystrokes: [AOMKeystrokeEvent] = [],
                showKeystrokes: Bool = true, keystrokeScale: Double = 1, keystrokeY: Double = 0.9,
                showCamera: Bool = true, cameraSize: Double = 0.24, cameraX: Double = 0.84, cameraY: Double = 0.84,
                cameraRoundness: Double = 0.18, aspect: AOMStudioAspect = .source,
                resolution: AOMStudioResolution = .source, keystrokeStyle: AOMKeystrokeStyle? = nil,
                background: AOMVideoBackground? = nil, clickStyle: AOMClickStyle? = nil,
                cursorHighlight: AOMCursorHighlight? = nil, followsCursor: Bool? = nil,
                cameraHiddenRanges: [[Double]]? = nil, cursorSmoothing: Double? = nil) {
        self.keyframes = keyframes; self.backdrop = backdrop; self.paddingFraction = paddingFraction
        self.motionBlurRadius = motionBlurRadius; self.cursorPoints = cursorPoints
        self.cursorOverlaySize = cursorOverlaySize; self.clicks = clicks; self.showClickRipples = showClickRipples
        self.cursorStyle = cursorStyle; self.keystrokes = keystrokes; self.showKeystrokes = showKeystrokes
        self.keystrokeScale = keystrokeScale; self.keystrokeY = keystrokeY; self.showCamera = showCamera
        self.cameraSize = cameraSize; self.cameraX = cameraX; self.cameraY = cameraY
        self.cameraRoundness = cameraRoundness; self.aspect = aspect; self.resolution = resolution
        self.keystrokeStyle = keystrokeStyle; self.background = background; self.clickStyle = clickStyle
        self.cursorHighlight = cursorHighlight; self.followsCursor = followsCursor
        self.cameraHiddenRanges = cameraHiddenRanges; self.cursorSmoothing = cursorSmoothing
    }
}

extension AOMStudioSettings {
    public var isValid: Bool {
        let scalars = [paddingFraction, motionBlurRadius, cursorOverlaySize, keystrokeScale, keystrokeY, cameraSize, cameraX, cameraY, cameraRoundness]
        return scalars.allSatisfy { $0.isFinite } && keyframes.count <= 400 &&
            keyframes.allSatisfy { $0.time.isFinite && $0.time >= 0 && $0.magnification.isFinite && $0.focusX.isFinite && $0.focusY.isFinite } &&
            (background?.isValid ?? true) && (clickStyle?.isValid ?? true) && (cursorHighlight?.isValid ?? true) &&
            AOMCursorTrack(points: cursorPoints, clicks: clicks, keystrokes: keystrokes).isValid
    }
    public func outputSize(source: CGSize) -> CGSize {
        var ratio = source.width / max(1, source.height)
        switch aspect { case .source: break; case .landscape: ratio = 16 / 9; case .standard: ratio = 4 / 3; case .portrait: ratio = 9 / 16; case .square: ratio = 1 }
        let edge: Double
        switch resolution { case .source: edge = max(source.width, source.height); case .hd720: edge = 1280; case .hd1080: edge = 1920; case .uhd2160: edge = 3840 }
        return CGSize(width: max(2, floor((ratio >= 1 ? edge : edge * ratio) / 2) * 2), height: max(2, floor((ratio >= 1 ? edge / ratio : edge) / 2) * 2))
    }
}
