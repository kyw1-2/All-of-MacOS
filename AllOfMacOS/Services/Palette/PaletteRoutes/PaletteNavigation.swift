import AOMCore
import AppKit
import CoreAudio
import Combine
import Darwin

// 7.27: split out of PaletteRoutes.swift (one type per file).

/// The launcher's stack, pure for tests: push keeps the query and the
/// selected row of the screen it covers; pop gives them back.
struct PaletteNavigation: Equatable {
    private(set) var frames: [PaletteFrame] = []

    var current: PaletteRoute? { frames.last?.route }
    var depth: Int { frames.count }
    var isRoot: Bool { frames.isEmpty }

    mutating func push(_ route: PaletteRoute, query: String, selection: String?) {
        // A confirmation never stacks on another one.
        if route == .confirm, current == .confirm { frames.removeLast() }
        frames.append(PaletteFrame(route: route, returnQuery: query, returnSelection: selection))
    }

    /// The frame that was on top, whose return values the caller restores.
    @discardableResult
    mutating func pop() -> PaletteFrame? { frames.popLast() }


    /// Titles for the search field's breadcrumb, root first.
    var breadcrumb: [String] { frames.filter { $0.route != .confirm }.map(\.route.title) }
}
