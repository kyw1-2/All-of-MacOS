import AOMCore
import XCTest
@testable import AllOfMacOS

@MainActor
final class Catalog911Tests: XCTestCase {
    typealias Row = QuickCommandPalette.PaletteItem

    private func previous<Item>(_ items: [(id: String, item: Item)], isSearching: Bool, switches: AOMModuleSwitches,
                                mark: (inout Item) -> Void, turnOnRow: (AOMModuleSwitch) -> Item) -> [Item] {
        // Opt-in modules start off, so a search can always offer to turn them on.
        guard !switches.off.isEmpty || isSearching else { return items.map(\.item) }
        var out: [Item] = []
        out.reserveCapacity(items.count + switches.off.count)
        for entry in items {
            guard let module = AOMModuleSwitch.owner(ofPaletteItem: entry.id), !switches.isOn(module) else { out.append(entry.item); continue }
            if AOMModuleSwitch.isPage(entry.id) {
                var item = entry.item
                mark(&item)
                out.append(item)
            }
        }
        if isSearching { out += AOMModuleSwitch.allCases.filter { !switches.isOn($0) }.map(turnOnRow) }
        return out
    }

    func testModuleOwnershipAndQuickKeys() throws {
        let suite = "Catalog911.\(UUID())"
        let prefs = try XCTUnwrap(UserDefaults(suiteName: suite))
        defer { prefs.removePersistentDomain(forName: suite) }
        func row(_ id: String) -> Row {
            Row(id: id, title: id, subtitle: "", icon: "circle", section: .commands,
                primary: .init(title: "Run") {}, isDimmed: id == "cmd.5")
        }
        let rows = (0..<560).map { row("cmd.\($0)") } + ["files.tool.diff", "focus.now", "go.\(AOMMainTab.files.rawValue)"].map(row)
        for searching in [false, true] {
            prefs.set(searching ? ["files", "focus"] : [], forKey: AOMModuleSwitches.key)
            let switches = AOMModuleSwitches(defaults: prefs)
            func make(_ old: Bool) -> [Row] {
                if old {
                    return previous(rows.map { ($0.id, $0) }, isSearching: searching, switches: switches,
                                    mark: { $0.accessory = "Off" }, turnOnRow: { row("on.\($0.rawValue)") })
                }
                return AOMModuleSwitches.gatedCatalog(rows, isSearching: searching, switches: switches,
                                                      mark: { $0.accessory = "Off" }, turnOnRow: { row("on.\($0.rawValue)") })
            }
            func run(_ old: Bool, keys: [String]) -> [Row] {
                let pool = make(old)
                let ranked = Array(pool.prefix(4))
                if old {
                    return AOMQuickKeys.lift(ranked, from: pool.filter { !$0.isDimmed }, matching: keys,
                                             id: \.id, mark: { $0.quickKey = "go" })
                }
                return QuickCommandPalette.promotingKeys(keys, ranked: ranked, pool: pool) { _ in "go" }
            }
            XCTAssertEqual(make(true).map(\.id), make(false).map(\.id))
            XCTAssertEqual(make(true).map(\.accessory), make(false).map(\.accessory))
            let keys = ["cmd.3", "cmd.5", "cmd.100", "files.tool.diff"]
            XCTAssertEqual(run(true, keys: keys).map(\.id), run(false, keys: keys).map(\.id))
            XCTAssertEqual(run(true, keys: keys).map(\.quickKey), run(false, keys: keys).map(\.quickKey))
            Speed99.compare("catalog-563-search-\(searching)", before: { run(true, keys: []).map(\.id) },
                            after: { run(false, keys: []).map(\.id) })
        }
    }
}
