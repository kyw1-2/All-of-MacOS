import AOMCore
import Foundation

/// Read-only fixtures for CI. The page displays this configuration without
/// writing it through the engine or opening any actual folder.
enum FolderRulesPageSamples {
    #if DEBUG || AOM_INTERNAL_PREVIEWS
    static var enabled: Bool {
        PresetManager.isUIPreview && CommandLine.arguments.contains("--aom-preview-sample-data")
    }

    static let config: FolderRulesConfig = {
        let inbox = FolderRuleFolder(path: "/Sample Files/Inbox")
        let downloads = FolderRuleFolder(path: "/Sample Files/Downloads")
        return FolderRulesConfig(folders: [inbox, downloads], rules: [
            FolderRule(folderID: inbox.id, name: "File invoices",
                       conditions: [FolderRuleCondition(attribute: .name, values: ["invoice"])],
                       actions: [FolderRuleAction(kind: .move, folderPath: "/Sample Files/Invoices")]),
            FolderRule(folderID: inbox.id, name: "Tag reference PDFs",
                       conditions: [FolderRuleCondition(attribute: .fileExtension, values: ["pdf"])],
                       actions: [FolderRuleAction(kind: .addTags, tags: ["Reference"])]),
            FolderRule(folderID: downloads.id, name: "Collect archives",
                       conditions: [FolderRuleCondition(attribute: .fileExtension, values: ["zip"])],
                       actions: [FolderRuleAction(kind: .move, folderPath: "/Sample Files/Archives")])
        ])
    }()

    static func preview(_ rule: FolderRule) -> FolderRulePreview {
        guard let folder = config.folder(rule.folderID) else {
            return FolderRulePreview(ruleID: rule.id, folderState: .missing, items: [], inProgress: 0, scanned: 0)
        }
        let name = rule.folderID == config.folders.last?.id ? "Resources.zip" : "November invoice.pdf"
        let url = folder.url.appendingPathComponent(name)
        let file = FolderRuleFileInfo(url: url, name: name)
        let plan = FolderRulePlanDescriber.plan(rule, info: file, now: Date(), counter: 1)
        let item = FolderRulePreviewItem(id: url.path, info: file, state: .willRun,
                                         steps: plan.steps, change: plan.change, conditionResults: rule.conditions.map { _ in true })
        var items = [item]
        if CommandLine.arguments.contains("--aom-preview-rules-mixed") {
            let states: [FolderRulePreviewItem.State] = [.needsReview("Check PDF"), .waiting, .handled]
            for index in 0..<10 {
                let state: FolderRulePreviewItem.State = index < states.count ? states[index] : .willRun
                let name = "Invoice \(index + 1).pdf"
                let url = folder.url.appendingPathComponent(name)
                let source = FolderRuleFileInfo(url: url, name: name)
                let plan = FolderRulePlanDescriber.plan(rule, info: source, now: Date(), counter: index + 2)
                items.append(FolderRulePreviewItem(id: url.path, info: source, state: state, steps: plan.steps, change: plan.change,
                                                   conditionResults: rule.conditions.map { _ in true }))
            }
        }
        return FolderRulePreview(ruleID: rule.id, folderState: .ok(items: items.count),
                                 items: items, inProgress: 0, scanned: items.count + 41)
    }
    #else
    static var enabled: Bool { false }
    #endif

}
