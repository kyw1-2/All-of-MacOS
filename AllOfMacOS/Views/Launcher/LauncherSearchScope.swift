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
        searchScope = scope
        selectedID = nil
        pendingSelection = nil
        showsActions = false
        isFieldFocused = true
        if scope == .all { queryChanged72() }
    }

    /// Keep the query intact when switching sources. The keyboard shortcut
    /// works with the field editor active, independently of plain Tab’s draft shortcut.
    var scopeStrip: some View {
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
        .help("Change search scope (⌃⇥ or ⌃⇧⇥)")
        .padding(.horizontal, AOMSpace.x3)
        .padding(.bottom, AOMSpace.x2)
        .frame(maxWidth: .infinity, alignment: .leading)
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
                    .frame(minHeight: AOMSize.tokenHeight)
                    .background(active ? launcherSelection : Color.clear, in: Capsule())
                    .contentShape(Capsule())
                }
                .buttonStyle(.plain)
                .accessibilityAddTraits(.aomSelected(active, base: .isButton))
            }
            if icons {
                Text("⌃⇥").font(AOMFont.caption).foregroundStyle(AOMCraftColor.inkSecondary)
                    .padding(.leading, AOMSpace.x1).accessibilityHidden(true)
            }
        }
        .fixedSize()
    }
}
