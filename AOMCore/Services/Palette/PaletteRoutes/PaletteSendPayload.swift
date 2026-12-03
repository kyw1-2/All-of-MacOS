import AppKit
import CoreAudio
import Combine
import Darwin

// 7.27: split out of PaletteRoutes.swift (one type per file).

/// 7.2: the text a row hands to Send To, and what to call it there.
public struct PaletteSendPayload: Hashable {
    public let text: String
    public let title: String
    /// A clipboard entry, so Send To can queue the entry itself.
    public var clipboardEntry: UUID?

    public init(text: String, title: String, clipboardEntry: UUID? = nil) {
        self.text = text; self.title = title; self.clipboardEntry = clipboardEntry
    }
}
