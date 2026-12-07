import AppKit
import SwiftUI

// 7.27: the SwiftUI views of ConflictPalette.swift, moved out of Services/ so the
// service code holds no UI.

struct ConflictPaletteView: View {
    let shortcut: String
    let names: [String]
    let choose: (Int?) -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: AOMSpace.x2) {
            Text("\(shortcut) runs \(names.count) automations").font(AOMFont.headline)
            Text("Pick one, or A for all. Esc cancels.").font(AOMFont.caption).foregroundStyle(AOMColor.textSecondary)
            VStack(spacing: 2) {
                ForEach(Array(names.prefix(9).enumerated()), id: \.offset) { index, name in
                    Button { choose(index) } label: {
                        HStack(spacing: AOMSpace.x2) {
                            Text("\(index + 1)").font(AOMFont.caption.weight(.semibold)).monospacedDigit()
                                .frame(width: 20, height: 20)
                                .background(AOMColor.track, in: RoundedRectangle(cornerRadius: AOMRadius.control, style: .continuous))
                            Text(name).font(AOMFont.body).lineLimit(1)
                            Spacer(minLength: 0)
                        }
                        .padding(.horizontal, AOMSpace.x2).padding(.vertical, AOMSpace.x1)
                        .contentShape(Rectangle())
                    }
                    .buttonStyle(AOMRowButtonStyle(radius: AOMRadius.control))
                }
            }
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
