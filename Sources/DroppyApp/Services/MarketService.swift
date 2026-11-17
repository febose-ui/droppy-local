import Foundation
import CoreFoundation

/// The Stocks & Crypto droplet. Off by default because a fetch sends only the
/// fixed symbols below to public endpoints; the app never sends user data or
/// keys. Parsing is pure so it can be tested without a network.
enum MarketSymbols {
    static let stocks = ["NVDA", "GOOGL"]
    static let crypto: [(id: String, symbol: String)] = [("bitcoin", "BTC"), ("ethereum", "ETH")]

    static func stockURL(_ symbol: String) -> URL? {
        var c = URLComponents(string: "https://query1.finance.yahoo.com/v8/finance/chart/\(symbol)")
        c?.queryItems = [URLQueryItem(name: "interval", value: "1d"), URLQueryItem(name: "range", value: "1d")]
        return c?.url
    }

    static var cryptoURL: URL? {
        var c = URLComponents(string: "https://api.coingecko.com/api/v3/simple/price")
        c?.queryItems = [
            URLQueryItem(name: "ids", value: crypto.map(\.id).joined(separator: ",")),
            URLQueryItem(name: "vs_currencies", value: "usd"),
            URLQueryItem(name: "include_24hr_change", value: "true"),
        ]
        return c?.url
    }
}

struct MarketQuote: Identifiable, Equatable, Sendable {
    let symbol: String
    let price: Double
    let changePercent: Double?
    var id: String { symbol }
}

enum MarketParser {
    /// Yahoo chart JSON: chart.result[0].meta.regularMarketPrice and
    /// chartPreviousClose. Either field missing means no price, never a guess.
    nonisolated static func stock(_ data: Data) -> [MarketQuote] {
        guard let root = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
              let chart = root["chart"] as? [String: Any],
              let results = chart["result"] as? [[String: Any]] else { return [] }
        return results.compactMap { result -> MarketQuote? in
            guard let meta = result["meta"] as? [String: Any],
                  let symbol = meta["symbol"] as? String,
                  let price = number(meta["regularMarketPrice"]) else { return nil }
            var change: Double?
            if let previous = number(meta["chartPreviousClose"]), previous > 0 {
                change = (price - previous) / previous * 100
            }
            return MarketQuote(symbol: symbol, price: price, changePercent: change)
        }
    }

    /// CoinGecko simple price: {"bitcoin":{"usd":...,"usd_24h_change":...}}.
    nonisolated static func crypto(_ data: Data) -> [MarketQuote] {
        guard let root = try? JSONSerialization.jsonObject(with: data) as? [String: Any] else { return [] }
        return MarketSymbols.crypto.compactMap { entry in
            guard let values = root[entry.id] as? [String: Any],
                  let price = number(values["usd"]) else { return nil }
            return MarketQuote(symbol: entry.symbol, price: price, changePercent: number(values["usd_24h_change"]))
        }
    }

    nonisolated private static func number(_ value: Any?) -> Double? {
        guard let n = value as? NSNumber, CFGetTypeID(n) != CFBooleanGetTypeID(), n.doubleValue.isFinite else { return nil }
        return n.doubleValue
    }
}

@MainActor
final class MarketService: ObservableObject {
    static let shared = MarketService()
    nonisolated static let enabledKey = "settings.droplet.markets"
    nonisolated static let cacheSeconds: TimeInterval = 60

    @Published private(set) var quotes: [MarketQuote] = []
    @Published private(set) var isFetching = false
    @Published private(set) var errorMessage: String?

    static var isEnabled: Bool { SettingsKey.bool(enabledKey, default: false) }

    private var lastFetch: Date?
    private var task: Task<Void, Never>?
    private var generation = UUID()
    private let defaults: UserDefaults
    private let load: @Sendable (URL) async -> Data?

    init(defaults: UserDefaults = .droppy, load: @escaping @Sendable (URL) async -> Data? = { await MarketService.get($0) }) {
        self.defaults = defaults
        self.load = load
    }

    private var enabled: Bool { defaults.bool(forKey: Self.enabledKey) }

    func settingsChanged() {
        generation = UUID()
        task?.cancel()
        task = nil
        isFetching = false
        quotes = []
        errorMessage = nil
        lastFetch = nil
        if enabled { Task { await fetch(force: true) } }
    }

    func fetch(force: Bool = false) async {
        guard enabled else { return }
        if !force, let lastFetch, Date().timeIntervalSince(lastFetch) < Self.cacheSeconds, !quotes.isEmpty { return }
        if !force, let task { await task.value; return }
        task?.cancel()
        let ticket = UUID()
        generation = ticket
        isFetching = true
        errorMessage = nil
        let load = self.load
        let current = Task { @MainActor [weak self] in
            var found: [MarketQuote] = []
            var failed = false
            for symbol in MarketSymbols.stocks {
                guard !Task.isCancelled else { return }
                let data: Data?
                if let url = MarketSymbols.stockURL(symbol) { data = await load(url) } else { data = nil }
                guard !Task.isCancelled else { return }
                let quotes = data.map(MarketParser.stock) ?? []
                if quotes.isEmpty { failed = true }
                found += quotes
            }
            guard !Task.isCancelled else { return }
            let data: Data?
            if let url = MarketSymbols.cryptoURL { data = await load(url) } else { data = nil }
            guard !Task.isCancelled, let self, self.enabled, self.generation == ticket else { return }
            let coins = data.map(MarketParser.crypto) ?? []
            if coins.count != MarketSymbols.crypto.count { failed = true }
            found += coins
            self.task = nil
            guard !found.isEmpty else { self.fail("No quotes could be loaded. Try again in a moment."); return }
            if failed { self.errorMessage = "Some quotes could not be loaded." }
            self.publish(found)
        }
        task = current
        await current.value
    }

    private func publish(_ quotes: [MarketQuote]) {
        self.quotes = quotes.sorted { $0.symbol < $1.symbol }
        lastFetch = Date()
        isFetching = false
    }

    private func fail(_ message: String) {
        quotes = []
        errorMessage = message
        isFetching = false
    }

    nonisolated private static func get(_ url: URL) async -> Data? {
        var request = URLRequest(url: url, timeoutInterval: 10)
        request.setValue("Droppy Local", forHTTPHeaderField: "User-Agent")
        guard let (data, response) = try? await URLSession.shared.data(for: request),
              (response as? HTTPURLResponse)?.statusCode == 200 else { return nil }
        return data
    }
}
