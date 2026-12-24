import AOMCore
import AppKit
import ApplicationServices
import SwiftUI

// 7.10: the menu bar guide — where an icon can be, the access hiding needs
// and how to reach the hidden icons. The user's report: "I don't even know
// how to operate it" — so the Menu Bar page opens this the first time.

struct MenuBarSetupGuide: View {
    let done: () -> Void
    @ObservedObject private var modules = AOMModuleSwitches.shared
    @State private var axTrusted = AXIsProcessTrusted()
    @State private var screenGranted = MenuBarItemImager.hasPermission
    @State private var dontShow = true
    private static let height: CGFloat = 620

    /// 7.65 (halving report §5 #9): one page of catalog rows instead of a
    /// three-page wizard — where an icon can be, the access it needs and how
    /// to reach the hidden ones, with the same rows Welcome and What's New use.
    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            ScrollView {
                VStack(alignment: .leading, spacing: AOMSpace.x4) {
                    VStack(alignment: .leading, spacing: AOMSpace.x1) {
                        Text("Menu Bar Setup")
                            .aomText(AOMFont.pageStatus, AOMColor.text)
                            .accessibilityAddTraits(.isHeader)
                        Text("Keep the icons you use in sight and tuck the rest away. Choose where new icons go and save layouts as presets.")
                            .aomText(AOMFont.body, AOMColor.textGuide)
                            .fixedSize(horizontal: false, vertical: true)
                    }
                    MenuBarSetupIllustration()
                    AOMCardGroup("Where an icon can be") {
                        ForEach(Array(Self.sections.enumerated()), id: \.offset) { index, item in
                            AOMCatalogCardRow(showsDivider: index > 0) {
                                AOMCatalogRow(item.section.title, symbol: item.section.symbol, detail: item.text)
                            }
                        }
                    }
                    AOMCardGroup("Access", footer: "Screen Recording is optional here: it draws each icon's real picture in Settings and the Bar; without it you see a symbol.") {
                        AOMPermissionRow(permission: .accessibility, status: axTrusted ? .granted : .denied) {
                            AOMMenuShelfController.shared.requestPermission()
                            return true
                        }
                        AOMPermissionRow(permission: .screenRecording, status: screenGranted ? .granted : .notDetermined,
                                         showsDivider: true) { CGRequestScreenCaptureAccess() }
                    }
                    AOMCardGroup("How to reach them") {
                        ForEach(Array(Self.steps.enumerated()), id: \.offset) { index, step in
                            AOMCatalogCardRow(showsDivider: index > 0) {
                                AOMCatalogRow(step.title, symbol: step.symbol, detail: step.detail)
                            }
                        }
                    }
                }
                .padding(AOMSpace.x6)
            }
            AOMDivider()
            HStack(spacing: AOMSpace.x2) {
                Toggle("Don't show this again", isOn: $dontShow).toggleStyle(.checkbox)
                Spacer()
                Button("Later") { finish(enable: false) }
                    .keyboardShortcut(.cancelAction)
                Button(modules.isOn(.menuBarHider) ? "Done" : "Start Hiding") { finish(enable: true) }
                    .keyboardShortcut(.defaultAction)
                    .aomPrimaryButton()
                    .disabled(!axTrusted && !PresetManager.isUIPreview)
                    .help(axTrusted ? "" : "Allow Accessibility above to start hiding")
            }
            .padding(.horizontal, AOMSpace.x5)
            .padding(.vertical, AOMSpace.x3)
        }
        .frame(width: AOMFeatureSize.welcomeWidth, height: Self.height)
        .background(AOMColor.canvas)
        .aomEvery(1) {
            axTrusted = AXIsProcessTrusted()
            screenGranted = MenuBarItemImager.hasPermission
        }
    }

    private static let sections: [(section: MenuBarSection, text: String)] = [
        (.shown, "Always in your menu bar."),
        (.hidden, "Tucked away until you click the hide arrow or empty menu bar space, or open the Bar."),
        (.alwaysHidden, "Out of sight until you ⌥-click the hide arrow or choose Show All.")
    ]

    /// With the time chosen in General (9.3.1): it said 15 seconds whatever was set.
    static func hidesAgain(after seconds: Double) -> String {
        seconds > 0 ? "Click again to hide them; they also hide by themselves after \(Int(seconds)) seconds." : "Click again to hide them."
    }

    private static var steps: [(symbol: String, title: String, detail: String)] { [
        ("cursorarrow.click", "Click the hide arrow", "Or empty space in the menu bar, to show the hidden icons. " + hidesAgain(after: MenuBarHider.rehideSeconds)),
        ("option", "⌥-click the hide arrow", "Shows the Always Hidden icons too."),
        ("cursorarrow.click.2", "Right-click the hide arrow", "Options: the Bar, hover, Search and Settings."),
        ("hand.draw", "Drag to arrange", "In Menu Bar › Layout, drag icons between Shown, Hidden and Always Hidden."),
        ("keyboard", "Use a key", "Menu Bar › Settings › Hotkeys lets you show icons, search them or open one directly.")
    ] }

    private func finish(enable: Bool) {
        if enable, !modules.isOn(.menuBarHider) { modules.set(.menuBarHider, on: true) }
        if dontShow { MenuBarPrefs.setupDone = true }
        if enable, axTrusted { MenuBarLayoutModel.shared.refresh() }
        done()
    }
}

