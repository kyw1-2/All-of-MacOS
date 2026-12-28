import AOMCore
import AppKit
import SwiftUI

extension QuickCommandPalette {
    // MARK: Homebrew

    func toolItems(_ tool: LauncherTool) -> [PaletteItem] {
        switch tool {
        case .brew(let tab, _): return brewItems(tab)
        case .files:
            // 7.12 (Codex 30-app #1): the conditions can be saved by name.
            let rows = data.files.map { fileRow($0, group: nil) }
            guard case .done = data.fileStatus, let save = saveSearchRow() else { return rows }
            return rows + [save]
        case .pasteStack: return pasteStackItems()
        case .rulePreview: return ruleListItems()
        case .vpn: return vpnItems()
        case .network: return networkItems()
        }
    }

    func cycleBrewTab(from tab: HomebrewModel.Tab, backwards: Bool) {
        let tabs = HomebrewModel.Tab.allCases
        let index = tabs.firstIndex(of: tab) ?? 0
        cycleTo(tabs[(index + (backwards ? tabs.count - 1 : 1)) % tabs.count])
    }

    static func brewPage(_ package: Homebrew.Package) -> URL? {
        URL(string: "https://formulae.brew.sh/\(package.kind == .cask ? "cask" : "formula")/\(package.name)")
    }

    func packageActions(_ package: Homebrew.Package, homepage: String? = nil) -> [PaletteAction] {
        var actions: [PaletteAction] = []
        if let homepage, let url = URL(string: homepage) {
            actions.append(PaletteAction(title: "Open Homepage", symbol: "safari") { NSWorkspace.shared.open(url) })
        }
        if let page = Self.brewPage(package) {
            actions.append(PaletteAction(title: "Open on formulae.brew.sh", symbol: "mug") { NSWorkspace.shared.open(page) })
        }
        actions.append(PaletteAction(title: "Copy Name", symbol: "doc.on.doc", effect: .stay) {
            copyToClipboard(package.name, announce: package.name); screens.show("Copied \(package.name)")
        })
        let install = "brew install \(package.kind == .cask ? "--cask " : "")\(package.name)"
        actions.append(PaletteAction(title: "Copy Install Command", symbol: "terminal", effect: .stay) {
            copyToClipboard(install, announce: install); screens.show("Copied \(install)")
        })
        return actions
    }

