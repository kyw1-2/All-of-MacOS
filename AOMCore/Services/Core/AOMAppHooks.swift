import Combine
import CoreGraphics
import Foundation

/// 7.54 (core-split experiment, docs/AOM-Core-Split-Experiment.md): what the
/// Files and Folder Rules services ask of the app now that they live in
/// AOMCore, which can't name the app's automation gate, Automation engine,
/// panels or status board. The app sets every hook first thing in
/// `AOMLauncher.main` (`AOMAppHooks.install()`), before any window, menu or
/// module exists. Until then, and under `swift test`, which never runs
/// `main`, each hook gives the inert answer: automation on and not paused,
/// no panel, no status tile, no HUD, no automation to run.
public enum AOMAppHooks {
    // MARK: Pause AOM — `AutomationGate` and `TriggerSuppression`

    /// The family of input that asks (the app's `TriggerSuppressionKind`).
    public enum Input: Sendable {
        case trackpad, keyboard, mouse, drawing
        /// Scheduled and system events: no physical input.
        case system
    }

    /// The master switch is on and no timed or indefinite pause runs
    /// (`AutomationGate.isOn && !TriggerSuppression.shared.isPaused`).
    nonisolated(unsafe) public static var automationIsOn: () -> Bool = { true }
    /// Input of this family may act now: the master switch and every
    /// suppression rule (`AutomationGate.allows`).
    nonisolated(unsafe) public static var automationAllows: (Input) -> Bool = { _ in true }
    /// AOM is paused for this app (`TriggerSuppression.shared.isPaused(forApp:)`).
    nonisolated(unsafe) public static var isPausedForApp: (String?) -> Bool = { _ in false }
    /// Publishes once on subscription and again whenever a pause starts or
    /// ends (`TriggerSuppression.shared.$pause`).
    nonisolated(unsafe) public static var pauseChanges: () -> AnyPublisher<Void, Never> = { Empty().eraseToAnyPublisher() }
    /// Calls `change` on main when the master switch is written
    /// (`AutomationGate.observe`). Keep the observation.
    nonisolated(unsafe) public static var observeMasterSwitch: (_ change: @escaping @MainActor () -> Void) -> NSKeyValueObservation? = { _ in nil }

    // MARK: Files

    /// The panel beside an Open or Save dialog (`FilesDialogPanelController`).
    nonisolated(unsafe) public static var makeDialogPanel: @MainActor (FilesDialogPanelModel) -> FilesDialogPanelHosting? = { _ in nil }
    /// Shows the Files page in the main window (`FilesModule.openPage`).
    nonisolated(unsafe) public static var openFilesPage: @MainActor () -> Void = {}
    /// A preference read through cfprefsd (`CFPreferenceStore.value`).
    nonisolated(unsafe) public static var systemPreference: (_ key: String, _ domain: String) -> Any? = { _, _ in nil }

    // MARK: Folder Rules

    /// Starts the turned-on automation `id` after setting `variables` in
    /// order (`WorkflowVariables`), and calls `finished` with whether its
    /// actions ran to the end (`ActionExecutor`). False when no turned-on
    /// automation has that id; nothing ran.
    nonisolated(unsafe) public static var runAutomation: @MainActor (_ id: UUID, _ variables: [(name: String, value: String)],
                                                                     _ finished: @escaping (Bool) -> Void) -> Bool = { _, _, _ in false }
    /// Runs a tool through the standard administrator prompt
    /// (`SystemToolsCommand.runAsAdministratorBlocking`); `wish` ends "All of
    /// MacOS wants to …" there. Waits for the password and for the tool: call
    /// it off the main thread.
    nonisolated(unsafe) public static var runAsAdministrator: @Sendable (_ path: String, _ arguments: [String], _ wish: String) -> AdministratorOutcome = { _, _, _ in
        .failed("All of MacOS can't ask for an administrator password here.")
    }
    /// Folder Rules' Workspace tile and sidebar line (`AOMModuleStatusBoard.folderRules`).
    nonisolated(unsafe) public static var folderRulesStatus: @MainActor () -> AOMModuleStatusLine? = { nil }
    /// The gesture HUD's message (`GestureHUD.shared.show`).
    nonisolated(unsafe) public static var showHUD: (_ title: String, _ detail: String?) -> Void = { _, _ in }

    /// How an administrator prompt ended.
    public enum AdministratorOutcome: Equatable, Sendable {
        case done, cancelled, failed(String)
    }
}

/// The small panel beside an Open or Save dialog (the app's `FilesDialogPanelController`).
@MainActor
public protocol FilesDialogPanelHosting: AnyObject {
    func attach(to axFrame: CGRect)
    func move(to axFrame: CGRect)
    func detach()
}

/// A module's Workspace tile and sidebar line (the app's `AOMModuleStatus`).
@MainActor
public protocol AOMModuleStatusLine: AnyObject {
    var isOn: Bool? { get set }
    var count: Int? { get set }
    var unit: String { get set }
    var detail: String { get set }
    var attention: String? { get set }
    var setOn: ((Bool) -> Void)? { get set }
}
