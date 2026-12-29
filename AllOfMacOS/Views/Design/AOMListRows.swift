import SwiftUI

/// 9.4 (U18; Material): View › List Rows. Comfortable, or Compact with one step
/// less height; nothing in a row is left out.
enum AOMListRows {
    static let key = "AOMListRowsCompact"
}

private struct AOMCompactRowsKey: EnvironmentKey { static let defaultValue = false }

extension EnvironmentValues {
    var aomCompactRows: Bool {
        get { self[AOMCompactRowsKey.self] }
        set { self[AOMCompactRowsKey.self] = newValue }
    }
}

extension View {
    /// The height of a list's row. `inset`: what the row adds around it itself.
    func aomListRow(hasDetail: Bool, inset: CGFloat = 0) -> some View { modifier(AOMListRowHeight(hasDetail: hasDetail, inset: inset)) }
}

private struct AOMListRowHeight: ViewModifier {
    let hasDetail: Bool
    let inset: CGFloat
    @Environment(\.aomCompactRows) private var isCompact

    func body(content: Content) -> some View {
        content.frame(minHeight: AOMSize.listRow(hasDetail: hasDetail, compact: isCompact) - inset)
    }
}
