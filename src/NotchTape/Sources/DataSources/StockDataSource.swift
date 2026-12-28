import Foundation
import SwiftUI
import Defaults
import Combine

struct StockQuote: Codable, Identifiable {
    let symbol: String
    let price: Double
    let change: Double
    let changePercent: Double
    let volume: Int?
    let asOf: Date?

    var id: String { symbol }

    var changeColor: Color {
        change >= 0 ? .green : .red
    }

    var changeIcon: String {
        change >= 0 ? "arrow.up.circle.fill" : "arrow.down.circle.fill"
    }

    var formattedPrice: String {
        String(format: "$%.2f", price)
    }

    var formattedChange: String {
        let sign = change >= 0 ? "+" : ""
        return String(format: "%@%.1f%%", sign, changePercent)
    }
}

class StockDataSource: ObservableObject {
    static let shared = StockDataSource()

    @Published var quotes: [StockQuote] = []
    private var timer: Timer?
    private var cancellables = Set<AnyCancellable>()

    // User-configurable stocks (stored in UserDefaults)
    var symbols: [String] {
        Defaults[.stockSymbols]
    }

    // User-configurable market indices (stored in UserDefaults)
    var indexSymbols: [String] {
        Defaults[.indexSymbols]
    }

    @Published var indices: [StockQuote] = []

    /// Big moves from the latest session, largest first. Quotes over 12 hours old are left out.
    var movers: [StockQuote] {
        (indices + quotes)
            .filter { quote in
                guard let asOf = quote.asOf, Date().timeIntervalSince(asOf) < 12 * 3600 else { return false }
                let big = quote.symbol == "^VIX" ? 15.0 : quote.symbol.hasPrefix("^") ? Defaults[.indexMove] : Defaults[.stockMove]
                return abs(quote.changePercent) >= big
            }
            .sorted { abs($0.changePercent) > abs($1.changePercent) }
    }

    init() {
        fetchStockData()
        startTimer()

        // Observe changes to stock symbols and refresh
        Defaults.publisher(.stockSymbols)
            .sink { [weak self] _ in
                self?.fetchStockData()
            }
            .store(in: &cancellables)

        // Observe changes to index symbols and refresh
        Defaults.publisher(.indexSymbols)
            .sink { [weak self] _ in
                self?.fetchStockData()
            }
            .store(in: &cancellables)
    }

    deinit {
        timer?.invalidate()
        cancellables.removeAll()
    }

    private func startTimer() {
        timer = Timer.scheduledTimer(withTimeInterval: 60, repeats: true) { _ in
            self.fetchStockData()
        }
    }

    func fetchStockData() {
        // Fetch stocks and indices using v8 chart API
        fetchQuotesV8(symbols: symbols, isIndex: false)
        fetchQuotesV8(symbols: indexSymbols, isIndex: true)
    }

    private func fetchQuotesV8(symbols: [String], isIndex: Bool) {
        let group = DispatchGroup()
        var fetchedQuotes: [StockQuote] = []
        let lock = NSLock()

        for symbol in symbols {
            group.enter()

            // URL encode the symbol (for indices like ^GSPC)
            let encodedSymbol = symbol.addingPercentEncoding(withAllowedCharacters: .urlPathAllowed) ?? symbol
            let urlString = "https://query1.finance.yahoo.com/v8/finance/chart/\(encodedSymbol)?interval=1d&range=1d"

            guard let url = URL(string: urlString) else {
                group.leave()
                continue
            }

            var request = URLRequest(url: url)
            request.setValue("Mozilla/5.0 (Macintosh; Intel Mac OS X 10_15_7)", forHTTPHeaderField: "User-Agent")

            URLSession.shared.dataTask(with: request) { data, response, error in
                defer { group.leave() }

                guard let data = data, error == nil else {
                    print("Error fetching \(symbol): \(error?.localizedDescription ?? "Unknown")")
                    return
                }

                do {
                    let decoder = JSONDecoder()
                    let response = try decoder.decode(YahooChartResponse.self, from: data)

                    if let result = response.chart.result?.first,
                       let meta = result.meta {
                        let price = meta.regularMarketPrice ?? 0
                        let previousClose = meta.chartPreviousClose ?? meta.previousClose ?? price
                        let change = price - previousClose
                        let changePercent = previousClose > 0 ? (change / previousClose) * 100 : 0

                        let quote = StockQuote(
                            symbol: symbol,
                            price: price,
                            change: change,
                            changePercent: changePercent,
                            volume: meta.regularMarketVolume,
                            asOf: meta.regularMarketTime.map { Date(timeIntervalSince1970: $0) }
                        )

                        lock.lock()
                        fetchedQuotes.append(quote)
                        lock.unlock()
                    }
                } catch {
                    print("Error decoding \(symbol): \(error)")
                }
            }.resume()
        }

        group.notify(queue: .main) { [weak self] in
            // Sort to maintain consistent order
            let sortedQuotes = fetchedQuotes.sorted { symbols.firstIndex(of: $0.symbol) ?? 0 < symbols.firstIndex(of: $1.symbol) ?? 0 }

            if sortedQuotes.isEmpty {
                print("⚠️ No quotes fetched, keeping the last ones") // never invent prices
            } else {
                if isIndex {
                    self?.indices = sortedQuotes
                    print("✅ Fetched \(sortedQuotes.count) market indices")
                } else {
                    self?.quotes = sortedQuotes
                    print("✅ Fetched \(sortedQuotes.count) real stock quotes")
                }
            }
        }
    }
}

// Yahoo Finance v8 Chart API Response structures
struct YahooChartResponse: Codable {
    let chart: ChartData
}

struct ChartData: Codable {
    let result: [ChartResult]?
    let error: ChartError?
}

struct ChartResult: Codable {
    let meta: ChartMeta?
}

struct ChartMeta: Codable {
    let symbol: String?
    let regularMarketPrice: Double?
    let chartPreviousClose: Double?
    let previousClose: Double?
    let regularMarketVolume: Int?
    let regularMarketTime: Double?
}

struct ChartError: Codable {
    let code: String?
    let description: String?
}
