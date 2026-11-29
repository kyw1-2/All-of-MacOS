import AppKit
import CoreAudio
import Combine
import Darwin

// 7.27: split out of PaletteRoutes.swift (one type per file).

/// Outputs and inputs read off the main thread (HAL reads can block while
/// an AirPlay receiver wakes).
struct PaletteSoundDevices: Equatable {
    var outputs: [AudioOutputDevice] = []
    var inputs: [AudioOutputDevice] = []
    var currentOutput: AudioDeviceID?
    var currentInput: AudioDeviceID?
    var isMuted = false

    static func load() async -> PaletteSoundDevices {
        await Task.detached(priority: .userInitiated) {
            AudioOutputService.invalidateDeviceCache()
            let output = AudioOutputService.currentDeviceID()
            return PaletteSoundDevices(outputs: AudioOutputService.devices(), inputs: AudioOutputService.inputDevices(),
                                       currentOutput: output, currentInput: AudioOutputService.currentInputDeviceID(),
                                       isMuted: AudioOutputService.isOutputMuted())
        }.value
    }
}
