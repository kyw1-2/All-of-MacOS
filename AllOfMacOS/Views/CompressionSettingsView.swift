import SwiftUI

struct CompressionSettingsView: View {
    @AppStorage(ShareUpload.clipboardEnabledKey) private var optimizeClipboard = false
    @AppStorage(ShareUpload.imageFormatKey) private var format = CompressionEngine.ImageFormat.heic

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            Toggle("Compress large clipboard images", isOn: $optimizeClipboard)
            if optimizeClipboard {
                AOMFootnote("Copies stay JPEG or PNG; originals are kept for 7 days", detail: "Clipboard copies stay JPEG, or PNG when transparent, so every app can paste them. Originals are kept for seven days in Application Support → AllOfMacOS → Compressed Originals.")
                    .font(AOMFont.caption).foregroundStyle(AOMColor.textSecondary)
            }
            Picker("Image format for compressed files", selection: $format) {
                ForEach(CompressionEngine.ImageFormat.allCases) { Text($0.rawValue.uppercased()).tag($0) }
            }
        }
        .padding()
        .onChange(of: optimizeClipboard) { _, _ in ClipboardImageOptimizer.shared.refresh() }
    }
}

struct CaptureUploadSettingsRow: View {
    @ObservedObject private var remote = RemoteFilesModel.shared
    @AppStorage(ShareUpload.captureDestinationKey) private var destination = ""

    var body: some View {
        AOMSettingRow("Upload screenshots and copy a link", detail: "New screenshots are sent to the selected Remote & Sync connection.",
                      symbol: "icloud.and.arrow.up") {
            Picker("Destination", selection: $destination) {
                Text("Off").tag("")
                ForEach(remote.connections) { Text($0.name).tag($0.id.uuidString) }
                if !destination.isEmpty, !remote.connections.contains(where: { $0.id.uuidString == destination }) {
                    Text("Missing connection").tag(destination)
                }
            }
            .labelsHidden()
        }
    }
}
