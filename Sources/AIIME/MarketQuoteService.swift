import AIIMEDiagnostics
import Foundation

struct SmartMarketQuote: Equatable, Sendable {
    let symbol: String
    let price: Decimal
    let currency: String
    let changePercent: Decimal?
    let updatedAt: Date
    let isDelayed: Bool

    var compactDescription: String {
        let priceText = Self.numberFormatter.string(
            from: price as NSDecimalNumber
        ) ?? "\(price)"
        let changeText: String
        if let changePercent {
            let prefix = changePercent > 0 ? "+" : ""
            changeText = " · \(prefix)\(changePercent)%"
        } else {
            changeText = ""
        }
        let delayText = isDelayed ? " · 延迟" : ""
        let timeText = updatedAt.formatted(date: .omitted, time: .shortened)
        return "\(currency) \(priceText)\(changeText) · \(timeText)\(delayText)"
    }

    private static let numberFormatter: NumberFormatter = {
        let formatter = NumberFormatter()
        formatter.numberStyle = .decimal
        formatter.minimumFractionDigits = 0
        formatter.maximumFractionDigits = 2
        return formatter
    }()
}

actor MarketQuoteService {
    enum QuoteError: LocalizedError {
        case providerNotConfigured
        case authorizationFailed
        case rateLimited
        case invalidResponse

        var errorDescription: String? {
            switch self {
            case .providerNotConfigured:
                "美股行情服务尚未配置"
            case .authorizationFailed:
                "Twelve Data API Key 无效或已失效"
            case .rateLimited:
                "Twelve Data 免费额度暂时用完，请稍后再试"
            case .invalidResponse:
                "行情服务返回了无法识别的数据"
            }
        }
    }

    private struct CacheEntry {
        let quote: SmartMarketQuote
        let date: Date
    }

    private struct CoinGeckoResponse: Decodable {
        let usd: Decimal
        let usd24hChange: Decimal?
        let lastUpdatedAt: TimeInterval?

        enum CodingKeys: String, CodingKey {
            case usd
            case usd24hChange = "usd_24h_change"
            case lastUpdatedAt = "last_updated_at"
        }
    }

    private struct ProxyResponse: Decodable {
        let symbol: String?
        let price: Decimal
        let currency: String?
        let changePercent: Decimal?
        let timestamp: TimeInterval?
        let delayed: Bool?
    }

    private struct TwelveDataQuoteResponse: Decodable {
        let symbol: String?
        let currency: String?
        let timestamp: TimeInterval?
        let close: String
        let percentChange: String?

        enum CodingKeys: String, CodingKey {
            case symbol
            case currency
            case timestamp
            case close
            case percentChange = "percent_change"
        }
    }

    private var cache: [String: CacheEntry] = [:]

    func quote(
        for instrument: SmartMarketInstrument,
        stockProxyEndpoint: String,
        twelveDataAPIKey: String = ""
    ) async throws -> SmartMarketQuote {
        let cacheKey = "\(instrument.kind.rawValue):\(instrument.symbol)"
        if let cached = cache[cacheKey],
            Date().timeIntervalSince(cached.date) < 20
        {
            return cached.quote
        }
        let quote: SmartMarketQuote
        switch instrument.kind {
        case .cryptocurrency:
            quote = try await cryptocurrencyQuote(for: instrument)
        case .usEquity:
            quote = try await stockQuote(
                for: instrument,
                endpoint: stockProxyEndpoint,
                twelveDataAPIKey: twelveDataAPIKey
            )
        }
        cache[cacheKey] = CacheEntry(quote: quote, date: Date())
        return quote
    }

    private func cryptocurrencyQuote(
        for instrument: SmartMarketInstrument
    ) async throws -> SmartMarketQuote {
        guard
            let identifier = instrument.providerIdentifier,
            var components = URLComponents(
                string: "https://api.coingecko.com/api/v3/simple/price"
            )
        else {
            throw QuoteError.providerNotConfigured
        }
        components.queryItems = [
            URLQueryItem(name: "ids", value: identifier),
            URLQueryItem(name: "vs_currencies", value: "usd"),
            URLQueryItem(name: "include_24hr_change", value: "true"),
            URLQueryItem(name: "include_last_updated_at", value: "true"),
        ]
        guard let url = components.url else {
            throw QuoteError.invalidResponse
        }
        let data = try await load(url)
        let response = try JSONDecoder().decode(
            [String: CoinGeckoResponse].self,
            from: data
        )
        guard let value = response[identifier] else {
            throw QuoteError.invalidResponse
        }
        return SmartMarketQuote(
            symbol: instrument.symbol,
            price: value.usd,
            currency: "USD",
            changePercent: value.usd24hChange.map(Self.roundedPercent),
            updatedAt: value.lastUpdatedAt.map(Date.init(timeIntervalSince1970:))
                ?? Date(),
            isDelayed: false
        )
    }

    private func stockQuote(
        for instrument: SmartMarketInstrument,
        endpoint: String,
        twelveDataAPIKey: String
    ) async throws -> SmartMarketQuote {
        let normalizedEndpoint = endpoint.trimmingCharacters(
            in: .whitespacesAndNewlines
        )
        if normalizedEndpoint.isEmpty {
            return try await twelveDataStockQuote(
                for: instrument,
                apiKey: twelveDataAPIKey
            )
        }
        guard
            var components = URLComponents(string: normalizedEndpoint),
            components.scheme?.lowercased() == "https"
        else {
            throw QuoteError.providerNotConfigured
        }
        var queryItems = components.queryItems ?? []
        queryItems.append(URLQueryItem(name: "symbol", value: instrument.symbol))
        queryItems.append(URLQueryItem(name: "asset", value: "stock"))
        components.queryItems = queryItems
        guard let url = components.url else {
            throw QuoteError.invalidResponse
        }
        let data = try await load(url)
        let value = try JSONDecoder().decode(ProxyResponse.self, from: data)
        return SmartMarketQuote(
            symbol: value.symbol ?? instrument.symbol,
            price: value.price,
            currency: value.currency ?? "USD",
            changePercent: value.changePercent.map(Self.roundedPercent),
            updatedAt: value.timestamp.map(Date.init(timeIntervalSince1970:))
                ?? Date(),
            isDelayed: value.delayed ?? true
        )
    }

    private func twelveDataStockQuote(
        for instrument: SmartMarketInstrument,
        apiKey: String
    ) async throws -> SmartMarketQuote {
        let normalizedAPIKey = apiKey.trimmingCharacters(
            in: .whitespacesAndNewlines
        )
        guard
            !normalizedAPIKey.isEmpty,
            var components = URLComponents(
                string: "https://api.twelvedata.com/quote"
            )
        else {
            throw QuoteError.providerNotConfigured
        }
        components.queryItems = [
            URLQueryItem(name: "symbol", value: instrument.symbol),
        ]
        guard let url = components.url else {
            throw QuoteError.invalidResponse
        }
        var request = URLRequest(url: url)
        request.timeoutInterval = 4
        request.setValue("application/json", forHTTPHeaderField: "Accept")
        // Twelve Data recommends the Authorization header. Keeping the key out
        // of the URL prevents it from entering URL histories and diagnostics.
        request.setValue(
            "apikey \(normalizedAPIKey)",
            forHTTPHeaderField: "Authorization"
        )
        let data = try await load(request)
        let value = try JSONDecoder().decode(
            TwelveDataQuoteResponse.self,
            from: data
        )
        guard
            let price = Decimal(
                string: value.close,
                locale: Locale(identifier: "en_US_POSIX")
            )
        else {
            throw QuoteError.invalidResponse
        }
        let percent = value.percentChange.flatMap {
            Decimal(
                string: $0,
                locale: Locale(identifier: "en_US_POSIX")
            )
        }
        return SmartMarketQuote(
            symbol: value.symbol ?? instrument.symbol,
            price: price,
            currency: value.currency ?? "USD",
            changePercent: percent.map(Self.roundedPercent),
            updatedAt: value.timestamp.map(Date.init(timeIntervalSince1970:))
                ?? Date(),
            isDelayed: false
        )
    }

    private func load(_ url: URL) async throws -> Data {
        var request = URLRequest(url: url)
        request.timeoutInterval = 3
        request.setValue("application/json", forHTTPHeaderField: "Accept")
        return try await load(request)
    }

    private func load(_ request: URLRequest) async throws -> Data {
        let (data, response) = try await URLSession.shared.data(for: request)
        guard let response = response as? HTTPURLResponse else {
            throw QuoteError.invalidResponse
        }
        switch response.statusCode {
        case 200..<300:
            return data
        case 401, 403:
            throw QuoteError.authorizationFailed
        case 429:
            throw QuoteError.rateLimited
        default:
            throw QuoteError.invalidResponse
        }
    }

    private static func roundedPercent(_ value: Decimal) -> Decimal {
        var source = value
        var result = Decimal()
        NSDecimalRound(&result, &source, 2, .plain)
        return result
    }
}
