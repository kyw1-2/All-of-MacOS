import AOMCore
import Foundation

/// 8.7 (from 8.5, Raycast's currency conversion): the European Central Bank's daily
/// reference rates, fetched the first time a search asks for money and
/// again after 12 hours. Only that public file is requested; nothing about
/// the search leaves the Mac. Kept in the preferences, so a conversion
/// works offline with the last rates (and says which day they are from).
@MainActor
final class PaletteCurrencyRates: ObservableObject {
    static let shared = PaletteCurrencyRates()
    private static let key = "AOMCurrencyRates.v1"
    private static let source = URL(string: "https://www.ecb.europa.eu/stats/eurofxref/eurofxref-daily.xml")!
    private static let maxAge: TimeInterval = 12 * 3600

    @Published private(set) var rates: [String: Double]
    /// The last fetch brought nothing; cleared by one that does.
    @Published private(set) var failed = false
    private(set) var day: String?
    private var fetchedAt: Date
    private var loading = false
    private let defaults: UserDefaults?

    init() {
        defaults = (PresetManager.isRunningTests || PresetManager.isUIPreview) ? nil : .standard
        let stored = defaults?.dictionary(forKey: Self.key)
        rates = stored?["rates"] as? [String: Double] ?? [:]
        day = (stored?["day"] as? String).flatMap { $0.isEmpty ? nil : $0 }
        fetchedAt = Date(timeIntervalSince1970: stored?["fetched"] as? Double ?? 0)
    }

    /// The codes a search may name: every rate, or the common ones before the first fetch.
    var known: Set<String> {
        rates.isEmpty ? ["USD", "KRW", "JPY", "EUR", "GBP", "CNY"] : Set(rates.keys)
    }

    /// The currency a conversion lands in by default: this Mac's region's.
    var home: String { Locale.current.currency?.identifier ?? "USD" }

    func refreshIfStale() {
        guard defaults != nil, !loading, Date().timeIntervalSince(fetchedAt) > Self.maxAge else { return }
        loading = true
        let request = URLRequest(url: Self.source, cachePolicy: .reloadIgnoringLocalCacheData, timeoutInterval: 10)
        URLSession.shared.dataTask(with: request) { data, response, _ in
            let ok = (response as? HTTPURLResponse)?.statusCode == 200
            let rates = ok ? data.map(AOMCurrency.rates(fromECB:)) ?? [:] : [:]
            let day = data.flatMap { String(data: $0, encoding: .utf8) }
                .flatMap { $0.components(separatedBy: "time='").dropFirst().first.map { String($0.prefix(10)) } }
            Task { @MainActor in PaletteCurrencyRates.shared.finish(rates, day: day) }
        }.resume()
    }

    private func finish(_ fresh: [String: Double], day: String?) {
        loading = false
        if failed != fresh.isEmpty { failed = fresh.isEmpty }
        // A failed fetch keeps the old rates and tries again after a while.
        fetchedAt = fresh.isEmpty ? Date().addingTimeInterval(-Self.maxAge + 600) : Date()
        guard !fresh.isEmpty else { return }
        rates = fresh
        self.day = day
        defaults?.set(["rates": fresh, "day": day ?? "", "fetched": fetchedAt.timeIntervalSince1970], forKey: Self.key)
    }
}
