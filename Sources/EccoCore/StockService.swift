import Foundation

public enum StockError: LocalizedError {
    case symbolNotFound(String)
    case invalidResponse

    public var errorDescription: String? {
        switch self {
        case .symbolNotFound(let query):
            return "Could not find a stock ticker for \"\(query)\"."
        case .invalidResponse:
            return "Stock quote service returned an unexpected response."
        }
    }
}

public enum StockService {
    private static let builtInTickers: [String: String] = [
        "apple": "AAPL",
        "microsoft": "MSFT",
        "nvidia": "NVDA",
        "google": "GOOGL",
        "alphabet": "GOOGL",
        "amazon": "AMZN",
        "meta": "META",
        "facebook": "META",
        "tesla": "TSLA",
        "netflix": "NFLX",
        "disney": "DIS",
        "costco": "COST",
        "walmart": "WMT",
        "berkshire hathaway": "BRK-B",
        "berkshire": "BRK-B",
        "jpmorgan": "JPM",
        "jp morgan": "JPM",
        "amd": "AMD",
        "intel": "INTC",
        "boeing": "BA",
        "coca-cola": "KO",
        "coca cola": "KO",
        "coke": "KO",
        "nike": "NKE",
        "starbucks": "SBUX",
        "palantir": "PLTR",
        "broadcom": "AVGO",
        "oracle": "ORCL",
        "salesforce": "CRM",
        "adobe": "ADBE",
        "spotify": "SPOT",
        "uber": "UBER",
        "airbnb": "ABNB",
        "target": "TGT",
        "home depot": "HD",
        "visa": "V",
        "mastercard": "MA",
        "s&p 500": "^GSPC",
        "s&p500": "^GSPC",
        "dow jones": "^DJI",
        "nasdaq": "^IXIC",
        "bitcoin": "BTC-USD",
        "ethereum": "ETH-USD",
        "spy": "SPY",
        "qqq": "QQQ",
        "voo": "VOO"
    ]

    private static let culinaryOrIdiomRejects: [String] = [
        "chicken stock", "beef stock", "vegetable stock", "veggie stock",
        "bone stock", "fish stock", "soup stock", "turkey stock",
        "out of stock", "in stock", "stock up", "stocking",
        "laughing stock", "take stock", "stock pot", "stockpot", "stock photo"
    ]

    private static let stockCues: [String] = [
        "stock price", "share price", "stock quote", "shares of",
        "ticker", "trading at", "market cap", "stock", "stocks",
        "etf", "s&p 500", "s&p500", "dow jones", "nasdaq"
    ]

    private static let newsCues: [String] = [
        "news", "why", "earnings", "latest", "moving", "dropped",
        "down", "up", "surge", "rally", "crash", "outlook",
        "analyst", "analysis", "report", "happened"
    ]

    private static let ignoredUppercaseWords: Set<String> = [
        "I", "A", "AN", "THE", "AND", "OR", "FOR", "ARE", "WHAT", "HOW",
        "IS", "IT", "IN", "ON", "AT", "TO", "OF", "DO", "MY", "US", "UK",
        "CEO", "CFO", "ETF", "NYSE", "NASDAQ", "USD", "IPO", "PE", "YTD"
    ]

    private static let fillerTokens: Set<String> = [
        "what", "whats", "what's", "how", "hows", "how's", "is", "are",
        "the", "a", "an", "check", "show", "me", "tell", "about", "current",
        "today", "right", "now", "doing", "stock", "stocks", "price",
        "share", "shares", "quote", "ticker", "for", "of", "in", "on", "at",
        "trading", "market", "cap", "news", "why", "did", "go", "up", "down",
        "latest", "recent", "please", "look", "etf"
    ]

    private static func containsPhrase(_ haystack: String, phrase: String) -> Bool {
        let escaped = NSRegularExpression.escapedPattern(for: phrase)
        let pattern = "(?<![a-z0-9])" + escaped + "(?![a-z0-9])"
        return haystack.range(of: pattern, options: .regularExpression) != nil
    }

    public static func extractStockQuery(from text: String) -> String? {
        let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return nil }
        let lower = trimmed.lowercased()

