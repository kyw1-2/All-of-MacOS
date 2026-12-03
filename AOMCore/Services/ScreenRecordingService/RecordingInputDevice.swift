import AppKit
import AVFoundation
import CoreMedia
import CoreGraphics
import CoreImage
import Carbon
import Foundation
import ScreenCaptureKit
import SwiftUI

// 7.27: split out of ScreenRecordingService.swift (one type per file).

/// Cameras and microphones a recording can use (3.3.3, CS-33/35 device
/// choice). Listing devices records nothing and needs no permission.
public struct RecordingInputDevice: Identifiable, Equatable {
    public let id: String
    public let name: String

    public static func cameras() -> [RecordingInputDevice] {
        AVCaptureDevice.DiscoverySession(deviceTypes: [.builtInWideAngleCamera, .external, .continuityCamera],
                                         mediaType: .video, position: .unspecified)
            .devices.map { RecordingInputDevice(id: $0.uniqueID, name: $0.localizedName) }
    }

    public static func microphones() -> [RecordingInputDevice] {
        AVCaptureDevice.DiscoverySession(deviceTypes: [.microphone], mediaType: .audio, position: .unspecified)
            .devices.map { RecordingInputDevice(id: $0.uniqueID, name: $0.localizedName) }
    }

    /// The stored choice when that device is connected; nil means the system
    /// default, so an unplugged camera or microphone never blocks a take.
    public static func chosen(_ stored: String, among available: [String]) -> String? {
        let id = stored.trimmingCharacters(in: .whitespacesAndNewlines)
        return !id.isEmpty && available.contains(id) ? id : nil
    }
}