    func brewItems(_ tab: HomebrewModel.Tab) -> [PaletteItem] {
        guard brew.brew != nil else {
            return [screenRow("brew.missing", "Install Homebrew…", "Opens brew.sh · AOM looks in /opt/homebrew and /usr/local",
                              icon: "mug", group: nil,
                              primary: PaletteAction(title: "Open brew.sh") { if let url = URL(string: "https://brew.sh") { NSWorkspace.shared.open(url) } })]
        }
        var items: [PaletteItem] = []
        if let job = brew.job {
            items.append(screenRow("brew.cancel", "Cancel \(job.command.title)", brew.log.lines.last?.text ?? "brew is running…",
                                   icon: "stop.circle", group: "Running",
                                   primary: PaletteAction(title: "Cancel", effect: .stay, isDestructive: true) { brew.cancel() }))
        }
        switch tab {
        case .outdated:
            if let outdated = brew.outdated {
                let upgradable = outdated.filter { !$0.pinned }
                let group = outdated.isEmpty ? "Everything is up to date" : "Updates · \(outdated.count)"
                if upgradable.count > 1 {
                    items.append(screenRow("brew.upgradeAll", "Upgrade All (\(upgradable.count))",
                                           upgradable.prefix(4).map(\.name).joined(separator: ", ") + (upgradable.count > 4 ? " …" : ""),
                                           icon: "arrow.up.circle.fill", group: group,
                                           primary: PaletteAction(title: "Upgrade All…", effect: .stay) { brew.requestUpgradeAll() }))
                }
                for package in outdated {
                    let primary = package.pinned
                        ? PaletteAction(title: "Pinned", effect: .stay) { screens.show("\(package.name) is pinned — brew unpin \(package.name) to upgrade it") }
                        : PaletteAction(title: "Upgrade", symbol: "arrow.up.circle", effect: .stay) {
                            brew.upgrade(package); screens.show("Upgrading \(package.name)…")
                        }
                    var row = screenRow("brew.outdated.\(package.id)", package.name, package.change,
                                        icon: package.kind == .cask ? "macwindow" : "shippingbox", group: group,
                                        primary: primary, secondaries: packageActions(package.package),
                                        accessory: package.pinned ? "Pinned" : package.kind.title)
                    row.sendText = package.name
                    items.append(row)
                }
            }
        case .installed:
            if let installed = brew.installed {
                let outdatedByID = Dictionary((brew.outdated ?? []).map { ($0.id, $0) }, uniquingKeysWith: { first, _ in first })
                for package in installed {
                    var secondaries: [PaletteAction] = []
                    if let update = outdatedByID[package.id], !update.pinned {
                        secondaries.append(PaletteAction(title: "Upgrade to \(update.currentVersion)", symbol: "arrow.up.circle", effect: .stay) {
                            brew.upgrade(update); screens.show("Upgrading \(package.name)…")
                        })
                    }
                    secondaries += packageActions(package.package, homepage: package.homepage)
                    secondaries.append(PaletteAction(title: "Uninstall…", symbol: "trash", effect: .stay, isDestructive: true) {
                        brew.uninstall(package.package)
                    })
                    let group = package.kind == .cask ? "Casks" : (package.onRequest ? "Formulae" : "Dependencies")
                    var row = screenRow("brew.installed.\(package.id)", package.name,
                                        [package.version, package.summary].filter { !$0.isEmpty }.aomMetaLine(),
                                        icon: package.kind == .cask ? "macwindow" : "shippingbox", group: group,
                                        primary: PaletteAction(title: "Copy Name", symbol: "doc.on.doc", effect: .stay) {
                                            copyToClipboard(package.name, announce: package.name); screens.show("Copied \(package.name)")
                                        },
                                        secondaries: secondaries,
                                        accessory: package.pinned ? "Pinned" : package.outdated ? "Update" : nil)
                    row.keywords = package.summary
                    row.sendText = package.name
                    items.append(row)
                }
                let order = ["Running", "Formulae", "Casks", "Dependencies"]
                items = items.enumerated().sorted {
                    ((order.firstIndex(of: $0.element.group ?? "") ?? 9), $0.offset) < ((order.firstIndex(of: $1.element.group ?? "") ?? 9), $1.offset)
                }.map(\.element)
            }
        case .services:
            for service in brew.services ?? [] {
                let running = service.status.isRunning
                var row = screenRow("brew.service.\(service.name)", service.name,
                                    [service.status.title, service.user.map { "as \($0)" }].compactMap { $0 }.aomMetaLine(),
                                    icon: running ? "play.circle.fill" : "pause.circle", group: "Services",
                                    primary: PaletteAction(title: running ? "Stop" : "Start", symbol: running ? "stop.circle" : "play.circle",
                                                           effect: .stay) {
                                        brew.service(running ? .stop : .start, service)
                                        screens.show("\(running ? "Stopping" : "Starting") \(service.name)…")
                                    },
                                    secondaries: [PaletteAction(title: "Restart", symbol: "arrow.clockwise", effect: .stay) {
                                        brew.service(.restart, service); screens.show("Restarting \(service.name)…")
                                    }],
                                    accessory: service.status.title)
                row.sendText = service.name
                items.append(row)
            }
        case .search:
            let term = LauncherTool.packageQuery(trimmed)
            if let found = brew.searchResults, brew.searchText == term, !term.isEmpty {
                for package in found {
                    let installed = brew.isInstalled(package)
                    let primary = installed
                        ? PaletteAction(title: "Uninstall…", symbol: "trash", effect: .stay, isDestructive: true) { brew.uninstall(package) }
                        : PaletteAction(title: "Install…", symbol: "arrow.down.circle", effect: .stay) { brew.install(package) }
                    var row = screenRow("brew.search.\(package.id)", package.name, package.kind == .cask ? "App (cask)" : "Formula",
                                        icon: package.kind == .cask ? "macwindow" : "shippingbox", group: "Results · \(found.count)",
                                        primary: primary, secondaries: packageActions(package),
                                        accessory: installed ? "Installed" : nil)
                    row.sendText = package.name
                    items.append(row)
                }
            }
        }
        items += brewMoreRows(tab)
        return items
    }