        // 1. Explicit $TICKER (e.g., $AAPL, $NVDA, $BRK.B)
        if let dollarRange = trimmed.range(of: #"(?<![A-Za-z0-9])\$([A-Za-z]{1,6}(?:[.\-][A-Za-z]{1,2})?)\b"#, options: .regularExpression) {
            let raw = String(trimmed[dollarRange]).dropFirst()
            return String(raw).uppercased().replacingOccurrences(of: ".", with: "-")
        }

        // 2. Reject culinary / idiom uses of "stock" unless strong financial cue present
        let hasStrongFinancialCue = lower.contains("stock price") || lower.contains("share price") || lower.contains("ticker")
        if !hasStrongFinancialCue, culinaryOrIdiomRejects.contains(where: { lower.contains($0) }) {
            return nil
        }

        // 3. Require a financial/stock cue
        let hasCue = stockCues.contains { containsPhrase(lower, phrase: $0) }
        guard hasCue else { return nil }

        // 4. Built-in company/index map (longest phrase first)
        let sortedKeys = builtInTickers.keys.sorted { $0.count > $1.count }
        for key in sortedKeys {
            if containsPhrase(lower, phrase: key), let ticker = builtInTickers[key] {
                return ticker
            }
        }

        // 5. Explicit uppercase ticker in original text (e.g., "LULU", "MSFT")
        if let regex = try? NSRegularExpression(pattern: #"\b([A-Z]{2,5}(?:-[A-Z]{1,3})?)\b"#) {
            let ns = trimmed as NSString
            let matches = regex.matches(in: trimmed, range: NSRange(location: 0, length: ns.length))
            for m in matches {
                let candidate = ns.substring(with: m.range(at: 1))
                if !ignoredUppercaseWords.contains(candidate) {
                    return candidate
                }
            }
        }

        // 6. Clean filler words to extract company name for live Yahoo search
        let cleanedChars = trimmed
            .replacingOccurrences(of: "'s", with: "")
            .replacingOccurrences(of: "’s", with: "")
        let words = cleanedChars
            .components(separatedBy: CharacterSet.alphanumerics.inverted)
            .filter { !$0.isEmpty && !fillerTokens.contains($0.lowercased()) }

