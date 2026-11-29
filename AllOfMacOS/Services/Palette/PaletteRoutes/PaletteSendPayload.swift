import AppKit
import CoreAudio
import Combine
import Darwin

// 7.27: split out of PaletteRoutes.swift (one type per file).

/// 7.2: the text a row hands to Send To, and what to call it there.
struct PaletteSendPayload: Hashable {
    let text: String
    let title: String
    /// A clipboard entry, so Send To can queue the entry itself.
    var clipboardEntry: UUID?
}
