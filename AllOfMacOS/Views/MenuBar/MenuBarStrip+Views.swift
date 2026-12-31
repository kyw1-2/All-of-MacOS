import AOMCore
import AppKit
import Combine
import SwiftUI

struct MenuBarStripView: View {
    @ObservedObject var controller: MenuBarStripController
    @ObservedObject private var model = MenuBarLayoutModel.shared

    var body: some View {
        let entries = controller.entries
        let shape = RoundedRectangle(cornerRadius: AOMRadius.well, style: .continuous)
        HStack(spacing: 4) {
            GeometryReader { geometry in
                ScrollView(.horizontal) {
                    HStack(spacing: 2) {
                        Spacer(minLength: 0)
                        if entries.isEmpty {
                            Text(model.busy ? "Reading the menu bar…" : onlyAlwaysHidden ? "Only Always Hidden icons" : "Nothing hidden")
                                .font(AOMFont.callout).foregroundStyle(.aomGuide)
                                .padding(.horizontal, 10)
                        }
                        ForEach(Array(entries.enumerated()), id: \.element.id) { index, entry in
                            icon(entry, selected: index == controller.selection, hovered: controller.hovered == entry.id)
                                .aomTapTarget(isSelected: index == controller.selection) { controller.open(index) }
                                .onHover { inside in controller.setHovered(inside ? entry.id : nil) }
                                .help(entry.item.displayName)
                        }
                    }
                    .frame(minWidth: geometry.size.width, maxHeight: .infinity, alignment: .trailing)
                }.scrollIndicators(.never)
            }
            Rectangle().fill(Color.primary.opacity(0.15)).frame(width: 1, height: 18)
            barButton(controller.includeAlways ? "eye.fill" : "eye", help: controller.includeAlways ? "Hide Always Hidden icons" : "Show Always Hidden icons too") {
                controller.setIncludeAlways(!controller.includeAlways)
            }
            barButton("magnifyingglass", help: "Search every menu bar icon") {
                controller.dismiss(); AOMMenuShelfController.shared.show()
            }
            barButton("gearshape", help: "Arrange the menu bar") {
                controller.dismiss(); MenuBarNavigation.open()
            }
        }
        .padding(.horizontal, 6)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .onHover { controller.pointerInside($0) }
        .background {
            ZStack {
                VisualEffectBackground(material: .menu, blendingMode: .behindWindow, state: .active, cornerRadius: AOMRadius.well)
                if let color = model.barColor { Color(nsColor: color).opacity(0.55) }
            }
        }
        .clipShape(shape)
        .overlay(shape.strokeBorder(AOMCraftColor.hairline, lineWidth: 0.5).allowsHitTesting(false))
        .accessibilityElement(children: .contain)
        .accessibilityLabel("Hidden menu bar items")
    }

    /// 9.3.1: "Nothing hidden" beside an eye that shows five more.
    private var onlyAlwaysHidden: Bool {
        !controller.includeAlways && !(model.lanes[.alwaysHidden] ?? []).isEmpty
    }

    private func barButton(_ symbol: String, help: String, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Image(systemName: symbol).font(AOMFont.callout.weight(.medium)).frame(width: AOMIcon.hitArea, height: AOMIcon.hitArea)
                .contentShape(Rectangle())
        }
        .buttonStyle(LauncherChipPressStyle())
        .foregroundStyle(.secondary)
        .help(help)
        .accessibilityLabel(help)
    }

    private func icon(_ entry: MenuBarLayoutItem, selected: Bool, hovered: Bool) -> some View {
        let shape = RoundedRectangle(cornerRadius: AOMRadius.well, style: .continuous)
        return Group {
            if let image = model.images[entry.imageKey] {
                Image(nsImage: image).resizable().interpolation(.high).aspectRatio(contentMode: .fit)
                    .frame(maxWidth: 44, maxHeight: 22)
            } else {
                MenuBarItemGlyph(item: entry.item, size: 16)
            }
        }
        .frame(minWidth: 28, minHeight: 26)
        .padding(.horizontal, 2)
        .background(selected || hovered ? AOMFill.page(selected ? .chosen : .raised) : .clear, in: shape)
        .contentShape(shape)
        .accessibilityElement()
        .accessibilityLabel(entry.item.displayName)
        .accessibilityAddTraits(.aomSelected(selected, base: .isButton))
    }
}