    private func brewMoreRows(_ tab: HomebrewModel.Tab) -> [PaletteItem] {
        var rows: [PaletteItem] = []
        for other in HomebrewModel.Tab.allCases where other != tab {
            let tool = LauncherTool.brew(other, "")
            rows.append(screenRow("brew.go.\(other.rawValue)", tool.title, "⇥ switches lists", icon: tool.symbol, group: "Homebrew",
                                  primary: PaletteAction(title: "Show", effect: .stay) { cycleTo(other) }))
        }
        rows.append(screenRow("brew.update", "Update Homebrew", "brew update, then check for updates", icon: "arrow.triangle.2.circlepath",
                              group: "Homebrew", primary: PaletteAction(title: "Update", effect: .stay) { brew.update() }))
        rows.append(screenRow("brew.cleanup", "Clean Up…", "Shows how much brew cleanup frees, then asks", icon: "trash",
                              group: "Homebrew", primary: PaletteAction(title: "Clean Up…", effect: .stay) { brew.cleanUp() }))
        rows.append(screenRow("brew.doctor", "Run brew doctor", "Checks the installation for problems", icon: "stethoscope",
                              group: "Homebrew", primary: PaletteAction(title: "Run", effect: .stay) { brew.doctor() }))
        return rows
    }

    private func cycleTo(_ tab: HomebrewModel.Tab) {
        replaceScreen(with: .tool(.brew(tab, "")))
    }

    func brewHeader(_ tab: HomebrewModel.Tab) -> RouteHeader? {
        let tint = Color(red: 0.85, green: 0.6, blue: 0.2)
        guard brew.brew != nil else {
            return RouteHeader(symbol: "mug", tint: tint, title: "Homebrew Isn't Installed",
                               detail: "AOM looks for brew at /opt/homebrew/bin/brew and /usr/local/bin/brew.")
        }
        if let job = brew.job {
            return RouteHeader(symbol: "mug.fill", tint: tint, title: "\(job.command.title)…",
                               detail: brew.log.lines.last?.text ?? "brew is running. Cancel stops it.", busy: true)
        }
        switch tab {
        case .outdated where brew.outdated == nil:
            return RouteHeader(symbol: "mug", tint: tint, title: "Checking for Updates…", detail: "brew outdated, without updating Homebrew first.", busy: true)
        case .installed where brew.installed == nil:
            return RouteHeader(symbol: "mug", tint: tint, title: "Reading Installed Packages…", detail: "brew info --installed", busy: true)
        case .services where brew.services == nil:
            return RouteHeader(symbol: "mug", tint: tint, title: "Reading Services…", detail: "brew services list", busy: true)
        case .services where brew.services?.isEmpty == true:
            return RouteHeader(symbol: "mug", tint: tint, title: "No Homebrew Services", detail: "Formulae that run in the background (databases, servers) are listed here.")
        case .search where trimmed.isEmpty:
            return RouteHeader(symbol: "magnifyingglass", tint: tint, title: "Search Homebrew",
                               detail: "Type a formula or app name; results come from brew search, formulae and casks.")
        // 9.3.1: one brew can't search for (Korean letters, for one) is never
        // looked for, and nothing said so.
        case .search where !Homebrew.isValidSearchText(LauncherTool.packageQuery(trimmed)):
            return RouteHeader(symbol: "magnifyingglass", tint: tint, title: "Can't Search for “\(trimmed)”",
                               detail: "Homebrew's names have the letters A to Z, digits and - . _ @ + only.")
        case .search where brew.searchResults?.isEmpty == true && brew.searchText == LauncherTool.packageQuery(trimmed):
            return RouteHeader(symbol: "magnifyingglass", tint: tint, title: "Nothing Called “\(trimmed)”",
                               detail: "brew search found no formula or cask with that name.")
        case .search where brew.failedSearch != nil && brew.failedSearch == LauncherTool.packageQuery(trimmed):
            return RouteHeader(symbol: "exclamationmark.triangle", tint: AOMColor.warning, title: "Couldn't Search",
                               detail: brew.log.lines.last?.text ?? "brew search failed. Type the name again to try once more.")
        case .search where brew.searchText == LauncherTool.packageQuery(trimmed) && brew.searchResults == nil && Homebrew.isValidSearchText(brew.searchText):
            return RouteHeader(symbol: "magnifyingglass", tint: tint, title: "Searching…", detail: "brew search \(brew.searchText)", busy: true)
        default:
            return nil
        }
    }

