import AppKit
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
    @AppStorage("AOMSetupGuideLanguage") private var language = SetupGuideLanguage.preferred(Locale.preferredLanguages)

    private var korean: Bool { language == .korean }

    var body: some View {
        let matches = AOMSetupRoute.matching(query)
        VStack(spacing: 0) {
            VStack(spacing: AOMSpace.x3) {
                HStack {
                    Text(korean ? "설정 가이드" : "Setup Guide").font(AOMFont.pageTitle)
                    Spacer()
                    Picker(korean ? "안내 언어" : "Guide language", selection: $language) {
                        Text("한국어").tag(SetupGuideLanguage.korean)
                        Text("English").tag(SetupGuideLanguage.english)
                    }
                    .labelsHidden()
                    .aomSegmented()
                    .fixedSize()
                    Button(korean ? "닫기" : "Close") { dismiss() }.keyboardShortcut(.cancelAction)
                }
                searchField
            }
            .padding(AOMSpace.cardPadding)
            AOMDivider()
            if matches.isEmpty {
                ContentUnavailableView.search(text: query)
                    .environment(\.locale, Locale(identifier: language.rawValue))
            } else {
                List(matches) { route in
                    let copy = route.guideCopy(in: language)
                    Button { open(route) } label: {
                        SetupTopicLabel(route: route, copy: copy, showsReturn: searching && route == matches.first)
                    }
                    .buttonStyle(AOMRowButtonStyle())
                    .accessibilityLabel(korean ? "\(copy.goal). \(route.destination) 열기" : "Open \(route.destination). \(copy.goal)")
                    .accessibilityHint(Text(copy.nextStep))
                    .onKeyPress(.return) { open(route); return .handled }
                }
                .listStyle(.plain)
                .id(query)
            }
        }
        .frame(minWidth: 460, idealWidth: 640, maxWidth: 800, minHeight: 360, idealHeight: 540, maxHeight: 720)
        .onAppear {
            if PresetManager.isUIPreview && ProcessInfo.processInfo.arguments.contains("--aom-preview-setup-guide") {
                language = .korean
            }
            searching = true
        }
    }

    private var searchField: some View {
        HStack(spacing: AOMSpace.x2) {
            Button { searching = true } label: {
                Image(systemName: "magnifyingglass")
                    .foregroundStyle(AOMColor.textGuide)
                    .frame(width: AOMIcon.hitArea, height: AOMIcon.hitArea)
                    .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .accessibilityLabel(korean ? "설정 찾기" : "Find a setting")
            .keyboardShortcut("f", modifiers: .command)
            TextField("", text: $query)
                .textFieldStyle(.plain).focusEffectDisabled()
                .font(AOMFont.body)
                .focused($searching)
                .accessibilityLabel(korean ? "작업, 설정 또는 도구 검색" : "Search tasks, settings or tools")
                .background(alignment: .leading) {
                    if query.isEmpty {
                        Text(korean ? "CPU, 아이콘, 런처 단축키 검색" : "Search CPU, icons or Launcher shortcuts")
                            .font(AOMFont.body).foregroundStyle(AOMColor.textGuide)
                            .lineLimit(1).allowsHitTesting(false).accessibilityHidden(true)
                    }
                }
                .onSubmit {
                    guard (NSApp.keyWindow?.firstResponder as? NSTextView)?.hasMarkedText() != true,
                          let first = AOMSetupRoute.matching(query).first else { return }
                    open(first)
                }
            if query.isEmpty {
                AOMKeycap(text: "⌘F").accessibilityHidden(true)
            } else {
                AOMIconButton("xmark.circle.fill", label: korean ? "검색어 지우기" : "Clear search") {
                    query = ""
                    searching = true
                }
            }
        }
        .padding(.leading, AOMSpace.x1)
        .padding(.trailing, AOMSpace.x2)
        .frame(minHeight: AOMSize.rowStandard + AOMSpace.x1)
        .background(AOMColor.sunken, in: RoundedRectangle(cornerRadius: AOMRadius.control, style: .continuous))
        .aomFocusRing(searching, radius: AOMRadius.control)
    }

    private func open(_ route: AOMSetupRoute) {
        choose(route)
        dismiss()
    }
}

private struct SetupTopicLabel: View {
    let route: AOMSetupRoute
    let copy: AOMSetupRoute.GuideCopy
    let showsReturn: Bool

    var body: some View {
        HStack(spacing: AOMSpace.x3) {
            Image(systemName: route.symbol)
                .font(AOMFont.title)
                .foregroundStyle(AOMColor.textGuide)
                .frame(width: AOMSpace.x6)
                .accessibilityHidden(true)
            VStack(alignment: .leading, spacing: AOMSpace.x1) {
                Text(copy.goal).font(AOMFont.pageStatus)
                Text(copy.nextStep).font(AOMFont.callout).foregroundStyle(AOMColor.textGuide)
                Text(route.destination).font(AOMFont.caption.weight(.medium)).foregroundStyle(AOMColor.textGuide)
            }
            .fixedSize(horizontal: false, vertical: true)
            Spacer(minLength: 0)
            Image(systemName: showsReturn ? "return" : "chevron.right")
                .foregroundStyle(AOMColor.textGuide)
                .accessibilityHidden(true)
        }
        .padding(AOMSpace.x2)
        .contentShape(Rectangle())
    }
}
