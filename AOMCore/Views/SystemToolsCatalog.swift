import CoreWLAN
import Foundation

/// The System Tools page's sections, in page order.
public enum SystemToolGroup: String, CaseIterable, Identifiable {
    case toggles, display, power, apps, storage, network, homebrew, fixIt, tweaks

    public var name: String { aomNameMetadata.name }

    private var aomNameMetadata: (name: String, symbol: String) {
        switch self {
        case .toggles: return ("Quick Toggles", "switch.2")
        case .display: return ("Display", "display")
        case .power: return ("Battery & Power", "battery.75percent")
        case .apps: return ("Apps", "app.badge")
        case .storage: return ("Storage", "internaldrive")
        case .network: return ("Network", "network")
        case .homebrew: return ("Homebrew", "mug")
        case .fixIt: return ("Fix It", "wrench.and.screwdriver")
        case .tweaks: return ("Tweaks", "slider.horizontal.3")
        }
    }

    /// The section's SF Symbol, for section headers.
    public var symbol: String { aomNameMetadata.symbol }
}

/// How a tool is drawn: a live switch, a one-shot command, or a control that
/// opens a sheet, menu or alert (and shows its value when it has one).
public enum SystemToolKind {
    case toggle, command, sheet
}

/// Every tool on the page. Raw values are persisted ids: favorites and the
/// recent list keep them, so kept tools never change theirs. Ids of merged
/// and removed tools are handled by `migratedID` and `storedTools`.
public enum SystemToolID: String, CaseIterable, Identifiable {
    // Quick Toggles
    case darkMode, keepAwake, hideMenuBar, dockAutoHide, hidden, desktop, wifi, bluetooth, lowPower
    // Display
    case resolution, brightness
    // Power & Session
    case lockScreen, sleep, sleepDisplays, sleepTimer, awakeWhileApp, batteryDetails
    // Apps
    case activity, relaunchApp, uninstall, loginItems, awakeReasons, resetSavedState
    // 6.11: the launcher's Kill Apps screen (replaces Force Quit and Quit All here)
    case killApps
    // Storage
    case freeUpSpace, eject, installDMG
    // 7.25: backup sets (CCC) — a new id; the 7.2.2 Time Machine tiles stay removed
    case backups
    // Network
    case networkInfo, speedTest, vpn, dns
    // 7.25: TripMode's hotspot profile, monitor-only
    case hotspotSaver
    // 9.5: newer versions of the apps on this Mac
    case appUpdates
    // Homebrew
    case homebrew
    // Fix It
    case finder, restartDock, restartMenuBar, launchServices, spotlight
    // 7.2.2: Open With and Spotlight repairs behind one tile (Codex audit R07)
    case repair
    // Tweaks
    case extensions, pathbar, statusbar, posixtitle, showLibrary, dockactive, dockdelay, dockrecents
    case shotshadow, shotformat, shotfolder
    // 7.2.2: one tile each for Finder display, the Dock and macOS screenshot defaults (Codex audit R04–R06)
    case finderDisplay, dockSettings, screenshotDefaults
    // 6.11: Ice's menu bar item spacing (Oracle REA report 2026-11-14 §7.3)
    case menuBarSpacing
    // 7.28 (DeepSeek roadmap-16): HazeOver's dimming, AirBuddy's batteries, Little Snitch's list
    case windowDim, bluetoothBatteries, connections
    // 9.4: the servers of one's own projects, by port and folder
    case localServers
}

/// Ids 3.4.x persisted that 3.5.0 merged into one tool. Favorites and the
/// recent list pass through this table before they are filtered.
public enum SystemToolMigration {
    public static let map: [String: SystemToolID] = [
        "topCPU": .activity, "topMemory": .activity,
        "ejectAll": .eject, "ejectDisk": .eject,
        "copyIP": .networkInfo, "publicIP": .networkInfo, "wifiDetails": .networkInfo, "dnsServers": .networkInfo,
        "brewOutdated": .homebrew, "brewUpgradeAll": .homebrew, "brewInstalled": .homebrew, "brewUpdate": .homebrew,
        "brewCleanup": .homebrew, "brewDoctor": .homebrew, "brewServices": .homebrew, "brewSearch": .homebrew,
        "cache": .freeUpSpace, "trash": .freeUpSpace, "largeFiles": .freeUpSpace, "oldDownloads": .freeUpSpace,
        "devJunk": .freeUpSpace, "duplicates": .freeUpSpace, "folderSizes": .freeUpSpace,
        "tailscale": .vpn, "openVPN": .vpn,
        // 6.11: one place for quitting apps
        "forceQuit": .killApps, "quitAll": .killApps
    ]