    // MARK: Network, VPN

    func networkItems() -> [PaletteItem] {
        guard let net = data.network else { return [] }
        var items: [PaletteItem] = []
        func value(_ id: String, _ title: String, _ subtitle: String, _ icon: String, group: String, copy: String?, waits: Bool = false) {
            var row = screenRow(id, title, subtitle, icon: icon, group: group,
                                primary: PaletteAction(title: waits ? "Waiting" : "Copy", symbol: "doc.on.doc", effect: .stay) {
                                    if let copy { copyToClipboard(copy, announce: copy); screens.show("Copied \(copy)") }
                                }, dimmed: copy == nil)
            row.sendText = copy
            items.append(row)
        }
        value("network.local", net.local ?? "No IPv4 address", "Local address\(net.interface.map { " · \($0)" } ?? "")", "laptopcomputer",
              group: "This Mac", copy: net.local)
        value("network.public", net.publicIP ?? (net.checkingPublic ? "Checking…" : net.publicError ?? "Not checked"),
              "Public address · api64.ipify.org", "globe", group: "This Mac", copy: net.publicIP, waits: net.checkingPublic)
        for (index, line) in net.wifi.enumerated() {
            value("network.wifi.\(index)", line, "Wi-Fi", "wifi", group: "Wi-Fi", copy: line)
        }
        for server in net.dns {
            value("network.dns.\(server)", server, "DNS server", "server.rack", group: "DNS servers", copy: server)
        }
        if net.dns.count > 1 {
            value("network.dns.all", "Copy All DNS Servers", net.dns.joined(separator: ", "), "doc.on.doc", group: "DNS servers",
                  copy: net.dns.joined(separator: "\n"))
        }
        items.append(screenRow("network.refresh", "Refresh", "Read the addresses again", icon: "arrow.clockwise", group: "More",
                               primary: PaletteAction(title: "Refresh", effect: .stay) { data.loadNetwork() }))
        items.append(screenRow("network.settings", "Network Settings…", "System Settings › Network", icon: "gearshape", group: "More",
                               primary: PaletteAction(title: "Open") {
                                   if let url = URL(string: "x-apple.systempreferences:com.apple.Network-Settings.extension") { NSWorkspace.shared.open(url) }
                               }))
        return items
    }

    func vpnItems() -> [PaletteItem] {
        var items: [PaletteItem] = []
        for service in vpn.services {
            let busy = vpn.busy.contains(service.id)
            let up = service.state.isUp
            items.append(screenRow("vpn.\(service.id)", service.name, "\(service.kindTitle) · \(busy ? "Working…" : service.state.title)",
                                   icon: up ? "lock.shield.fill" : "lock.shield", group: "VPN",
                                   primary: PaletteAction(title: busy ? "Waiting" : up ? "Disconnect" : "Connect", symbol: up ? "xmark.shield" : "checkmark.shield",
                                                          effect: .stay) { vpn.toggle(service) },
                                   accessory: up ? "Connected" : nil, dimmed: busy || !service.enabled))
        }
        if vpn.hasTailscale {
            let status = vpn.tailscale
            let running = status?.backend == .running, busy = vpn.busy.contains("tailscale")
            let detail = [status?.backend.title, status?.ipv4, status?.exitNode.map { "exit node \($0)" }]
                .compactMap { $0 }.aomMetaLine()
            var row = screenRow("vpn.tailscale", "Tailscale", detail.isEmpty ? (vpn.tailscaleMessage ?? "Reading…") : detail,
                                icon: running ? "network.badge.shield.half.filled" : "network", group: "Tailscale",
                                primary: PaletteAction(title: busy ? "Waiting" : running ? "Disconnect" : "Connect", effect: .stay) { vpn.setTailscale(up: !running) },
                                secondaries: [PaletteAction(title: "Open Tailscale", symbol: "arrow.up.forward.app") { vpn.openTailscaleApp() }],
                                accessory: running ? "Connected" : nil, dimmed: busy)
            row.sendText = status?.ipv4
            items.append(row)
        }
        items.append(screenRow("vpn.settings", "VPN Settings…", "System Settings › VPN", icon: "gearshape", group: "More",
                               primary: PaletteAction(title: "Open") { vpn.openVPNSettings() }))
        if vpn.openVPNURL != nil {
            items.append(screenRow("vpn.openvpn", "OpenVPN Connect", "Its profiles stay in its own app", icon: "arrow.up.forward.app",
                                   group: "More", primary: PaletteAction(title: "Open") { vpn.openOpenVPN() }))
        }
        return items
    }

