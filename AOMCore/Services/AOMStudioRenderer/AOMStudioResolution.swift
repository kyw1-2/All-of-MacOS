import Foundation
import CoreGraphics
import CoreImage
import AppKit
import AVFoundation
import ImageIO

// 7.27: split out of AOMStudioRenderer.swift (one type per file).

public enum AOMStudioResolution: String, Codable, CaseIterable, Sendable {
    case source, hd720, hd1080, uhd2160
    public var displayName: String {
        switch self { case .source: "Original size"; case .hd720: "1280 px long edge"; case .hd1080: "1920 px long edge"; case .uhd2160: "3840 px long edge" }
    }
}
