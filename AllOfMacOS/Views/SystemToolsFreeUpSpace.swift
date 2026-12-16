import SwiftUI

/// Storage's one sheet: a sidebar of the scans (Folder Sizes, Large Files, Old
/// Downloads, Duplicates, Removed Apps, Xcode Junk, Caches, Trash) and the chosen scan's
/// preview, so nothing leaves the sheet to run a scan.
struct FreeUpSpaceSheet: View {
    @ObservedObject var model: SystemToolsModel
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        VStack(alignment: .leading, spacing: AOMSpace.x3) {
            HStack(spacing: AOMSpace.x3) {
                AOMModuleBadge(symbol: "externaldrive.badge.minus", size: AOMIcon.headerBadge)
                VStack(alignment: .leading, spacing: AOMSpace.x0_5) {
                    Text("Free Up Space").font(AOMFont.pageStatus)
                    Text("Scans read only; what you check moves to the Trash.").font(AOMFont.callout)
                        .foregroundStyle(AOMColor.textSecondary)
                }
                Spacer()
                Button("Done") { dismiss() }.keyboardShortcut(.defaultAction).aomPrimaryButton()
            }
            HStack(alignment: .top, spacing: AOMSpace.x3) {
                List(selection: Binding(get: { model.cleanupScan }, set: { model.selectCleanup($0 ?? model.cleanupScan) })) {
                    ForEach(SystemToolsModel.CleanupScan.allCases) { scan in
                        Label(scan.title, systemImage: scan.symbol).tag(scan)
                    }
                }
                .listStyle(.sidebar)
                .frame(width: 170)
                Group {
                    if let map = model.storageMap, model.cleanupScan == .folderSizes {
                        StorageMapView(model: map, onClose: { map.cancel(); model.storageMap = nil })
                    } else if let review = model.cleanupReview {
                        CleanupReviewContent(review: review,
                                             onTrash: { model.trashSelected($0) },
                                             onCancel: { model.cleanupReview = nil },
                                             onIgnore: { model.ignoreCleanupItem($0) })
                    } else {
                        VStack(spacing: AOMSpace.x3) {
                            Image(systemName: model.cleanupScan.symbol)
                                .aomText(AOMFont.pageDisplay.weight(.light), AOMColor.textSecondary)
                            Text(model.cleanupScan.title).font(AOMFont.section)
                            Text(model.cleanupScan.help).font(AOMFont.callout)
                                .foregroundStyle(AOMColor.textSecondary)
                                .multilineTextAlignment(.center)
                            Button("Start Scan…") { model.startCleanup(model.cleanupScan) }
                            if model.running.contains(.freeUpSpace) {
                                ProgressView().controlSize(.small)
                            } else if let notice = model.cleanupNotice, notice.scan == model.cleanupScan {
                                // The result stays beside the action that made it:
                                // "No caches to clear" reads apart from what macOS kept private.
                                Label(notice.text, systemImage: notice.symbol)
                                    .aomText(AOMFont.callout, AOMColor.textSecondary)
                                    .multilineTextAlignment(.center)
                            }
                            hiddenItemsMenu
                                .padding(.top, AOMSpace.x2)
                        }
                        .frame(maxWidth: .infinity, maxHeight: .infinity)
                    }
                }
                .frame(maxWidth: .infinity, maxHeight: .infinity)
            }
        }
        .padding(AOMSpace.x4)
        .frame(width: model.storageMap == nil ? 780 : 1000, height: model.storageMap == nil ? 560 : 660)
        .background(AOMColor.canvas)
        .aomToast(model.toasts)
        .onExitCommand { dismiss() }
        // Closing the sheet stops a measurement still running.
        .onDisappear { model.storageMap?.cancel() }
    }
}

extension FreeUpSpaceSheet {
    /// 8.8 (R-110): the rows hidden with Don't Show Again, each with Show Again.
    @ViewBuilder var hiddenItemsMenu: some View {
        let paths = model.cleanupIgnored.paths
        if !paths.isEmpty {
            Menu {
                ForEach(paths.reversed(), id: \.self) { path in
                    Button("Show \(URL(fileURLWithPath: path).lastPathComponent) Again") { model.showCleanupItemAgain(path) }
                        .help(path)
                }
                Divider()
                Button("Show All Again") { model.showAllCleanupItemsAgain() }
            } label: {
                Label("\(paths.count) Hidden Item\(paths.count == 1 ? "" : "s")", systemImage: "eye.slash")
            }
            .menuStyle(.borderlessButton)
            .fixedSize()
            .help("Items you chose not to see again in any scan")
        }
    }
}

/// The startup disk's detail: capacity, what takes the space, and the way
/// into Free Up Space and System Settings › Storage.
struct StartupDiskSheet: View {
    @ObservedObject var model: SystemToolsModel
    @ObservedObject private var monitor = SystemStatusMonitor()
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        VStack(alignment: .leading, spacing: AOMSpace.sectionGap) {
            HStack(spacing: AOMSpace.x3) {
                AOMModuleBadge(symbol: "internaldrive", size: AOMIcon.headerBadge)
                Text("Startup Disk").font(AOMFont.pageStatus)
                Spacer()
                Button("Done") { dismiss() }.keyboardShortcut(.defaultAction).aomPrimaryButton()
            }
            AOMSection {
                if let disk = monitor.disk {
                    AOMSettingRow("Free", detail: "of \(SystemStatus.size(disk.total))", showsDivider: false) {
                        Text(SystemStatus.size(disk.available)).font(AOMFont.body.monospacedDigit())
                    }
                } else {
                    AOMSettingRow("Reading the disk…", showsDivider: false) { EmptyView() }
                }
                AOMSettingRow("Free Up Space", detail: "Find large files, duplicates, caches and Trash") {
                    Button("Open…") {
                        dismiss()
                        model.cleanupScan = .folderSizes
                        model.showFreeUpSpace = true
                    }
                }
            }
        }
        .padding(AOMSpace.x4)
        .frame(width: 460)
        .background(AOMColor.canvas)
        .onAppear { monitor.start() }
        .onDisappear { monitor.stop() }
        .onExitCommand { dismiss() }
    }
}