    // MARK: Files and folders (report 05 §3-I)

    func fileRow(_ hit: PaletteFileHit, group: String?) -> PaletteItem {
        let parent = hit.url.deletingLastPathComponent()
        let folder = (parent.path as NSString).abbreviatingWithTildeInPath
        let primary = hit.isFolder
            ? PaletteAction(title: "Browse Folder", symbol: "folder", effect: .push(.folder(hit.url))) {}
            : PaletteAction(title: "Open", symbol: "arrow.up.forward.app") { NSWorkspace.shared.open(hit.url) }
        var secondaries = [PaletteAction(title: hit.isFolder ? "Open in Finder" : "Show in Finder", symbol: "folder") {
            if hit.isFolder { NSWorkspace.shared.open(hit.url) } else { NSWorkspace.shared.activateFileViewerSelecting([hit.url]) }
        }]
        secondaries.append(PaletteAction(title: "Copy Path", symbol: "doc.on.doc", effect: .stay) {
            copyToClipboard(hit.url.path, announce: hit.url.path); screens.show("Copied the path")
        })
        if !hit.isFolder {
            secondaries.append(PaletteAction(title: "Browse Enclosing Folder", symbol: "folder.badge.questionmark", effect: .push(.folder(parent))) {})
        }
        // 7.5 (Codex F03, F07, F08): the same windows as the Files page's Tools menu.
        if AOMModuleSwitches.shared.isOn(.files) {
            switch (hit.isFolder, hit.url.pathExtension.lowercased()) {
            case (false, "zip"):
                secondaries.insert(PaletteAction(title: "Extract Files…", symbol: "doc.zipper") { AOMFileToolsLauncher.openZip(hit.url) }, at: 0)
            case (false, "pdf"):
                secondaries.insert(PaletteAction(title: "Compare With Another PDF…", symbol: "rectangle.split.2x1") {
                    AOMFileToolsLauncher.comparePDFs([hit.url])
                }, at: 0)
                secondaries.insert(PaletteAction(title: "Make Searchable", symbol: "text.magnifyingglass") { SearchablePDF.make([hit.url]) }, at: 0)
            case (false, "csv"), (false, "tsv"):
                secondaries.insert(PaletteAction(title: "Make a Copy for Excel", symbol: "tablecells") { ExcelCSV.make([hit.url]) }, at: 0)
            case (false, "hwp"), (false, "hwpx"):
                secondaries.insert(PaletteAction(title: "Copy as Markdown", symbol: "doc.richtext") { HangulText.copy([hit.url]) }, at: 0)
            case (true, _):
                secondaries.append(PaletteAction(title: "Compare With Another Folder…", symbol: "folder.badge.questionmark") {
                    AOMFileToolsLauncher.compareFolders([hit.url])
                })
            default:
                if !hit.isFolder, PhotoLocation.isOne(hit.url) {
                    secondaries.insert(PaletteAction(title: "Copy Without Location", symbol: "location.slash") { PhotoLocation.copy([hit.url]) }, at: 0)
                }
            }
        }
        var row = screenRow("file.\(hit.url.path)", hit.name, folder, icon: hit.isFolder ? "folder" : "doc", group: group,
                            section: .files, primary: primary, secondaries: secondaries,
                            accessory: hit.date.map { AOMRelativeTime.string($0) }, iconPath: hit.url.path)
        row.sendText = hit.url.path
        row.previewURL = hit.url
        return row
    }

