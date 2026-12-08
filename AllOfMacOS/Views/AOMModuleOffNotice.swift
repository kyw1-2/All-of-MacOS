import SwiftUI

/// 7.40.2: a page whose module is off in Settings › Modules says so where
/// its state is, with the way back. Files and Folder Rules said "… is on"
/// from their own settings while the module switch had stopped them, and
/// Show Drop Shelf did nothing.
struct AOMModuleOffNotice: View {
    let module: AOMModuleSwitch
    @ObservedObject private var switches = AOMModuleSwitches.shared

    init(_ module: AOMModuleSwitch) { self.module = module }

    var body: some View {
        if !switches.isOn(module) {
            AOMNotice(.info, "Turned Off in Settings › Modules",
                      detail: "\(module.title) isn't running, so nothing on this page takes effect until it is turned on.") {
                Button("Turn On") { _ = switches.set(module, on: true) }
                    .aomPrimaryButton()
                    .help("Turns \(module.title) on in Settings › Modules")
            }
        }
    }
}