    /// Ids that no longer name a tool: removed in 3.5.0, or moved to Files.
    /// Merged ids are not listed here; they already name a tool through `map`.
    public static let removed: Set<String> = [
        // 7.2.2 (the user's cleanup): network diagnostics, backups, the keyboard lock,
        // the keystroke tile (recordings and aom://show-keystrokes keep it) and Metal HUD
        "ping", "ports", "portLookup", "listeningPorts", "renewDHCP", "timeMachine", "backupNow", "backupStatus", "snapshots",
        "keyboardClean", "keystrokes", "metalHUD",
        // Audio page duplicates
        "muteSound", "muteMic", "alertVolume", "soundOutput", "soundInput", "volume",
        // macOS already offers these
        "reduceTransparency", "reduceMotion", "screenSaver", "hideOthers", "aboutMac", "copySerial",
        "settingsPane", "airDropSettings", "bluetoothSettings", "bootReasons",
        // Removed features
        "focus", "wallpaper", "dsstore", "lockFiles", "hideFiles", "copyFinderPath",
        "newTextFile", "terminalHere", "freeMemory",
        // 6.3.0: the Apple menu and System Settings do these in one step
        // (restart, shut down, log out, startup sound); Disk Utility's First
        // Aid repairs what Verify only reported; atsutil font caches no
        // longer fix anything on current macOS.
        "restart", "shutDown", "logOut", "startupChime", "verifyDisk", "fontCaches",
        // Moved to the Files page
        "pdfmerge", "pdfcompress", "pdfSplit", "pdfExtract", "pdfRemovePages", "pdfRotate", "pdfReorder",
        "imagesToPDF", "pdfToImages", "pdfProtect", "pdfUnlock", "pdfPageNumbers",
        "imageconvert", "videoconvert", "qr", "rename", "whoLocks", "fileHash"
    ]
}

/// What a tool needs on this Mac to be offered at all.
public enum SystemToolRequirement: Equatable {
    case homebrew
    /// 7.36: a Mac without Wi-Fi hardware (a CI machine, a Mac mini on
    /// Ethernet without a card) offers no Wi-Fi switch instead of one that
    /// says "None".
    case wifiHardware

    public var isMet: Bool {
        switch self {
        case .homebrew: return SystemToolAvailability.shared.hasHomebrew
        case .wifiHardware: return SystemToolAvailability.hasWiFi
        }
    }
}

/// Which optional commands exist, looked up at most every 10 s (the page asks
/// on every redraw).
public final class SystemToolAvailability: @unchecked Sendable {
    public static let shared = SystemToolAvailability()
    /// Wi-Fi hardware doesn't come and go while AOM runs: asked once.
    public static let hasWiFi = CWWiFiClient.shared().interface() != nil
    private let lock = NSLock()
    private var checkedAt: TimeInterval = -.infinity
    private var value = false

    public var hasHomebrew: Bool {
        let now = ProcessInfo.processInfo.systemUptime
        lock.lock()
        if now - checkedAt < 10 { let cached = value; lock.unlock(); return cached }
        lock.unlock()
        let fresh = Homebrew.locate() != nil
        lock.lock(); value = fresh; checkedAt = now; lock.unlock()
        return fresh
    }

    public func invalidate() {
        lock.lock(); checkedAt = -.infinity; lock.unlock()
    }
}

/// What a tile shows and searches: name, glyph, section, search keywords,
/// the one-line tooltip, and how it is drawn.
public struct SystemToolInfo: Identifiable {
    public let id: SystemToolID
    public let title: String
    public let symbol: String
    public let group: SystemToolGroup
    public let keywords: [String]
    public let help: String
    public var kind: SystemToolKind = .command
    /// Offered only when this is met (an app or command is installed).
    public var requirement: SystemToolRequirement?
    /// 6.11: no longer on the page (the launcher, the Apple menu or the
    /// Battery card does it); kept so stored ids and old automations resolve.
    public var retired = false
    /// 7.2.2: one option of a grouped tile (Finder Display, Dock Settings,
    /// macOS Screenshot Defaults, Repair): off the page, found by searching.
    public var groupedInto: SystemToolID?

