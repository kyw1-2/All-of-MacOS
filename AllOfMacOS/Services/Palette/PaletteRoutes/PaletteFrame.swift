import AppKit
import CoreAudio
import Combine
import Darwin

/// A screen on the stack and what the screen below it showed.
struct PaletteFrame: Equatable {
    let route: PaletteRoute
    let returnQuery: String
    let returnSelection: String?
}
