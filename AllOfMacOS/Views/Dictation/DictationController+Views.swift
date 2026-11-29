import AppKit
import AVFoundation
import Carbon
import os
import Speech
import SwiftUI

// 7.27: the SwiftUI views of DictationController.swift, moved out of Services/ so the
// service code holds no UI.

struct DictationHUDView: View {
    @ObservedObject var model: DictationHUDModel
    var body: some View {
        HStack(spacing: 8) {
            Image(systemName: "waveform").foregroundStyle(.tint)
            Text(model.text).font(.callout).lineLimit(1).truncationMode(.head)
        }
        .padding(.horizontal, 9).frame(width: model.width, height: 36, alignment: .leading)
        .background(.regularMaterial, in: Capsule())
    }
}
