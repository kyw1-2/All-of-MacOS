import AppKit
import Accelerate
import CoreAudio
import AudioToolbox
import AVFoundation
import Darwin
import os

/// Playback changes independently from app names/icons. Helpers count toward
/// their owning app; a stopped or disappeared producer clears the next state.
public enum AudioPlaybackActivity {
    public static func playingOwners(_ objectsByOwner: [pid_t: [AudioObjectID]],
                              isOutputting: (AudioObjectID) -> Bool) -> Set<pid_t> {
        Set(objectsByOwner.compactMap { pid, objects in
            objects.contains(where: isOutputting) ? pid : nil
        })
    }
}
