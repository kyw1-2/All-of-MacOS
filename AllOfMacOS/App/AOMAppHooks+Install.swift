import AOMCore
import AppKit
import Combine

// 7.54 (core-split experiment, docs/AOM-Core-Split-Experiment.md): the app's
// answers to what the Files and Folder Rules services in AOMCore ask. Each
// hook does what the service did itself before it moved.
extension AOMAppHooks {
    /// Called first thing in `AOMLauncher.main`, before any window, menu or module exists.
    /// 7.57: not optimised. It runs once, and the release optimiser spent 8.7 s on it alone (function signature
    /// optimisation, 8.0 s, run 49193601879's pass times); the closures it installs are their own functions and still are.
    @_optimize(none)
    static func install() {
        automationIsOn = { AutomationGate.isOn && !TriggerSuppression.shared.isPaused }
        automationAllows = { AutomationGate.allows(suppressionKind($0)) }
        isPausedForApp = { TriggerSuppression.shared.isPaused(forApp: $0) }
        pauseChanges = { TriggerSuppression.shared.$pause.map { _ in () }.eraseToAnyPublisher() }
        observeMasterSwitch = { change in AutomationGate.observe(change: change) }

        makeDialogPanel = { FilesDialogPanelController(model: $0) }
        openFilesPage = { FilesModule.openPage() }
        systemPreference = { CFPreferenceStore().value($0, domain: $1) }

        runAutomation = { id, variables, finished in
            guard let trigger = ActionExecutor.registeredTriggers.first(where: { $0.id == id }) else { return false }
            for variable in variables {
                // A path the variables can't hold must not leave the previous file's path behind.
                if !WorkflowVariables.set(variable.name, value: variable.value) { WorkflowVariables.remove(variable.name) }
            }
            ActionExecutor.executeActions(trigger.actions, triggerID: trigger.id, completion: finished)
            return true
        }
        runAsAdministrator = { path, arguments, wish in
            switch SystemToolsCommand.runAsAdministratorBlocking([.init(path: path, arguments: arguments)], wish: wish) {
            case .done: return .done
            case .cancelled: return .cancelled
            case .failed(let message): return .failed(message)
            }
        }
        folderRulesStatus = { AOMModuleStatusBoard.folderRules }
        showHUD = { title, detail in GestureHUD.shared.show(title: title, detail: detail) }
    }

    private static func suppressionKind(_ input: Input) -> TriggerSuppressionKind {
        switch input {
        case .trackpad: return .trackpad
        case .keyboard: return .keyboard
        case .mouse: return .mouse
        case .drawing: return .drawing
        case .system: return .system
        }
    }
}

extension FilesDialogPanelController: FilesDialogPanelHosting {}

extension AOMModuleStatus: AOMModuleStatusLine {}
