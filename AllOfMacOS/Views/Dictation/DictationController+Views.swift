import AppKit
import AVFoundation
import Carbon
import os
import Speech
import SwiftUI

struct DictationHUDView: View {
    @ObservedObject var model: DictationHUDModel
    var body: some View {
        HStack(spacing: 8) {
            Image(systemName: "waveform").foregroundStyle(.tint)
            Text(model.text).font(AOMFont.callout).lineLimit(1).truncationMode(.head)
        }
        .padding(.horizontal, 9).frame(width: model.width, height: 36, alignment: .leading)
        .background(.regularMaterial, in: Capsule())
    }
}
