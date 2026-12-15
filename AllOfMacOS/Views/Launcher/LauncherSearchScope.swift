import SwiftUI

extension QuickCommandPalette {
    enum SearchScope: String, CaseIterable, Hashable {
        case all = "All"
        case apps = "Apps"
        case commands = "Commands"
        case files = "Files"
        case automations = "Automations"

        func next(backward: Bool) -> Self {
            let scopes = Self.allCases
            let index = scopes.firstIndex(of: self) ?? 0
            return scopes[(index + (backward ? scopes.count - 1 : 1)) % scopes.count]
        }

        var prompt: String {
            switch self {
            case .all: "Search apps, files and commands"
            case .apps: "Search installed apps"
            case .commands: "Find a command or setting"
            case .files: "Search files and folders"
            case .automations: "Find an automation"
            }
        }

        var emptyTitle: String {
            switch self {
            case .all: "Nothing here yet"
            case .apps: "No running apps to show"
            case .commands: "No commands to show"
            case .files: "No recent files or favorite folders"
            case .automations: "No automations in this preset"
            }
        }

        var symbol: String {
            switch self {
            case .all: "magnifyingglass"
            case .apps: "square.grid.2x2"
            case .commands: "command"
            case .files: "folder"
            case .automations: "bolt"
            }
        }
    }

    func selectScope(_ scope: SearchScope) {
        guard scope != searchScope else { isFieldFocused = true; return }
        searchScope = scope
        selectedID = nil
        pendingSelection = nil
        actionTarget = nil
        isFieldFocused = true
        if scope == .all { queryChanged72() }
    }

    /// 7.67 (redesign P1): the scope is a menu at the search line's end, so
    /// the results start right under the search. The query stays when the
    /// scope changes; ⌃⇥ and ⌃⇧⇥ still step through the scopes.
    func scopeMenu(compact: Bool) -> some View {
        Menu {
            ForEach(SearchScope.allCases, id: \.self) { scope in
                Toggle(isOn: Binding(get: { searchScope == scope }, set: { if $0 { selectScope(scope) } })) {
                    Label(scope.rawValue, systemImage: scope.symbol)
                }
            }
        } label: {
            HStack(spacing: AOMSpace.x1) {
                if searchScope != .all {
                    Image(systemName: searchScope.symbol)
                        .aomText(AOMFont.callout, AOMCraftColor.ink)
                }
                if !compact || searchScope == .all {
                    Text(searchScope.rawValue)
                        .aomText(AOMFont.callout.weight(.medium), searchScope == .all ? AOMCraftColor.inkSecondary : AOMCraftColor.ink)
                }
                Image(systemName: "chevron.down")
                    .aomText(AOMFont.badge.weight(.semibold), AOMCraftColor.inkSecondary)
            }
            .padding(.horizontal, AOMSpace.x2)
            .frame(minHeight: AOMSize.tokenHeight)
            .background(searchScope == .all ? Color.clear : launcherSelection,
                        in: RoundedRectangle(cornerRadius: AOMRadius.control, style: .continuous))
            .contentShape(Rectangle())
        }
        .menuStyle(.button)
        .buttonStyle(.plain)
        .menuIndicator(.hidden)
        .fixedSize()
        .help("Search scope: \(searchScope.rawValue) (⌃⇥ or ⌃⇧⇥)")
        .accessibilityLabel("Search scope")
        .accessibilityValue(searchScope.rawValue)
    }
}
