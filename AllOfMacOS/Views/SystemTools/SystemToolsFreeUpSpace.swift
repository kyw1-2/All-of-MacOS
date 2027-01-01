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
                AOMTitleMark("externaldrive.badge.minus")
                VStack(alignment: .leading, spacing: AOMSpace.x0_5) {
                    Text("Free Up Space").font(AOMFont.pageStatus)
                    Text("Scans read only; what you check moves to the Trash.").font(AOMFont.callout)
                        .foregroundStyle(AOMColor.textGuide)
                }
                Spacer()
                // 8.11 (UX-12): while a checklist is open, Return does nothing.
                Button("Done") { dismiss() }
                    .keyboardShortcut(model.cleanupReview == nil ? .defaultAction : nil)
                    .aomPrimaryButton()
            }
            HStack(alignment: .top, spacing: AOMSpace.x3) {
                List(selection: Binding(get: { model.cleanupScan }, after: { model.selectCleanup($0 ?? model.cleanupScan) })) {
                    ForEach(SystemToolsModel.CleanupScan.allCases) { scan in
                        Label(scan.title, systemImage: scan.symbol).tag(scan)
                            .aomRowPlate(model.cleanupScan == scan)
                    }
                }
                .listStyle(.sidebar)
                .aomSoftSelection()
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
                            summaryTiles
                            Image(systemName: model.cleanupScan.symbol)
                                .aomText(AOMFont.pageDisplay.weight(.regular), AOMColor.textSecondary)
                            Text(model.cleanupScan.title).font(AOMFont.section)
                            Text(model.cleanupScan.help).font(AOMFont.callout)
                                .foregroundStyle(AOMColor.textGuide)
                                .multilineTextAlignment(.center)
                            // 9.3.1: under a running scan it asked for a folder and then did nothing.
                            let isScanning = model.running.contains(.freeUpSpace) && model.cleanupScan != .folderSizes
                            Button("Start Scan…") { model.startCleanup(model.cleanupScan) }
                                .disabled(isScanning)
                                .help(isScanning ? "A scan is running; this one can start when it is done" : "")
                            if model.running.contains(.freeUpSpace) {
                                ProgressView().controlSize(.small)
                            } else if let notice = model.cleanupNotice, notice.scan == model.cleanupScan {
                                // The result stays beside the action that made it:
                                // "No caches to clear" reads apart from what macOS kept private.
                                Label(notice.text, systemImage: notice.symbol)
                                    .aomText(AOMFont.callout, AOMColor.textGuide)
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
        // Closing the sheet stops a measurement or a search still running.
        .onDisappear {
            model.storageMap?.cancel()
            // 9.2: a finished map went on holding its tree with the sheet closed.
            model.storageMap = nil
            model.stopCleanup()
        }
    }
}

extension FreeUpSpaceSheet {
    /// 8.11 (spec UX-08, R-111): the scans run in this session as tiles —
    /// the kind, its total and count, what Don't Show Again hid — each with
    /// Review, which scans that kind again and opens its list. Nothing is
    /// deleted from here; Caches still go to the Trash only after review.
    @ViewBuilder var summaryTiles: some View {
        let scans = SystemToolsModel.CleanupScan.allCases.filter { model.cleanupSummaries[$0] != nil }
        if !scans.isEmpty {
            VStack(alignment: .leading, spacing: AOMSpace.x2) {
                Text("Found in This Session").font(AOMFont.callout.weight(.semibold))
                    .accessibilityAddTraits(.isHeader)
                LazyVGrid(columns: [GridItem(.adaptive(minimum: 150), spacing: AOMSpace.x2)], spacing: AOMSpace.x2) {
                    ForEach(scans) { scan in
                        if let summary = model.cleanupSummaries[scan] { tile(scan, summary) }
                    }
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(.bottom, AOMSpace.x2)
        }
    }

    private func tile(_ scan: SystemToolsModel.CleanupScan, _ summary: SystemToolsModel.CleanupSummary) -> some View {
        VStack(alignment: .leading, spacing: AOMSpace.x1) {
            Label(scan.title, systemImage: scan.symbol)
                .font(AOMFont.callout.weight(.semibold))
                .lineLimit(1)
            Text(summary.text)
                .aomText(AOMFont.callout.monospacedDigit(), summary.count > 0 ? AOMColor.text : AOMColor.textGuide)
                .lineLimit(1)
            if summary.hidden > 0 {
                Text("\(summary.hidden) hidden")
                    .aomText(AOMFont.caption, AOMColor.textGuide)
            }
            Button("Review") {
                model.selectCleanup(scan)
                model.startCleanup(scan)
            }
            .controlSize(.small)
            .disabled(model.running.contains(.freeUpSpace) || scan == .trash)
            .help(scan == .trash ? "Empty the Trash from its own scan" : "Scan \(scan.title) again and review what it finds")
        }
        .padding(AOMSpace.x3)
        .frame(maxWidth: .infinity, alignment: .leading)
        .aomObjectCard()
        .accessibilityElement(children: .contain)
        .accessibilityLabel("\(scan.title), \(summary.text)")
    }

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
            .fixedSize()
            .help("Items you chose not to see again in any scan")
        }
    }
}

/// The startup disk's detail: capacity, what takes the space, and the way
/// into Free Up Space and System Settings › Storage.
struct StartupDiskSheet: View {
    @ObservedObject var model: SystemToolsModel
    /// Its own (survey 13-5): as an observed object a new, never started one
    /// replaced it each time the page redrew, and the sheet stayed at "Reading".
    @ObservedObject private var monitor = SystemStatusMonitor.shared
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        VStack(alignment: .leading, spacing: AOMSpace.sectionGap) {
            HStack(spacing: AOMSpace.x3) {
                AOMTitleMark("internaldrive")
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
                    Button("Free Up Space…") {
                        dismiss()
                        model.cleanupScan = .folderSizes
                        model.showFreeUpSpace = true
                    }
                }
            }
            DiskHealthCard()
        }
        .padding(AOMSpace.x4)
        .frame(width: 460)
        .background(AOMColor.canvas)
        .onAppear { monitor.follow("Free Up Space", true, metrics: .disk) }
        .onDisappear { monitor.follow("Free Up Space", false) }
        .onExitCommand { dismiss() }
    }
}
