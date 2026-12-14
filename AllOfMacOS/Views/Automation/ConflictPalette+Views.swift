import AppKit
import SwiftUI

// 7.27: the SwiftUI views of ConflictPalette.swift, moved out of Services/ so the
// service code holds no UI.

struct ConflictPaletteView: View {
    let shortcut: String
    let names: [String]
    let choose: (Int?) -> Void
    private static let badge: CGFloat = 20
    private static let rowGap: CGFloat = 2

    var body: some View {
        VStack(alignment: .leading, spacing: AOMSpace.x2) {
            Text("\(shortcut) runs \(names.count) automations").font(AOMFont.headline)
            Text("Pick one, or A for all. Esc cancels.").font(AOMFont.caption).foregroundStyle(AOMColor.textGuide)
            // 7.61 (line audit W13): every automation, not the first nine; 1–9 keys
            // pick those, the rest by pointer or VoiceOver. Nine rows show at a time.
            ScrollView {
                VStack(spacing: Self.rowGap) {
                    ForEach(Array(names.enumerated()), id: \.offset) { index, name in
                        Button { choose(index) } label: {
                            HStack(spacing: AOMSpace.x2) {
                                Text(index < 9 ? "\(index + 1)" : "").font(AOMFont.caption.weight(.semibold)).monospacedDigit()
                                    .frame(width: Self.badge, height: Self.badge)
                                    .background(AOMColor.track, in: RoundedRectangle(cornerRadius: AOMRadius.control, style: .continuous))
                                Text(name).font(AOMFont.body).lineLimit(1)
                                Spacer(minLength: 0)
                            }
                            .frame(height: Self.badge)
                            .padding(.horizontal, AOMSpace.x2).padding(.vertical, AOMSpace.x1)
                            .contentShape(Rectangle())
                        }
                        .buttonStyle(AOMRowButtonStyle(radius: AOMRadius.control))
                    }
                }
            }
            .frame(height: CGFloat(min(names.count, 9)) * (Self.badge + 2 * AOMSpace.x1 + Self.rowGap) - Self.rowGap)
            HStack {
                Spacer()
                Button("Run All") { choose(nil) }.aomGlassButton().controlSize(.small)
            }
        }
        .padding(AOMSpace.x4)
        .frame(width: 340)
        .aomFloatingSurface(.hud, radius: AOMRadius.hud)
    }
}
