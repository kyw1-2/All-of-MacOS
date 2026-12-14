import AOMCore
import AppKit
import SwiftUI

/// Positions come from the same active display IDs as the controls. A mirrored
/// output need not have a separate active desktop. Never invent a second one.
struct DisplayWorkspaceScreen: Identifiable {
    let target: DisplayTarget
    let number: Int?
    let bounds: CGRect
    let isMain: Bool
    let mirrored: Bool

    var id: CGDirectDisplayID { target.displayID }
    var title: String { number.map { "\($0). \(target.name)" } ?? target.name }

    static func read() -> [Self] {
        let targets = DisplayControlService.displays()
        let main = CGMainDisplayID()
        return targets.enumerated().map { index, target in
            Self(target: target, number: targets.count > 1 ? index + 1 : nil,
                 bounds: CGDisplayBounds(target.displayID), isMain: target.displayID == main,
                 mirrored: CGDisplayIsInMirrorSet(target.displayID) != 0)
        }
    }

    /// Only the order of the cards changes. Keep their numbers and SwiftUI
    /// identities fixed, including an unsaved brightness edit on another card.
    static func showingFirst(_ id: CGDirectDisplayID?, in screens: [Self]) -> [Self] {
        guard let id, let index = screens.firstIndex(where: { $0.id == id }), index != 0 else { return screens }
        var result = screens
        let first = result.remove(at: index)
        result.insert(first, at: 0)
        return result
    }

    private var valid: Bool {
        bounds.width > 0 && bounds.height > 0 && !bounds.isInfinite &&
            [bounds.minX, bounds.minY, bounds.maxX, bounds.maxY].allSatisfy(\.isFinite)
    }

    func location(relativeTo main: Self?) -> String {
        if isMain { return mirrored ? "Main, mirroring" : "Main" }
        if mirrored { return "Mirroring" }
        guard let main, valid, main.valid else { return "" }
        var parts = [String]()
        if bounds.maxY <= main.bounds.minY { parts.append("above") }
        if bounds.minY >= main.bounds.maxY { parts.append("below") }
        if bounds.maxX <= main.bounds.minX { parts.append("left of") }
        if bounds.minX >= main.bounds.maxX { parts.append("right of") }
        return parts.isEmpty ? "" : parts.joined(separator: " and ") + " main display"
    }

    static func summary(_ screens: [Self]) -> String? {
        guard !screens.isEmpty else { return nil }
        let count = "\(screens.count) active"
        if screens.contains(where: \.mirrored) { return count + ", mirroring on" }
        return hasSeparatePositions(screens) ? count + ", extended desktop" : count
    }

    private static func hasSeparatePositions(_ screens: [Self]) -> Bool {
        guard screens.count > 1, screens.allSatisfy(\.valid) else { return false }
        for (index, screen) in screens.enumerated() {
            if screens.prefix(index).contains(where: { !$0.bounds.intersection(screen.bounds).isEmpty }) {
                return false
            }
        }
        return true
    }

    /// Reuse Window Tiling's scale and centering. Quartz already counts down,
    /// so convert to AppKit's y-up convention before handing off the frames.
    /// Overlap (e.g. mirrors), a partial topology or tiny targets get a menu
    /// rather than stacked buttons or a plausible but incorrect arrangement.
    static func layout(_ screens: [Self], in size: CGSize) -> [CGRect]? {
        guard size.width.isFinite, size.height.isFinite, hasSeparatePositions(screens) else { return nil }
        let monitors = screens.map { screen in
            let frame = CGRect(x: screen.bounds.minX, y: -screen.bounds.maxY,
                               width: screen.bounds.width, height: screen.bounds.height)
            return AOMMonitorInfo(id: Int(screen.id), name: screen.title, frame: frame,
                                  visibleFrame: frame, isMain: screen.isMain)
        }
        let placed = AOMMonitorCanvasGeometry.layout(monitors, in: size, padding: AOMSpace.x1)
        guard placed.count == screens.count, placed.allSatisfy({
            $0.frame.width >= 40 && $0.frame.height >= 36 && $0.frame.midX.isFinite && $0.frame.midY.isFinite
        }) else { return nil }
        return placed.map { $0.frame.insetBy(dx: AOMSpace.x1, dy: AOMSpace.x1) }
    }
}

/// A navigator, not a display configurator: choosing a screen inspects its
/// controls. The main display, resolution and brightness stay put.
struct DisplayArrangementNavigator: View {
    let screens: [DisplayWorkspaceScreen]
    let first: CGDirectDisplayID
    let choose: (CGDirectDisplayID) -> Void

    var body: some View {
        GeometryReader { proxy in
            if let frames = DisplayWorkspaceScreen.layout(screens, in: proxy.size) {
                ZStack(alignment: .topLeading) {
                    ForEach(screens.indices, id: \.self) { index in
                        tile(screens[index], frame: frames[index])
                    }
                }
                .frame(width: proxy.size.width, height: proxy.size.height, alignment: .topLeading)
                .accessibilityElement(children: .contain)
                .accessibilityLabel("Display arrangement")
            } else {
                VStack(alignment: .leading, spacing: AOMSpace.x1) {
                    Picker("Display", selection: Binding(get: { first }, set: choose)) {
                        ForEach(screens) { screen in
                            Text(screen.title).tag(screen.id)
                        }
                    }
                    .pickerStyle(.menu)
                    Text("Select a display to inspect its controls.")
                        .font(AOMFont.caption).foregroundStyle(AOMColor.textGuide)
                }
                .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .leading)
            }
        }
        .frame(height: 124)
    }

    private func tile(_ screen: DisplayWorkspaceScreen, frame: CGRect) -> some View {
        let selected = screen.id == first
        let place = screen.location(relativeTo: screens.first(where: \.isMain))
        let short: String = screen.number.map { "\($0)" } ?? screen.target.name
        let weight: Font.Weight = selected ? .semibold : .regular
        return Button {
            choose(screen.id)
        } label: {
            ViewThatFits(in: .horizontal) {
                HStack(spacing: AOMSpace.x1) {
                    if screen.isMain { Image(systemName: "star.fill") }
                    if screen.mirrored { Image(systemName: "rectangle.on.rectangle") }
                    Text(screen.title)
                }
                .fixedSize()
                Text(short)
            }
            .font(AOMFont.callout.weight(weight))
            .padding(.horizontal, AOMSpace.x1)
            .frame(width: frame.width, height: frame.height)
            .aomObjectCard(selected: selected, radius: AOMRadius.well)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityLabel(screen.title)
        .accessibilityValue(place)
        .accessibilityHint("Inspect this display’s controls.")
        .accessibilityAddTraits(.aomSelected(selected))
        .help([screen.title, place, "Inspect controls"].filter { !$0.isEmpty }.joined(separator: ", "))
        .position(x: frame.midX, y: frame.midY)
    }
}
