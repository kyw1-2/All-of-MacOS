import AppKit

/// 7.28: the automation steps of the roadmap-16 features (DeepSeek
/// 2026-11-29). Each opens or switches one feature on the main actor.
enum Actions728 {
    static let handled: Set<ActionType> = [
        .toggleWindowDimming, .toggleScreenDrawing, .toggleSpotlightPointer, .toggleHighlightPointer, .toggleMagnifierPointer,
        .clearScreenDrawing, .toggleScratchpad, .newScratchNoteFromClipboard, .showTwoFactorCodes,
        .linkCurrentItem, .showLinkedItems, .showBluetoothBatteries, .showNetworkConnections,
        // 7.29
        .openArchives, .convertMedia, .compareFiles,
    ]

    static func handles(_ type: ActionType) -> Bool { handled.contains(type) }

    static func perform(_ action: TriggerAction, completion: @escaping (Bool) -> Void) {
        let type = action.actionType
        let work = { MainActor.assumeIsolated { completion(run(type)) } }
        if Thread.isMainThread { work() } else { DispatchQueue.main.async(execute: work) }
    }

    @MainActor
    static func run(_ type: ActionType) -> Bool {
        switch type {
        case .toggleWindowDimming: WindowDimmer.shared.toggle()
        case .toggleScreenDrawing: PresenterOverlay.shared.toggleDrawing()
        case .toggleSpotlightPointer: PresenterOverlay.shared.togglePointer(.spotlight)
        case .toggleHighlightPointer: PresenterOverlay.shared.togglePointer(.highlight)
        case .toggleMagnifierPointer: PresenterOverlay.shared.togglePointer(.magnifier)
        case .clearScreenDrawing: PresenterOverlay.shared.clear()
        case .toggleScratchpad: ScratchpadController.shared.toggle()
        case .newScratchNoteFromClipboard: ScratchpadController.shared.newFromClipboard()
        case .showTwoFactorCodes: AOMFileToolsLauncher.twoFactorCodes()
        case .linkCurrentItem: ItemLinks.shared.linkCurrentItem()
        case .showLinkedItems: ItemLinks.shared.showRelatedToCurrentItem()
        case .showBluetoothBatteries: AOMFileToolsLauncher.bluetoothBatteries()
        case .showNetworkConnections: AOMFileToolsLauncher.connections()
        case .openArchives: AOMFileToolsLauncher.archives()
        case .convertMedia: AOMFileToolsLauncher.convertMedia()
        case .compareFiles: AOMFileToolsLauncher.compareFiles()
        default: return false
        }
        return true
    }
}
