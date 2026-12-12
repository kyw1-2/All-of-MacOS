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
        showsActions = false
        isFieldFocused = true
        if scope == .all { queryChanged72() }
    }

    /// Keep the query intact when switching sources. The keyboard shortcut
    /// works with the field editor active, independently of plain Tab’s draft shortcut.
    func scopeStrip(count: Int) -> some View {
        HStack(spacing: AOMSpace.x2) {
            ViewThatFits(in: .horizontal) {
                scopeButtons(icons: true)
                scopeButtons(icons: false)
                Menu {
                    ForEach(SearchScope.allCases, id: \.self) { scope in
                        Button { selectScope(scope) } label: { Label(scope.rawValue, systemImage: scope.symbol) }
                    }
                } label: {
                    Label(searchScope.rawValue, systemImage: searchScope.symbol)
                }
                .fixedSize()
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            .help("Change search scope (⌃⇥ or ⌃⇧⇥)")
            if host == .launcher, AOMLauncherController.shared.panelSize.width >= 660 {
                if isSearching {
                    Text(count == 1 ? "1 result" : "\(count) results")
                        .font(AOMFont.caption.monospacedDigit())
                        .foregroundStyle(AOMColor.textGuide)
                        .fixedSize()
                } else {
                    AOMCraftKeycap(text: "⌃⇥")
                        .accessibilityLabel("Control Tab changes the search scope")
                }
            }
        }
        .padding(.horizontal, AOMSpace.x4)
        .padding(.bottom, AOMSpace.x2)
    }

    private func scopeButtons(icons: Bool) -> some View {
        HStack(spacing: AOMSpace.x1) {
            ForEach(SearchScope.allCases, id: \.self) { scope in
                let active = searchScope == scope
                Button { selectScope(scope) } label: {
                    HStack(spacing: AOMSpace.x1) {
                        if icons { Image(systemName: scope.symbol).accessibilityHidden(true) }
                        Text(scope.rawValue)
                    }
                    .font(AOMFont.callout.weight(active ? .semibold : .regular))
                    .foregroundStyle(active ? AOMCraftColor.ink : AOMCraftColor.inkSecondary)
                    .padding(.horizontal, AOMSpace.x2)
                    .frame(minHeight: AOMSize.rowSingle)
                    .background(active ? launcherSelection : Color.clear,
                                in: RoundedRectangle(cornerRadius: AOMRadius.control, style: .continuous))
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .aomCalmHover(radius: AOMRadius.control)
                .accessibilityAddTraits(.aomSelected(active, base: .isButton))
            }
        }
        .fixedSize()
    }
}