    func folderItems(_ url: URL) -> [PaletteItem] {
        var items: [PaletteItem] = []
        let parent = url.deletingLastPathComponent()
        if url.path != "/" {
            items.append(screenRow("folder.up", "Enclosing Folder", (parent.path as NSString).abbreviatingWithTildeInPath,
                                   icon: "arrow.turn.left.up", group: nil,
                                   primary: PaletteAction(title: "Go Up", effect: .stay) { replaceScreen(with: .folder(parent)) }))
        }
        guard let folder = data.folder, folder.url == url else { return items }
        if folder.loading {
            items.append(screenRow("folder.loading", "Reading \(url.lastPathComponent)…", "Large and network folders take a moment",
                                   icon: "hourglass", group: nil, primary: PaletteAction(title: "Wait", effect: .stay) {}))
            return items
        }
        if let error = folder.error {
            items.append(screenRow("folder.error", "Couldn't Read This Folder", error, icon: "exclamationmark.triangle", group: nil,
                                   primary: PaletteAction(title: "Try Again", effect: .stay) { data.browse(url) }))
            return items
        }
        let search = query.trimmingCharacters(in: .whitespacesAndNewlines)
        // 7.3: typing searches every item; the list without a search draws a page at a time.
        let found = search.isEmpty ? (hits: Array(folder.items.prefix(folder.shown)), total: folder.shown)
            : PaletteLauncherData.folderMatches(folder.items, query: search, limit: folder.matches)
        for hit in found.hits { items.append(fileRow(hit, group: hit.isFolder ? "Folders" : "Files")) }
        // 7.3: this folder (and the filter typed) as a launcher favorite.
        var favorite = screenRow("folder.favorite", search.isEmpty ? "Save Folder as Favorite" : "Save Folder and “\(search)” as Favorite",
                                 "Opens again from the launcher's search", icon: "star", group: "Folder",
                                 primary: PaletteAction(title: "Save Favorite", symbol: "star", effect: .stay) {
                                     if let dropped = PaletteFolderFavorites.shared.add(url, query: search) {
                                         screens.show("Saved — the oldest favorite, “\(dropped.name)”, made room (30 at most)")
                                     } else {
                                         screens.show("Saved — search for “\(url.lastPathComponent)” to open it")
                                     }
                                 })
        favorite.placement = .fallback
        items.append(favorite)
        if search.isEmpty, folder.items.count > folder.shown {
            var more = screenRow("folder.more", "Show \(min(PaletteLauncherData.folderPage, folder.items.count - folder.shown)) More",
                                 "\(folder.items.count - folder.shown) of \(folder.items.count) not shown yet — typing searches all of them",
                                 icon: "ellipsis.circle", group: "\(folder.items.count) items",
                                 primary: PaletteAction(title: "Show More", effect: .stay) { data.showMoreOfFolder() })
            more.placement = .fallback
            items.append(more)
        } else if !search.isEmpty, found.total > found.hits.count {
            var rest = screenRow("folder.rest", "Show \(min(PaletteLauncherData.folderMatchLimit, found.total - found.hits.count)) More", "\(found.total - found.hits.count) of \(found.total) not shown yet",
                                 icon: "ellipsis.circle", group: "\(found.total) found",
                                 primary: PaletteAction(title: "Show More", effect: .stay) { data.showMoreMatches() })
            rest.placement = .fallback
            items.append(rest)
        }
        return items
    }

    // MARK: Paste Stack, folder rules

