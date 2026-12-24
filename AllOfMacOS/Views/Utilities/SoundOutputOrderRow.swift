import AOMCore
import SwiftUI

/// Settings › General › "Sound output order": the switch and the order.
struct SoundOutputOrderRow: View {
    static let title = "Sound output order"
    static let detail = "When speakers or headphones come and go, sound goes to the first one there"

    @ObservedObject private var service = SoundOutputOrderService.shared
    @State private var isOn = SoundOutputOrderService.isOn

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            HubRowShell(icon: "hifispeaker.2", tint: .pink, title: Self.title, subtitle: Self.detail, onLabelTap: { isOn.toggle() }) {
                Toggle("", isOn: $isOn).labelsHidden().toggleStyle(AOMRowSwitchStyle()).accessibilityLabel(Self.title)
            }
            if isOn { list }
        }
        .onChange(of: isOn) { _, value in SoundOutputOrderService.isOn = value; service.apply() }
        .onAppear { if isOn { service.showPreviewSample() } }
    }

    private var list: some View {
        VStack(alignment: .leading, spacing: AOMSpace.x1) {
            AOMReorderStack(items: service.rows, spacing: AOMSpace.x1, name: \.name, move: service.move(from:to:)) { row, _, handle in
                let isHere = service.connected.contains(row.uid)
                HStack(spacing: AOMSpace.x2) {
                    handle
                    Image(systemName: row.symbol).foregroundStyle(AOMColor.textSecondary).frame(width: AOMIcon.row).accessibilityHidden(true)
                    Text(row.name).aomText(AOMFont.callout, isHere ? AOMColor.text : AOMColor.textGuide).lineLimit(1)
                    if row.isNever { AOMStatusPill("By hand only", tone: .neutral, symbol: "hand.raised") }
                    Spacer(minLength: AOMSpace.x2)
                    if let state = state(row, isHere: isHere) { Text(state).aomText(AOMFont.caption, AOMColor.textGuide) }
                    AOMActionsButton("Actions for \(row.name)") { actions(row, isHere: isHere, handle: handle) }
                }
                .aomActionMenu(ring: AOMRadius.well) { actions(row, isHere: isHere, handle: handle) }
            }
            Text("What you pick yourself in the Sound menu stays until it disconnects.").aomText(AOMFont.caption, AOMColor.textGuide)
                .padding(.top, AOMSpace.x1)
        }
        .padding(.leading, AOMSpace.rowInset + AOMSpace.x5)
        .padding(.trailing, AOMSpace.rowInset)
        .padding(.vertical, AOMSpace.x2)
        .overlay(alignment: .top) { AOMRowDivider(inset: AOMSpace.rowInset + AOMSpace.x5) }
    }

    private func state(_ row: SoundOutputOrderService.Row, isHere: Bool) -> String? {
        service.current == row.uid ? "Playing" : isHere ? nil : "Not connected"
    }

    private func actions(_ row: SoundOutputOrderService.Row, isHere: Bool, handle: AOMReorderHandle) -> [AOMBarAction] {
        var actions: [AOMBarAction] = []
        if isHere, service.current != row.uid {
            actions.append(.choice("Play Here", symbol: "speaker.wave.2") { service.play(on: row) })
        }
        actions.append(.choice(row.isNever ? "Switch Here by Itself" : "Only by Hand", symbol: row.isNever ? "arrow.triangle.swap" : "hand.raised") {
            service.setNever(row.uid, !row.isNever)
        })
        return isHere ? actions + handle.actions : actions + handle.actions(remove: "Forget") { service.forget(row.uid) }
    }
}
