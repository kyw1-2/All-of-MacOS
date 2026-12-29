import AOMCore
import SwiftUI

/// 9.3 (U3): the column titles over a list whose rows AOM draws itself. A
/// title sorts as a table's does: up, down, then the list's own order.
struct AOMSortHeader<Column: Hashable & Sendable>: View {
    struct Title {
        let column: Column
        let title: String
        /// As wide as the column under it, which ends there; nil: as wide as its words.
        var width: CGFloat?
        /// Takes the room that is left.
        var fills = false
    }

    @Binding var sort: AOMColumnSort<Column>
    let titles: [Title]

    init(_ sort: Binding<AOMColumnSort<Column>>, _ titles: [Title]) {
        _sort = sort
        self.titles = titles
    }

    var body: some View {
        HStack(spacing: AOMSpace.x3) {
            ForEach(titles, id: \.column) { title in
                button(title)
                    .frame(width: title.width, alignment: .trailing)
                    .frame(maxWidth: title.fills ? .infinity : nil, alignment: .leading)
            }
            if !titles.contains(where: \.fills) { Spacer(minLength: 0) }
        }
        .frame(minHeight: AOMIcon.hitArea)
        .accessibilityElement(children: .contain)
        .accessibilityLabel("Sort By")
    }

    private func button(_ title: Title) -> some View {
        let isOn = sort.column == title.column
        return Button { sort.press(title.column) } label: {
            HStack(spacing: AOMSpace.x0_5) {
                Text(title.title)
                if isOn { Image(systemName: sort.isDescending ? "chevron.down" : "chevron.up").imageScale(.small) }
            }
            .font(AOMFont.caption.weight(isOn ? .semibold : .regular))
            .foregroundStyle(isOn ? AOMColor.text : AOMColor.textGuide)
            .frame(minHeight: AOMIcon.hitArea)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .help(!isOn ? "Sort by \(title.title)" : sort.isDescending ? "Back to the list’s own order" : "Sort the other way")
        .accessibilityLabel(title.title)
        .accessibilityValue(!isOn ? "Not sorted" : sort.isDescending ? "Sorted, descending" : "Sorted, ascending")
    }
}

extension Binding {
    /// For a `Table`: the third press of a title gives the rows their own order
    /// back. macOS goes from up to down and up again.
    func endingInOwnOrder<Row>() -> Binding<[KeyPathComparator<Row>]> where Value == [KeyPathComparator<Row>] {
        Binding<[KeyPathComparator<Row>]>(get: { wrappedValue }, set: { wrappedValue = AOMTableOrder.next(after: wrappedValue, asked: $0) })
    }
}

enum AOMTableOrder {
    static func next<Row>(after old: [KeyPathComparator<Row>], asked: [KeyPathComparator<Row>]) -> [KeyPathComparator<Row>] {
        guard let was = old.first, let new = asked.first, was.keyPath == new.keyPath,
              was.order == .reverse, new.order == .forward else { return Array(asked.prefix(1)) }
        return []
    }
}