    func pasteStackItems() -> [PaletteItem] {
        let state = ClipboardPanelController.shared.state
        let order = state.stackOrder
        let queue = order.rows(in: clipboardStore.entries)
        var items = queue.enumerated().map { index, current -> PaletteItem in
            let entry = current.entry
            let position = current.position
            let primary: PaletteAction
            if index == 0 {
                primary = PaletteAction(title: clipboardStore.settings.pasteDirectly ? "Paste Next" : "Copy Next",
                                        symbol: "doc.on.clipboard") {
                    ClipboardPanelController.shared.pasteNext(expected: order, displayed: entry)
                }
            } else {
                // Return on a later row used to paste the unrelated head.
                // Promote just this occurrence; pasting is a separate action.
                primary = PaletteAction(title: "Make Next", symbol: "arrow.up.to.line", effect: .stay) {
                    moveStackRow(.first, position: position, order: order)
                }
            }
            var actions: [PaletteAction] = []
            if index + 1 < queue.count {
                actions.append(PaletteAction(title: "Skip to End", symbol: "arrow.down.to.line", effect: .stay) {
                    moveStackRow(.last, position: position, order: order)
                })
            }
            if index > 0 {
                actions.append(PaletteAction(title: "Move Up", symbol: "arrow.up", effect: .stay) {
                    moveStackRow(.up, position: position, order: order)
                })
            }
            if index + 1 < queue.count {
                actions.append(PaletteAction(title: "Move Down", symbol: "arrow.down", effect: .stay) {
                    moveStackRow(.down, position: position, order: order)
                })
            }
            actions.append(PaletteAction(title: "Remove from Stack", symbol: "minus.circle", effect: .stay) {
                state.editStack(.remove, at: position, expected: order)
            })
            var row = screenRow(current.paletteID, entry.title,
                                index == 0 ? "Next in queue" : "Make next without pasting",
                                icon: entry.kind.symbol, group: "Queued · \(queue.count)", section: .clipboard,
                                primary: primary, secondaries: actions, accessory: "\(index + 1)")
            row.sourceIntent = .clipboard(ClipboardLibraryIntent(entry), shareable: clipText(entry)?.isEmpty == false)
            return row
        }
        if let receipt = state.stackReceipt, receipt.available(in: clipboardStore.entries) {
            items.append(screenRow("stack.restore", "Put Back Last Item", "Return it to the queue without changing the destination",
                                   icon: "arrow.uturn.backward", group: "Stack",
                                   primary: PaletteAction(title: "Put Back", effect: .stay) {
                                       state.putBack(receipt, in: clipboardStore.entries)
                                   }))
        }
        if !queue.isEmpty {
            items.append(screenRow("stack.reverse", state.stackReversed ? "Paste Oldest First" : "Paste Newest First",
                                   "Reverse the queue", icon: "arrow.up.arrow.down", group: "Stack",
                                   primary: PaletteAction(title: "Change", effect: .stay) {
                                       if state.stackOrder == order { state.stackReversed.toggle() }
                                   }))
            items.append(screenRow("stack.clear", "Clear Stack", "Remove every queued item (the history keeps them)",
                                   icon: "trash", group: "Stack",
                                   primary: PaletteAction(title: "Clear", effect: .stay, isDestructive: true) {
                                       guard state.stackOrder == order else { return }
                                       state.stack.removeAll()
                                       state.resetStackProgress()
                                   }))
        }
        return items
    }

    func moveStackRow(_ edit: ClipboardStackOrder.Edit, position: Int, order: ClipboardStackOrder) {
        let state = ClipboardPanelController.shared.state
        guard state.editStack(edit, at: position, expected: order) else { return }
        guard let target = order.destination(for: edit, at: position) else { return }
        selectedID = "stack.\(target).\(order.ids[position].uuidString)"
    }

    func ruleListItems() -> [PaletteItem] {
        let config = FolderRulesEngine.shared.config
        return config.rules.map { rule in
            let folder = config.folders.first { $0.id == rule.folderID }.map { ($0.path as NSString).abbreviatingWithTildeInPath } ?? ""
            return screenRow("rules.\(rule.id.uuidString)", rule.name, folder, icon: "folder.badge.gearshape",
                             group: rule.isEnabled ? "On" : "Off",
                             primary: PaletteAction(title: "Preview", symbol: "eye", effect: .push(.rulePreview(rule.id))) {},
                             accessory: rule.isEnabled ? "On" : "Off")
        }
        .sorted { ($0.group == "On" ? 0 : 1) < ($1.group == "On" ? 0 : 1) }
    }

    func rulePreviewItems(_ id: UUID) -> [PaletteItem] {
        guard let preview = data.rulePreview, preview.ruleID == id else { return [] }
        return preview.items.map { item in
            let group: String
            switch item.state {
            case .willRun: group = "Would run now"
            case .waiting: group = "Still downloading"
            case .handled: group = "Already handled"
            case .earlierRule(let name): group = "Taken by “\(name)”"
            case .noMatch: group = "Doesn't match"
            case .needsReview: group = "Needs review"
            case .cloudOnly: group = "Only in the cloud"
            }
            var row = screenRow("ruleitem.\(item.id)", item.info.name, item.steps.joined(separator: " → "),
                                icon: item.info.isDirectory ? "folder" : "doc", group: group, section: .files,
                                primary: PaletteAction(title: "Show in Finder", symbol: "folder") {
                                    NSWorkspace.shared.activateFileViewerSelecting([item.info.url])
                                },
                                iconPath: item.info.url.path)
            row.sendText = item.info.url.path
            return row
        }
    }
}
