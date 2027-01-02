import AOMCore
import AppKit
import SwiftUI

/// Detachable Diagnostics & Live Touch Drawer.
/// Replaces the permanent 260pt window split with an on-demand slide-in panel
/// that can also be detached into an independent floating utility window.
struct DiagnosticDrawerView: View {
    /// Handed to the detached window; not observed.
    let appState: AppState
    @Binding var showLog: Bool
    @Binding var showTouchVisualizer: Bool
    var nativeInspector = false
    @ObservedObject private var gestureLog = GestureLog.shared

    var body: some View {
        VStack(spacing: 0) {
            // Header
            HStack(spacing: AOMSpace.x2) {
                Image(systemName: "terminal.fill")
                    .aomText(AOMFont.body, AOMColor.textSecondary)
                    .accessibilityHidden(true)
                Text(AOMDiagnosticsNames.menu)
                    .aomText(AOMFont.section, AOMColor.text)
                    .accessibilityAddTraits(.isHeader)
                Spacer()

                Button {
                    openDetachedWindow()
                } label: {
                    Image(systemName: "arrow.up.forward.square")
                        .aomText(AOMFont.body, AOMColor.textSecondary)
                        .frame(width: AOMIcon.hitArea, height: AOMIcon.hitArea)
                        .contentShape(Rectangle())
                }
                .buttonStyle(AOMPressStyle())
                .help("Detach into floating window")
                .accessibilityLabel("Detach into floating window")

                Button {
                    withAnimation(AOMMotion.panel) {
                        showLog = false
                        showTouchVisualizer = false
                    }
                } label: {
                    Image(systemName: "xmark")
                        .aomText(AOMFont.callout.weight(.semibold), AOMColor.textSecondary)
                        .frame(width: AOMIcon.hitArea, height: AOMIcon.hitArea)
                        .contentShape(Rectangle())
                }
                .buttonStyle(AOMPressStyle())
                .help(AOMDiagnosticsNames.close)
                .accessibilityLabel(AOMDiagnosticsNames.close)
            }
            .padding(.horizontal, AOMSpace.rowInset)
            .frame(height: AOMSize.rowStandard)

            AOMDivider()
            Button("Explain this shortcut…") { ShortcutExplanationView.show() }
                .padding(.horizontal, AOMSpace.rowInset)
                .padding(.vertical, AOMSpace.x1)

            if showLog {
                LogSidePanel(entries: gestureLog.entries)
                    .frame(maxHeight: .infinity)
            }

            if showTouchVisualizer {
                if showLog { AOMDivider() }
                VStack(spacing: AOMSpace.x1) {
                    HStack {
                        Image(systemName: "hand.point.up.braille.fill")
                            .aomText(AOMFont.callout, AOMColor.textSecondary)
                            .accessibilityHidden(true)
                        Text("Live Touch Visualizer")
                            .aomText(AOMFont.callout.weight(.medium), AOMColor.textGuide)
                        Spacer()
                    }
                    .padding(.horizontal, AOMSpace.rowInset)
                    .padding(.top, AOMSpace.x2)

                    LiveTouchView()
                        .frame(maxWidth: .infinity)
                        .padding(.horizontal, AOMSpace.x2)
                        .padding(.bottom, AOMSpace.x2)
                }
                .frame(height: showLog ? AOMFeatureSize.touchVisualizer : AOMFeatureSize.touchVisualizerTall)
                .background(AOMColor.surface)
            }
        }
        // On wide windows the system draws the inspector's boundary and
        // chrome. The narrow overlay still needs an opaque backing.
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .background { if !nativeInspector { AOMColor.canvas } }
        .overlay(alignment: .leading) {
            if !nativeInspector { AOMDivider(axis: .vertical) }
        }
    }

    private func openDetachedWindow() {
        withAnimation(AOMMotion.panel) {
            showLog = false
            showTouchVisualizer = false
        }
        DiagnosticFloatingWindowController.shared.show(appState: appState)
    }
}

/// Floating window for diagnostics when detached from main window
final class DiagnosticFloatingWindowController: NSWindowController, NSWindowDelegate {
    static let shared = DiagnosticFloatingWindowController()

    convenience init() {
        let panel = NSPanel(
            contentRect: NSRect(x: 100, y: 100, width: 320, height: 480),
            styleMask: [.titled, .closable, .resizable, .utilityWindow],
            backing: .buffered,
            defer: false
        )
        panel.title = "AOM Diagnostics"
        panel.isFloatingPanel = true
        panel.level = .floating
        panel.isReleasedWhenClosed = false
        self.init(window: panel)
        panel.delegate = self
    }

    func show(appState: AppState) {
        guard let window else { return }
        // The new hosting tree does not inherit the main window's environment.
        // Keep its accent live without creating a second AppState or monitors.
        let root = AOMAccentRoot(appState: appState) { DetachedDiagnosticsView() }
        if let host = window.contentView as? NSHostingView<AOMAccentRoot<DetachedDiagnosticsView>> {
            host.rootView = root
        } else {
            window.contentView = NSHostingView(rootView: root)
            window.center()
        }
        AOMOverlayActivation.present(window)
    }

    func windowWillClose(_ notification: Notification) {
        // A reused, closed panel must not keep observing log and touch updates.
        window?.contentView = nil
    }
}

struct DetachedDiagnosticsView: View {
    @ObservedObject private var gestureLog = GestureLog.shared

    var body: some View {
        VStack(spacing: 0) {
            Button("Explain this shortcut…") { ShortcutExplanationView.show() }.padding(8)
            LogSidePanel(entries: gestureLog.entries)
                .frame(maxHeight: .infinity)

            Divider()

            VStack(spacing: AOMSpace.x1) {
                HStack {
                    Text("Live Touch Visualizer")
                        .aomText(AOMFont.callout.weight(.medium), AOMColor.textGuide)
                    Spacer()
                }
                .padding(.horizontal, AOMSpace.x2)
                .padding(.top, AOMSpace.x1)

                LiveTouchView()
                    .frame(maxWidth: .infinity)
                    .padding(.horizontal, AOMSpace.x2)
                    .padding(.bottom, AOMSpace.x2)
            }
            .frame(height: AOMFeatureSize.touchVisualizer)
            .background(AOMColor.surface)
        }
        .frame(minWidth: 280, minHeight: 400)
    }
}
