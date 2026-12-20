import AOMCore
import SwiftUI

/// 8.16 (N02): "Show Me Where" rows. Typing a command's name (or "where",
/// "어디") lists the control it lives at; Return opens the page and rings it
/// without pressing it. Courses walk a few of them in order.
extension QuickCommandPalette {
    func coachItems() -> [PaletteItem] {
        // Only while searching: an empty launcher keeps its suggestions.
        guard isSearching else { return [] }
        var items = AOMCoachCatalog.spots.map { spot -> PaletteItem in
            var item = PaletteItem(id: "coach.\(spot.id)", title: "Show Me Where: \(spot.title)",
                                   subtitle: "\(spot.place) › \(spot.title) · Rings it in the window without pressing it",
                                   icon: "scope", section: .navigation, shortcut: spot.shortcut,
                                   primary: PaletteAction(title: "Show in Window", symbol: "scope", opensOnHangulCommit: true) {
                                       close()
                                       AOMCoachController.shared.show(spot.id)
                                   })
            item.keywords = "show me where find locate 어디 위치 찾기 \(spot.title) \(spot.keywords)"
            return item
        }
        items += AOMCoachCatalog.courses.map { course -> PaletteItem in
            var item = PaletteItem(id: "coach.\(course.id)", title: "Walk Me Through: \(course.title)",
                                   subtitle: "\(course.steps.count) steps · \(course.summary)",
                                   icon: "figure.walk", section: .navigation,
                                   primary: PaletteAction(title: "Start", symbol: "play", opensOnHangulCommit: true) {
                                       close()
                                       AOMCoachController.shared.start(course)
                                   })
            item.keywords = "walk through tour coach guide 둘러보기 안내 \(course.title) \(course.summary)"
            return item
        }
        return items
    }
}