    public var isAvailable: Bool { (requirement?.isMet ?? true) && !retired }

    /// Title, section name, keywords and the tooltip all count.
    public func matches(_ query: String) -> Bool {
        let needle = query.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !needle.isEmpty else { return true }
        return ([title, group.name, help] + keywords).contains { $0.localizedCaseInsensitiveContains(needle) }
            || KoreanWords.have("\(title), \(korean)", needle) || KoreanWords.have(group.korean, needle)
    }
}

public enum SystemToolCatalog {
    public static func info(_ id: SystemToolID) -> SystemToolInfo { byID[id]! }

    /// Every tool of the section, offered on this Mac or not.
    public static func tools(in group: SystemToolGroup) -> [SystemToolInfo] { all.filter { $0.group == group && !$0.retired } }

    /// 6.11: ids stored favorites and recents drop (the tool left the page).
    public static var retiredIDs: Set<SystemToolID> { Set(all.filter(\.retired).map(\.id)) }

    /// The tools the page shows: everything whose requirement is met.
    public static var available: [SystemToolInfo] { all.filter(\.isAvailable) }

    public static let byID: [SystemToolID: SystemToolInfo] = Dictionary(uniqueKeysWithValues: all.map { ($0.id, $0) })

    public static let all: [SystemToolInfo] = [
        // Quick Toggles
        .init(id: .darkMode, title: "Dark Mode", symbol: "circle.lefthalf.filled", group: .toggles, keywords: ["appearance", "light", "theme"], help: "Switches macOS between light and dark appearance.", kind: .toggle),
        .init(id: .keepAwake, title: "Keep Awake", symbol: "cup.and.saucer", group: .toggles, keywords: ["caffeine", "sleep", "prevent"], help: "Keeps the Mac awake for a chosen time or until turned off.", kind: .toggle),
        .init(id: .hideMenuBar, title: "Hide Menu Bar", symbol: "rectangle.topthird.inset.filled", group: .toggles, keywords: ["menu bar", "auto-hide", "full screen"], help: "Hides the menu bar until the pointer reaches the top.", kind: .toggle),
        .init(id: .dockAutoHide, title: "Dock Auto-Hide", symbol: "dock.rectangle", group: .toggles, keywords: ["dock", "hide"], help: "Turns Dock hiding on or off.", kind: .toggle),
        .init(id: .hidden, title: "Hidden Files", symbol: "eye.trianglebadge.exclamationmark", group: .toggles, keywords: ["finder", "dotfiles", "invisible"], help: "Shows or hides hidden files in Finder.", kind: .toggle),
        .init(id: .desktop, title: "Desktop Icons", symbol: "menubar.rectangle", group: .toggles, keywords: ["finder", "clean desktop"], help: "Shows or hides the icons on the desktop.", kind: .toggle),
        .init(id: .wifi, title: "Wi-Fi", symbol: "wifi", group: .toggles, keywords: ["network", "wireless"], help: "Turns Wi-Fi on or off.", kind: .toggle,
              requirement: .wifiHardware),
        .init(id: .bluetooth, title: "Bluetooth Device", symbol: "airpods", group: .toggles, keywords: ["airpods", "headphones", "connect"], help: "Connects or disconnects a paired Bluetooth device.", kind: .toggle),
        .init(id: .lowPower, title: "Low Power Mode", symbol: "battery.25percent", group: .toggles, keywords: ["energy", "pmset", "battery saver"], help: "Turns Low Power Mode on or off.", kind: .toggle),
        .init(id: .bluetoothBatteries, title: "Bluetooth Batteries…", symbol: "battery.75percent", group: .power, keywords: ["airbuddy", "airpods", "battery", "headphones", "keyboard", "mouse", "microphone", "블루투스", "배터리", "에어팟", "마이크"], help: "Battery levels of AirPods, keyboards and mice, and the microphone kept when a headset connects.", kind: .sheet),
        // Display
        .init(id: .resolution, title: "Resolution", symbol: "arrow.up.left.and.arrow.down.right", group: .display, keywords: ["display", "refresh rate", "hz", "scaled"], help: "Switches a display's resolution or refresh rate.", kind: .sheet),
        .init(id: .brightness, title: "Brightness", symbol: "sun.max", group: .display, keywords: ["display", "dim", "monitorcontrol"], help: "Sets a display's brightness, hardware where the display allows it.", kind: .sheet),
        .init(id: .windowDim, title: "Dim Behind Window", symbol: "circle.lefthalf.filled", group: .display, keywords: ["hazeover", "dim", "focus", "fade", "background", "창 딤", "어둡게", "집중"], help: "Dims everything behind the front window, on every display.", kind: .toggle),
        // Power & Session
        .init(id: .lockScreen, title: "Lock Screen", symbol: "lock", group: .power, keywords: ["away", "security"], help: "Locks the screen now.", retired: true),
        .init(id: .sleep, title: "Sleep", symbol: "moon.zzz", group: .power, keywords: ["suspend", "power"], help: "Puts the Mac to sleep.", retired: true),
        .init(id: .sleepDisplays, title: "Sleep Displays", symbol: "display", group: .power, keywords: ["screen off", "monitor"], help: "Turns the displays off without sleeping the Mac.", retired: true),
        .init(id: .sleepTimer, title: "Sleep Timer", symbol: "timer", group: .power, keywords: ["sleep in", "countdown", "bedtime"], help: "Puts the Mac to sleep after a delay you choose.", kind: .sheet),
        .init(id: .awakeWhileApp, title: "Awake While App Runs", symbol: "app.badge.checkmark", group: .power, keywords: ["keep awake", "prevent sleep", "app"], help: "Keeps the Mac awake until an app you pick quits.", kind: .sheet),
        .init(id: .batteryDetails, title: "Battery Details", symbol: "battery.100percent", group: .power, keywords: ["cycle count", "health", "capacity", "temperature", "condition"], help: "Shows charge, cycle count, condition, capacity and temperature.", retired: true),
        // Apps
        .init(id: .activity, title: "Activity…", symbol: "gauge.with.dots.needle.33percent", group: .apps, keywords: ["activity monitor", "processes", "cpu", "memory", "ram", "ps"], help: "Lists the busiest processes by CPU or memory, with Quit.", kind: .sheet),
        .init(id: .killApps, title: "Kill Apps…", symbol: "xmark.octagon", group: .apps, keywords: ["force quit", "quit all", "kill", "frozen", "not responding", "memory"], help: "Opens the launcher's Kill Apps: running apps by memory, quit, force quit or quit all but the front app."),
        .init(id: .relaunchApp, title: "Relaunch App", symbol: "arrow.clockwise.circle", group: .apps, keywords: ["restart app", "reopen"], help: "Quits an open app and opens it again.", kind: .sheet),
        .init(id: .uninstall, title: "Uninstall App…", symbol: "xmark.bin", group: .apps, keywords: ["leftovers", "remove", "residue", "cleanup"], help: "Lists an app with the files it left in ~/Library before anything moves to the Trash."),
        .init(id: .appUpdates, title: "App Updates…", symbol: "arrow.triangle.2.circlepath", group: .apps, keywords: ["update", "upgrade", "version", "app store", "업데이트", "최신"], help: "Lists apps with a newer version. Asks each app’s own update address, and Apple for the App Store.", kind: .sheet),
        .init(id: .loginItems, title: "Login Items", symbol: "person.crop.circle.badge.clock", group: .apps, keywords: ["startup", "launch agents", "open at login"], help: "Lists apps that open at login and launch agents."),
        .init(id: .awakeReasons, title: "What's Keeping Awake", symbol: "eye", group: .power, keywords: ["assertions", "pmset", "insomnia"], help: "Lists what stops the Mac or its display from sleeping now."),
        .init(id: .resetSavedState, title: "Reset Window State…", symbol: "rectangle.stack.badge.minus", group: .fixIt, keywords: ["saved application state", "reopen windows"], help: "Trashes saved window state so apps open without their old windows."),
        // Storage
        .init(id: .freeUpSpace, title: "Free Up Space…", symbol: "externaldrive.badge.minus", group: .storage, keywords: ["cleanup", "trash", "caches", "large files", "duplicates", "xcode", "folder sizes", "downloads", "space", "leftovers", "orphaned", "removed apps"], help: "Scans folder sizes, large files, old downloads, duplicates, data of removed apps, Xcode data, caches and Trash."),
        .init(id: .eject, title: "Eject…", symbol: "eject", group: .storage, keywords: ["usb", "drive", "disk image", "unmount", "external"], help: "Ejects an identified volume normally; explains errors and confirmed outcomes.", kind: .sheet),
        .init(id: .backups, title: "Backups…", symbol: "externaldrive.badge.timemachine", group: .storage, keywords: ["backup", "백업", "rsync", "mirror", "미러", "copy", "carbon copy cloner", "ccc", "safetynet", "verify"], help: "Copies a folder to another folder or disk on a schedule: only what changed, checked afterwards.", kind: .sheet),
        .init(id: .installDMG, title: "Install Disk Image…", symbol: "externaldrive.badge.plus", group: .storage, keywords: ["dmg", "install", "hdiutil", "disk image"], help: "Copies the app inside a disk image into Applications and ejects the image."),
        // Network
        .init(id: .networkInfo, title: "Network Info…", symbol: "network", group: .network, keywords: ["ip", "local", "public", "wifi", "dns", "rssi", "signal"], help: "Shows the local and public address, Wi-Fi details and DNS servers, each copyable.", kind: .sheet),
        .init(id: .speedTest, title: "Speed Test", symbol: "speedometer", group: .network, keywords: ["networkquality", "bandwidth", "internet"], help: "Measures download, upload and responsiveness with Apple's networkQuality."),
        .init(id: .vpn, title: "VPN…", symbol: "lock.shield", group: .network, keywords: ["vpn", "tailscale", "openvpn", "scutil", "tunnel", "exit node"], help: "Connects or disconnects the VPNs set up on this Mac and Tailscale.", kind: .sheet),
        .init(id: .hotspotSaver, title: "Hotspot Saver…", symbol: "personalhotspot", group: .network, keywords: ["hotspot", "tethering", "data", "budget", "tripmode", "핫스팟", "테더링", "데이터"], help: "On an iPhone hotspot, quits the apps you choose and counts data against a daily budget.", kind: .sheet),
        .init(id: .connections, title: "Network Connections…", symbol: "point.3.connected.trianglepath.dotted", group: .network, keywords: ["little snitch", "firewall", "connections", "outbound", "port", "listen", "traffic", "nettop", "lulu", "방화벽", "연결", "포트", "트래픽"], help: "Observed listening addresses, connections and per-process traffic. Bind addresses do not prove reachability.", kind: .sheet),
        .init(id: .localServers, title: "Local Servers…", symbol: "server.rack", group: .network,
              keywords: ["port", "localhost", "lsof", "listen", "dev server", "node", "vite", "포트", "서버", "로컬호스트"],
              help: "Shows which project answers on which port, and stops the ones left running.", kind: .sheet),
        .init(id: .dns, title: "Flush DNS", symbol: "arrow.triangle.2.circlepath", group: .network, keywords: ["cache", "mdnsresponder", "resolver"], help: "Clears the DNS cache."),
        // Homebrew
        .init(id: .homebrew, title: "Homebrew…", symbol: "mug", group: .homebrew, keywords: ["brew", "outdated", "upgrade", "installed", "services", "search", "doctor"], help: "Opens outdated, installed and service packages with their live log.", requirement: .homebrew),
        // Fix It
        .init(id: .finder, title: "Restart Finder", symbol: "arrow.clockwise", group: .fixIt, keywords: ["relaunch", "finder"], help: "Quits and reopens Finder."),
        .init(id: .restartDock, title: "Restart Dock", symbol: "arrow.triangle.2.circlepath", group: .fixIt, keywords: ["relaunch", "dock", "stuck"], help: "Quits the Dock; macOS opens it again at once."),
        .init(id: .restartMenuBar, title: "Restart Menu Bar", symbol: "menubar.arrow.up.rectangle", group: .fixIt, keywords: ["systemuiserver", "control center", "stuck"], help: "Restarts SystemUIServer and Control Center."),
        .init(id: .repair, title: "Repair…", symbol: "bandage", group: .fixIt,
              keywords: ["open with", "launch services", "spotlight", "reindex", "mdutil", "lsregister", "복구", "재색인"],
              help: "Rebuild Open With and reindex Spotlight, each after asking."),
        .init(id: .launchServices, title: "Rebuild Open With", symbol: "list.bullet.rectangle", group: .fixIt, keywords: ["launch services", "lsregister", "default app"], help: "Re-registers apps to fix duplicate or missing Open With entries.", groupedInto: .repair),
        .init(id: .spotlight, title: "Reindex Spotlight", symbol: "magnifyingglass", group: .fixIt, keywords: ["mdutil", "search", "index"], help: "Rebuilds the Spotlight index of the startup disk.", groupedInto: .repair),
        // Tweaks
        // 7.2.2: the grouped tiles; their options appear one by one when searching.
        .init(id: .finderDisplay, title: "Finder Display", symbol: "macwindow", group: .tweaks,
              keywords: ["finder", "extensions", "path bar", "status bar", "full path", "library", "확장자", "경로 막대", "상태 막대"],
              help: "File extensions, path bar, status bar, full path in titles and the Library folder, in one menu."),
        .init(id: .dockSettings, title: "Dock Settings", symbol: "dock.rectangle", group: .tweaks,
              keywords: ["dock", "open apps only", "instant", "autohide delay", "recents", "독"],
              help: "Open apps only, the instant Dock and recent apps, in one menu. Dock Auto-Hide stays a toggle."),
        .init(id: .screenshotDefaults, title: "macOS Screenshot Defaults", symbol: "camera.viewfinder", group: .tweaks,
              keywords: ["screenshot", "shadow", "format", "folder", "png", "jpg", "스크린샷"],
              help: "Shadow, file format and folder of macOS's own screenshots (⇧⌘3/4/5) — not AOM's Capture."),
        .init(id: .extensions, title: "File Extensions", symbol: "doc.text", group: .tweaks, keywords: ["finder", "suffix", "show all"], help: "Shows every file name extension in Finder.", kind: .toggle, groupedInto: .finderDisplay),
        .init(id: .pathbar, title: "Path Bar", symbol: "point.topleft.down.to.point.bottomright.curvepath", group: .tweaks, keywords: ["finder", "breadcrumb"], help: "Shows the path bar at the bottom of Finder windows.", kind: .toggle, groupedInto: .finderDisplay),
        .init(id: .statusbar, title: "Status Bar", symbol: "rectangle.bottomthird.inset.filled", group: .tweaks, keywords: ["finder", "free space", "items"], help: "Shows the item count and free space in Finder windows.", kind: .toggle, groupedInto: .finderDisplay),
        .init(id: .posixtitle, title: "Full Path in Title", symbol: "textformat.abc.dottedunderline", group: .tweaks, keywords: ["finder", "posix", "title bar"], help: "Shows the folder's full path in the Finder window title.", kind: .toggle, groupedInto: .finderDisplay),
        .init(id: .showLibrary, title: "Library Folder", symbol: "building.columns", group: .tweaks, keywords: ["~/library", "chflags", "hidden folder"], help: "Shows or hides your Library folder in Finder.", kind: .toggle, groupedInto: .finderDisplay),
        .init(id: .dockactive, title: "Open Apps Only", symbol: "dock.arrow.up.rectangle", group: .tweaks, keywords: ["dock", "static only", "running"], help: "Keeps only running apps in the Dock.", kind: .toggle, groupedInto: .dockSettings),
        .init(id: .dockdelay, title: "Instant Dock", symbol: "hare", group: .tweaks, keywords: ["dock", "autohide delay", "fast"], help: "Removes the delay before a hidden Dock appears.", kind: .toggle, groupedInto: .dockSettings),
        .init(id: .dockrecents, title: "Dock Recents", symbol: "clock.arrow.circlepath", group: .tweaks, keywords: ["dock", "recents", "suggested"], help: "Shows recent and suggested apps in the Dock.", kind: .toggle, groupedInto: .dockSettings),
        .init(id: .shotshadow, title: "Screenshot Shadows", symbol: "shadow", group: .tweaks, keywords: ["screenshot", "capture", "disable-shadow"], help: "Keeps or drops the shadow on window screenshots.", kind: .toggle, groupedInto: .screenshotDefaults),
        .init(id: .shotformat, title: "Screenshot Format", symbol: "photo", group: .tweaks, keywords: ["png", "jpg", "heic", "pdf", "capture"], help: "Chooses the file format of macOS screenshots.", kind: .sheet, groupedInto: .screenshotDefaults),
        .init(id: .menuBarSpacing, title: "Menu Bar Spacing", symbol: "menubar.arrow.up.rectangle", group: .tweaks, keywords: ["notch", "status items", "icons", "ice", "bartender", "spacing", "메뉴바 간격"], help: "Puts menu bar icons closer together so more fit beside the notch (as Ice does).", kind: .sheet),
        .init(id: .shotfolder, title: "Screenshot Folder", symbol: "folder", group: .tweaks, keywords: ["screenshot folder", "location", "capture"], help: "Chooses where macOS saves screenshots.", kind: .sheet, groupedInto: .screenshotDefaults)
    ]
}
