import AOMCore
import AVFoundation
import Foundation

/// 9.0-t (Audio Hijack says it beside its own Start): a step that is missing
/// between Record and a recording, known before an area is drawn. A
/// permission macOS hasn't asked about yet is not one: starting asks.
enum RecordingStep: Equatable, CaseIterable {
    case microphone, camera, microphoneSystem, space

    /// Pure: what stops a recording with these settings, in the order to fix it.
    static func missing(audio: RecordingAudioSource, gif: Bool, camera wantsCamera: Bool, microphoneAccess: AVAuthorizationStatus,
                        cameraAccess: AVAuthorizationStatus, microphoneSupported: Bool, freeBytes: Int64?) -> [RecordingStep] {
        // A GIF has no sound, so it asks for no microphone.
        let wantsMicrophone = !gif && (audio == .microphone || audio == .computerAndMicrophone)
        func refused(_ status: AVAuthorizationStatus) -> Bool { status == .denied || status == .restricted }
        var steps: [RecordingStep] = []
        if wantsMicrophone, !microphoneSupported { steps.append(.microphoneSystem) }
        if wantsMicrophone, microphoneSupported, refused(microphoneAccess) { steps.append(.microphone) }
        if wantsCamera, refused(cameraAccess) { steps.append(.camera) }
        if let freeBytes, freeBytes < ScreenRecordingService.minimumFreeBytes { steps.append(.space) }
        return steps
    }

    /// The steps missing on this Mac now.
    static func missing() -> [RecordingStep] {
        let microphoneSupported: Bool
        if #available(macOS 15.0, *) { microphoneSupported = true } else { microphoneSupported = false }
        return missing(audio: CaptureSettings.recordingAudioSource,
                       gif: UserDefaults.standard.string(forKey: CaptureSettings.PreferenceKey.recordingOutputFormat) == "gif",
                       camera: CaptureSettings.recordingCameraOverlay,
                       microphoneAccess: AVCaptureDevice.authorizationStatus(for: .audio),
                       cameraAccess: AVCaptureDevice.authorizationStatus(for: .video),
                       microphoneSupported: microphoneSupported,
                       freeBytes: try? CaptureSettings.saveDirectory.resourceValues(forKeys: [.volumeAvailableCapacityForImportantUsageKey])
                           .volumeAvailableCapacityForImportantUsage)
    }

    /// Beside the button: what is missing, in three words or so.
    var title: String {
        switch self {
        case .microphone: "Microphone is off"
        case .camera: "Camera is off"
        case .microphoneSystem: "Needs macOS 15"
        case .space: "Disk is almost full"
        }
    }

    /// The whole sentence, and the way on.
    var detail: String {
        switch self {
        case .microphone: "Allow AOM in Privacy & Security › Microphone, or record without it (Capture Settings › Recording)."
        case .camera: "Allow AOM in Privacy & Security › Camera, or turn the camera overlay off in Capture Settings."
        case .microphoneSystem: "Recording the microphone needs macOS 15. Choose Computer Audio or Off in Capture Settings."
        case .space: "Less than 2 GB is free where recordings are saved. Free up space or choose another folder."
        }
    }

    /// The Privacy pane that settles it; nil where Capture Settings does.
    var privacyPane: String? {
        switch self {
        case .microphone: "x-apple.systempreferences:com.apple.preference.security?Privacy_Microphone"
        case .camera: "x-apple.systempreferences:com.apple.preference.security?Privacy_Camera"
        case .microphoneSystem, .space: nil
        }
    }
}
