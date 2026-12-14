import AOMCore
import AppKit
import SwiftUI

// MARK: - Window layouts

/// The geometry of a tiling layout inside a normalised screen, shared by the
/// Window Tiling page, its previews and the Workspace.
enum AOMTilingGeometry {
    static func rect(for layout: CustomSnapZone.Layout, in size: CGSize) -> CGRect {
        let w = size.width, h = size.height
        switch layout {
        case .leftHalf: return CGRect(x: 0, y: 0, width: w / 2, height: h)
        case .rightHalf: return CGRect(x: w / 2, y: 0, width: w / 2, height: h)
        case .topHalf: return CGRect(x: 0, y: 0, width: w, height: h / 2)
        case .bottomHalf: return CGRect(x: 0, y: h / 2, width: w, height: h / 2)
        case .maximize, .nextDisplay: return CGRect(x: 0, y: 0, width: w, height: h)
        case .center: return CGRect(x: w * 0.15, y: h * 0.15, width: w * 0.7, height: h * 0.7)
        case .topLeft: return CGRect(x: 0, y: 0, width: w / 2, height: h / 2)
        case .topRight: return CGRect(x: w / 2, y: 0, width: w / 2, height: h / 2)
        case .bottomLeft: return CGRect(x: 0, y: h / 2, width: w / 2, height: h / 2)
        case .bottomRight: return CGRect(x: w / 2, y: h / 2, width: w / 2, height: h / 2)
        case .leftThird: return CGRect(x: 0, y: 0, width: w / 3, height: h)
        case .centerThird: return CGRect(x: w / 3, y: 0, width: w / 3, height: h)
        case .rightThird: return CGRect(x: w * 2 / 3, y: 0, width: w / 3, height: h)
        case .leftTwoThirds: return CGRect(x: 0, y: 0, width: w * 2 / 3, height: h)
        case .rightTwoThirds: return CGRect(x: w / 3, y: 0, width: w * 2 / 3, height: h)
        }
    }

    /// Moves the front window into a layout, the way the Window menu would.
    @MainActor
    static func apply(_ layout: CustomSnapZone.Layout, perform: ActionSequenceRunner.Perform = { action, done in
        // Keep Center's direct route and the other layouts' normal action
        // sequence. Being accepted by the dispatcher is not a successful move.
        if action.actionType == .customSnapWindow {
            WindowManager.shared.execute(.customSnapWindow, target: nil, parameters: action.parameters, completion: done)
        } else {
            WindowManager.shared.discardSnapOffer()
            ActionExecutor.executeActions([action], completion: done)
        }
    }, completion: @escaping (Bool) -> Void) {
        let actionType: ActionType
        var params = ActionParameters()
        switch layout {
        case .leftHalf: actionType = .snapWindowLeft
        case .rightHalf: actionType = .snapWindowRight
        case .maximize: actionType = .maximizeWindow
        case .topHalf: actionType = .snapWindowTopHalf
        case .bottomHalf: actionType = .snapWindowBottomHalf
        case .topLeft: actionType = .snapWindowTopLeft
        case .topRight: actionType = .snapWindowTopRight
        case .bottomLeft: actionType = .snapWindowBottomLeft
        case .bottomRight: actionType = .snapWindowBottomRight
        case .center:
            actionType = .customSnapWindow
            params.snapX = 0.15
            params.snapY = 0.15
            params.snapWidth = 0.70
            params.snapHeight = 0.70
        case .leftThird: actionType = .snapWindowLeftThird
        case .centerThird: actionType = .snapWindowCenterThird
        case .rightThird: actionType = .snapWindowRightThird
        case .leftTwoThirds: actionType = .snapWindowLeftTwoThirds
        case .rightTwoThirds: actionType = .snapWindowRightTwoThirds
        case .nextDisplay: actionType = .moveWindowNextMonitorAndMaximize
        }
        perform(TriggerAction(actionType: actionType, parameters: params), completion)
    }
}

/// A miniature screen with the layout's region filled: the visual name of a
/// layout (Swish, Rectangle Pro and macOS's own tiling menu draw the same).
struct AOMLayoutDiagram: View {
    /// The window's region in a unit screen, origin at the top left.
    let region: CGRect
    /// Moves to the next display (drawn as an arrow over the region).
    var arrow = false
    var highlighted = false
    @Environment(\.colorSchemeContrast) private var contrast

    init(layout: CustomSnapZone.Layout, highlighted: Bool = false) {
        region = AOMTilingGeometry.rect(for: layout, in: CGSize(width: 1, height: 1))
        arrow = layout == .nextDisplay
        self.highlighted = highlighted
    }

    init(zone: CustomSnapZone, highlighted: Bool = false) {
        region = CGRect(x: zone.targetX, y: zone.targetY, width: zone.targetWidth, height: zone.targetHeight)
        arrow = zone.targetDisplay == "next"
        self.highlighted = highlighted
    }

    var body: some View {
        GeometryReader { geometry in
            let size = geometry.size
            let screen = RoundedRectangle(cornerRadius: max(3, size.height * 0.12), style: .continuous)
            let inset: CGFloat = max(2, size.height * 0.07)
            let inner = CGSize(width: size.width - inset * 2, height: size.height - inset * 2)
            let scaled = CGRect(x: region.minX * inner.width, y: region.minY * inner.height,
                                width: region.width * inner.width, height: region.height * inner.height)
                .insetBy(dx: 1, dy: 1)
            // 6.1: a small display (Rectangle Pro's footprints, Loop's
            // preview): a menu-bar line, the window in the tiling hue with a
            // title-bar edge, and the hue at full strength under the pointer.
            let hue = AOMModule.tiling.hue
            ZStack(alignment: .topLeading) {
                screen.fill(AOMColor.sunken)
                Rectangle()
                    .fill(AOMColor.textTertiary.opacity(0.25))
                    .frame(height: max(1, size.height * 0.05))
                    .clipShape(screen)
                screen.strokeBorder(highlighted ? hue.opacity(0.8)
                                                : (contrast == .increased ? AOMColor.strongLine : AOMColor.hairline),
                                    lineWidth: highlighted || contrast == .increased ? 1 : 0.5)
                RoundedRectangle(cornerRadius: max(2, size.height * 0.08), style: .continuous)
                    .fill(hue.opacity(highlighted || contrast == .increased ? 0.9 : 0.45))
                    .overlay(alignment: .top) {
                        Rectangle().fill(Color.white.opacity(0.35)).frame(height: max(1, size.height * 0.04))
                    }
                    .clipShape(RoundedRectangle(cornerRadius: max(2, size.height * 0.08), style: .continuous))
                    .frame(width: max(0, scaled.width), height: max(0, scaled.height))
                    .offset(x: inset + scaled.minX, y: inset + scaled.minY)
                if arrow {
                    Image(systemName: "arrow.right")
                        .font(.system(size: max(8, size.height * 0.34), weight: .semibold))
                        .foregroundStyle(.white)
                        .frame(width: size.width, height: size.height)
                }
            }
        }
        .aspectRatio(16 / 10, contentMode: .fit)
        .aomAnimation(.quick, value: highlighted)
        .accessibilityHidden(true)
    }
}