/// A drawn menu bar: app menus, the hidden icons that slide out, the hide arrow, the
/// shown icons and the clock — the picture the How-to steps point at.
struct MenuBarSetupIllustration: View {
    @State private var expanded = false

    var body: some View {
        HStack(spacing: AOMSpace.x3) {
            Image(systemName: "apple.logo").font(AOMFont.callout)
            Text("AOM").font(AOMFont.callout.weight(.bold))
            Text("File  Edit  View").font(AOMFont.callout)
            Spacer(minLength: AOMSpace.x2)
            if expanded {
                HStack(spacing: AOMSpace.x2) {
                    ForEach(["shippingbox.fill", "drop.fill", "pills.fill"], id: \.self) { Image(systemName: $0) }
                }
                .font(AOMFont.callout)
                .padding(.horizontal, AOMSpace.x1 + AOMSpace.x0_5).padding(.vertical, AOMSpace.x0_5)
                .background(Color.white.opacity(0.18), in: RoundedRectangle(cornerRadius: AOMRadius.control, style: .continuous))
                .transition(.aomSlide(.trailing))
            }
            Image(systemName: expanded ? "chevron.right" : "chevron.left")
                .font(AOMFont.callout.weight(.bold))
                .padding(AOMSpace.x1)
                .background(Circle().fill(Color.white.opacity(0.25)))
            ForEach(["message.fill", "cloud.fill", "battery.75percent", "wifi"], id: \.self) { Image(systemName: $0).font(AOMFont.callout) }
            Text("Sun 9:41").font(AOMFont.callout)
        }
        .foregroundStyle(.white)
        .padding(.horizontal, AOMSpace.x3)
        .frame(height: AOMSpace.x8)
        .background(RoundedRectangle(cornerRadius: AOMRadius.control, style: .continuous)
            .fill(LinearGradient(colors: [Color(red: 0.16, green: 0.38, blue: 0.68), Color(red: 0.12, green: 0.30, blue: 0.56)],
                                 startPoint: .leading, endPoint: .trailing)))
        // 7.30: the demo loops, so Reduce Motion stops its movement.
        .animation(AOMMotion.systemReduceMotion ? nil : AOMMotion.panelCurve, value: expanded)
        // 7.30: the demo loops only without Reduce Motion (Primer: stop motion that runs on).
        .aomEvery(1.6, while: !AOMMotion.systemReduceMotion) { expanded.toggle() }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("A menu bar: clicking the hide arrow shows the hidden icons to its left")
    }
}
