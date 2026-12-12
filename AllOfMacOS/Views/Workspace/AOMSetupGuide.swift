import SwiftUI

extension View {
    func aomSetupGuide(isPresented: Binding<Bool>) -> some View {
        modifier(SetupGuidePresentation(isPresented: isPresented))
    }
}

/// Keep the chosen route on the presenter until the sheet has finished
/// closing. A destination can then present its own controls immediately.
private struct SetupGuidePresentation: ViewModifier {
    @Binding var isPresented: Bool
    @State private var pending: AOMSetupRoute?

    func body(content: Content) -> some View {
        content.sheet(isPresented: $isPresented, onDismiss: {
            let route = pending
            pending = nil
            route?.open()
        }) {
            AOMSetupGuide { pending = $0 }
        }
    }
}

struct AOMSetupGuide: View {
    let choose: (AOMSetupRoute) -> Void
    @Environment(\.dismiss) private var dismiss
    @State private var query = ""
    @FocusState private var searching: Bool

    var body: some View {
        let matches = AOMSetupRoute.matching(query)
        VStack(spacing: 0) {
            VStack(spacing: AOMSpace.x3) {
                HStack {
                    Text("Setup Guide").font(AOMFont.pageTitle)
                    Spacer()
                    Button("Close") { dismiss() }.keyboardShortcut(.cancelAction)
                }
                HStack(spacing: AOMSpace.x2) {
                    Button { searching = true } label: {
                        Image(systemName: "magnifyingglass")
                    }
                    .buttonStyle(.borderless)
                    .accessibilityLabel("Find a setting")
                    .keyboardShortcut("f", modifiers: .command)
                    TextField("Search tasks, settings or tools", text: $query,
                              prompt: Text("Try CPU, iStat Menus, icons or shortcuts"))
                        .focused($searching)
                        .onSubmit { if let first = matches.first { open(first) } }
                    if !query.isEmpty {
                        Button("Clear") { query = ""; searching = true }
                    }
                }
            }
            .padding(AOMSpace.cardPadding)
            AOMDivider()
            if matches.isEmpty {
                ContentUnavailableView.search(text: query)
            } else {
                List(matches) { route in
                    Button { open(route) } label: {
                        SetupTopicLabel(route: route, showsReturn: searching && route == matches.first)
                    }
                    .buttonStyle(.plain)
                    .accessibilityLabel("Open \(route.destination). \(route.goal)")
                    .accessibilityHint(Text(route.nextStep))
                    .onKeyPress(.return) { open(route); return .handled }
                }
                .listStyle(.plain)
                .id(query)
            }
        }
        .frame(minWidth: 460, idealWidth: 640, maxWidth: 800, minHeight: 360, idealHeight: 540, maxHeight: 720)
        .onAppear { searching = true }
    }

    private func open(_ route: AOMSetupRoute) {
        choose(route)
        dismiss()
    }
}

private struct SetupTopicLabel: View {
    let route: AOMSetupRoute
    let showsReturn: Bool
    @State private var hovering = false

    var body: some View {
        HStack(spacing: AOMSpace.x3) {
            Image(systemName: route.symbol)
                .font(.title3)
                .frame(width: AOMSpace.x6)
                .accessibilityHidden(true)
            VStack(alignment: .leading, spacing: AOMSpace.x1) {
                Text(route.goal).font(AOMFont.headline)
                Text(route.nextStep).font(AOMFont.body).foregroundStyle(AOMColor.textGuide)
                Text(route.destination).font(AOMFont.callout.weight(.medium))
            }
            .fixedSize(horizontal: false, vertical: true)
            Spacer(minLength: 0)
            Image(systemName: showsReturn ? "return" : "chevron.right")
                .foregroundStyle(AOMColor.textGuide)
                .accessibilityHidden(true)
        }
        .padding(AOMSpace.x2)
        .background(hovering ? AOMColor.surfaceHover : Color.clear)
        .contentShape(Rectangle())
        .onHover { hovering = $0 }
    }
}
