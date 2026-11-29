import AppKit
import Accelerate
import CoreAudio
import AudioToolbox
import AVFoundation
import Darwin
import os

// 7.27: split out of AppAudioEngine.swift (one type per file).

/// Value snapshot for fallback helper ownership. Bundle URLs are resolved once
/// per sweep, not once per helper times every running app.
struct AudioOwnerIdentity {
    let pid: pid_t
    let bundleID: String
    let bundlePath: String?

    static func uniqueOwner(bundleID: String, processPath: String?, among apps: [Self]) -> pid_t? {
        var match: pid_t?
        for app in apps {
            let matchesBundle = bundleID == app.bundleID || bundleID.hasPrefix(app.bundleID + ".")
            let matchesPath = app.bundlePath.map { path in processPath?.hasPrefix(path + "/") == true } ?? false
            guard matchesBundle || matchesPath else { continue }
            guard match == nil else { return nil }
            match = app.pid
        }
        return match
    }
}