        guard !words.isEmpty, words.count <= 4 else { return nil }
        return words.joined(separator: " ")
    }

    public static func shouldSupplementWithWebSearch(for text: String) -> Bool {
        let lower = text.lowercased()
        return newsCues.contains { containsPhrase(lower, phrase: $0) }
    }

    public static func resolveSymbol(for query: String) async throws -> String {
        let trimmed = query.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { throw StockError.symbolNotFound(query) }

        if let mapped = builtInTickers[trimmed.lowercased()] {
            return mapped
        }

        // Direct ticker / index / crypto symbol pattern (e.g. AAPL, ^GSPC, BTC-USD, BRK-B)
        if trimmed.range(of: #"^(\^[A-Z]{2,6}|[A-Z]{1,6}(-[A-Z]{1,4})?)$"#, options: .regularExpression) != nil {
            return trimmed
        }

        guard let encoded = trimmed.addingPercentEncoding(withAllowedCharacters: .urlQueryAllowed),
              let url = URL(string: "https://query2.finance.yahoo.com/v1/finance/search?q=\(encoded)&quotesCount=5&newsCount=0") else {
            throw StockError.symbolNotFound(trimmed)
        }

        var req = URLRequest(url: url)
        req.timeoutInterval = 10
        req.setValue("Mozilla/5.0 (Macintosh; Intel Mac OS X 10_15_7)", forHTTPHeaderField: "User-Agent")

        let (data, _) = try await URLSession.shared.data(for: req)
        guard let root = try JSONSerialization.jsonObject(with: data) as? [String: Any],
              let quotes = root["quotes"] as? [[String: Any]],
              !quotes.isEmpty else {
            throw StockError.symbolNotFound(trimmed)
        }

        let preferred = quotes.first(where: {
            let qt = ($0["quoteType"] as? String ?? "").uppercased()
            return qt == "EQUITY" || qt == "ETF" || qt == "INDEX"
        }) ?? quotes[0]

        guard let symbol = preferred["symbol"] as? String, !symbol.isEmpty else {
            throw StockError.symbolNotFound(trimmed)
        }
        return symbol
    }

    public static func fetchQuote(for query: String) async throws -> StockSnapshot {
        let symbol = try await resolveSymbol(for: query)
        guard let encodedSymbol = symbol.addingPercentEncoding(withAllowedCharacters: .urlPathAllowed),
              let url = URL(string: "https://query1.finance.yahoo.com/v8/finance/chart/\(encodedSymbol)?range=1mo&interval=1d") else {
            throw StockError.symbolNotFound(query)
        }

        var req = URLRequest(url: url)
        req.timeoutInterval = 10
        req.setValue("Mozilla/5.0 (Macintosh; Intel Mac OS X 10_15_7)", forHTTPHeaderField: "User-Agent")

        let (data, response) = try await URLSession.shared.data(for: req)
        if let http = response as? HTTPURLResponse, !(200...299).contains(http.statusCode) {
            throw StockError.symbolNotFound(symbol)
        }
        return try decodeChart(data: data, fallbackSymbol: symbol)
    }

    public static func decodeChart(data: Data, fallbackSymbol: String) throws -> StockSnapshot {
        guard let root = try JSONSerialization.jsonObject(with: data) as? [String: Any],
              let chart = root["chart"] as? [String: Any],
              let results = chart["result"] as? [[String: Any]],
              let first = results.first,
              let meta = first["meta"] as? [String: Any],
              let price = meta["regularMarketPrice"] as? Double else {
            throw StockError.invalidResponse
        }

        let symbol = (meta["symbol"] as? String) ?? fallbackSymbol
        let companyName = (meta["shortName"] as? String)
            ?? (meta["longName"] as? String)
            ?? symbol
        let exchangeName = (meta["fullExchangeName"] as? String)
            ?? (meta["exchangeName"] as? String)
            ?? "Market"
        let currency = (meta["currency"] as? String) ?? "USD"

        var recentCloses: [Double] = []
        if let indicators = first["indicators"] as? [String: Any],
           let quotes = indicators["quote"] as? [[String: Any]],
           let quote = quotes.first,
           let rawCloses = quote["close"] as? [Any] {
            for item in rawCloses {
                if let val = item as? Double {
                    recentCloses.append(val)
                } else if let num = item as? NSNumber, !(item is NSNull) {
                    recentCloses.append(num.doubleValue)
                }
            }
        }

        // Compute 1-day previousClose (avoid confusing 1-month chartPreviousClose with yesterday's close)
        let previousClose: Double = {
            if let explicitPrev = meta["previousClose"] as? Double, explicitPrev > 0 {
                return explicitPrev
            }
            if recentCloses.count >= 2 {
                let lastClose = recentCloses[recentCloses.count - 1]
                let priorClose = recentCloses[recentCloses.count - 2]
                let matchesLastSession = abs(lastClose - price) / max(price, 0.01) < 0.002
                let candidate = matchesLastSession ? priorClose : lastClose
                if candidate > 0 {
                    return candidate
                }
            }
            if let pct = meta["regularMarketChangePercent"] as? Double, (1.0 + pct / 100.0) > 0.01 {
                return price / (1.0 + pct / 100.0)
            }
            if let chartPrev = meta["chartPreviousClose"] as? Double, chartPrev > 0 {
                return chartPrev
            }
            return price
        }()

        let change = price - previousClose
        let changePercent = previousClose > 0 ? (change / previousClose) * 100.0 : 0.0

        let dayHigh = meta["regularMarketDayHigh"] as? Double
        let dayLow = meta["regularMarketDayLow"] as? Double
        let fiftyTwoWeekHigh = meta["fiftyTwoWeekHigh"] as? Double
        let fiftyTwoWeekLow = meta["fiftyTwoWeekLow"] as? Double
        let volume = (meta["regularMarketVolume"] as? Int)
            ?? (meta["regularMarketVolume"] as? Double).map { Int($0) }

        return StockSnapshot(
            symbol: symbol,
            companyName: companyName,
            exchangeName: exchangeName,
            currency: currency,
            price: price,
            previousClose: previousClose,
            change: change,
            changePercent: changePercent,
            dayHigh: dayHigh,
            dayLow: dayLow,
            fiftyTwoWeekHigh: fiftyTwoWeekHigh,
            fiftyTwoWeekLow: fiftyTwoWeekLow,
            volume: volume,
            recentCloses: recentCloses,
            rangeLabel: "1M"
        )
    }
}
